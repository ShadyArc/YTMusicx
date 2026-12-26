#import "YTMUSongFeatures.h"
#import "YTMUListenGate.h"
#import "YTMUSongCopies.h"
#import "YTMUSongFixes.h"
#import "YTMUSongLanguage.h"
#import "YTMUSongAudio.h"
#import <NaturalLanguage/NaturalLanguage.h>
#import "YTMUAIClient.h"
#import "YTMUSoundModel.h"
#import "MusicModel/mx_change.h"
#import "../Musicx/MXPrefs.h"

static NSString *const kUserAgent = @"MaxMusic-AIPlaylist/1.0 (https://github.com/Mark02-2012/MaxMusic)";
static const NSInteger kFeatureVersion = 1;

#pragma mark - Small helpers

static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

static NSString *PrimaryArtist(NSString *artistInfo) {
    // "Artist · Album · 2021" or "Artist A, Artist B & C" -> "Artist"
    NSString *first = [[artistInfo componentsSeparatedByString:@" · "] firstObject] ?: @"";
    for (NSString *sep in @[@", ", @" & ", @" feat. ", @" ft. ", @" x ", @" and "]) {
        NSRange r = [first rangeOfString:sep options:NSCaseInsensitiveSearch];
        if (r.location != NSNotFound && r.location > 0) first = [first substringToIndex:r.location];
    }
    return [first stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// "Song Name (Official Video) [Remastered]" -> "Song Name"
static NSString *CleanTitle(NSString *title) {
    NSString *t = title ?: @"";
    t = [t stringByReplacingOccurrencesOfString:@"\\s*[\\(\\[][^\\)\\]]*(official|video|audio|lyric|remaster|visualizer|live|version|hd|4k)[^\\)\\]]*[\\)\\]]"
                                     withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, t.length)];
    NSRange feat = [t rangeOfString:@" (feat" options:NSCaseInsensitiveSearch];
    if (feat.location != NSNotFound) t = [t substringToIndex:feat.location];
    return [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static NSString *Normalize(NSString *s) {
    NSString *folded = [[s ?: @"" lowercaseString] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSMutableString *out = [NSMutableString string];
    [folded enumerateSubstringsInRange:NSMakeRange(0, folded.length) options:NSStringEnumerationByComposedCharacterSequences
                            usingBlock:^(NSString *c, NSRange r, NSRange er, BOOL *stop) {
        if ([c rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].location != NSNotFound) [out appendString:c];
    }];
    return out;
}

// A title's decorations, joined (see YTMUSongCopies).
static NSString *Decorations(NSString *title, NSString *artist, NSString **base) {
    return [YTMUSongCopies decorationsOf:title artist:artist base:base];
}

// The words in text that mean another recording of a song, in a fixed order:
// "live", "remix", "live acoustic"… "" when there are none. "Remastered", "radio
// edit", "feat." and the like are the same recording, or close enough.
static NSString *VersionWords(NSString *text) {
    static NSArray<NSArray *> *words; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *w = [NSMutableArray array];
        for (NSArray *pair in @[@[@"live", @"\\blive\\b"], @[@"remix", @"\\bremix"], @[@"acoustic", @"\\bacoustic\\b"],
                                @[@"sped up", @"\\bspee?d[ -]?up\\b"], @[@"slowed", @"\\bslowed\\b"], @[@"nightcore", @"\\bnightcore\\b"],
                                @[@"instrumental", @"\\binstrumental\\b"], @[@"karaoke", @"\\bkaraoke\\b"], @[@"cover", @"\\bcover\\b"],
                                @[@"unplugged", @"\\bunplugged\\b"], @[@"demo", @"\\bdemo\\b"], @[@"reprise", @"\\breprise\\b"],
                                @[@"orchestral", @"\\borchestra"], @[@"piano", @"\\bpiano\\b"], @[@"lofi", @"\\blo[ -]?fi\\b"],
                                @[@"8d", @"\\b8d\\b"], @[@"a cappella", @"\\ba ?capp?ella\\b"]]) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pair[1] options:NSRegularExpressionCaseInsensitive error:nil];
            if (re) [w addObject:@[pair[0], re]];
        }
        words = w;
    });
    if (!text.length) return @"";
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    for (NSArray *w in words)
        if ([(NSRegularExpression *)w[1] firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) [found addObject:w[0]];
    return [found componentsJoinedByString:@" "];
}

// Whether Deezer's length (seconds, a number) and the song's own (0 = unknown) are
// too far apart to be the same recording: more than max(10 s, 8%).
static BOOL LengthsDiffer(id deezerSeconds, NSUInteger seconds) {
    NSInteger other = [deezerSeconds isKindOfClass:[NSNumber class]] ? [deezerSeconds integerValue] : 0;
    return seconds && other > 0 && fabs((double)other - (double)seconds) > MAX(10.0, 0.08 * seconds);
}

static NSString *EncParam(NSString *s) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@"-._~"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

// Per-host pacing so we stay well inside each service's limits.
static void Pace(NSString *host, NSTimeInterval minInterval) {
    static NSMutableDictionary<NSString *, NSDate *> *next;
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ next = [NSMutableDictionary dictionary]; lock = [NSObject new]; });
    NSTimeInterval wait = 0;
    @synchronized (lock) {
        NSDate *now = [NSDate date];
        NSDate *slot = next[host] && [next[host] compare:now] == NSOrderedDescending ? next[host] : now;
        wait = [slot timeIntervalSinceDate:now];
        next[host] = [slot dateByAddingTimeInterval:minInterval];
    }
    if (wait > 0) [NSThread sleepForTimeInterval:wait];
}

static id GetJSON(NSString *urlString, NSTimeInterval paceInterval, NSInteger *statusOut) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return nil;
    Pace(url.host, paceInterval);
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 15;
    [req setValue:kUserAgent forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    __block NSData *data = nil; __block NSInteger status = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) status = ((NSHTTPURLResponse *)r).statusCode;
        else if (e) status = [e.domain isEqualToString:NSURLErrorDomain] ? e.code : NSURLErrorUnknown;
        dispatch_semaphore_signal(sem);
    }] resume];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC))) {
        if (statusOut) *statusOut = NSURLErrorTimedOut;
        return nil;
    }
    if (statusOut) *statusOut = status; // an HTTP status, or (0 or less) the reason there was none
    if (!data || status < 200 || status >= 300) return nil;
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

// Whether a service answered. "Nothing found" is an answer; no answer leaves the song to
// be looked up again later, so a song is never saved as not found for want of a network.
typedef NS_ENUM(NSInteger, YTMUAnswer) {
    YTMUAnswered,  // including "nothing found"
    YTMUNoAnswer,  // a timeout, or a service that's down or too busy: try this song again later
    YTMUDropped,   // the connection dropped, as when going from Wi-Fi to mobile data: again in a moment, not the song's fault
    YTMUOffline,   // no network at all: try again later, and look nothing more up this run
};
static YTMUAnswer AnswerFor(NSInteger status) {
    if (status <= 0) {
        if (status == NSURLErrorNetworkConnectionLost) return YTMUDropped;
        NSArray *offline = @[@(NSURLErrorNotConnectedToInternet), @(NSURLErrorDataNotAllowed),
                             @(NSURLErrorInternationalRoamingOff), @(NSURLErrorCallIsActive)];
        return [offline containsObject:@(status)] ? YTMUOffline : YTMUNoAnswer;
    }
    return status == 429 || status >= 500 ? YTMUNoAnswer : YTMUAnswered;
}
static const NSInteger kMaxLookupTries = 3; // lookups in a row with no answer before a song is given up on

// What a song can be called elsewhere: a title and who it's by. An upload often says both in its title, either way
// round ("Artist - Song", "Song | Film | Artist"), and has a channel's name where the artist goes.
@interface YTMUSongName : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray<NSString *> *artists;
@property (nonatomic) BOOL split; // read out of the title: only a whole match counts
@end
@implementation YTMUSongName
+ (instancetype)title:(NSString *)title artists:(NSArray<NSString *> *)artists split:(BOOL)split {
    YTMUSongName *n = [self new];
    n.title = title; n.artists = artists; n.split = split;
    return n;
}
@end

static NSArray<NSString *> *Pieces(NSString *text, NSArray<NSString *> *between) {
    NSString *all = text ?: @"";
    for (NSString *sep in between) all = [all stringByReplacingOccurrencesOfString:sep withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, all.length)];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in [all componentsSeparatedByString:@"\n"]) {
        NSString *piece = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (piece.length) [out addObject:piece];
    }
    return out;
}

static NSArray<YTMUSongName *> *NamesOf(YTMUSongFeatures *f) {
    NSMutableOrderedSet<NSString *> *artists = [NSMutableOrderedSet orderedSet];
    if (f.artist.length) [artists addObject:f.artist];
    [artists addObjectsFromArray:Pieces([f.credited componentsSeparatedByString:@" · "].firstObject, @[@", ", @" & ", @" feat. ", @" ft. ", @" and "])];
    NSMutableArray<YTMUSongName *> *names = [NSMutableArray arrayWithObject:[YTMUSongName title:f.title ?: @"" artists:artists.array split:NO]];
    NSArray<NSString *> *parts = Pieces(f.title, @[@" - ", @" – ", @" — ", @" | "]);
    if (parts.count > 1) {
        NSArray *rest = [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)];
        [names addObject:[YTMUSongName title:parts[1] artists:Pieces(parts[0], @[@", ", @" & ", @" feat. ", @" ft. "]) split:YES]];
        [names addObject:[YTMUSongName title:parts[0] artists:rest split:YES]];
    }
    return names;
}

