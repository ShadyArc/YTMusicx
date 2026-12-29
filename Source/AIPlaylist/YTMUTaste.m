#import "YTMUTaste.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUGenreEvidence.h"
#import "YTMUSongChecks.h"
#import "YTMUSongCopies.h"

@interface YTMUNever ()
@property (nonatomic, readwrite) YTMUNeverKind kind;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy) NSString *key;               // an artist's or a kind of music's
@property (nonatomic, copy) NSString *videoId, *recording; // a song's
@property (nonatomic, strong) YTMUVibeQuery *read;       // words, as a request would have them
@end
@implementation YTMUNever
@end

static NSString *Norm(NSString *s) { return [YTMUVibeInterpreter normalizedName:s ?: @""] ?: @""; }
static BOOL Said(NSString *name, NSString *text) { NSString *n = Norm(name); return n.length && [YTMUVibeInterpreter normalizedName:n occursIn:text]; }
static NSArray *With(NSArray *list, id one) { return [list containsObject:one] ? list : [(list ?: @[]) arrayByAddingObject:one]; }

// The names requests know a genre of the Library tab by.
static NSString *AskedName(NSString *genre) {
    NSDictionary *names = @{@"Hip-Hop/Rap": @"hip hop", @"Dance/Electronic": @"electronic", @"Alternative/Indie": @"indie", @"R&B": @"r&b", @"Soul & Funk": @"soul",
                            @"Film & Game Music": @"soundtrack", @"Latin": @"latin", @"K-Pop": @"k-pop", @"Indian/Bollywood": @"bollywood"};
    return names[genre] ?: genre.lowercaseString;
}

static BOOL SameGenre(NSString *a, NSString *b) {
    return [a isEqualToString:b] || YTMUGenreMatches(@[a], b) || YTMUGenreMatches(@[b], a);
}

@interface YTMUTasteLean ()
@property (nonatomic, strong) YTMUVibeQuery *query;
@property (nonatomic) YTMUDayPart part;
@property (nonatomic) BOOL feels;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *leanings;
@property (nonatomic, copy) NSDictionary<NSString *, YTMUTasteFact *> *facts;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *known; // worked out already
@end

@interface YTMUTaste ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *leanings;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *names; // of the artists in there
@property (nonatomic, strong) NSMutableArray<YTMUNever *> *rules;
@property (nonatomic, copy) NSArray<YTMUTasteFact *> *facts;
@property (nonatomic, copy) NSDictionary<NSString *, YTMUTasteFact *> *factOf;
@property (nonatomic) NSUInteger factsFrom; // plays there were
@end

@implementation YTMUTaste

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        _factsFrom = NSNotFound;
        [self load];
    }
    return self;
}

#pragma mark - Kept

- (NSString *)path { return [self.place pathFor:@"taste.json"]; }

- (void)load {
    _leanings = [NSMutableDictionary dictionary];
    _names = [NSMutableDictionary dictionary];
    _rules = [NSMutableArray array];
    NSString *path = [self path];
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *lean = json[@"lean"], *names = json[@"names"];
    if ([lean isKindOfClass:[NSDictionary class]]) for (NSString *k in lean)
        if (k.length > 2 && [lean[k] isKindOfClass:[NSNumber class]] && ABS([lean[k] integerValue]) == 1) _leanings[k] = @([lean[k] integerValue]);
    if ([names isKindOfClass:[NSDictionary class]]) for (NSString *k in names) if ([names[k] isKindOfClass:[NSString class]]) _names[k] = names[k];
    for (NSDictionary *d in [json[@"never"] isKindOfClass:[NSArray class]] ? json[@"never"] : @[]) {
        if (![d isKindOfClass:[NSDictionary class]] || ![d[@"name"] isKindOfClass:[NSString class]] || ![d[@"kind"] isKindOfClass:[NSNumber class]]) continue;
        YTMUNever *r = [YTMUNever new];
        r.kind = (YTMUNeverKind)[d[@"kind"] integerValue]; r.name = d[@"name"];
        for (NSString *k in @[@"key", @"videoId", @"recording"]) if ([d[k] isKindOfClass:[NSString class]]) [r setValue:d[k] forKey:k];
        if (r.kind == YTMUNeverWords && !(r.read = [YTMUTaste read:r.name])) continue;
        if (r.kind > YTMUNeverWords || r.kind < YTMUNeverArtist || (r.kind == YTMUNeverSong ? !r.videoId : r.kind != YTMUNeverWords && !r.key)) continue;
        [_rules addObject:r];
    }
}

