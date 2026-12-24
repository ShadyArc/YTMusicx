#import "YTMUPlaylistEngine.h"
#import "YTMUAIClient.h"
#import "YTMULibrary.h"
#import "YTMUListenLog.h"
#import "YTMUSongCopies.h"
#import "YTMUMixing.h"
#import "MusicModel/mx_order.h"
#import "MusicModel/mx_pair.h"
#import "../Musicx/MXProbe.h"
#import "../Musicx/MXDreamUI.h"

static const double kRejected = -1000;

// How well a song fits the rules of the request. select takes the levels in
// order, so it only goes further when it runs out of songs.
typedef NS_ENUM(NSInteger, YTMUFit) {
    YTMUFitYes = 0,         // fits
    YTMUFitUnchecked = 1,   // can't be checked yet (language in English letters, explicit flag or vocals unknown)
    YTMUFitLoosened = 2,    // only with the mood or tempo limits loosened
    YTMUFitIfChecked = 3,   // only once its year or language is known to be right: not picked as it is, but worth looking up
    YTMUFitNo = 99,         // ruled out
};

// Kinds of YouTube Music search, as bits.
typedef NS_OPTIONS(NSUInteger, YTMUSearchKind) {
    YTMUSearchRadio    = 0,      // not a search: what plays after a song
    YTMUSearchLanguage = 1 << 0, // in the language asked for, so its songs are in it
    YTMUSearchEra      = 1 << 1, // for the years asked for
    YTMUSearchArtist   = 1 << 2, // for an artist asked for
    YTMUSearchVibe     = 1 << 3, // the request itself
    YTMUSearchPicks    = 1 << 4, // not a search: YouTube Music's own picks for them (Discover Mix, My Supermix)
};

@interface YTMUPlaylistItem ()
@property (nonatomic) YTMUFit fit;
@property (nonatomic, copy) NSString *searchLanguage; // came up searching in this language
@property (nonatomic) BOOL fromEraSearch;             // came up searching for the years asked for
@property (nonatomic) NSUInteger searchRank;          // best place in a search's results (1 = top), 0 = none
@property (nonatomic, copy) NSString *artistKey;      // main artist, normalized
@property (nonatomic, copy) NSString *names;          // every artist name on the song, normalized
@property (nonatomic) BOOL offTaste;                  // a new song that sounds like nothing they play lately: left out
@property (nonatomic) double match;                   // how well it fits the request: the score without what they play
@property (nonatomic) NSUInteger pickRank;            // place in YouTube Music's picks for them, 0 = not in them
@property (nonatomic) NSUInteger radioVotes;          // how many of the radios made from their songs play it
@property (nonatomic, copy) NSString *recordingKey;        // the recording (YTMUSongCopies): copies of it are this song
@property (nonatomic) double heardNear;                // how close it sounds to the songs named or their favourites, 0-1 in this pool; -1 not known
@property (nonatomic) double heardMood;                // how well its sound fits the moods asked for; -1 not compared
@property (nonatomic, copy) NSString *playlistName;    // in their playlist of this name, which the request used
@property (nonatomic) double dayLift;                  // how much more than usual they play it at the part of day asked for, -1...1
@end

@implementation YTMUPlaylistItem
- (NSString *)label {
    NSString *artist = self.features.artist.length ? self.features.artist : self.track.artist;
    return artist.length ? [NSString stringWithFormat:@"%@ — %@", self.track.title, artist] : self.track.title;
}
@end

static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

// Energy and how happy a song is: what the music model heard decides; the estimates (text,
// tempo, genre, the AI's guess) are only for songs it hasn't heard.
static double EnergyOf(YTMUSongFeatures *f) {
    double heard = f.sound ? f.sound.energy : -1;
    return heard >= 0 ? heard : f.energy;
}
// What they did with a song, with every copy of it (its video, a lyrics upload…) counted.
static YTMUListenStats *StatsOf(YTMUTrack *t) {
    YTMUListenLog *log = [YTMUListenLog shared];
    if (!t.otherCopies.count) return [log statsFor:t.videoId];
    YTMUListenStats *sum = nil;
    NSArray *vids = [@[t.videoId ?: @""] arrayByAddingObjectsFromArray:t.otherCopies];
    for (NSString *vid in vids) {
        YTMUListenStats *s = [log statsFor:vid];
        if (!s) continue;
        if (!sum) sum = [YTMUListenStats new];
        sum.full += s.full; sum.partial += s.partial; sum.skips += s.skips;
        sum.sampled += s.sampled; sum.unattended += s.unattended;
        sum.lastFull = MAX(sum.lastFull, s.lastFull);
        if (s.dayParts.count == 4) {
            NSMutableArray *parts = [(sum.dayParts ?: @[@0, @0, @0, @0]) mutableCopy];
            for (NSUInteger p = 0; p < 4; p++) parts[p] = @([parts[p] unsignedIntegerValue] + [s.dayParts[p] unsignedIntegerValue]);
            sum.dayParts = parts;
        }
    }
    // A full listen of any copy cancels the skips of the others before it.
    for (NSString *vid in vids) {
        YTMUListenStats *s = [log statsFor:vid];
        if (!s || s.lastSkip <= sum.lastFull) continue;
        sum.skipWeight += s.skipWeight;
        sum.lastSkip = MAX(sum.lastSkip, s.lastSkip);
    }
    return sum;
}

static double ValenceOf(YTMUSongFeatures *f) {
    double heard = f.sound ? f.sound.valence : -1;
    return heard >= 0 ? heard : f.valence;
}

static BOOL SameArtist(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
    if (!a || !b) return NO;
    return a.features.artist.length && [a.features.artist caseInsensitiveCompare:b.features.artist] == NSOrderedSame;
}

static BOOL Everywhere(YTMUVibeQuery *q) { return (q.sources & YTMULibrarySourceEverywhere) != 0; }

// Names folded for matching: "Juice WRLD", "juice wrld", "JuiceWRLD" all match.
static NSString *Norm(NSString *s) { return [YTMUVibeInterpreter normalizedName:s ?: @""]; }
static BOOL NameIn(NSString *normName, NSString *normText) { return [YTMUVibeInterpreter normalizedName:normName occursIn:normText]; }

static NSArray<NSString *> *NormAll(NSArray<NSString *> *names) {
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    for (NSString *n in names) { NSString *k = Norm(n); if (k.length) [out addObject:k]; }
    return out.array;
}

// A word or phrase ("remix", "sped up") as whole words, also as "remixes", "remixed".
static BOOL TermIn(NSString *term, NSString *text) {
    if (!term.length || !text.length) return NO;
    NSString *t = [NSString stringWithFormat:@" %@ ", text];
    for (NSString *suffix in @[@"", @"s", @"es", @"ed", @"d"])
        if ([t containsString:[NSString stringWithFormat:@" %@%@ ", term, suffix]]) return YES;
    return NO;
}

// The artists a title says are on the song: "Song (feat. X)", "Song (with X & Y)", "Song ft. X".
static NSString *FeaturedIn(NSString *title) {
    if (!title.length) return @"";
    static NSRegularExpression *re; static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:
              @"[\\(\\[]\\s*(?:feat\\.?|ft\\.?|featuring|with)\\s+([^\\)\\]]+)|\\s(?:feat\\.?|ft\\.?|featuring)\\s+(.+)$"
                                                      options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSMutableString *out = [NSMutableString string];
    for (NSTextCheckingResult *m in [re matchesInString:title options:0 range:NSMakeRange(0, title.length)])
        for (NSUInteger g = 1; g < m.numberOfRanges; g++) {
            NSRange r = [m rangeAtIndex:g];
            if (r.location != NSNotFound) { [out appendString:@" / "]; [out appendString:[title substringWithRange:r]]; }
        }
    return out;
}

static NSString *PrimaryPiece(NSString *artistInfo) {
    return [[artistInfo ?: @"" componentsSeparatedByString:@" · "] firstObject] ?: @"";
}

// Runs fn on every input, `width` at a time, and returns the results in the
// same order (NSNull for nil, and for ones still running after `timeout`).
static NSArray *ParallelMap(NSArray *inputs, NSUInteger width, NSTimeInterval timeout, id (^fn)(id input),
                            void (^finished)(NSUInteger done, NSUInteger total)) {
    NSUInteger n = inputs.count;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger i = 0; i < n; i++) [out addObject:[NSNull null]];
    if (!n) return out;
    dispatch_group_t group = dispatch_group_create();
    dispatch_semaphore_t slots = dispatch_semaphore_create((long)MAX((NSUInteger)1, width));
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    __block NSUInteger done = 0;
    __block BOOL returned = NO;
    for (NSUInteger i = 0; i < n; i++) {
        id input = inputs[i];
        dispatch_group_async(group, queue, ^{
            dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
            id r = fn(input);
            dispatch_semaphore_signal(slots);
            NSUInteger d; BOOL report;
            @synchronized (out) { if (r) out[i] = r; d = ++done; report = !returned; }
            if (finished && report) finished(d, n);
        });
    }
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)));
    @synchronized (out) { returned = YES; return [out copy]; }
}

// Whether a song still needs any of these lookups (or the AI's labels).
static BOOL Unchecked(YTMUSongFeatures *f, YTMULookup l, BOOL ai) {
    return ((l & YTMULookupMetadata) && !f.metadataDone) || ((l & YTMULookupDetails) && !f.detailsDone) ||
           ((l & YTMULookupLyrics) && !f.lyricsDone) || ((l & YTMULookupGender) && !f.genderDone) ||
           ((l & YTMULookupSound) && !f.soundDone) || (ai && !f.aiDone);
}

static NSString *WhereText(NSUInteger sources) {
    NSUInteger s = sources & YTMULibrarySourceBoth;
    if (s == YTMULibrarySourceLiked) return @"your liked songs";
    if (s == YTMULibrarySourceHistory) return @"your history";
    return @"your liked songs and history";
}

@interface YTMUPlaylistEngine ()
@property (nonatomic, strong) NSArray<YTMUTrack *> *library;
@property (nonatomic, strong, readwrite) YTMUVibeQuery *query;
@property (nonatomic, copy, readwrite) NSString *shortfallNote;
@property (nonatomic, strong) NSData *queryVector;
@property (nonatomic, strong) NSMutableArray<YTMUPlaylistItem *> *candidates; // library + new finds, scored
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUPlaylistItem *> *byId;
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUPlaylistItem *> *byRecording; // one song per recording
@property (nonatomic, strong) NSMutableSet<NSString *> *dropped;  // taken out by the user: never back
// The rules of the request, normalized once.
@property (nonatomic, copy) NSArray<NSString *> *wanted, *excludedArtists, *excludedTerms, *similar;
// "Songs like X": the resolved seed songs, their artists and what YouTube Music plays after them.
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *seedItems;
@property (nonatomic, strong) NSSet<NSString *> *seedIds, *seedArtists, *seedRecordings;
@property (nonatomic, strong) NSMutableSet<NSString *> *radioArtists;
@property (nonatomic, copy) NSArray<YTMUTrack *> *seedRadio;
@property (nonatomic, copy) NSArray<NSString *> *preparedSeeds;
// Searches and radio already done, so refinements only add what's new. Searches
// made for their own songs only are made again for Everywhere, to keep the new finds.
@property (nonatomic, strong) NSMutableSet<NSString *> *searched, *searchedEverywhere, *radioFetched;
@property (nonatomic) BOOL picksFetched;
// Language: artists seen in searches per language, and what each artist sings in.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSCountedSet *> *searchArtistVotes;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *artistLanguages;
// How much they really listen to each artist (normalized name -> listens).
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *artistListens;
@property (nonatomic) YTMUFit lastLevel;
// The AI's name for the playlist, asked for while the songs are looked up.
@property (atomic, strong) dispatch_group_t naming;
@property (atomic, strong) YTMUVibeQuery *namingQuery;
@property (atomic, copy) NSDictionary *aiName;
@property (nonatomic) BOOL refining; // inside apply:, for the wording of notes
@property (atomic) BOOL cancelled;
@end

@implementation YTMUPlaylistEngine

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library {
    if ((self = [super init])) {
        // Copies of one recording are one song: the most played kept, plays and listens added up.
        _library = [YTMUSongCopies mergeCopies:library ?: @[] plays:^NSUInteger(YTMUTrack *t) {
            return t.playCount + [[YTMUListenLog shared] statsFor:t.videoId].full;
        }];
        _candidates = [NSMutableArray array];
        _byId = [NSMutableDictionary dictionary];
        _byRecording = [NSMutableDictionary dictionary];
        _dropped = [NSMutableSet set];
        _radioArtists = [NSMutableSet set];
        _searched = [NSMutableSet set];
        _searchedEverywhere = [NSMutableSet set];
        _radioFetched = [NSMutableSet set];
        _searchArtistVotes = [NSMutableDictionary dictionary];
        _seedItems = @[]; _seedIds = [NSSet set]; _seedArtists = [NSSet set]; _seedRecordings = [NSSet set]; _seedRadio = @[];
        NSMutableDictionary *listens = [NSMutableDictionary dictionary];
        for (NSArray *pair in [[YTMUListenLog shared] topArtists:300]) {
            if (pair.count < 2) continue;
            NSString *n = Norm(pair[0]);
            if (n.length) listens[n] = @([listens[n] unsignedIntegerValue] + [pair[1] unsignedIntegerValue]);
        }
        _artistListens = listens;
    }
    return self;
}

#pragma mark - Language

