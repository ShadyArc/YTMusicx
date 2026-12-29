#import "YTMUSongCopies.h"
#import "YTMUSongName.h"
#import "YTMUSongLanguage.h"

// Lowercase, accents folded, letters and digits only (any script).
static NSString *Fold(NSString *s) {
    NSString *folded = [[s ?: @"" lowercaseString] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];
    NSMutableString *out = [NSMutableString stringWithCapacity:folded.length];
    for (NSUInteger i = 0; i < folded.length; i++) {
        unichar c = [folded characterAtIndex:i];
        if ([keep characterIsMember:c]) [out appendFormat:@"%C", c];
    }
    return out;
}

// "Artist · Album · 2021" or "Artist A, Artist B & C" -> "Artist A"
static NSString *FirstArtist(NSString *artistInfo) {
    NSString *first = [[artistInfo ?: @"" componentsSeparatedByString:@" · "] firstObject] ?: @"";
    for (NSString *sep in @[@", ", @" & ", @" feat. ", @" ft. ", @" x ", @" and "]) {
        NSRange r = [first rangeOfString:sep options:NSCaseInsensitiveSearch];
        if (r.location != NSNotFound && r.location > 0) first = [first substringToIndex:r.location];
    }
    return first;
}

static NSRegularExpression *Regex(NSString *pattern) {
    return [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
}

// Whether a decoration only says how the recording was put up, not which recording it is:
// "Official Music Video", "Lyrics", "Remastered 2011", "HD", "feat. X"…
static BOOL Packaging(NSString *part) {
    static NSRegularExpression *featuring, *words; static dispatch_once_t once;
    dispatch_once(&once, ^{
        featuring = Regex(@"^\\s*(feat\\.?|ft\\.?|featuring|with)(\\s|$)");
        words = Regex(@"\\b(official|music|video|audio|lyrics?|visuali[sz]er|remaster(ed)?|hd|hq|4k|mv|m/v|explicit|clean|album|single|"
                      @"version|radio|edit|original|digital(ly)?|mono|stereo|colou?r|coded|(19|20)\\d\\d)\\b");
    });
    if (!part.length) return YES;
    if ([featuring firstMatchInString:part options:0 range:NSMakeRange(0, part.length)]) return YES;
    NSString *rest = [words stringByReplacingMatchesInString:part options:0 range:NSMakeRange(0, part.length) withTemplate:@""];
    return Fold(rest).length == 0;
}

#pragma mark - Which recording an upload is

static BOOL Has(NSString *text, NSRegularExpression *re) { return text.length && [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil; }
static NSString *Without(NSString *text, NSRegularExpression *re, NSString *instead) { return [re stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:instead]; }
static NSString *Trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n\"'“”‘’,;:.-|/*•"]];
}

static BOOL InLatin(NSString *text) {
    static NSRegularExpression *latin; static dispatch_once_t once;
    dispatch_once(&once, ^{ latin = Regex(@"\\p{Latin}"); });
    return Has(text, latin);
}

// One way to read a title.
@interface YTMUTitleReading : NSObject
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *songs;   // spelled: what may be the song's title, likeliest first
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *asWritten; // those, as written
@property (nonatomic, strong) NSMutableSet<NSString *> *otherwise;      // spelled: the title in another script
@property (nonatomic, strong) NSMutableArray<NSString *> *names;        // who (or which film) the title names
@property (nonatomic, strong) NSMutableArray<NSString *> *unknown;      // brackets that could mean anything
@property (nonatomic, strong) NSMutableSet<NSString *> *version;        // the words that say which version: "live", "dex", "ray", "remix"
@property (nonatomic, copy) NSString *second;                           // "Song - Second | …": what stands there, when it isn't clear which is the song
@end
@implementation YTMUTitleReading
- (instancetype)init {
    if ((self = [super init])) {
        _songs = [NSMutableOrderedSet orderedSet]; _asWritten = [NSMutableDictionary dictionary]; _otherwise = [NSMutableSet set];
        _names = [NSMutableArray array]; _unknown = [NSMutableArray array]; _version = [NSMutableSet set];
    }
    return self;
}
@end