// Whether a song called that, by them, is this one.
static BOOL IsNamed(YTMUSongName *name, NSString *title, NSString *artist) {
    NSString *want = Normalize(name.title), *got = Normalize(CleanTitle(title)), *by = Normalize(artist);
    if (!want.length || !got.length || !by.length) return NO;
    if (name.split ? ![got isEqualToString:want] : !([got hasPrefix:want] || [want hasPrefix:got])) return NO;
    for (NSString *a in name.artists) {
        NSString *who = Normalize(a);
        if (who.length && ([who isEqualToString:by] || (MIN(who.length, by.length) >= 3 && ([who containsString:by] || [by containsString:who])))) return YES;
    }
    return NO;
}

#pragma mark - YTMUSongFeatures

@implementation YTMUSongFeatures

- (double)tempo {
    NSNumber *said = self.fixed[YTMUFixSpeed];
    if (said) return said.doubleValue;
    if (!(self.speed > 0) || (self.bpm > 0 && self.speedSteady < MX_MIX_STEADY)) return self.bpm;
    for (double times = 0.5; self.bpm > 0 && times <= 2; times *= 2)
        if (fabs(self.speed * times / self.bpm - 1) < 0.06) return self.speed * times;
    return self.speed;
}

- (instancetype)init {
    if ((self = [super init])) {
        _explicitFlag = -1; _instrumental = -1; _energy = 0.5; _valence = 0.5; _genres = @[];
    }
    return self;
}

- (void)noteAlbumYear:(NSInteger)year {
    if (year > 0 && (!self.albumYear || year < self.albumYear)) self.albumYear = year;
}

- (NSInteger)firstYear {
    return self.year > 0 && self.albumYear > 0 ? MIN(self.year, self.albumYear) : MAX(self.year, self.albumYear);
}

- (NSString *)searchableText {
    return [[NSString stringWithFormat:@"%@ %@ %@", self.title ?: @"", self.artist ?: @"", [[self kinds] componentsJoinedByString:@" "]] lowercaseString];
}

- (NSDictionary *)dictionaryValue {
    NSMutableDictionary *d = [@{@"v": @(kFeatureVersion), @"title": self.title ?: @"", @"artist": self.artist ?: @"",
        @"bpm": @(self.bpm), @"gain": @(self.gain), @"explicit": @(self.explicitFlag), @"year": @(self.year),
        @"genres": self.genres ?: @[], @"instrumental": @(self.instrumental),
        @"energy": @(self.energy), @"valence": @(self.valence),
        @"md": @(self.metadataDone), @"dd": @(self.detailsDone), @"ly": @(self.lyricsDone), @"gd": @(self.genderDone)} mutableCopy];
    if (self.deezerId) d[@"dz"] = self.deezerId;
    if (self.duration) d[@"dur"] = @(self.duration);
    if (self.albumYear) d[@"yy"] = @(self.albumYear);
    if (self.version.length) d[@"ver"] = self.version;
    if (self.rank) d[@"rk"] = @(self.rank);
    if (self.isrc) d[@"isrc"] = self.isrc;
    if (self.soundDone) d[@"sd"] = @YES;
    if (self.soundAgain > 0) d[@"sg"] = @(self.soundAgain);
    if (self.soundTries) d[@"st"] = @(self.soundTries);
    if (self.lookupTries) d[@"lt"] = @(self.lookupTries);
    if (self.lyrics) d[@"lyrics"] = self.lyrics;
    if (self.vocalGender) d[@"gender"] = self.vocalGender;
    if (self.language) d[@"lang"] = self.language;
    if (self.embedding) d[@"emb"] = self.embedding;
    if (self.sound) d[@"snd"] = [self.sound dictionaryValue];
    if (self.speedDone) d[@"sp"] = @[@(self.speed), @(self.speedSteady)];
    if (self.aiDone) {
        d[@"ai"] = @{@"known": @(self.aiKnown), @"e": @(self.aiEnergy), @"va": @(self.aiValence), @"g": self.aiGenres ?: @[],
                     @"y": @(self.aiYear), @"l": self.aiLanguage ?: @""};
    }
    return d;
}

+ (instancetype)featuresWithDictionary:(NSDictionary *)d videoId:(NSString *)videoId {
    if ([d[@"v"] integerValue] != kFeatureVersion) return nil;
    YTMUSongFeatures *f = [YTMUSongFeatures new];
    f.videoId = videoId; f.title = d[@"title"]; f.artist = d[@"artist"];
    f.bpm = [d[@"bpm"] doubleValue]; f.gain = [d[@"gain"] doubleValue];
    f.explicitFlag = [d[@"explicit"] integerValue]; f.year = [d[@"year"] integerValue];
    f.genres = d[@"genres"] ?: @[]; f.instrumental = [d[@"instrumental"] integerValue];
    f.energy = [d[@"energy"] doubleValue]; f.valence = [d[@"valence"] doubleValue];
    f.metadataDone = [d[@"md"] boolValue]; f.lyricsDone = [d[@"ly"] boolValue]; f.genderDone = [d[@"gd"] boolValue];
    // Earlier builds looked up BPM together with the rest.
    f.detailsDone = d[@"dd"] ? [d[@"dd"] boolValue] : f.metadataDone;
    f.deezerId = [d[@"dz"] isKindOfClass:[NSString class]] ? d[@"dz"] : nil;
    // Added later: missing in songs saved by earlier builds.
    f.duration = [d[@"dur"] isKindOfClass:[NSNumber class]] && [d[@"dur"] integerValue] > 0 ? [d[@"dur"] unsignedIntegerValue] : 0;
    f.albumYear = [d[@"yy"] isKindOfClass:[NSNumber class]] ? [d[@"yy"] integerValue] : 0;
    f.version = [d[@"ver"] isKindOfClass:[NSString class]] ? d[@"ver"] : nil; // nil: read again from the title
    f.rank = [d[@"rk"] isKindOfClass:[NSNumber class]] ? [d[@"rk"] integerValue] : 0;
    f.isrc = [d[@"isrc"] isKindOfClass:[NSString class]] ? d[@"isrc"] : nil;
    f.lyrics = d[@"lyrics"]; f.vocalGender = d[@"gender"]; f.language = d[@"lang"]; f.embedding = d[@"emb"];
    f.sound = [YTMUSoundLabels labelsWithDictionary:d[@"snd"]]; // nil when missing or from another model
    // Heard by another version of the model: listened to again with this one.
    BOOL otherModel = d[@"snd"] && !f.sound;
    f.soundDone = [d[@"sd"] boolValue] && !otherModel;
    f.soundTries = !otherModel && [d[@"st"] isKindOfClass:[NSNumber class]] ? MAX(0, [d[@"st"] integerValue]) : 0;
    f.soundAgain = [d[@"sg"] isKindOfClass:[NSNumber class]] ? [d[@"sg"] doubleValue] : 0;
    NSArray *speed = d[@"sp"];
    if ([speed isKindOfClass:[NSArray class]] && speed.count == 2 && [speed[0] isKindOfClass:[NSNumber class]] && [speed[1] isKindOfClass:[NSNumber class]] &&
        [speed[0] doubleValue] >= 0) {
        f.speed = [speed[0] doubleValue]; f.speedSteady = [speed[1] doubleValue]; f.speedDone = YES;
    }
    f.lookupTries = [d[@"lt"] isKindOfClass:[NSNumber class]] ? MAX(0, [d[@"lt"] integerValue]) : 0;
    NSDictionary *ai = d[@"ai"];
    if ([ai isKindOfClass:[NSDictionary class]]) {
        f.aiDone = YES; f.aiKnown = [ai[@"known"] boolValue];
        f.aiEnergy = [ai[@"e"] doubleValue]; f.aiValence = [ai[@"va"] doubleValue]; f.aiGenres = ai[@"g"];
        f.aiYear = [ai[@"y"] integerValue];
        f.aiLanguage = [ai[@"l"] isKindOfClass:[NSString class]] && [ai[@"l"] length] ? ai[@"l"] : nil;
    }
    return f;
}

@end

static const NSInteger kMaxSoundTries = 3; // failed listens before a song is given up on
static const NSTimeInterval kAgainAfter = 7 * 86400, kAgainSoon = 86400; // ...and until it's tried again

// Heard before the key was measured: listened to once more for it, while still counting as
// heard (soundDone stays set). Given up on, labels kept, after a few failed tries.
static BOOL NeedsKey(YTMUSongFeatures *f) {
    YTMUSoundLabels *heard = f.sound;
    return heard && ![heard keyMeasured] && f.soundTries < kMaxSoundTries;
}

static BOOL NeedsSound(YTMUSongFeatures *f) {
    return !f.soundDone || NeedsKey(f);
}

// Not for a song that was given up on.
static BOOL NeedsSpeed(YTMUSongFeatures *f) {
    return !f.speedDone && f.soundTries < kMaxSoundTries && !(f.soundDone && !f.sound) && [[YTMUSoundModel shared] hearsBeats];
}

// Whether the song's preview is needed.
static BOOL NeedsPreview(YTMUSongFeatures *f, YTMULookup lookups) {
    return ((lookups & YTMULookupSound) && NeedsSound(f)) || ((lookups & YTMULookupSpeed) && NeedsSpeed(f));
}

static BOOL NeedsLookup(YTMUSongFeatures *f, YTMULookup lookups) {
    return ((lookups & YTMULookupMetadata) && !f.metadataDone) || ((lookups & YTMULookupDetails) && !f.detailsDone) ||
           ((lookups & YTMULookupLyrics) && !f.lyricsDone) || ((lookups & YTMULookupGender) && !f.genderDone) ||
           NeedsPreview(f, lookups);
}

#pragma mark - YTMUFeatureStore

@interface YTMUFeatureStore ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUSongFeatures *> *features;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray *> *albumGenres;    // Deezer album id -> genres
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *albumYears;    // Deezer album id -> release year
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *artistGender;  // normalized artist -> gender or ""
// What they fixed: recording -> {"ids": its copies seen, "fix": YTMUSongFeatures.fixed}, and the copy
// they picked for playlists: recording -> video id.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *fixes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *picks;
@property (nonatomic) BOOL dirty;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlight; // songs being looked up right now
- (BOOL)enrichPass:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
          progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop
              each:(void (^)(YTMUSongFeatures *))each;