// The language a title is written in, from its script (Sinhala, Tamil, Hangul…).
// Latin-script titles say nothing, since many languages are written in English letters.
static NSString *ScriptLanguage(NSString *text) {
    static const struct { unichar lo, hi; const char *code; } ranges[] = {
        {0x0D80, 0x0DFF, "si"}, {0x0B80, 0x0BFF, "ta"}, {0x0D00, 0x0D7F, "ml"}, {0x0C00, 0x0C7F, "te"},
        {0x0C80, 0x0CFF, "kn"}, {0x0980, 0x09FF, "bn"}, {0x0A00, 0x0A7F, "pa"}, {0x0A80, 0x0AFF, "gu"},
        {0x0900, 0x097F, "hi"}, {0x0E00, 0x0E7F, "th"}, {0x0E80, 0x0EFF, "lo"}, {0x1000, 0x109F, "my"},
        {0x1780, 0x17FF, "km"}, {0xAC00, 0xD7AF, "ko"}, {0x1100, 0x11FF, "ko"}, {0x3040, 0x30FF, "ja"},
        {0x4E00, 0x9FFF, "zh"}, {0x0600, 0x06FF, "ar"}, {0x0590, 0x05FF, "he"}, {0x0370, 0x03FF, "el"},
        {0x0400, 0x04FF, "ru"},
    };
    const NSUInteger n = sizeof(ranges) / sizeof(ranges[0]);
    NSUInteger counts[sizeof(ranges) / sizeof(ranges[0])] = {0};
    NSUInteger len = MIN(text.length, (NSUInteger)200);
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 0x0370) continue;
        for (NSUInteger r = 0; r < n; r++) if (c >= ranges[r].lo && c <= ranges[r].hi) { counts[r]++; break; }
    }
    NSUInteger best = NSNotFound, most = 1;
    for (NSUInteger r = 0; r < n; r++) if (counts[r] > most) { most = counts[r]; best = r; }
    if (best == NSNotFound) return nil;
    // Japanese titles mix kana with kanji: any kana means Japanese.
    NSString *code = @(ranges[best].code);
    if ([code isEqualToString:@"zh"]) for (NSUInteger r = 0; r < n; r++) if (counts[r] && !strcmp(ranges[r].code, "ja")) return @"ja";
    return code;
}

// Same language, allowing for shared scripts (Devanagari, Arabic script).
static BOOL SameLanguage(NSString *a, NSString *b) {
    if (!a || !b) return NO;
    if ([a isEqualToString:b]) return YES;
    NSSet *devanagari = [NSSet setWithObjects:@"hi", @"mr", @"ne", nil], *arabic = [NSSet setWithObjects:@"ar", @"ur", @"fa", nil];
    return ([devanagari containsObject:a] && [devanagari containsObject:b]) || ([arabic containsObject:a] && [arabic containsObject:b]);
}

static BOOL LanguageIn(NSString *lang, NSArray<NSString *> *list) {
    for (NSString *l in list) if (SameLanguage(lang, l)) return YES;
    return NO;
}

// Languages normally written in English letters. A song whose language can't
// be told may be in one of these; for the others (Sinhala, Hindi, Korean…) a
// song is only taken once something shows it's in that language.
static BOOL WrittenInLatin(NSString *code) {
    static NSSet *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[@"en", @"es", @"fr", @"de", @"it", @"pt", @"nl", @"sv", @"no", @"nb", @"da", @"fi", @"is",
                                  @"pl", @"cs", @"sk", @"sl", @"hr", @"bs", @"ro", @"hu", @"tr", @"id", @"ms", @"tl", @"sw",
                                  @"vi", @"ca", @"eu", @"gl", @"ga", @"cy", @"af", @"et", @"lv", @"lt", @"sq", @"mt", @"so",
                                  @"yo", @"ig", @"ha", @"zu", @"xh", @"mi", @"haw"]];
    });
    return [s containsObject:code];
}

- (NSString *)artistKeyOf:(YTMUPlaylistItem *)it {
    if (!it.artistKey) it.artistKey = Norm(it.features.artist.length ? it.features.artist : PrimaryPiece(it.track.artist));
    return it.artistKey;
}

// A language we can be sure of: the title's script, the AI (for songs it
// knows), or a search in that language.
- (NSString *)sureLanguageOf:(YTMUPlaylistItem *)it {
    NSString *script = ScriptLanguage([NSString stringWithFormat:@"%@ %@", it.track.title ?: @"", it.track.artist ?: @""]);
    if (script) return script;
    YTMUSongFeatures *f = it.features;
    if (f.aiKnown && f.aiLanguage.length) return f.aiLanguage;
    return it.searchLanguage.length ? it.searchLanguage : nil;
}

// The song's language from the best sign there is; what its artist sings in
// comes before its lyrics, since lyrics in English letters often fool that one.
- (NSString *)languageOf:(YTMUPlaylistItem *)it {
    NSString *sure = [self sureLanguageOf:it];
    if (sure) return sure;
    NSString *byArtist = self.artistLanguages[[self artistKeyOf:it]];
    if (byArtist) return byArtist;
    return it.features.language.length ? it.features.language : nil;
}

// 1 = in a wanted language, -1 = known to be in another one, 0 = unknown.
- (NSInteger)languageMatch:(YTMUPlaylistItem *)it {
    NSString *l = [self languageOf:it];
    if (!l) return 0;
    return LanguageIn(l, self.query.languages) ? 1 : -1;
}

// Before scoring: learn each artist's language from the songs we're sure about
// and from searches in that language, so their other songs (often titled in
// English letters) count too.
- (void)prepareLanguages {
    YTMUVibeQuery *q = self.query;
    if (!q.languages.count && !q.excludeLanguages.count) { self.artistLanguages = nil; return; }
    NSMutableDictionary<NSString *, NSCountedSet *> *votes = [NSMutableDictionary dictionary];
    for (YTMUPlaylistItem *it in self.candidates) {
        NSString *artist = [self artistKeyOf:it], *sure = artist.length ? [self sureLanguageOf:it] : nil;
        if (!sure) continue;
        NSCountedSet *set = votes[artist];
        if (!set) { set = [NSCountedSet set]; votes[artist] = set; }
        [set addObject:sure];
    }
    for (NSString *artist in self.searchArtistVotes) {
        NSCountedSet *set = votes[artist];
        if (!set) { set = [NSCountedSet set]; votes[artist] = set; }
        for (NSString *l in self.searchArtistVotes[artist])
            for (NSUInteger i = 0; i < [self.searchArtistVotes[artist] countForObject:l]; i++) [set addObject:l];
    }
    NSMutableDictionary *langs = [NSMutableDictionary dictionary];
    for (NSString *artist in votes) {
        NSCountedSet *set = votes[artist];
        NSString *top = nil; NSUInteger most = 0, total = 0;
        for (NSString *l in set) { NSUInteger c = [set countForObject:l]; total += c; if (c > most) { most = c; top = l; } }
        if (top && most * 2 > total) langs[artist] = top;
    }
    self.artistLanguages = langs;
}

#pragma mark - The rules of the request

// 1 = from the years asked for, -1 = known to be from other years, 0 = unknown
// (or just outside, where release dates of reissues often differ).
- (NSInteger)eraMatch:(YTMUPlaylistItem *)it {
    YTMUVibeQuery *q = self.query;
    if (!q.yearFrom && !q.yearTo) return 1;
    YTMUSongFeatures *f = it.features;
    // The AI knows when a song first came out; the metadata year can be a later reissue's.
    NSInteger y = f.aiKnown && f.aiYear > 0 ? f.aiYear : f.year;
    if (y > 0) {
        NSInteger from = q.yearFrom, to = q.yearTo;
        if ((!from || y >= from) && (!to || y <= to)) return 1;
        if ((from && y == from - 1) || (to && y == to + 1)) return 0;
        return -1;
    }
    return it.fromEraSearch ? 1 : 0;
}

static BOOL GenreMatches(NSArray<NSString *> *songGenres, NSString *genre) {
    for (NSString *syn in [YTMUVibeInterpreter genreSynonyms:genre])
        for (NSString *g in songGenres) if ([g containsString:syn]) return YES;
    return NO;
}

// Sung or instrumental (1 instrumental, 0 sung, -1 unknown) and the singer's voice: what the
// lyrics and MusicBrainz found, else what the music model heard when it's sure.
static NSInteger Instrumental(YTMUSongFeatures *f) {
    if (f.instrumental >= 0) return f.instrumental;
    YTMUSoundLabels *heard = f.sound;
    return heard ? [heard instrumental] : -1;
}

static NSString *Singer(YTMUSongFeatures *f) {
    return f.vocalGender ?: [f.sound singer];
}

- (NSString *)namesOf:(YTMUPlaylistItem *)it {
    if (!it.names)
        it.names = Norm([NSString stringWithFormat:@"%@ / %@ / %@", it.track.artist ?: @"", it.features.artist ?: @"", FeaturedIn(it.track.title)]);
    return it.names;
}

// Whether the song is by, or features, one of these artists (normalized names).
- (BOOL)item:(YTMUPlaylistItem *)it isBy:(NSArray<NSString *> *)artists {
    for (NSString *a in artists) {
        if (!a.length) continue;
        // Short names ("Sia", "Air") only as the main artist: elsewhere they'd match album names.
        if (a.length <= 3 ? [[self artistKeyOf:it] isEqualToString:a] : NameIn(a, [self namesOf:it])) return YES;
    }
    return NO;
}

- (BOOL)hasExcludedTerm:(YTMUPlaylistItem *)it {
    NSString *words = Norm([NSString stringWithFormat:@"%@ / %@ / %@", it.track.title ?: @"", it.track.artist ?: @"",
                            [it.features.genres componentsJoinedByString:@" / "]]);
    for (NSString *t in self.excludedTerms) if (TermIn(t, words)) return YES;
    return NO;
}

// Their own songs count when they're in the sources picked: liked songs, and
// history (YouTube Music's, plus songs this tweak saw them really listen to).
- (BOOL)inSources:(YTMUTrack *)t {
    NSUInteger s = self.query.sources & YTMULibrarySourceBoth;
    if (!s) s = YTMULibrarySourceBoth; // "Everywhere" on its own still includes their songs
    if ((s & YTMULibrarySourceLiked) && [t.source isEqualToString:@"liked"]) return YES;
    if (!(s & YTMULibrarySourceHistory)) return NO;
    if ([t.source isEqualToString:@"history"] || t.playCount > 0) return YES;
    return StatsOf(t).attended > 0;
}

// The rules: what the user asked for and ruled out is never broken. What
// can't be checked yet is taken only after everything that surely fits.
- (YTMUFit)fitOf:(YTMUPlaylistItem *)it {
    YTMUVibeQuery *q = self.query;
    YTMUSongFeatures *f = it.features;
    NSString *vid = it.track.videoId ?: @"";
    if ([self.seedIds containsObject:vid] || [self.dropped containsObject:vid]) return YTMUFitNo; // "like X" means other songs than X
    if (it.recordingKey.length && [self.seedRecordings containsObject:it.recordingKey]) return YTMUFitNo;  // nor X's video
    if (it.discovery ? !Everywhere(q) : ![self inSources:it.track]) return YTMUFitNo;
    if (self.wanted.count && ![self item:it isBy:self.wanted]) return YTMUFitNo;
    if (self.excludedArtists.count && [self item:it isBy:self.excludedArtists]) return YTMUFitNo;
    if (self.excludedTerms.count && [self hasExcludedTerm:it]) return YTMUFitNo;
    for (NSString *g in q.excludeGenres) if (GenreMatches(f.genres, g)) return YTMUFitNo;
    if (!q.allowExplicit && f.explicitFlag == 1) return YTMUFitNo;
    if ([q.vocals isEqualToString:@"instrumental"] && Instrumental(f) == 0) return YTMUFitNo;
    NSString *singer = Singer(f);
    if (([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]) && singer &&
        ![singer isEqualToString:@"group"] && ![singer isEqualToString:q.vocals]) return YTMUFitNo;
    if (q.excludeLanguages.count) {
        NSString *l = [self languageOf:it];
        if (l && LanguageIn(l, q.excludeLanguages)) return YTMUFitNo;
    }
    // A skip means "not now": a song skipped and never listened through rests a few weeks
    // (a week or so after one skip the first time it was heard), then can come back.
    if (Resting(StatsOf(it.track), it.track, [[NSDate date] timeIntervalSince1970])) return YTMUFitNo;

    // Years and languages asked for are never guessed: a song whose year isn't
    // known is taken only once a lookup shows it's from those years. Same for
    // languages with their own script (Sinhala, Hindi, Korean…); for languages
    // written in English letters, an unknown song may still be taken after the sure ones.
    YTMUFit fit = YTMUFitYes;
    NSInteger era = [self eraMatch:it];
    if (era < 0) return YTMUFitNo;
    BOOL unsure = era == 0;
    if (q.languages.count) {
        NSInteger m = [self languageMatch:it];
        if (m < 0) return YTMUFitNo;
        if (m == 0) {
            BOOL latin = NO;
            for (NSString *l in q.languages) if (WrittenInLatin(l)) latin = YES;
            if (!latin) unsure = YES;
            else fit = YTMUFitUnchecked;
        }
    }
    if (unsure) return YTMUFitIfChecked;
    if (!q.allowExplicit && f.explicitFlag < 0) fit = YTMUFitUnchecked;
    if ([q.vocals isEqualToString:@"instrumental"] && Instrumental(f) < 0) fit = YTMUFitUnchecked;
    BOOL outside = (q.minValence >= 0 && ValenceOf(f) < q.minValence - 0.15) || (q.maxEnergy >= 0 && EnergyOf(f) > q.maxEnergy + 0.15) ||
                   (f.tempo > 0 && ((q.minTempo > 0 && f.tempo < q.minTempo - 10) || (q.maxTempo > 0 && f.tempo > q.maxTempo + 10)));
    if (outside) fit = YTMUFitLoosened;
    return fit;
}

#pragma mark - Scoring

