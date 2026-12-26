#import "YTMUShelf.h"
#import "YTMUAccountPage.h"
#import "YTMUSongChecks.h"
#import "YTMUSongCopies.h"
#import "YTMUSongFixes.h"
#import "YTMUSongLanguage.h"
#import "YTMULibraryInsights.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

static const double kSlow = 100, kFast = 115;       // as "slow songs" and "fast songs" are read
static const double kClearly = 0.6;                 // happy, or full of energy; sad and calm below 1 - this
static const NSUInteger kReallyPlayed = 3;          // times, for a copy to be worth asking about
static const NSTimeInterval kJustLiked = 30 * 86400;
static const NSUInteger kAsItIs = 50, kMostInOne = 300; // songs in one playlist: without asking, and at all

YTMUShelfCorner YTMUCornerOf(double energy, double happiness) {
    return energy >= 0.5 ? (happiness >= 0.5 ? YTMUShelfHappyWild : YTMUShelfDarkIntense) : (happiness >= 0.5 ? YTMUShelfHappyCalm : YTMUShelfSadCalm);
}

NSString *YTMUCornerName(YTMUShelfCorner corner) {
    return @[@"Dark and intense", @"Happy and full of energy", @"Sad and calm", @"Happy and calm"][(NSUInteger)corner];
}

static NSString *LanguageName(NSString *code) { return [YTMUVibeInterpreter languageName:code].capitalizedString; }

// Finer kinds, which the stores' wide names would swallow: kept when it's what they said.
static NSString *FinerKind(NSString *kind) {
    static NSDictionary<NSString *, NSString *> *names; static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{@"house": @"House", @"techno": @"Techno", @"trap": @"Trap", @"drill": @"Drill", @"electronic": @"Electronic", @"indie": @"Indie",
                  @"soul": @"Soul", @"funk": @"Funk", @"reggaeton": @"Reggaeton", @"bollywood": @"Bollywood", @"drum and bass": @"Drum and Bass"};
    });
    return names[kind];
}

NSString *YTMUWordsOf(YTMUSongFeatures *f) {
    if (YTMUInstrumental(f) == 1 || [f.fixed[YTMUFixLanguage] isEqual:@"none"]) return @"none";
    NSString *lang = YTMULanguageHeard(f);
    return LanguageName(lang) ? lang.lowercaseString : nil;
}

NSString *YTMUKindName(YTMUSongFeatures *f) {
    NSString *said = [f.fixed[YTMUFixKind] firstObject];
    NSString *filed = said ?: f.genres.firstObject ?: f.aiGenres.firstObject ?: [[f.sound genreWords].firstObject componentsSeparatedByString:@" / "].firstObject;
    NSString *genre = (said ? FinerKind(said) : nil) ?: [YTMULibraryInsights genreName:filed];
    NSString *words = YTMUWordsOf(f), *lang = [words isEqualToString:@"none"] || [words isEqualToString:@"en"] ? nil : LanguageName(words);
    if (!genre || !lang) return genre;
    if ([genre isEqualToString:@"Film & Game Music"]) return [lang stringByAppendingString:@" film"];
    // Filed under where it's from, not what it sounds like: the language says more.
    if ([@[@"Indian/Bollywood", @"Asian Music", @"World", @"World Music", @"International", @"African Music"] containsObject:genre])
        return @{@"ko": @"K-Pop", @"ja": @"J-Pop"}[words] ?: lang;
    return genre;
}

BOOL YTMUFeltFor(YTMUSongFeatures *f) {
    return f.fixed[YTMUFixFeel] || f.aiKnown || (f.sound && f.sound.energy >= 0 && f.sound.valence >= 0);
}

NSString *YTMUSongNote(YTMUSongFeatures *f) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *kind = YTMUKindName(f);
    if (kind) [parts addObject:kind];
    if (f.tempo > 0) [parts addObject:[NSString stringWithFormat:@"%ld BPM", lround(f.tempo)]];
    if (f.cameOut > 0) [parts addObject:[NSString stringWithFormat:@"%ld", (long)f.cameOut]];
    return parts.count ? [parts componentsJoinedByString:@" · "] : nil;
}

NSString *YTMUWorthLook(NSString *key, NSUInteger count) {
    return [YTMUCounted(count, @"song", @"songs") stringByAppendingString:[key isEqualToString:@"m:missing"] ? @" with details missing" : [key isEqualToString:@"doubles"] ? @" you have twice" : @" you liked and never play"];
}