@interface YTMURecording ()
@property (nonatomic, copy) NSString *videoId, *kind, *language;
@property (nonatomic, copy) NSArray<YTMUTitleReading *> *readings;
@property (nonatomic, copy) NSArray<NSString *> *artists; // the channel's, or the song's own
@property (nonatomic) double seconds;
@end

// Words that only say how it was put up.
static NSString *const kPut = @"official|music|video|audio|lyrics?|lyrical|visuali[sz]er|remaster(ed)?|uhd|hd|hq|4k|8k|mv|m/v|explicit|clean|album|single|"
                              @"version|ver|radio|edit|original|digital(ly)?|mono|stereo|colou?r|coded|full|songs?|movie|film|cinema|with|english|subtitles?|subs?|"
                              @"new|latest|free|download|dl|out now|premiere|track|bonus|exclusive|(19|20)\\d\\d";

// The words of a decoration that say which version it is; nil when it isn't about that.
static NSSet<NSString *> *VersionIn(NSString *part) {
    static NSRegularExpression *says, *put, *between; static dispatch_once_t once;
    dispatch_once(&once, ^{
        says = Regex(@"\\b(live|remix\\w*|mash[ -]?ups?|bootleg|mix|edit|version|ver|vip|dub|re-?work|remake|re-?fix|flip|extended|club|acoustic|unplugged|spee?d[ -]?up|slowed|reverb|nightcore|"
                     @"instrumental|karaoke|covers?|covered|demo|reprise|orchestra\\w*|piano|lo[ -]?fi|8d|a ?capp?ella|bass boosted|interlude|intro|outro|skit|theme|title track|title song|female|male|duet|sad|happy|"
                     @"sessions?|concert|tour|unreleased|snippet|teaser|trailer|promo|preview|loop(ed)?|\\d+ hours?|reaction|tutorial|part|pt|vol(ume)?|chapter|dance practice|choreography|performance)\\b"
                     @"|라이브|리믹스|버전|ライブ|リミックス|バージョン");
        put = Regex([NSString stringWithFormat:@"\\boriginal\\s+mix\\b|\\b(%@|mix|the|by|at|and|in)\\b", kPut]);
        between = Regex(@"[^\\p{L}\\p{M}\\p{N}]+");
    });
    BOOL language = YTMULanguageNamed([NSString stringWithFormat:@"(%@)", part]) != nil;
    if (!language && !Has(part, says)) return nil;
    NSMutableSet *words = [NSMutableSet set];
    for (NSString *w in YTMUSplit(Without(part, put, @" "), between)) if (Fold(w).length) [words addObject:Fold(w)];
    if ([words containsObject:@"speed"]) { [words removeObject:@"speed"]; [words addObject:@"sped"]; }
    return words;
}

// Adds what a part in brackets, or one that isn't the song, says.
static void Read(NSString *part, NSString *beside, YTMUTitleReading *into, NSArray<NSString *> *artists) {
    static NSRegularExpression *put, *from, *label, *spaces; static dispatch_once_t once;
    dispatch_once(&once, ^{
        put = Regex([NSString stringWithFormat:@"\\b(%@)\\b", kPut]);
        from = Regex(@"^\\s*(from|feat\\.?|ft\\.?|featuring|with|prod(uced)?\\.?( by)?|music by|directed by|dir\\.?)\\s+(the )?((movie|film|album)\\b)?");
        label = Regex(@"\\b(records?|recordings?|music|entertainment|films?|studios?|productions?|channel|tv|ncs release|release)\\s*$");
        spaces = Regex(@"\\s+");
    });
    NSString *p = Trimmed(part);
    if (!Fold(p).length || !Fold(Without(p, put, @"")).length) return;
    if (Has(p, from)) { // a film, a guest, a producer
        [into.names addObjectsFromArray:YTMUPeopleIn(Trimmed(Without(p, from, @"")))];
        return;
    }
    NSSet *version = VersionIn(p);
    if (version) { [into.version unionSet:version]; return; }
    if (Has(p, label)) return;
    for (NSString *a in artists) if (YTMUSameArtist(a, p)) return;
    if (InLatin(beside) != InLatin(p)) { [into.otherwise addObject:YTMUSpelledTitle(p)]; return; }
    [into.unknown addObject:p];
}