// How much they're into a song now. YouTube Music's Replay Mix (its own most played lately)
// counts most; then real listens this tweak saw, recent ones most (a month ago counts half;
// skips count against, and plays while nobody was there count for nothing); then plays in the
// history, the most recent most; then a like. What someone played a lot long ago says less
// about their taste now.
static const double kRestDays = 21;

static BOOL Resting(YTMUListenStats *ls, YTMUTrack *t, NSTimeInterval now) {
    if (!ls || ls.full || ls.skipWeight <= 0 || ls.lastSkip <= 0 || [t.source isEqualToString:@"liked"]) return NO;
    double days = kRestDays * MAX(1.0 / 3, MIN(1.0, ls.skipWeight));
    return now - ls.lastSkip < days * 86400;
}

static double Taste(YTMUTrack *t, YTMUListenStats *ls, NSTimeInterval now) {
    double s = 0;
    if (t.replayRank) s += 1.0 + 0.5 * MAX(0.0, 1.0 - (t.replayRank - 1) / 50.0);
    if (ls) {
        double days = ls.lastFull > 0 ? MAX(0.0, (now - ls.lastFull) / 86400.0) : 365;
        double fresh = pow(0.5, days / 30.0);
        s += (0.25 + 0.75 * fresh) * (0.5 * log2(1.0 + ls.full) + 0.1 * MIN(3, ls.partial));
        s -= 0.2 * MIN(3.0, ls.skipWeight); // skip days since the last full listen, fading
    }
    if (t.recentRank) s += (0.3 + 0.2 * log2(MAX(1, t.playCount))) / (1.0 + (t.recentRank - 1) / 50.0);
    else if (t.playCount && !ls) s += 0.05 * log2(1.0 + t.playCount); // history from an older build: no order known
    // A like counts more the newer it is: by when it was first seen, else by its place in the
    // liked songs (newest first), else as much as before likes were dated.
    if ([t.source isEqualToString:@"liked"]) {
        double fresh = t.likedSince > 0 ? pow(0.5, MAX(0.0, now - t.likedSince) / 86400.0 / 60.0)
                     : t.likedRank ? 1.0 / (1.0 + (t.likedRank - 1) / 100.0) : 0.5;
        s += 0.3 + 0.2 * fresh;
    }
    // Unliked lately: they went off it.
    if (t.unlikedAt > 0) s -= 0.3 * pow(0.5, MAX(0.0, now - t.unlikedAt) / 86400.0 / 90.0);
    return s;
}

- (double)tasteOf:(YTMUTrack *)t {
    return Taste(t, StatsOf(t), [[NSDate date] timeIntervalSince1970]);
}

- (double)artistScore:(YTMUPlaylistItem *)it {
    NSUInteger artistPlays = [self.artistListens[[self artistKeyOf:it]] unsignedIntegerValue];
    return artistPlays ? MIN(0.12, 0.03 * log2(1 + artistPlays)) : 0;
}

// What this person really listens to lately, and how much they play the artist. Never what
// happened to earlier playlists.
- (double)personalScore:(YTMUPlaylistItem *)it {
    return 0.2 * MIN(2.0, [self tasteOf:it.track]) + [self artistScore:it];
}

- (void)score {
    YTMUVibeQuery *q = self.query;
    NSArray<YTMUPlaylistItem *> *items = self.candidates;
    [self prepareLanguages];
    // Vector similarity, rescaled within this pool so it's comparable to the other terms.
    NSUInteger n = items.count;
    double *sims = calloc(n ? n : 1, sizeof(double));
    double lo = 1, hi = -1;
    for (NSUInteger i = 0; i < n; i++) {
        sims[i] = [YTMUFeatureStore cosine:self.queryVector with:items[i].features.embedding];
        lo = MIN(lo, sims[i]); hi = MAX(hi, sims[i]);
    }
    // What the music model heard: the labels the request's moods call for, and how close each
    // song sounds to the songs named ("songs like X"), rescaled within this pool too. Songs it
    // hasn't heard get neither, so they score as they would without it.
    NSDictionary<NSString *, NSNumber *> *targets = [YTMUSoundLabels targetsForWords:[(q.moods ?: @[]) arrayByAddingObjectsFromArray:q.genres ?: @[]]];
    NSMutableArray<YTMUSoundLabels *> *named = [NSMutableArray array];
    double *taste = calloc(n ? n : 1, sizeof(double));
    double maxTaste = 0;
    for (NSUInteger i = 0; i < n; i++) {
        taste[i] = items[i].discovery ? 0 : [self tasteOf:items[i].track];
        maxTaste = MAX(maxTaste, taste[i]);
    }
    // "My top songs" with no songs named: new songs should sound like what they play most lately.
    if (q.favorites && !self.seedItems.count) {
        NSMutableArray<NSNumber *> *order = [NSMutableArray array];
        for (NSUInteger i = 0; i < n; i++) if (taste[i] > 0 && items[i].features.sound.fingerprint) [order addObject:@(i)];
        [order sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            double x = taste[a.unsignedIntegerValue], y = taste[b.unsignedIntegerValue];
            return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame;
        }];
        for (NSNumber *i in [order subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, order.count))])
            [named addObject:items[i.unsignedIntegerValue].features.sound];
    }
    // Their playlists the request names: their songs, and how those sound.
    NSMutableDictionary<NSString *, NSString *> *inPlaylist = [NSMutableDictionary dictionary];
    for (NSString *name in [YTMUVibeInterpreter playlistNames:self.playlistLabels.allKeys matching:q.prompt])
        for (NSString *vid in self.playlistLabels[name]) if (!inPlaylist[vid]) inPlaylist[vid] = name;
    for (NSUInteger i = 0; i < n; i++) {
        items[i].playlistName = nil;
        YTMUTrack *t = items[i].track;
        for (NSString *vid in [@[t.videoId ?: @""] arrayByAddingObjectsFromArray:t.otherCopies ?: @[]])
            if (inPlaylist[vid]) { items[i].playlistName = inPlaylist[vid]; break; }
        if (items[i].playlistName && items[i].features.sound.fingerprint && named.count < 16) [named addObject:items[i].features.sound];
    }
    // Time of day: the part asked for, else now (counting less). Against how much they listen
    // at that time overall, from the songs in this pool.
    NSInteger askedPart = [YTMUVibeInterpreter dayPartIn:q.prompt];
    NSInteger part = askedPart >= 0 ? askedPart : YTMUDayPartAt([[NSDate date] timeIntervalSince1970]);
    double partAll = 0, totalAll = 0;
    for (NSUInteger i = 0; i < n; i++) {
        NSArray *parts = StatsOf(items[i].track).dayParts;
        if (parts.count != 4) continue;
        for (NSNumber *c in parts) totalAll += c.doubleValue;
        partAll += [parts[part] doubleValue];
    }
    double usual = (partAll + 1) / (totalAll + 4);
    for (YTMUPlaylistItem *s in self.seedItems) {
        YTMUSoundLabels *heard = s.features.sound;
        if (heard.fingerprint) [named addObject:heard];
    }
    double *near = calloc(n ? n : 1, sizeof(double));
    double nearLo = 1, nearHi = -1;
    for (NSUInteger i = 0; i < n; i++) {
        near[i] = NAN;
        YTMUSoundLabels *heard = items[i].features.sound;
        if (!named.count || !heard.fingerprint) continue;
        double best = -1;
        for (YTMUSoundLabels *s in named) best = MAX(best, [heard similarityTo:s]);
        near[i] = best;
        nearLo = MIN(nearLo, best); nearHi = MAX(nearHi, best);
    }
    // For their favourites, a new song in the bottom third of how close the new songs sound to
    // them is left out, once there are enough heard to tell (and they aren't all alike).
    double newLo = 1, newHi = -1; NSUInteger newHeard = 0;
    for (NSUInteger i = 0; i < n; i++) {
        items[i].offTaste = NO;
        if (!items[i].discovery || isnan(near[i])) continue;
        newHeard++; newLo = MIN(newLo, near[i]); newHi = MAX(newHi, near[i]);
    }
    if (q.favorites && newHeard >= 3 && newHi - newLo > 0.2)
        for (NSUInteger i = 0; i < n; i++)
            if (items[i].discovery && !isnan(near[i]) && near[i] < newLo + (newHi - newLo) / 3) items[i].offTaste = YES;

    for (NSUInteger i = 0; i < n; i++) {
        YTMUPlaylistItem *it = items[i];
        it.fit = [self fitOf:it];
        if (it.fit == YTMUFitNo) { it.score = kRejected; continue; }
        YTMUSongFeatures *f = it.features;
        YTMUSoundLabels *heard = f.sound;
        NSArray<NSString *> *styles = heard ? [heard genreWords] : @[];
        double sim = hi > lo ? (sims[i] - lo) / (hi - lo) : 0.5;

        double fit = 0, fw = 0;
        if (q.energy >= 0) { fit += 1.0 * (1 - MIN(1, fabs(EnergyOf(f) - q.energy) * 1.6)); fw += 1.0; }
        if (q.valence >= 0) { fit += 0.6 * (1 - MIN(1, fabs(ValenceOf(f) - q.valence) * 1.6)); fw += 0.6; }
        double fitScore = fw > 0 ? fit / fw : 0.5;

        double extra = 0;
        if ((q.minTempo > 0 || q.maxTempo > 0) && f.tempo > 0) extra += 0.1;
        if (q.genres.count) {
            BOOL hit = NO;
            for (NSString *g in q.genres) if (GenreMatches(f.genres, g) || GenreMatches(styles, g)) { hit = YES; break; }
            if (!hit) for (NSString *g in q.genres) for (NSString *s in [YTMUVibeInterpreter genreSynonyms:g])
                if (s.length > 2 && [[f searchableText] containsString:s]) { hit = YES; break; }
            extra += hit ? 0.35 : (f.genres.count || styles.count ? -0.2 : -0.05);
        }
        // A genre ruled out that only the music model hears in the song: lower, never left out.
        for (NSString *g in q.excludeGenres) if (GenreMatches(styles, g)) { extra -= 0.3; break; }
        // Surely in the language and from the years asked for: ahead of the rest.
        if (q.languages.count && [self languageMatch:it] == 1) extra += 0.3;
        if ((q.yearFrom || q.yearTo) && [self eraMatch:it] == 1) extra += 0.15;
        if (([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"])) {
            NSString *singer = Singer(f);
            extra += !singer ? -0.1 : [singer isEqualToString:@"group"] ? -0.15 : 0.1;
        }
        if ([q.vocals isEqualToString:@"instrumental"]) extra += Instrumental(f) == 1 ? 0.15 : -0.2;
        // The moods asked for, as the music model heard them, and how close it sounds to the songs named.
        // For a song it heard, the sound decides the mood and the wording only breaks ties: the
        // text's weight moves to the sound, centred so heard and unheard songs average the same.
        BOOL compared = NO;
        double moodFit = heard && targets.count ? [heard fitTo:targets compared:&compared] : 0;
        it.heardMood = compared ? moodFit : -1;
        it.heardNear = !isnan(near[i]) && nearHi > nearLo ? (near[i] - nearLo) / (nearHi - nearLo) : -1;
        double words = compared ? 0.10 * sim + 0.15 + 0.5 * moodFit : 0.40 * sim;
        if (!isnan(near[i]) && nearHi > nearLo && (!q.favorites || it.discovery)) extra += 0.3 * (2 * (near[i] - nearLo) / (nearHi - nearLo) - 1);
        if (q.minValence >= 0 && ValenceOf(f) < q.minValence) extra -= 0.2;
        if (q.maxEnergy >= 0 && EnergyOf(f) > q.maxEnergy) extra -= 0.2;
        // Songs by the artist asked for, ahead of songs they're only featured on.
        if (self.wanted.count) {
            for (NSString *a in self.wanted) if (NameIn(a, [self artistKeyOf:it])) { extra += 0.1; break; }
        }
        // "Songs like X": artists the AI named as similar, and the ones YouTube Music plays after X.
        if (self.similar.count && [self item:it isBy:self.similar]) extra += 0.25;
        if ([self.radioArtists containsObject:[self artistKeyOf:it]]) extra += 0.1;
        // YouTube Music's own picks for them, near the top most; songs several radios made from
        // their songs agree on.
        if (it.pickRank) extra += 0.15 * (1 - MIN(49.0, it.pickRank - 1.0) / 50.0);
        if (it.radioVotes >= 2) extra += 0.08 * MIN(3, it.radioVotes - 1);
        // In their playlist whose name the request used.
        if (it.playlistName) extra += 0.4;
        // Near the top of a YouTube Music search made from the request.
        if (it.searchRank) extra += 0.12 * (1 - MIN(25.0, (double)it.searchRank - 1) / 25.0);

        if (q.favorites) { // their favourites: how much they're into it lately, not the request's wording
            it.match = 0.30 * fitScore + 0.2 * moodFit + extra;
            it.score = it.match + (maxTaste > 0 ? 1.2 * MAX(0.0, taste[i]) / maxTaste : 0) + [self artistScore:it];
        } else {
            it.match = words + 0.30 * fitScore + extra;
            it.score = it.match + [self personalScore:it];
        }
        // Played more (or less) than usual at this time of day, once there are a few listens.
        it.dayLift = 0;
        NSArray *parts = StatsOf(it.track).dayParts;
        double heardTotal = 0;
        for (NSNumber *c in parts) heardTotal += c.doubleValue;
        if (parts.count == 4 && heardTotal >= 3) {
            double share = ([parts[part] doubleValue] + 0.5) / (heardTotal + 2);
            it.dayLift = MAX(-1.0, MIN(1.0, log2(share / usual))) * MIN(1.0, heardTotal / 6);
            it.score += (askedPart >= 0 ? 0.15 : 0.06) * it.dayLift;
        }
    }
    free(sims);
    free(near);
    free(taste);
    [self giveSecondChances];
    for (YTMUPlaylistItem *it in items) it.why = it.fit == YTMUFitNo ? nil : [self whyOf:it];
}

// One short line on why a song is there: what they did with it first, then what was heard
// in it, then where it came from.
- (NSString *)whyOf:(YTMUPlaylistItem *)it {
    YTMUTrack *t = it.track;
    YTMUVibeQuery *q = self.query;
    NSString *sounds = nil;
    NSString *list = nil;
    for (NSString *name in [YTMUVibeInterpreter playlistNames:self.playlistLabels.allKeys matching:q.prompt]) { list = name; break; }
    if (it.heardNear >= 0.6) sounds = self.seedItems.count ? @"sounds like the songs you named"
                                    : list ? [NSString stringWithFormat:@"sounds like your “%@” playlist", list]
                                    : q.favorites ? @"sounds like your favourites" : nil;
    if (!sounds && it.heardMood >= 0.6 && q.moods.count) sounds = [@"sounds " stringByAppendingString:q.moods.firstObject];
    if (it.discovery) {
        if (it.pickRank) return @"New: one of YouTube Music's picks for you";
        if (it.radioVotes >= 2) return @"New: plays after several of your songs";
        if (sounds) return [@"New: " stringByAppendingString:sounds];
        return @"New to you";
    }
    if (it.secondChance) return @"Second chance: skipped before, never heard through";
    if (it.playlistName) return [NSString stringWithFormat:@"In your “%@” playlist", it.playlistName];
    NSInteger askedPart = [YTMUVibeInterpreter dayPartIn:q.prompt];
    if (askedPart >= 0 && it.dayLift >= 0.5)
        return [@"You often play it " stringByAppendingString:@[@"at night", @"in the morning", @"in the afternoon", @"in the evening"][askedPart]];
    if (t.replayRank) return @"In your Replay Mix";
    YTMUListenStats *ls = StatsOf(t);
    if (ls.full >= 2) return [NSString stringWithFormat:@"You played it through %lu times", (unsigned long)ls.full];
    BOOL liked = [t.source isEqualToString:@"liked"];
    if (liked && t.likedSince > 0 && [[NSDate date] timeIntervalSince1970] - t.likedSince < 30 * 86400) return @"You liked it this month";
    if (t.recentRank && t.recentRank <= 100) return @"You played it lately";
    if (sounds) return [[[sounds substringToIndex:1] uppercaseString] stringByAppendingString:[sounds substringFromIndex:1]];
    return liked ? @"From your liked songs" : @"From your history";
}

// A few songs skipped before and never listened through get tried again: the best fits
// among them, without what the skips took off. One per 15 songs asked for.
- (void)giveSecondChances {
    NSMutableArray<YTMUPlaylistItem *> *skipped = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.candidates) {
        it.secondChance = NO;
        if (it.fit == YTMUFitNo || it.offTaste || self.query.favorites) continue;
        YTMUListenStats *ls = StatsOf(it.track);
        if (ls && ls.full == 0 && ls.skipWeight > 0 && ![it.track.source isEqualToString:@"liked"]) [skipped addObject:it];
    }
    [skipped sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
        return a.match > b.match ? NSOrderedAscending : a.match < b.match ? NSOrderedDescending : NSOrderedSame;
    }];
    NSUInteger chances = MAX((NSUInteger)1, self.query.count / 15);
    for (YTMUPlaylistItem *it in [skipped subarrayWithRange:NSMakeRange(0, MIN(chances, skipped.count))]) {
        it.secondChance = YES;
        YTMUListenStats *ls = StatsOf(it.track);
        it.score += 0.2 * (MIN(2.0, [self tasteOf:it.track] + 0.2 * MIN(3.0, ls.skipWeight)) - MIN(2.0, [self tasteOf:it.track]));
    }
}