NSArray<NSNumber *> *YTMUListSizes(NSUInteger count) {
    NSMutableArray<NSNumber *> *sizes = [NSMutableArray array];
    if (count <= kAsItIs) return sizes;
    for (NSNumber *n in @[@25, @50, @100]) if (n.unsignedIntegerValue < count) [sizes addObject:n];
    [sizes addObject:@(MIN(count, kMostInOne))];
    return sizes;
}

static NSString *Folded(NSString *text) {
    return [text ?: @"" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil];
}

@interface YTMUShelfSong ()
@property (nonatomic, strong, readwrite) YTMUTrack *track;
@property (nonatomic, strong, readwrite) YTMUSongFeatures *features;
@property (nonatomic, readwrite) NSUInteger plays;
@property (nonatomic, readwrite) BOOL felt;
@property (nonatomic, readwrite) double energy, happiness;
@property (nonatomic, copy, readwrite) NSSet<NSString *> *places;
@property (nonatomic, copy) NSString *name, *words; // folded: its title; that and the artist
@property (nonatomic) NSUInteger at;                // its place among them all, most played first
@end
@implementation YTMUShelfSong

- (void)findPlaces:(BOOL)settled canListen:(BOOL)canListen now:(NSTimeInterval)now {
    YTMUTrack *t = self.track;
    YTMUSongFeatures *f = self.features;
    NSMutableSet<NSString *> *in = [NSMutableSet set];
    BOOL liked = [t.source isEqualToString:@"liked"];
    if (liked) [in addObject:@"liked"];
    // As far as anyone saw. One just liked was probably heard somewhere.
    if (liked && !self.plays && !t.recentRank && !t.replayRank && now - t.likedSince > kJustLiked) [in addObject:@"m:unplayed"];
    if (f) {
        NSString *kind = YTMUKindName(f), *words = YTMUWordsOf(f), *singer = YTMUSinger(f);
        if (kind) [in addObject:[@"g:" stringByAppendingString:kind]];
        if (words) [in addObject:[@"l:" stringByAppendingString:words]];
        if (f.cameOut > 0) [in addObject:[NSString stringWithFormat:@"d:%ld", (long)(f.cameOut / 10 * 10)]];
        long speed = lround(f.tempo);
        if (speed > 0) [in addObject:speed <= kSlow ? @"s:slow" : speed >= kFast ? @"s:fast" : @"s:medium"];
        if (singer && ![words isEqualToString:@"none"]) [in addObject:[@"w:" stringByAppendingString:singer]];
        self.felt = YTMUFeltFor(f);
        if (self.felt) {
            double e = self.energy = MAX(0, MIN(1, YTMUEnergyOf(f))), v = self.happiness = MAX(0, MIN(1, YTMUValenceOf(f)));
            [in addObject:[NSString stringWithFormat:@"c:%ld", (long)YTMUCornerOf(e, v)]];
            if (v >= kClearly) [in addObject:@"f:happy"]; else if (v <= 1 - kClearly) [in addObject:@"f:sad"];
            if (e >= kClearly) [in addObject:@"f:wild"]; else if (e <= 1 - kClearly) [in addObject:@"f:calm"];
        }
        if (settled && (!kind || (canListen && !self.felt))) [in addObject:@"m:missing"];
    }
    self.places = in;
}

@end

@interface YTMUShelfRow ()
@property (nonatomic, copy, readwrite) NSString *key, *name;
@property (nonatomic, readwrite) NSUInteger count;
@property (nonatomic, readwrite) double share;
@end
@implementation YTMUShelfRow
@end

@interface YTMUShelf ()
@property (nonatomic, copy, readwrite) NSArray<YTMUShelfSong *> *songs;
@property (nonatomic, copy, readwrite) NSArray<NSArray<YTMUTrack *> *> *doubles;
@property (nonatomic, copy) NSCountedSet<NSString *> *counts;
@property (nonatomic, copy) NSDictionary<NSString *, YTMUShelfSong *> *byId;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<YTMUTrack *> *> *copies; // of songs they have more than once, by the id of the one that stands for them
@end

static NSCountedSet<NSString *> *Counts(NSArray<YTMUShelfSong *> *songs) {
    NSCountedSet *counts = [NSCountedSet set];
    for (YTMUShelfSong *s in songs) for (NSString *key in s.places) [counts addObject:key];
    return counts;
}

// The keys of one kind ("g:"), the most songs first, then by name.
static NSArray<NSString *> *KeysIn(NSCountedSet<NSString *> *counts, NSString *prefix) {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in counts) if ([key hasPrefix:prefix]) [keys addObject:key];
    [keys sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger x = [counts countForObject:a], y = [counts countForObject:b];
        return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : [[YTMUShelf nameOf:a] compare:[YTMUShelf nameOf:b]];
    }];
    return keys;
}