@end

@implementation YTMUFeatureStore

+ (instancetype)shared {
    static YTMUFeatureStore *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [YTMUFeatureStore new]; s.inFlight = [NSMutableSet set]; [s load]; });
    return s;
}

- (NSString *)path {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"YTMUAIPlaylist"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"features.plist"];
}

- (void)load {
    self.features = [NSMutableDictionary dictionary];
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:[self path]];
    NSDictionary *songs = root[@"songs"];
    for (NSString *vid in songs) {
        YTMUSongFeatures *f = [YTMUSongFeatures featuresWithDictionary:songs[vid] videoId:vid];
        if (f) self.features[vid] = f;
    }
    self.albumGenres = [root[@"albums"] mutableCopy] ?: [NSMutableDictionary dictionary];
    self.albumYears = [root[@"albumYears"] mutableCopy] ?: [NSMutableDictionary dictionary];
    self.artistGender = [root[@"artists"] mutableCopy] ?: [NSMutableDictionary dictionary];
    [self lookAgainAt:root];
    [self loadFixes];
    [self learnArtistLanguages];
}

static const NSInteger kLooked = 2; // how songs are looked up now: raised when it finds more

// Songs saved before lookups got better are looked up once more: words that may be another artist's song
// of that name, songs not found on Deezer, and songs there was nothing to listen to of. What was heard
// stays. And the ones given up on, when it's time to try again.
- (void)lookAgainAt:(NSDictionary *)root {
    BOOL before = root && [root[@"looked"] integerValue] < kLooked;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    for (YTMUSongFeatures *f in self.features.allValues) {
        if (before) {
            f.lyricsDone = NO;
            if (!f.deezerId.length) f.metadataDone = f.detailsDone = NO;
        }
        if (f.soundDone && !f.sound && (before || (f.soundAgain > 0 && now >= f.soundAgain))) { f.soundDone = NO; f.soundTries = 0; f.soundAgain = 0; }
    }
    if (before) self.dirty = YES;
}

// From the songs whose language is sure to the same artist's others, whose words say nothing (or fooled the reader).
- (void)learnArtistLanguages {
    NSArray<YTMUSongFeatures *> *all;
    @synchronized (self) { all = self.features.allValues; }
    NSMutableDictionary<NSString *, NSCountedSet *> *votes = [NSMutableDictionary dictionary];
    for (YTMUSongFeatures *f in all) {
        NSString *artist = f.artist.lowercaseString;
        if (!artist.length || f.instrumental == 1) continue;
        YTMULanguageSign by;
        NSString *lang = YTMUSongLanguageBy(f, [NSString stringWithFormat:@"%@ %@", f.title ?: @"", f.artist], nil, nil, &by);
        if (!lang || by == YTMULanguageByArtist) continue;
        if (!votes[artist]) votes[artist] = [NSCountedSet set];
        [votes[artist] addObject:lang];
        if (by > YTMULanguageByWords) [votes[artist] addObject:lang]; // words in English letters count half
    }
    NSDictionary *sings = YTMUArtistLanguages(votes);
    for (YTMUSongFeatures *f in all) f.artistSings = sings[f.artist.lowercaseString ?: @""];
}

- (void)save {
    // One save at a time, so an older snapshot can't overwrite a newer one.
    @synchronized ([YTMUFeatureStore class]) {
        NSDictionary *root;
        @synchronized (self) {
            if (!self.dirty) return;
            NSMutableDictionary *songs = [NSMutableDictionary dictionaryWithCapacity:self.features.count];
            for (NSString *vid in self.features) songs[vid] = [self.features[vid] dictionaryValue];
            root = @{@"looked": @(kLooked), @"songs": songs, @"albums": [self.albumGenres copy], @"albumYears": [self.albumYears copy],
                     @"artists": [self.artistGender copy]};
            self.dirty = NO;
        }
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        [data writeToFile:[self path] atomically:YES];
    }
}

- (YTMUSongFeatures *)featuresFor:(NSString *)videoId {
    @synchronized (self) { return self.features[videoId]; }
}

#pragma mark Embeddings

+ (NLEmbedding *)embedder {
    static NLEmbedding *e; static dispatch_once_t once;
    dispatch_once(&once, ^{
        // iOS 14+; checked at runtime (works with any toolchain, unlike @available).
        if ([NLEmbedding respondsToSelector:@selector(sentenceEmbeddingForLanguage:)])
            e = [NLEmbedding performSelector:@selector(sentenceEmbeddingForLanguage:) withObject:NLLanguageEnglish];
    });
    return e;
}

+ (NSData *)embed:(NSString *)text {
    if (!text.length) return nil;
    NLEmbedding *e = [self embedder];
    if (!e) return nil;
    NSArray<NSNumber *> *v;
    @synchronized (e) { v = [e vectorForString:text]; }
    if (!v.count) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:v.count * sizeof(float)];
    float *f = data.mutableBytes; double norm = 0;
    for (NSUInteger i = 0; i < v.count; i++) { f[i] = v[i].floatValue; norm += f[i] * f[i]; }
    norm = sqrt(norm);
    if (norm > 0) for (NSUInteger i = 0; i < v.count; i++) f[i] /= norm;
    return data;
}

+ (double)cosine:(NSData *)a with:(NSData *)b {
    if (!a || !b || a.length != b.length) return 0;
    const float *x = a.bytes, *y = b.bytes; NSUInteger n = a.length / sizeof(float);
    double dot = 0;
    for (NSUInteger i = 0; i < n; i++) dot += x[i] * y[i];
    return dot;
}

// Reference points for estimating energy and mood from text.
+ (NSDictionary<NSString *, NSData *> *)anchors {
    static NSDictionary *a; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        NSDictionary *texts = @{
            @"high": @"energetic loud intense fast dance party workout hype banger adrenaline",
            @"low": @"calm quiet soft slow gentle relaxing peaceful sleepy acoustic ambient",
            @"happy": @"happy joyful sunny uplifting cheerful love celebrate smile fun",
            @"sad": @"sad lonely heartbreak tears melancholy grief cry pain goodbye"};
        for (NSString *k in texts) { NSData *v = [self embed:texts[k]]; if (v) m[k] = v; }
        a = m;
    });
    return a;
}

#pragma mark Estimates

static double GenreEnergyPrior(NSArray<NSString *> *genres, double *found) {
    NSDictionary *prior = @{@"metal": @0.9, @"dance": @0.85, @"electro": @0.85, @"edm": @0.9, @"house": @0.8, @"techno": @0.85,
                            @"rap": @0.7, @"hip hop": @0.7, @"rock": @0.75, @"punk": @0.85, @"pop": @0.62, @"latin": @0.7,
                            @"reggae": @0.55, @"r&b": @0.5, @"soul": @0.5, @"alternative": @0.55, @"indie": @0.5,
                            @"country": @0.5, @"folk": @0.3, @"jazz": @0.35, @"blues": @0.4, @"classical": @0.2,
                            @"ambient": @0.12, @"lo-fi": @0.25, @"lofi": @0.25, @"acoustic": @0.25, @"soundtrack": @0.35, @"films": @0.35};
    double sum = 0; int n = 0;
    for (NSString *g in genres) for (NSString *k in prior) if ([g containsString:k]) { sum += [prior[k] doubleValue]; n++; }
    *found = n;
    return n ? sum / n : 0.5;
}

static double GenreValencePrior(NSArray<NSString *> *genres) {
    NSDictionary *prior = @{@"dance": @0.7, @"latin": @0.75, @"reggae": @0.7, @"pop": @0.6, @"metal": @0.35, @"blues": @0.35,
                            @"ambient": @0.4, @"classical": @0.45, @"folk": @0.45, @"soul": @0.55, @"country": @0.55};
    double sum = 0; int n = 0;
    for (NSString *g in genres) for (NSString *k in prior) if ([g containsString:k]) { sum += [prior[k] doubleValue]; n++; }
    return n ? sum / n : 0.5;
}

- (void)recompute:(YTMUSongFeatures *)f {
    // A lookup and an AI label can finish for the same song at once.
    @synchronized (f) { [self recomputeLocked:f]; }
}