- (void)save {
    NSString *path = [self path];
    if (!path) return; // signed out
    NSMutableArray *never = [NSMutableArray array];
    for (YTMUNever *r in self.rules) {
        NSMutableDictionary *d = [@{@"kind": @(r.kind), @"name": r.name} mutableCopy];
        for (NSString *k in @[@"key", @"videoId", @"recording"]) if ([r valueForKey:k]) d[k] = [r valueForKey:k];
        [never addObject:d];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"lean": self.leanings, @"names": self.names, @"never": never} options:0 error:nil];
    [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

#pragma mark - More, less, never

+ (NSString *)keyForArtist:(NSString *)name { return [@"a:" stringByAppendingString:Norm(name)]; }

- (YTMUNever *)ruleFor:(NSString *)key {
    for (YTMUNever *r in self.rules) if ([r.key isEqualToString:key]) return r;
    return nil;
}

- (YTMULeaning)leaningOf:(NSString *)key {
    @synchronized (self) {
        return [self ruleFor:key] ? YTMULeaningNever : (YTMULeaning)[self.leanings[key ?: @""] integerValue];
    }
}

- (void)set:(YTMULeaning)leaning for:(NSString *)key name:(NSString *)name {
    if (key.length < 3) return;
    @synchronized (self) {
        YTMUNever *rule = [self ruleFor:key];
        self.leanings[key] = nil;
        self.names[key] = nil;
        if (leaning == YTMULeaningNever) {
            if (!rule) {
                rule = [YTMUNever new];
                rule.kind = [key hasPrefix:@"a:"] ? YTMUNeverArtist : YTMUNeverMusic;
                rule.key = key;
                rule.name = name.length ? name : [YTMUTasteFacts nameOf:key];
                [self.rules addObject:rule];
            }
        } else {
            if (rule) [self.rules removeObject:rule];
            if (leaning != YTMULeaningNormal) { self.leanings[key] = @(leaning); if (name.length) self.names[key] = name; }
        }
        [self save];
    }
}

- (NSArray<NSString *> *)leaningKeys {
    @synchronized (self) { return [self.leanings.allKeys sortedArrayUsingSelector:@selector(compare:)]; }
}

- (NSString *)nameOf:(NSString *)key {
    @synchronized (self) {
        NSString *name = self.names[key ?: @""] ?: [self ruleFor:key].name;
        if (name) return name;
        return [key hasPrefix:@"a:"] ? [key substringFromIndex:2].capitalizedString : [YTMUTasteFacts nameOf:key];
    }
}

- (void)goBack {
    @synchronized (self) {
        [self.leanings removeAllObjects];
        [self.names removeAllObjects];
        [self save];
    }
}

- (NSArray<YTMUNever *> *)never {
    @synchronized (self) { return [self.rules copy]; }
}

// The recording a song that's never to be played is; its artist is in the name it was saved under.
static YTMURecording *RecordingOf(YTMUNever *song) {
    YTMUTrack *t = [YTMUTrack new];
    t.videoId = song.videoId; t.title = song.name;
    t.artist = [song.recording componentsSeparatedByString:@"|"].firstObject;
    return [YTMURecording of:t];
}

- (YTMUNever *)neverFor:(YTMUTrack *)song {
    YTMURecording *asked = [YTMURecording of:song];
    @synchronized (self) {
        for (YTMUNever *r in self.rules) if (r.kind == YTMUNeverSong && [RecordingOf(r) isSameAs:asked]) return r;
    }
    return nil;
}

- (void)neverPlaySong:(YTMUTrack *)song {
    if (!song.videoId.length || !song.title.length) return;
    @synchronized (self) {
        if ([self neverFor:song]) return;
        YTMUNever *r = [YTMUNever new];
        r.kind = YTMUNeverSong; r.name = song.title; r.videoId = song.videoId;
        r.recording = [YTMUSongCopies keyForTitle:song.title artist:song.artist];
        [self.rules addObject:r];
        [self save];
    }
}

- (void)putBack:(YTMUNever *)never {
    @synchronized (self) {
        if (!never || [self.rules containsObject:never]) return;
        [self.rules addObject:never];
        [self save];
    }
}

- (void)allow:(YTMUNever *)never {
    @synchronized (self) {
        [self.rules removeObject:never];
        [self save];
    }
}

#pragma mark - In their own words

static NSString *Bare(NSString *words) {
    NSString *w = [words ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n.,!?;:"]];
    NSRange lead = [w rangeOfString:@"^(?:please\\s+)?(?:(?:never|don'?t|do\\s+not)(?:\\s+ever)?\\s+(?:play|add|use|include|pick|give|want)?|no|not|nothing|without)(?:\\s+(?:me|any|more))*\\s+" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    return lead.location == 0 ? [w substringFromIndex:lead.length] : w;
}

+ (NSArray<NSString *> *)checkable:(NSArray<NSString *> *)all {
    NSMutableArray *terms = [NSMutableArray array];
    for (NSString *t in all) {
        BOOL sentence = ![t hasPrefix:@"about:"] && ([t componentsSeparatedByString:@" "].count > 3 || [t rangeOfString:@"^(?:songs?|music|tracks?|my|your|his|her|their)\\b" options:NSRegularExpressionSearch].location != NSNotFound);
        if (!sentence) [terms addObject:t];
    }
    return terms;
}

// The words as a request reads them, only what they rule out; nil when that's nothing a song can be checked for.
+ (YTMUVibeQuery *)read:(NSString *)words {
    NSString *bare = Bare(words);
    if (!bare.length) return nil;
    YTMUVibeQuery *all = [YTMUVibeInterpreter localInterpret:[@"no " stringByAppendingString:bare] sources:YTMULibrarySourceBoth], *q = [YTMUVibeQuery defaultQuery];
    [YTMUVibeInterpreter applyKnownArtistsTo:all];
    // "Without singing" by "kids" says something else than no singing at all.
    if ([all.vocals isEqualToString:@"instrumental"]) return nil;
    q.excludeArtists = all.excludeArtists; q.excludeGenres = all.excludeGenres; q.excludeLanguages = all.excludeLanguages;
    q.minValence = all.minValence; q.maxEnergy = all.maxEnergy;
    NSArray *terms = [self checkable:all.excludeTerms];
    q.excludeTerms = terms;
    if ([bare rangeOfString:@"\\b(?:explicit|swear\\w*|cuss\\w*|curs\\w*|bad\\s+words|dirty)\\b" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound) q.allowExplicit = NO;
    BOOL says = q.excludeArtists.count || q.excludeGenres.count || q.excludeLanguages.count || terms.count || q.minValence >= 0 || q.maxEnergy >= 0 || !q.allowExplicit;
    return says ? q : nil;
}

- (NSString *)neverPlay:(NSString *)words {
    NSString *bare = Bare(words);
    if (!bare.length) return @"Say what you never want to hear, like “Christmas songs” or “sped-up versions”.";
    YTMUVibeQuery *read = [YTMUTaste read:bare];
    if (!read) {
        YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:[@"no " stringByAppendingString:bare] sources:YTMULibrarySourceBoth];
        if (q.energy >= 0) return @"How slow is too slow differs by song. Set “Slow and calm” to Less instead.";
        return [NSString stringWithFormat:@"Musicx can't tell “%@” about a song. Try an artist, a kind of music, a language, or a word in the title.", bare];
    }
    @synchronized (self) {
        // Just an artist: the same as Never on their page.
        if (read.excludeArtists.count == 1 && !read.excludeGenres.count && !read.excludeTerms.count && !read.excludeLanguages.count && [Norm(bare) isEqualToString:Norm(read.excludeArtists[0])]) {
            [self set:YTMULeaningNever for:[YTMUTaste keyForArtist:read.excludeArtists[0]] name:read.excludeArtists[0]];
            return nil;
        }
        for (YTMUNever *r in self.rules) if (r.kind == YTMUNeverWords && [Norm(r.name) isEqualToString:Norm(bare)]) return nil;
        YTMUNever *r = [YTMUNever new];
        r.kind = YTMUNeverWords; r.read = read;
        r.name = [[bare substringToIndex:1].uppercaseString stringByAppendingString:[bare substringFromIndex:1]];
        [self.rules addObject:r];
        [self save];
    }
    return nil;
}

#pragma mark - For the engine

static BOOL AsksGenre(YTMUVibeQuery *q, NSString *genre) {
    for (NSString *g in q.genres) if (SameGenre(g, genre)) return YES;
    for (NSString *s in q.styles) if (SameGenre(s, genre)) return YES;
    return Said(genre, Norm(q.prompt));
}
static BOOL AsksArtist(YTMUVibeQuery *q, NSString *artist) {
    for (NSArray *names in @[q.artists ?: @[], q.seeds ?: @[]]) for (NSString *a in names) if ([Norm(a) isEqualToString:Norm(artist)]) return YES;
    return Said(artist, Norm(q.prompt));
}
static BOOL AsksTerm(YTMUVibeQuery *q, NSString *term) {
    NSString *t = [term hasPrefix:@"about:"] ? [term substringFromIndex:6] : term, *n = Norm(t);
    for (NSArray *names in @[q.versions ?: @[], q.themes ?: @[], q.styles ?: @[]]) for (NSString *v in names) if ([Norm(v) isEqualToString:n]) return YES;
    NSString *one = n.length > 4 && [n hasSuffix:@"s"] ? [n substringToIndex:n.length - 1] : n;
    NSString *prompt = Norm(q.prompt);
    return Said(n, prompt) || Said(one, prompt) || Said([one stringByAppendingString:@"s"], prompt) || Said([one stringByAppendingString:@"es"], prompt);
}

+ (void)rule:(YTMUVibeQuery *)read outOf:(YTMUVibeQuery *)q asked:(YTMUVibeQuery *)query {
    for (NSString *a in read.excludeArtists) if (!AsksArtist(query, a)) q.excludeArtists = With(q.excludeArtists, a);
    for (NSString *g in read.excludeGenres) if (!AsksGenre(query, g)) q.excludeGenres = With(q.excludeGenres, g);
    for (NSString *l in read.excludeLanguages)
        if (![query.languages containsObject:l] && !Said([YTMUVibeInterpreter languageName:l], Norm(query.prompt))) q.excludeLanguages = With(q.excludeLanguages, l);
    for (NSString *t in read.excludeTerms) if (!AsksTerm(query, t)) q.excludeTerms = With(q.excludeTerms, t);
    if (!read.allowExplicit && !Said(@"explicit", Norm(query.prompt))) q.allowExplicit = NO;
    if (read.minValence >= 0 && !(query.valence >= 0 && query.valence < 0.5)) q.minValence = MAX(q.minValence, read.minValence);
    if (read.maxEnergy >= 0 && query.energy <= read.maxEnergy) q.maxEnergy = q.maxEnergy >= 0 ? MIN(q.maxEnergy, read.maxEnergy) : read.maxEnergy;
}

- (YTMUVibeQuery *)followedBy:(YTMUVibeQuery *)query {
    NSArray<YTMUNever *> *rules = self.never;
    if (!rules.count || !query) return query;
    YTMUVibeQuery *q = [query copy];
    for (YTMUNever *r in rules) {
        YTMUVibeQuery *read = r.kind == YTMUNeverWords ? r.read : [YTMUVibeQuery defaultQuery];
        if (r.kind == YTMUNeverArtist) read.excludeArtists = @[r.name];
        else if (r.kind == YTMUNeverMusic) {
            NSString *what = [r.key substringFromIndex:2];
            if ([r.key hasPrefix:@"l:"]) read.excludeLanguages = @[what]; else if ([r.key hasPrefix:@"g:"]) read.excludeGenres = @[AskedName(what)];
        }
        [YTMUTaste rule:read outOf:q asked:query];
    }
    return q;
}

- (YTMURecordings *)songsLeftOut:(NSString *)prompt {
    YTMURecordings *out = [YTMURecordings new];
    for (YTMUNever *r in self.never) if (r.kind == YTMUNeverSong && !Said(r.name, Norm(prompt))) [out add:RecordingOf(r) as:r];
    return out;
}

- (NSSet<NSString *> *)artistsAt:(YTMULeaning)leaning {
    NSMutableSet *out = [NSMutableSet set];
    @synchronized (self) {
        for (NSString *k in self.leanings) if ([k hasPrefix:@"a:"] && [self.leanings[k] integerValue] == leaning) [out addObject:[k substringFromIndex:2]];
    }
    return out;
}

- (NSArray<YTMUTasteFact *> *)factsWith:(NSArray<NSString *> *)theirs {
    NSArray<NSDictionary *> *plays = [(YTMUListenLog *)[self.place personal:[YTMUListenLog class]] allPlays];
    @synchronized (self) {
        if (self.facts && self.factsFrom == plays.count && !theirs) return self.facts;
        self.facts = [YTMUTasteFacts factsIn:plays songs:^YTMUSongFeatures *(NSString *vid) { return [[YTMUFeatureStore shared] featuresFor:vid]; }
                                      theirs:theirs now:[[NSDate date] timeIntervalSince1970]];
        self.factsFrom = plays.count;
        NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
        for (YTMUTasteFact *f in self.facts) byKey[f.key] = f;
        self.factOf = byKey;
        return self.facts;
    }
}

- (YTMUTasteLean *)leanFor:(YTMUVibeQuery *)query in:(YTMUDayPart)part {
    YTMUTasteLean *lean = [YTMUTasteLean new];
    lean.query = query;
    lean.part = part;
    // The request says how it should feel.
    lean.feels = query.energy < 0 && query.valence < 0 && query.maxEnergy < 0 && query.minValence < 0 && !query.moods.count;
    @synchronized (self) {
        if (!self.facts) [self factsWith:nil];
        lean.leanings = self.leanings;
        lean.facts = self.factOf;
    }
    lean.known = [NSMutableDictionary dictionary];
    return lean;
}

@end

@implementation YTMUTasteLean

- (double)ofKey:(NSString *)key {
    NSNumber *known = self.known[key];
    if (known) return known.doubleValue;
    NSString *what = [key substringFromIndex:2];
    BOOL artist = [key hasPrefix:@"a:"], feel = [key hasPrefix:@"f:"];
    NSInteger set = self.leanings[key].integerValue;
    YTMUTasteFact *fact = set ? nil : self.facts[key];
    double lean = set < 0 ? (artist ? -0.35 : feel ? -0.2 : -0.25) : set > 0 ? (feel ? 0.1 : 0.12)
                : !fact || (fact.goodPart != YTMUDayPartNone && fact.goodPart == self.part) ? 0 : fact.lean;
    // What's asked for isn't held back, nor pushed.
    if (lean != 0 && (artist ? AsksArtist(self.query, what) : feel ? !self.feels : [key hasPrefix:@"l:"] ? [self.query.languages containsObject:what] : AsksGenre(self.query, AskedName(what)))) lean = 0;
    self.known[key] = @(lean);
    return lean;
}

- (double)of:(YTMUSongFeatures *)f artist:(NSString *)artist {
    if (!f || (!self.leanings.count && !self.facts.count)) return 0;
    double sum = artist.length ? [self ofKey:[@"a:" stringByAppendingString:artist]] : 0;
    for (NSString *k in [YTMUTasteFacts kindsOf:f]) sum += [self ofKey:k];
    for (NSString *k in [YTMUTasteFacts feelsOf:f]) sum += [self ofKey:k];
    return MAX(-0.6, MIN(0.3, sum));
}

@end