@implementation YTMUShelf

+ (instancetype)shelfOf:(NSArray<YTMUTrack *> *)tracks song:(YTMUSongFeatures *(^)(NSString *))song stats:(YTMUListenStats *(^)(NSString *))stats
                 picked:(BOOL (^)(YTMUTrack *))picked canListen:(BOOL)canListen now:(NSTimeInterval)now {
    NSUInteger (^plays)(YTMUTrack *) = ^NSUInteger(YTMUTrack *t) { return MAX(t.playCount, t.videoId ? stats(t.videoId).attended : 0); };
    NSMutableArray<YTMUShelfSong *> *songs = [NSMutableArray array];
    NSMutableDictionary<NSString *, YTMUShelfSong *> *byId = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in [YTMUSongCopies mergeCopies:tracks plays:^NSUInteger(YTMUTrack *c) { return picked(c) ? NSUIntegerMax : plays(c); }]) {
        if (!t.videoId.length) continue;
        YTMUShelfSong *s = [YTMUShelfSong new];
        s.track = t;
        NSUInteger listens = 0; int most = -1;
        BOOL settled = NO;
        for (NSString *vid in [@[t.videoId] arrayByAddingObjectsFromArray:t.otherCopies ?: @[]]) {
            listens += stats(vid).attended;
            byId[vid] = s;
            // What's known of any copy is known of the song.
            YTMUSongFeatures *f = song(vid);
            if (!f) continue;
            if ([YTMULibraryInsights isAnalyzed:f] && (!canListen || f.soundDone)) settled = YES;
            int known = 2 * (YTMUKindName(f) != nil) + 2 * YTMUFeltFor(f) + (f.tempo > 0);
            if (known > most) { most = known; s.features = f; }
        }
        s.plays = MAX(t.playCount, listens);
        s.name = Folded(t.title); s.words = Folded([NSString stringWithFormat:@"%@ %@", t.title ?: @"", t.artist ?: @""]);
        [s findPlaces:settled canListen:canListen now:now];
        [songs addObject:s];
    }
    NSArray<YTMUShelfSong *> *asRead = [songs copy];
    [asRead enumerateObjectsUsingBlock:^(YTMUShelfSong *s, NSUInteger i, BOOL *stop) { s.at = i; }];
    [songs sortUsingComparator:^NSComparisonResult(YTMUShelfSong *a, YTMUShelfSong *b) {
        if (a.plays != b.plays) return a.plays > b.plays ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger x = a.track.likedRank ?: NSUIntegerMax, y = b.track.likedRank ?: NSUIntegerMax;
        if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
        return a.at < b.at ? NSOrderedAscending : NSOrderedDescending;
    }];
    [songs enumerateObjectsUsingBlock:^(YTMUShelfSong *s, NSUInteger i, BOOL *stop) { s.at = i; }];

    YTMUShelf *shelf = [self new];
    shelf.songs = songs;
    shelf.byId = byId;
    shelf.counts = Counts(songs);
    NSMutableDictionary<NSString *, NSMutableArray<YTMUTrack *> *> *copies = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in tracks) {
        YTMUShelfSong *s = byId[t.videoId ?: @""];
        if (!s.track.otherCopies.count) continue;
        NSString *of = s.track.videoId;
        if (!copies[of]) copies[of] = [NSMutableArray array];
        [copies[of] addObject:t];
    }
    shelf.copies = copies;
    // Worth asking about: copies they liked or really play, of songs they haven't picked one of.
    NSMutableArray *doubles = [NSMutableArray array];
    for (YTMUShelfSong *s in songs) {
        NSMutableArray<YTMUTrack *> *some = [NSMutableArray array];
        BOOL settled = NO;
        for (YTMUTrack *t in copies[s.track.videoId]) {
            if (picked(t)) settled = YES;
            if ([t.source isEqualToString:@"liked"] || plays(t) >= kReallyPlayed) [some addObject:t];
        }
        if (some.count > 1 && !settled) [doubles addObject:some];
    }
    shelf.doubles = doubles;
    return shelf;
}

- (NSUInteger)countOf:(NSString *)key { return [self.counts countForObject:key]; }
- (YTMUShelfSong *)songFor:(NSString *)videoId { return self.byId[videoId ?: @""]; }

- (NSArray<YTMUTrack *> *)copiesOf:(YTMUShelfSong *)song { return (song ? self.copies[song.track.videoId] : nil) ?: @[]; }