- (void)recomputeLocked:(YTMUSongFeatures *)f {
    NSString *lyrics = f.lyrics ?: @"";
    NSString *doc = [NSString stringWithFormat:@"%@ by %@. %@. %@", f.title ?: @"", f.artist ?: @"",
                     [f.genres componentsJoinedByString:@", "], lyrics.length > 400 ? [lyrics substringToIndex:400] : lyrics];
    f.embedding = [YTMUFeatureStore embed:doc] ?: f.embedding;

    if (lyrics.length > 80 && !f.language) {
        // Only when sure: lyrics in English letters (romanized Hindi, Sinhala…) often fool it.
        NLLanguageRecognizer *recognizer = [NLLanguageRecognizer new];
        [recognizer processString:lyrics];
        NLLanguage lang = recognizer.dominantLanguage;
        double sure = lang ? [[recognizer languageHypothesesWithMaximum:1][lang] doubleValue] : 0;
        if (lang && ![lang isEqualToString:NLLanguageUndetermined] && sure >= 0.8) f.language = lang;
    }

    NSDictionary *anchors = [YTMUFeatureStore anchors];
    double textEnergy = 0.5 + 2.5 * ([YTMUFeatureStore cosine:f.embedding with:anchors[@"high"]] - [YTMUFeatureStore cosine:f.embedding with:anchors[@"low"]]);
    double textMood = 0.5 + 2.5 * ([YTMUFeatureStore cosine:f.embedding with:anchors[@"happy"]] - [YTMUFeatureStore cosine:f.embedding with:anchors[@"sad"]]);

    // Energy: weighted blend of whatever signals we have.
    double genreFound = 0, genreEnergy = GenreEnergyPrior(f.genres, &genreFound);
    double wsum = 0.25, esum = 0.25 * Clamp01(textEnergy);
    if (f.bpm > 0)  { esum += 0.35 * Clamp01((f.bpm - 70) / 100.0); wsum += 0.35; }
    if (f.gain != 0) { esum += 0.2 * Clamp01((f.gain + 16) / 12.0); wsum += 0.2; }
    if (genreFound) { esum += 0.3 * genreEnergy; wsum += 0.3; }
    if (f.instrumental == 1) { esum += 0.1 * 0.3; wsum += 0.1; }
    // What the music model heard in the song itself counts most.
    YTMUSoundLabels *heard = f.sound;
    double heardEnergy = heard ? heard.energy : -1, heardValence = heard ? heard.valence : -1;
    if (heardEnergy >= 0) { esum += 1.0 * heardEnergy; wsum += 1.0; }
    f.energy = Clamp01(esum / wsum);

    // Mood: what the model heard, then lyric sentiment when there are lyrics.
    double vsum = 0.35 * Clamp01(textMood) + 0.15 * GenreValencePrior(f.genres), vw = 0.5;
    if (lyrics.length > 80) {
        NLTagger *tagger = [[NLTagger alloc] initWithTagSchemes:@[NLTagSchemeSentimentScore]];
        tagger.string = lyrics;
        NLTag tag = [tagger tagAtIndex:0 unit:NLTokenUnitParagraph scheme:NLTagSchemeSentimentScore tokenRange:NULL];
        if (tag) { vsum += 0.5 * Clamp01((tag.doubleValue + 1) / 2.0); vw += 0.5; }
    }
    if (heardValence >= 0) { vsum += 0.8 * heardValence; vw += 0.8; }
    f.valence = Clamp01(vsum / vw);

    // The AI's knowledge of the actual song beats estimates from text, but not what the music
    // model heard in it: the guess only fills in what wasn't heard.
    if (f.aiKnown) {
        if (heardEnergy < 0) f.energy = Clamp01(0.7 * f.aiEnergy + 0.3 * f.energy);
        if (heardValence < 0) f.valence = Clamp01(0.7 * f.aiValence + 0.3 * f.valence);
    }
}

- (NSArray<YTMUSongFeatures *> *)baseFeaturesFor:(NSArray<YTMUTrack *> *)tracks {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:tracks.count];
    for (YTMUTrack *t in tracks) {
        YTMUSongFeatures *f;
        @synchronized (self) { f = self.features[t.videoId]; }
        if (!f) {
            f = [YTMUSongFeatures new];
            f.videoId = t.videoId;
            f.title = CleanTitle(t.title);
            f.artist = PrimaryArtist(t.artist);
            f.duration = t.duration;
            f.version = VersionWords(Decorations(t.title, f.artist, NULL));
            [self recompute:f];
            @synchronized (self) { [self applyFixesTo:f of:t]; self.features[t.videoId] = f; self.dirty = YES; }
        } else {
            // Saved by an earlier build, or the length wasn't known then.
            BOOL changed = NO;
            if (!f.duration && t.duration) { f.duration = t.duration; changed = YES; }
            if (!f.version) { f.version = VersionWords(Decorations(t.title, f.artist, NULL)); if (f.version.length) changed = YES; }
            if (changed) @synchronized (self) { self.dirty = YES; }
        }
        if (t.artist.length) f.credited = t.artist;
        [out addObject:f];
    }
    return out;
}

#pragma mark Fixed by them

// In a file of its own: what's looked up is thrown away when a new version finds out more, this never is.
- (NSString *)fixesPath {
    return [[[self path] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"fixes.plist"];
}

- (void)loadFixes {
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:[self fixesPath]];
    self.fixes = [([root[@"songs"] isKindOfClass:[NSDictionary class]] ? root[@"songs"] : @{}) mutableCopy];
    self.picks = [([root[@"picks"] isKindOfClass:[NSDictionary class]] ? root[@"picks"] : @{}) mutableCopy];
    for (NSString *key in self.fixes.allKeys) {
        NSDictionary *entry = self.fixes[key];
        if (![entry isKindOfClass:[NSDictionary class]] || ![entry[@"ids"] isKindOfClass:[NSArray class]] || ![entry[@"fix"] isKindOfClass:[NSDictionary class]]) {
            [self.fixes removeObjectForKey:key];
            continue;
        }
        for (NSString *vid in entry[@"ids"]) self.features[vid].fixed = entry[@"fix"];
    }
}

// Under @synchronized (self).
- (void)saveFixes {
    [@{@"songs": self.fixes, @"picks": self.picks} writeToFile:[self fixesPath] atomically:YES];
}

static NSString *RecordingOf(YTMUTrack *t) {
    NSString *key = [YTMUSongCopies keyForTitle:t.title artist:t.artist];
    return key.length ? key : [@"id:" stringByAppendingString:t.videoId ?: @""];
}

// A song just met: what was said of another copy of it holds for it too. Under @synchronized (self).
- (void)applyFixesTo:(YTMUSongFeatures *)f of:(YTMUTrack *)t {
    if (!self.fixes.count) return;
    NSString *key = RecordingOf(t);
    NSDictionary *entry = self.fixes[key];
    if (!entry) return;
    f.fixed = entry[@"fix"];
    if ([entry[@"ids"] containsObject:t.videoId]) return;
    self.fixes[key] = @{@"ids": [entry[@"ids"] arrayByAddingObject:t.videoId], @"fix": entry[@"fix"]};
    [self saveFixes];
}

- (void)fix:(NSString *)what of:(YTMUTrack *)song to:(id)value {
    if (!song.videoId.length || !what.length) return;
    [self baseFeaturesFor:@[song]];
    NSString *key = RecordingOf(song);
    @synchronized (self) {
        NSDictionary *entry = self.fixes[key], *fix = YTMUFixesWith(entry[@"fix"], what, value);
        NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSetWithArray:entry[@"ids"] ?: @[]];
        [ids addObject:song.videoId];
        // Its other copies among the songs met: their names are kept cleaned, which gives the same recording.
        if (!entry) for (NSString *vid in self.features) {
            YTMUSongFeatures *f = self.features[vid];
            YTMUTrack *t = [YTMUTrack new];
            t.videoId = vid; t.artist = f.artist;
            t.title = f.version.length ? [NSString stringWithFormat:@"%@ (%@)", f.title ?: @"", f.version] : f.title;
            if ([RecordingOf(t) isEqualToString:key]) [ids addObject:vid];
        }
        for (NSString *vid in ids) self.features[vid].fixed = fix;
        if (fix) self.fixes[key] = @{@"ids": ids.array, @"fix": fix};
        else [self.fixes removeObjectForKey:key];
        [self saveFixes];
    }
    if ([what isEqualToString:YTMUFixLanguage]) [self learnArtistLanguages];
}

- (void)pick:(YTMUTrack *)copy {
    if (!copy.videoId.length) return;
    @synchronized (self) {
        self.picks[RecordingOf(copy)] = copy.videoId;
        [self saveFixes];
    }
}

- (BOOL)isPicked:(YTMUTrack *)copy {
    @synchronized (self) { return self.picks.count && copy.videoId.length && [self.picks[RecordingOf(copy)] isEqualToString:copy.videoId]; }
}

#pragma mark AI labels

- (void)labelWithAI:(NSArray<YTMUTrack *> *)tracks shouldStop:(BOOL (^)(void))shouldStop {
    [self labelWithAI:tracks progress:nil shouldStop:shouldStop];
}

- (void)applyAILabels:(NSDictionary *)out to:(NSArray<YTMUSongFeatures *> *)batch {
    for (NSDictionary *s in ([out[@"songs"] isKindOfClass:[NSArray class]] ? out[@"songs"] : @[])) {
        if (![s isKindOfClass:[NSDictionary class]]) continue;
        NSInteger i = [s[@"i"] integerValue];
        if (i < 0 || i >= (NSInteger)batch.count) continue;
        YTMUSongFeatures *f = batch[i];
        f.aiDone = YES;
        f.aiKnown = [s[@"known"] boolValue];
        if (f.aiKnown) {
            f.aiEnergy = Clamp01([s[@"energy"] doubleValue]);
            f.aiValence = Clamp01([s[@"valence"] doubleValue]);
            NSMutableArray *g = [NSMutableArray array];
            for (id x in ([s[@"genres"] isKindOfClass:[NSArray class]] ? s[@"genres"] : @[])) if ([x isKindOfClass:[NSString class]]) [g addObject:[x lowercaseString]];
            f.aiGenres = g;
            // Fill gaps the free metadata services left.
            NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSetWithArray:f.genres ?: @[]];
            [all addObjectsFromArray:g];
            f.genres = all.array;
            NSString *vocals = [s[@"vocals"] isKindOfClass:[NSString class]] ? s[@"vocals"] : @"";
            if (!f.vocalGender && ([vocals isEqualToString:@"female"] || [vocals isEqualToString:@"male"] || [vocals isEqualToString:@"group"])) f.vocalGender = vocals;
            if ([vocals isEqualToString:@"instrumental"] && f.instrumental == -1) f.instrumental = 1;
            NSString *lang = [s[@"language"] isKindOfClass:[NSString class]] ? [s[@"language"] lowercaseString] : @"";
            if (lang.length == 2) f.aiLanguage = lang;
            if (!f.language && lang.length == 2) f.language = lang;
            NSInteger year = [s[@"year"] isKindOfClass:[NSNumber class]] ? [s[@"year"] integerValue] : 0;
            if (year >= 1900 && year <= 2100) f.aiYear = year;
        }
        [self recompute:f];
    }
    @synchronized (self) { self.dirty = YES; }
}