// Songs that can be picked (or, up to YTMUFitIfChecked, looked up), best first.
- (NSArray<YTMUPlaylistItem *> *)rankedUpTo:(YTMUFit)maxFit {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.candidates) if (it.fit <= maxFit && !it.offTaste) [out addObject:it];
    [out sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
        return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : NSOrderedSame;
    }];
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)ranked {
    return [self rankedUpTo:YTMUFitLoosened];
}

#pragma mark - The pool

- (void)setQueryAndVector:(YTMUVibeQuery *)query {
    BOOL newText = ![query.vibeText isEqualToString:self.query.vibeText] || !self.queryVector;
    self.query = query;
    if (newText) self.queryVector = [YTMUFeatureStore embed:query.vibeText.length ? query.vibeText : query.prompt];
    self.wanted = NormAll(query.artists);
    self.excludedArtists = NormAll(query.excludeArtists);
    self.excludedTerms = NormAll(query.excludeTerms);
    self.similar = NormAll(query.similarArtists);
    if (self.seedItems.count && [self.preparedSeeds isEqualToArray:query.seeds ?: @[]]) [self blendSeedsIntoQuery];
}

// Adds songs to the candidates (once each), with their on-device features.
- (NSArray<YTMUPlaylistItem *> *)addTracks:(NSArray<YTMUTrack *> *)tracks discovery:(BOOL)discovery {
    NSMutableArray<YTMUTrack *> *fresh = [NSMutableArray array];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set], *seenKeys = [NSMutableSet set];
    for (YTMUTrack *t in tracks) {
        if (!t.videoId.length || self.byId[t.videoId] || [seen containsObject:t.videoId]) continue;
        // Another copy of a song already in (its video, a lyrics upload): the same song.
        NSString *k = [YTMUSongCopies keyForTitle:t.title artist:t.artist];
        if (k.length && (self.byRecording[k] || [seenKeys containsObject:k])) continue;
        [seen addObject:t.videoId];
        if (k.length) [seenKeys addObject:k];
        [fresh addObject:t];
        [keys addObject:k];
    }
    if (!fresh.count) return @[];
    NSArray<YTMUSongFeatures *> *features = [[YTMUFeatureStore shared] baseFeaturesFor:fresh];
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:fresh.count];
    for (NSUInteger i = 0; i < fresh.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = fresh[i]; it.features = features[i]; it.discovery = discovery; it.recordingKey = keys[i];
        if (discovery && !it.track.source) it.track.source = @"discovery";
        self.byId[fresh[i].videoId] = it;
        if (keys[i].length) self.byRecording[keys[i]] = it;
        [items addObject:it];
    }
    [self.candidates addObjectsFromArray:items];
    return items;
}

// The candidate for a track: itself, or the copy of its recording already in.
- (YTMUPlaylistItem *)itemFor:(YTMUTrack *)t {
    if (!t.videoId.length) return nil;
    YTMUPlaylistItem *it = self.byId[t.videoId];
    if (it) return it;
    NSString *k = [YTMUSongCopies keyForTitle:t.title artist:t.artist];
    return k.length ? self.byRecording[k] : nil;
}

// Their own songs from the sources picked.
- (void)addLibraryPool:(YTMUProgress)progress from:(double)a to:(double)b {
    NSMutableArray<YTMUTrack *> *pool = [NSMutableArray array];
    NSUInteger total = 0;
    for (YTMUTrack *t in self.library) {
        if (![self inSources:t]) continue;
        total++;
        YTMUPlaylistItem *known = self.byId[t.videoId];
        NSString *k = known ? nil : [YTMUSongCopies keyForTitle:t.title artist:t.artist];
        if (!known && k.length) known = self.byRecording[k]; // a search found another copy of it
        if (known) {
            if (known.discovery) { // found by a search, but one of theirs: their copy, as theirs
                if (![known.track.videoId isEqualToString:t.videoId]) {
                    known.features = [[YTMUFeatureStore shared] baseFeaturesFor:@[t]].firstObject;
                    self.byId[t.videoId] = known;
                }
                known.discovery = NO; known.track = t; known.names = nil; known.artistKey = nil;
            }
            continue;
        }
        [pool addObject:t];
    }
    NSString *text = [NSString stringWithFormat:@"Going through %lu of your songs…", (unsigned long)total];
    if (progress) progress(text, a);
    // In steps, so the very first time (when every song still needs its on-device analysis) shows progress.
    const NSUInteger step = 300;
    for (NSUInteger i = 0; i < pool.count; i += step) {
        [self addTracks:[pool subarrayWithRange:NSMakeRange(i, MIN(step, pool.count - i))] discovery:NO];
        if (progress && pool.count > step) progress(text, a + (b - a) * MIN(1.0, (double)(i + step) / pool.count));
    }
}

#pragma mark - Songs like X

// Finds a seed ("Blinding Lights", "blinding lights by the weeknd",
// "Blinding Lights — The Weeknd" as songs are listed in the app, "Daft Punk")
// in the library first, then on YouTube Music.
- (YTMUTrack *)resolveSeed:(NSString *)seed {
    NSString *whole = Norm(seed);
    if (!whole.length) return nil;
    // Ways to read it: all of it is the title, or title then artist.
    NSMutableArray<NSArray<NSString *> *> *readings = [NSMutableArray arrayWithObject:@[whole, @""]];
    NSRange dash = [seed rangeOfString:@" — "];
    if (dash.location != NSNotFound)
        [readings addObject:@[Norm([seed substringToIndex:dash.location]), Norm([seed substringFromIndex:NSMaxRange(dash)])]];
    NSRange by = [whole rangeOfString:@" by " options:NSBackwardsSearch];
    if (by.location != NSNotFound)
        [readings addObject:@[[whole substringToIndex:by.location], [whole substringFromIndex:NSMaxRange(by)]]];

    YTMUTrack *best = nil; NSInteger bestScore = 0;
    for (YTMUTrack *t in self.library) {
        NSString *title = Norm(t.title), *artist = Norm(t.artist);
        for (NSArray<NSString *> *reading in readings) {
            NSString *titlePart = reading[0], *artistPart = reading[1];
            if (!titlePart.length) continue;
            NSInteger score = 0;
            if ([title isEqualToString:titlePart]) score = 3;
            else if (titlePart.length >= 4 && [title hasPrefix:titlePart]) score = 2;
            if (score && artistPart.length) score += NameIn(artistPart, artist) ? 2 : -2;
            if (score > bestScore) { bestScore = score; best = t; }
        }
    }
    if (best && bestScore >= 2) return best;
    NSString *search = [seed stringByReplacingOccurrencesOfString:@" — " withString:@" "];
    YTMUTrack *found = [YTMUInnerTube searchSongs:search limit:1 error:nil].firstObject;
    if (found && !found.source) found.source = @"discovery";
    return found;
}

// Resolves the seeds, looks them up and makes the request vector point at them,
// all seeds at once.
- (void)prepareSeeds:(YTMUProgress)progress at:(double)fraction {
    NSArray *seeds = self.query.seeds ?: @[];
    if ([self.preparedSeeds isEqualToArray:seeds]) return;
    self.preparedSeeds = seeds;
    self.seedItems = @[]; self.seedIds = [NSSet set]; self.seedArtists = [NSSet set]; self.seedRecordings = [NSSet set]; self.seedRadio = @[];
    [self.radioArtists removeAllObjects];
    if (!seeds.count) { self.queryVector = [YTMUFeatureStore embed:self.query.vibeText.length ? self.query.vibeText : self.query.prompt]; return; }

    if (progress) progress(seeds.count == 1 ? [NSString stringWithFormat:@"Looking up “%@”…", seeds[0]] : @"Looking up the songs you mentioned…", fraction);
    NSArray *first = [seeds subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)5, seeds.count))];
    NSArray *found = ParallelMap(first, 5, 15, ^id(NSString *s) { return [self resolveSeed:s]; }, nil);
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    for (id t in found)
        if ([t isKindOfClass:[YTMUTrack class]] && [t videoId].length && ![ids containsObject:[t videoId]]) { [tracks addObject:t]; [ids addObject:[t videoId]]; }
    if (!tracks.count) return;
    // Listened to as well, so songs that sound like them can be found.
    YTMULookup lookups = YTMULookupMetadata | YTMULookupLyrics | ([YTMUFeatureStore canListen] ? YTMULookupSound : 0);
    [self lookUp:tracks lookups:lookups seconds:8 text:nil progress:nil from:0 to:0];

    NSArray *features = [[YTMUFeatureStore shared] baseFeaturesFor:tracks];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *artists = [NSMutableSet set], *copyKeys = [NSMutableSet set];
    for (NSUInteger i = 0; i < tracks.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = tracks[i]; it.features = features[i];
        [items addObject:it];
        NSString *a = [self artistKeyOf:it];
        if (a.length) [artists addObject:a];
        NSString *k = [YTMUSongCopies keyForTitle:tracks[i].title artist:tracks[i].artist];
        if (k.length) [copyKeys addObject:k];
    }
    self.seedItems = items; self.seedIds = ids; self.seedArtists = artists; self.seedRecordings = copyKeys;

    // What YouTube Music plays after the seeds: the artists near them, and for Everywhere, songs.
    NSArray *radios = ParallelMap(ids.allObjects, 5, 15, ^id(NSString *vid) { return [YTMUInnerTube radioForVideoId:vid limit:25 error:nil]; }, nil);
    NSMutableArray *radio = [NSMutableArray array];
    for (id list in radios) {
        if (![list isKindOfClass:[NSArray class]]) continue;
        for (YTMUTrack *t in list) {
            NSString *a = Norm(PrimaryPiece(t.artist));
            if (a.length) [self.radioArtists addObject:a];
            [radio addObject:t];
        }
    }
    [self.radioFetched unionSet:ids];
    self.seedRadio = radio;
    [self blendSeedsIntoQuery];
}