- (NSString *)noteFor:(YTMUShelfSong *)song in:(NSArray<NSString *> *)keys order:(YTMUShelfOrder)order {
    YTMUSongFeatures *f = song.features;
    NSString *what = nil;
    if ([keys containsObject:@"m:missing"]) {
        NSMutableArray<NSString *> *missing = [NSMutableArray array];
        if (!YTMUKindName(f)) [missing addObject:@"kind"];
        if (!song.felt) [missing addObject:@"feel"];
        if (missing.count) what = [[missing componentsJoinedByString:@" and "] stringByAppendingString:@" not known"];
    } else if (order == YTMUShelfOldest || order == YTMUShelfNewest) {
        if (f.cameOut > 0) what = [NSString stringWithFormat:@"%ld", (long)f.cameOut];
    } else if (f.tempo > 0) {
        what = [NSString stringWithFormat:@"%ld BPM", lround(f.tempo)];
    }
    NSString *artist = song.track.artist.length ? song.track.artist : nil;
    return artist && what ? [NSString stringWithFormat:@"%@ · %@", artist, what] : artist ?: what;
}

- (NSArray<YTMUShelfRow *> *)rowsBy:(YTMUShelfBy)by {
    NSArray<NSString *> *keys = by == YTMUShelfBySpeed ? @[@"s:slow", @"s:medium", @"s:fast"]
        : KeysIn(self.counts, by == YTMUShelfByGenre ? @"g:" : by == YTMUShelfByDecade ? @"d:" : @"l:");
    if (by == YTMUShelfByDecade) keys = [[[keys sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator] allObjects];
    if ([keys containsObject:@"l:none"]) { // not a language: after them
        NSMutableArray *some = [keys mutableCopy];
        [some removeObject:@"l:none"]; [some addObject:@"l:none"];
        keys = some;
    }
    NSUInteger most = 1;
    for (NSString *key in keys) most = MAX(most, [self countOf:key]);
    NSMutableArray<YTMUShelfRow *> *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        NSUInteger count = [self countOf:key];
        if (!count) continue;
        YTMUShelfRow *row = [YTMUShelfRow new];
        row.key = key; row.name = [YTMUShelf nameOf:key]; row.count = count; row.share = (double)count / most;
        [rows addObject:row];
    }
    return rows;
}

- (NSArray<YTMUShelfSong *> *)songsIn:(NSArray<NSString *> *)keys search:(NSString *)text order:(YTMUShelfOrder)order {
    NSSet<NSString *> *all = [NSSet setWithArray:keys ?: @[]];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *w in [Folded(text) componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) if (w.length) [words addObject:w];
    NSMutableArray<YTMUShelfSong *> *out = [NSMutableArray array];
    for (YTMUShelfSong *s in self.songs) {
        if (![all isSubsetOfSet:s.places]) continue;
        BOOL named = YES;
        for (NSString *w in words) if (![s.words containsString:w]) { named = NO; break; }
        if (named) [out addObject:s];
    }
    if (order == YTMUShelfPlayed) return out;
    // Ascending by a number; what has none goes last, and the most played first among equals.
    double (^number)(YTMUShelfSong *) = ^double(YTMUShelfSong *s) {
        double tempo = s.features.tempo; NSInteger year = s.features.cameOut;
        switch (order) {
            case YTMUShelfLiked: return s.track.likedRank ?: [s.places containsObject:@"liked"] ? 1e8 : INFINITY;
            case YTMUShelfSlowest: return tempo > 0 ? tempo : INFINITY;
            case YTMUShelfFastest: return tempo > 0 ? -tempo : INFINITY;
            case YTMUShelfOldest: return year > 0 ? year : INFINITY;
            case YTMUShelfNewest: return year > 0 ? -year : INFINITY;
            default: return 0;
        }
    };
    [out sortUsingComparator:^NSComparisonResult(YTMUShelfSong *a, YTMUShelfSong *b) {
        double x = number(a), y = number(b);
        if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult byName = order == YTMUShelfName ? [a.name compare:b.name] : NSOrderedSame;
        return byName != NSOrderedSame ? byName : a.at < b.at ? NSOrderedAscending : NSOrderedDescending;
    }];
    return out;
}

+ (NSArray<NSString *> *)keysNarrowing:(NSArray<YTMUShelfSong *> *)songs {
    NSCountedSet<NSString *> *counts = Counts(songs);
    NSArray<NSString *> *(^most)(NSString *, NSUInteger) = ^NSArray *(NSString *prefix, NSUInteger n) {
        NSMutableArray *some = [KeysIn(counts, prefix) mutableCopy];
        [some removeObject:@"l:none"];
        return [some subarrayWithRange:NSMakeRange(0, MIN(n, some.count))];
    };
    NSMutableArray<NSString *> *keys = [@[@"liked", @"s:fast", @"s:slow", @"f:happy", @"f:calm", @"f:sad", @"f:wild"] mutableCopy];
    [keys addObjectsFromArray:most(@"l:", 4)];
    [keys addObjectsFromArray:[[[most(@"d:", 4) sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator] allObjects]];
    [keys addObjectsFromArray:most(@"g:", 5)];
    [keys addObjectsFromArray:@[@"w:female", @"w:male", @"l:none"]];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *key in keys) { NSUInteger n = [counts countForObject:key]; if (n && n < songs.count) [out addObject:key]; }
    return out;
}