- (void)labelWithAI:(NSArray<YTMUTrack *> *)tracks progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop {
    if (![YTMUAIClient describesSongs]) return;
    NSMutableArray<YTMUSongFeatures *> *todo = [NSMutableArray array];
    for (YTMUSongFeatures *f in [self baseFeaturesFor:tracks]) if (!f.aiDone) [todo addObject:f];
    if (!todo.count) return;

    NSDictionary *item = @{@"type": @"object",
        @"properties": @{@"i": @{@"type": @"integer"}, @"known": @{@"type": @"boolean"},
                         @"energy": @{@"type": @"number"}, @"valence": @{@"type": @"number"},
                         @"genres": @{@"type": @"array", @"items": @{@"type": @"string"}},
                         @"vocals": @{@"type": @"string", @"enum": @[@"female", @"male", @"group", @"instrumental", @"unknown"]},
                         @"language": @{@"type": @"string"}, @"year": @{@"type": @"integer"}},
        @"required": @[@"i", @"known", @"energy", @"valence", @"genres", @"vocals", @"language", @"year"], @"additionalProperties": @NO};
    NSDictionary *schema = @{@"type": @"object", @"properties": @{@"songs": @{@"type": @"array", @"items": item}},
                             @"required": @[@"songs"], @"additionalProperties": @NO};
    NSString *system = @"You label songs for a playlist engine, using what you know about each recording. For each numbered song: "
        @"known = true only if you actually know this specific song (otherwise false, and give neutral values). "
        @"energy 0-1 (0 = sleepy/ambient, 1 = intense/club), valence 0-1 (0 = sad/dark, 1 = happy/euphoric), "
        @"genres = 1-3 lowercase common genre names (e.g. indie, pop, rap, rock, edm, r&b, lofi, jazz, bollywood, k-pop), "
        @"vocals = the lead voice (female, male, group for mixed bands/duets, instrumental, unknown), "
        @"language = ISO 639-1 code of the lyrics (or \"\" if none or unsure), "
        @"year = the year this recording first came out (not a later reissue or compilation; 0 if unsure). "
        @"Return one entry per song, using its number as i.";

    // Batches of 40, three at a time: each answer comes back in a few seconds.
    const NSUInteger batchSize = 40;
    dispatch_group_t group = dispatch_group_create();
    dispatch_semaphore_t slots = dispatch_semaphore_create(3);
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    NSObject *lock = [NSObject new];
    __block BOOL failed = NO, returned = NO;
    __block NSUInteger labelled = 0;
    NSUInteger total = todo.count;
    for (NSUInteger start = 0; start < todo.count; start += batchSize) {
        NSArray<YTMUSongFeatures *> *batch = [todo subarrayWithRange:NSMakeRange(start, MIN(batchSize, todo.count - start))];
        dispatch_group_async(group, queue, ^{
            dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
            BOOL skip;
            @synchronized (lock) { skip = failed || returned; }
            if (!skip && !(shouldStop && shouldStop())) {
                NSMutableString *list = [NSMutableString string];
                [batch enumerateObjectsUsingBlock:^(YTMUSongFeatures *f, NSUInteger i, BOOL *stop) {
                    [list appendFormat:@"%lu. %@ — %@\n", (unsigned long)i, f.title ?: @"", f.artist ?: @""];
                }];
                NSDictionary *out = [YTMUAIClient bulkJSONWithSystem:system user:list schema:schema error:nil];
                if (out) [self applyAILabels:out to:batch];
                NSUInteger n; BOOL report;
                @synchronized (lock) {
                    if (!out) failed = YES; // rate limit or offline: try again next time
                    labelled += batch.count;
                    n = labelled; report = !returned;
                }
                if (progress && report) progress(MIN(n, total), total);
            }
            dispatch_semaphore_signal(slots);
        });
    }
    // Wait for all of them, or until told to stop (answers still on the way are kept when they arrive).
    while (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(100 * NSEC_PER_MSEC))) != 0)
        if (shouldStop && shouldStop()) break;
    @synchronized (lock) { returned = YES; }
    dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self save]; });
}

- (NSUInteger)heardOrSettledCountFor:(NSArray<YTMUTrack *> *)tracks {
    NSUInteger n = 0;
    @synchronized (self) {
        for (YTMUTrack *t in tracks) if (self.features[t.videoId].soundDone) n++;
    }
    return n;
}

- (NSUInteger)listenedCountFor:(NSArray<YTMUTrack *> *)tracks {
    NSUInteger n = 0;
    @synchronized (self) {
        for (YTMUTrack *t in tracks) if (self.features[t.videoId].sound) n++;
    }
    return n;
}

static NSTimeInterval sRetryDelay = 20;

+ (void)setRetryDelay:(NSTimeInterval)seconds {
    @synchronized (self) { sRetryDelay = MAX(0, seconds); }
}

- (NSUInteger)countNeeding:(YTMULookup)lookups in:(NSArray<YTMUTrack *> *)tracks {
    NSUInteger n = 0;
    for (YTMUSongFeatures *f in [self baseFeaturesFor:tracks]) if (NeedsLookup(f, lookups)) n++;
    return n;
}

- (void)enrichUntilSettled:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
                  progress:(void (^)(NSUInteger, NSUInteger))progress
                shouldStop:(BOOL (^)(void))shouldStop each:(void (^)(YTMUSongFeatures *))each {
    NSTimeInterval delay;
    @synchronized ([YTMUFeatureStore class]) { delay = sRetryDelay; }
    NSUInteger left = [self countNeeding:lookups in:tracks];
    // Goes on while songs get done; a few goes in a row with nothing done, and the rest wait for a later run.
    for (NSInteger stuck = 0; left > 0 && stuck < kMaxLookupTries; ) {
        if (shouldStop && shouldStop()) return;
        BOOL noNetwork = [self enrichPass:tracks lookups:lookups progress:progress shouldStop:shouldStop each:each];
        if (noNetwork) return; // left for a later run
        NSUInteger now = [self countNeeding:lookups in:tracks];
        stuck = now < left ? 0 : stuck + 1;
        left = now;
        if (!left || stuck >= kMaxLookupTries) return;
        // What's left had no answer (a service busy, a download that timed out): give the
        // services a moment, then try those songs again.
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:delay];
        while ([until timeIntervalSinceNow] > 0) {
            if (shouldStop && shouldStop()) return;
            [NSThread sleepForTimeInterval:MIN(0.25, MAX(0, [until timeIntervalSinceNow]))];
        }
    }
}

static YTMUTimingNote sTimingNote = NULL;

+ (void)setTimingNote:(YTMUTimingNote)note {
    @synchronized (self) { sTimingNote = note; }
}

+ (BOOL)canListen {
    return !MXPrefBool(MXSoundListenOffKey) && [[YTMUSoundModel shared] isAvailable];
}

- (NSUInteger)enrichedCountFor:(NSArray<YTMUTrack *> *)tracks {
    NSUInteger n = 0;
    @synchronized (self) {
        for (YTMUTrack *t in tracks) {
            YTMUSongFeatures *f = self.features[t.videoId];
            if (f && !NeedsLookup(f, YTMULookupAll)) n++;
        }
    }
    return n;
}

#pragma mark Online lookups

static const NSTimeInterval kDeezerPace = 0.11; // Deezer allows 50 requests per 5 seconds

// The code of Deezer's error reply ({"error": {"code": 800, "message": "no data"}}), 0 when it
// isn't one.
static NSInteger DeezerError(id reply) {
    id error = [reply isKindOfClass:[NSDictionary class]] ? reply[@"error"] : nil;
    if (!error) return 0;
    id code = [error isKindOfClass:[NSDictionary class]] ? error[@"code"] : nil;
    return [code isKindOfClass:[NSNumber class]] && [code integerValue] ? [code integerValue] : -1;
}

// A Deezer request. Deezer says "too many requests" (4) and "busy" (700) with a normal
// reply, which isn't an answer either.
static id DeezerJSON(NSString *url, YTMUAnswer *answer) {
    NSInteger status = 0;
    id reply = GetJSON(url, kDeezerPace, &status);
    YTMUAnswer a = AnswerFor(status);
    NSInteger error = DeezerError(reply);
    if (a == YTMUAnswered && (error == 4 || error == 700)) a = YTMUNoAnswer;
    *answer = a;
    return reply;
}

// Deezer: release year, album genres and the explicit flag. One search, plus the
// album (cached, so songs from the same album cost nothing more).
+ (NSDictionary *)pickDeezerHit:(NSArray *)hits title:(NSString *)title version:(NSString *)version
                         artist:(NSString *)artist duration:(NSUInteger)duration {
    if (![hits isKindOfClass:[NSArray class]]) return nil;
    NSString *wantBase = nil;
    Decorations(title, artist, &wantBase);
    NSString *wantFull = Normalize(title), *wantTitle = Normalize(wantBase), *wantArtist = Normalize(artist);
    NSString *wantVersion = VersionWords(version);
    if (!wantTitle.length) return nil;
    NSDictionary *best = nil;
    int bestScore = 0;
    for (NSDictionary *t in hits) {
        if (![t isKindOfClass:[NSDictionary class]] || ![t[@"title"] isKindOfClass:[NSString class]]) continue;
        id a = [t[@"artist"] isKindOfClass:[NSDictionary class]] ? t[@"artist"][@"name"] : nil;
        NSString *name = [a isKindOfClass:[NSString class]] ? a : @"", *hitArtist = Normalize(name);
        if (wantArtist.length && !(hitArtist.length && ([hitArtist containsString:wantArtist] || [wantArtist containsString:hitArtist]))) continue;
        // The same recording: Deezer puts "(Live)" in title_version, or in the title itself.
        NSString *base = nil, *decor = Decorations(t[@"title"], name, &base);
        NSString *tv = [t[@"title_version"] isKindOfClass:[NSString class]] ? t[@"title_version"] : @"";
        if (![VersionWords([NSString stringWithFormat:@"%@ %@", decor, tv]) isEqualToString:wantVersion]) continue;
        if (LengthsDiffer(t[@"duration"], duration)) continue;
        NSString *hitTitle = Normalize(base);
        if (!hitTitle.length) continue;
        int score = [Normalize(t[@"title"]) isEqualToString:wantFull] ? 3 : [hitTitle isEqualToString:wantTitle] ? 2
                  : ([hitTitle hasPrefix:wantTitle] || [wantTitle hasPrefix:hitTitle]) ? 1 : 0;
        if (score > bestScore) { best = t; bestScore = score; }
        if (score == 3) break;
    }
    return best;
}