// A piece of a title without the people it features and how it was put up; *marked: only a song would be called
// that ("Vaa Nilave Video Song", "Glass Harbour Lyrics").
static NSString *Plain(NSString *piece, YTMUTitleReading *into, BOOL *marked) {
    static NSRegularExpression *featuring, *put, *film, *official, *version; static dispatch_once_t once;
    dispatch_once(&once, ^{
        featuring = Regex(@"\\s+(feat\\.?|ft\\.?|featuring)\\s+(.*)$");
        put = Regex(@"(\\s+(official|full|music|lyrics?|lyrical|video|audio|songs?|with|uhd|hd|hq|4k|8k|mv|m/v|visuali[sz]er|free|download|dl|tamil|telugu|hindi|sinhala|malayalam|kannada|english|punjabi))+\\s*$");
        film = Regex(@"\\s+(movie|film|album|cinema)(\\s+(songs?|video|jukebox|ost))*\\s*$");
        official = Regex(@"\\b(official|music|free|download|dl)\\b");
        version = Regex(@"(\\s+(dj|the|live|remix|mash[ -]?up|bootleg|spee?d[ -]?up|slowed|reverb|and|[&+x]|nightcore|acoustic|instrumental|karaoke|cover|extended|club|mix|8d|lo-?fi))*"
                        @"\\s+(live|remix|mash[ -]?up|bootleg|spee?d[ -]?up|slowed|reverb|nightcore|acoustic|instrumental|karaoke|cover|extended( mix)?|club mix)\\s*$");
    });
    NSString *t = Trimmed(piece);
    NSTextCheckingResult *with = [featuring firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (with) {
        [into.names addObjectsFromArray:YTMUPeopleIn(Trimmed([t substringWithRange:[with rangeAtIndex:2]]))];
        t = Trimmed([t substringToIndex:with.range.location]);
    }
    if (Has(t, film)) { [into.names addObject:Trimmed(Without(t, film, @""))]; return @""; }
    NSRange end = [put rangeOfFirstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (end.location != NSNotFound && Fold([t substringToIndex:end.location]).length) {
        *marked = !Has([t substringWithRange:end], official);
        t = Trimmed([t substringToIndex:end.location]);
    }
    end = [version rangeOfFirstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (end.location != NSNotFound && Fold([t substringToIndex:end.location]).length) {
        [into.version unionSet:VersionIn([t substringWithRange:end]) ?: [NSSet set]];
        t = Trimmed([t substringToIndex:end.location]);
    }
    return t;
}

static YTMUTitleReading *ReadingOf(NSArray<NSString *> *pieces, NSArray<NSString *> *marks, NSArray<NSString *> *brackets, NSArray<NSString *> *artists) {
    static NSRegularExpression *put, *version; static dispatch_once_t once;
    dispatch_once(&once, ^{
        put = Regex([NSString stringWithFormat:@"\\b(%@|tamil|telugu|hindi|sinhala|malayalam|kannada|punjabi)\\b", kPut]);
        version = Regex(@"\\b(live|remix\\w*|mash[ -]?up|bootleg|spee?d[ -]?up|slowed|nightcore|acoustic|instrumental|karaoke|cover|extended|unplugged|reprise|lo[ -]?fi|8d)\\b");
    });
    YTMUTitleReading *r = [YTMUTitleReading new];
    NSMutableArray<NSString *> *left = [NSMutableArray array], *before = [NSMutableArray array];
    NSString *sure = nil;
    for (NSUInteger i = 0; i < pieces.count; i++) {
        BOOL dashed = [marks[i] isEqualToString:@"-"];
        if (!Fold(Without(pieces[i], put, @"")).length && (i || pieces.count > 1)) { // "Vaa Nilave - Video Song | …": it's Vaa Nilave's
            if (dashed && left.count == 1 && i == 1 && !sure) sure = left[0];
            continue;
        }
        BOOL marked = NO;
        NSString *plain = Plain(pieces[i], r, &marked);
        if (!Fold(plain).length) continue;
        if (left.count && Has(plain, version)) { [r.version unionSet:VersionIn(plain) ?: [NSSet set]]; continue; }
        if (left.count && InLatin(plain) != InLatin(left[0])) { [r.otherwise addObject:YTMUSpelledTitle(plain)]; continue; }
        if (marked && pieces.count > 1 && !sure) {
            BOOL artist = NO;
            for (NSString *a in artists) if (YTMUSameArtist(a, plain)) artist = YES;
            if (!artist) sure = plain;
        }
        [left addObject:plain]; [before addObject:marks[i]];
    }
    NSMutableArray<NSString *> *songs = [NSMutableArray array];
    if (sure) [songs addObject:sure];
    else {
        BOOL two = left.count > 1 && [before[1] isEqualToString:@"-"]; // "Artist - Song", "Song - Artist", "Film - Song"
        for (NSUInteger i = 0; i < MIN(left.count, two ? 2 : 1); i++) {
            BOOL artist = NO;
            if (left.count > 1) for (NSString *a in artists) if (YTMUSameArtist(a, left[i])) artist = YES;
            if (!artist) [songs addObject:left[i]];
        }
        if (!songs.count && left.count) [songs addObject:left.lastObject]; // "Mira Sol - Mira Sol"
        if (two && songs.count == 2) r.second = left[1];
    }
    for (NSString *s in songs) {
        NSString *k = YTMUSpelledTitle(s);
        if (!k.length) continue;
        [r.songs addObject:k]; r.asWritten[k] = s;
    }
    for (NSString *p in left) if (songs.count > 1 || ![songs containsObject:p]) {
        [r.names addObject:p];
        NSArray *people = YTMUPeopleIn(p);
        if (people.count > 1) [r.names addObjectsFromArray:people];
    }
    for (NSString *b in brackets) Read(b, songs.firstObject ?: @"", r, artists);
    if (!r.songs.count) for (NSString *b in r.unknown.copy) { // all of the title stood in brackets
        NSString *k = YTMUSpelledTitle(b);
        if (k.length) { [r.songs addObject:k]; r.asWritten[k] = b; }
        [r.unknown removeObject:b];
    }
    return r;
}

static NSArray<YTMUTitleReading *> *ReadingsOf(NSString *title, NSArray<NSString *> *artists) {
    static NSRegularExpression *groups, *dash, *bar, *lead, *by; static dispatch_once_t once;
    dispatch_once(&once, ^{
        groups = Regex(@"[\\(\\[【]([^\\)\\]】]*)[\\)\\]】]");
        dash = Regex(@"\\s+[-–—~•·]+\\s*|-\\s+|[–—]"); bar = Regex(@"\\s*[|｜]+\\s*|\\s+//+\\s+");
        lead = Regex([NSString stringWithFormat:@"^\\s*((%@)\\s*)+[:|-]\\s*", kPut]);
        by = Regex(@"^(.*\\S)\\s+by\\s+(\\S.*)$");
    });
    NSString *t = title ?: @"";
    NSMutableArray<NSString *> *brackets = [NSMutableArray array];
    for (NSTextCheckingResult *m in [groups matchesInString:t options:0 range:NSMakeRange(0, t.length)]) [brackets addObject:[t substringWithRange:[m rangeAtIndex:1]]];
    t = Without(Without(t, groups, @" "), lead, @"");
    NSMutableArray<NSString *> *pieces = [NSMutableArray array], *marks = [NSMutableArray array];
    for (NSString *b in YTMUSplit(t, bar)) {
        NSString *mark = @"|";
        for (NSString *p in YTMUSplit(b, dash)) {
            if (!Trimmed(p).length) continue;
            [pieces addObject:p]; [marks addObject:mark];
            mark = @"-";
        }
    }
    NSRange colon = pieces.count == 1 ? [t rangeOfString:@": "] : NSMakeRange(NSNotFound, 0);
    if (colon.location != NSNotFound) for (NSString *a in artists) if (YTMUSameArtist(a, [t substringToIndex:colon.location])) { // "Mira Sol: Glass Harbour"
        pieces = [@[[t substringToIndex:colon.location], [t substringFromIndex:NSMaxRange(colon)]] mutableCopy]; marks = [@[@"|", @"-"] mutableCopy];
        break;
    }
    NSMutableArray<YTMUTitleReading *> *out = [NSMutableArray arrayWithObject:ReadingOf(pieces, marks, brackets, artists)];
    NSTextCheckingResult *who = pieces.count == 1 ? [by firstMatchInString:t options:0 range:NSMakeRange(0, t.length)] : nil;
    if (who) [out addObject:ReadingOf(@[[t substringWithRange:[who rangeAtIndex:1]], [t substringWithRange:[who rangeAtIndex:2]]], @[@"|", @"|"], brackets, artists)];
    return out;
}

@implementation YTMURecording

+ (instancetype)of:(YTMUTrack *)t {
    static NSMutableDictionary<NSString *, NSArray *> *known; static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSMutableDictionary dictionary]; });
    YTMURecording *r = [self new];
    r.videoId = t.videoId; r.kind = t.kind; r.seconds = t.duration;
    NSString *key = [NSString stringWithFormat:@"%@\n%@", t.title ?: @"", t.artist ?: @""];
    NSArray *read;
    @synchronized (known) { read = known[key]; }
    if (!read) {
        NSString *first = [t.artist ?: @"" componentsSeparatedByString:@" · "].firstObject ?: @"";
        NSArray *people = YTMUPeopleIn(first);
        if (people.count > 1) people = [people arrayByAddingObject:first]; // "Earth, Wind & Fire"
        read = @[people, Fold(t.title).length ? ReadingsOf(t.title, people) : @[], YTMULanguageNamed(t.title) ?: @""];
        @synchronized (known) {
            if (known.count > 8000) [known removeAllObjects];
            known[key] = read;
        }
    }
    r.artists = read[0]; r.readings = read[1]; r.language = read[2];
    return r;
}