#pragma mark - Names

+ (NSString *)nameOf:(NSString *)key {
    static NSDictionary<NSString *, NSString *> *names; static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{@"liked": @"Liked", @"s:slow": @"Slow", @"s:medium": @"Medium", @"s:fast": @"Fast", @"l:none": @"No words",
                  @"w:female": @"Sung by women", @"w:male": @"Sung by men", @"w:group": @"Sung by groups",
                  @"f:happy": @"Happy", @"f:sad": @"Sad", @"f:calm": @"Calm", @"f:wild": @"Full of energy",
                  @"m:missing": @"Details missing", @"m:unplayed": @"Liked, never played"};
    });
    if (names[key]) return names[key];
    if (key.length < 3) return key ?: @"";
    NSString *what = [key substringFromIndex:2];
    if ([key hasPrefix:@"c:"]) return YTMUCornerName((YTMUShelfCorner)what.integerValue);
    if ([key hasPrefix:@"d:"]) return [what stringByAppendingString:@"s"];
    if ([key hasPrefix:@"l:"]) return LanguageName(what) ?: what;
    return what;
}

// A kind within a title: "Happy pop songs", but "Happy K-Pop songs".
static NSString *KindInTitle(NSString *kind) {
    if ([kind isEqualToString:@"Film & Game Music"]) return @"film";
    if ([kind hasSuffix:@" film"] || [@[@"K-Pop", @"J-Pop", @"R&B", @"Latin", @"Bollywood", @"Carnatic", @"Sufi"] containsObject:kind]) return kind;
    for (NSString *code in [YTMUVocabulary languageNames]) if ([LanguageName(code) isEqualToString:kind]) return kind;
    return kind.lowercaseString;
}

+ (NSString *)titleOf:(NSArray<NSString *> *)keys {
    if (!keys.count) return @"Your songs";
    for (NSString *key in keys) if ([key hasPrefix:@"m:"]) return [self nameOf:key];
    NSArray<NSString *> *(^in)(NSString *) = ^NSArray *(NSString *prefix) {
        NSMutableArray *some = [NSMutableArray array];
        for (NSString *key in keys) if ([key hasPrefix:prefix]) [some addObject:key];
        return some;
    };
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *key in in(@"c:")) [words addObject:[self nameOf:key].lowercaseString];
    for (NSString *key in in(@"f:")) [words addObject:[key isEqualToString:@"f:wild"] ? @"high-energy" : [self nameOf:key].lowercaseString];
    for (NSString *key in in(@"s:")) [words addObject:[key isEqualToString:@"s:medium"] ? @"medium-speed" : [self nameOf:key].lowercaseString];
    for (NSString *key in in(@"d:")) [words addObject:[key hasPrefix:@"d:19"] ? [[key substringFromIndex:4] stringByAppendingString:@"s"] : [self nameOf:key]];
    NSMutableArray<NSString *> *kinds = [NSMutableArray array];
    for (NSString *key in in(@"g:")) [kinds addObject:KindInTitle([self nameOf:key])];
    for (NSString *key in in(@"l:")) {
        NSString *name = [self nameOf:key];
        BOOL said = [key isEqualToString:@"l:none"];
        for (NSString *kind in kinds) if ([kind hasPrefix:name]) said = YES;
        if (!said) [words addObject:name];
    }
    [words addObjectsFromArray:kinds];
    [words addObject:@"songs"];
    if ([keys containsObject:@"l:none"]) [words addObject:@"without words"];
    for (NSString *key in in(@"w:")) [words addObject:[self nameOf:key].lowercaseString];
    if ([keys containsObject:@"liked"]) [words addObject:@"you liked"];
    NSString *title = [words componentsJoinedByString:@" "];
    return [[title substringToIndex:1].uppercaseString stringByAppendingString:[title substringFromIndex:1]];
}

+ (NSString *)orderName:(YTMUShelfOrder)order {
    return @[@"Most played first", @"Newest likes first", @"By name", @"Slowest first", @"Fastest first", @"Oldest first", @"Newest first"][(NSUInteger)order];
}

@end