// The hits a name read out of a title is wholly right for.
static NSArray *HitsNamed(NSArray *hits, YTMUSongName *name) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *t in hits) {
        if (![t isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *by = [t[@"artist"] isKindOfClass:[NSDictionary class]] ? t[@"artist"] : nil;
        NSString *title = [t[@"title"] isKindOfClass:[NSString class]] ? t[@"title"] : nil, *artist = [by[@"name"] isKindOfClass:[NSString class]] ? by[@"name"] : nil;
        if (IsNamed(name, title, artist)) [out addObject:t];
    }
    return out;
}

// The hit that is this song, under any of its names.
static NSDictionary *HitFor(NSArray *hits, YTMUSongFeatures *f) {
    for (YTMUSongName *name in NamesOf(f)) for (NSString *artist in name.artists.count ? name.artists : @[@""]) {
        NSDictionary *hit = [YTMUFeatureStore pickDeezerHit:name.split ? HitsNamed(hits, name) : hits title:name.title version:f.version artist:artist duration:f.duration];
        if (hit) return hit;
    }
    return nil;
}

- (YTMUAnswer)lookUpMetadata:(YTMUSongFeatures *)f {
    NSArray<YTMUSongName *> *names = NamesOf(f);
    NSMutableArray<NSString *> *questions = [NSMutableArray arrayWithObjects:[NSString stringWithFormat:@"artist:\"%@\" track:\"%@\"", f.artist ?: @"", f.title ?: @""],
                                             [NSString stringWithFormat:@"%@ %@", f.artist ?: @"", f.title ?: @""], nil];
    if (names[0].artists.count > 1) [questions addObject:[NSString stringWithFormat:@"%@ %@", names[0].artists[1], f.title ?: @""]];
    if (names.count > 1) [questions addObject:[NSString stringWithFormat:@"%@ %@", names[1].artists.firstObject ?: @"", names[1].title]];
    NSDictionary *hit = nil;
    YTMUAnswer worst = YTMUAnswered;
    for (NSString *q in questions) {
        YTMUAnswer answer;
        id res = DeezerJSON([NSString stringWithFormat:@"https://api.deezer.com/search?limit=10&q=%@", EncParam(q)], &answer);
        if (answer != YTMUAnswered) { worst = MAX(worst, answer); if (answer == YTMUOffline) break; continue; }
        id hits = [res isKindOfClass:[NSDictionary class]] ? res[@"data"] : nil;
        hit = [hits isKindOfClass:[NSArray class]] ? HitFor(hits, f) : nil;
        if (hit) break;
    }
    if (!hit && worst != YTMUAnswered) return worst; // not "not on Deezer": looked up again later
    f.metadataDone = YES;
    if (!hit) { f.detailsDone = YES; return YTMUAnswered; } // nothing more to find on Deezer

    if ([hit[@"explicit_lyrics"] isKindOfClass:[NSNumber class]]) f.explicitFlag = [hit[@"explicit_lyrics"] boolValue] ? 1 : 0;
    if (hit[@"id"]) f.deezerId = [NSString stringWithFormat:@"%@", hit[@"id"]];
    if ([hit[@"rank"] isKindOfClass:[NSNumber class]]) f.rank = [hit[@"rank"] integerValue];
    if ([hit[@"preview"] isKindOfClass:[NSString class]] && [hit[@"preview"] length]) f.previewURL = hit[@"preview"];

    id albumIdObj = hit[@"album"][@"id"];
    NSString *albumId = albumIdObj ? [NSString stringWithFormat:@"%@", albumIdObj] : nil;
    if (!albumId.length) return YTMUAnswered;
    NSArray *genres; NSNumber *year;
    @synchronized (self) { genres = self.albumGenres[albumId]; year = self.albumYears[albumId]; }
    if (!genres || !year) {
        YTMUAnswer answer;
        NSDictionary *album = DeezerJSON([NSString stringWithFormat:@"https://api.deezer.com/album/%@", albumId], &answer);
        if (answer != YTMUAnswered) { f.metadataDone = NO; return answer; } // genres and year come next time
        NSMutableArray *g = [NSMutableArray array];
        for (NSDictionary *gen in ([album[@"genres"][@"data"] isKindOfClass:[NSArray class]] ? album[@"genres"][@"data"] : @[]))
            if ([gen isKindOfClass:[NSDictionary class]] && [gen[@"name"] isKindOfClass:[NSString class]]) [g addObject:[gen[@"name"] lowercaseString]];
        NSString *date = [album[@"release_date"] isKindOfClass:[NSString class]] ? album[@"release_date"] : nil;
        NSInteger y = date.length >= 4 && ![date hasPrefix:@"0000"] ? [[date substringToIndex:4] integerValue] : 0;
        if (album) {
            genres = g; year = @(y);
            @synchronized (self) { self.albumGenres[albumId] = g; self.albumYears[albumId] = year; }
        }
    }
    if (genres) f.genres = genres;
    if (year.integerValue > 0) f.year = year.integerValue;
    return YTMUAnswered;
}

// Deezer's page for the song's track (nil when there's none), and whether Deezer answered.
- (NSDictionary *)deezerTrack:(YTMUSongFeatures *)f answer:(YTMUAnswer *)answer {
    id reply = DeezerJSON([NSString stringWithFormat:@"https://api.deezer.com/track/%@", f.deezerId], answer);
    return [reply isKindOfClass:[NSDictionary class]] ? reply : nil;
}

// What Deezer's track page adds: BPM, loudness, the track's own release date, its
// ISRC, rank and a fresh preview link.
- (void)applyTrack:(NSDictionary *)track to:(YTMUSongFeatures *)f {
    if ([track[@"isrc"] isKindOfClass:[NSString class]] && [track[@"isrc"] length]) f.isrc = track[@"isrc"];
    if ([track[@"rank"] isKindOfClass:[NSNumber class]]) f.rank = [track[@"rank"] integerValue];
    if ([track[@"preview"] isKindOfClass:[NSString class]] && [track[@"preview"] length]) f.previewURL = track[@"preview"];
    if ([track[@"bpm"] isKindOfClass:[NSNumber class]] && [track[@"bpm"] doubleValue] > 30) f.bpm = [track[@"bpm"] doubleValue];
    if ([track[@"gain"] isKindOfClass:[NSNumber class]]) f.gain = [track[@"gain"] doubleValue];
    NSString *date = [track[@"release_date"] isKindOfClass:[NSString class]] ? track[@"release_date"] : nil;
    if (date.length >= 4 && ![date hasPrefix:@"0000"]) f.year = [[date substringToIndex:4] integerValue];
}

// Deezer: BPM, loudness and the rest of the track page (one more request).
- (YTMUAnswer)lookUpDetails:(YTMUSongFeatures *)f {
    if (!f.metadataDone) {
        YTMUAnswer answer = [self lookUpMetadata:f];
        if (answer != YTMUAnswered) return answer;
    }
    if (!f.detailsDone && f.deezerId.length) {
        YTMUAnswer answer;
        NSDictionary *track = [self deezerTrack:f answer:&answer];
        if (answer != YTMUAnswered) return answer;
        [self applyTrack:track to:f];
    }
    f.detailsDone = YES;
    return YTMUAnswered;
}

#pragma mark Listening

typedef NS_ENUM(NSInteger, YTMUListened) {
    YTMUListenedDone,       // listened to, a failed try counted, or nothing to listen to
    YTMUListenedLater,      // not this time (no model, or told to stop): nothing counted
    YTMUListenedNoNetwork,  // no connection (or Deezer can't be reached): nothing counted, no more for now
};

// A Deezer lookup with no answer: not this time; with no network, no more listening for now.
static YTMUListened ListenedFor(YTMUAnswer answer) {
    return answer == YTMUOffline ? YTMUListenedNoNetwork : YTMUListenedLater;
}

// Deezer's preview links say when they stop working: "…?hdnea=exp=1733750000~acl=…".
static BOOL PreviewStillWorks(NSString *url) {
    NSRange r = [url ?: @"" rangeOfString:@"exp="];
    if (r.location == NSNotFound) return NO;
    long long expires = [[url substringFromIndex:NSMaxRange(r)] longLongValue];
    return expires > (long long)[[NSDate date] timeIntervalSince1970] + 120;
}

// Whether Deezer's track can't be this song: another length, or another recording.
// Matches made by earlier builds never had these checks.
static BOOL TrackIsOff(NSDictionary *track, YTMUSongFeatures *f) {
    if (LengthsDiffer(track[@"duration"], f.duration)) return YES;
    if (!f.version) return NO;
    NSString *title = [track[@"title"] isKindOfClass:[NSString class]] ? track[@"title"] : @"";
    NSString *tv = [track[@"title_version"] isKindOfClass:[NSString class]] ? track[@"title_version"] : @"";
    id a = [track[@"artist"] isKindOfClass:[NSDictionary class]] ? track[@"artist"][@"name"] : nil;
    NSString *decor = Decorations(title, [a isKindOfClass:[NSString class]] ? a : @"", NULL);
    return ![VersionWords([NSString stringWithFormat:@"%@ %@", decor, tv]) isEqualToString:f.version];
}

// Previews come over any connection: Wi-Fi, mobile data, a hotspot, Low Data Mode (the owner's choice).
static NSURLSession *PreviewSession(void) {
    static NSURLSession *session; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 20;
        session = [NSURLSession sessionWithConfiguration:cfg];
    });
    return session;
}