- (NSArray<NSString *> *)names {
    YTMUTitleReading *r = self.readings.firstObject;
    return [r.version containsObject:@"cover"] || [r.version containsObject:@"covered"] || [r.version containsObject:@"covers"] ? @[] : r.names ?: @[];
}

static BOOL AnyOf(NSArray<NSString *> *names, NSString *name) {
    for (NSString *n in names) if (YTMUSameArtist(n, name)) return YES;
    return NO;
}

// The other one may still be called something else than what they share: "Film - One Song", "Film - Another".
static BOOL SaysMore(YTMUTitleReading *a, NSString *shared, YTMUTitleReading *b, NSArray<NSString *> *theirs) {
    for (NSString *s in a.songs)
        if (![s isEqualToString:shared] && ![b.songs containsObject:s] && !AnyOf(b.names, a.asWritten[s]) && !AnyOf(theirs, a.asWritten[s])) return YES;
    return NO;
}

// Brackets the other one doesn't explain.
static BOOL Unexplained(YTMUTitleReading *a, YTMUTitleReading *b, NSArray<NSString *> *theirs) {
    for (NSString *u in a.unknown) if (!AnyOf(b.unknown, u) && !AnyOf(b.names, u) && !AnyOf(theirs, u)) return YES;
    return NO;
}