// Request vector = mostly the seeds, a little of the words. Unset mood targets
// default to the seeds' own.
- (void)blendSeedsIntoQuery {
    NSArray<YTMUPlaylistItem *> *seeds = self.seedItems;
    if (!seeds.count) return;
    NSData *text = [YTMUFeatureStore embed:self.query.vibeText.length ? self.query.vibeText : self.query.prompt];
    NSUInteger dim = 0;
    for (YTMUPlaylistItem *it in seeds) if (it.features.embedding.length) { dim = it.features.embedding.length / sizeof(float); break; }
    if (dim) {
        float *v = calloc(dim, sizeof(float));
        NSUInteger used = 0;
        for (YTMUPlaylistItem *it in seeds) {
            if (it.features.embedding.length != dim * sizeof(float)) continue;
            const float *e = it.features.embedding.bytes;
            for (NSUInteger k = 0; k < dim; k++) v[k] += e[k];
            used++;
        }
        double textWeight = text.length == dim * sizeof(float) ? 0.3 : 0;
        const float *t = text.bytes;
        double norm = 0;
        for (NSUInteger k = 0; k < dim; k++) {
            v[k] = (float)((1 - textWeight) * v[k] / MAX(1, used) + (textWeight ? textWeight * t[k] : 0));
            norm += v[k] * v[k];
        }
        norm = sqrt(norm);
        if (norm > 0) for (NSUInteger k = 0; k < dim; k++) v[k] /= norm;
        self.queryVector = [NSData dataWithBytes:v length:dim * sizeof(float)];
        free(v);
    }
    YTMUVibeQuery *q = self.query;
    double e = 0, va = 0;
    NSMutableOrderedSet *genres = [NSMutableOrderedSet orderedSet];
    for (YTMUPlaylistItem *it in seeds) {
        e += EnergyOf(it.features); va += ValenceOf(it.features);
        for (NSString *g in it.features.genres) if (genres.count < 4) [genres addObject:g];
    }
    if (q.energy < 0) q.energy = e / seeds.count;
    if (q.valence < 0) q.valence = va / seeds.count;
    if (!q.genres.count && genres.count) q.genres = genres.array;
}

#pragma mark - Looking songs up

// Whether the request is about how songs sound (a mood, a genre, energy, their top songs, songs
// like ones named): then a new song joins only once the music model has heard it.
- (BOOL)soundMatters {
    YTMUVibeQuery *q = self.query;
    return q.moods.count || q.genres.count || q.energy >= 0 || q.valence >= 0 || q.maxEnergy >= 0 || q.minValence >= 0 ||
           q.favorites || self.seedItems.count;
}

- (BOOL)mustHearNewSongs {
    return Everywhere(self.query) && [YTMUFeatureStore canListen] && [self soundMatters];
}

// A new song can join: when it has to be heard first, it has been.
- (BOOL)canJoin:(YTMUPlaylistItem *)it hear:(BOOL)hear {
    return !it.discovery || !hear || it.features.sound != nil;
}

// The lookups this request needs. Year, genres and the explicit flag always;
// the rest only when the request depends on them, since each costs time.
- (YTMULookup)lookupsNeeded {
    YTMUVibeQuery *q = self.query;
    BOOL ai = [YTMUAIClient isConfigured];
    YTMULookup l = YTMULookupMetadata;
    if (q.languages.count || q.excludeLanguages.count || [q.vocals isEqualToString:@"instrumental"] ||
        (!ai && (q.valence >= 0 || q.minValence >= 0))) l |= YTMULookupLyrics;
    if (q.minTempo > 0 || q.maxTempo > 0 || (!ai && (q.energy >= 0 || q.maxEnergy >= 0))) l |= YTMULookupDetails;
    if ([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]) l |= YTMULookupGender;
    return l;
}

// Looks songs up online and, with an AI key, has the AI describe them, both at
// once, for at most `seconds`. Lookups still running then finish on their own
// and are there next time.
- (void)lookUp:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups seconds:(NSTimeInterval)seconds
          text:(NSString *)text progress:(YTMUProgress)progress from:(double)a to:(double)b {
    if (!tracks.count) return;
    NSDate *start = [NSDate date], *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    BOOL (^stop)(void) = ^BOOL { return self.cancelled || [deadline timeIntervalSinceNow] < 0; };
    NSObject *lock = [NSObject new];
    __block NSUInteger done = 0, total = 0, aiTotal = 0;
    __block BOOL aiRunning = NO;
    YTMUFeatureStore *store = [YTMUFeatureStore shared];
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_group_async(group, queue, ^{
        [store enrich:tracks lookups:lookups progress:^(NSUInteger d, NSUInteger t) {
            @synchronized (lock) { done = d; total = t; }
        } shouldStop:stop];
    });
    BOOL ai = [YTMUAIClient isConfigured];
    if (ai && lookups != YTMULookupSpeed) { // a speed is measured, the AI has no say in it
        NSUInteger unlabelled = 0;
        for (YTMUSongFeatures *f in [store baseFeaturesFor:tracks]) if (!f.aiDone) unlabelled++;
        if (unlabelled) {
            aiRunning = YES; aiTotal = unlabelled;
            dispatch_group_async(group, queue, ^{
                [store labelWithAI:tracks progress:nil shouldStop:stop];
                @synchronized (lock) { aiRunning = NO; }
            });
        }
    }
    while (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC))) != 0) {
        if (!progress) continue;
        NSUInteger d, t; BOOL asking;
        @synchronized (lock) { d = done; t = total; asking = aiRunning; }
        // The model describing songs (another takes over when its free limit runs out).
        NSString *model = asking ? [YTMUAIClient bulkModelName] : nil;
        // Moves with the work done, and with the time, so it never looks stuck.
        double byWork = t ? (double)d / t : 0, byTime = MIN(1.0, -[start timeIntervalSinceNow] / MAX(1.0, seconds));
        NSString *line;
        if (t && d < t) line = [NSString stringWithFormat:@"%@ (%lu/%lu)%@", text ?: @"Looking up song details", (unsigned long)d, (unsigned long)t,
                                asking ? [NSString stringWithFormat:@" · asking %@", model] : @"…"];
        else if (asking) line = [NSString stringWithFormat:@"%@ is describing %lu songs…", model, (unsigned long)aiTotal];
        else line = [NSString stringWithFormat:@"%@…", text ?: @"Looking up song details"];
        progress(line, a + (b - a) * 0.98 * MAX(byWork, byTime));
    }
}

// The songs most likely to be picked that we still know little about. They're also
// listened to, alongside their other lookups only: a playlist never waits for listening,
// and a song not heard yet is never a reason to look it up (the background analysis
// listens, most played first; the sound only weighs, it doesn't rule out).
- (void)lookUpLikely:(YTMUProgress)progress from:(double)a to:(double)b seconds:(NSTimeInterval)seconds {
    YTMULookup needed = [self lookupsNeeded];
    YTMULookup lookups = needed | ([YTMUFeatureStore canListen] ? YTMULookupSound | YTMULookupSoundAlongside : 0);
    BOOL ai = [YTMUAIClient isConfigured];
    NSUInteger count = self.query.count;
    NSUInteger wantLibrary = MAX((NSUInteger)60, count * 4), wantNew = Everywhere(self.query) ? MAX((NSUInteger)30, count * 2) : 0;
    NSUInteger library = 0, fresh = 0, seen = 0, limit = count * 8 + 80;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array], *hear = [NSMutableArray array];
    // New songs that have to be heard first: the best placed, listened to before choosing (two
    // at a time, so only as many as can be heard in the time).
    BOOL mustHear = [self mustHearNewSongs];
    NSUInteger hearAtMost = mustHear ? MIN((NSUInteger)24, MAX((NSUInteger)8, (NSUInteger)llround(count * [self newShare]) * 2)) : 0;
    for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitIfChecked]) {
        if (it.discovery && hear.count < hearAtMost && !it.features.soundDone) { [hear addObject:it.track]; continue; }
        if (seen++ >= limit) break;
        if (!Unchecked(it.features, needed, ai)) continue;
        if (it.discovery) { if (fresh >= wantNew) continue; fresh++; }
        else { if (library >= wantLibrary) continue; library++; }
        [tracks addObject:it.track];
    }
    dispatch_group_t listening = dispatch_group_create();
    if (hear.count)
        dispatch_group_async(listening, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self lookUp:hear lookups:needed | YTMULookupSound seconds:seconds text:nil progress:nil from:0 to:0];
        });
    [self lookUp:tracks lookups:lookups seconds:seconds text:@"Looking up song details" progress:progress from:a to:b];
    if (hear.count && dispatch_group_wait(listening, DISPATCH_TIME_NOW) != 0) {
        if (progress) progress([NSString stringWithFormat:@"Listening to %lu new songs…", (unsigned long)hear.count], b);
        dispatch_group_wait(listening, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seconds + 2) * NSEC_PER_SEC)));
    }
}

#pragma mark - YouTube Music searches

static NSString *Decade(YTMUVibeQuery *q) {
    if (q.yearFrom <= 0 || q.yearTo <= 0 || q.yearTo - q.yearFrom > 12) return nil;
    return [NSString stringWithFormat:@"%lds", (long)(q.yearFrom / 10 * 10)];
}

static BOOL SoundsClassic(NSString *prompt) {
    NSString *p = prompt.lowercaseString ?: @"";
    for (NSString *w in @[@"classic", @"old", @"oldies", @"retro", @"golden", @"evergreen", @"throwback", @"nostalgi"])
        if ([p rangeOfString:[@"\\b" stringByAppendingString:w] options:NSRegularExpressionSearch].location != NSNotFound) return YES;
    return NO;
}

// Searches for this request, not done yet: in the language asked for (which
// also shows which of their songs are in it), for the years, and with
// Everywhere, for the artists asked for and the request itself.
// Each entry: @[text, @(YTMUSearchKind), language code or @""].
- (NSArray<NSArray *> *)searchPlan {
    YTMUVibeQuery *q = self.query;
    BOOL everywhere = Everywhere(q);
    NSMutableArray<NSArray *> *plan = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSSet *done = everywhere ? self.searchedEverywhere : self.searched;
    // "My top songs" alone: nothing to search for; new songs come from what plays after them.
    if (q.favorites && !q.genres.count && !q.moods.count && !q.artists.count && !q.languages.count && !q.yearFrom && !q.yearTo) return plan;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    void (^add)(NSString *, YTMUSearchKind, NSString *) = ^(NSString *text, YTMUSearchKind kind, NSString *lang) {
        NSString *t = [[[text componentsSeparatedByCharactersInSet:ws] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]]
                       componentsJoinedByString:@" "].lowercaseString;
        if (!t.length || [seen containsObject:t] || [done containsObject:t]) return;
        [seen addObject:t];
        [plan addObject:@[t, @(kind), lang ?: @""]];
    };
    NSString *decade = Decade(q), *genre = q.genres.firstObject, *mood = q.moods.firstObject;
    BOOL classic = SoundsClassic(q.prompt);

    if (everywhere) for (NSString *a in [q.artists subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)3, q.artists.count))]) {
        add(a, YTMUSearchArtist, nil);
        add([a stringByAppendingString:@" songs"], YTMUSearchArtist, nil);
        if (q.count > 15 || q.artists.count == 1) add([a stringByAppendingString:@" best songs"], YTMUSearchArtist, nil);
    }
    for (NSString *code in [q.languages subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)2, q.languages.count))]) {
        NSString *name = [YTMUVibeInterpreter languageName:code];
        if (!name) continue;
        YTMUSearchKind both = YTMUSearchLanguage | (decade ? YTMUSearchEra : 0);
        if (decade) add([NSString stringWithFormat:@"%@ songs %@", name, decade], both, code);
        if (classic) add([NSString stringWithFormat:@"classic %@ songs", name], YTMUSearchLanguage, code);
        if (genre) add([NSString stringWithFormat:@"%@ %@ songs", name, genre], YTMUSearchLanguage, code);
        if (mood) add([NSString stringWithFormat:@"%@ %@ songs", mood, name], YTMUSearchLanguage, code);
        add([NSString stringWithFormat:@"%@ songs", name], YTMUSearchLanguage, code);
        if (everywhere) add([NSString stringWithFormat:@"best %@ songs", name], YTMUSearchLanguage, code);
    }
    if (decade) {
        if (genre) add([NSString stringWithFormat:@"%@ %@ songs", decade, genre], YTMUSearchEra, nil);
        add([NSString stringWithFormat:@"%@ hits", decade], YTMUSearchEra, nil);
        if (everywhere && classic) add([NSString stringWithFormat:@"%@ classics", decade], YTMUSearchEra, nil);
    }
    if (everywhere && !q.artists.count) {
        NSString *vibe = q.vibeText ?: @"";
        if (vibe.length) add([vibe componentsSeparatedByString:@" "].count >= 2 ? vibe : [vibe stringByAppendingString:@" songs"], YTMUSearchVibe, nil);
        if (mood && genre) add([NSString stringWithFormat:@"%@ %@ songs", mood, genre], YTMUSearchVibe, nil);
        else if (genre || mood) add([NSString stringWithFormat:@"%@ songs", genre ?: mood], YTMUSearchVibe, nil);
    }
    return plan.count > 8 ? [plan subarrayWithRange:NSMakeRange(0, 8)] : plan;
}