// The preview's bytes, or nil; *offline says whether that was for want of a
// connection, which isn't the song's fault.
static NSData *DownloadPreview(NSString *link, BOOL *offline) {
    *offline = NO;
    NSURL *url = [NSURL URLWithString:link];
    if (!url) return nil;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:kUserAgent forHTTPHeaderField:@"User-Agent"];
    __block NSData *data = nil; __block NSInteger status = 0; __block NSError *error = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[PreviewSession() dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; error = e;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) status = ((NSHTTPURLResponse *)r).statusCode;
        dispatch_semaphore_signal(sem);
    }] resume];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC))) { *offline = YES; return nil; }
    if (error) {
        NSArray *noNetwork = @[@(NSURLErrorNotConnectedToInternet), @(NSURLErrorNetworkConnectionLost), @(NSURLErrorDataNotAllowed),
                               @(NSURLErrorInternationalRoamingOff), @(NSURLErrorCallIsActive), @(NSURLErrorTimedOut)];
        *offline = [error.domain isEqualToString:NSURLErrorDomain] && [noNetwork containsObject:@(error.code)];
        return nil;
    }
    // A 30-second preview is about half a megabyte.
    return status >= 200 && status < 300 && data.length && data.length < 8 * 1024 * 1024 ? data : nil;
}

static NSTimeInterval Clock(void) { return [NSDate timeIntervalSinceReferenceDate]; }

static void NoteTiming(NSString *line) {
    YTMUTimingNote note;
    @synchronized ([YTMUFeatureStore class]) { note = sTimingNote; }
    if (note) note(line);
}

// A Deezer match that turned out to be another recording, and what came with it.
- (void)forgetDeezerMatch:(YTMUSongFeatures *)f {
    f.deezerId = nil; f.previewURL = nil; f.isrc = nil; f.rank = 0;
    f.genres = f.aiGenres ?: @[]; f.year = 0; f.explicitFlag = -1; f.bpm = 0; f.gain = 0;
    f.metadataDone = NO; f.detailsDone = NO;
}

- (YTMUListened)failedTry:(YTMUSongFeatures *)f {
    f.soundTries++;
    f.previewURL = nil; // a link that didn't work isn't used again
    if (f.soundTries >= kMaxSoundTries) return [self giveUpSound:f for:kAgainAfter];
    return YTMUListenedDone;
}

- (YTMUListened)giveUpSound:(YTMUSongFeatures *)f for:(NSTimeInterval)time {
    f.soundDone = YES;
    if (!f.sound) f.soundAgain = [NSDate timeIntervalSinceReferenceDate] + time;
    return YTMUListenedDone;
}

// The music model listens to the song's 30-second Deezer preview, or to as much of YouTube's own
// copy when Deezer has none (YTMUSongAudio), and the beat finder
// measures its speed there, whichever is asked for. The preview is
// deleted once it's been listened to.
- (YTMUListened)lookUpSound:(YTMUSongFeatures *)f lookups:(YTMULookup)lookups shouldStop:(BOOL (^)(void))shouldStop {
    // No model, or "Listen to songs" turned off (also while a run is listening): nothing is downloaded.
    if (![YTMUFeatureStore canListen]) return YTMUListenedLater;
    YTMUSoundModel *model = [YTMUSoundModel shared];
    if (!f.metadataDone) {
        YTMUAnswer answer = [self lookUpMetadata:f];
        if (answer != YTMUAnswered) return ListenedFor(answer); // not "not on Deezer"
    }
    // A preview link that still works is used as it is; else the track page gives a
    // fresh one, and shows whether the match is really this song.
    NSString *link = PreviewStillWorks(f.previewURL) ? f.previewURL : nil;
    for (int round = 0; !link && round < 2 && f.deezerId.length; round++) {
        YTMUAnswer answer;
        NSDictionary *track = [self deezerTrack:f answer:&answer];
        // Deezer can't be reached, or is too busy (4) or busy (700): later, and no more listening this run.
        if (answer != YTMUAnswered) return YTMUListenedNoNetwork;
        NSInteger error = DeezerError(track);
        if (error == 800) { // "no data": Deezer no longer has the track, so look the song up again
            if (round) break;
            f.deezerId = nil; f.previewURL = nil;
            answer = [self lookUpMetadata:f]; // keeps what the song has when nothing is found
            if (answer != YTMUAnswered) { f.metadataDone = NO; return ListenedFor(answer); }
            continue;
        }
        if (error || !track) break;
        if (TrackIsOff(track, f)) {
            if (round) break; // looked up again, and still not it
            [self forgetDeezerMatch:f];
            answer = [self lookUpMetadata:f];
            if (answer != YTMUAnswered) return ListenedFor(answer);
            continue;
        }
        [self applyTrack:track to:f];
        f.detailsDone = YES;
        link = f.previewURL.length ? f.previewURL : nil;
        if (!link) break; // Deezer has no preview of it
    }
    if (shouldStop && shouldStop()) return YTMUListenedLater;
    NSTimeInterval t0 = Clock();
    BOOL offline = NO;
    NSData *audio = link ? DownloadPreview(link, &offline) : nil;
    if (!audio && offline) return YTMUListenedNoNetwork;
    BOOL own = !audio;
    if (own) {
        YTMUSongAudioAnswer answer;
        audio = [YTMUSongAudio pieceOf:f.videoId answer:&answer];
        if (answer == YTMUSongAudioOffline) return YTMUListenedNoNetwork;
        // A preview that couldn't be had may be there the next time.
        if (!audio && (f.deezerId.length || answer == YTMUSongAudioNotNow)) return [self failedTry:f];
        if (!audio) return [self giveUpSound:f for:answer == YTMUSongAudioBlocked ? kAgainSoon : kAgainAfter];
    }
    NSTimeInterval t1 = Clock();
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"musicx-preview-%@.%@", [NSUUID UUID].UUIDString, own ? @"caf" : @"mp3"]];
    BOOL listen = (lookups & YTMULookupSound) && NeedsSound(f), measure = (lookups & YTMULookupSpeed) && NeedsSpeed(f);
    YTMUSoundLabels *labels = nil;
    double speed = 0, steady = 0;
    BOOL measured = NO;
    NSTimeInterval t2 = t1, t3 = t1, t4 = t1;
    BOOL quiet = NO;
    if ([audio writeToFile:path atomically:NO]) {
        // Downloaded without a place: the gate only holds back the model's work.
        YTMUListenGate *gate = [YTMUListenGate shared];
        [gate enter];
        quiet = gate.quiet;
        t2 = Clock();
        NSURL *file = [NSURL fileURLWithPath:path];
        if (listen) labels = [model labelsForAudioFile:file];
        t3 = Clock();
        if (measure && (labels || !listen)) measured = [model speedOfAudioFile:file bpm:&speed steady:&steady];
        t4 = Clock();
        [gate leave];
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    NoteTiming([NSString stringWithFormat:@"listened%@: download %.1f s (%lu KB), waited %.1f s, model %.1f s, speed %.1f s%@%@%@",
                own ? @" (YouTube's copy)" : @"", t1 - t0, (unsigned long)(audio.length / 1024), t2 - t1, t3 - t2, t4 - t3, quiet ? @", in the background" : @"",
                labels || !listen ? @"" : @", no labels", measured || !measure ? @"" : @", no speed"]);
    if (labels) { f.sound = labels; f.soundDone = YES; }
    if (measured) { f.speed = speed; f.speedSteady = steady; f.speedDone = YES; }
    if (listen ? labels != nil && (measured || !measure) : measured) return YTMUListenedDone;
    return [self failedTry:f]; // not audio, or under 2 seconds
}