- (BOOL)isSameAs:(YTMURecording *)other {
    if (!other) return NO;
    if (self.videoId.length && [self.videoId isEqualToString:other.videoId]) return YES;
    if (self.language.length && other.language.length && ![self.language isEqualToString:other.language]) return NO;
    double apart = self.seconds > 0 && other.seconds > 0 ? fabs(self.seconds - other.seconds) : INFINITY;
    // Two songs of one name by one artist, far apart in length: an album's intro and the next one's.
    if (isfinite(apart) && apart > 20 && apart > .2 * MAX(self.seconds, other.seconds) && [self.kind isEqualToString:@"song"] && [other.kind isEqualToString:@"song"]) return NO;
    for (YTMUTitleReading *a in self.readings) for (YTMUTitleReading *b in other.readings)
        if ([self reading:a is:b of:other apart:apart]) return YES;
    return NO;
}

- (BOOL)reading:(YTMUTitleReading *)a is:(YTMUTitleReading *)b of:(YTMURecording *)other apart:(double)apart {
    NSMutableSet *shared = [NSMutableSet setWithSet:a.otherwise];
    [shared addObjectsFromArray:a.songs.array];
    NSMutableSet *theirs = [NSMutableSet setWithSet:b.otherwise];
    [theirs addObjectsFromArray:b.songs.array];
    [shared intersectSet:theirs];
    if (![a.version isEqualToSet:b.version]) // "(Remix)" and "(Dex Ray Remix)", equally long
        if (!(apart <= 2 && a.version.count && b.version.count && ([a.version isSubsetOfSet:b.version] || [b.version isSubsetOfSet:a.version]))) return NO;
    BOOL moreA = Unexplained(a, b, other.artists), moreB = Unexplained(b, a, self.artists);
    if ((moreA && moreB) || ((moreA || moreB) && apart > 3)) return NO;
    for (NSString *song in shared) {
        BOOL script = ![a.songs containsObject:song] || ![b.songs containsObject:song];
        if (!script && SaysMore(a, song, b, other.artists) && SaysMore(b, song, a, self.artists)) continue;
        if ([self song:song of:a by:self.artists is:b by:other.artists apart:apart]) return YES;
        // Only its name, but that's long enough, one is the other's video, and they last as long.
        BOOL video = ([self.kind isEqualToString:@"song"] && [other.kind isEqualToString:@"video"]) || ([self.kind isEqualToString:@"video"] && [other.kind isEqualToString:@"song"]);
        if (video && apart <= 2 && song.length >= 12) return YES;
    }
    return NO;
}