// Runs the searches (and with Everywhere, radio of the best matches) at the
// same time. With Everywhere the songs found join the candidates; either way
// their own songs that come up are marked (in that language, from those years).
- (void)runSearches:(YTMUProgress)progress from:(double)a to:(double)b {
    YTMUVibeQuery *q = self.query;
    BOOL everywhere = Everywhere(q);
    NSMutableArray<NSArray *> *jobs = [[self searchPlan] mutableCopy];
    NSUInteger searches = jobs.count;
    // Everywhere: also what YouTube Music plays after the best matches, one per artist.
    if (everywhere && !self.wanted.count) {
        NSMutableSet *artists = [NSMutableSet set];
        NSUInteger radios = 0;
        for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitUnchecked]) {
            if (it.discovery || [self.radioFetched containsObject:it.track.videoId]) continue;
            NSString *artist = [self artistKeyOf:it];
            if ([artists containsObject:artist]) continue;
            [artists addObject:artist];
            [jobs addObject:@[it.track.videoId, @(YTMUSearchRadio), @""]];
            if (++radios >= (q.favorites ? 5 : 3)) break; // their favourites: from more of them
        }
    }
    // Everywhere: also YouTube Music's own picks for them, once (they can't match artists asked for).
    if (everywhere && !self.wanted.count && !self.picksFetched) [jobs addObject:@[@"", @(YTMUSearchPicks), @""]];
    if (everywhere && self.seedRadio.count) { [self addTracks:self.seedRadio discovery:YES]; self.seedRadio = @[]; }
    if (!jobs.count) return;
    for (NSArray *job in jobs) {
        if ([job[1] unsignedIntegerValue] == YTMUSearchPicks) { self.picksFetched = YES; continue; }
        if ([job[1] unsignedIntegerValue] == YTMUSearchRadio) { [self.radioFetched addObject:job[0]]; continue; }
        [self.searched addObject:job[0]];
        if (everywhere) [self.searchedEverywhere addObject:job[0]];
    }

    NSString *text = searches ? (searches == 1 ? [NSString stringWithFormat:@"Searching YouTube Music for “%@”…", jobs[0][0]]
                                               : [NSString stringWithFormat:@"Searching YouTube Music (%lu searches)…", (unsigned long)searches])
                              : @"Finding new songs that match…";
    if (progress) progress(text, a);
    NSArray *results = ParallelMap(jobs, 4, 20, ^id(NSArray *job) {
        YTMUSearchKind kind = [job[1] unsignedIntegerValue];
        if (kind == YTMUSearchPicks) return [YTMUInnerTube picksForYou];
        return kind == YTMUSearchRadio ? [YTMUInnerTube radioForVideoId:job[0] limit:25 error:nil]
                                       : [YTMUInnerTube searchSongs:job[0] limit:25 error:nil];
    }, ^(NSUInteger done, NSUInteger total) {
        if (progress) progress(text, a + (b - a) * (double)done / total);
    });

    // New songs join in one go (Everywhere only).
    if (everywhere) {
        NSMutableArray<YTMUTrack *> *fresh = [NSMutableArray array];
        for (id list in results) if ([list isKindOfClass:[NSArray class]])
            for (YTMUTrack *t in list) if (t.videoId.length && !self.byId[t.videoId] && ![self.seedIds containsObject:t.videoId]) [fresh addObject:t];
        [self addTracks:fresh discovery:YES];
    }
    for (NSUInteger j = 0; j < jobs.count; j++) {
        if (![results[j] isKindOfClass:[NSArray class]]) continue;
        YTMUSearchKind kind = [jobs[j][1] unsignedIntegerValue];
        NSString *lang = jobs[j][2];
        NSUInteger rank = 0;
        NSMutableSet<YTMUPlaylistItem *> *voted = [NSMutableSet set];
        for (YTMUTrack *t in results[j]) {
            rank++;
            if ((kind & YTMUSearchLanguage) && lang.length) {
                NSString *artist = Norm(PrimaryPiece(t.artist));
                if (artist.length) {
                    NSCountedSet *set = self.searchArtistVotes[artist];
                    if (!set) { set = [NSCountedSet set]; self.searchArtistVotes[artist] = set; }
                    [set addObject:lang];
                }
            }
            YTMUPlaylistItem *it = [self itemFor:t];
            if (!it) continue;
            if (kind == YTMUSearchRadio) { if (![voted containsObject:it]) { [voted addObject:it]; it.radioVotes++; } continue; }
            if (kind == YTMUSearchPicks) { if (t.pickRank && (!it.pickRank || t.pickRank < it.pickRank)) it.pickRank = t.pickRank; continue; }
            if ((kind & YTMUSearchLanguage) && lang.length) it.searchLanguage = lang;
            if (kind & YTMUSearchEra) it.fromEraSearch = YES;
            if (!it.searchRank || rank < it.searchRank) it.searchRank = rank;
        }
    }
}

#pragma mark - Building

- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query progress:(YTMUProgress)progress {
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork]; // the background lookups wait, so this playlist's songs go first
    self.shortfallNote = nil;
    self.naming = nil; self.aiName = nil; self.namingQuery = nil;
    [self.candidates removeAllObjects];
    [self.byId removeAllObjects];
    [self.byRecording removeAllObjects];
    [self.searched removeAllObjects];
    [self.searchedEverywhere removeAllObjects];
    [self.radioFetched removeAllObjects];
    self.picksFetched = NO;
    [self.searchArtistVotes removeAllObjects];
    self.preparedSeeds = nil;
    [self setQueryAndVector:query];

    [self prepareSeeds:progress at:0.02];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self addLibraryPool:progress from:0.06 to:0.16];
    [self score];
    [self runSearches:progress from:0.16 to:0.32];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self score];
    [self startNaming];
    [self lookUpLikely:progress from:0.32 to:0.84 seconds:16];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self score];

    YTMUFit level = YTMUFitYes;
    NSArray<YTMUPlaylistItem *> *chosen = [self select:query.count startingWith:@[] level:&level];
    // Picks we still know little about: short looks at them, choosing again after
    // each, since some turn out not to fit (another year or language).
    YTMULookup lookups = [self lookupsNeeded];
    BOOL ai = [YTMUAIClient isConfigured];
    NSUInteger before = NSUIntegerMax;
    for (int round = 0; round < 3 && !self.cancelled; round++) {
        NSMutableArray<YTMUTrack *> *unchecked = [NSMutableArray array];
        for (YTMUPlaylistItem *it in chosen) if (Unchecked(it.features, lookups, ai)) [unchecked addObject:it.track];
        if (unchecked.count * 4 <= chosen.count || unchecked.count >= before) break; // checked enough, or nothing more to learn
        before = unchecked.count;
        [self lookUp:unchecked lookups:lookups seconds:5 text:@"Checking the picks" progress:progress from:0.84 + 0.035 * round to:0.875 + 0.035 * round];
        [self score];
        chosen = [self select:query.count startingWith:@[] level:&level];
    }
    [self measureSpeeds:chosen seconds:8 progress:progress from:0.945 to:0.97];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    if (progress) progress(@"Putting them in order…", 0.97);
    NSArray *out = [self ordered:chosen keeping:@[]];
    self.lastLevel = level;
    self.shortfallNote = [self noteFor:out.count asked:query.count level:level];
    [library endForegroundWork];
    return out;
}

// Songs by one artist in a playlist of `count`, unless more are needed to fill it.
- (NSUInteger)mostPerArtist:(NSUInteger)count {
    return self.wanted.count ? count : MAX((NSUInteger)2, count / 8);
}

// Best songs for the request: what surely fits first, then songs that can't be
// checked, then with mood limits loosened, and only last more per artist. With
// Everywhere, keeps the share of new finds asked for while both kinds last.
- (NSArray<YTMUPlaylistItem *> *)select:(NSUInteger)count startingWith:(NSArray<YTMUPlaylistItem *> *)start level:(YTMUFit *)usedLevel {
    YTMUVibeQuery *q = self.query;
    BOOL everywhere = Everywhere(q), artistsAsked = self.wanted.count > 0;
    NSUInteger perArtist = [self mostPerArtist:count];
    BOOL hear = [self mustHearNewSongs];
    NSMutableArray<YTMUPlaylistItem *> *chosen = [NSMutableArray array];
    NSMutableSet<NSString *> *ids = [NSMutableSet set];
    NSCountedSet<NSString *> *byArtist = [NSCountedSet set];
    __block NSUInteger newTaken = 0;
    __block YTMUFit worst = YTMUFitYes;
    void (^take)(YTMUPlaylistItem *) = ^(YTMUPlaylistItem *it) {
        [chosen addObject:it];
        [ids addObject:it.track.videoId ?: @""];
        NSString *a = [self artistKeyOf:it];
        if (a.length) [byArtist addObject:a];
        if (it.discovery) newTaken++;
        if (it.fit != YTMUFitNo && it.fit > worst) worst = it.fit;
    };
    for (YTMUPlaylistItem *it in start) if (chosen.count < count && ![ids containsObject:it.track.videoId]) take(it);

    NSArray<YTMUPlaylistItem *> *ranked = [self ranked];
    // New songs earn their place: the best new one against their weakest song that would be in,
    // and so on, up to the share for new songs. Never a share filled whatever they're like.
    NSSet<YTMUPlaylistItem *> *admitted = everywhere ? [self admittedNew:ranked slots:count > chosen.count ? count - chosen.count : 0 hear:hear]
                                                     : [NSSet set];
    NSUInteger wantNew = newTaken + admitted.count;
    for (NSInteger level = 0; level <= 3 && chosen.count < count; level++) {
        YTMUFit maxFit = (YTMUFit)MIN(level, (NSInteger)YTMUFitLoosened);
        NSUInteger cap = level == 3 ? perArtist * 2 : perArtist;
        for (int pass = 0; pass < 2 && chosen.count < count; pass++) {
            for (YTMUPlaylistItem *it in ranked) {
                if (chosen.count >= count) break;
                if (it.fit > maxFit || [ids containsObject:it.track.videoId] || ![self canJoin:it hear:hear]) continue;
                // First pass keeps the mix of their songs and new finds; the second fills any gap.
                if (pass == 0 && everywhere) {
                    if (it.discovery && (newTaken >= wantNew || ![admitted containsObject:it])) continue;
                    if (!it.discovery && chosen.count - newTaken >= count - wantNew) continue;
                }
                NSString *a = [self artistKeyOf:it];
                NSUInteger c = (!artistsAsked && [self.seedArtists containsObject:a]) ? MIN((NSUInteger)2, cap) : cap;
                if (a.length && [byArtist countForObject:a] >= c) continue;
                take(it);
            }
        }
    }
    if (usedLevel) *usedLevel = worst;
    return chosen;
}

// The most new songs a playlist has: the share asked for, else 40%.
- (double)newShare {
    return Everywhere(self.query) ? (self.query.discovery > 0 ? self.query.discovery : 0.4) : 0;
}

// Which new songs are in: walking both lists best first by how well they fit the request, a new
// song takes the place of the song of theirs it beats, up to the share for new songs.
- (NSSet<YTMUPlaylistItem *> *)admittedNew:(NSArray<YTMUPlaylistItem *> *)ranked slots:(NSUInteger)slots hear:(BOOL)hear {
    NSComparator byMatch = ^NSComparisonResult(YTMUPlaylistItem *x, YTMUPlaylistItem *y) {
        return x.match > y.match ? NSOrderedAscending : x.match < y.match ? NSOrderedDescending : NSOrderedSame;
    };
    NSMutableArray<YTMUPlaylistItem *> *own = [NSMutableArray array], *fresh = [NSMutableArray array];
    for (YTMUPlaylistItem *it in ranked) {
        if (it.fit > YTMUFitUnchecked) continue;
        if (!it.discovery) [own addObject:it];
        else if ([self canJoin:it hear:hear]) [fresh addObject:it];
    }
    [own sortUsingComparator:byMatch];
    [fresh sortUsingComparator:byMatch];
    NSUInteger cap = (NSUInteger)llround(self.query.count * [self newShare]);
    NSMutableSet<YTMUPlaylistItem *> *in = [NSMutableSet set];
    NSUInteger i = 0, j = 0;
    while (slots-- > 0) {
        BOOL takeNew = i < fresh.count && in.count < cap && (j >= own.count || fresh[i].match > own[j].match);
        if (takeNew) [in addObject:fresh[i++]];
        else j++;
    }
    return in;
}

- (NSString *)noteFor:(NSUInteger)got asked:(NSUInteger)asked level:(YTMUFit)level {
    YTMUVibeQuery *q = self.query;
    if (got >= asked) return level >= YTMUFitLoosened ? @"Loosened the mood limits a little to fill the playlist." : nil;
    if (!Everywhere(q)) {
        NSString *where = WhereText(q.sources);
        if (!got) return self.refining
            ? [NSString stringWithFormat:@"Nothing in %@ fits that. Type “look everywhere” to look on all of YouTube Music.", where]
            : [NSString stringWithFormat:@"Nothing in %@ fits this. Pick Everywhere to look on all of YouTube Music.", where];
        return [NSString stringWithFormat:@"Only %lu %@ in %@ %@ this. Type “look everywhere” to add new ones from all of YouTube Music.",
                (unsigned long)got, got == 1 ? @"song" : @"songs", where, got == 1 ? @"fits" : @"fit"];
    }
    if (!got) return @"Couldn't find songs that fit all of this. Try asking for fewer things at once.";
    return [NSString stringWithFormat:@"Only %lu %@ everything you asked for.", (unsigned long)got, got == 1 ? @"song fits" : @"songs fit"];
}

#pragma mark - Sequencing

- (double)targetEnergyAt:(NSUInteger)i of:(NSUInteger)n base:(double)base {
    double x = n > 1 ? (double)i / (n - 1) : 0;
    NSString *arc = self.query.arc;
    if ([arc isEqualToString:@"build"]) return Clamp01(base - 0.2 + 0.4 * x);
    if ([arc isEqualToString:@"peak"]) return Clamp01(base - 0.2 + 0.4 * sin(M_PI * x));
    if ([arc isEqualToString:@"winddown"]) return Clamp01(base + 0.15 - 0.4 * x);
    return base;
}

// Our own cut-off on mx_key's clarity (plain noise about 0.2, clear chords 0.85 and up);
// Apple's 0.25 is on its own melodicness, which only its servers have.
static const double kKeyClarityCutoff = 0.5;