// LRCLIB: lyrics excerpt and the instrumental flag.
- (YTMUAnswer)lookUpLyrics:(YTMUSongFeatures *)f {
    NSInteger status = 0;
    NSString *url = [NSString stringWithFormat:@"https://lrclib.net/api/get?artist_name=%@&track_name=%@", EncParam(f.artist ?: @""), EncParam(f.title ?: @"")];
    NSDictionary *hit = GetJSON(url, 0.1, &status);
    YTMUAnswer answer = AnswerFor(status); // 404: no exact match, which is an answer
    if (answer != YTMUAnswered) return answer;
    NSArray<YTMUSongName *> *names = NamesOf(f);
    for (NSUInteger i = 0; i < MIN(names.count, (NSUInteger)2) && ![hit isKindOfClass:[NSDictionary class]]; i++) {
        NSArray *results = GetJSON([NSString stringWithFormat:@"https://lrclib.net/api/search?q=%@", EncParam([NSString stringWithFormat:@"%@ %@", names[i].artists.firstObject ?: @"", names[i].title])], 0.1, &status);
        answer = AnswerFor(status);
        if (answer != YTMUAnswered) return answer;
        hit = nil;
        // This artist's song, this long: others have songs called the same, in other languages.
        for (NSDictionary *r in ([results isKindOfClass:[NSArray class]] ? results : @[])) {
            if (![r isKindOfClass:[NSDictionary class]] || ![r[@"trackName"] isKindOfClass:[NSString class]] || ![r[@"artistName"] isKindOfClass:[NSString class]] || LengthsDiffer(r[@"duration"], f.duration)) continue;
            for (YTMUSongName *name in names) if (IsNamed(name, r[@"trackName"], r[@"artistName"])) { hit = r; break; }
            if (hit) break;
        }
    }
    f.lyricsDone = YES;
    // Looked up again: what the words before said goes with them.
    if (f.lyrics.length && f.instrumental == 0) f.instrumental = -1;
    f.lyrics = nil;
    f.language = f.aiKnown ? f.aiLanguage : nil;
    if (![hit isKindOfClass:[NSDictionary class]]) return YTMUAnswered;
    if ([hit[@"instrumental"] isKindOfClass:[NSNumber class]]) f.instrumental = [hit[@"instrumental"] boolValue] ? 1 : 0;
    NSString *plain = [hit[@"plainLyrics"] isKindOfClass:[NSString class]] ? hit[@"plainLyrics"] : nil;
    if (plain.length) {
        f.instrumental = 0;
        NSString *flat = [[plain componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
        f.lyrics = flat.length > 800 ? [flat substringToIndex:800] : flat;
    }
    return YTMUAnswered;
}

// MusicBrainz: whether the artist is a woman, a man or a group.
- (YTMUAnswer)lookUpGender:(YTMUSongFeatures *)f {
    NSString *key = Normalize(f.artist);
    if (!key.length) { f.genderDone = YES; return YTMUAnswered; }
    NSString *cached;
    @synchronized (self) { cached = self.artistGender[key]; }
    if (!cached) {
        NSString *q = [NSString stringWithFormat:@"artist:\"%@\"", f.artist];
        NSInteger status = 0;
        NSDictionary *res = GetJSON([NSString stringWithFormat:@"https://musicbrainz.org/ws/2/artist/?fmt=json&limit=1&query=%@", EncParam(q)], 1.1, &status);
        YTMUAnswer answer = AnswerFor(status); // MusicBrainz answers 503 when asked too often
        if (answer != YTMUAnswered) return answer;
        NSDictionary *a = [res[@"artists"] isKindOfClass:[NSArray class]] ? [res[@"artists"] firstObject] : nil;
        cached = @"";
        if (a && [a[@"score"] integerValue] >= 90) {
            NSString *type = [a[@"type"] isKindOfClass:[NSString class]] ? [a[@"type"] lowercaseString] : @"";
            NSString *gender = [a[@"gender"] isKindOfClass:[NSString class]] ? [a[@"gender"] lowercaseString] : @"";
            if ([type isEqualToString:@"group"]) cached = @"group";
            else if ([gender isEqualToString:@"female"] || [gender isEqualToString:@"male"]) cached = gender;
        }
        if (res) @synchronized (self) { self.artistGender[key] = cached; }
    }
    f.vocalGender = cached.length ? cached : nil;
    f.genderDone = YES;
    return YTMUAnswered;
}

// Lookups that went unanswered too many times in a row: the song keeps what it has, as
// when nothing is found.
- (void)giveUpLookups:(YTMULookup)lookups for:(YTMUSongFeatures *)f {
    if (lookups & (YTMULookupMetadata | YTMULookupDetails)) {
        f.metadataDone = YES;
        if ((lookups & YTMULookupDetails) || !f.deezerId.length) f.detailsDone = YES; // no match: nothing more to find
    }
    if (lookups & YTMULookupLyrics) f.lyricsDone = YES;
    if (lookups & YTMULookupGender) f.genderDone = YES;
}

- (void)enrich:(NSArray<YTMUTrack *> *)tracks gender:(BOOL)includeGender
      progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop {
    [self enrich:tracks lookups:YTMULookupAll | (includeGender ? YTMULookupGender : 0) progress:progress shouldStop:shouldStop];
}

- (void)enrich:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
      progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop {
    [self enrich:tracks lookups:lookups progress:progress shouldStop:shouldStop each:nil];
}

- (void)enrich:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
      progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop
          each:(void (^)(YTMUSongFeatures *))each {
    [self enrichPass:tracks lookups:lookups progress:progress shouldStop:shouldStop each:each];
}

// One go over the songs that still need something. Returns YES when a lookup found no network.
- (BOOL)enrichPass:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
          progress:(void (^)(NSUInteger, NSUInteger))progress shouldStop:(BOOL (^)(void))shouldStop
              each:(void (^)(YTMUSongFeatures *))each {
    NSArray<YTMUSongFeatures *> *all = [self baseFeaturesFor:tracks];
    NSMutableArray<YTMUSongFeatures *> *todo = [NSMutableArray array];
    for (YTMUSongFeatures *f in all) if (NeedsLookup(f, lookups)) [todo addObject:f];
    if (!todo.count) { if (progress) progress(0, 0); return NO; }

    __block NSUInteger done = 0;
    __block BOOL returned = NO; // the caller has moved on: no more progress calls
    __block BOOL offline = NO;  // a preview couldn't be downloaded for want of a connection: no more listening in this go
    __block BOOL noNetwork = NO; // a lookup found no network at all: nothing more is looked up this run
    NSObject *lock = [NSObject new];
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 8; // each service is paced on its own, so this only hides waiting
    // Listening (a download, then the model) is slow, so it has its own queue: the other songs'
    // lookups never wait for it. With YTMULookupSoundAlongside (a playlist being made) the run
    // doesn't wait for it either once those are done. Four at a time: while the model listens
    // to two songs (its limit), the next two previews download.
    NSOperationQueue *listening = [NSOperationQueue new];
    listening.name = @"Musicx listening";
    listening.maxConcurrentOperationCount = 4;
    BOOL waitToListen = !(lookups & YTMULookupSoundAlongside);
    void (^finished)(YTMUSongFeatures *, BOOL) = ^(YTMUSongFeatures *f, BOOL mine) {
        NSUInteger n; BOOL report;
        @synchronized (lock) { n = ++done; report = !returned; }
        if (each && mine && report) each(f);
        if (progress && report) progress(n, todo.count);
        if (n % 50 == 0) [self save];
    };
    for (YTMUSongFeatures *f in todo) {
        [queue addOperationWithBlock:^{
            if (shouldStop && shouldStop()) return;
            // Another run (the background library analysis, or a playlist being
            // made) may be looking this song up already: leave it to that one.
            NSString *vid = f.videoId ?: @"";
            BOOL mine;
            @synchronized (self) {
                mine = ![self.inFlight containsObject:vid];
                if (mine) [self.inFlight addObject:vid];
            }
            BOOL hear = NO, counted = mine;
            BOOL skip;
            @synchronized (lock) { skip = noNetwork; }
            if (mine && skip) { // no network: left for a later run, nothing counted
                counted = NO;
                @synchronized (self) { [self.inFlight removeObject:vid]; }
            } else if (mine) {
                BOOL looked = NO, deezerFailed = NO;
                YTMUAnswer worst = YTMUAnswered, answer;
                if ((lookups & YTMULookupMetadata) && !f.metadataDone) {
                    answer = [self lookUpMetadata:f]; looked = YES;
                    worst = MAX(worst, answer); deezerFailed = answer != YTMUAnswered;
                }
                if (worst != YTMUOffline && !deezerFailed && (lookups & YTMULookupDetails) && !f.detailsDone) {
                    answer = [self lookUpDetails:f]; looked = YES; worst = MAX(worst, answer);
                }
                if (worst != YTMUOffline && (lookups & YTMULookupLyrics) && !f.lyricsDone) {
                    answer = [self lookUpLyrics:f]; looked = YES; worst = MAX(worst, answer);
                }
                if (worst != YTMUOffline && (lookups & YTMULookupGender) && !f.genderDone) {
                    answer = [self lookUpGender:f]; looked = YES; worst = MAX(worst, answer);
                }
                // No answer isn't "nothing found": the song is looked up again later, and given up
                // on after a few tries in a row; with no network at all the run stops looking up.
                if (worst == YTMUOffline) @synchronized (lock) { noNetwork = YES; }
                else if (worst == YTMUNoAnswer && ++f.lookupTries >= kMaxLookupTries) [self giveUpLookups:lookups for:f];
                else if (worst == YTMUAnswered && looked) f.lookupTries = 0;
                counted = !NeedsLookup(f, lookups & ~(YTMULookupSound | YTMULookupSpeed | YTMULookupSoundAlongside)); // left for later: not counted
                hear = worst != YTMUOffline && NeedsPreview(f, lookups);
                if (looked || !hear) [self recompute:f]; // in use from now on, while the song waits to be heard
                @synchronized (self) { [self.inFlight removeObject:vid]; self.dirty = YES; }
                if (hear) {
                    // In flight again only while it's listened to; not at all once the run has
                    // stopped (or, alongside, moved on) before its turn.
                    [listening addOperationWithBlock:^{
                        BOOL go, again = NO;
                        @synchronized (lock) { go = !offline && !noNetwork && (waitToListen || !returned); }
                        if (go && shouldStop && shouldStop()) go = NO;
                        if (go) @synchronized (self) {
                            again = NeedsPreview(f, lookups) && ![self.inFlight containsObject:vid];
                            if (again) [self.inFlight addObject:vid];
                        }
                        if (again) {
                            if ([self lookUpSound:f lookups:lookups shouldStop:shouldStop] == YTMUListenedNoNetwork)
                                @synchronized (lock) { offline = YES; }
                            [self recompute:f];
                            @synchronized (self) { [self.inFlight removeObject:vid]; self.dirty = YES; }
                        }
                        if (waitToListen) finished(f, YES);
                    }];
                }
            }
            if (!hear || !waitToListen) finished(f, counted);
        }];
    }
    // Wait for all of them, or until told to stop.
    while (queue.operationCount > 0 || (waitToListen && listening.operationCount > 0)) {
        if (shouldStop && shouldStop()) { [queue cancelAllOperations]; break; }
        [NSThread sleepForTimeInterval:0.1];
    }
    @synchronized (lock) { returned = YES; }
    // After the ones still running. Listening isn't cancelled: a song still waiting to be
    // heard sees the run is over and is left for later.
    [queue addBarrierBlock:^{ [self save]; }];
    [listening addBarrierBlock:^{ [self save]; }];
    [self learnArtistLanguages];
    BOOL none;
    @synchronized (lock) { none = noNetwork; }
    return none;
}

@end