// Whether somebody named with the one is named with the other, besides what the song is called.
- (BOOL)song:(NSString *)song of:(YTMUTitleReading *)a by:(NSArray<NSString *> *)byA is:(YTMUTitleReading *)b by:(NSArray<NSString *> *)byB apart:(double)apart {
    // A channel that puts up everybody's songs doesn't tell two of them apart.
    BOOL both = a.names.count && b.names.count;
    for (int i = 0; i < 2; i++) for (NSString *x in i ? byA : a.names) {
        if ([YTMUSpelledTitle(x) isEqualToString:song]) continue;
        for (int j = 0; j < 2; j++) for (NSString *y in j ? byB : b.names) {
            if ((i && j && both) || [YTMUSpelledTitle(y) isEqualToString:song] || !YTMUSameArtist(x, y)) continue;
            // "Film - Song | Singer": the singer's song "Film" isn't this one, unless it's as long.
            if (apart > 3 && ((!i && [self song:song isFilmOf:a beside:x]) || (!j && [self song:song isFilmOf:b beside:y]))) continue;
            return YES;
        }
    }
    return NO;
}

- (BOOL)song:(NSString *)song isFilmOf:(YTMUTitleReading *)r beside:(NSString *)name {
    return r.second && [r.songs.firstObject isEqualToString:song] && !YTMUSameArtist(r.second, name) && !AnyOf(YTMUPeopleIn(r.second), name);
}

@end

@interface YTMURecordings ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSArray *> *> *bySong; // spelled -> [recording, what, place]
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray *> *byId;
@property (nonatomic) NSUInteger count;
@end

@implementation YTMURecordings

- (instancetype)init {
    if ((self = [super init])) { _bySong = [NSMutableDictionary dictionary]; _byId = [NSMutableDictionary dictionary]; }
    return self;
}

+ (instancetype)with:(NSArray<YTMUTrack *> *)tracks {
    YTMURecordings *all = [self new];
    for (YTMUTrack *t in tracks) [all add:[YTMURecording of:t] as:t];
    return all;
}

static NSSet<NSString *> *SongsOf(YTMURecording *r) {
    NSMutableSet *songs = [NSMutableSet set];
    for (YTMUTitleReading *one in r.readings) { [songs addObjectsFromArray:one.songs.array]; [songs unionSet:one.otherwise]; }
    return songs;
}