// Keys by Apple Music's own pairing rules (docs/research/apple-music-song-analysis.md), on its Camelot wheel: the same key 0; relative or one step round 0.1; a clash 0.5,
// but only when both keys are clear (else the key doesn't matter, as in Apple's planner, 0.1);
// 0.1 when either key isn't known.
static double KeyCost(YTMUSongFeatures *a, YTMUSongFeatures *b) {
    YTMUSoundLabels *x = a.sound, *y = b.sound;
    if (![x hasKey] || ![y hasKey]) return 0.1;
    if (!mx_keys_fit((int)x.keyTonic, (int)x.keyMode, x.keyClarity, (int)y.keyTonic, (int)y.keyMode, y.keyClarity, kKeyClarityCutoff))
        return 0.5;
    return mx_key_relation((int)x.keyTonic, (int)x.keyMode, (int)y.keyTonic, (int)y.keyMode) == MX_KEYS_IDENTICAL ? 0 : 0.1;
}

// What a change that can be a mix, beat to beat, is worth: the most of all that makes one song
// follow another well.
static const double kMixWeight = 1.5;
static const double kSoundWeight = 0.5;
static const double kBlend = 0.5; // the chance from which a change counts as a mix

// Orders songs so that as many changes as possible can be mixes, songs that sound alike sit
// together, keys fit, energy moves smoothly along the chosen arc, the opening is strong, and
// the same artist never plays twice in a row.
- (NSArray<YTMUPlaylistItem *> *)sequence:(NSArray<YTMUPlaylistItem *> *)items {
    NSUInteger n = items.count;
    if (n < 3) return items;
    double base = 0, lo = DBL_MAX, hi = -DBL_MAX;
    for (YTMUPlaylistItem *it in items) {
        base += EnergyOf(it.features) / n;
        lo = MIN(lo, it.score); hi = MAX(hi, it.score);
    }
    if (self.query.energy >= 0) base = (base + self.query.energy) / 2;

    double *follow = calloc(n * n, sizeof(double)), *place = calloc(n * n, sizeof(double)), *alike = calloc(n * n, sizeof(double));
    int *artist = calloc(n, sizeof(int)), *order = calloc(n, sizeof(int));
    BOOL ready = follow && place && alike && artist && order;
    if (ready) {
        // How alike two songs sound, from the least alike pair in the list to the most.
        double least = DBL_MAX, most = -DBL_MAX;
        for (NSUInteger a = 0; a < n; a++) for (NSUInteger b = 0; b < a; b++) {
            YTMUSoundLabels *x = items[a].features.sound, *y = items[b].features.sound;
            double v = x.fingerprint && y.fingerprint ? [x similarityTo:y] : NAN;
            alike[a * n + b] = alike[b * n + a] = v;
            if (!isnan(v)) { least = MIN(least, v); most = MAX(most, v); }
        }
        NSMutableDictionary<NSString *, NSNumber *> *artists = [NSMutableDictionary dictionary];
        for (NSUInteger a = 0; a < n; a++) {
            YTMUSongFeatures *f = items[a].features;
            NSString *name = f.artist.lowercaseString;
            if (name.length && !artists[name]) artists[name] = @(artists.count);
            artist[a] = name.length ? artists[name].intValue : -1;
            for (NSUInteger b = 0; b < n; b++) {
                if (a == b) continue;
                YTMUSongFeatures *g = items[b].features;
                double v = alike[a * n + b];
                double cost = kMixWeight * (1 - YTMUMixChance(f, g)) + KeyCost(f, g) + fabs(EnergyOf(g) - EnergyOf(f));
                cost += kSoundWeight * (isnan(v) || most <= least ? 0.5 : 1 - (v - least) / (most - least));
                if (fabs(ValenceOf(g) - ValenceOf(f)) > 0.4) cost += 0.3;
                follow[a * n + b] = cost;
            }
            // Along the arc, opening with the strongest matches.
            double strong = hi > lo ? (items[a].score - lo) / (hi - lo) : 0;
            for (NSUInteger p = 0; p < n; p++)
                place[a * n + p] = 2.0 * fabs(EnergyOf(f) - [self targetEnergyAt:p of:n base:base]) - (p < 3 ? 0.6 - 0.2 * p : 0) * strong;
        }
        ready = mx_order((int)n, follow, place, artist, order) == 0;
    }
    NSMutableArray<YTMUPlaylistItem *> *out = [NSMutableArray arrayWithCapacity:n];
    if (ready) for (NSUInteger i = 0; i < n; i++) [out addObject:items[order[i]]];
    free(follow); free(place); free(alike); free(artist); free(order);
    return ready ? out : items;
}

// What a change that can be a mix is worth in a song's score: less than any one thing asked for.
static const double kMixWorth = 0.15;

static double ChancesAround(YTMUPlaylistItem *it, YTMUPlaylistItem *prev, YTMUPlaylistItem *next) {
    return (prev ? YTMUMixChance(prev.features, it.features) : 0) + (next ? YTMUMixChance(it.features, next.features) : 0);
}

// Where two neighbours can't be mixed, one makes way for a song that can and was nearly chosen
// itself. Never one in `kept`, nor in a list of their favourites: that's what those are.
- (NSArray<YTMUPlaylistItem *> *)mended:(NSArray<YTMUPlaylistItem *> *)items keeping:(NSArray<YTMUPlaylistItem *> *)kept {
    if (items.count < 3 || self.query.favorites) return items;
    BOOL hear = [self mustHearNewSongs];
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    NSCountedSet<NSString *> *byArtist = [NSCountedSet set];
    double lowest = DBL_MAX;
    for (YTMUPlaylistItem *it in list) {
        [used addObject:it.track.videoId ?: @""];
        [byArtist addObject:[self artistKeyOf:it] ?: @""];
        lowest = MIN(lowest, it.score);
    }
    NSUInteger most = [self mostPerArtist:items.count];
    NSMutableArray<YTMUPlaylistItem *> *spare = [NSMutableArray array];
    for (YTMUPlaylistItem *c in [self ranked])
        if (c.score > lowest - 2 * kMixWorth && ![used containsObject:c.track.videoId] && ![self.dropped containsObject:c.track.videoId] && [self canJoin:c hear:hear])
            [spare addObject:c];
    NSUInteger changed = 0;
    for (; changed < MAX((NSUInteger)1, items.count / 5) && spare.count; changed++) {
        double best = 0;
        NSUInteger at = NSNotFound;
        YTMUPlaylistItem *instead = nil;
        for (NSUInteger i = 0; i < list.count; i++) {
            YTMUPlaylistItem *old = list[i], *prev = i ? list[i - 1] : nil, *next = i + 1 < list.count ? list[i + 1] : nil;
            if ([kept containsObject:old]) continue;
            double now = ChancesAround(old, prev, next);
            if ((prev ? 1 : 0) + (next ? 1 : 0) - now < kBlend) continue; // it mixes as it is
            for (YTMUPlaylistItem *c in spare) {
                if (c.fit > old.fit || c.discovery != old.discovery || SameArtist(c, prev) || SameArtist(c, next)) continue;
                NSString *a = [self artistKeyOf:c] ?: @"";
                if (a.length && ![a isEqualToString:[self artistKeyOf:old]] &&
                    [byArtist countForObject:a] >= (!self.wanted.count && [self.seedArtists containsObject:a] ? 2 : most)) continue;
                double more = ChancesAround(c, prev, next) - now;
                if (more < kBlend) continue;
                double gain = kMixWorth * more - (old.score - c.score) - 0.1 * fabs(EnergyOf(c.features) - EnergyOf(old.features));
                if (gain > best) { best = gain; at = i; instead = c; }
            }
        }
        if (!instead) break;
        [byArtist removeObject:[self artistKeyOf:list[at]] ?: @""];
        [byArtist addObject:[self artistKeyOf:instead] ?: @""];
        [spare removeObject:instead];
        list[at] = instead;
    }
    return changed ? [self sequence:list] : items;
}

// Measures the real speed of songs it isn't known of, for the order: heard in their previews, so
// on Wi-Fi only, and for `seconds` at most (the library's analysis does the rest in time).
- (void)measureSpeeds:(NSArray<YTMUPlaylistItem *> *)items seconds:(NSTimeInterval)seconds progress:(YTMUProgress)progress from:(double)a to:(double)b {
    if (![YTMUFeatureStore canListen]) return;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) if (!it.features.speedDone) [tracks addObject:it.track];
    [self lookUp:tracks lookups:YTMULookupSpeed seconds:seconds text:@"Checking which songs mix well" progress:progress from:a to:b];
}

// In the order they'll play.
- (NSArray<YTMUPlaylistItem *> *)ordered:(NSArray<YTMUPlaylistItem *> *)chosen keeping:(NSArray<YTMUPlaylistItem *> *)kept {
    NSArray<YTMUPlaylistItem *> *out = [self mended:[self sequence:chosen] keeping:kept];
    NSUInteger measured = 0, lookedUp = 0;
    for (YTMUPlaylistItem *it in out) {
        if (it.features.speedDone) measured++;
        else if (it.features.bpm > 0) lookedUp++;
    }
    MXProbeNote([NSString stringWithFormat:@"Playlist: %lu songs, %lu of the %lu changes can likely be mixes; speeds: %lu measured, %lu looked up, %lu not known",
                 (unsigned long)out.count, (unsigned long)[YTMUPlaylistEngine mixesIn:out], (unsigned long)(out.count ? out.count - 1 : 0),
                 (unsigned long)measured, (unsigned long)lookedUp, (unsigned long)(out.count - measured - lookedUp)]);
    return out;
}

+ (NSUInteger)mixesIn:(NSArray<YTMUPlaylistItem *> *)items {
    NSUInteger mixes = 0;
    for (NSUInteger i = 1; i < items.count; i++) if (YTMUMixChance(items[i - 1].features, items[i].features) >= kBlend) mixes++;
    return mixes;
}

#pragma mark - Refining

- (YTMUPlaylistItem *)replacementFor:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableSet *used = [NSMutableSet set];
    for (YTMUPlaylistItem *it in items) [used addObject:it.track.videoId ?: @""];
    YTMUPlaylistItem *old = items[index];
    YTMUPlaylistItem *prev = index > 0 ? items[index - 1] : nil, *next = index + 1 < items.count ? items[index + 1] : nil;
    YTMUPlaylistItem *best = nil; double bestCost = DBL_MAX;
    NSUInteger looked = 0;
    BOOL hear = [self mustHearNewSongs];
    for (YTMUPlaylistItem *c in [self ranked]) {
        if ([used containsObject:c.track.videoId] || [self.dropped containsObject:c.track.videoId] || ![self canJoin:c hear:hear]) continue;
        if (SameArtist(c, prev) || SameArtist(c, next) || (!self.wanted.count && SameArtist(c, old))) continue;
        double cost = -c.score + 0.8 * fabs(EnergyOf(c.features) - EnergyOf(old.features)) + 0.3 * c.fit - kMixWorth * ChancesAround(c, prev, next);
        if (cost < bestCost) { bestCost = cost; best = c; }
        if (++looked >= 40) break; // only the strong matches
    }
    return best;
}

- (NSArray<YTMUPlaylistItem *> *)swapItemAt:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    if (index >= items.count) return items;
    YTMUPlaylistItem *r = [self replacementFor:index in:items];
    if (!r) return items;
    [self dropItem:items[index]];
    NSMutableArray *m = [items mutableCopy];
    m[index] = r;
    return m;
}

- (void)dropItem:(YTMUPlaylistItem *)item {
    if (item.track.videoId.length) [self.dropped addObject:item.track.videoId];
}

- (void)cancel {
    self.cancelled = YES;
}