- (void)add:(YTMURecording *)r as:(id)what {
    if (!r || !what) return;
    NSArray *entry = @[r, what, @(self.count++)];
    if (r.videoId.length && !self.byId[r.videoId]) self.byId[r.videoId] = entry;
    for (NSString *song in SongsOf(r)) {
        if (!self.bySong[song]) self.bySong[song] = [NSMutableArray array];
        [self.bySong[song] addObject:entry];
    }
}

- (NSArray *)findAll:(YTMURecording *)r {
    if (!r || !self.count) return @[];
    NSMutableDictionary<NSNumber *, id> *found = [NSMutableDictionary dictionary];
    NSArray *same = r.videoId.length ? self.byId[r.videoId] : nil;
    if (same) found[same[2]] = same[1];
    for (NSString *song in SongsOf(r))
        for (NSArray *entry in self.bySong[song]) if (!found[entry[2]] && [r isSameAs:entry[0]]) found[entry[2]] = entry[1];
    return [found objectsForKeys:[found.allKeys sortedArrayUsingSelector:@selector(compare:)] notFoundMarker:[NSNull null]];
}

- (id)find:(YTMURecording *)r {
    if (!self.count) return nil;
    NSArray *same = r.videoId.length ? self.byId[r.videoId] : nil;
    return same ? same[1] : [self findAll:r].firstObject;
}

@end

@implementation YTMUSongCopies

+ (BOOL)isPackaging:(NSString *)part { return Packaging(part); }

+ (NSString *)decorationsOf:(NSString *)title artist:(NSString *)artist base:(NSString **)base {
    static NSRegularExpression *groups; static dispatch_once_t once;
    dispatch_once(&once, ^{ groups = [NSRegularExpression regularExpressionWithPattern:@"[\\(\\[]([^\\)\\]]*)[\\)\\]]" options:0 error:nil]; });
    return [[self partsOf:title artist:artist base:base groups:groups] componentsJoinedByString:@" "];
}

+ (NSString *)versionOf:(NSString *)title artist:(NSString *)artist {
    static NSRegularExpression *remix; static dispatch_once_t once; // "Song DJ Remix", "Song Remix | Sinhala DJ"
    dispatch_once(&once, ^{ remix = [NSRegularExpression regularExpressionWithPattern:@"\\S\\s+(?:dj\\s+)?(?:remix|mash[ -]?up|bootleg)\\s*(?:$|[|/])" options:NSRegularExpressionCaseInsensitive error:nil]; });
    NSString *said = [self decorationsOf:title artist:artist base:NULL], *t = title ?: @"";
    if ([remix firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) said = [said stringByAppendingString:@" remix"];
    return YTMUVersionWords(said);
}

+ (NSArray<NSString *> *)partsOf:(NSString *)title artist:(NSString *)artist base:(NSString **)base groups:(NSRegularExpression *)groups {
    NSString *t = title ?: @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableString *plain = [NSMutableString string];
    NSUInteger at = 0;
    for (NSTextCheckingResult *m in [groups matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        [plain appendString:[t substringWithRange:NSMakeRange(at, m.range.location - at)]];
        [parts addObject:[t substringWithRange:[m rangeAtIndex:1]]];
        at = NSMaxRange(m.range);
    }
    [plain appendString:[t substringFromIndex:at]];
    NSString *rest = plain;
    NSRange first = [rest rangeOfString:@" - "];
    NSString *who = Fold(artist);
    if (first.location != NSNotFound && who.length && [Fold([rest substringToIndex:first.location]) containsString:who])
        rest = [rest substringFromIndex:NSMaxRange(first)];
    NSRange dash = [rest rangeOfString:@" - " options:NSBackwardsSearch];
    if (dash.location != NSNotFound && dash.location > 0) {
        [parts addObject:[rest substringFromIndex:NSMaxRange(dash)]];
        rest = [rest substringToIndex:dash.location];
    }
    if (base) *base = [rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return parts;
}

+ (NSString *)keyForTitle:(NSString *)title artist:(NSString *)artistInfo {
    static NSRegularExpression *groups, *featuring; static dispatch_once_t once;
    dispatch_once(&once, ^{
        groups = [NSRegularExpression regularExpressionWithPattern:@"[\\(\\[]([^\\)\\]]*)[\\)\\]]" options:0 error:nil];
        featuring = Regex(@"\\s+(feat\\.?|ft\\.?|featuring)\\s.*$");
    });
    if (!Fold(title).length) return @"";
    NSString *artist = FirstArtist(artistInfo), *base = nil;
    NSArray<NSString *> *parts = [self partsOf:title artist:artist base:&base groups:groups];
    base = [featuring stringByReplacingMatchesInString:base options:0 range:NSMakeRange(0, base.length) withTemplate:@""];
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *p in parts) if (!Packaging(p)) [kept addObject:Fold(p)];
    [kept sortUsingSelector:@selector(compare:)];
    NSString *name = Fold(base).length ? Fold(base) : Fold(title);
    return [NSString stringWithFormat:@"%@|%@|%@", Fold(artist), name, [kept componentsJoinedByString:@" "]];
}

static int KindRank(YTMUTrack *t) {
    return [t.kind isEqualToString:@"song"] ? 2 : t.kind ? 0 : 1;
}

+ (NSArray<YTMUTrack *> *)mergeCopies:(NSArray<YTMUTrack *> *)tracks plays:(NSUInteger (^)(YTMUTrack *))plays {
    NSMutableArray<NSMutableArray<YTMUTrack *> *> *groups = [NSMutableArray array];
    YTMURecordings *known = [YTMURecordings new];
    for (YTMUTrack *t in tracks ?: @[]) {
        YTMURecording *r = [YTMURecording of:t];
        NSMutableArray<YTMUTrack *> *g = nil;
        for (YTMUTrack *copy in [known findAll:r]) {
            NSMutableArray *with = nil;
            for (NSMutableArray *one in groups) if ([one indexOfObjectIdenticalTo:copy] != NSNotFound) { with = one; break; }
            if (!g) g = with;
            else if (with != g) { [g addObjectsFromArray:with]; [groups removeObjectIdenticalTo:with]; } // this one shows that those are one too
        }
        if (g) [g addObject:t];
        else [groups addObject:[NSMutableArray arrayWithObject:t]];
        [known add:r as:t];
    }
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray arrayWithCapacity:groups.count];
    for (NSArray<YTMUTrack *> *g in groups) {
        if (g.count == 1) { [out addObject:g[0]]; continue; }
        YTMUTrack *best = g[0];
        NSUInteger bestPlays = plays ? plays(best) : best.playCount;
        for (YTMUTrack *t in g) {
            NSUInteger p = plays ? plays(t) : t.playCount;
            if (p > bestPlays || (p == bestPlays && KindRank(t) > KindRank(best))) { best = t; bestPlays = p; }
        }
        YTMUTrack *named = best;
        for (YTMUTrack *t in g) if (KindRank(named) < 2 && KindRank(t) == 2) named = t;
        YTMUTrack *m = [YTMUTrack new];
        m.videoId = best.videoId; m.title = named.title; m.artist = named.artist; m.kind = best.kind; m.markedExplicit = best.markedExplicit;
        m.source = best.source; m.duration = best.duration;
        NSMutableArray<NSString *> *others = [NSMutableArray array];
        for (YTMUTrack *t in g) {
            m.playCount += t.playCount;
            if (t.recentRank && (!m.recentRank || t.recentRank < m.recentRank)) m.recentRank = t.recentRank;
            if (t.replayRank && (!m.replayRank || t.replayRank < m.replayRank)) m.replayRank = t.replayRank;
            if ([t.source isEqualToString:@"liked"]) {
                m.source = @"liked";
                if (t.likedRank && (!m.likedRank || t.likedRank < m.likedRank)) m.likedRank = t.likedRank;
                m.likedSince = MAX(m.likedSince, t.likedSince);
            }
            m.unlikedAt = MAX(m.unlikedAt, t.unlikedAt);
            if (!m.duration) m.duration = t.duration;
            if (t != best && t.videoId.length) [others addObject:t.videoId];
            for (NSString *o in t.otherCopies ?: @[]) [others addObject:o];
        }
        if ([m.source isEqualToString:@"liked"]) m.unlikedAt = 0; // still liked as another copy
        m.otherCopies = others;
        [out addObject:m];
    }
    return out;
}

@end