- (NSArray<YTMUPlaylistItem *> *)apply:(YTMURefinement *)r to:(NSArray<YTMUPlaylistItem *> *)items
                               summary:(NSString **)summary progress:(YTMUProgress)progress {
    if (!r.understood || !r.query || self.cancelled) {
        if (summary) *summary = r.explanation.length ? r.explanation : @"Nothing changed";
        return items;
    }
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    NSString *previousNote = self.shortfallNote;
    self.refining = YES;
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    NSUInteger swapped = 0, removedByPosition = 0, dropped = 0, filled = 0;

    // Positions refer to the list as the user sees it, so apply them first.
    for (NSNumber *n in r.swapPositions) {
        NSUInteger i = n.unsignedIntegerValue;
        if (i >= list.count) continue;
        YTMUPlaylistItem *rep = [self replacementFor:i in:list];
        if (!rep) continue;
        [self dropItem:list[i]];
        list[i] = rep;
        swapped++;
    }
    NSArray *removals = [[NSSet setWithArray:r.removePositions ?: @[]].allObjects sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *n in removals.reverseObjectEnumerator) {
        NSUInteger i = n.unsignedIntegerValue;
        if (i >= list.count) continue;
        [self dropItem:list[i]];
        [list removeObjectAtIndex:i];
        removedByPosition++;
    }
    if (removedByPosition) self.shortfallNote = nil; // the length is theirs now

    if (r.queryChanged) {
        YTMUVibeQuery *old = self.query;
        // A removal shortens the playlist instead of refilling it, unless a new length was asked for.
        if (removedByPosition && r.query.count == old.count) r.query.count = MAX((NSUInteger)1, MIN(r.query.count, list.count));
        BOOL sourcesChanged = old.sources != r.query.sources;
        [self setQueryAndVector:r.query];
        if (progress) progress(@"Updating your playlist…", 0.05);
        [self prepareSeeds:progress at:0.08];
        if (sourcesChanged) [self addLibraryPool:progress from:0.1 to:0.2];
        [self score];
        [self runSearches:progress from:0.2 to:0.4]; // only what's new: another language, era, artist, or Everywhere
        [self score];
        [self lookUpLikely:progress from:0.4 to:0.88 seconds:10];
        [self score];
        if (progress) progress(@"Putting it together…", 0.92);

        NSUInteger count = r.query.count;
        YTMUFit level = YTMUFitYes;
        NSArray<YTMUPlaylistItem *> *fresh = [self select:count startingWith:@[] level:&level];
        NSMutableSet *freshIds = [NSMutableSet set];
        for (YTMUPlaylistItem *it in fresh) [freshIds addObject:it.track.videoId ?: @""];
        NSArray<YTMUPlaylistItem *> *ranked = [self ranked];
        double threshold = ranked.count ? ranked[MIN(ranked.count - 1, count * 3 / 2)].score : 0;
        // Keep songs that still fit and are still among the better matches; replace the rest.
        NSMutableArray<YTMUPlaylistItem *> *keep = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) {
            if (it.fit <= level && (it.score >= threshold || [freshIds containsObject:it.track.videoId])) [keep addObject:it];
            else dropped++;
        }
        if (keep.count > count) {
            [keep sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
                return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : NSOrderedSame;
            }];
            dropped += keep.count - count;
            [keep removeObjectsInRange:NSMakeRange(count, keep.count - count)];
        }
        NSArray<YTMUPlaylistItem *> *chosen = [self select:count startingWith:keep level:&level];
        filled = chosen.count - keep.count;
        [self measureSpeeds:chosen seconds:5 progress:progress from:0.92 to:0.97];
        list = [[self ordered:chosen keeping:keep] mutableCopy];
        self.lastLevel = level;
        self.shortfallNote = [self noteFor:list.count asked:count level:level];
        if (!list.count) {
            // Nothing fits the change: the playlist and the request stay as they
            // were. Returns no songs, with why in the summary.
            NSString *why = self.shortfallNote;
            [self setQueryAndVector:old];
            [self prepareSeeds:nil at:0];
            [self score];
            self.shortfallNote = previousNote;
            self.refining = NO;
            [library endForegroundWork];
            if (summary) *summary = why.length ? why : @"Couldn't find songs for that change.";
            return @[];
        }
    }
    self.refining = NO;
    [library endForegroundWork];

    if (summary && !r.queryChanged && r.explanation.length) {
        *summary = r.explanation; // "removed song 2", "swapped song 3": already says it all
    } else if (summary) {
        NSMutableArray *parts = [NSMutableArray arrayWithObject:r.explanation.length ? r.explanation : @"Updated"];
        NSUInteger replaced = swapped + MIN(dropped, filled);
        NSUInteger added = filled > dropped ? filled - dropped : 0;
        NSUInteger removed = removedByPosition + (dropped > filled ? dropped - filled : 0);
        if (replaced) [parts addObject:[NSString stringWithFormat:@"%lu replaced", (unsigned long)replaced]];
        if (added) [parts addObject:[NSString stringWithFormat:@"%lu added", (unsigned long)added]];
        if (removed) [parts addObject:[NSString stringWithFormat:@"%lu removed", (unsigned long)removed]];
        if (!replaced && !added && !removed) [parts addObject:@"kept the same songs"];
        *summary = [parts componentsJoinedByString:@" · "];
    }
    return list;
}

#pragma mark - Name and cover

// Asks the AI for a name while the songs are being looked up, from the request
// and the likeliest songs, so it's ready when they are.
- (void)startNaming {
    [self startNamingFrom:[self ranked]];
}

- (void)startNamingFrom:(NSArray<YTMUPlaylistItem *> *)items {
    if (![YTMUAIClient isConfigured]) return;
    YTMUVibeQuery *q = self.query;
    NSMutableArray *sample = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) { [sample addObject:[it label]]; if (sample.count >= 12) break; }
    NSString *summary = [q summary] ?: @"";
    dispatch_group_t group = dispatch_group_create();
    self.naming = group; self.namingQuery = q; self.aiName = nil;
    __weak YTMUPlaylistEngine *weakSelf = self;
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *named = [YTMUAIClient nameForRequest:q.prompt ?: @"" summary:summary tracks:sample error:nil];
        YTMUPlaylistEngine *engine = weakSelf;
        if (engine && engine.naming == group) engine.aiName = named;
    });
}

static NSString *StringIn(NSDictionary *d, NSString *key) {
    id v = [d isKindOfClass:[NSDictionary class]] ? d[key] : nil;
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (NSDictionary *)nameFor:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUVibeQuery *q = self.query;
    NSUInteger fromLibrary = [items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"discovery == NO"]].count;
    NSString *source = items.count - fromLibrary ? [NSString stringWithFormat:@"%lu of yours, %lu new finds", (unsigned long)fromLibrary, (unsigned long)(items.count - fromLibrary)]
                                                 : @"all from your library";
    if ([YTMUAIClient isConfigured]) {
        // Usually asked while the songs were looked up; waits a few seconds at most.
        if (!self.naming || self.namingQuery != q) [self startNamingFrom:items];
        dispatch_group_t naming = self.naming;
        if (naming) dispatch_group_wait(naming, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)));
        NSDictionary *named = naming ? self.aiName : nil;
        NSString *title = StringIn(named, @"title"), *description = StringIn(named, @"description");
        if (title.length) return @{@"title": title, @"description": [NSString stringWithFormat:@"%@ (%@)", description ?: @"", source]};
    }

    // On the device: title from the strongest words of the request.
    NSSet *stop = [NSSet setWithArray:@[@"a", @"an", @"the", @"for", @"from", @"my", @"me", @"some", @"songs", @"song", @"music", @"playlist",
                                        @"make", @"with", @"and", @"to", @"of", @"in", @"on", @"liked", @"history", @"please", @"that", @"is",
                                        @"vocals", @"vocal", @"female", @"male", @"nothing", @"too", @"no", @"not", @"without", @"but", @"less", @"only",
                                        @"give", @"create", @"want", @"need", @"can", @"you", @"era", @"tracks", @"track", @"just", @"all", @"list"]];
    NSMutableArray *words = [NSMutableArray array];
    NSCharacterSet *split = [[NSCharacterSet letterCharacterSet] invertedSet];
    BOOL classical = [q.genres containsObject:@"classical"];
    for (NSString *w in [q.prompt.lowercaseString componentsSeparatedByCharactersInSet:split]) {
        if (w.length < 3 || [stop containsObject:w]) continue;
        // "classical english songs from the 2000s" was read as classic songs.
        [words addObject:(!classical && [w isEqualToString:@"classical"] ? @"classic" : w).capitalizedString];
        if (words.count >= 4) break;
    }
    // Stop before the exclusions ("nothing too sad").
    for (NSString *p in @[@"nothing", @"without", @"no ", @"not ", @"remove", @"except"]) {
        NSRange r = [q.prompt.lowercaseString rangeOfString:p];
        if (r.location != NSNotFound) {
            NSString *before = [q.prompt.lowercaseString substringToIndex:r.location];
            words = [[words filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *w, NSDictionary *b) {
                return [before containsString:w.lowercaseString];
            }]] mutableCopy];
        }
    }
    NSString *decade = Decade(q);
    if (decade && words.count && ![words containsObject:decade]) [words addObject:decade];
    NSString *title = words.count ? [words componentsJoinedByString:@" "] : (q.moods.firstObject.capitalizedString ?: @"Your Mix");
    NSString *summaryText = [q summary];
    NSString *desc = [NSString stringWithFormat:@"%lu songs%@%@ · %@", (unsigned long)items.count,
                      summaryText.length ? @" · " : @"", summaryText ?: @"", source];
    return @{@"title": title, @"description": desc};
}

// A four-pointed sparkle (✦) centred on c.
static UIBezierPath *SparklePath(CGPoint c, CGFloat r) {
    CGFloat k = r * 0.16;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(c.x, c.y - r)];
    [p addQuadCurveToPoint:CGPointMake(c.x + r, c.y) controlPoint:CGPointMake(c.x + k, c.y - k)];
    [p addQuadCurveToPoint:CGPointMake(c.x, c.y + r) controlPoint:CGPointMake(c.x + k, c.y + k)];
    [p addQuadCurveToPoint:CGPointMake(c.x - r, c.y) controlPoint:CGPointMake(c.x - k, c.y + k)];
    [p addQuadCurveToPoint:CGPointMake(c.x, c.y - r) controlPoint:CGPointMake(c.x - k, c.y - k)];
    [p closePath];
    return p;
}

// The Musicx look: a night sky lit by glows in the playlist's mood colours,
// a scatter of stars and sparkles placed from the title (so every playlist
// gets its own), and the name in big rounded letters.
+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query {
    const CGFloat size = 1000;
    title = title.length ? title : @"Your Mix";
    NSArray<UIColor *> *mood = [MXDream moodColorsForEnergy:query.energy valence:query.valence];
    __block uint64_t s = (uint64_t)title.hash | 1;
    CGFloat (^rnd)(void) = ^CGFloat {
        s = s * 6364136223846793005ULL + 1442695040888963407ULL;
        return (CGFloat)((s >> 11) & 0xFFFFF) / (CGFloat)0x100000;
    };

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();

        // Night sky.
        CGGradientRef sky = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)MXDream.night.CGColor, (id)MXDream.dusk.CGColor], NULL);
        CGContextDrawLinearGradient(cg, sky, CGPointMake(0, 0), CGPointMake(size * 0.3, size), 0);
        CGGradientRelease(sky);

        // Glows in the mood colours.
        for (NSUInteger i = 0; i < 5; i++) {
            UIColor *c = mood[i % mood.count];
            CGPoint center = CGPointMake(size * (0.1 + 0.8 * rnd()), size * (0.05 + 0.75 * rnd()));
            CGFloat radius = size * (0.38 + 0.3 * rnd());
            CGFloat strength = i == 4 ? 0.45 : 0.8;
            NSArray *colors = @[(id)[c colorWithAlphaComponent:strength].CGColor, (id)[c colorWithAlphaComponent:strength * 0.35].CGColor,
                                (id)[c colorWithAlphaComponent:0].CGColor];
            CGFloat stops[] = {0, 0.45, 1};
            CGGradientRef glow = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, stops);
            CGContextDrawRadialGradient(cg, glow, center, 0, center, radius, 0);
            CGGradientRelease(glow);
        }

        // Stars, fainter towards the bottom where the name goes.
        for (int i = 0; i < 90; i++) {
            CGFloat x = rnd() * size, y = rnd() * size, rad = 1.2 + 3.2 * rnd() * rnd();
            CGFloat alpha = (0.25 + 0.65 * rnd()) * (y > size * 0.55 ? 0.4 : 1);
            [[UIColor colorWithWhite:1 alpha:alpha] setFill];
            CGContextFillEllipseInRect(cg, CGRectMake(x - rad, y - rad, rad * 2, rad * 2));
        }

        // A few sparkles, softly glowing, in the upper part.
        CGContextSaveGState(cg);
        CGContextSetShadowWithColor(cg, CGSizeZero, 18, [UIColor colorWithWhite:1 alpha:0.85].CGColor);
        for (int i = 0; i < 4; i++) {
            CGFloat rad = i == 0 ? 34 + 18 * rnd() : 12 + 16 * rnd();
            CGPoint c = CGPointMake(size * (0.12 + 0.78 * rnd()), size * (0.16 + 0.36 * rnd()));
            [[UIColor colorWithWhite:1 alpha:i == 0 ? 0.95 : 0.6 + 0.3 * rnd()] setFill];
            [SparklePath(c, rad) fill];
        }
        CGContextRestoreGState(cg);

        // Darken the bottom a little so the name reads on any colours.
        NSArray *shade = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0.6].CGColor];
        CGGradientRef bottom = CGGradientCreateWithColors(space, (__bridge CFArrayRef)shade, NULL);
        CGContextDrawLinearGradient(cg, bottom, CGPointMake(0, size * 0.45), CGPointMake(0, size), 0);
        CGGradientRelease(bottom);

        // Name: as big as fits in three lines.
        CGFloat margin = 72, width = size - margin * 2;
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.lineBreakMode = NSLineBreakByWordWrapping;
        ps.lineHeightMultiple = 0.92;
        NSDictionary *attrs = nil;
        CGRect box = CGRectZero;
        for (CGFloat pt = 132; pt >= 56; pt -= 6) {
            attrs = @{NSFontAttributeName: [MXDream fixedRounded:pt weight:UIFontWeightHeavy],
                      NSForegroundColorAttributeName: [UIColor whiteColor], NSParagraphStyleAttributeName: ps};
            box = [title boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
            if (box.size.height <= pt * 3.1 && box.size.height <= size * 0.46) break;
        }
        CGFloat textTop = size - 96 - ceil(box.size.height);
        CGContextSaveGState(cg);
        CGContextSetShadowWithColor(cg, CGSizeMake(0, 8), 34, [MXDream.night colorWithAlphaComponent:0.7].CGColor);
        [title drawWithRect:CGRectMake(margin, textTop, width, ceil(box.size.height))
                    options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
        CGContextRestoreGState(cg);

        // A short accent bar above the name, and the label at the top.
        CGRect bar = CGRectMake(margin + 2, textTop - 44, 96, 10);
        CGContextSaveGState(cg);
        [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:5] addClip];
        CGGradientRef accent = CGGradientCreateWithColors(space, (__bridge CFArrayRef)[MXDream accentCGColors], NULL);
        CGContextDrawLinearGradient(cg, accent, bar.origin, CGPointMake(CGRectGetMaxX(bar), bar.origin.y), 0);
        CGGradientRelease(accent);
        CGContextRestoreGState(cg);

        [@"✦  MUSICX AI" drawAtPoint:CGPointMake(margin + 2, 70) withAttributes:@{
            NSFontAttributeName: [MXDream fixedRounded:32 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.82], NSKernAttributeName: @6}];
        CGColorSpaceRelease(space);
    }];
}

@end
