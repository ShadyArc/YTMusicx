#import "YTMUMadeLists.h"
#import "YTMUPlaylistEngine.h"
#import "YTMUAIClient.h"
#import "YTMULibrary.h"
#import "YTMUListenLog.h"
#import "YTMUTaste.h"
#import "YTMURules.h"
#import "YTMUSongChecks.h"
#import "YTMUSongLanguage.h"
#import "YTMUGenreEvidence.h"
#import "YTMUVocabulary.h"
#import "YTMUSongCopies.h"
#import "YTMUSongFixes.h"
#import "YTMUMixing.h"
#import "YTMUListEdits.h"
#import "MusicModel/mx_order.h"
#import "MusicModel/mx_pair.h"
#import "../Musicx/MXProbe.h"
#import "../Musicx/MXDreamUI.h"

static const double kRejected = -1000;

// Kinds of YouTube Music search, as bits.
typedef NS_OPTIONS(NSUInteger, YTMUSearchKind) {
    YTMUSearchRadio    = 0,      // not a search: what plays after a song
    YTMUSearchLanguage = 1 << 0, // in the language asked for, so its songs are in it
    YTMUSearchEra      = 1 << 1, // for the years asked for
    YTMUSearchArtist   = 1 << 2, // for an artist asked for
    YTMUSearchVibe     = 1 << 3, // the request itself
    YTMUSearchPicks    = 1 << 4, // not a search: YouTube Music's own picks for them (Discover Mix, My Supermix)
    YTMUSearchFound    = 1 << 5, // for a genre or what songs are about: finding a song says it's that
};

@interface YTMUPlaylistItem ()
@property (nonatomic) YTMUFit fit;
@property (nonatomic, copy) NSString *searchLanguage; // came up searching in this language
@property (nonatomic) BOOL searchedHigh;              // and not only far down, where other songs turn up too
@property (nonatomic) BOOL fromEraSearch;             // came up searching for the years asked for
@property (nonatomic) NSUInteger searchRank;          // best place in a search's results (1 = top), 0 = none
@property (nonatomic, copy) NSString *artistKey;      // main artist, normalized
@property (nonatomic, copy) NSString *names;          // every artist name on the song, normalized
@property (nonatomic) BOOL offTaste;                  // a new song that sounds like nothing they play lately: left out
@property (nonatomic) double match;                   // how well it fits the request: the score without what they play
@property (nonatomic) NSUInteger pickRank;            // place in YouTube Music's picks for them, 0 = not in them
@property (nonatomic) BOOL theirs;                      // one of their songs, also when a search found it
@property (nonatomic) NSUInteger radioVotes;          // how many of the radios made from their songs play it
@property (nonatomic, strong) YTMURecording *recording;    // copies of it are this song
@property (nonatomic, copy) NSString *songArtist;          // of a video: whose it is, as the song itself says
@property (nonatomic) double heardNear;                // how close it sounds to the songs named or their favourites, 0-1 in this pool; -1 not known
@property (nonatomic) double heardMood;                // how well its sound fits the moods asked for; -1 not compared
@property (nonatomic, copy) NSString *playlistName;    // in their playlist of this name, which the request used
@property (nonatomic) double dayLift;                  // how much more than usual they play it at the part of day asked for, -1...1
@property (nonatomic) NSUInteger place;                // where it is in the candidates
@property (nonatomic) NSUInteger part;                 // the part of the list it was picked for
@property (nonatomic) BOOL moodHeard;                  // heardMood was compared
@property (nonatomic, copy) NSString *off;             // how it differs from what was asked ("calmer than you asked"), nil when it doesn't
@property (nonatomic, strong) NSMutableSet<NSString *> *foundFor; // the genres and themes whose searches found it
@property (nonatomic, copy) NSDictionary *wish;        // put in by a change to the list: what it was to be like (empty: that song), nil when picked
@property (nonatomic) BOOL opened;                      // came with the list, not put in one by one
@property (nonatomic) NSInteger pin;                   // put first (1) or last (-1) by them
// In the list because they said so: changes to the whole playlist leave it in.
@property (nonatomic, readonly) BOOL stays;
@end

@implementation YTMUPlaylistItem
- (BOOL)stays { return self.held || self.wish || self.pin; }
- (NSString *)label {
    NSString *artist = self.features.artist.length ? self.features.artist : self.track.artist;
    return artist.length ? [NSString stringWithFormat:@"%@ — %@", self.track.title, artist] : self.track.title;
}
@end

static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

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

static BOOL SameArtist(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
    if (!a || !b) return NO;
    return a.features.artist.length && [a.features.artist caseInsensitiveCompare:b.features.artist] == NSOrderedSame;
}

static BOOL AllThatFit(YTMUVibeQuery *q) { return q.everything && q.minutes <= 0; }
// "All my techno songs" are theirs, wherever songs may come from.
static BOOL Everywhere(YTMUVibeQuery *q) { return (q.sources & YTMULibrarySourceEverywhere) != 0 && !AllThatFit(q); }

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

// One part of the list, with its own rules: a stage ("start slow"), a share ("half tamil"), or a share
// within a stage. A request without parts has one, the whole list.
@interface YTMUListPart : NSObject
@property (nonatomic, strong) YTMUVibeQuery *query, *said; // as said, and in `query` also without what's never to be played
@property (nonatomic, strong) YTMUTasteLean *lean;         // their taste, for this part
@property (nonatomic, copy) NSArray<YTMURule *> *leaning;  // what they always want more or less of, for this part
@property (nonatomic, strong) YTMURecordings *neverSongs;
@property (nonatomic) NSUInteger stage;      // which stage it's in, from 0
@property (nonatomic) NSUInteger share;      // which share it is, from 0
@property (nonatomic, copy) NSString *name;  // "Tamil", for a share
@property (nonatomic) NSUInteger number;     // where it is in the parts
@property (nonatomic) NSInteger kind;        // 1: only songs new to them, -1: only theirs, 0: either
@property (nonatomic) double size; // its share of the list, 0 to 1
@property (nonatomic) NSUInteger songs;      // how many songs it gets (about, when a length was asked for)
@property (nonatomic) double seconds;        // or how long it is, 0: by songs
@property (nonatomic, copy) NSArray<NSString *> *wanted, *excludedArtists, *excludedTerms, *similar;
@property (nonatomic, strong) NSData *vector;
@property (nonatomic) NSInteger lowRank, highRank; // Deezer ranks a third of its songs are under, and over
@property (nonatomic, strong) NSData *results; // YTMUResult for each candidate
@property (nonatomic) NSUInteger got;          // how many songs it has
@property (nonatomic) BOOL aiming;             // while judging: more than asked for is off too ("calmer" than it was, not silent)
@property (nonatomic) BOOL judging;            // not for picking: how songs are, whether they could be picked or not
@end
@implementation YTMUListPart
@end

// How a candidate did in one part.
typedef struct {
    YTMUFit fit;
    double score, match, heardNear, heardMood, dayLift;
    BOOL offTaste, secondChance, moodHeard;
    int off; // in `offs`, -1: none
} YTMUResult;

// How a song did in a part, NULL when it was found after the last scoring.
static const YTMUResult *ResultIn(YTMUListPart *part, YTMUPlaylistItem *it) {
    return it.place < part.results.length / sizeof(YTMUResult) ? (const YTMUResult *)part.results.bytes + it.place : NULL;
}

// A list being picked.
@interface YTMUPicked : NSObject
@property (nonatomic, strong) NSArray<NSMutableArray<YTMUPlaylistItem *> *> *songs; // for each part
@property (nonatomic, strong) NSMutableSet<NSString *> *ids;
@property (nonatomic, strong) NSCountedSet<NSString *> *byArtist;
@property (nonatomic) NSUInteger asked; // songs the whole list is to have
@end
@implementation YTMUPicked
- (NSUInteger)count {
    NSUInteger n = 0;
    for (NSArray *part in self.songs) n += part.count;
    return n;
}
- (NSArray<YTMUPlaylistItem *> *)all {
    NSMutableArray *all = [NSMutableArray array];
    for (NSArray *part in self.songs) [all addObjectsFromArray:part];
    return all;
}
@end

// The list as it was at one moment, to go back to.
@interface YTMUListState : NSObject
@property (nonatomic, copy) NSArray<YTMUPlaylistItem *> *items;
@property (nonatomic, copy) NSArray<NSArray *> *said; // for each: locked, put first or last, what it was to be like
@property (nonatomic, copy) YTMUVibeQuery *query;
@property (nonatomic, copy) NSSet<NSString *> *dropped;
@property (nonatomic, copy) NSString *note;
@property (nonatomic, copy) NSString *text;       // what was done to get here
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSArray<NSArray *> *unlike;
@property (nonatomic) BOOL even;
@end
@implementation YTMUListState
@end

@implementation YTMUListVersion
+ (instancetype)text:(NSString *)text date:(NSDate *)date songs:(NSUInteger)songs {
    YTMUListVersion *v = [self new];
    v->_text = [text copy]; v->_date = date; v->_songs = songs;
    return v;
}
@end

@implementation YTMUListSection
+ (instancetype)title:(NSString *)title range:(NSRange)range {
    YTMUListSection *s = [self new];
    s->_title = [title copy]; s->_range = range;
    return s;
}
@end

@interface YTMUPlaylistEngine ()
@property (nonatomic, strong) NSArray<YTMUTrack *> *library;
@property (nonatomic, strong) YTMUTaste *taste;
@property (nonatomic, strong) YTMURules *rules;
@property (nonatomic, strong) YTMUVibeQuery *ruled;       // the whole request with what's always remembered; `query` stays as asked
@property (nonatomic, copy) NSSet<NSString *> *little, *lots; // artists they want less and more of, while songs are picked
@property (nonatomic, strong, readwrite) YTMUVibeQuery *query;
@property (nonatomic, copy, readwrite) NSString *shortfallNote;
@property (nonatomic, strong) NSData *queryVector;
@property (nonatomic, strong) NSMutableArray<YTMUPlaylistItem *> *candidates; // library + new finds, scored
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUPlaylistItem *> *byId;
@property (nonatomic, strong) YTMURecordings *byRecording; // one song per recording
@property (nonatomic, strong) NSMutableSet<NSString *> *dropped;  // taken out by the user: never back
// The parts of the list, and the one at hand: `asked` is the request as it is for it. Rules, scores and
// searches are always of the part at hand (enter:).
@property (nonatomic, copy) NSArray<YTMUListPart *> *parts;
@property (nonatomic, strong) YTMUListPart *part;
@property (nonatomic, strong) YTMUVibeQuery *asked;
@property (nonatomic, strong) NSMutableArray<NSString *> *offs; // the ways songs differ from what was asked
@property (nonatomic) double typicalSeconds; // the middle length of the songs at hand
@property (nonatomic, strong) YTMUVibeQuery *blended;       // the request as the songs it names filled it in
@property (nonatomic) BOOL saidFeeling, saidGenres; // the request says how it should feel, or a genre; not only the songs it names
// The rules of the request, normalized once.
@property (nonatomic, copy) NSArray<NSString *> *wanted, *excludedArtists, *excludedTerms, *similar;
// "Songs like X": the resolved seed songs, their artists and what YouTube Music plays after them.
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *seedItems;
@property (nonatomic, strong) NSSet<NSString *> *seedIds, *seedArtists;
@property (nonatomic, strong) YTMURecordings *seedRecordings;
@property (nonatomic, strong) NSMutableSet<NSString *> *radioArtists;
@property (nonatomic, strong) YTMURecordings *theirRecordings; // every song of theirs, whatever the sources picked
@property (nonatomic, copy) NSArray<YTMUTrack *> *seedRadio;
@property (nonatomic, copy) NSArray<NSString *> *preparedSeeds;
// Searches and radio already done, so refinements only add what's new. Searches
// made for their own songs only are made again for Everywhere, to keep the new finds.
@property (nonatomic, strong) NSMutableSet<NSString *> *searched, *searchedEverywhere, *radioFetched, *yearsAsked;
@property (nonatomic) BOOL picksFetched;
// Language: artists seen in searches per language, and what each artist sings in.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSCountedSet *> *searchArtistVotes;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSNumber *> *> *artistStyle; // artist -> their songs' clues for the styles asked for, summed
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *artistLanguages;
// How much they really listen to each artist (normalized name -> listens).
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *artistListens;
// The AI's name for the playlist, asked for while the songs are looked up.
@property (atomic, strong) dispatch_group_t naming;
@property (atomic, strong) YTMUVibeQuery *namingQuery;
@property (atomic, copy) NSDictionary *aiName;
@property (nonatomic) BOOL refining; // inside apply:, for the wording of notes
@property (nonatomic) BOOL aside;    // looking for something else than the list as asked (aside:do:)
@property (nonatomic, strong) NSMutableArray<YTMUListState *> *past, *future; // for undo and redo
@property (nonatomic, copy) NSString *arrived;     // what was done last ("Swapped 3 songs"), and when
@property (nonatomic, strong) NSDate *arrivedAt;
@property (nonatomic, copy, readwrite) NSString *basisName;       // the playlist of theirs it starts from, and its songs
@property (nonatomic, copy) NSArray<YTMUTrack *> *basis;
@property (nonatomic, strong) YTMURecordings *basisRecordings; // for a twin: none of these
@property (nonatomic, copy) NSArray<NSString *> *outOf;        // the leftOut that outRecordings are of
@property (nonatomic, strong) YTMURecordings *outRecordings;
@property (nonatomic) BOOL longer;                 // the list only gets longer: every song in it stays
@property (nonatomic) BOOL even;                   // they asked for a steady flow: wild and calm all the way, not from one to the other
@property (nonatomic, copy) NSArray<NSArray *> *unlike; // songs they want less like, each with how alike is too much
@property (nonatomic, copy) NSArray<YTMUPlaylistItem *> *touched; // the songs the last change was about
@property (nonatomic, readwrite) BOOL changed;
@property (atomic) BOOL cancelled;
@property (nonatomic) BOOL atOnce;                 // to play now: only what surely fits, and not what was just heard
@property (nonatomic) BOOL surely;                 // only what surely fits, however few (YTMUStart sure)
@property (nonatomic) BOOL nowCounts;              // the time of day it is counts as if it was asked for
@property (nonatomic) BOOL sparing;                // more can still be looked for: not many by one artist yet, though the list is short
@property (nonatomic, strong) YTMUPlaylistEngine *counter; // says what fits and what to play at once: the same songs, a list of its own
@end

@interface YTMUFitting ()
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *sure, *unheard;
@property (nonatomic, readwrite) NSTimeInterval seconds;
@property (nonatomic, readwrite) NSUInteger most;
@property (nonatomic, readwrite) BOOL counted;
@end
@implementation YTMUFitting
@end

@implementation YTMUPlaylistEngine

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library {
    if ((self = [super init])) {
        // Copies of one recording are one song: the one they picked, else the most played, is kept, plays and
        // listens added up.
        _library = [YTMUSongCopies mergeCopies:library ?: @[] plays:^NSUInteger(YTMUTrack *t) {
            if ([[YTMUFeatureStore shared] isPicked:t]) return NSUIntegerMax;
            return t.playCount + [[YTMUListenLog shared] statsFor:t.videoId].full;
        }];
        _theirRecordings = [YTMURecordings with:library];
        _taste = [YTMUTaste shared];
        _rules = [YTMURules shared];
        _candidates = [NSMutableArray array];
        _byId = [NSMutableDictionary dictionary];
        _byRecording = [YTMURecordings new];
        _dropped = [NSMutableSet set];
        _past = [NSMutableArray array]; _future = [NSMutableArray array];
        _radioArtists = [NSMutableSet set];
        _searched = [NSMutableSet set];
        _searchedEverywhere = [NSMutableSet set];
        _radioFetched = [NSMutableSet set];
        _yearsAsked = [NSMutableSet set];
        _searchArtistVotes = [NSMutableDictionary dictionary];
        _offs = [NSMutableArray array];
        _typicalSeconds = 210;
        _seedItems = @[]; _seedIds = [NSSet set]; _seedArtists = [NSSet set]; _seedRadio = @[];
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

- (NSString *)artistKeyOf:(YTMUPlaylistItem *)it {
    if (!it.artistKey) it.artistKey = Norm(it.features.artist.length ? it.features.artist : PrimaryPiece(it.track.artist));
    return it.artistKey;
}

- (NSString *)languageOf:(YTMUPlaylistItem *)it by:(YTMULanguageSign *)by {
    NSString *text = [NSString stringWithFormat:@"%@ %@", it.track.title ?: @"", it.track.artist ?: @""];
    return YTMUSongLanguageBy(it.features, text, it.searchLanguage, self.artistLanguages[[self artistKeyOf:it]], by);
}

// 1 = in one of these languages, -1 = known to be in another one, 0 = unknown.
- (NSInteger)language:(YTMUPlaylistItem *)it among:(NSArray<NSString *> *)wanted {
    YTMULanguageSign by;
    NSString *l = [self languageOf:it by:&by];
    return YTMULanguageMatch(l, by == YTMULanguageByLetters, wanted);
}

// "Techno" with no language said isn't the dance music of a language with a music scene of its own (Sinhala,
// Tamil, Hindi…), though the stores file both under "dance". That language's name, or nil: the song is no
// such, they asked for it, or they said themselves what kind it is.
- (NSString *)ownScene:(YTMUPlaylistItem *)it for:(YTMUVibeQuery *)q {
    if (!q.genres.count || q.languages.count || q.artists.count || it.features.fixed[YTMUFixKind] || YTMUInstrumental(it.features) == 1) return nil;
    for (NSString *g in q.genres) if (YTMUSceneLanguages(g).count) return nil;
    if (YTMUIsClubMusic(q.genres) && YTMUIsClubTrack(it.features)) return nil;
    NSString *lang = [self languageOf:it by:NULL];
    return lang && YTMUHasOwnScene(lang) ? [YTMUVibeInterpreter languageName:lang].capitalizedString ?: @"another language" : nil;
}

// Before scoring: learn each artist's language from the songs we're sure about, from the words of the others
// and from searches in that language, so their other songs (often titled in
// English letters) count too.
- (void)prepareLanguages {
    self.artistLanguages = nil;
    BOOL needed = NO;
    for (YTMUListPart *p in self.parts) needed = needed || p.query.languages.count || p.query.excludeLanguages.count || (p.query.genres.count && self.saidGenres);
    if (!needed) return;
    NSMutableDictionary<NSString *, NSCountedSet *> *votes = [NSMutableDictionary dictionary];
    for (YTMUPlaylistItem *it in self.candidates) {
        NSString *artist = [self artistKeyOf:it];
        YTMULanguageSign by;
        NSString *said = artist.length ? [self languageOf:it by:&by] : nil;
        if (!said) continue;
        NSCountedSet *set = votes[artist];
        if (!set) { set = [NSCountedSet set]; votes[artist] = set; }
        [set addObject:said];
        if (by > YTMULanguageByWords) [set addObject:said]; // words in English letters count half
    }
    for (NSString *artist in self.searchArtistVotes) {
        NSCountedSet *set = votes[artist];
        if (!set) { set = [NSCountedSet set]; votes[artist] = set; }
        for (NSString *l in self.searchArtistVotes[artist])
            for (NSUInteger i = 0; i < [self.searchArtistVotes[artist] countForObject:l]; i++) [set addObject:l];
    }
    self.artistLanguages = YTMUArtistLanguages(votes);
}

#pragma mark - The rules of the request

// "2016", "the 2000s", or "those years".
static NSString *YearsName(YTMUVibeQuery *q) {
    if (q.yearFrom && q.yearFrom == q.yearTo) return [NSString stringWithFormat:@"%ld", (long)q.yearFrom];
    if (q.yearFrom % 10 == 0 && q.yearTo == q.yearFrom + 9) return [NSString stringWithFormat:@"the %lds", (long)q.yearFrom];
    return @"those years";
}

// 1 = from the years asked for, -1 = known to be from other years, 0 = unknown
// (or just outside, where release dates of reissues often differ).
- (NSInteger)eraMatch:(YTMUPlaylistItem *)it {
    YTMUVibeQuery *q = self.asked;
    if (!q.yearFrom && !q.yearTo) return 1;
    YTMUSongFeatures *f = it.features;
    NSInteger y = f.cameOut;
    if (y > 0) {
        NSInteger from = q.yearFrom, to = q.yearTo;
        if ((!from || y >= from) && (!to || y <= to)) return 1;
        if (!f.fixed[YTMUFixYear] && ((from && y == from - 1) || (to && y == to + 1))) return 0;
        return -1;
    }
    return 0;
}

- (NSString *)namesOf:(YTMUPlaylistItem *)it {
    if (!it.names)
        it.names = Norm([NSString stringWithFormat:@"%@ / %@ / %@ / %@ / %@", it.track.artist ?: @"", it.features.artist ?: @"", FeaturedIn(it.track.title), it.songArtist ?: @"",
                         [it.track.kind isEqualToString:@"song"] ? @"" : [it.recording.names componentsJoinedByString:@" / "] ?: @""]);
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
                            [it.features.kinds componentsJoinedByString:@" / "]]);
    for (NSString *t in self.excludedTerms) if (TermIn(t, words)) return YES;
    // "No death metal": by how it sounds too.
    for (NSString *t in self.asked.excludeTerms) {
        if ([YTMUVocabulary styleNamed:t] && YTMUSoundsLikeStyle(it.features, t)) return YES;
        if (![t hasPrefix:@"about:"]) continue;
        // "Nothing about breakups": by its title and words.
        YTMUVibeQuery *about = [YTMUVibeQuery defaultQuery];
        about.themes = @[[t substringFromIndex:6]];
        if (YTMUCheckThemes(it.features, it.track.title, about, NO, NULL) == YTMUFitYes) return YES;
    }
    return NO;
}

// Their own songs count when they're in the sources picked: liked songs, and
// history (YouTube Music's, plus songs this tweak saw them really listen to).
- (BOOL)inSources:(YTMUTrack *)t {
    if (self.only) return YES; // chosen one by one
    NSUInteger s = self.asked.sources & YTMULibrarySourceBoth;
    if (!s) s = YTMULibrarySourceBoth; // "Everywhere" on its own still includes their songs
    if ((s & YTMULibrarySourceLiked) && [t.source isEqualToString:@"liked"]) return YES;
    if (!(s & YTMULibrarySourceHistory)) return NO;
    if ([t.source isEqualToString:@"history"] || t.playCount > 0) return YES;
    return StatsOf(t).attended > 0;
}

// Whether they've played it lately, for songs they forgot: 1 yes, 0 not in a while, -1 not for long.
- (NSInteger)playedLately:(YTMUPlaylistItem *)it {
    YTMUListenStats *ls = StatsOf(it.track);
    double days = ls.lastFull > 0 ? ([[NSDate date] timeIntervalSince1970] - ls.lastFull) / 86400 : DBL_MAX;
    NSUInteger rank = it.track.recentRank;
    if (days < 21 || (rank && rank <= 50) || it.track.replayRank) return 1;
    if (it.track.likedSince > 0 && [[NSDate date] timeIntervalSince1970] - it.track.likedSince < 60 * 86400) return 1; // new to them, not forgotten
    return days < 60 || (rank && rank <= 200) ? 0 : -1;
}

// Tempo words ("fast", "slow", the gym) only hint at a speed; "160 bpm" asks for it.
static BOOL SaysSpeed(NSString *prompt) {
    static NSCache<NSString *, NSNumber *> *known; static dispatch_once_t once; // asked for every song
    dispatch_once(&once, ^{ known = [NSCache new]; });
    NSNumber *said = [known objectForKey:prompt ?: @""];
    if (!said) [known setObject:said = @([prompt ?: @"" rangeOfString:@"\\bbpm\\b|beats (?:a|per) minute|\\btempo\\b" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound) forKey:prompt ?: @""];
    return said.boolValue;
}

// An artist's songs tend to share a style: how the others in the pool sound, on average, and how many
// of them a search for it found, says something of this one.
- (void)measureStyles {
    NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *artists = [NSMutableDictionary dictionary];
    if (self.asked.styles.count) for (YTMUPlaylistItem *it in self.candidates) {
        NSString *artist = [self artistKeyOf:it];
        if (!artist.length) continue;
        NSArray<NSNumber *> *mine = [self styleCluesOf:it], *all = artists[artist];
        artists[artist] = all ? @[@(all[0].doubleValue + mine[0].doubleValue), @(all[1].intValue + mine[1].intValue), @(all[2].intValue + mine[2].intValue)] : mine;
    }
    self.artistStyle = artists;
}
// The odds its sound gives, whether it was heard, whether a search for the style found it.
- (NSArray<NSNumber *> *)styleCluesOf:(YTMUPlaylistItem *)it {
    double odds = YTMUStyleOdds(it.features, self.asked.styles);
    return @[@(odds), @(odds != 0), @([self item:it found:@"s:" anyOf:self.asked.styles])];
}
- (YTMUFit)styleFitOf:(YTMUPlaylistItem *)it why:(NSString **)why {
    if (!self.asked.styles.count) return YTMUFitYes;
    NSString *artist = [self artistKeyOf:it];
    NSArray<NSNumber *> *mine = [self styleCluesOf:it], *all = artist.length ? self.artistStyle[artist] ?: mine : mine;
    double heard = all[1].intValue - mine[1].intValue, others = all[2].intValue - mine[2].intValue;
    // One other song says little, five say nearly all there is to know.
    double around = heard > 0 ? 2 * (all[0].doubleValue - mine[0].doubleValue) / (heard + 2) : 0;
    around = MAX(-1.2, MIN(1.2, around)) + MIN(0.9, 0.3 * others);
    BOOL found = mine[2].boolValue;
    if (!found && others >= 2) { found = YES; around -= 0.7; } // the search knows the artist for it
    return YTMUCheckStyle(it.features, self.asked, found, around, why);
}

// The rules: every part of the request, checked against this song. What was asked for by name or
// ruled out is never broken; how it feels, its genre and how known it is have degrees (YTMUFit). The
// worst of them is how well the song fits, and `off` says how it differs.
- (YTMUFit)fitOf:(YTMUPlaylistItem *)it {
    YTMUVibeQuery *q = self.asked;
    YTMUSongFeatures *f = it.features;
    NSString *vid = it.track.videoId ?: @"";
    it.off = nil;
    BOOL judging = self.part.judging;
    if (it.stays && !self.aside) return YTMUFitYes; // they said so
    if (self.query.leftOut.count && ([self.query.leftOut containsObject:vid] || [self.outRecordings find:it.recording])) return YTMUFitNo;
    if (judging) {
        if (self.part.kind && (self.part.kind > 0) != (it.discovery && !it.theirs)) return YTMUFitNo;
    } else {
    if ([self.basisRecordings find:it.recording]) return YTMUFitNo; // a twin has other songs
    if ([self.seedIds containsObject:vid] || [self.dropped containsObject:vid]) return YTMUFitNo; // "like X" means other songs than X
    if ([self.seedRecordings find:it.recording]) return YTMUFitNo;  // nor X's video
    if (it.discovery ? !Everywhere(q) : ![self inSources:it.track]) return YTMUFitNo;
    if (self.part.kind && (self.part.kind > 0) != it.discovery) return YTMUFitNo; // "half new ones"
    if ([self.part.neverSongs find:it.recording]) return YTMUFitNo;
    }
    // New is new to them: not a song from their history that a search brought back.
    if (it.discovery && it.theirs && (self.part.kind > 0 || q.newAsked)) return YTMUFitNo;
    if (self.wanted.count && ![self item:it isBy:self.wanted]) return YTMUFitNo;
    if (self.excludedArtists.count && [self item:it isBy:self.excludedArtists]) return YTMUFitNo;
    if (self.excludedTerms.count && [self hasExcludedTerm:it]) return YTMUFitNo;
    if (!q.allowExplicit && (f.explicitFlag == 1 || it.track.markedExplicit)) return YTMUFitNo;
    NSInteger lasts = (NSInteger)(it.track.duration ?: f.duration);
    if (lasts && ((q.maxSeconds && lasts > q.maxSeconds) || (q.minSeconds && lasts < q.minSeconds))) return YTMUFitNo;
    if ([q.vocals isEqualToString:@"instrumental"] && YTMUInstrumental(f) == 0) return YTMUFitNo;
    // "My most played" and "songs I forgot" are theirs, whatever else may be looked through.
    if (it.discovery && ((q.favorites && !q.newAsked) || q.forgotten)) return YTMUFitNo;
    // A skip means "not now": a song skipped and never listened through rests a few weeks
    // (a week or so after one skip the first time it was heard), then can come back.
    if (!judging && Resting(StatsOf(it.track), it.track, [[NSDate date] timeIntervalSince1970])) return YTMUFitNo;

    __block YTMUFit worst = YTMUFitYes;
    __block NSString *off = nil;
    __block int offIn = 0; // in how many ways it's off
    void (^also)(YTMUFit, NSString *) = ^(YTMUFit fit, NSString *why) {
        if (fit == YTMUFitLoosened) offIn++;
        if (fit > worst) { worst = fit; off = why; }
    };

    // Years and languages asked for are never guessed: a song whose year isn't
    // known is taken only once a lookup shows it's from those years. Same for
    // languages: a song nothing says is Tamil, or Swedish, most likely isn't. For English, an
    // unknown song may still be taken after the sure ones.
    NSInteger era = [self eraMatch:it];
    if (era < 0) return YTMUFitNo;
    // With no year known, coming up in a search for those years says it may be: a few of those can stay.
    if (era == 0) also(it.fromEraSearch && !f.cameOut ? YTMUFitUnchecked : YTMUFitIfChecked, [@"~from " stringByAppendingString:YearsName(q)]);
    if (q.languages.count) {
        if ([f.fixed[YTMUFixLanguage] isEqual:@"none"] && ![q.vocals isEqualToString:@"instrumental"]) return YTMUFitNo; // it has no words, they say
        YTMULanguageSign by;
        [self languageOf:it by:&by];
        NSInteger m = [self language:it among:self.asked.languages];
        // Between languages in the same letters its own words say it best: a search for Swedish songs
        // also brings Swedes singing in English. (Tamil in English letters fools that, so not there.)
        NSString *words = by >= YTMULanguageByLetters ? nil : YTMUWordsLanguage(f);
        BOOL latin = YES;
        for (NSString *l in q.languages) latin = latin && YTMUWrittenInLatin(l);
        if (latin && words.length) {
            if (YTMULanguageMatch(words, NO, q.languages) > 0) m = 1;
            else if (m > 0) {
                BOOL alike = NO;
                for (NSString *l in q.languages) alike = alike || YTMULanguagesAlike(words, l);
                if (!alike) return YTMUFitNo;
                also(YTMUFitUnchecked, [@"~in " stringByAppendingString:[YTMUVibeInterpreter languageName:q.languages[0]].capitalizedString ?: @"it"]);
            }
        } else if (m > 0 && (latin ? by <= YTMULanguageBySearch : by == YTMULanguageBySearch && !it.searchedHigh) && ![q.languages containsObject:@"en"]) {
            NSString *name = [YTMUVibeInterpreter languageName:q.languages[0]].capitalizedString;
            also(YTMUFitUnchecked, name.length ? [@"~in " stringByAppendingString:name] : nil);
        }
        if (m < 0) return YTMUFitNo;
        if (m == 0) also([q.languages containsObject:@"en"] ? YTMUFitUnchecked : YTMUFitIfChecked, nil);
    }
    if (self.saidGenres) {
        NSString *own = [self ownScene:it for:q];
        if (own && YTMUIsClubMusic(q.genres)) {
            // It may be a dance track with a few words of a song in it: only listening tells.
            if (f.sound) { it.off = @"of another genre"; return YTMUFitNo; }
            also(YTMUFitIfChecked, nil);
        } else if (own) also(YTMUFitClose, [@"in " stringByAppendingString:own]);
    }
    if (q.excludeLanguages.count) {
        NSInteger m = [self language:it among:q.excludeLanguages];
        if (m > 0) return YTMUFitNo;
        if (m == 0 && YTMUInstrumental(f) != 1) also(YTMUFitUnchecked, nil);
    }
    if (!q.allowExplicit && f.explicitFlag < 0) also(YTMUFitUnchecked, @"?clean");
    if (!lasts && (q.maxSeconds || q.minSeconds)) also(YTMUFitUnchecked, [@"?" stringByAppendingString:[q.eachText stringByReplacingOccurrencesOfString:@" each" withString:@""]]);
    if ([q.vocals isEqualToString:@"instrumental"] && YTMUInstrumental(f) < 0) {
        // Most songs are sung; music of these kinds, and what a search for instrumentals found, mostly isn't.
        BOOL likely = [it.foundFor containsObject:@"v:instrumental"] || YTMUGenreMatches(f.kinds, @"classical") || YTMUGenreMatches(f.kinds, @"ambient") || YTMUGenreMatches(f.kinds, @"lofi");
        also(likely ? YTMUFitUnchecked : YTMUFitIfChecked, @"?without singing");
    }
    {
        NSString *singing = nil;
        YTMUFit sung = YTMUCheckSinging(f, q, &singing);
        if (sung == YTMUFitNo) return YTMUFitNo;
        also(sung, singing);
    }
    if ([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]) {
        NSString *singer = YTMUSinger(f), *who = [q.vocals isEqualToString:@"female"] ? @"woman" : @"man";
        if (!singer) also(YTMUFitUnchecked, [@"?sung by a " stringByAppendingString:who]);
        else if ([singer isEqualToString:@"group"]) also(YTMUFitClose, @"by a group");
        else if (![singer isEqualToString:q.vocals]) return YTMUFitNo;
    }
    if (q.forgotten) {
        NSInteger lately = [self playedLately:it];
        if (lately > 0) return YTMUFitNo;
        if (lately == 0) also(YTMUFitLoosened, @"played in the last weeks");
    }

    NSString *why = nil;
    YTMUFit fit = YTMUCheckVersion(f, q, !it.discovery, &why);
    if (fit == YTMUFitNo) return fit;
    fit = YTMUCheckThemes(f, it.track.title, q, [self item:it found:@"t:" anyOf:q.themes], &why);
    if (fit == YTMUFitNo) return fit;
    also(fit, why);
    why = nil;
    fit = YTMUCheckGenresLeftOut(f, q, &why);
    if (fit == YTMUFitNo) return fit;
    also(fit, why);
    // What only comes from the songs named ("like X") is a leaning, not a rule.
    YTMUFit most = self.seedItems.count && !self.saidGenres && !self.aside ? YTMUFitClose : YTMUFitNo;
    why = nil; fit = MIN(most, YTMUCheckGenre(f, q, [self item:it found:@"g:" anyOf:q.genres], &why));
    if (fit == YTMUFitNo) { it.off = why; return fit; }
    also(fit, why);
    why = nil; fit = MIN(most, [self styleFitOf:it why:&why]);
    also(fit, why);
    if (self.part.highRank > 0) {
        why = nil; fit = YTMUCheckPopularity(f, q, self.part.lowRank, self.part.highRank, &why);
        if (fit == YTMUFitNo) return fit;
        also(fit, why);
    }
    most = self.seedItems.count && !self.saidFeeling && !self.aside ? YTMUFitClose : YTMUFitNo;
    if (it.playlistName && !self.aside) most = YTMUFitClose; // it's in their own "Gym" playlist: they say it fits
    YTMUVibeQuery *felt = q;
    if (judging && !self.part.aiming) {
        // "The happy ones": a song that's happier than most happy songs is one too.
        double e = YTMUEnergyOf(f), v = YTMUValenceOf(f);
        BOOL wilder = q.energy >= 0 && (e - q.energy) * (q.energy - 0.5) > 0, further = q.valence >= 0 && (v - q.valence) * (q.valence - 0.5) > 0;
        if (wilder || further) felt = [q copy];
        if (wilder) felt.energy = e;
        if (further) felt.valence = v;
    }
    why = nil; fit = MIN(most, YTMUCheckFeeling(f, felt, &why));
    if (fit == YTMUFitNo) return fit;
    also(fit, why);
    if (it.moodHeard && q.moods.count && it.heardMood < -0.15) also(it.heardMood < -0.5 ? YTMUFitLoosened : YTMUFitClose, @"in another mood");
    why = nil; fit = YTMUCheckTempo(f, q, &why);
    if (SaysSpeed(q.prompt)) { if (fit == YTMUFitNo) return fit; }
    // Only hinted at: how a song was heard says more, and an unknown speed says nothing.
    else fit = fit <= YTMUFitClose || f.tempo <= 0 || (f.sound && f.sound.energy >= 0) ? YTMUFitYes : YTMUFitClose;
    also(fit, why);
    it.off = off;
    return offIn > 1 ? YTMUFitNo : worst;
}

- (BOOL)item:(YTMUPlaylistItem *)it found:(NSString *)kind anyOf:(NSArray<NSString *> *)names {
    for (NSString *n in names) if ([it.foundFor containsObject:[kind stringByAppendingString:n]]) return YES;
    return NO;
}

#pragma mark - Scoring

// Playing at once: not what they've heard in the last two hours, while there's something else.
static const NSTimeInterval kJustHeard = 2 * 3600;

// In the last list they were given for the same, or, to play at once, just heard.
- (BOOL)hadLately:(YTMUPlaylistItem *)it {
    return [self.givenBefore.firstObject containsObject:it.track.videoId ?: @""] || (self.atOnce && StatsOf(it.track).lastFull > [[NSDate date] timeIntervalSince1970] - kJustHeard);
}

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

// Checks and scores every candidate for every part of the list.
- (void)score {
    [self prepareLanguages];
    for (NSUInteger i = 0; i < self.candidates.count; i++) self.candidates[i].place = i;
    NSUInteger songs = [self wantedSongs];
    if (!self.aside) [self measureLengths];
    if ([self wantedSongs] != songs) [self makeParts]; // another number of songs makes the length asked for
    for (YTMUListPart *part in self.parts) {
        [self rulesOf:part];
        part.lowRank = part.highRank = 0;
        if (part.query.popularity.length) [self measureRanks:part];
        [self scorePart];
        NSMutableData *results = [NSMutableData dataWithLength:self.candidates.count * sizeof(YTMUResult)];
        YTMUResult *r = results.mutableBytes;
        for (YTMUPlaylistItem *it in self.candidates) *r++ = [self resultOf:it];
        part.results = results;
    }
    if (self.parts.count > 1) [self enter:self.parts[0]];
}

- (YTMUResult)resultOf:(YTMUPlaylistItem *)it {
    NSUInteger off = it.off ? [self.offs indexOfObject:it.off] : NSNotFound;
    if (it.off && off == NSNotFound) { off = self.offs.count; [self.offs addObject:it.off]; }
    return (YTMUResult){.fit = it.fit, .score = it.score, .match = it.match, .heardNear = it.heardNear, .heardMood = it.heardMood, .dayLift = it.dayLift,
                        .offTaste = it.offTaste, .secondChance = it.secondChance, .moodHeard = it.moodHeard, .off = off == NSNotFound ? -1 : (int)off};
}

// A candidate as it did in a part. One found since then hasn't been scored: not for picking.
- (void)take:(YTMUPlaylistItem *)it as:(YTMUListPart *)part {
    if (it.place >= part.results.length / sizeof(YTMUResult)) { it.fit = YTMUFitNo; it.score = kRejected; it.off = nil; return; }
    YTMUResult r = ((const YTMUResult *)part.results.bytes)[it.place];
    it.fit = r.fit; it.score = r.score; it.match = r.match; it.heardNear = r.heardNear; it.heardMood = r.heardMood; it.dayLift = r.dayLift;
    it.offTaste = r.offTaste; it.secondChance = r.secondChance; it.moodHeard = r.moodHeard; it.off = r.off >= 0 ? self.offs[r.off] : nil;
}

- (void)rulesOf:(YTMUListPart *)part {
    self.part = part; self.asked = part.query;
    self.wanted = part.wanted; self.excludedArtists = part.excludedArtists; self.excludedTerms = part.excludedTerms; self.similar = part.similar;
}

// Goes to a part of the list: its rules, and how every candidate did in it.
- (void)enter:(YTMUListPart *)part {
    if (self.part == part && self.parts.count == 1) return;
    [self rulesOf:part];
    for (YTMUPlaylistItem *it in self.candidates) [self take:it as:part];
}

// Which songs count as well known, or little known: against the others that fit, so it works for
// Tamil songs as for American ones, with some sense of what a hit is.
- (void)measureRanks:(YTMUListPart *)part {
    NSMutableArray<NSNumber *> *ranks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.candidates)
        if (it.features.rank > 0 && [self fitOf:it] <= YTMUFitIfChecked) [ranks addObject:@(it.features.rank)];
    [ranks sortUsingSelector:@selector(compare:)];
    NSInteger low = ranks.count ? ranks[ranks.count / 3].integerValue : 0, high = ranks.count ? ranks[ranks.count * 2 / 3].integerValue : 0;
    // Of an artist asked for, it's the best or least known of what they made; else known is known to everyone.
    BOOL theirOwn = self.wanted.count > 0 && ranks.count >= 6;
    part.lowRank = theirOwn ? MAX(low, 1) : MIN(600000, MAX(250000, low));
    part.highRank = theirOwn ? MAX(high, 2) : MAX(450000, MIN(700000, high));
}

- (void)measureLengths {
    NSMutableArray<NSNumber *> *lengths = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.candidates) {
        NSUInteger s = it.track.duration ?: it.features.duration;
        if (s >= 60 && s <= 600) [lengths addObject:@(s)];
    }
    [lengths sortUsingSelector:@selector(compare:)];
    self.typicalSeconds = lengths.count ? lengths[lengths.count / 2].doubleValue : 210;
}

- (double)secondsOf:(YTMUPlaylistItem *)it {
    NSUInteger s = it.track.duration ?: it.features.duration;
    return s ? s : self.typicalSeconds;
}

- (void)scorePart {
    YTMUVibeQuery *q = self.asked;
    [self measureStyles];
    NSArray<YTMUPlaylistItem *> *items = self.candidates;
    // Vector similarity, rescaled within this pool so it's comparable to the other terms.
    NSUInteger n = items.count;
    double *sims = calloc(n ? n : 1, sizeof(double));
    double lo = 1, hi = -1;
    for (NSUInteger i = 0; i < n; i++) {
        sims[i] = [YTMUFeatureStore cosine:self.part.vector with:items[i].features.embedding];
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
    NSInteger askedPart = self.nowCounts ? (NSInteger)YTMUDayPartAt([[NSDate date] timeIntervalSince1970]) : [YTMUVibeInterpreter dayPartIn:q.prompt];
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
        YTMUSongFeatures *f = it.features;
        YTMUSoundLabels *heard = f.sound;
        // The moods asked for, as the music model heard them (unless they said how it feels), and how close
        // it sounds to the songs named.
        BOOL compared = NO;
        double moodFit = heard && targets.count && !f.fixed[YTMUFixFeel] ? [heard fitTo:targets compared:&compared] : 0;
        it.moodHeard = compared;
        it.heardMood = compared ? moodFit : -1;
        it.heardNear = !isnan(near[i]) && nearHi > nearLo ? (near[i] - nearLo) / (nearHi - nearLo) : -1;
        it.fit = [self fitOf:it];
        if (it.fit == YTMUFitNo) { it.score = it.match = kRejected; it.dayLift = 0; continue; }
        NSArray<NSString *> *styles = heard ? [heard genreWords] : @[];
        double sim = hi > lo ? (sims[i] - lo) / (hi - lo) : 0.5;

        double fitScore = YTMUFeelingCloseness(f, q);

        double extra = 0;
        if ((q.minTempo > 0 || q.maxTempo > 0) && f.tempo > 0) extra += 0.1;
        if (q.genres.count) {
            NSString *why = nil;
            YTMUFit genre = YTMUCheckGenre(f, q, [self item:it found:@"g:" anyOf:q.genres], &why);
            if (genre == YTMUFitYes && q.styles.count) genre = MAX(genre, [self styleFitOf:it why:&why]);
            extra += genre == YTMUFitYes ? 0.35 : genre <= YTMUFitClose ? 0 : [why hasPrefix:@"~"] ? -0.05 : -0.2;
            // "Techno" brings house and trance along, but what they named leads.
            if (genre <= YTMUFitClose && q.genres.count > 1 && [[YTMUVocabulary genresWith:q.genres[0]] containsObject:q.genres[1]]) {
                YTMUVibeQuery *named = [q copy]; named.genres = @[q.genres[0]];
                YTMUFit own = YTMUCheckGenre(f, named, [self item:it found:@"g:" anyOf:named.genres], NULL);
                extra += own == YTMUFitYes ? 0.4 : own <= YTMUFitClose ? 0.2 : 0;
            }
        }
        // A genre ruled out that only the music model hears in the song: lower, never left out.
        for (NSString *g in q.excludeGenres) if (YTMUGenreMatches(styles, g)) { extra -= 0.3; break; }
        // Surely in the language and from the years asked for: ahead of the rest.
        if (q.languages.count && [self language:it among:self.asked.languages] == 1) extra += 0.3;
        if ((q.yearFrom || q.yearTo) && [self eraMatch:it] == 1) extra += 0.15;
        if (([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"])) {
            NSString *singer = YTMUSinger(f);
            extra += !singer ? -0.1 : [singer isEqualToString:@"group"] ? -0.15 : 0.1;
        }
        if ([q.vocals isEqualToString:@"instrumental"]) extra += YTMUInstrumental(f) == 1 ? 0.15 : -0.2;
        // Mostly beat: with a few words before none at all.
        else if ([q.vocals isEqualToString:@"beat"] && f.sound && [f.sound mood:@"voice"] >= 0.08 && !YTMUCheckSinging(f, q, NULL)) extra += 0.1;
        // For a song it heard, the sound decides the mood and the wording only breaks ties: the
        // text's weight moves to the sound, centred so heard and unheard songs average the same.
        double words = compared ? 0.10 * sim + 0.15 + 0.5 * moodFit : 0.40 * sim;
        if (!isnan(near[i]) && nearHi > nearLo && (!q.favorites || it.discovery)) extra += 0.3 * (2 * (near[i] - nearLo) / (nearHi - nearLo) - 1);
        // Outside what was asked for: the further, the later.
        if (it.fit >= YTMUFitClose) extra -= 0.2 + 0.8 * YTMUFeelingOff(f, q, NULL);
        // The biggest of the hits, the least known of the hidden gems.
        if (q.popularity.length) {
            double known = f.rank > 0 ? MIN(1.0, f.rank / 1e6) : 0.4;
            extra += 0.3 * ([q.popularity isEqualToString:@"hits"] ? known : 1 - known);
        }
        if (q.themes.count) extra += it.fit == YTMUFitYes ? 0.3 : 0;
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
            it.match = 0.40 * fitScore + 0.2 * moodFit + extra;
            it.score = it.match + (maxTaste > 0 ? 1.2 * MAX(0.0, taste[i]) / maxTaste : 0) + [self artistScore:it];
        } else if (q.forgotten) { // loved once, the longer ago the better
            YTMUListenStats *ls = StatsOf(it.track);
            double days = ls.lastFull > 0 ? ([[NSDate date] timeIntervalSince1970] - ls.lastFull) / 86400 : 365;
            it.match = words + 0.40 * fitScore + extra;
            it.score = it.match + 0.15 * log2(1.0 + it.track.playCount + ls.full) + 0.2 * MIN(1.0, days / 365) + ([it.track.source isEqualToString:@"liked"] ? 0.15 : 0);
        } else {
            it.match = words + 0.40 * fitScore + extra;
            it.score = it.match + [self personalScore:it];
        }
        // More or less of an artist, a kind of music or a feel: as they set it, else a little by what they play and skip.
        it.score += [self.part.lean of:f artist:[self artistKeyOf:it]];
        if (self.part.leaning.count) it.score += [YTMURules leanOf:f artist:[self artistKeyOf:it] by:self.part.leaning for:self.part.said];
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
}

// One short line on why a song is there: what they did with it first, then what was heard
// in it, then where it came from.
- (NSString *)whyOf:(YTMUPlaylistItem *)it {
    YTMUTrack *t = it.track;
    YTMUVibeQuery *q = self.asked;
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
        if (it.fit == YTMUFitNo || it.offTaste || self.asked.favorites) continue;
        YTMUListenStats *ls = StatsOf(it.track);
        if (ls && ls.full == 0 && ls.skipWeight > 0 && ![it.track.source isEqualToString:@"liked"]) [skipped addObject:it];
    }
    [skipped sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
        return a.match > b.match ? NSOrderedAscending : a.match < b.match ? NSOrderedDescending : NSOrderedSame;
    }];
    NSUInteger chances = MAX((NSUInteger)1, [self wantedSongs] / 15);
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
    [self findLeftOut];
    // What was only filled in from the songs named doesn't count as said when the request is changed.
    YTMUVibeQuery *b = self.blended;
    self.saidFeeling = (query.energy >= 0 && !(b && query.energy == b.energy)) || (query.valence >= 0 && !(b && query.valence == b.valence));
    self.saidGenres = query.genres.count > 0 && !(b.genres.count && [b.genres isEqualToArray:query.genres]);
    if (newText) self.queryVector = [YTMUFeatureStore embed:query.vibeText.length ? query.vibeText : query.prompt];
    if (self.seedItems.count && [self.preparedSeeds isEqualToArray:query.seeds ?: @[]]) [self blendSeedsIntoQuery];
    [self makeParts];
}

// The songs they tapped away, to know a video or another upload of them by.
- (void)findLeftOut {
    NSArray<NSString *> *ids = self.query.leftOut;
    if (!ids.count) { self.outOf = nil; self.outRecordings = nil; return; }
    if ([self.outOf isEqualToArray:ids]) return;
    self.outOf = ids;
    NSSet<NSString *> *out = [NSSet setWithArray:ids];
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    for (NSArray<YTMUTrack *> *all in @[self.library ?: @[], self.only ?: @[]])
        for (YTMUTrack *t in all) if (t.videoId && [out containsObject:t.videoId]) [tracks addObject:t];
    self.outRecordings = [YTMURecordings with:tracks];
}

// How many of the songs known fit what was asked, whether they're in the list or not.
- (NSUInteger)songsThatFit {
    NSUInteger n = 0;
    for (YTMUPlaylistItem *it in self.candidates) {
        BOOL fits = NO;
        for (YTMUListPart *part in self.parts) { const YTMUResult *r = ResultIn(part, it); fits = fits || (r && r->fit == YTMUFitYes); }
        if (fits) n++;
    }
    return n;
}

// How many songs the list is to have: as asked, or about as many as the length asked for takes.
- (NSUInteger)wantedSongs {
    YTMUVibeQuery *q = self.query;
    if (AllThatFit(q)) return YTMUMostSongs;
    return q.minutes > 0 ? (NSUInteger)MIN((long)YTMUMostSongs, MAX(1, lround(q.minutes * 60 / self.typicalSeconds))) : q.count;
}

// "Builds up", "winds down": the stages that takes, so there are songs for each, not only an order.
- (NSArray<NSDictionary *> *)stagesOfArc {
    YTMUVibeQuery *q = self.query;
    if ([self wantedSongs] < 4) return @[];
    // From calmest to wildest, around the energy asked for.
    double low = 0.35, mid = 0.58, high = 0.8;
    if (q.energy >= 0.6) high = MAX(high, q.energy);
    else if (q.energy >= 0.45) { low = 0.3; mid = 0.52; high = 0.75; }
    else if (q.energy >= 0) { low = MAX(0.1, q.energy - 0.15); mid = q.energy + 0.05; high = MIN(0.65, q.energy + 0.25); }
    NSArray *steps = [q.arc isEqualToString:@"build"] ? @[@[@(low), @0.35], @[@(mid), @0.3], @[@(high), @0.35]]
                   : [q.arc isEqualToString:@"peak"] ? @[@[@(low), @0.3], @[@(high), @0.4], @[@(low), @0.3]]
                   : [q.arc isEqualToString:@"waves"] ? ([self wantedSongs] < 8 ? @[@[@(low), @0.25], @[@(high), @0.25], @[@(low), @0.25], @[@(high), @0.25]]
                                                                                : @[@[@(low), @0.2], @[@(high), @0.2], @[@(low), @0.2], @[@(high), @0.2], @[@(low), @0.2]])
                   : [q.arc isEqualToString:@"winddown"] ? @[@[@(high), @0.4], @[@(mid), @0.3], @[@(low), @0.3]] : @[];
    NSMutableArray *stages = [NSMutableArray array];
    for (NSArray *s in steps) [stages addObject:@{@"energy": s[0], @"share": s[1]}];
    return stages;
}

// The request as it is in one stage. What the whole list's words say about energy ("gym") doesn't hold in
// a stage that's much calmer or wilder.
- (YTMUVibeQuery *)query:(YTMUVibeQuery *)whole inStage:(NSDictionary *)stage {
    YTMUVibeQuery *q = [whole queryForPart:stage];
    if (stage[@"energy"] && (whole.energy < 0 || fabs(q.energy - whole.energy) > 0.2)) {
        if (!stage[@"moods"]) q.moods = @[];
        if (!SaysSpeed(whole.prompt)) {
            if (!stage[@"min_tempo"]) q.minTempo = 0;
            if (!stage[@"max_tempo"]) q.maxTempo = 0;
        }
        if (!stage[@"max_energy"] && q.maxEnergy >= 0) q.maxEnergy = MAX(q.maxEnergy, q.energy);
    }
    return q;
}

static NSString *NameOfShare(NSDictionary *share) {
    NSString *lang = [share[@"languages"] firstObject];
    if (lang) return [YTMUVibeInterpreter languageName:lang].capitalizedString ?: lang;
    if ([share[@"artists"] count]) return [share[@"artists"] firstObject];
    if ([share[@"genres"] count]) return [share[@"genres"] firstObject];
    if (share[@"new"]) return @"new";
    if (share[@"known"]) return @"your own";
    if ([share[@"moods"] count]) return [share[@"moods"] firstObject];
    return share[@"text"];
}

- (YTMUListPart *)partFor:(YTMUVibeQuery *)said {
    YTMUVibeQuery *asked = [self.taste followedBy:said] ?: said;
    YTMUListPart *part = [self partToJudge:[self.rules followedBy:asked] ?: asked];
    part.leaning = [self.rules leaningFor:said];
    part.judging = NO;
    part.said = said;
    part.neverSongs = [self.taste songsLeftOut:said.prompt];
    NSInteger when = [YTMUVibeInterpreter dayPartIn:said.prompt];
    part.lean = [self.taste leanFor:said in:when >= 0 ? (YTMUDayPart)when : YTMUDayPartAt([[NSDate date] timeIntervalSince1970])];
    return part;
}

// For telling how songs are, not for picking any: nothing but what's asked counts.
- (YTMUListPart *)partToJudge:(YTMUVibeQuery *)q {
    YTMUListPart *part = [YTMUListPart new];
    part.judging = YES;
    part.query = part.said = q;
    part.wanted = NormAll(q.artists); part.similar = NormAll(q.similarArtists);
    part.excludedArtists = NormAll(q.excludeArtists); part.excludedTerms = NormAll(q.excludeTerms);
    return part;
}

// Splits the list as asked: its stages one after the other, and in each the shares it's to have.
- (void)makeParts {
    self.ruled = [self.rules followedBy:self.query] ?: self.query;
    self.little = [self.taste artistsAt:YTMULeaningLess]; self.lots = [self.taste artistsAt:YTMULeaningMore];
    YTMUVibeQuery *whole = self.query;
    NSArray<NSDictionary *> *stages = whole.stages.count ? whole.stages : [self stagesOfArc], *shares = whole.shares;
    if (!stages.count) stages = @[@{}];
    if (!shares.count) shares = @[@{}];
    BOOL split = stages.count > 1 || shares.count > 1;
    NSUInteger total = [self wantedSongs], given = 0;
    double stageSum = 0;
    double *owed = calloc(shares.count, sizeof(double)); // songs each share still has coming
    NSMutableArray<YTMUListPart *> *parts = [NSMutableArray array];
    for (NSUInteger i = 0; i < stages.count; i++) {
        double size = split && stages.count > 1 ? [stages[i][@"share"] doubleValue] : 1;
        stageSum += size;
        NSUInteger songs = (NSUInteger)MAX(0, lround(total * MIN(1.0, stageSum)) - (long)given);
        if (i + 1 == stages.count) songs = total - given;
        given += songs;
        YTMUVibeQuery *staged = split ? [self query:whole inStage:[whole own:stages[i] among:stages]] : whole;
        // The stage's songs go to the shares furthest behind, one at a time.
        NSUInteger *counts = calloc(shares.count, sizeof(NSUInteger));
        if (owed && counts) {
            for (NSUInteger j = 0; j < shares.count; j++) owed[j] += songs * (shares.count > 1 ? [shares[j][@"share"] doubleValue] : 1);
            for (NSUInteger n = 0; n < songs; n++) {
                NSUInteger most = 0;
                for (NSUInteger j = 1; j < shares.count; j++) if (owed[j] > owed[most] + 1e-9) most = j;
                counts[most]++; owed[most] -= 1;
            }
        }
        for (NSUInteger j = 0; j < shares.count; j++) {
            if (!counts || !counts[j]) continue;
            NSDictionary *share = shares[j];
            YTMUListPart *part = [self partFor:share.count ? [staged queryForPart:[whole own:share among:shares]] : staged];
            part.stage = i; part.share = j; part.songs = counts[j]; part.number = parts.count;
            part.size = size * (shares.count > 1 ? [share[@"share"] doubleValue] : 1);
            part.kind = share[@"new"] || (whole.newAsked && whole.discovery >= 0.95 && Everywhere(whole)) ? 1 : share[@"known"] ? -1 : 0;
            if (shares.count > 1) part.name = NameOfShare(share);
            if (whole.minutes > 0) part.seconds = whole.minutes * 60.0 * part.size;
            // A part with its own words is matched by those.
            NSString *own = [stages[i][@"moods"] count] || [share[@"moods"] count] || [share[@"genres"] count]
                ? [[@[stages[i][@"text"] ?: @"", share[@"text"] ?: @""] componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : nil;
            part.vector = own.length && !self.seedItems.count ? [YTMUFeatureStore embed:own] : self.queryVector;
            [parts addObject:part];
        }
        free(counts);
    }
    free(owed);
    self.parts = parts;
    [self rulesOf:parts[0]];
}

// Adds songs to the candidates (once each), with their on-device features.
- (NSArray<YTMUPlaylistItem *> *)addTracks:(NSArray<YTMUTrack *> *)tracks discovery:(BOOL)discovery {
    NSMutableArray<YTMUTrack *> *fresh = [NSMutableArray array];
    NSMutableArray<YTMURecording *> *recordings = [NSMutableArray array];
    YTMURecordings *seen = [YTMURecordings new];
    for (YTMUTrack *t in tracks) {
        if (!t.videoId.length || self.byId[t.videoId]) continue;
        // Another copy of a song already in (its video, a lyrics upload): the same song.
        YTMURecording *r = [YTMURecording of:t];
        YTMUPlaylistItem *known = [self.byRecording find:r];
        YTMUTrack *before = known ? known.track : [seen find:r];
        if (before) {
            if (![t.kind isEqualToString:@"song"] || [before.kind isEqualToString:@"song"]) continue;
            if (known) { known.songArtist = t.artist; known.names = nil; }
            else { // of two new ones, the song rather than its video
                NSUInteger at = [fresh indexOfObjectIdenticalTo:before];
                if (at != NSNotFound) { fresh[at] = t; recordings[at] = r; } // not swapped before
            }
            continue;
        }
        [seen add:r as:t];
        [fresh addObject:t];
        [recordings addObject:r];
    }
    if (!fresh.count) return @[];
    NSArray<YTMUSongFeatures *> *features = [[YTMUFeatureStore shared] baseFeaturesFor:fresh];
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:fresh.count];
    for (NSUInteger i = 0; i < fresh.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = fresh[i]; it.features = features[i]; it.discovery = discovery; it.recording = recordings[i];
        it.theirs = !discovery || [self.theirRecordings find:recordings[i]] != nil;
        it.place = NSNotFound; it.foundFor = [NSMutableSet set];
        if (discovery && !it.track.source) it.track.source = @"discovery";
        self.byId[fresh[i].videoId] = it;
        [self.byRecording add:recordings[i] as:it];
        [items addObject:it];
    }
    [self.candidates addObjectsFromArray:items];
    return items;
}

// The candidate for a track: itself, or the copy of its recording already in.
- (YTMUPlaylistItem *)itemFor:(YTMUTrack *)t {
    if (!t.videoId.length) return nil;
    return self.byId[t.videoId] ?: [self.byRecording find:[YTMURecording of:t]];
}

// Their own songs from the sources picked.
- (void)addLibraryPool:(YTMUProgress)progress from:(double)a to:(double)b {
    NSMutableArray<YTMUTrack *> *pool = [NSMutableArray array];
    NSUInteger total = 0;
    for (YTMUTrack *t in self.only ?: self.library) {
        if (![self inSources:t]) continue;
        total++;
        YTMUPlaylistItem *known = [self itemFor:t]; // or a search found another copy of it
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
    YTMUTrack *theirs = [self seedInLibrary:seed];
    if (theirs || !Norm(seed).length) return theirs;
    NSString *search = [seed stringByReplacingOccurrencesOfString:@" — " withString:@" "];
    YTMUTrack *found = [YTMUInnerTube searchSongs:search limit:1 error:nil].firstObject;
    if (found && !found.source) found.source = @"discovery";
    return found;
}

- (YTMUTrack *)seedInLibrary:(NSString *)seed {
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
    return bestScore >= 2 ? best : nil;
}

// A few songs of the playlist of theirs with this name; none when there isn't one.
- (NSArray<YTMUTrack *> *)songsOfPlaylist:(NSString *)name {
    NSMutableArray *out = [NSMutableArray array];
    NSString *asked = Norm(name);
    if (self.basis.count && [Norm(self.basisName) isEqualToString:asked]) { // songs from all over it say what it's like
        double step = MAX(1, self.basis.count / 12.0);
        for (double at = 0; at < self.basis.count && out.count < 12; at += step) [out addObject:self.basis[(NSUInteger)at]];
        return out;
    }
    for (NSString *list in self.playlistLabels) {
        if (![Norm(list) isEqualToString:asked]) continue;
        NSSet *ids = [NSSet setWithArray:self.playlistLabels[list]];
        for (YTMUTrack *t in self.library) if (t.videoId.length && [ids containsObject:t.videoId]) [out addObject:t];
        [out sortUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) { return [@([self tasteOf:b]) compare:@([self tasteOf:a])]; }];
        break;
    }
    return out.count > 5 ? [out subarrayWithRange:NSMakeRange(0, 5)] : out;
}

// Resolves the seeds, looks them up and makes the request vector point at them,
// all seeds at once.
- (void)prepareSeeds:(YTMUProgress)progress at:(double)fraction {
    NSArray *seeds = self.query.seeds ?: @[];
    if ([self.preparedSeeds isEqualToArray:seeds]) return;
    self.preparedSeeds = seeds;
    self.seedItems = @[]; self.seedIds = [NSSet set]; self.seedArtists = [NSSet set]; self.seedRecordings = nil; self.seedRadio = @[];
    [self.radioArtists removeAllObjects];
    if (!seeds.count) { self.queryVector = [YTMUFeatureStore embed:self.query.vibeText.length ? self.query.vibeText : self.query.prompt]; return; }

    if (progress) progress(seeds.count == 1 ? [NSString stringWithFormat:@"Looking up “%@”…", seeds[0]] : @"Looking up the songs you mentioned…", fraction);
    NSArray *first = [seeds subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)5, seeds.count))];
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    // "Songs like Leg Day", a playlist of theirs: what they put in it is what to go by.
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *s in first) {
        NSArray<YTMUTrack *> *in = [self songsOfPlaylist:s];
        if (!in.count) { [names addObject:s]; continue; }
        for (YTMUTrack *t in in) if (![ids containsObject:t.videoId]) { [tracks addObject:t]; [ids addObject:t.videoId]; }
    }
    NSSet *inTheirs = [ids copy];
    NSArray *found = names.count ? ParallelMap(names, 5, 15, ^id(NSString *s) { return [self resolveSeed:s]; }, nil) : @[];
    for (id t in found)
        if ([t isKindOfClass:[YTMUTrack class]] && [t videoId].length && ![ids containsObject:[t videoId]]) { [tracks addObject:t]; [ids addObject:[t videoId]]; }
    if (!tracks.count) return;
    // Listened to as well, so songs that sound like them can be found.
    YTMULookup lookups = YTMULookupMetadata | YTMULookupLyrics | ([YTMUFeatureStore canListen] ? YTMULookupSound : 0);
    [self lookUp:tracks lookups:lookups seconds:8 text:nil progress:nil from:0 to:0];

    NSArray *features = [[YTMUFeatureStore shared] baseFeaturesFor:tracks];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *artists = [NSMutableSet set];
    for (NSUInteger i = 0; i < tracks.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = tracks[i]; it.features = features[i];
        [items addObject:it];
        NSString *a = [self artistKeyOf:it];
        if (a.length) [artists addObject:a];
    }
    self.seedItems = items;
    if (inTheirs.count) { // a playlist's own songs, and its artists, may well be in the list
        self.seedIds = [ids filteredSetUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", inTheirs]];
        NSMutableArray<YTMUTrack *> *others = [NSMutableArray array];
        for (YTMUPlaylistItem *it in items) {
            if (![inTheirs containsObject:it.track.videoId]) { [others addObject:it.track]; continue; }
            [artists removeObject:[self artistKeyOf:it] ?: @""];
        }
        self.seedRecordings = [YTMURecordings with:others];
    } else { self.seedIds = ids; self.seedRecordings = [YTMURecordings with:tracks]; }
    self.seedArtists = artists;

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
    NSMutableOrderedSet<NSString *> *genres = [NSMutableOrderedSet orderedSet];
    NSCountedSet<NSString *> *often = [NSCountedSet set];
    for (YTMUPlaylistItem *it in seeds) {
        e += YTMUEnergyOf(it.features); va += YTMUValenceOf(it.features);
        for (NSString *g in it.features.kinds) { [genres addObject:g]; [often addObject:g]; }
    }
    // Of many songs, what most of them are; of a few, all they are.
    if (seeds.count > 5) for (NSString *g in [NSArray arrayWithArray:genres.array]) if ([often countForObject:g] * 4 < seeds.count) [genres removeObject:g];
    if (genres.count > 4) [genres removeObjectsInRange:NSMakeRange(4, genres.count - 4)];
    YTMUVibeQuery *b = self.blended ?: [YTMUVibeQuery queryWithDictionary:@{}];
    if (q.energy < 0) b.energy = q.energy = e / seeds.count;
    if (q.valence < 0) b.valence = q.valence = va / seeds.count;
    if (!q.genres.count && genres.count) b.genres = q.genres = genres.array;
    self.blended = b;
    [self makeParts];
}

#pragma mark - Looking songs up

// Whether the request is about how songs sound (a mood, a genre, energy, their top songs, songs
// like ones named): then a new song joins only once the music model has heard it.
- (BOOL)soundMatters {
    YTMUVibeQuery *q = self.asked;
    return q.moods.count || q.genres.count || q.styles.count || q.excludeGenres.count || q.energy >= 0 || q.valence >= 0 || q.maxEnergy >= 0 || q.minValence >= 0 ||
           q.favorites || self.seedItems.count || [q.vocals isEqualToString:@"beat"] || [q.vocals isEqualToString:@"sung"];
}

- (BOOL)mustHearNewSongs {
    return Everywhere(self.asked) && [YTMUFeatureStore canListen] && [self soundMatters];
}

// A new song can join: when it has to be heard first, it has been.
- (BOOL)canJoin:(YTMUPlaylistItem *)it hear:(BOOL)hear {
    return !it.discovery || !hear || it.features.sound != nil;
}

// The lookups this request needs. Year, genres and the explicit flag always;
// the rest only when the request depends on them, since each costs time.
- (YTMULookup)lookupsNeeded {
    BOOL ai = [YTMUAIClient describesSongs];
    YTMULookup l = YTMULookupMetadata;
    for (YTMUListPart *part in self.parts) {
        YTMUVibeQuery *q = part.query;
        BOOL scene = NO;
        for (NSString *g in q.genres) scene = scene || YTMUSceneLanguages(g).count;
        for (NSString *t in q.excludeTerms) scene = scene || [t hasPrefix:@"about:"];
        if (q.languages.count || q.excludeLanguages.count || scene || YTMUIsClubMusic(q.genres) || q.themes.count || [q.vocals isEqualToString:@"instrumental"] ||
            (!ai && (q.valence >= 0 || q.minValence >= 0))) l |= YTMULookupLyrics;
        if (q.minTempo > 0 || q.maxTempo > 0 || (!ai && (q.energy >= 0 || q.maxEnergy >= 0))) l |= YTMULookupDetails;
        if ([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]) l |= YTMULookupGender;
        if ([YTMURules leanOnSinger:part.leaning]) l |= YTMULookupGender;
    }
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
    BOOL ai = [YTMUAIClient describesSongs];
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
    BOOL ai = [YTMUAIClient describesSongs];
    NSMutableOrderedSet<YTMUTrack *> *tracks = [NSMutableOrderedSet orderedSet], *hear = [NSMutableOrderedSet orderedSet];
    for (YTMUListPart *part in self.parts) {
        [self enter:part];
        NSUInteger count = part.songs, each = MAX((NSUInteger)1, self.parts.count);
        NSUInteger wantLibrary = MAX(60 / each, count * 4), wantNew = Everywhere(self.asked) ? MAX(30 / each, count * 2) : 0;
        NSUInteger library = 0, fresh = 0, seen = 0, heard = 0, limit = count * 8 + 80;
        // New songs that have to be heard first: the best placed, listened to before choosing (two
        // at a time, so only as many as can be heard in the time).
        BOOL mustHear = [self mustHearNewSongs];
        NSUInteger hearAtMost = mustHear ? MAX((NSUInteger)4, MIN(24 / each, MAX((NSUInteger)8, (NSUInteger)llround(count * [self newShare]) * 2))) : 0;
        for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitIfChecked]) {
            if (it.discovery && heard < hearAtMost && !it.features.soundDone) { [hear addObject:it.track]; heard++; continue; }
            if (seen++ >= limit) break;
            if (!Unchecked(it.features, needed, ai)) continue;
            if (it.discovery) { if (fresh >= wantNew) continue; fresh++; }
            else { if (library >= wantLibrary) continue; library++; }
            [tracks addObject:it.track];
        }
    }
    [tracks minusOrderedSet:hear];
    dispatch_group_t listening = dispatch_group_create();
    if (hear.count)
        dispatch_group_async(listening, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self lookUp:hear.array lookups:needed | YTMULookupSound seconds:seconds text:nil progress:nil from:0 to:0];
        });
    [self lookUp:tracks.array lookups:lookups seconds:seconds text:@"Looking up song details" progress:progress from:a to:b];
    if (hear.count && dispatch_group_wait(listening, DISPATCH_TIME_NOW) != 0) {
        if (progress) progress([NSString stringWithFormat:@"Listening to %lu new songs…", (unsigned long)hear.count], b);
        dispatch_group_wait(listening, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seconds + 2) * NSEC_PER_SEC)));
    }
    [self lookUpYears];
}

// Years asked for, and songs no store knew one for: YouTube Music shows it in what plays after a song.
- (void)lookUpYears {
    NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSet];
    NSUInteger each = MAX((NSUInteger)6, 24 / MAX((NSUInteger)1, self.parts.count));
    BOOL asked = NO;
    for (YTMUListPart *part in self.parts) {
        [self enter:part];
        if (!self.asked.yearFrom && !self.asked.yearTo) continue;
        if (!asked) { [self score]; asked = YES; }
        NSUInteger n = 0;
        for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitIfChecked]) {
            if (n >= each) break;
            NSString *vid = it.track.videoId;
            if (it.features.cameOut || it.features.aiYear > 0 || !vid.length || [self.yearsAsked containsObject:vid]) continue;
            [self.yearsAsked addObject:vid];
            [ids addObject:vid];
            n++;
        }
    }
    if (!ids.count || self.cancelled) return;
    for (id list in ParallelMap(ids.array, 6, 6, ^id(NSString *vid) { return [YTMUInnerTube upNextFor:vid error:nil]; }, nil))
        if ([list isKindOfClass:[NSArray class]]) for (YTMUTrack *t in list) if (t.year) [[self itemFor:t].features noteAlbumYear:t.year];
}

#pragma mark - YouTube Music searches

static NSString *Decade(YTMUVibeQuery *q) {
    if (q.yearFrom <= 0 || q.yearTo <= 0 || q.yearTo - q.yearFrom > 12) return nil;
    return [NSString stringWithFormat:@"%lds", (long)(q.yearFrom / 10 * 10)];
}

// The years to search for: a year ("2016"), or each decade of a longer or open time.
static NSArray<NSString *> *Eras(YTMUVibeQuery *q) {
    if (!q.yearFrom && !q.yearTo) return @[];
    NSInteger now = [[NSCalendar currentCalendar] component:NSCalendarUnitYear fromDate:[NSDate date]];
    NSInteger to = q.yearTo > 0 ? MIN(q.yearTo, now) : now, from = q.yearFrom > 0 ? q.yearFrom : MAX(1950, to - 29);
    NSMutableArray *eras = [NSMutableArray array];
    if (to - from <= 2) { for (NSInteger y = to; y >= from; y--) [eras addObject:[NSString stringWithFormat:@"%ld", (long)y]]; return eras; }
    for (NSInteger d = to / 10 * 10; d >= from / 10 * 10 && eras.count < 4; d -= 10) if (MIN(to, d + 9) - MAX(from, d) >= 2) [eras addObject:[NSString stringWithFormat:@"%lds", (long)d]];
    return eras;
}

static BOOL SoundsClassic(NSString *prompt) {
    NSString *p = prompt.lowercaseString ?: @"";
    for (NSString *w in @[@"classic", @"old", @"oldies", @"retro", @"golden", @"evergreen", @"throwback", @"nostalgi"])
        if ([p rangeOfString:[@"\\b" stringByAppendingString:w] options:NSRegularExpressionSearch].location != NSNotFound) return YES;
    return NO;
}

// Searches for the part at hand, not done yet: in the language asked for (which
// also shows which of their songs are in it), for the years, and with
// Everywhere, for all else it asks: artists, a genre, what songs are about, hits, remixes…
// `more` asks in other words, for when the first searches didn't find enough.
// Each entry: @[text, @(YTMUSearchKind), language code or @"", what finding a song says of it].
- (NSArray<NSArray *> *)searchPlan:(BOOL)more {
    YTMUVibeQuery *q = self.asked;
    BOOL everywhere = Everywhere(q);
    NSMutableArray<NSArray *> *plan = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSSet *done = everywhere ? self.searchedEverywhere : self.searched;
    if (self.part.kind < 0) everywhere = NO; // only songs of theirs: nothing new to look for
    // "My top songs" alone: nothing to search for; new songs come from what plays after them.
    if (q.favorites && !q.genres.count && !q.moods.count && !q.artists.count && !q.languages.count && !q.yearFrom && !q.yearTo) return plan;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    __block NSArray *tags = @[];
    void (^add)(NSString *, YTMUSearchKind, NSString *) = ^(NSString *text, YTMUSearchKind kind, NSString *lang) {
        NSString *t = [[[text componentsSeparatedByCharactersInSet:ws] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]]
                       componentsJoinedByString:@" "].lowercaseString;
        if (!t.length || [seen containsObject:t] || [done containsObject:t]) return;
        [seen addObject:t];
        [plan addObject:@[t, @(kind | (tags.count ? YTMUSearchFound : 0)), lang ?: @"", tags]];
    };
    NSString *decade = Decade(q), *genre = q.styles.firstObject ?: q.genres.firstObject, *mood = q.moods.firstObject, *version = q.versions.firstObject;
    NSString *lang = q.languages.firstObject ? [YTMUVibeInterpreter languageName:q.languages.firstObject] : nil, *code = lang ? q.languages.firstObject : nil;
    // What each name of a genre or style says of the songs its searches find: a style's are of its genre too.
    NSArray<NSString *> *(^tagsOf)(NSString *) = ^NSArray<NSString *> *(NSString *name) {
        if (![q.styles containsObject:name]) return @[[@"g:" stringByAppendingString:name]];
        return @[[@"s:" stringByAppendingString:name], [@"g:" stringByAppendingString:[YTMUVocabulary styleNamed:name].genre ?: name]];
    };
    NSMutableArray<NSString *> *kinds = [q.styles ?: @[] mutableCopy];
    for (NSString *g in q.genres) {
        BOOL narrower = NO;
        for (NSString *s in q.styles) narrower = narrower || [[YTMUVocabulary styleNamed:s].genre isEqualToString:g];
        if (!narrower) [kinds addObject:g];
    }
    NSArray *ofGenre = genre ? tagsOf(genre) : @[];
    NSArray<NSString *> *eras = Eras(q);
    BOOL classic = SoundsClassic(q.prompt);
    // What the songs are, in as few words as say it: "90s tamil", "jazz", "sad".
    NSString *core = [[@[eras.count == 1 ? eras[0] : @"", lang ?: @"", genre ?: @"", (genre || lang) && mood ? @"" : mood ?: @""]
                       filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
    YTMUSearchKind coreKind = YTMUSearchVibe | (lang ? YTMUSearchLanguage : 0) | (eras.count == 1 ? YTMUSearchEra : 0);

    if (everywhere) {
        for (NSString *a in [q.artists subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)(more ? 6 : 4), q.artists.count))]) {
            if (version) add([NSString stringWithFormat:@"%@ %@", a, version], YTMUSearchArtist, nil);
            if (mood) add([NSString stringWithFormat:@"%@ %@ songs", a, mood], YTMUSearchArtist, nil);
            if (decade) add([NSString stringWithFormat:@"%@ %@", a, decade], YTMUSearchArtist, nil);
            add(a, YTMUSearchArtist, nil);
            add([a stringByAppendingString:@" songs"], YTMUSearchArtist, nil);
            if (more || q.count > 15 || q.artists.count == 1) add([a stringByAppendingString:@" best songs"], YTMUSearchArtist, nil);
            if (more) { add([a stringByAppendingString:@" hits"], YTMUSearchArtist, nil); add([a stringByAppendingString:@" deep cuts"], YTMUSearchArtist, nil); }
        }
        // Only a certain kind of song will do: that first.
        if (version && !q.artists.count) {
            tags = ofGenre;
            add([NSString stringWithFormat:@"%@ %@", core.length ? core : @"popular songs", version], coreKind, code);
            if (more) add([NSString stringWithFormat:@"best %@ %@ versions", core, version], coreKind, code);
        }
        for (NSString *theme in [q.themes subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)3, q.themes.count))]) {
            BOOL titled = [theme hasPrefix:@"title:"];
            NSString *word = titled ? [theme substringFromIndex:6] : theme;
            tags = titled ? @[] : @[[@"t:" stringByAppendingString:theme]];
            YTMUSearchKind kind = YTMUSearchVibe | (lang ? YTMUSearchLanguage : 0);
            add(titled ? word : [NSString stringWithFormat:@"%@ songs about %@", lang ?: genre ?: @"", word], kind, code);
            if (!titled) add([NSString stringWithFormat:@"best songs about %@", word], YTMUSearchVibe, nil);
            if (!titled && more) add([word stringByAppendingString:@" playlist"], YTMUSearchVibe, nil);
            if (titled) { tags = @[]; add([NSString stringWithFormat:@"%@ %@ song", lang ?: genre ?: @"", word], kind, code); }
            if (more) { tags = @[]; add([word stringByAppendingString:@" songs"], YTMUSearchVibe, nil); add([@"the " stringByAppendingString:word], YTMUSearchVibe, nil); }
        }
        tags = ofGenre;
        if (q.popularity.length) {
            BOOL hits = [q.popularity isEqualToString:@"hits"];
            add([NSString stringWithFormat:hits ? @"top %@ hits" : @"underrated %@ songs", core], coreKind, code);
            if (more) add([NSString stringWithFormat:hits ? @"most popular %@ songs" : @"%@ hidden gems", core], coreKind, code);
        }
        BOOL woman = [q.vocals isEqualToString:@"female"];
        if (woman || [q.vocals isEqualToString:@"male"]) add([NSString stringWithFormat:@"%@ songs by %@ singers", core, woman ? @"female" : @"male"], coreKind, code);
        if ([q.vocals isEqualToString:@"instrumental"]) {
            tags = [ofGenre arrayByAddingObject:@"v:instrumental"];
            add([NSString stringWithFormat:@"%@ instrumental", core], coreKind, code);
            if (more) add([NSString stringWithFormat:@"instrumental %@ music without vocals", core], coreKind, code);
        }
        if ([q.vocals isEqualToString:@"beat"]) {
            tags = ofGenre;
            add([NSString stringWithFormat:@"%@ extended mix", core], coreKind, code);
            if (more) add([NSString stringWithFormat:@"%@ dj remix", core], coreKind, code);
        }
        tags = @[];
    }
    for (NSString *l in [q.languages subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)(more ? 4 : 3), q.languages.count))]) {
        NSString *name = [YTMUVibeInterpreter languageName:l];
        if (!name) continue;
        // "Korean but no k-pop": searches for the language alone mostly find what's left out.
        BOOL sceneOut = NO;
        for (NSString *g in q.excludeGenres) sceneOut = sceneOut || [YTMUSceneLanguages(g) containsObject:l];
        if (sceneOut && !genre && everywhere)
            for (NSString *g in more ? @[@"folk", @"hip hop", @"jazz", @"punk"] : @[@"indie", @"rock", @"r&b", @"rap"])
                if (![q.excludeGenres containsObject:g]) add([NSString stringWithFormat:@"%@ %@ songs", name, g], YTMUSearchLanguage, l);
        for (NSString *era in eras) add([NSString stringWithFormat:@"%@ songs %@", name, era], YTMUSearchLanguage | YTMUSearchEra, l);
        if (classic) add([NSString stringWithFormat:@"classic %@ songs", name], YTMUSearchLanguage, l);
        if (genre) { tags = ofGenre; add([NSString stringWithFormat:@"%@ %@ songs", name, genre], YTMUSearchLanguage, l); tags = @[]; }
        if (mood) add([NSString stringWithFormat:@"%@ %@ songs", mood, name], YTMUSearchLanguage, l);
        add([NSString stringWithFormat:@"%@ songs", name], YTMUSearchLanguage, l);
        if (everywhere) add([NSString stringWithFormat:@"best %@ songs", name], YTMUSearchLanguage, l);
        if (more && everywhere) {
            add([NSString stringWithFormat:@"new %@ songs", name], YTMUSearchLanguage, l);
            add([NSString stringWithFormat:@"%@ hits", name], YTMUSearchLanguage, l);
        }
    }
    for (NSString *era in eras) {
        if (genre) { tags = ofGenre; add([NSString stringWithFormat:@"%@ %@ songs", era, genre], YTMUSearchEra, nil); tags = @[]; }
        add([NSString stringWithFormat:@"%@ hits", era], YTMUSearchEra, nil);
        if (everywhere && classic) add([NSString stringWithFormat:@"%@ classics", era], YTMUSearchEra, nil);
        if (more && everywhere) add([NSString stringWithFormat:@"best songs of %@%@", era.length == 5 ? @"the " : @"", era], YTMUSearchEra, nil);
    }
    if (everywhere && !q.artists.count) {
        NSString *vibe = self.parts.count > 1 ? core : q.vibeText ?: @"";
        // The first genre asked for, or every one of them.
        for (NSString *g in [kinds subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)4, kinds.count))]) {
            tags = tagsOf(g);
            if (mood) add([NSString stringWithFormat:@"%@ %@ songs", mood, g], YTMUSearchVibe, nil);
            if (!lang || more) add([NSString stringWithFormat:@"%@ songs", g], YTMUSearchVibe, nil);
            if (more) { add([@"best " stringByAppendingString:g], YTMUSearchVibe, nil); add([NSString stringWithFormat:@"%@ playlist", g], YTMUSearchVibe, nil); add([@"new " stringByAppendingString:g], YTMUSearchVibe, nil); }
        }
        tags = @[];
        if (vibe.length) add([vibe componentsSeparatedByString:@" "].count >= 2 ? vibe : [vibe stringByAppendingString:@" songs"], YTMUSearchVibe, nil);
        for (NSString *m in [q.moods subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)(more ? 3 : 1), q.moods.count))]) if (!genre) add([m stringByAppendingString:@" songs"], YTMUSearchVibe, nil);
        if (more && core.length) { add([core stringByAppendingString:@" music"], coreKind, code); add([core stringByAppendingString:@" mix"], coreKind, code); }
    }
    NSUInteger most = MAX((NSUInteger)4, (more ? 8 : 10) / self.parts.count + (self.parts.count > 1 ? 2 : 0));
    return plan.count > most ? [plan subarrayWithRange:NSMakeRange(0, most)] : plan;
}

// Their own songs that fit the part at hand but for it being for new ones: what plays after those
// is new and like it.
- (NSArray<YTMUPlaylistItem *> *)ownLikeThePart {
    NSInteger kind = self.part.kind;
    self.part.kind = 0;
    NSMutableDictionary<NSNumber *, NSNumber *> *scores = [NSMutableDictionary dictionary];
    NSMutableArray<YTMUPlaylistItem *> *own = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.candidates) {
        if (it.discovery) continue;
        YTMUFit fit = [self fitOf:it];
        if (fit > YTMUFitClose) continue;
        [own addObject:it];
        scores[@(it.place)] = @([self personalScore:it] + YTMUFeelingCloseness(it.features, self.asked) - (fit == YTMUFitClose ? 10 : 0));
    }
    self.part.kind = kind;
    [self enter:self.part];
    return [own sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *x, YTMUPlaylistItem *y) { return [scores[@(y.place)] compare:scores[@(x.place)]]; }];
}

// Runs the searches (and with Everywhere, radio of the best matches) at the
// same time. With Everywhere the songs found join the candidates; either way
// their own songs that come up are marked (in that language, from those years).
- (void)runSearches:(YTMUProgress)progress from:(double)a to:(double)b {
    [self runSearches:progress from:a to:b parts:self.parts more:NO];
}

- (void)runSearches:(YTMUProgress)progress from:(double)a to:(double)b parts:(NSArray<YTMUListPart *> *)parts more:(BOOL)more {
    BOOL everywhere = Everywhere(self.query);
    NSMutableArray<NSArray *> *jobs = [NSMutableArray array], *radios = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *planned = [NSMutableDictionary dictionary];
    for (YTMUListPart *part in parts) {
        [self enter:part];
        for (NSArray *job in [self searchPlan:more]) {
            NSNumber *at = planned[job[0]];
            if (!at) { planned[job[0]] = @(jobs.count); [jobs addObject:job]; }
        }
        // Everywhere: also what YouTube Music plays after the best matches, one per artist.
        if (!everywhere || self.wanted.count || part.kind < 0) continue;
        NSMutableSet *artists = [NSMutableSet set];
        NSUInteger most = parts.count > 2 ? 2 : self.asked.favorites || more ? 5 : 3; // their favourites: from more of them
        // The ones known to fit first, then those little is known of.
        NSArray<YTMUPlaylistItem *> *from = nil;
        if (part.kind > 0) from = [self ownLikeThePart];
        else {
            NSArray *sure = [self rankedUpTo:YTMUFitUnchecked];
            NSMutableArray *rest = [[self rankedUpTo:YTMUFitClose] mutableCopy];
            [rest removeObjectsInArray:sure];
            from = [sure arrayByAddingObjectsFromArray:rest];
        }
        for (YTMUPlaylistItem *it in from) {
            if (artists.count >= most) break;
            if ((it.discovery && !more) || !it.track.videoId.length || [self.radioFetched containsObject:it.track.videoId]) continue;
            NSString *artist = [self artistKeyOf:it] ?: @"";
            if ([artists containsObject:artist]) continue;
            [artists addObject:artist];
            [self.radioFetched addObject:it.track.videoId];
            [radios addObject:@[it.track.videoId, @(YTMUSearchRadio), @"", @[]]];
        }
    }
    NSUInteger searches = jobs.count;
    [jobs addObjectsFromArray:radios];
    // Everywhere: also YouTube Music's own picks for them, once (they can't match artists asked for).
    if (everywhere && !self.query.artists.count && !self.picksFetched) [jobs addObject:@[@"", @(YTMUSearchPicks), @"", @[]]];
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
                                       : [YTMUInnerTube searchSongs:job[0] limit:more ? 60 : 25 error:nil];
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
            [it.features noteAlbumYear:t.year];
            if (kind == YTMUSearchRadio) { if (![voted containsObject:it]) { [voted addObject:it]; it.radioVotes++; } continue; }
            if (kind == YTMUSearchPicks) { if (t.pickRank && (!it.pickRank || t.pickRank < it.pickRank)) it.pickRank = t.pickRank; continue; }
            if ((kind & YTMUSearchLanguage) && lang.length) { it.searchLanguage = lang; if (rank <= 25) it.searchedHigh = YES; }
            if (kind & YTMUSearchEra) it.fromEraSearch = YES;
            if (rank <= 20) [it.foundFor addObjectsFromArray:jobs[j][3]];
            if (!it.searchRank || rank < it.searchRank) it.searchRank = rank;
        }
    }
}

#pragma mark - What fits

- (YTMUFitting *)whatFits:(YTMUVibeQuery *)query {
    YTMUPlaylistEngine *c = [self other];
    @synchronized(c) {
        c.atOnce = c.nowCounts = NO;
        return [c countFor:query];
    }
}

// Another engine for the same songs, so what's counted or played at once leaves the list as it is.
- (YTMUPlaylistEngine *)other {
    YTMUPlaylistEngine *c;
    @synchronized(self) {
        if (!self.counter) {
            c = [[YTMUPlaylistEngine alloc] initWithLibrary:@[]];
            c.library = self.library; c.theirRecordings = self.theirRecordings;
            c.artistListens = self.artistListens; c.taste = self.taste; c.rules = self.rules;
            self.counter = c;
        }
        c = self.counter;
    }
    @synchronized(c) {
        c.playlistLabels = self.playlistLabels;
        c.givenBefore = self.givenBefore;
        c.only = self.only;
    }
    return c;
}

// Its candidates stay from one request to the next, so only the first one reads all of the songs.
- (YTMUFitting *)countFor:(YTMUVibeQuery *)query {
    self.preparedSeeds = nil; self.blended = nil;
    NSMutableSet *named = [NSMutableSet set];
    YTMURecordings *copies = [YTMURecordings new];
    for (NSString *seed in query.seeds) {
        YTMUTrack *t = [self songsOfPlaylist:seed].count ? nil : [self seedInLibrary:seed]; // "like X" means other songs than X
        if (!t.videoId.length) continue;
        [named addObject:t.videoId];
        [copies add:[YTMURecording of:t] as:t];
    }
    self.seedIds = named; self.seedRecordings = copies;
    [self setQueryAndVector:query];
    [self addLibraryPool:nil from:0 to:0];
    [self score];

    NSUInteger n = self.candidates.count, most = NSUIntegerMax;
    double *best = calloc(n ? n : 1, sizeof(double));
    BOOL *open = calloc(n ? n : 1, sizeof(BOOL));
    for (NSUInteger i = 0; i < n; i++) best[i] = kRejected;
    YTMULookup lookups = [self lookupsNeeded] | ([YTMUFeatureStore canListen] ? YTMULookupSound : 0);
    NSInteger limit = [self artistLimit];
    for (YTMUListPart *part in self.parts) {
        const YTMUResult *r = part.results.bytes;
        NSMutableArray<NSNumber *> *mine = [NSMutableArray array];
        for (NSUInteger i = 0; i < n; i++) {
            if (r[i].fit == YTMUFitYes) { best[i] = MAX(best[i], r[i].score); [mine addObject:@(i)]; }
            else if ((r[i].fit == YTMUFitUnchecked || r[i].fit == YTMUFitIfChecked) && Unchecked(self.candidates[i].features, lookups, NO)) open[i] = YES;
        }
        if (part.kind > 0) continue; // new songs: only a search can say
        most = MIN(most, (NSUInteger)(([self within:limit of:mine].count + 0.499) / MAX(0.001, part.size))); // its share, rounded
    }
    NSMutableArray<NSNumber *> *sure = [NSMutableArray array];
    NSMutableArray<YTMUTrack *> *unheard = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        if (best[i] > kRejected) [sure addObject:@(i)];
        else if (open[i]) [unheard addObject:self.candidates[i].track];
    }
    [sure sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        double x = best[a.unsignedIntegerValue], y = best[b.unsignedIntegerValue];
        return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : [a compare:b];
    }];
    YTMUFitting *f = [YTMUFitting new];
    NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
    for (NSNumber *i in [self within:limit of:sure]) {
        [songs addObject:self.candidates[i.unsignedIntegerValue].track];
        f.seconds += [self secondsOf:self.candidates[i.unsignedIntegerValue]];
    }
    free(best); free(open);
    f.sure = songs; f.unheard = unheard; f.counted = !query.seeds.count;
    f.most = self.parts.count > 1 && most != NSUIntegerMax ? most : songs.count;
    return f;
}

- (NSArray<YTMUTrack *> *)quick:(YTMUVibeQuery *)query count:(NSUInteger)count {
    return [self quick:query count:count now:NO];
}

- (NSArray<YTMUTrack *> *)somethingNow:(NSUInteger)count {
    return [self quick:[YTMUVibeQuery defaultQuery] count:count now:YES];
}

- (NSArray<YTMUTrack *> *)quick:(YTMUVibeQuery *)query count:(NSUInteger)count now:(BOOL)now {
    if (!count || !self.library.count) return @[];
    YTMUVibeQuery *q = [query copy];
    q.sources = YTMULibrarySourceBoth; q.discovery = 0; q.newAsked = NO;
    q.minutes = 0; q.everything = NO; q.count = MIN(count, YTMUMostSongs);
    YTMUPlaylistEngine *c = [self other];
    @synchronized(c) {
        c.atOnce = YES; c.nowCounts = now;
        // A few of those they loved and haven't heard for a while belong among what they play now.
        NSArray<YTMUTrack *> *lost = @[];
        if (now && q.count >= 6) {
            YTMUVibeQuery *old = [q copy];
            old.forgotten = YES; old.count = q.count / 6;
            if ([c countFor:old].sure.count) lost = [[c pickKeeping:@[]] valueForKey:@"track"];
        }
        YTMUFitting *f = [c countFor:q];
        if (!f.sure.count || !f.most) return @[];
        // Halves stay halves: with 12 songs for one of them there are 12 of the other.
        if (c.parts.count > 1 && f.most < q.count) { q.count = f.most; [c setQueryAndVector:q]; [c score]; }
        NSArray<YTMUPlaylistItem *> *chosen = [c pickKeeping:@[]];
        if (lost.count) {
            NSMutableArray<YTMUPlaylistItem *> *in = [NSMutableArray array], *rest = [NSMutableArray array];
            for (YTMUTrack *t in lost) { YTMUPlaylistItem *it = [c itemFor:t]; if (it && it.fit == YTMUFitYes) [in addObject:it]; }
            for (YTMUPlaylistItem *it in [chosen sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *x, YTMUPlaylistItem *y) {
                return x.score > y.score ? NSOrderedAscending : x.score < y.score ? NSOrderedDescending : NSOrderedSame;
            }]) if (![in containsObject:it]) [rest addObject:it];
            NSUInteger room = q.count - MIN(q.count, in.count);
            chosen = [in arrayByAddingObjectsFromArray:[rest subarrayWithRange:NSMakeRange(0, MIN(room, rest.count))]];
        }
        return [[c ordered:chosen keeping:@[]] valueForKey:@"track"];
    }
}

- (NSArray<YTMUTrack *> *)quickOrder:(NSArray<YTMUTrack *> *)songs {
    if (!songs.count) return @[];
    YTMUPlaylistEngine *c = [[YTMUPlaylistEngine alloc] initWithLibrary:self.library ?: @[]];
    c.givenBefore = self.givenBefore;
    [c beginWith:[YTMUVibeQuery defaultQuery]];
    [c addTracks:songs discovery:NO];
    [c score];
    NSMutableArray<YTMUPlaylistItem *> *in = [NSMutableArray array];
    for (YTMUTrack *t in songs) { YTMUPlaylistItem *it = [c itemFor:t]; if (it && it.fit != YTMUFitNo && ![in containsObject:it]) [in addObject:it]; }
    return [[c arranged:[c opening:in keeping:in]] valueForKey:@"track"]; // all of them, and no others
}

// The first of these candidates, as many by one artist as they allow.
- (NSArray<NSNumber *> *)within:(NSInteger)limit of:(NSArray<NSNumber *> *)places {
    if (limit <= 0) return places;
    NSCountedSet *by = [NSCountedSet set];
    NSMutableArray *out = [NSMutableArray array];
    for (NSNumber *i in places) {
        NSString *a = [self artistKeyOf:self.candidates[i.unsignedIntegerValue]];
        if (a.length && [by countForObject:a] >= (NSUInteger)limit) continue;
        if (a.length) [by addObject:a];
        [out addObject:i];
    }
    return out;
}

#pragma mark - Building

// Nothing left of the last playlist.
- (void)beginWith:(YTMUVibeQuery *)query {
    self.sparing = NO;
    self.shortfallNote = nil;
    self.naming = nil; self.aiName = nil; self.namingQuery = nil;
    [self.candidates removeAllObjects];
    [self.byId removeAllObjects];
    self.byRecording = [YTMURecordings new];
    [self.searched removeAllObjects];
    [self.searchedEverywhere removeAllObjects];
    [self.radioFetched removeAllObjects];
    [self.yearsAsked removeAllObjects];
    self.picksFetched = NO;
    [self.past removeAllObjects]; [self.future removeAllObjects];
    self.arrived = @"First version"; self.arrivedAt = [NSDate date];
    self.unlike = @[]; self.even = NO;
    [self.searchArtistVotes removeAllObjects];
    self.preparedSeeds = nil;
    [self setQueryAndVector:query];
}

// These, each as the copy they picked for playlists where they did.
- (NSArray<YTMUTrack *> *)picked:(NSArray<YTMUTrack *> *)songs {
    NSMutableDictionary<NSString *, YTMUTrack *> *picked = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in self.library)
        if (t.otherCopies.count && [[YTMUFeatureStore shared] isPicked:t]) for (NSString *vid in t.otherCopies) picked[vid] = t;
    if (!picked.count) return songs;
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
    for (YTMUTrack *t in songs) [out addObject:picked[t.videoId ?: @""] ?: t];
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)listOf:(NSArray<YTMUTrack *> *)songs for:(YTMUVibeQuery *)query progress:(YTMUProgress)progress {
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    NSArray *out = [self list:[self picked:songs] for:query act:YTMUFromOrder theirs:NO progress:progress];
    [library endForegroundWork];
    return out;
}

// The list that's playing: in the order it plays in.
- (NSArray<YTMUPlaylistItem *> *)as:(NSArray<YTMUTrack *> *)songs for:(YTMUVibeQuery *)query progress:(YTMUProgress)progress {
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    NSArray *out = [self list:songs for:query act:YTMUFromOpen theirs:NO progress:progress];
    [library endForegroundWork];
    return out;
}

// `theirs`: a playlist of their own, so all of it is in, whatever they never want in new ones.
- (NSArray<YTMUPlaylistItem *> *)list:(NSArray<YTMUTrack *> *)songs for:(YTMUVibeQuery *)query act:(YTMUFromAct)act theirs:(BOOL)theirs progress:(YTMUProgress)progress {
    [self beginWith:query];
    [self addTracks:songs discovery:NO]; // first, so the list has these copies
    NSMutableArray<YTMUPlaylistItem *> *chosen = [NSMutableArray array];
    for (YTMUTrack *t in songs) {
        YTMUPlaylistItem *it = [self itemFor:t];
        if (it && ![chosen containsObject:it]) [chosen addObject:it];
    }
    if (theirs) { for (YTMUPlaylistItem *it in chosen) it.wish = @{}; [self tell:chosen]; }
    [self prepareSeeds:progress at:0.03];
    if (self.cancelled) return @[];
    [self addLibraryPool:progress from:0.06 to:0.3];
    [self score];
    if (!theirs) for (NSUInteger i = chosen.count; i-- > 0;) if (chosen[i].fit == YTMUFitNo) [chosen removeObjectAtIndex:i]; // never to be played
    for (YTMUPlaylistItem *it in chosen) { it.wish = @{}; it.opened = YES; } // they asked for these
    if (!theirs) [self tell:chosen];
    [self lookUp:[chosen valueForKey:@"track"] lookups:[self lookupsNeeded] seconds:6 text:@"Getting to know the songs" progress:progress from:0.3 to:act == YTMUFromGrow ? 0.4 : 0.8];
    if (act == YTMUFromOrder) [self measureSpeeds:chosen seconds:8 progress:progress from:0.8 to:0.97];
    [self score];
    if (self.cancelled) return @[];
    if (act != YTMUFromOrder) return chosen;
    if (progress) progress(@"Putting them in order…", 0.97);
    return [self ordered:chosen keeping:chosen];
}

// What most of these songs have in common that a new one has to have too: the language they're in, and
// their years when they're all from about the same time.
- (YTMUVibeQuery *)query:(YTMUVibeQuery *)query like:(NSArray<YTMUTrack *> *)songs {
    NSCountedSet<NSString *> *languages = [NSCountedSet set];
    NSMutableArray<NSNumber *> *years = [NSMutableArray array];
    NSUInteger known = 0;
    for (YTMUSongFeatures *f in [[YTMUFeatureStore shared] baseFeaturesFor:songs]) {
        NSString *l = YTMUSongLanguage(f, [NSString stringWithFormat:@"%@ %@", f.title ?: @"", f.artist ?: @""], nil, nil);
        if (l.length && ![l isEqualToString:@"none"]) { [languages addObject:l]; known++; }
        if (f.firstYear > 0) [years addObject:@(f.firstYear)];
    }
    YTMUVibeQuery *q = [query copy];
    if (known >= 5 && known * 2 >= songs.count) {
        NSArray<NSString *> *most = [languages.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            NSUInteger x = [languages countForObject:a], y = [languages countForObject:b];
            return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : [a compare:b];
        }];
        // Two languages or three, each a good part of it: about as much of each again.
        NSMutableArray *in = [NSMutableArray array];
        NSUInteger covered = 0;
        for (NSString *l in most) if ([languages countForObject:l] * 5 >= known) { [in addObject:l]; covered += [languages countForObject:l]; }
        if (covered * 5 >= known * 4) {
            q.languages = in;
            NSMutableArray *shares = [NSMutableArray array];
            if (in.count > 1) for (NSString *l in in) [shares addObject:@{@"share": @([languages countForObject:l] / (double)covered), @"languages": @[l], @"text": [YTMUVibeInterpreter languageName:l] ?: l}];
            q.shares = shares;
        }
    }
    [years sortUsingSelector:@selector(compare:)];
    if (years.count >= 8 && years.count * 2 >= songs.count) {
        NSUInteger cut = years.count / 12;
        NSInteger from = years[cut].integerValue, to = years[years.count - 1 - cut].integerValue;
        NSInteger around = MAX((NSInteger)2, (11 - (to - from)) / 2); // from about then, not only from those very years
        if (to - from <= 12) { q.yearFrom = from - around; q.yearTo = to + around; }
    }
    return q;
}

- (NSArray<YTMUPlaylistItem *> *)make:(YTMUStart *)start for:(YTMUVibeQuery *)query progress:(YTMUProgress)progress {
    self.basisName = start.playlist ?: start.basis ?: (start.likeThem ? start.name : nil); self.basis = self.basisName ? start.songs ?: start.without : nil;
    self.basisRecordings = nil;
    BOOL again = start.kind == YTMUStartAgain, another = start.kind == YTMUStartAnother;
    self.only = start.among;
    if (!start.playlist && !again && !another) {
        if (start.songs) return start.inOrder ? [self as:start.songs for:query progress:progress] : [self listOf:start.songs for:query progress:progress];
        self.surely = start.sure;
        NSArray *made = [self buildFor:query progress:progress];
        self.surely = NO; // what's changed in it afterwards may come close
        return made;
    }
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    NSArray<YTMUPlaylistItem *> *out = nil;
    if (another) {
        out = [self none:start.without for:query like:start.likeThem progress:progress];
    } else if (again) {
        out = [self list:start.songs for:query act:YTMUFromOpen theirs:YES progress:progress];
        for (YTMUPlaylistItem *it in out) it.held = [start.list.kept containsObject:it.track.videoId ?: @""];
    } else if (start.act == YTMUFromTwin) {
        out = [self none:start.songs for:query like:YES progress:progress];
    } else {
        out = [self list:start.songs for:query act:start.act theirs:YES progress:progress];
        if (start.act == YTMUFromGrow && out.count) out = [self grow:out by:start.more like:start.songs progress:progress];
    }
    if (self.cancelled) out = @[];
    [library endForegroundWork];
    [self tell:out];
    return out;
}

// A playlist without any of these songs; `like`: what they have in common, the new ones have too.
- (NSArray<YTMUPlaylistItem *> *)none:(NSArray<YTMUTrack *> *)songs for:(YTMUVibeQuery *)query like:(BOOL)like progress:(YTMUProgress)progress {
    if (like) {
        if (progress) progress([NSString stringWithFormat:@"Getting to know “%@”…", self.basisName ?: @"these songs"], 0.01);
        [self lookUp:songs lookups:YTMULookupMetadata | YTMULookupLyrics seconds:6 text:nil progress:nil from:0 to:0];
        query = [self query:query like:songs];
    }
    self.basisRecordings = [YTMURecordings with:songs];
    return [self buildFor:query progress:progress];
}

// More songs like the ones in it, each where it mixes best. The ones there stay in their order.
- (NSArray<YTMUPlaylistItem *> *)grow:(NSArray<YTMUPlaylistItem *> *)items by:(NSUInteger)n like:(NSArray<YTMUTrack *> *)songs progress:(YTMUProgress)progress {
    [self setQueryAndVector:[self query:self.query like:songs]];
    [self score];
    YTMUProgress within = ^(NSString *text, double f) { if (progress) progress(text, 0.4 + 0.45 * f); };
    NSArray<YTMUPlaylistItem *> *fresh = [self fitting:n for:items progress:within];
    if (self.cancelled) return @[];
    [self measureSpeeds:[items arrayByAddingObjectsFromArray:fresh] seconds:8 progress:progress from:0.85 to:0.97];
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    for (YTMUPlaylistItem *it in fresh) {
        [list insertObject:it atIndex:[self placeFor:it in:list]];
        [self tell:list];
    }
    [self lengthOf:list];
    self.touched = fresh;
    if (fresh.count < n) self.shortfallNote = fresh.count ? [NSString stringWithFormat:@"Found %@ that fit, not %lu.", fresh.count == 1 ? @"1 more song" : [NSString stringWithFormat:@"%lu more songs", (unsigned long)fresh.count], (unsigned long)n]
                                                          : @"Found no other songs that fit this playlist.";
    return list;
}

// For someone watching it being made.
- (void)tell:(NSArray<YTMUPlaylistItem *> *)songs {
    if (self.soFar && !self.cancelled && songs.count) self.soFar(songs);
}

// The ones it would pick by now, but for those that may still turn out not to fit.
- (void)tellPicks:(NSArray<YTMUPlaylistItem *> *)picks {
    if (!self.soFar) return;
    NSMutableArray *sure = [NSMutableArray array];
    for (YTMUPlaylistItem *it in picks ?: [self pickKeeping:@[]]) if (it.fit <= YTMUFitUnchecked && !Doubtful(it.off)) [sure addObject:it];
    [self tell:sure];
}

- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query progress:(YTMUProgress)progress {
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork]; // the background lookups wait, so this playlist's songs go first
    [self beginWith:query];
    self.sparing = YES;

    [self prepareSeeds:progress at:0.02];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self addLibraryPool:progress from:0.06 to:0.16];
    [self score];
    [self tellPicks:nil];
    [self runSearches:progress from:0.16 to:0.32];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self score];
    [self tellPicks:nil];
    if (!self.title.length) [self startNaming];
    [self lookUpLikely:progress from:0.32 to:0.84 seconds:16];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    [self score];

    NSArray<YTMUPlaylistItem *> *chosen = [self pickKeeping:@[]];
    [self tellPicks:chosen];
    // Too few that surely fit: look further, twice at most. Other searches and what plays after the
    // ones that do fit; without Everywhere, more of their own songs are looked up.
    for (int round = 0; round < 2 && !self.cancelled; round++) {
        NSArray<YTMUListPart *> *lacking = [self partsLacking:chosen];
        if (!lacking.count) break;
        NSUInteger before = self.candidates.count;
        double at = 0.84 + 0.04 * round;
        if (Everywhere(self.query)) {
            [self runSearches:progress from:at to:at + 0.01 parts:lacking more:YES];
            [self score];
        }
        if (self.candidates.count == before && round) break;
        [self lookUpLikely:progress from:at + 0.01 to:at + 0.035 seconds:7];
        [self score];
        chosen = [self pickKeeping:@[]];
        [self tellPicks:chosen];
    }
    self.sparing = NO;
    if (chosen.count < [self wantedSongs]) chosen = [self pickKeeping:@[]];
    chosen = [self checkPicks:chosen progress:progress from:0.92 to:0.945];
    [self measureSpeeds:chosen seconds:8 progress:progress from:0.945 to:0.97];
    if (self.cancelled) { [library endForegroundWork]; return @[]; }
    if (progress) progress(@"Putting them in order…", 0.97);
    NSArray *out = [self ordered:chosen keeping:@[]];
    self.shortfallNote = [self noteFor:out];
    [self countThose:out];
    [self tell:out];
    [library endForegroundWork];
    return out;
}

// "All of them" is as many as there are.
- (void)countThose:(NSArray<YTMUPlaylistItem *> *)list {
    if (!AllThatFit(self.query) || !list.count) return;
    self.query.count = list.count;
}

// The last check. Every song picked is looked up, and heard when the request is about how it sounds;
// so are the next in line, since some picks turn out not to fit. Then it chooses again, until nothing
// picked is unknown or the time is up. A song is tried once: with no answer now there's none later.
- (NSArray<YTMUPlaylistItem *> *)checkPicks:(NSArray<YTMUPlaylistItem *> *)chosen progress:(YTMUProgress)progress from:(double)a to:(double)b {
    YTMULookup lookups = [self lookupsNeeded];
    BOOL ai = [YTMUAIClient describesSongs], canListen = [YTMUFeatureStore canListen];
    NSMutableSet<NSString *> *tried = [NSMutableSet set];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:20];
    const int rounds = 8;
    for (int round = 0; round < rounds && !self.cancelled && [end timeIntervalSinceNow] > 1; round++) {
        NSMutableOrderedSet<YTMUTrack *> *look = [NSMutableOrderedSet orderedSet], *hear = [NSMutableOrderedSet orderedSet];
        NSUInteger unknown = 0;
        for (YTMUListPart *part in self.parts) {
            [self enter:part];
            BOOL sound = canListen && [self soundMatters];
            BOOL (^add)(YTMUPlaylistItem *) = ^BOOL(YTMUPlaylistItem *it) {
                if ([tried containsObject:it.track.videoId ?: @""]) return NO;
                BOOL listen = sound && !it.features.soundDone && !it.features.aiKnown;
                if (!listen && !Unchecked(it.features, lookups, ai)) return NO;
                [listen ? hear : look addObject:it.track];
                return YES;
            };
            NSUInteger mine = 0, next = 0;
            NSMutableSet<YTMUPlaylistItem *> *in = [NSMutableSet set];
            for (YTMUPlaylistItem *it in chosen) if (it.part == part.number) { [in addObject:it]; if (add(it)) mine++; }
            unknown += mine;
            if (!mine) continue;
            for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitIfChecked]) {
                if (next >= MAX((NSUInteger)12, 2 * mine)) break;
                if (![in containsObject:it] && add(it)) next++;
            }
        }
        if (!unknown) break;
        for (YTMUTrack *t in look) [tried addObject:t.videoId ?: @""];
        for (YTMUTrack *t in hear) [tried addObject:t.videoId ?: @""];
        double from = a + (b - a) * round / rounds, to = a + (b - a) * (round + 1) / rounds;
        NSTimeInterval seconds = MIN(6, [end timeIntervalSinceNow]);
        dispatch_group_t listening = dispatch_group_create();
        if (hear.count && look.count) dispatch_group_async(listening, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self lookUp:hear.array lookups:lookups | YTMULookupSound seconds:seconds text:nil progress:nil from:0 to:0];
        });
        else if (hear.count) [self lookUp:hear.array lookups:lookups | YTMULookupSound seconds:seconds text:@"Listening to the picks" progress:progress from:from to:to];
        [self lookUp:look.array lookups:lookups seconds:seconds text:@"Checking the picks" progress:progress from:from to:to];
        dispatch_group_wait(listening, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seconds + 1) * NSEC_PER_SEC)));
        [self score];
        chosen = [self pickKeeping:@[]];
        [self tellPicks:chosen];
    }
    [self enter:self.parts[0]];
    return chosen;
}

#pragma mark - Picking

// The most by one artist, as asked or as they always want it; 0 when neither says.
- (NSInteger)artistLimit { return self.query.perArtist ?: self.ruled.perArtist; }

// Songs by one artist in the list, unless more are needed to fill it.
- (NSUInteger)mostPerArtist:(NSUInteger)count {
    if ([self artistLimit] > 0) return (NSUInteger)[self artistLimit];
    return self.wanted.count || AllThatFit(self.query) ? count : MAX((NSUInteger)2, count / 8);
}

// "Less" of an artist is one song at most, while there are others; "more" is half as many again.
- (NSUInteger)most:(NSUInteger)most by:(NSString *)artist {
    if (!artist.length || self.wanted.count || [self artistLimit] > 0) return most;
    if ([self.little containsObject:artist]) return MIN((NSUInteger)1, most);
    return [self.lots containsObject:artist] && most < NSUIntegerMax / 2 ? most + MAX((NSUInteger)1, most / 2) : most;
}

// May not be what was asked for: "~" says it may not be the genre, language or years; "?" says nothing
// could tell who sings, or whether it's clean. Not knowing the mood for sure is no reason to leave a song out.
static BOOL Doubtful(NSString *off) {
    return [off hasPrefix:@"~"] || ([off hasPrefix:@"?"] && ![off hasPrefix:@"?in the mood"]);
}

// The parts without enough songs that surely fit.
- (NSArray<YTMUListPart *> *)partsLacking:(NSArray<YTMUPlaylistItem *> *)chosen {
    NSMutableArray *lacking = [NSMutableArray array];
    for (YTMUListPart *part in self.parts) {
        NSUInteger good = 0;
        for (YTMUPlaylistItem *it in chosen) if (it.part == part.number && it.fit <= YTMUFitUnchecked && !Doubtful(it.off)) good++;
        if (good < part.songs) [lacking addObject:part];
    }
    return lacking;
}

- (BOOL)pick:(YTMUPicked *)pick has:(YTMUPlaylistItem *)it {
    return [pick.ids containsObject:it.track.videoId ?: @""];
}

- (void)add:(YTMUPlaylistItem *)it to:(YTMUPicked *)pick part:(YTMUListPart *)part {
    [self take:it as:part];
    it.part = part.number;
    [pick.songs[part.number] addObject:it];
    [pick.ids addObject:it.track.videoId ?: @""];
    NSString *a = [self artistKeyOf:it];
    if (a.length) [pick.byArtist addObject:a];
}

- (void)remove:(YTMUPlaylistItem *)it from:(YTMUPicked *)pick {
    [pick.songs[it.part] removeObjectIdenticalTo:it];
    [pick.ids removeObject:it.track.videoId ?: @""];
    NSString *a = [self artistKeyOf:it];
    if (a.length) [pick.byArtist removeObject:a];
}

// The songs for the list, each part with its own share of it, those with the least to choose from
// first. `kept` stay in, in the part they fit best, while there's room.
- (NSArray<YTMUPlaylistItem *> *)pickKeeping:(NSArray<YTMUPlaylistItem *> *)kept {
    YTMUPicked *pick = [YTMUPicked new];
    NSMutableArray *songs = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.parts.count; i++) [songs addObject:[NSMutableArray array]];
    pick.songs = songs; pick.ids = [NSMutableSet set]; pick.byArtist = [NSCountedSet set]; pick.asked = [self wantedSongs];
    for (YTMUPlaylistItem *it in kept) {
        YTMUListPart *best = nil;
        double most = -DBL_MAX;
        for (YTMUListPart *part in self.parts) {
            const YTMUResult *r = ResultIn(part, it);
            if (!r || (!self.longer && (r->fit > YTMUFitLoosened || (!it.stays && [songs[part.number] count] >= part.songs)))) continue;
            double v = r->score - r->fit; // a better fit comes before a better score
            if (v > most) { most = v; best = part; }
        }
        if (best && ![self pick:pick has:it]) [self add:it to:pick part:best];
    }
    NSMutableDictionary<NSNumber *, NSNumber *> *choice = [NSMutableDictionary dictionary];
    for (YTMUListPart *part in self.parts) {
        const YTMUResult *r = part.results.bytes;
        NSUInteger n = part.results.length / sizeof(YTMUResult), fitting = 0;
        for (NSUInteger i = 0; i < n; i++) if (r[i].fit <= YTMUFitUnchecked && !r[i].offTaste) fitting++;
        choice[@(part.number)] = @((double)fitting / MAX(1, part.songs));
    }
    NSArray<YTMUListPart *> *scarcest = [self.parts sortedArrayUsingComparator:^NSComparisonResult(YTMUListPart *x, YTMUListPart *y) {
        return [choice[@(x.number)] compare:choice[@(y.number)]];
    }];
    // A part that has more than its share already leaves less for the others.
    NSMutableArray<NSNumber *> *shares = [NSMutableArray array];
    NSUInteger over = 0;
    for (YTMUListPart *part in self.parts) { [shares addObject:@(part.songs)]; if (self.longer && part.songs < pick.songs[part.number].count) over += pick.songs[part.number].count - part.songs; }
    for (; over; over--) {
        YTMUListPart *most = nil;
        for (YTMUListPart *part in self.parts) if (part.songs > pick.songs[part.number].count && (!most || part.songs - pick.songs[part.number].count > most.songs - pick.songs[most.number].count)) most = part;
        if (!most) break;
        most.songs--;
    }
    for (YTMUListPart *part in scarcest) [self fill:part in:pick];
    for (YTMUListPart *part in self.parts) part.songs = shares[part.number].unsignedIntegerValue;
    if (self.query.minutes > 0) [self fitLengthOf:pick keeping:kept];
    for (YTMUListPart *part in self.parts) part.got = pick.songs[part.number].count;
    NSArray *all = [pick all];
    for (YTMUPlaylistItem *it in all) if (!it.stays) { [self rulesOf:self.parts[it.part]]; it.why = [self whyOf:it]; }
    [self enter:self.parts[0]];
    [self settle:all];
    return all;
}

// The songs picked as they are in the part they're for, whatever part was looked at since.
- (void)settle:(NSArray<YTMUPlaylistItem *> *)items {
    if (self.parts.count > 1) for (YTMUPlaylistItem *it in items) if (it.part < self.parts.count) [self take:it as:self.parts[it.part]];
}

typedef struct { YTMUFit fit; NSUInteger most; } YTMUStep;

// Best songs for a part: what surely fits first, then songs that can't be checked, then more per
// artist, then what's close to what was asked, then as many by one artist as it takes, and only last what's
// somewhat off. With Everywhere,
// keeps the share of new finds while both kinds last.
- (void)fill:(YTMUListPart *)part in:(YTMUPicked *)pick {
    [self enter:part];
    [self settle:[pick all]];
    YTMUVibeQuery *q = self.asked;
    NSMutableArray<YTMUPlaylistItem *> *mine = pick.songs[part.number];
    BOOL everywhere = Everywhere(q), hear = [self mustHearNewSongs];
    NSUInteger songs = part.songs, artists = self.wanted.count;
    NSArray<YTMUPlaylistItem *> *ranked = [self ranked];

    // New songs earn their place: the best new one against their weakest song that would be in,
    // and so on, up to the share for new songs. Unless a share of new ones was asked for.
    BOOL asked = q.newAsked && !part.kind;
    NSUInteger newTaken = 0;
    for (YTMUPlaylistItem *it in mine) if (it.discovery) newTaken++;
    NSSet<YTMUPlaylistItem *> *admitted = everywhere && !part.kind && !asked ? [self admittedNew:ranked slots:songs > mine.count ? songs - mine.count : 0 hear:hear] : [NSSet set];
    NSUInteger wantNew = part.kind > 0 ? songs : part.kind < 0 || !everywhere ? 0 : asked ? (NSUInteger)llround(songs * [self newShare]) : MIN(songs, newTaken + admitted.count);

    // How well songs must fit, and how many by one artist there may be, step by step.
    NSUInteger few = [self mostPerArtist:pick.asked], many = MAX(few + 2, pick.asked / 5);
    if ([self artistLimit] > 0) many = few;
    YTMUStep steps[] = {{YTMUFitYes, few}, {YTMUFitUnchecked, few}, {YTMUFitUnchecked, many}, {YTMUFitClose, few}, {YTMUFitClose, many},
                          {YTMUFitUnchecked, self.sparing || [self artistLimit] > 0 ? many : NSUIntegerMax}, {YTMUFitLoosened, many}};
    // Several artists asked for: as many songs of each, while they last.
    NSUInteger fair = artists > 1 && [self artistLimit] <= 0 ? (songs + artists - 1) / artists : 0;
    if (fair) {
        steps[0].most = steps[1].most = fair;
        steps[2] = (YTMUStep){YTMUFitClose, fair};
        for (int i = 3; i < 7; i++) steps[i].most = NSUIntegerMax;
        steps[3].fit = YTMUFitUnchecked;
    }
    NSCountedSet<NSString *> *wantedBy = [NSCountedSet set]; // songs of each artist asked for
    if (fair) for (YTMUPlaylistItem *it in mine) { NSString *a = [self wantedArtistOf:it]; if (a) [wantedBy addObject:a]; }

    // Songs that are off are never more than a fifth: a shorter list that's right beats a full one that isn't.
    // With "only the slow ones" that goes for songs that are close, and none that are off.
    YTMUFit counts = self.query.onlyThat ? YTMUFitClose : YTMUFitLoosened;
    NSUInteger loose = 0, doubtful = 0; // and those that only may be the genre, style, language or years (measured: half aren't), a fifth (or three)
    BOOL (^doubt)(YTMUPlaylistItem *, const YTMUResult *) = ^BOOL(YTMUPlaylistItem *it, const YTMUResult *r) { return (r->fit == YTMUFitUnchecked || r->fit == YTMUFitLoosened) && r->off >= 0 && Doubtful(self.offs[(NSUInteger)r->off]); };
    for (YTMUPlaylistItem *it in mine) { if (it.fit >= counts) loose++; if ((it.fit == YTMUFitUnchecked || it.fit == YTMUFitLoosened) && Doubtful(it.off)) doubtful++; }
    const int count = sizeof(steps) / sizeof(*steps);
    // Songs they were given the last times make way for others that fit as well, while there are.
    BOOL fresh = (self.givenBefore.count || self.atOnce) && !q.favorites && !AllThatFit(q);
    NSTimeInterval heard = [[NSDate date] timeIntervalSince1970] - kJustHeard;
    NSSet<NSString *> *last = fresh && self.givenBefore.count ? [NSSet setWithArray:self.givenBefore[0]] : nil, *earlier = fresh && self.givenBefore.count > 1 ? [NSSet setWithArray:self.givenBefore[1]] : nil;
    NSUInteger again = 0, always = 0;
    for (YTMUPlaylistItem *it in mine) if ([last containsObject:it.track.videoId ?: @""]) { again++; if ([earlier containsObject:it.track.videoId ?: @""]) always++; }
    // A share asked for goes before a perfect fit, not before one that's off.
    int rounds = asked ? 2 : 1;
    for (int round = 0; round < rounds; round++) for (int turn = 0; turn < (fresh ? 2 * count : count) && mine.count < songs; turn++) {
        int s = fresh ? turn / 2 : turn;
        BOOL others = fresh && turn % 2 == 0; // each step first without them: with few artists it's a later one that fills the list
        if (AllThatFit(q) && steps[s].fit > YTMUFitUnchecked) continue; // every one that fits, and none that doesn't
        if ((self.atOnce || self.surely) && steps[s].fit > YTMUFitYes) steps[s].fit = YTMUFitYes; // only what surely fits
        for (int pass = asked ? round : 0; pass < (asked ? round + 1 : 2) && mine.count < songs; pass++) {
            if (asked && round == 0 && steps[s].fit > YTMUFitClose) continue;
            for (YTMUPlaylistItem *it in ranked) {
                if (mine.count >= songs) break;
                const YTMUResult *r = ResultIn(part, it);
                if (!r || r->fit > steps[s].fit || [self pick:pick has:it] || ![self canJoin:it hear:hear]) continue;
                if (r->fit >= counts && (loose >= MIN(songs / 5, (mine.count - loose + 1) / 4) || (self.query.onlyThat && r->fit > YTMUFitClose))) continue;
                BOOL gave = others && [last containsObject:it.track.videoId ?: @""], twice = gave && [earlier containsObject:it.track.videoId ?: @""];
                if (others && self.atOnce && StatsOf(it.track).lastFull > heard) continue;
                if (gave && (again >= songs * 2 / 5 || (twice && always >= songs / 5))) continue;
                BOOL unsure = doubt(it, r);
                if (unsure && doubtful >= MAX((NSUInteger)3, (mine.count - doubtful) / 4)) continue;
                if (unsure && r->fit == YTMUFitLoosened) continue; // only near it, with nothing else for it: measured, one in five is
                // First pass keeps the mix of their songs and new finds; the second fills any gap.
                if (pass == 0 && everywhere && !part.kind) {
                    if (it.discovery && (newTaken >= wantNew || (!asked && ![admitted containsObject:it]))) continue;
                    if (!it.discovery && mine.count - newTaken >= songs - wantNew) continue;
                }
                NSString *a = fair ? [self wantedArtistOf:it] : [self artistKeyOf:it];
                NSUInteger cap = !artists && [self.seedArtists containsObject:a] ? MIN((NSUInteger)2, steps[s].most) : s + 2 >= count && [self.little containsObject:a ?: @""] ? steps[s].most : [self most:steps[s].most by:a];
                if (a.length && [fair ? wantedBy : pick.byArtist countForObject:a] >= cap) continue;
                [self add:it to:pick part:part];
                if (gave) again++;
                if (twice) always++;
                if (r->fit >= counts) loose++;
                if (unsure) doubtful++;
                if (fair && a) [wantedBy addObject:a];
                if (it.discovery) newTaken++;
            }
        }
    }
}

- (NSString *)wantedArtistOf:(YTMUPlaylistItem *)it {
    for (NSString *a in self.wanted) if ([self item:it isBy:@[a]]) return a;
    return nil;
}

// A length was asked for: adds, drops or swaps songs until the list is as long as that, give or take
// half a minute, going for the best matches.
- (void)fitLengthOf:(YTMUPicked *)pick keeping:(NSArray<YTMUPlaylistItem *> *)kept {
    double target = self.query.minutes * 60.0, total = 0;
    NSArray<YTMUPlaylistItem *> *all = [pick all];
    for (YTMUPlaylistItem *it in all) total += [self secondsOf:it];
    NSMutableArray<NSArray<YTMUPlaylistItem *> *> *spares = [NSMutableArray array];
    for (YTMUListPart *part in self.parts) {
        [self enter:part];
        BOOL hear = [self mustHearNewSongs];
        NSMutableArray *spare = [NSMutableArray array];
        for (YTMUPlaylistItem *it in [self ranked]) if (![self pick:pick has:it] && [self canJoin:it hear:hear]) [spare addObject:it];
        [spares addObject:spare];
    }
    [self settle:all];
    NSUInteger most = [self mostPerArtist:pick.asked];
    if ([self artistLimit] <= 0) most = MAX(most + 2, pick.asked / 5);
    for (int step = 0; step < 120; step++) {
        double off = target - total;
        if (fabs(off) <= 20) break;
        BOOL far = fabs(off) > 1.6 * self.typicalSeconds;
        double best = far ? DBL_MAX : fabs(off) - 5;
        YTMUPlaylistItem *in = nil, *out = nil;
        YTMUListPart *into = nil;
        for (YTMUListPart *part in self.parts) {
            NSArray<YTMUPlaylistItem *> *mine = pick.songs[part.number];
            // The part furthest from the length it's to have gives or takes first.
            double has = 0, worst = DBL_MAX, mineMost = 0;
            for (YTMUPlaylistItem *it in mine) { has += [self secondsOf:it]; worst = MIN(worst, it.score); mineMost = MAX(mineMost, it.fit); }
            double ahead = self.parts.count > 1 ? (has + (off > 0 ? 0.5 : -0.5) * self.typicalSeconds - part.seconds) / self.typicalSeconds : 0;
            NSUInteger looked = 0;
            for (YTMUPlaylistItem *c in spares[part.number]) {
                if ([self pick:pick has:c]) continue;
                if (++looked > 80) break;
                const YTMUResult *r = ResultIn(part, c);
                if (!r || r->fit > MAX(YTMUFitClose, mineMost)) continue;
                NSString *a = [self artistKeyOf:c];
                NSUInteger by = a.length && !self.query.artists.count ? [pick.byArtist countForObject:a] : 0;
                double secs = [self secondsOf:c], poorer = 40 * MAX(0, (worst == DBL_MAX ? 0 : worst - r->score)) + 15 * MAX(0, (double)r->fit - mineMost);
                NSUInteger top = [self most:most by:a];
                if (off > 0 && by < top) {
                    double cost = (far ? 0 : fabs(off - secs)) + poorer + 60 * MAX(0, ahead) + looked * 0.2;
                    if (cost < best) { best = cost; in = c; out = nil; into = part; }
                }
                if (far) continue;
                for (YTMUPlaylistItem *old in mine) {
                    if ((part.kind == 0 && c.discovery != old.discovery) || r->fit > old.fit || old.stays || (self.longer && [kept containsObject:old])) continue;
                    if (by >= top && ![a isEqualToString:[self artistKeyOf:old]]) continue;
                    double cost = fabs(off - secs + [self secondsOf:old]) + 40 * MAX(0, old.score - r->score) + ([kept containsObject:old] ? 25 : 0);
                    if (cost < best) { best = cost; in = c; out = old; into = part; }
                }
            }
            if (off < 0) for (YTMUPlaylistItem *old in mine) {
                if (old.stays || (self.longer && [kept containsObject:old])) continue;
                double cost = (far ? 0 : fabs(off + [self secondsOf:old])) + 40 * (old.score - worst) - 15 * old.fit + 60 * MAX(0, -ahead) + ([kept containsObject:old] ? 25 : 0);
                if (cost < best) { best = cost; out = old; in = nil; into = part; }
            }
        }
        if (!in && !out) break;
        if (out) { total -= [self secondsOf:out]; [self remove:out from:pick]; }
        if (in) { total += [self secondsOf:in]; [self add:in to:pick part:into]; }
    }
}

// The most new songs a playlist has: the share asked for, else 40%.
- (double)newShare {
    return Everywhere(self.asked) ? (self.asked.discovery > 0 ? self.asked.discovery : 0.4) : 0;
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
    NSUInteger cap = (NSUInteger)llround(self.part.songs * [self newShare]);
    NSMutableSet<YTMUPlaylistItem *> *in = [NSMutableSet set];
    NSUInteger i = 0, j = 0;
    while (slots-- > 0) {
        BOOL takeNew = i < fresh.count && in.count < cap && (j >= own.count || fresh[i].match > own[j].match);
        if (takeNew) [in addObject:fresh[i++]];
        else j++;
    }
    return in;
}

static NSString *Quoted(YTMUPlaylistItem *it) { return [NSString stringWithFormat:@"“%@”", it.track.title ?: @""]; }
static NSString *Songs(NSUInteger n) { return n == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)n]; }

static NSString *Lasting(double seconds) {
    long m = lround(seconds / 60);
    return m < 60 ? [NSString stringWithFormat:@"%ld min", m] : m % 60 ? [NSString stringWithFormat:@"%ld h %ld min", m / 60, m % 60] : [NSString stringWithFormat:@"%ld h", m / 60];
}

// What the list lacks of what was asked, in a sentence or two; nil when it has it all.
- (NSString *)noteFor:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUVibeQuery *q = self.query;
    NSUInteger got = items.count, asked = [self wantedSongs];
    BOOL everywhere = Everywhere(q);
    double seconds = 0;
    for (YTMUPlaylistItem *it in items) seconds += [self secondsOf:it];
    BOOL whole = AllThatFit(q), short_ = whole ? NO : q.minutes > 0 ? seconds < q.minutes * 60.0 - 90 : got < asked;
    NSString *where = WhereText(q.sources), *look = everywhere ? @"" : @" Type “look everywhere” to add new ones from all of YouTube Music.";
    if (!got) {
        if (everywhere) return @"Couldn't find songs that fit all of this. Try asking for fewer things at once.";
        return self.refining ? [NSString stringWithFormat:@"Nothing in %@ fits that. Type “look everywhere” to look on all of YouTube Music.", where]
                             : [NSString stringWithFormat:@"Nothing in %@ fits this. Pick Everywhere to look on all of YouTube Music.", where];
    }
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    BOOL exact = YES, sure = YES;
    for (YTMUPlaylistItem *it in items) { if (it.fit >= YTMUFitClose) exact = NO; else if (it.fit == YTMUFitUnchecked && Doubtful(it.off)) sure = NO; }
    NSString *do_ = !exact ? (got == 1 ? @"comes close" : @"fit or come close") : !sure ? (got == 1 ? @"may fit" : @"fit or may fit") : got == 1 ? @"fits everything you asked for" : @"fit everything you asked for";
    if (whole && got >= asked) {
        NSUInteger fit = [self songsThatFit];
        if (fit > got) [notes addObject:[NSString stringWithFormat:@"%lu of your songs fit. A list holds %lu at most: these fit best.", (unsigned long)fit, (unsigned long)got]];
    }
    if (short_) {
        NSMutableArray *lacking = [NSMutableArray array];
        if (q.shares.count > 1) for (NSUInteger j = 0; j < q.shares.count; j++) {
            NSUInteger has = 0, wants = 0;
            NSString *name = nil;
            for (YTMUListPart *part in self.parts) if (part.share == j) { has += part.got; wants += part.songs; name = part.name; }
            if (name && has < wants) [lacking addObject:[NSString stringWithFormat:@"%lu of the %lu %@ songs", (unsigned long)has, (unsigned long)wants, name]];
        }
        if (lacking.count) [notes addObject:[NSString stringWithFormat:@"Found only %@ for this mix.%@", [lacking componentsJoinedByString:@" and "], look]];
        else if ([self artistLimit] > 0) [notes addObject:[NSString stringWithFormat:@"Only %@: that's %@ from every artist that fits%@.%@", Songs(got), [self artistLimit] == 1 ? @"one" : [NSString stringWithFormat:@"%ld", (long)[self artistLimit]],
                                                           q.perArtist > 0 ? @"" : [self.rules.usual perArtist] == [self artistLimit] ? @", the most you set for new playlists" : @", the most you told it to always remember", look]];
        else if (q.minutes > 0) [notes addObject:[NSString stringWithFormat:@"Only %@ (%@) %@.%@", Songs(got), Lasting(seconds), do_, look]];
        else if (everywhere) [notes addObject:[NSString stringWithFormat:@"Only %@ %@.", Songs(got), do_]];
        else [notes addObject:[NSString stringWithFormat:@"Only %@ in %@ %@ this.%@", Songs(got), where, got == 1 ? @"fits" : @"fit", look]];
    }
    // What's a little off, and what couldn't be checked, said as it is.
    NSCountedSet<NSString *> *offs = [NSCountedSet set], *open = [NSCountedSet set], *maybe = [NSCountedSet set];
    NSUInteger loose = 0;
    for (YTMUPlaylistItem *it in items) {
        if (it.fit < YTMUFitUnchecked || !it.off.length) continue;
        if ([it.off hasPrefix:@"?"]) { [open addObject:[it.off substringFromIndex:1]]; continue; }
        if ([it.off hasPrefix:@"~"]) {
            NSString *what = [it.off substringFromIndex:1];
            // Maybe not even jazz is maybe not bebop: said once.
            [maybe addObject:q.styles.count && [q.genres containsObject:what] ? q.styles[0] : what];
            continue;
        }
        if (it.fit >= YTMUFitClose) { [offs addObject:it.off]; if (it.fit >= YTMUFitLoosened) loose++; }
    }
    NSString *most = nil;
    NSUInteger all = 0;
    for (NSString *o in offs) { all += [offs countForObject:o]; if (!most || [offs countForObject:o] > [offs countForObject:most]) most = o; }
    if (loose || all > got / 5) {
        NSUInteger n = [offs countForObject:most];
        [notes addObject:[NSString stringWithFormat:@"%lu %@ %@%@%@.", (unsigned long)n, n == 1 ? @"is" : @"are", [most hasSuffix:@"than you asked"] ? @"a little " : @"", most, all > n ? [NSString stringWithFormat:@", %lu more a bit off too", (unsigned long)(all - n)] : @""]];
    }
    for (NSString *o in maybe) [notes addObject:[NSString stringWithFormat:@"Couldn't tell whether %@ %@ really %@.", Songs([maybe countForObject:o]), [maybe countForObject:o] == 1 ? @"is" : @"are", o]];
    for (NSString *o in open) {
        NSUInteger n = [open countForObject:o];
        if ([o isEqualToString:@"clean"] || n > got / 4) [notes addObject:[NSString stringWithFormat:@"Couldn't check whether %@ %@ %@.", Songs(n), n == 1 ? @"is" : @"are", o]];
    }
    return notes.count ? [notes componentsJoinedByString:@" "] : nil;
}

#pragma mark - Sequencing

- (double)targetEnergyAt:(NSUInteger)i of:(NSUInteger)n base:(double)base {
    double x = n > 1 ? (double)i / (n - 1) : 0;
    NSString *arc = self.query.arc;
    if ([arc isEqualToString:@"build"]) return Clamp01(base - 0.2 + 0.4 * x);
    if ([arc isEqualToString:@"peak"]) return Clamp01(base - 0.2 + 0.4 * sin(M_PI * x));
    if ([arc isEqualToString:@"waves"]) return Clamp01(base - 0.2 * cos(4 * M_PI * x));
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
static const double kTurnWeight = 0.7;
static const double kBlend = 0.5; // the chance from which a change counts as a mix

// Energy in the stage at hand, sloping from the stage before to the one after.
- (double)targetEnergyAt:(NSUInteger)i of:(NSUInteger)n stage:(NSUInteger)stage {
    double (^level)(NSInteger) = ^double(NSInteger s) {
        for (YTMUListPart *part in self.parts) if ((NSInteger)part.stage == s) return part.query.energy;
        return -1;
    };
    double here = level(stage), before = level((NSInteger)stage - 1), after = level(stage + 1), x = n > 1 ? (double)i / (n - 1) : 0.5;
    if (here < 0) return -1;
    double from = before >= 0 ? here - (here - before) / 5 : here, to = after >= 0 ? here + (after - here) / 5 : here;
    return from + (to - from) * x;
}

// The whole list in order: stage after stage, a long one in runs of songs.
- (NSArray<YTMUPlaylistItem *> *)arranged:(NSArray<YTMUPlaylistItem *> *)items {
    static const NSUInteger kRun = 50;
    NSUInteger stages = 1;
    for (YTMUListPart *part in self.parts) stages = MAX(stages, part.stage + 1);
    if (stages == 1 && items.count <= kRun * 3 / 2) return [self sequence:items];
    NSMutableArray<YTMUPlaylistItem *> *out = [NSMutableArray arrayWithCapacity:items.count];
    for (NSUInteger stage = 0; stage < stages; stage++) {
        NSMutableDictionary<NSNumber *, NSMutableArray *> *byPart = [NSMutableDictionary dictionary];
        NSUInteger n = 0;
        for (YTMUPlaylistItem *it in items) {
            if (it.part < self.parts.count && self.parts[it.part].stage != stage) continue;
            if (!byPart[@(it.part)]) byPart[@(it.part)] = [NSMutableArray array];
            [byPart[@(it.part)] addObject:it];
            n++;
        }
        // The best matches in the first run, and in each run as much of every part.
        NSUInteger runs = MAX((NSUInteger)1, (n + kRun / 2) / kRun);
        for (NSMutableArray *a in byPart.allValues) [a sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *x, YTMUPlaylistItem *y) {
            return x.score > y.score ? NSOrderedAscending : x.score < y.score ? NSOrderedDescending : NSOrderedSame;
        }];
        for (NSUInteger r = 0; r < runs; r++) {
            NSMutableArray *some = [NSMutableArray array];
            for (NSMutableArray *a in byPart.allValues) [some addObjectsFromArray:[a subarrayWithRange:NSMakeRange(a.count * r / runs, a.count * (r + 1) / runs - a.count * r / runs)]];
            [out addObjectsFromArray:[self sequence:some after:out.lastObject stage:stages > 1 ? (NSInteger)stage : -1]];
        }
    }
    return out;
}

// Orders songs so that as many changes as possible can be mixes, songs that sound alike sit
// together, keys fit, energy moves smoothly along the chosen arc, the opening is strong, and
// the same artist never plays twice in a row.
- (NSArray<YTMUPlaylistItem *> *)sequence:(NSArray<YTMUPlaylistItem *> *)items {
    return [self sequence:items after:nil stage:-1];
}

// Played to the end before, not only somewhere in their music.
- (BOOL)knows:(YTMUPlaylistItem *)it {
    if (it.discovery && !it.theirs) return NO;
    YTMUListenStats *s = StatsOf(it.track);
    return s.full >= 2 || it.track.playCount >= 3 || ([it.track.source isEqualToString:@"liked"] && s.skipWeight < 2);
}

// Wanted as the opening, and none was picked: the best of those that fit as well takes the place of the
// weakest new one.
- (NSArray<YTMUPlaylistItem *> *)opening:(NSArray<YTMUPlaylistItem *> *)items keeping:(NSArray<YTMUPlaylistItem *> *)kept {
    if (!items.count || !(self.query.startKnown || self.ruled.startKnown)) return items;
    for (YTMUPlaylistItem *it in items) if ([self knows:it] && (it.part >= self.parts.count || self.parts[it.part].stage == 0)) return items;
    YTMUListPart *part = self.parts[0];
    [self enter:part];
    BOOL hear = [self mustHearNewSongs];
    for (YTMUPlaylistItem *c in [self ranked]) {
        if ([items containsObject:c] || ![self knows:c] || [self.dropped containsObject:c.track.videoId] || ![self canJoin:c hear:hear]) continue;
        const YTMUResult *r = ResultIn(part, c);
        if (!r || r->fit > YTMUFitUnchecked) continue;
        NSUInteger at = NSNotFound;
        for (NSUInteger i = 0; i < items.count; i++)
            if (items[i].part == part.number && !items[i].stays && ![kept containsObject:items[i]] && (at == NSNotFound || items[i].score < items[at].score)) at = i;
        if (at == NSNotFound) break;
        NSMutableArray *list = [items mutableCopy];
        [self put:c at:at in:list];
        return list;
    }
    return items;
}

// One stage of them (-1: the whole list), after the last song of the one before.
- (NSArray<YTMUPlaylistItem *> *)sequence:(NSArray<YTMUPlaylistItem *> *)items after:(YTMUPlaylistItem *)last stage:(NSInteger)stage {
    NSUInteger n = items.count;
    // The first song of the list is one they know, when they want that and there is one.
    BOOL known = NO;
    if (!last && (self.query.startKnown || self.ruled.startKnown)) for (YTMUPlaylistItem *it in items) known = known || [self knows:it];
    if (n < 2 || (n < 3 && !last && !known && !self.givenBefore.count)) return items;
    double base = 0, lo = DBL_MAX, hi = -DBL_MAX;
    for (YTMUPlaylistItem *it in items) {
        base += YTMUEnergyOf(it.features) / n;
        lo = MIN(lo, it.score); hi = MAX(hi, it.score);
    }
    double mean = base, spread = 0;
    for (YTMUPlaylistItem *it in items) spread += pow(YTMUEnergyOf(it.features) - mean, 2) / n;
    spread = sqrt(spread);
    if (self.query.energy >= 0) base = (base + self.query.energy) / 2;

    double mixing = self.ruled.plainOrder ? 0 : 1;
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
                double cost = mixing * (kMixWeight * (1 - YTMUMixChance(f, g)) + KeyCost(f, g)) + fabs(YTMUEnergyOf(g) - YTMUEnergyOf(f));
                cost += kSoundWeight * (isnan(v) || most <= least ? 0.5 : 1 - (v - least) / (most - least));
                if (fabs(YTMUValenceOf(g) - YTMUValenceOf(f)) > 0.4) cost += 0.3;
                if (items[a].part == items[b].part && self.query.shares.count > 1) cost += kTurnWeight; // the kinds asked for take turns
                follow[a * n + b] = cost;
            }
            // Along the arc, opening with the strongest matches.
            double strong = hi > lo ? (items[a].score - lo) / (hi - lo) : 0;
            for (NSUInteger p = 0; p < n; p++) {
                double target = stage < 0 ? -1 : [self targetEnergyAt:p of:n stage:(NSUInteger)stage];
                if (stage < 0 && self.even && [self.query.arc isEqualToString:@"steady"]) target = mean + 1.4 * spread * sin(M_PI * p / 3); // small ripples: any few songs in a row are about as wild
                if (target < 0) target = stage < 0 ? [self targetEnergyAt:p of:n base:base] : base;
                place[a * n + p] = 2.0 * fabs(YTMUEnergyOf(f) - target) - (p < 3 && !last ? 0.6 - 0.2 * p : 0) * strong;
            }
            // Another song to open with than the last times.
            if (!last && !self.query.favorites) for (NSArray<NSString *> *g in self.givenBefore) if (g.count && [g[0] isEqualToString:items[a].track.videoId ?: @""]) { place[a * n] += 10; break; }
            if (known) place[a * n] += [self knows:items[a]] ? -0.4 * MIN(2.0, [self tasteOf:items[a].track]) : 100;
            if (last) place[a * n] += SameArtist(last, items[a]) ? 100 : mixing * (kMixWeight * (1 - YTMUMixChance(last.features, f)) + KeyCost(last.features, f));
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
    if (items.count < 3 || self.query.favorites || self.ruled.plainOrder) return items;
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    NSCountedSet<NSString *> *byArtist = [NSCountedSet set];
    for (YTMUPlaylistItem *it in list) {
        [used addObject:it.track.videoId ?: @""];
        [byArtist addObject:[self artistKeyOf:it] ?: @""];
    }
    NSUInteger most = [self mostPerArtist:items.count];
    // For each part, the songs that were nearly picked for it.
    NSMutableArray<NSMutableArray<YTMUPlaylistItem *> *> *spares = [NSMutableArray array];
    for (YTMUListPart *part in self.parts) {
        double lowest = DBL_MAX;
        [self settle:list];
        for (YTMUPlaylistItem *it in list) if (it.part == part.number) lowest = MIN(lowest, it.score);
        [self enter:part];
        BOOL hear = [self mustHearNewSongs];
        NSMutableArray<YTMUPlaylistItem *> *spare = [NSMutableArray array];
        for (YTMUPlaylistItem *c in [self ranked])
            if (c.score > lowest - 2 * kMixWorth && ![used containsObject:c.track.videoId] && ![self hadLately:c] && ![self.dropped containsObject:c.track.videoId] && [self canJoin:c hear:hear])
                [spare addObject:c];
        [spares addObject:spare];
    }
    [self settle:list];
    double longer = 0; // how much longer the swaps made the list
    NSUInteger changed = 0;
    for (; changed < MAX((NSUInteger)1, items.count / 5); changed++) {
        double best = 0;
        NSUInteger at = NSNotFound;
        YTMUPlaylistItem *instead = nil;
        for (NSUInteger i = 0; i < list.count; i++) {
            YTMUPlaylistItem *old = list[i], *prev = i ? list[i - 1] : nil, *next = i + 1 < list.count ? list[i + 1] : nil;
            if ([kept containsObject:old] || old.stays || old.part >= spares.count) continue;
            double now = ChancesAround(old, prev, next);
            if ((prev ? 1 : 0) + (next ? 1 : 0) - now < kBlend) continue; // it mixes as it is
            for (YTMUPlaylistItem *c in spares[old.part]) {
                const YTMUResult *r = ResultIn(self.parts[old.part], c);
                if (!r || r->fit > old.fit || c.discovery != old.discovery || SameArtist(c, prev) || SameArtist(c, next)) continue;
                NSString *a = [self artistKeyOf:c] ?: @"";
                if (a.length && ![a isEqualToString:[self artistKeyOf:old]] &&
                    [byArtist countForObject:a] >= (!self.wanted.count && [self.seedArtists containsObject:a] ? MIN((NSUInteger)2, most) : [self most:most by:a])) continue;
                if (self.query.minutes > 0 && fabs(longer + [self secondsOf:c] - [self secondsOf:old]) > 30) continue;
                double more = ChancesAround(c, prev, next) - now;
                if (more < kBlend) continue;
                double gain = kMixWorth * more - (old.score - r->score) - 0.1 * fabs(YTMUEnergyOf(c.features) - YTMUEnergyOf(old.features));
                if (gain > best) { best = gain; at = i; instead = c; }
            }
        }
        if (!instead) break;
        [byArtist removeObject:[self artistKeyOf:list[at]] ?: @""];
        [byArtist addObject:[self artistKeyOf:instead] ?: @""];
        for (NSMutableArray *spare in spares) [spare removeObjectIdenticalTo:instead];
        longer += [self secondsOf:instead] - [self secondsOf:list[at]];
        [self put:instead at:at in:list];
    }
    return changed ? [self arranged:list] : items;
}

// A song takes the place of another, in the part that one was picked for.
- (void)put:(YTMUPlaylistItem *)it at:(NSUInteger)index in:(NSMutableArray<YTMUPlaylistItem *> *)list {
    NSUInteger part = list[index].part;
    it.part = part;
    if (part < self.parts.count) {
        [self take:it as:self.parts[part]];
        [self rulesOf:self.parts[part]];
        it.why = [self whyOf:it];
    }
    list[index] = it;
}

// Measures the real speed of songs it isn't known of, for the order: heard in their previews,
// for `seconds` at most (the library's analysis does the rest in time). Not when the order isn't for mixing.
- (void)measureSpeeds:(NSArray<YTMUPlaylistItem *> *)items seconds:(NSTimeInterval)seconds progress:(YTMUProgress)progress from:(double)a to:(double)b {
    if (![YTMUFeatureStore canListen] || self.ruled.plainOrder) return;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) if (!it.features.speedDone) [tracks addObject:it.track];
    [self lookUp:tracks lookups:YTMULookupSpeed seconds:seconds text:@"Checking which songs mix well" progress:progress from:a to:b];
}

// In the order they'll play.
- (NSArray<YTMUPlaylistItem *> *)ordered:(NSArray<YTMUPlaylistItem *> *)chosen keeping:(NSArray<YTMUPlaylistItem *> *)kept {
    NSArray<YTMUPlaylistItem *> *out = [self mended:[self arranged:[self opening:chosen keeping:kept]] keeping:kept];
    NSUInteger measured = 0, lookedUp = 0;
    for (YTMUPlaylistItem *it in out) {
        if (it.features.speedDone) measured++;
        else if (it.features.bpm > 0) lookedUp++;
    }
    NSMutableArray<NSString *> *mixes = [NSMutableArray array];
    for (NSUInteger i = 1; i < out.count; i++) if ([YTMUPlaylistEngine mixesIn:@[out[i - 1], out[i]]]) [mixes addObject:@(i).stringValue];
    MXProbeNote([NSString stringWithFormat:@"Playlist: %lu songs, %lu of the %lu changes can likely be mixes (after song %@); speeds: %lu measured, %lu looked up, %lu not known",
                 (unsigned long)out.count, (unsigned long)mixes.count, (unsigned long)(out.count ? out.count - 1 : 0), mixes.count ? [mixes componentsJoinedByString:@", "] : @"-",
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
    YTMUListPart *part = self.parts[old.part < self.parts.count ? old.part : 0];
    [self enter:part];
    NSUInteger ofArtist = 0;
    YTMUPlaylistItem *prev = index > 0 ? items[index - 1] : nil, *next = index + 1 < items.count ? items[index + 1] : nil;
    YTMUPlaylistItem *best = nil; double bestCost = DBL_MAX;
    NSUInteger looked = 0;
    BOOL hear = [self mustHearNewSongs];
    for (YTMUPlaylistItem *c in [self ranked]) {
        if ([used containsObject:c.track.videoId] || [self.dropped containsObject:c.track.videoId] || ![self canJoin:c hear:hear]) continue;
        if (SameArtist(c, prev) || SameArtist(c, next) || (!self.wanted.count && SameArtist(c, old))) continue;
        if ([self artistLimit] > 0) {
            ofArtist = 0;
            for (YTMUPlaylistItem *it in items) if (it != old && SameArtist(it, c)) ofArtist++;
            if ((NSInteger)ofArtist >= [self artistLimit]) continue;
        }
        double cost = -c.score + 0.8 * fabs(YTMUEnergyOf(c.features) - YTMUEnergyOf(old.features)) + 0.3 * c.fit - kMixWorth * ChancesAround(c, prev, next);
        if (self.query.minutes > 0) cost += fabs([self secondsOf:c] - [self secondsOf:old]) / 120; // the list stays as long
        if (cost < bestCost) { bestCost = cost; best = c; }
        if (++looked >= 40) break; // only the strong matches
    }
    [self settle:items];
    return best;
}

- (NSArray<YTMUPlaylistItem *> *)swapItemAt:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    if (index >= items.count) return items;
    YTMUPlaylistItem *r = [self replacementFor:index in:items];
    if (!r) return items;
    [self remember:items as:[NSString stringWithFormat:@"Swapped %@ for %@", Quoted(items[index]), Quoted(r)]];
    self.touched = @[r];
    [self dropItem:items[index]];
    NSMutableArray *m = [items mutableCopy];
    [self put:r at:index in:m];
    return m;
}

- (void)dropItem:(YTMUPlaylistItem *)item {
    if (item.track.videoId.length) [self.dropped addObject:item.track.videoId];
    item.held = NO; item.wish = nil; item.pin = 0;
}

- (void)cancel {
    self.cancelled = YES;
}

#pragma mark - Undo

- (BOOL)canUndo { return self.past.count > 0; }
- (BOOL)canRedo { return self.future.count > 0; }

- (YTMUListState *)stateOf:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUListState *s = [YTMUListState new];
    s.items = items; s.query = self.query; s.dropped = self.dropped; s.note = self.shortfallNote;
    s.text = self.arrived; s.date = self.arrivedAt; s.unlike = self.unlike; s.even = self.even;
    NSMutableArray *said = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) [said addObject:@[@(it.held), @(it.pin), it.wish ?: (id)[NSNull null]]];
    s.said = said;
    return s;
}

- (NSArray<YTMUPlaylistItem *> *)goTo:(YTMUListState *)s {
    for (YTMUPlaylistItem *it in self.candidates) if (it.stays) { it.held = NO; it.pin = 0; it.wish = nil; }
    for (NSUInteger i = 0; i < s.items.count; i++) {
        YTMUPlaylistItem *it = s.items[i];
        it.held = [s.said[i][0] boolValue]; it.pin = [s.said[i][1] integerValue];
        it.wish = [s.said[i][2] isKindOfClass:[NSDictionary class]] ? s.said[i][2] : nil;
    }
    self.dropped = [s.dropped mutableCopy];
    self.arrived = s.text; self.arrivedAt = s.date; self.unlike = s.unlike; self.even = s.even;
    [self setQueryAndVector:[s.query copy]];
    [self prepareSeeds:nil at:0];
    [self score];
    self.shortfallNote = s.note;
    return s.items;
}

- (void)remember:(NSArray<YTMUPlaylistItem *> *)items { [self remember:items as:@"Changed by hand"]; }
- (void)remember:(NSArray<YTMUPlaylistItem *> *)items as:(NSString *)what {
    [self rememberState:[self stateOf:items]];
    self.touched = nil;
    [self arrivedBy:what];
}
- (void)arrivedBy:(NSString *)what { self.arrived = what.length ? [[what substringToIndex:1].uppercaseString stringByAppendingString:[what substringFromIndex:1]] : @"Changed"; self.arrivedAt = [NSDate date]; }

- (NSIndexSet *)lastIn:(NSArray<YTMUPlaylistItem *> *)items {
    NSArray *touched = self.touched;
    NSIndexSet *at = [items indexesOfObjectsPassingTest:^BOOL(YTMUPlaylistItem *it, NSUInteger i, BOOL *stop) { return [touched containsObject:it]; }];
    return at.count ? at : nil;
}

- (void)rememberState:(YTMUListState *)state {
    [self.past addObject:state];
    if (self.past.count > 50) [self.past removeObjectAtIndex:0];
    [self.future removeAllObjects];
}

- (NSArray<YTMUPlaylistItem *> *)undo:(NSArray<YTMUPlaylistItem *> *)items { return [self go:items from:self.past to:self.future]; }
- (NSArray<YTMUPlaylistItem *> *)redo:(NSArray<YTMUPlaylistItem *> *)items { return [self go:items from:self.future to:self.past]; }

- (NSArray<YTMUPlaylistItem *> *)go:(NSArray<YTMUPlaylistItem *> *)items from:(NSMutableArray<YTMUListState *> *)from to:(NSMutableArray<YTMUListState *> *)to {
    YTMUListState *s = from.lastObject;
    if (!s) return nil;
    [to addObject:[self stateOf:items]];
    [from removeLastObject];
    self.touched = nil;
    return [self goTo:s];
}

#pragma mark - Which songs are meant

// Looks at the songs by other wishes than the list's for a moment.
- (void)aside:(YTMUListPart *)part do:(void (^)(void))block {
    NSArray<YTMUListPart *> *parts = self.parts;
    YTMUVibeQuery *query = self.query;
    NSUInteger known = self.candidates.count;
    self.parts = @[part];
    self.query = part.said; // where songs may come from, and how many by one artist
    self.aside = YES;
    [self score];
    block();
    self.parts = parts;
    self.query = query;
    self.aside = NO;
    if (self.candidates.count > known) [self score];
    else { self.part = nil; [self enter:parts[0]]; }
}

// What a song is on a scale, lowest first for the orders of YTMUListEdit; NAN when it isn't known.
- (double)measure:(YTMUPlaylistItem *)it by:(NSString *)order {
    YTMUSongFeatures *f = it.features;
    double v = NAN;
    BOOL down = NO;
    if ([order isEqualToString:@"slow"] || (down = [order isEqualToString:@"fast"])) v = [f tempo] > 0 ? [f tempo] : NAN;
    else if ([order isEqualToString:@"calm"] || (down = [order isEqualToString:@"wild"])) v = YTMUEnergyOf(f);
    else if ([order isEqualToString:@"sad"] || (down = [order isEqualToString:@"happy"])) v = YTMUValenceOf(f);
    else if ([order isEqualToString:@"old"] || (down = [order isEqualToString:@"new"])) v = f.cameOut ?: NAN;
    else if ([order isEqualToString:@"short"] || (down = [order isEqualToString:@"long"])) v = it.track.duration ?: f.duration ?: NAN;
    else if ([order isEqualToString:@"hidden"] || (down = [order isEqualToString:@"known"])) v = f.rank > 0 ? f.rank : NAN;
    return down ? -v : v;
}

- (NSArray<YTMUPlaylistItem *> *)songs:(NSArray<YTMUPlaylistItem *> *)items by:(NSString *)order {
    NSMutableDictionary<NSNumber *, NSNumber *> *values = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < items.count; i++) { double v = [self measure:items[i] by:order]; if (!isnan(v)) values[@(i)] = @(v); }
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    for (NSUInteger i = 0; i < items.count; i++) [places addObject:@(i)];
    [places sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSNumber *x = values[a], *y = values[b];
        NSComparisonResult c = x && y ? [x compare:y] : x ? NSOrderedAscending : y ? NSOrderedDescending : NSOrderedSame;
        return c ?: [a compare:b];
    }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSNumber *n in places) [out addObject:items[n.unsignedIntegerValue]];
    return out;
}

// Whether a wish is only about how songs feel, not what kind they are.
static BOOL OnlyFeeling(NSDictionary *like) {
    for (NSString *k in @[@"genres", @"styles", @"languages", @"artists", @"vocals", @"year_from", @"year_to", @"new", @"known", @"explicit", @"longer", @"shorter", @"versions", @"popularity", @"exclude_genres", @"exclude_languages", @"exclude_artists"])
        if (like[k]) return NO;
    return YES;
}

// Every song at hand that's like this, whether or not it could be picked. How a song feels has to be
// known; that it's likely Tamil is enough.
- (NSSet<YTMUPlaylistItem *> *)songsLike:(NSDictionary *)like {
    YTMUVibeQuery *q = [[YTMUVibeQuery defaultQuery] queryForPart:like];
    q.prompt = like[@"text"] ?: @"";
    q.sources = YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
    YTMUListPart *part = [self partToJudge:q];
    part.kind = like[@"new"] ? 1 : like[@"known"] ? -1 : 0;
    part.songs = self.candidates.count;
    part.vector = self.queryVector;
    BOOL feeling = OnlyFeeling(like);
    NSMutableSet<YTMUPlaylistItem *> *out = [NSMutableSet set];
    [self aside:part do:^{
        for (YTMUPlaylistItem *it in self.candidates) {
            if (it.fit > YTMUFitUnchecked || (it.fit == YTMUFitUnchecked && (feeling || ![it.off hasPrefix:@"~"]))) continue;
            BOOL explicit_ = it.features.explicitFlag == 1 || it.track.markedExplicit;
            if (like[@"explicit"] && [like[@"explicit"] boolValue] != explicit_) continue;
            if (like[@"longer"] && [self secondsOf:it] <= [like[@"longer"] doubleValue]) continue;
            if (like[@"shorter"] && [self secondsOf:it] >= [like[@"shorter"] doubleValue]) continue;
            [out addObject:it];
        }
    }];
    return out;
}

// "The slow ones" where none is slow, or nearly all are: the slowest of these, the ones that stand out.
- (NSArray<YTMUPlaylistItem *> *)songsOf:(NSArray<YTMUPlaylistItem *> *)items most:(NSDictionary *)like {
    BOOL byEnergy = like[@"energy"] != nil;
    NSNumber *goal = like[@"energy"] ?: like[@"valence"];
    if (!goal) return @[];
    NSString *order = byEnergy ? (goal.doubleValue < 0.5 ? @"calm" : @"wild") : goal.doubleValue < 0.5 ? @"sad" : @"happy";
    double mean = 0;
    for (YTMUPlaylistItem *it in items) mean += [self measure:it by:order] / MAX((NSUInteger)1, items.count);
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPlaylistItem *it in [self songs:items by:order])
        if (out.count < MAX((NSUInteger)1, items.count / 3) && mean - [self measure:it by:order] >= 0.1) [out addObject:it];
    return out;
}

// The songs of the list a phrase means, in the list's order.
- (NSArray<YTMUPlaylistItem *> *)songs:(YTMUSongPick *)pick of:(NSArray<YTMUPlaylistItem *> *)items {
    if (!pick) return @[];
    NSMutableSet<YTMUPlaylistItem *> *in = [NSMutableSet set];
    if (pick.any) for (YTMUSongPick *p in pick.any) [in addObjectsFromArray:[self songs:p of:items]];
    else if (pick.places) {
        [pick.places enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (i < items.count) [in addObject:items[i]]; }];
        // An artist's songs: also those they're only featured on.
        if (pick.like[@"artists"]) {
            NSSet *theirs = [self songsLike:pick.like];
            for (YTMUPlaylistItem *it in items) if ([theirs containsObject:it]) [in addObject:it];
        }
    } else if (pick.locked) { for (YTMUPlaylistItem *it in items) if (it.held) [in addObject:it]; }
    else if (pick.copies) {
        YTMURecordings *seen = [YTMURecordings new];
        for (YTMUPlaylistItem *it in items) {
            YTMURecording *r = it.recording ?: [YTMURecording of:it.track];
            if ([seen find:r]) [in addObject:it];
            [seen add:r as:it];
        }
    } else if (pick.most) {
        NSArray *sorted = [self songs:items by:pick.most];
        for (YTMUPlaylistItem *it in [sorted subarrayWithRange:NSMakeRange(0, MIN(sorted.count, (NSUInteger)MAX(1, pick.number)))])
            if (!isnan([self measure:it by:pick.most])) [in addObject:it];
    } else if (pick.like) {
        NSSet *like = [self songsLike:pick.like];
        for (YTMUPlaylistItem *it in items) if ([like containsObject:it]) [in addObject:it];
        if (OnlyFeeling(pick.like) && !pick.others && (!in.count || in.count * 5 > items.count * 3)) {
            NSArray *most = [self songsOf:items most:pick.like];
            if (most.count) in = [NSMutableSet setWithArray:most];
        }
    }
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) if ([in containsObject:it] != pick.others) [out addObject:it];
    return out;
}

#pragma mark - In words


// "Tamil", "slow", "r&b": what the songs were called, when that's short enough to say again.
static NSString *KindOf(YTMUSongPick *p) {
    NSString *lang = [p.like[@"languages"] firstObject], *artist = [p.like[@"artists"] firstObject];
    if (lang) return [YTMUVibeInterpreter languageName:lang].capitalizedString ?: p.words;
    if (artist || !p.like || p.places || p.like[@"new"] || p.like[@"known"]) return nil;
    return [p.words componentsSeparatedByString:@" "].count <= 2 ? p.words : nil;
}

- (NSString *)name:(NSArray<YTMUPlaylistItem *> *)items of:(YTMUSongPick *)pick {
    if (items.count == 1) return Quoted(items[0]);
    NSString *kind = KindOf(pick);
    return kind.length ? [NSString stringWithFormat:@"%lu %@ songs", (unsigned long)items.count, kind] : Songs(items.count);
}

// Why a phrase meant no song of the list.
- (NSString *)noneOf:(YTMUSongPick *)pick in:(NSArray *)items {
    if ([pick.words isEqualToString:@"this song"]) return @"none of these songs is playing";
    if (pick.locked) return pick.others ? @"every song is locked" : @"no song is locked";
    if (pick.copies) return @"no song is in it twice";
    if (pick.others) return @"no other songs in it";
    NSString *kind = KindOf(pick);
    if (kind.length) return [NSString stringWithFormat:@"no %@ songs in it", kind];
    if (pick.places) return [NSString stringWithFormat:@"there's no %@: it has %@", pick.words ?: @"such song", Songs(items.count)];
    return pick.words.length ? [NSString stringWithFormat:@"no songs like “%@” in it", pick.words] : @"no such songs in it";
}

#pragma mark - New songs for the list

// The rules for songs a change asks for: as the part of the list they're for, with what was said on top.
- (YTMUListPart *)part:(YTMUListPart *)part with:(NSDictionary *)with songs:(NSUInteger)n {
    YTMUVibeQuery *q = with.count ? [self query:part.said inStage:with] : [part.said queryForPart:@{}];
    // Another language, genre or artist brings its own of the rest: Tamil film songs aren't what English ones are to be.
    if (with[@"languages"]) {
        for (NSString *g in part.query.genres) if (!with[@"genres"] && YTMUSceneLanguages(g).count) { q.genres = @[]; q.styles = @[]; }
        NSMutableArray *not = [q.excludeLanguages mutableCopy];
        [not removeObjectsInArray:with[@"languages"]];
        q.excludeLanguages = not;
    }
    if (with[@"genres"] || with[@"styles"]) {
        q.genres = with[@"genres"] ?: @[]; q.styles = with[@"styles"] ?: @[];
        NSMutableArray *not = [q.excludeGenres mutableCopy];
        [not removeObjectsInArray:q.genres];
        q.excludeGenres = not;
        if (!with[@"energy"]) q.energy = q.maxEnergy = -1;
        if (!with[@"languages"]) for (NSString *g in q.genres) if (YTMUSceneLanguages(g).count) q.languages = @[];
    }
    if (with[@"artists"]) {
        q.genres = with[@"genres"] ?: @[]; q.styles = with[@"styles"] ?: @[]; q.languages = with[@"languages"] ?: @[];
        q.yearFrom = [with[@"year_from"] integerValue]; q.yearTo = [with[@"year_to"] integerValue];
        q.energy = q.valence = q.maxEnergy = q.minValence = -1; q.minTempo = q.maxTempo = 0; q.moods = @[]; q.popularity = @""; q.vocals = @"any";
        q.excludeArtists = @[];
    } else if (with.count && q.artists.count && (with[@"languages"] || with[@"genres"] || with[@"new"])) q.artists = @[];
    if (with[@"year_from"] || with[@"year_to"]) { q.yearFrom = [with[@"year_from"] integerValue]; q.yearTo = [with[@"year_to"] integerValue]; }
    if ([with[@"explicit"] isEqual:@NO]) q.allowExplicit = NO;
    if (with[@"new"]) { q.sources |= YTMULibrarySourceEverywhere; q.newAsked = YES; }
    YTMUListPart *p = [self partFor:q];
    p.kind = with[@"new"] ? 1 : with[@"known"] ? -1 : with.count ? 0 : part.kind;
    p.songs = MAX((NSUInteger)1, n);
    NSString *text = with[@"text"];
    p.vector = text.length ? [YTMUFeatureStore embed:text] : part.vector ?: self.queryVector;
    return p;
}

// The songs that could go in by the part at hand, best first: what surely fits, then what may, then
// what comes close. Too few: searches YouTube Music and looks more of them up.
- (NSArray<YTMUPlaylistItem *> *)choices:(NSUInteger)n besides:(NSArray<YTMUPlaylistItem *> *)list if:(BOOL (^)(YTMUPlaylistItem *it))ok asked:(BOOL)asked progress:(YTMUProgress)progress {
    NSSet *in = [NSSet setWithArray:list];
    NSArray<NSArray *> *(^look)(void) = ^NSArray<NSArray *> *{
        NSMutableArray *sure = [NSMutableArray array], *may = [NSMutableArray array], *near = [NSMutableArray array];
        BOOL hear = [self mustHearNewSongs];
        for (YTMUPlaylistItem *it in [self rankedUpTo:YTMUFitClose])
            if (![in containsObject:it] && [self canJoin:it hear:hear] && ![self isUnwanted:it] && (!ok || ok(it))) [it.fit == YTMUFitClose ? near : it.fit == YTMUFitUnchecked && Doubtful(it.off) ? may : sure addObject:it];
        return @[sure, may, near];
    };
    NSArray<NSArray *> *found = look();
    if (found[0].count < n * (asked ? 3 : 2)) {
        if (Everywhere(self.asked)) { [self runSearches:progress from:0.2 to:0.45 parts:self.parts more:NO]; [self score]; }
        [self lookUpLikely:progress from:0.45 to:0.88 seconds:7];
        [self score];
        found = look();
        if (found[0].count < n && Everywhere(self.asked) && !self.cancelled) {
            [self runSearches:progress from:0.88 to:0.9 parts:self.parts more:YES];
            [self score];
            [self lookUpLikely:progress from:0.9 to:0.95 seconds:5];
            [self score];
            found = look();
        }
    }
    // Only what surely fits when there's enough of it.
    NSMutableArray *out = [found[0] mutableCopy];
    if (out.count < n) [out addObjectsFromArray:found[1]];
    if (out.count < n) [out addObjectsFromArray:found[2]];
    return out;
}

// The best of them for a place in the list, given the songs around it. `goal`: about how much energy it should have, NAN any.
- (YTMUPlaylistItem *)bestOf:(NSArray<YTMUPlaylistItem *> *)choices between:(YTMUPlaylistItem *)prev and:(YTMUPlaylistItem *)next in:(NSArray<YTMUPlaylistItem *> *)list
                     instead:(YTMUPlaylistItem *)old goal:(double)goal {
    BOOL theirs = self.wanted.count > 0;
    NSUInteger most = theirs ? NSUIntegerMax : [self artistLimit] > 0 ? (NSUInteger)[self artistLimit] : MAX((NSUInteger)2, list.count / 6);
    if ([self artistLimit] > 0) most = (NSUInteger)[self artistLimit];
    for (int strict = 1; strict >= 0; strict--) {
        YTMUPlaylistItem *best = nil;
        double lowest = DBL_MAX;
        NSUInteger looked = 0;
        for (YTMUPlaylistItem *c in choices) {
            NSUInteger by = 0;
            for (YTMUPlaylistItem *it in list) if (it != old && SameArtist(it, c)) by++;
            if (by >= most && (strict || [self artistLimit] > 0)) continue;
            if (strict && (SameArtist(c, prev) || SameArtist(c, next) || (!theirs && SameArtist(c, old)))) continue;
            double cost = -c.score + 0.3 * c.fit + 0.1 * by - kMixWorth * ChancesAround(c, prev, next);
            if (!isnan(goal)) cost += 0.8 * fabs(YTMUEnergyOf(c.features) - goal);
            if (old && self.query.minutes > 0) cost += fabs([self secondsOf:c] - [self secondsOf:old]) / 120; // the list stays as long
            if (cost < lowest) { lowest = cost; best = c; }
            if (++looked >= 40) break;
        }
        if (best) return best;
    }
    return nil;
}

// Where a new song goes when nothing was said: where it breaks the flow the least.
- (NSUInteger)placeFor:(YTMUPlaylistItem *)it in:(NSArray<YTMUPlaylistItem *> *)list {
    NSUInteger best = list.count;
    double lowest = DBL_MAX, e = YTMUEnergyOf(it.features);
    for (NSUInteger i = 0; i <= list.count; i++) {
        YTMUPlaylistItem *prev = i ? list[i - 1] : nil, *next = i < list.count ? list[i] : nil;
        if ((next.pin == 1) || (prev.pin == -1)) continue;
        double cost = (SameArtist(it, prev) || SameArtist(it, next) ? 2 : 0) - 0.3 * ChancesAround(it, prev, next);
        double around = 0;
        if (prev) around += fabs(YTMUEnergyOf(prev.features) - e);
        if (next) around += fabs(YTMUEnergyOf(next.features) - e);
        cost += around / ((prev != nil) + (next != nil) ?: 1);
        if (prev && next) cost += 0.3 * YTMUMixChance(prev.features, next.features); // two that go together stay together
        if (cost < lowest) { lowest = cost; best = i; }
    }
    return best;
}

// One song by its name: "neon river by nova kay". Nil when YouTube Music has nothing by that name.
- (YTMUPlaylistItem *)songNamed:(NSString *)name {
    NSString *said = Norm(name);
    NSRange by = [said rangeOfString:@" by " options:NSBackwardsSearch];
    NSString *title = by.length ? [said substringToIndex:by.location] : said, *artist = by.length ? [said substringFromIndex:NSMaxRange(by)] : @"";
    NSInteger (^match)(YTMUTrack *) = ^NSInteger(YTMUTrack *t) {
        NSString *its = Norm(t.title), *who = Norm(t.artist);
        NSInteger m = [its isEqualToString:title] || [its isEqualToString:said] ? 4 : [its hasPrefix:[title stringByAppendingString:@" "]] ? 3 : NameIn(title, its) ? 2 : 0;
        if (artist.length) return m && NameIn(artist, who) ? m + 4 : [its isEqualToString:said] ? 4 : 0;
        if (m) return m;
        // Title and artist in one go, without "by": "neon river nova kay"
        NSUInteger words = 0, in = 0;
        NSString *all = [NSString stringWithFormat:@" %@ %@ ", its, who];
        for (NSString *w in [said componentsSeparatedByString:@" "]) { words++; if ([all containsString:[NSString stringWithFormat:@" %@ ", w]]) in++; }
        return words > 1 && in == words ? 3 : words >= 3 && in * 3 >= words * 2 ? 1 : 0;
    };
    YTMUTrack *best = nil;
    NSInteger most = 2; // of theirs, only one it surely is
    for (YTMUTrack *t in self.library) { NSInteger m = match(t); if (m > most) { most = m; best = t; } }
    if (!best) {
        most = 0;
        for (YTMUTrack *t in [YTMUInnerTube searchSongs:name limit:8 error:nil]) { NSInteger m = match(t); if (m > most) { most = m; best = t; } }
    }
    if (!best) return nil;
    BOOL theirs = [self.theirRecordings find:[YTMURecording of:best]] != nil;
    YTMUPlaylistItem *it = [self itemFor:best] ?: [self addTracks:@[best] discovery:!theirs].firstObject;
    if (it && !it.features.metadataDone) [self lookUp:@[it.track] lookups:YTMULookupMetadata | YTMULookupDetails seconds:4 text:nil progress:nil from:0 to:0];
    return it;
}

#pragma mark - The changes

- (void)put:(YTMUPlaylistItem *)it instead:(YTMUPlaylistItem *)old in:(NSMutableArray<YTMUPlaylistItem *> *)list {
    NSInteger pin = old.pin;
    it.part = old.part;
    [self dropItem:old];
    it.pin = pin;
    list[[list indexOfObjectIdenticalTo:old]] = it;
}

// Everything a pick is about that new songs shouldn't be: others for the slow ones aren't slow.
- (NSSet<YTMUPlaylistItem *> *)moreLike:(YTMUSongPick *)pick {
    if (!pick || pick.others) return [NSSet set];
    NSMutableSet *out = [NSMutableSet set];
    if (pick.like) [out unionSet:[self songsLike:pick.like]];
    for (YTMUSongPick *p in pick.any) [out unionSet:[self moreLike:p]];
    return out;
}

// Others for these songs of the list, each where the old one was. Returns the new ones.
- (NSArray<YTMUPlaylistItem *> *)swap:(NSArray<YTMUPlaylistItem *> *)old in:(NSMutableArray<YTMUPlaylistItem *> *)list edit:(YTMUListEdit *)e progress:(YTMUProgress)progress {
    if (e.named) {
        YTMUPlaylistItem *it = [self songNamed:e.named];
        if (!it || [list containsObject:it]) return @[];
        [self put:it instead:old[0] in:list];
        [self.dropped removeObject:it.track.videoId ?: @""];
        it.wish = @{};
        it.why = @"You put it in";
        return @[it];
    }
    NSMutableDictionary *with = [NSMutableDictionary dictionaryWithDictionary:e.with ?: @{}];
    double most = -1, mostSad = -1;
    for (YTMUPlaylistItem *it in old) { most = MAX(most, YTMUEnergyOf(it.features)); mostSad = MAX(mostSad, YTMUValenceOf(it.features)); }
    double lowest = 1, energy = NAN;
    for (YTMUPlaylistItem *it in old) lowest = MIN(lowest, YTMUEnergyOf(it.features));
    if (e.energy || e.valence) {
        // "Make the second half calmer": about as calm as that part is, and some more; songs that are already stay.
        double mean = 0, meanV = 0;
        for (YTMUPlaylistItem *it in old) { mean += YTMUEnergyOf(it.features) / old.count; meanV += YTMUValenceOf(it.features) / old.count; }
        double goal = mean + 0.28 * e.energy, goalV = meanV + 0.28 * e.valence;
        // "The slowest one for something faster": at least as fast as the playlist is.
        double all = 0, allV = 0;
        for (YTMUPlaylistItem *it in list) { all += YTMUEnergyOf(it.features) / list.count; allV += YTMUValenceOf(it.features) / list.count; }
        if (e.energy) goal = e.energy > 0 ? MAX(goal, all) : MIN(goal, all);
        if (e.valence) goalV = e.valence > 0 ? MAX(goalV, allV) : MIN(goalV, allV);
        goal = MIN(0.95, MAX(0.08, goal)); goalV = MIN(0.95, MAX(0.08, goalV));
        if (e.energy) with[@"energy"] = @(energy = goal);
        if (e.valence) with[@"valence"] = @(goalV);
        if (old.count > 1) {
            NSMutableArray *off = [NSMutableArray array];
            for (YTMUPlaylistItem *it in old)
                if ((e.energy && (goal - YTMUEnergyOf(it.features)) * e.energy > 0.1) || (e.valence && (goalV - YTMUValenceOf(it.features)) * e.valence > 0.1)) [off addObject:it];
            old = off;
        }
    }
    NSSet *unlike = [self moreLike:e.songs];
    NSDictionary *like = e.songs.others ? nil : e.songs.like;
    // Those that stand out for being slow make way for faster ones, whatever counts as slow.
    BOOL slower = OnlyFeeling(like ?: @{@"genres": @1}) && like[@"energy"] && [like[@"energy"] doubleValue] < 0.5, wilder = OnlyFeeling(like ?: @{@"genres": @1}) && [like[@"energy"] doubleValue] >= 0.5;
    BOOL sadder = OnlyFeeling(like ?: @{@"genres": @1}) && !like[@"energy"] && like[@"valence"] && [like[@"valence"] doubleValue] < 0.5;
    NSString *order = e.songs.others ? nil : e.songs.most;
    double edge = -DBL_MAX;
    if (order) for (YTMUPlaylistItem *it in old) { double v = [self measure:it by:order]; if (!isnan(v)) edge = MAX(edge, v); }
    // How much energy the new ones should have: as said, as the old ones, or as the songs around those that didn't belong.
    BOOL asOld = !with[@"energy"] && !unlike.count && !order;
    if (with[@"energy"]) energy = [with[@"energy"] doubleValue];

    NSMutableArray<YTMUPlaylistItem *> *news = [NSMutableArray array];
    for (YTMUListPart *part in [self.parts copy]) {
        NSMutableArray<YTMUPlaylistItem *> *mine = [NSMutableArray array];
        for (YTMUPlaylistItem *it in old) if ((it.part < self.parts.count ? it.part : 0) == part.number) [mine addObject:it];
        if (!mine.count) continue;
        BOOL (^ok)(YTMUPlaylistItem *) = ^BOOL(YTMUPlaylistItem *it) {
            double now = YTMUEnergyOf(it.features);
            if ([unlike containsObject:it] || [self.dropped containsObject:it.track.videoId ?: @""]) return NO;
            if ((slower && now < most + 0.05) || (wilder && now > lowest - 0.05) || (sadder && YTMUValenceOf(it.features) < mostSad + 0.05)) return NO;
            if (order && !([self measure:it by:order] > edge)) return NO;
            if (e.energy && (now - energy) * e.energy < -0.12) return NO;
            return YES;
        };
        __block NSUInteger found = 0;
        for (int whole = 0; whole < (with.count ? 2 : 1) && found < mine.count; whole++) {
            // With nothing left that fits the playlist and what was said, what was said goes first.
            YTMUListPart *from = whole ? [self partFor:[self plainQuery]] : part;
            [self aside:[self part:from with:with songs:mine.count - found] do:^{
                NSMutableArray<YTMUPlaylistItem *> *choices = [[self choices:mine.count - found besides:list if:ok asked:with.count > 0 progress:progress] mutableCopy];
                for (YTMUPlaylistItem *o in mine) {
                    NSUInteger i = [list indexOfObjectIdenticalTo:o];
                    if (i == NSNotFound) continue;
                    YTMUPlaylistItem *prev = i ? list[i - 1] : nil, *next = i + 1 < list.count ? list[i + 1] : nil;
                    YTMUPlaylistItem *it = [self bestOf:choices between:prev and:next in:list instead:o goal:asOld ? YTMUEnergyOf(o.features) : energy];
                    if (!it) continue;
                    it.why = [self whyOf:it];
                    [choices removeObjectIdenticalTo:it];
                    [self put:it instead:o in:list];
                    if (with.count) it.wish = with;
                    [news addObject:it];
                    found++;
                }
            }];
        }
    }
    return news;
}

// The playlist's request without what it's about: where songs come from and what's never to be in.
- (YTMUVibeQuery *)plainQuery {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery], *asked = self.query;
    q.sources = asked.sources; q.allowExplicit = asked.allowExplicit; q.discovery = asked.discovery; q.perArtist = asked.perArtist;
    q.excludeArtists = asked.excludeArtists; q.excludeTerms = asked.excludeTerms; q.excludeGenres = asked.excludeGenres; q.excludeLanguages = asked.excludeLanguages;
    q.prompt = q.vibeText = @"";
    return q;
}

// Adds songs as asked, where asked. Returns what it did, in words.
- (NSString *)add:(YTMUListEdit *)e beside:(NSArray<YTMUPlaylistItem *> *)beside to:(NSMutableArray<YTMUPlaylistItem *> *)list progress:(YTMUProgress)progress {
    __block NSInteger at = YTMUEditAnywhere;
    if (e.to != YTMUEditAnywhere) at = MIN(e.to, (NSInteger)list.count);
    if (beside.count) {
        NSUInteger i = [list indexOfObjectIdenticalTo:e.before ? beside.firstObject : beside.lastObject];
        if (i != NSNotFound) at = (NSInteger)i + (e.before ? 0 : 1);
    }
    NSMutableArray<YTMUPlaylistItem *> *added = [NSMutableArray array];
    void (^put)(YTMUPlaylistItem *, NSDictionary *) = ^(YTMUPlaylistItem *it, NSDictionary *wish) {
        NSUInteger i = at >= 0 ? (NSUInteger)at++ : [self placeFor:it in:list];
        it.part = list.count ? list[MIN(i, list.count - 1)].part : 0;
        it.held = NO; it.wish = wish;
        it.pin = e.to == 0 ? 1 : e.to == YTMUEditEnd ? -1 : 0;
        [list insertObject:it atIndex:MIN(i, list.count)];
        [self.dropped removeObject:it.track.videoId ?: @""];
        [added addObject:it];
    };
    if (e.named) {
        if (progress) progress([NSString stringWithFormat:@"Looking for “%@”…", e.named], 0.2);
        YTMUPlaylistItem *it = [self songNamed:e.named];
        if (!it) return [NSString stringWithFormat:@"couldn't find “%@”", e.named];
        if ([list containsObject:it]) return [NSString stringWithFormat:@"%@ is already in it", Quoted(it)];
        put(it, @{});
        it.why = @"You put it in";
        return [NSString stringWithFormat:@"added “%@”", [it label]];
    }
    NSMutableDictionary *with = [NSMutableDictionary dictionaryWithDictionary:e.with ?: @{}];
    if (e.energy || e.valence) {
        double mean = 0, meanV = 0;
        for (YTMUPlaylistItem *it in list) { mean += YTMUEnergyOf(it.features) / list.count; meanV += YTMUValenceOf(it.features) / list.count; }
        if (e.energy) with[@"energy"] = @(MIN(0.95, MAX(0.08, mean + 0.28 * e.energy)));
        if (e.valence) with[@"valence"] = @(MIN(0.95, MAX(0.08, meanV + 0.28 * e.valence)));
    }
    NSUInteger n = (NSUInteger)MAX(1, MIN(100, e.count)), released = 0;
    // "New Tamil songs" are new releases; too few of them: songs new to them.
    BOOL fresh = with[@"year_from"] && !with[@"year_to"] && [[with[@"text"] description] rangeOfString:@"\\bnew\\b" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length;
    for (int whole = 0; whole < (fresh ? 3 : with.count ? 2 : 1) && added.count < n; whole++) {
        if (whole == 2) {
            released = added.count;
            [with removeObjectForKey:@"year_from"];
            with[@"new"] = @YES;
        }
        [self aside:[self part:[self partFor:whole ? [self plainQuery] : self.query] with:with songs:n - added.count] do:^{
            NSMutableArray<YTMUPlaylistItem *> *choices = [[self choices:n - added.count besides:list if:^BOOL(YTMUPlaylistItem *it) { return ![self.dropped containsObject:it.track.videoId ?: @""]; }
                                                                   asked:with.count > 0 progress:progress] mutableCopy];
            while (added.count < n) {
                YTMUPlaylistItem *prev = at > 0 ? list[at - 1] : nil, *next = at >= 0 && at < (NSInteger)list.count ? list[at] : nil;
                YTMUPlaylistItem *it = [self bestOf:choices between:prev and:next in:list instead:nil goal:with[@"energy"] ? [with[@"energy"] doubleValue] : NAN];
                if (!it) break;
                [choices removeObjectIdenticalTo:it];
                put(it, with.count ? with : nil);
                it.why = [self whyOf:it];
            }
        }];
    }
    NSString *lang = [with[@"languages"] firstObject], *kind = lang ? [YTMUVibeInterpreter languageName:lang].capitalizedString : [with[@"artists"] firstObject] ? nil : [with[@"styles"] firstObject] ?: [with[@"genres"] firstObject];
    if (!added.count) return [NSString stringWithFormat:@"no more %@ found%@", kind ? [kind stringByAppendingString:@" songs"] : @"songs for that", Everywhere(self.query) ? @"" : [@" in " stringByAppendingString:WhereText(self.query.sources)]];
    if (with[@"new"] && fresh && added.count > released)
        return [NSString stringWithFormat:@"added %@: %@, so %@ new to you", added.count == 1 ? [NSString stringWithFormat:@"“%@”", [added[0] label]] : [NSString stringWithFormat:@"%lu%@ songs", (unsigned long)added.count, kind ? [@" " stringByAppendingString:kind] : @""],
                released ? @"few new releases" : @"no new releases found", added.count - released == 1 ? @"one is just" : @"some are just"];
    if (added.count == 1) return [NSString stringWithFormat:n > 1 ? @"added “%@”: no more found" : @"added “%@”", [added[0] label]];
    NSString *what = kind ? [NSString stringWithFormat:@"%lu %@ songs", (unsigned long)added.count, kind] : Songs(added.count);
    return added.count < n ? [NSString stringWithFormat:@"added %@: no more found", what] : [@"added " stringByAppendingString:what];
}

// The songs they put first or last, there again after the list was put in order.
- (NSArray<YTMUPlaylistItem *> *)pinned:(NSArray<YTMUPlaylistItem *> *)items as:(NSArray<YTMUPlaylistItem *> *)before {
    NSMutableArray *first = [NSMutableArray array], *rest = [NSMutableArray array], *last = [NSMutableArray array];
    for (YTMUPlaylistItem *it in before) if (it.pin && [items containsObject:it]) [it.pin > 0 ? first : last addObject:it];
    for (YTMUPlaylistItem *it in items) if (![first containsObject:it] && ![last containsObject:it]) [rest addObject:it];
    return [[first arrayByAddingObjectsFromArray:rest] arrayByAddingObjectsFromArray:last];
}

- (NSArray<YTMUPlaylistItem *> *)list:(NSArray<YTMUPlaylistItem *> *)items inOrder:(NSString *)order {
    if ([order isEqualToString:@"reverse"]) return items.reverseObjectEnumerator.allObjects;
    if ([order isEqualToString:@"flow"]) return [self pinned:[self arranged:items] as:items];
    if ([order isEqualToString:@"title"])
        return [items sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) { return [a.track.title ?: @"" localizedCaseInsensitiveCompare:b.track.title ?: @""]; }];
    if ([order isEqualToString:@"artist"]) {
        NSMutableArray *out = [NSMutableArray array];
        for (YTMUPlaylistItem *it in items) if (![out containsObject:it]) for (YTMUPlaylistItem *other in items) if (other == it || (SameArtist(it, other) && ![out containsObject:other])) [out addObject:other];
        return out;
    }
    if (![order isEqualToString:@"shuffle"]) return [self songs:items by:order];
    // Of many shuffles the one with the most changes that can be mixes, and no artist twice in a row.
    NSArray *best = nil;
    double most = -DBL_MAX;
    for (int i = 0; i < 40; i++) {
        NSMutableArray<YTMUPlaylistItem *> *some = [items mutableCopy];
        for (NSUInteger j = some.count; j > 1; j--) [some exchangeObjectAtIndex:j - 1 withObjectAtIndex:arc4random_uniform((uint32_t)j)];
        double v = [YTMUPlaylistEngine mixesIn:some];
        for (NSUInteger j = 1; j < some.count; j++) if (SameArtist(some[j - 1], some[j])) v -= 5;
        if (v > most && ![some isEqualToArray:items]) { most = v; best = some; }
    }
    return best ?: items;
}

static NSString *OrderInWords(NSString *order) {
    return @{@"shuffle": @"shuffled", @"reverse": @"turned around", @"flow": @"put in the order that mixes best", @"artist": @"grouped by artist", @"slow": @"slowest first", @"fast": @"fastest first",
             @"calm": @"calmest first", @"wild": @"wildest first", @"sad": @"saddest first", @"happy": @"happiest first", @"old": @"oldest first", @"new": @"newest first", @"title": @"sorted by title",
             @"long": @"longest first", @"short": @"shortest first", @"known": @"best known first", @"hidden": @"least known first"}[order] ?: @"put in order";
}

// Makes changes to particular songs; `said` gets what was done, or why it couldn't be.
- (NSArray<YTMUPlaylistItem *> *)make:(NSArray<YTMUListEdit *> *)edits in:(NSArray<YTMUPlaylistItem *> *)items said:(NSMutableArray<NSString *> *)said progress:(YTMUProgress)progress {
    if (progress) progress(@"Changing your playlist…", 0.05);
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    // Which songs are meant, by the list as they see it.
    NSMutableArray<NSArray<YTMUPlaylistItem *> *> *meant = [NSMutableArray array], *besides = [NSMutableArray array];
    for (YTMUListEdit *e in edits) {
        [meant addObject:[self songs:e.songs of:items]];
        [besides addObject:[self songs:e.beside of:items]];
    }
    for (NSUInteger n = 0; n < edits.count && !self.cancelled; n++) {
        YTMUListEdit *e = edits[n];
        NSMutableArray<YTMUPlaylistItem *> *songs = [NSMutableArray array];
        // Locked songs stay ("swap everything", "remove the first 5"), unless they're the very ones named or numbered.
        BOOL takes = e.act == YTMUEditSwap || e.act == YTMUEditRemove;
        NSUInteger locked = 0;
        for (YTMUPlaylistItem *it in meant[n]) if (it.held) locked++;
        BOOL pointed = e.songs.pointed || (e.songs.places && !e.songs.others && locked == meant[n].count && locked < list.count);
        if (!takes || pointed) locked = 0;
        for (YTMUPlaylistItem *it in meant[n]) if ([list containsObject:it] && !(locked && it.held)) [songs addObject:it];
        if (e.songs.half && songs.count > 1) { // "less rap": those that fit the least
            NSArray *worst = [songs sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
                return a.score < b.score ? NSOrderedAscending : a.score > b.score ? NSOrderedDescending : NSOrderedSame;
            }];
            [songs removeObjectsInArray:[worst subarrayWithRange:NSMakeRange((songs.count + 1) / 2, songs.count / 2)]];
        }
        NSArray<YTMUPlaylistItem *> *had = [list copy];
        if (e.songs && !songs.count) { [said addObject:meant[n].count && takes ? @"those songs are locked" : [self noneOf:e.songs in:items]]; continue; }
        if (e.beside && !besides[n].count) { [said addObject:[self noneOf:e.beside in:items]]; continue; }
        switch (e.act) {
            case YTMUEditSwap: {
                NSString *name = [self name:songs of:e.songs];
                NSArray<YTMUPlaylistItem *> *news = [self swap:songs in:list edit:e progress:progress];
                NSUInteger done = news.count;
                if (e.energy || e.valence) {
                    NSString *how = e.energy > 0 ? @"wilder" : e.energy < 0 ? @"calmer" : e.valence > 0 ? @"happier" : @"sadder";
                    [said addObject:done ? [NSString stringWithFormat:@"made it %@ there: %lu swapped", how, (unsigned long)done] : [NSString stringWithFormat:@"found nothing %@ for there", how]];
                } else if (!done) [said addObject:e.named ? [NSString stringWithFormat:@"couldn't find “%@”", e.named] : @"no other song fits there"];
                else if (done < songs.count) [said addObject:[NSString stringWithFormat:@"swapped %lu of %@: nothing else fits", (unsigned long)done, name]];
                else [said addObject:done == 1 ? [NSString stringWithFormat:@"swapped %@ for %@", name, Quoted(news[0])] : [@"swapped " stringByAppendingString:name]];
                break;
            }
            case YTMUEditRemove:
                [said addObject:[@"removed " stringByAppendingString:[self name:songs of:e.songs]]];
                for (YTMUPlaylistItem *it in songs) { [self dropItem:it]; [list removeObjectIdenticalTo:it]; }
                break;
            case YTMUEditMove: {
                NSUInteger from = [list indexOfObjectIdenticalTo:songs[0]];
                [list removeObjectsInArray:songs];
                NSInteger to = e.by ? (NSInteger)from + e.by : e.to == YTMUEditAnywhere ? (NSInteger)from : e.to;
                NSString *where = nil;
                if (e.beside) {
                    NSArray<YTMUPlaylistItem *> *near = besides[n];
                    NSUInteger i = [list indexOfObjectIdenticalTo:e.before ? near.firstObject : near.lastObject];
                    if (i == NSNotFound) i = from; // next to itself
                    else i += e.before ? 0 : 1;
                    to = (NSInteger)i;
                    where = [NSString stringWithFormat:@"%@ %@", e.before ? @"before" : @"after", Quoted(e.before ? near.firstObject : near.lastObject)];
                }
                to = MAX(0, MIN(to, (NSInteger)list.count));
                if (!where) where = to == 0 ? @"to the start" : to == (NSInteger)list.count ? @"to the end" : [NSString stringWithFormat:@"to number %ld", (long)to + 1];
                NSInteger pin = e.beside || e.by ? 0 : e.to == 0 ? 1 : e.to == YTMUEditEnd ? -1 : 0;
                if (pin) for (YTMUPlaylistItem *it in list) if (it.pin == pin) it.pin = 0;
                for (YTMUPlaylistItem *it in songs) it.pin = pin;
                [list insertObjects:songs atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)to, songs.count)]];
                [said addObject:[NSString stringWithFormat:@"moved %@ %@", [self name:songs of:e.songs], where]];
                break;
            }
            case YTMUEditTrade:
                if (songs.count != 2) { [said addObject:@"it takes two songs to change places"]; break; }
                [list exchangeObjectAtIndex:[list indexOfObjectIdenticalTo:songs[0]] withObjectAtIndex:[list indexOfObjectIdenticalTo:songs[1]]];
                for (YTMUPlaylistItem *it in songs) it.pin = 0;
                [said addObject:[NSString stringWithFormat:@"%@ and %@ changed places", Quoted(songs[0]), Quoted(songs[1])]];
                break;
            case YTMUEditGather: {
                NSUInteger at = [list indexOfObjectIdenticalTo:songs[0]];
                [list removeObjectsInArray:songs];
                [list insertObjects:songs atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(at, songs.count)]];
                [said addObject:[NSString stringWithFormat:@"put %@ together", [self name:songs of:e.songs]]];
                break;
            }
            case YTMUEditOrder: {
                NSArray *sorted = [self list:list inOrder:e.order];
                if (![e.order isEqualToString:@"flow"]) for (YTMUPlaylistItem *it in list) it.pin = 0;
                [said addObject:[sorted isEqualToArray:list] ? @"it's already in that order" : OrderInWords(e.order)];
                list = [sorted mutableCopy];
                break;
            }
            case YTMUEditAdd:
                [said addObject:[self add:e beside:besides[n] to:list progress:progress]];
                break;
            case YTMUEditLock: case YTMUEditUnlock:
                for (YTMUPlaylistItem *it in songs) it.held = e.act == YTMUEditLock;
                [said addObject:[NSString stringWithFormat:@"%@ %@", e.act == YTMUEditLock ? @"locked" : @"unlocked", [self name:songs of:e.songs]]];
                break;
            default: break;
        }
        if (locked) [said addObject:locked == 1 ? @"the locked one stays" : [NSString stringWithFormat:@"the %lu locked ones stay", (unsigned long)locked]];
        // What "it" is in the next message: the new songs, else those it was about.
        NSMutableArray *about = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) if (![had containsObject:it]) [about addObject:it];
        if (!about.count) for (YTMUPlaylistItem *it in songs) if ([list containsObject:it]) [about addObject:it];
        self.touched = about;
    }
    return list;
}

// Songs they put in or first give way to what they say later about the whole list ("no rap", "only English",
// "make it 90s") when it rules them out; locked ones never.
- (void)letGo:(NSArray<YTMUPlaylistItem *> *)items since:(YTMUVibeQuery *)old {
    NSDictionary *was = [old dictionaryValue], *now = [self.query dictionaryValue];
    NSMutableDictionary *asked = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"exclude_genres", @"exclude_terms", @"exclude_artists", @"exclude_languages", @"vocals", @"year_from", @"year_to"])
        if (now[k] && ![now[k] isEqual:was[k]]) asked[k] = now[k];
    if (asked[@"year_from"] || asked[@"year_to"]) { asked[@"year_from"] = now[@"year_from"] ?: @0; asked[@"year_to"] = now[@"year_to"] ?: @0; }
    // One more language isn't "only" that one.
    NSSet *before = [NSSet setWithArray:old.languages ?: @[]], *after = [NSSet setWithArray:self.query.languages ?: @[]];
    if (after.count && ![after isEqualToSet:before] && !(before.count && [before isSubsetOfSet:after])) asked[@"languages"] = self.query.languages;
    __block BOOL gone = NO;
    void (^judge)(NSDictionary *, BOOL) = ^(NSDictionary *by, BOOL opened) {
        if (!by.count) return;
        YTMUVibeQuery *q = [[YTMUVibeQuery defaultQuery] queryForPart:by];
        q.prompt = @"";
        q.sources = YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
        YTMUListPart *part = [self partToJudge:q];
        part.vector = self.queryVector;
        part.aiming = opened;
        [self aside:part do:^{
            for (YTMUPlaylistItem *it in items) if (it.stays && !it.held && (it.opened || !opened) && it.fit > YTMUFitUnchecked) { it.wish = nil; it.pin = 0; gone = YES; }
        }];
    };
    judge(asked, NO);
    // The songs a list came with also give way to how it's to feel ("calmer"); those put in one by one don't.
    [asked removeAllObjects];
    for (NSString *k in @[@"energy", @"max_energy", @"valence", @"min_valence", @"genres", @"styles", @"min_tempo", @"max_tempo"])
        if (now[k] && ![now[k] isEqual:was[k]]) asked[k] = now[k];
    judge(asked, YES);
    if (gone) [self score]; // judged like any other song from now on
}

// Whether a change only rules songs out or makes the list longer or shorter ("no rap", "only 90s", "make it 10
// songs"): then what still fits stays where it is.
static BOOL OnlyNarrows(YTMUVibeQuery *old, YTMUVibeQuery *now) {
    NSDictionary *was = [old dictionaryValue], *is = [now dictionaryValue];
    NSSet *rules = [NSSet setWithArray:@[@"count", @"count_said", @"everything", @"minutes", @"exclude_genres", @"exclude_terms", @"exclude_artists", @"exclude_languages", @"allow_explicit", @"vocals", @"year_from", @"year_to", @"per_artist", @"languages", @"prompt"]];
    NSSet *lists = [NSSet setWithArray:@[@"genres", @"styles", @"artists", @"seeds", @"similar_artists"]];
    for (NSString *k in is) {
        if ([is[k] isEqual:was[k]]) continue;
        if ([k isEqualToString:@"sources"] && !([is[k] integerValue] & ~[was[k] integerValue])) continue; // "only songs I know"
        if (([k isEqualToString:@"discovery"] || [k isEqualToString:@"new_asked"]) && !([is[@"sources"] integerValue] & YTMULibrarySourceEverywhere)) continue;
        if ([lists containsObject:k] && [[NSSet setWithArray:is[k]] isSubsetOfSet:[NSSet setWithArray:was[k]]]) continue; // "no rap" in a rap and pop list
        if (![rules containsObject:k]) return NO;
        // One more language is more of something.
        if ([k isEqualToString:@"languages"] && [was[k] count] && ![[NSSet setWithArray:is[k]] isSubsetOfSet:[NSSet setWithArray:was[k]]] && [[NSSet setWithArray:was[k]] isSubsetOfSet:[NSSet setWithArray:is[k]]]) return NO;
    }
    return YES;
}

// What's different, but for the words it's said in.
static NSSet<NSString *> *Changes(YTMUVibeQuery *old, YTMUVibeQuery *now) {
    NSDictionary *was = [old dictionaryValue], *is = [now dictionaryValue];
    NSMutableSet *out = [NSMutableSet set];
    for (NSString *k in is) if (![is[k] isEqual:was[k]] && ![@[@"prompt", @"vibe_text", @"typed"] containsObject:k]) [out addObject:k];
    return out;
}

static BOOL OnlyFlows(YTMUVibeQuery *old, YTMUVibeQuery *now) {
    NSSet *changes = Changes(old, now);
    return changes.count && !now.stages.count && [changes isSubsetOfSet:[NSSet setWithObjects:@"arc", @"stages", nil]];
}

// The list as it was, with new songs in the places of those that went, each near the energy of the old one.
- (NSArray<YTMUPlaylistItem *> *)patched:(NSArray<YTMUPlaylistItem *> *)was with:(NSArray<YTMUPlaylistItem *> *)chosen {
    NSMutableArray<YTMUPlaylistItem *> *out = [was mutableCopy], *news = [NSMutableArray array];
    for (YTMUPlaylistItem *it in chosen) if (![was containsObject:it]) [news addObject:it];
    for (YTMUPlaylistItem *old in was) {
        if ([chosen containsObject:old]) continue;
        NSUInteger i = [out indexOfObjectIdenticalTo:old];
        YTMUPlaylistItem *prev = i ? out[i - 1] : nil, *next = nil, *best = nil;
        for (NSUInteger j = i + 1; j < out.count && !next; j++) if ([chosen containsObject:out[j]]) next = out[j];
        double lowest = DBL_MAX;
        for (YTMUPlaylistItem *it in news) {
            double cost = fabs(YTMUEnergyOf(it.features) - YTMUEnergyOf(old.features)) + (SameArtist(it, prev) || SameArtist(it, next) ? 2 : 0) - 0.3 * ChancesAround(it, prev, next);
            if (cost < lowest) { lowest = cost; best = it; }
        }
        if (!best) { [out removeObjectAtIndex:i]; continue; }
        out[i] = best;
        [news removeObjectIdenticalTo:best];
    }
    for (YTMUPlaylistItem *it in news) [out insertObject:it atIndex:[self placeFor:it in:out]];
    return out;
}

- (NSArray<NSString *> *)factsOf:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) {
        YTMUSongFeatures *f = it.features;
        NSMutableArray *facts = [NSMutableArray array];
        if ([f tempo] > 0) [facts addObject:[NSString stringWithFormat:@"%.0f bpm", [f tempo]]];
        [facts addObject:[NSString stringWithFormat:@"energy %.1f, happiness %.1f", YTMUEnergyOf(f), YTMUValenceOf(f)]];
        NSString *lang = [self languageOf:it by:NULL];
        if (lang.length) [facts addObject:[YTMUVibeInterpreter languageName:lang] ?: lang];
        if (f.kinds.count) [facts addObject:f.kinds[0]];
        if (f.cameOut) [facts addObject:[NSString stringWithFormat:@"%ld", (long)f.cameOut]];
        if (it.discovery) [facts addObject:@"new to them"];
        if (it.held) [facts addObject:@"locked"];
        [out addObject:[facts componentsJoinedByString:@", "]];
    }
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)apply:(YTMURefinement *)r to:(NSArray<YTMUPlaylistItem *> *)items
                               summary:(NSString **)summary progress:(YTMUProgress)progress {
    self.changed = NO;
    if (!r.understood || !r.query || self.cancelled) {
        if (summary) *summary = r.explanation.length ? r.explanation : @"Nothing changed";
        return items;
    }
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    self.refining = YES;
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    NSMutableArray<YTMUListEdit *> *edits = [NSMutableArray array];
    BOOL went = NO;
    NSString *then = nil;
    YTMUPlaylistItem *playing = r.here >= 0 && r.here < (NSInteger)items.count ? items[(NSUInteger)r.here] : nil;
    for (YTMUListEdit *e in r.edits) {
        if (e.act != YTMUEditUndo && e.act != YTMUEditRedo) { [edits addObject:e]; continue; }
        // Back or forth first; anything else in the message is about the list that gives.
        NSArray *there = e.act == YTMUEditUndo ? [self undo:items] : [self redo:items];
        if (there) { items = there; went = YES; }
        then = e.then;
        [said addObject:e.act == YTMUEditUndo ? (there ? @"back to how it was" : @"there's nothing to undo") : there ? @"done again" : @"there's nothing to redo"];
    }
    YTMUListState *before = [self stateOf:items];
    NSString *previousNote = self.shortfallNote;
    NSMutableArray<YTMUPlaylistItem *> *list = edits.count ? [[self make:edits in:items said:said progress:progress] mutableCopy] : [items mutableCopy];
    if (!list.count && items.count) { // a playlist without songs is none
        [self goTo:before];
        list = [items mutableCopy];
        [said setArray:@[@"that would leave no songs, so nothing changed"]];
    }
    BOOL queryChanged = r.queryChanged && !went;
    YTMUVibeQuery *old = self.query, *query = went ? [old copy] : r.query;
    // The length is theirs now: later changes don't fill it up again. Unless a new length was asked for.
    if (![list isEqualToArray:items] && query.count == old.count && !query.minutes) query.count = MAX((NSUInteger)1, list.count);
    if (list.count != items.count) self.shortfallNote = nil;
    BOOL edited = ![list isEqualToArray:items];
    NSUInteger dropped = 0, filled = 0;

    if (queryChanged && OnlyFlows(old, query) && list.count > 1) list = [[self list:list flowing:query] mutableCopy]; // the same songs in another order
    else if (!queryChanged) {
        // What was taken out for good ("remove the rap songs"), for songs that come in later.
        if (![[query dictionaryValue] isEqualToDictionary:[old dictionaryValue]]) { [self setQueryAndVector:query]; [self score]; [self settle:list]; }
    } else {
        BOOL sourcesChanged = old.sources != query.sources, small = OnlyNarrows(old, query);
        NSSet *changes = Changes(old, query);
        self.longer = [changes isSubsetOfSet:[NSSet setWithObjects:@"count", @"count_said", @"everything", @"minutes", nil]] && (query.minutes > 0 ? query.minutes * 60 > [self secondsOfAll:list] : query.count > list.count);
        // The song others are to be like is one they like: it stays.
        for (YTMUPlaylistItem *it in list) for (NSString *like in query.seeds) if (![old.seeds containsObject:like] && !it.wish && [Norm(like) isEqualToString:Norm([it label])]) it.wish = @{};
        // How well each fits now: what's as good after the change stays.
        NSMapTable<YTMUPlaylistItem *, NSNumber *> *fits = [NSMapTable strongToStrongObjectsMapTable];
        for (YTMUListPart *part in self.parts) {
            [self enter:part];
            for (YTMUPlaylistItem *it in list) if ((it.part < self.parts.count ? it.part : 0) == part.number) [fits setObject:@(it.fit) forKey:it];
        }
        [self setQueryAndVector:query];
        if (progress) progress(@"Updating your playlist…", 0.05);
        [self prepareSeeds:progress at:0.08];
        if (sourcesChanged) [self addLibraryPool:progress from:0.1 to:0.2];
        [self score];
        [self runSearches:progress from:0.2 to:0.4]; // only what's new: another language, era, artist, or Everywhere
        [self score];
        [self lookUpLikely:progress from:0.4 to:0.88 seconds:10];
        // The songs a list came with, before any of them has to go for how it sounds.
        NSMutableArray<YTMUTrack *> *unheard = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) if (it.opened && it.stays && !it.features.soundDone) [unheard addObject:it.track];
        if (unheard.count && (query.energy != old.energy || query.maxEnergy != old.maxEnergy || query.valence != old.valence || query.minValence != old.minValence))
            [self lookUp:unheard lookups:[self lookupsNeeded] | ([YTMUFeatureStore canListen] ? YTMULookupSound : 0) seconds:10 text:@"Listening to the songs in it" progress:progress from:0.88 to:0.9];
        [self score];
        if (progress) progress(@"Putting it together…", 0.92);

        [self letGo:list since:old];
        NSMutableArray<YTMUPlaylistItem *> *stay = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) if (it.stays || self.longer) [stay addObject:it];
        self.sparing = Everywhere(self.query);
        NSArray<YTMUPlaylistItem *> *fresh = [self pickKeeping:stay];
        self.sparing = NO;
        // Too few: look further, as when a list is made.
        NSArray<YTMUListPart *> *lacking = Everywhere(self.query) ? [self partsLacking:fresh] : @[];
        if (lacking.count) {
            [self runSearches:progress from:0.88 to:0.9 parts:lacking more:YES];
            [self score];
            [self lookUpLikely:progress from:0.9 to:0.92 seconds:7];
            [self score];
            fresh = [self pickKeeping:stay];
        }
        NSMutableSet *freshIds = [NSMutableSet set];
        YTMUFit level = YTMUFitUnchecked;
        for (YTMUPlaylistItem *it in fresh) { [freshIds addObject:it.track.videoId ?: @""]; level = MAX(level, it.fit); }
        // Keep songs that still fit and are still among the better matches of a part; replace the rest.
        NSMutableArray<YTMUPlaylistItem *> *keep = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) if ([freshIds containsObject:it.track.videoId]) [keep addObject:it];
        for (YTMUListPart *part in self.parts) {
            [self enter:part];
            NSArray<YTMUPlaylistItem *> *ranked = [self ranked];
            double threshold = ranked.count ? ranked[MIN(ranked.count - 1, part.songs * 3 / 2)].score : 0;
            for (YTMUPlaylistItem *it in list) {
                if ([keep containsObject:it]) continue;
                BOOL still = self.longer || (small && (it.part < self.parts.count ? it.part : 0) == part.number && it.fit <= MAX(level, (YTMUFit)[[fits objectForKey:it] integerValue]));
                if (still || (it.fit <= level && it.score >= threshold)) [keep addObject:it];
            }
        }
        // The best of them, when there are more than the list is to have; what they put in themselves first.
        NSArray *chosen = [self pickKeeping:[keep sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
            if (a.stays != b.stays) return a.stays ? NSOrderedAscending : NSOrderedDescending;
            return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : NSOrderedSame;
        }]];
        NSUInteger stayed = 0;
        for (YTMUPlaylistItem *it in list) if ([chosen containsObject:it]) stayed++;
        dropped = list.count - stayed;
        filled = chosen.count - stayed;
        self.longer = NO;
        [self measureSpeeds:chosen seconds:5 progress:progress from:0.92 to:0.97];
        NSArray *was = list;
        BOOL mostly = stayed * 2 >= was.count && filled <= MAX(stayed, (NSUInteger)3); // else it's a new list, put in order like one
        if (!mostly && chosen.count < was.count) mostly = filled == 0; // only shorter
        list = small && mostly ? [[self patched:was with:chosen] mutableCopy] : [[self pinned:[self ordered:chosen keeping:keep] as:was] mutableCopy];
        self.shortfallNote = [self noteFor:list];
        [self countThose:list];
        if (!list.count) {
            // Nothing fits the change: the playlist and the request stay as they
            // were. Returns no songs, with why in the summary.
            NSString *why = self.shortfallNote;
            [self goTo:before];
            self.shortfallNote = previousNote;
            self.refining = NO;
            [library endForegroundWork];
            if (summary) *summary = why.length ? why : @"Couldn't find songs for that change.";
            return @[];
        }
    }
    YTMUListState *after = [self stateOf:list];
    BOOL differs = ![after.items isEqualToArray:before.items] || ![after.said isEqualToArray:before.said] || queryChanged;
    if (differs) { [self rememberState:before]; self.arrivedAt = [NSDate date]; }
    self.changed = differs || went;
    if (queryChanged && !edits.count) self.touched = nil;
    self.refining = NO;
    [library endForegroundWork];

    if (queryChanged) {
        [said addObject:r.explanation.length ? r.explanation : @"updated"];
        NSUInteger replaced = MIN(dropped, filled), added = filled - replaced, removed = dropped - replaced;
        if (replaced) [said addObject:[NSString stringWithFormat:@"%lu replaced", (unsigned long)replaced]];
        if (added) [said addObject:[NSString stringWithFormat:@"%lu added", (unsigned long)added]];
        if (removed) [said addObject:[NSString stringWithFormat:@"%lu removed", (unsigned long)removed]];
        if (!replaced && !added && !removed && !edited) [said addObject:@"kept the same songs"];
    } else if (r.explanation.length && !r.edits.count) [said addObject:r.explanation];
    if (then.length && !self.cancelled) { // "undo that and make it 90s"
        NSMutableArray *titles = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) [titles addObject:[it label]];
        NSUInteger here = playing ? [list indexOfObjectIdenticalTo:playing] : NSNotFound;
        YTMURefinement *more = [YTMUVibeInterpreter refine:self.query with:then currentTitles:titles facts:[self factsOf:list]
                                                      here:here == NSNotFound ? -1 : (NSInteger)here last:nil usedAI:NULL];
        NSString *next = nil;
        BOOL changed = self.changed;
        NSArray *after = [self apply:more to:list summary:&next progress:progress];
        self.changed = self.changed || changed;
        if (next.length) [said addObject:next];
        if (after.count) list = [after mutableCopy];
    }
    NSString *all = [said componentsJoinedByString:@" · "];
    if (differs) [self arrivedBy:all];
    if (summary) *summary = all;
    return list;
}

#pragma mark - With a finger

// How alike two songs are, 0 to 1: how they sound, else how wild and bright they are.
static double Alike(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
    YTMUSoundLabels *x = a.features.sound, *y = b.features.sound;
    if (x.fingerprint && y.fingerprint) return [x similarityTo:y];
    return MAX(0, 1 - fabs(YTMUEnergyOf(a.features) - YTMUEnergyOf(b.features)) - 0.5 * fabs(YTMUValenceOf(a.features) - YTMUValenceOf(b.features)));
}

- (BOOL)isUnwanted:(YTMUPlaylistItem *)it {
    for (NSArray *u in self.unlike) if (Alike(it, u[0]) > [u[1] doubleValue]) return YES;
    return NO;
}

static NSString *These(NSArray<YTMUPlaylistItem *> *songs) { return songs.count == 1 ? Quoted(songs[0]) : Songs(songs.count); }

// A change with the wording of its own (nil: as apply: puts it).
- (NSArray<YTMUPlaylistItem *> *)apply:(NSArray<YTMUListEdit *> *)edits query:(YTMUVibeQuery *)query to:(NSArray<YTMUPlaylistItem *> *)items as:(NSString *(^)(NSArray<YTMUPlaylistItem *> *now))words
                               summary:(NSString **)summary progress:(YTMUProgress)progress {
    YTMURefinement *r = [YTMURefinement new];
    r.understood = YES; r.here = -1; r.edits = edits ?: @[];
    r.query = query ?: [self.query copy]; r.queryChanged = query != nil;
    NSString *did = nil;
    NSArray<YTMUPlaylistItem *> *now = [self apply:r to:items summary:&did progress:progress];
    NSString *mine = self.changed && now.count ? words(now) : nil;
    if (did.length) did = [[did substringToIndex:1].uppercaseString stringByAppendingString:[did substringFromIndex:1]];
    if (mine) { [self arrivedBy:mine]; did = mine; }
    if (summary) *summary = did;
    return now;
}

static NSUInteger NewIn(NSArray *now, NSArray *was) {
    NSUInteger n = 0;
    for (id it in now) if (![was containsObject:it]) n++;
    return n;
}

- (NSArray<YTMUPlaylistItem *> *)do:(YTMUEditAct)act with:(NSIndexSet *)places in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress {
    NSMutableIndexSet *there = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < items.count; i++) if ([places containsIndex:i]) [there addIndex:i];
    places = there;
    if (!places.count) { self.changed = NO; if (summary) *summary = nil; return items; }
    NSArray<YTMUPlaylistItem *> *songs = [items objectsAtIndexes:places];
    YTMUListEdit *e = [YTMUListEdit new];
    e.act = act; e.to = act == YTMUEditMove ? 0 : YTMUEditAnywhere;
    e.songs = [YTMUSongPick new];
    e.songs.places = places; e.songs.pointed = YES;
    return [self apply:@[e] query:nil to:items as:^NSString *(NSArray<YTMUPlaylistItem *> *now) {
        switch (act) {
            case YTMUEditMove: return [NSString stringWithFormat:@"Moved %@ to the top", These(songs)];
            case YTMUEditLock: return [@"Kept " stringByAppendingString:These(songs)];
            case YTMUEditUnlock: return [NSString stringWithFormat:@"%@ can change again", These(songs)];
            case YTMUEditRemove: return [@"Removed " stringByAppendingString:These(songs)];
            case YTMUEditSwap: return songs.count > 1 && NewIn(now, items) == songs.count ? [@"Swapped " stringByAppendingString:Songs(songs.count)] : nil;
            default: return nil;
        }
    } summary:summary progress:progress];
}

- (NSArray<YTMUPlaylistItem *> *)remake:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress {
    NSIndexSet *rest = [items indexesOfObjectsPassingTest:^BOOL(YTMUPlaylistItem *it, NSUInteger i, BOOL *stop) { return !it.held; }];
    if (!rest.count) { self.changed = NO; if (summary) *summary = @"You kept every song"; return items; }
    YTMUListEdit *e = [YTMUListEdit new];
    e.act = YTMUEditSwap; e.to = YTMUEditAnywhere;
    e.songs = [YTMUSongPick new];
    e.songs.places = rest;
    NSUInteger kept = items.count - rest.count;
    return [self apply:@[e] query:nil to:items as:^NSString *(NSArray<YTMUPlaylistItem *> *now) {
        NSUInteger n = NewIn(now, items);
        NSString *news = n == 1 ? @"1 new song" : [NSString stringWithFormat:@"%lu new songs", (unsigned long)n], *enough = n < rest.count ? @": nothing else fits" : @"";
        return kept ? [NSString stringWithFormat:@"Kept %lu, picked %@ around %@%@", (unsigned long)kept, news, kept == 1 ? @"it" : @"them", enough] : [NSString stringWithFormat:@"Picked %@%@", news, enough];
    } summary:summary progress:progress];
}

// By different artists while there are enough.
- (NSArray<YTMUPlaylistItem *> *)some:(NSUInteger)n of:(NSArray<YTMUPlaylistItem *> *)choices between:(YTMUPlaylistItem *)prev and:(YTMUPlaylistItem *)next in:(NSArray<YTMUPlaylistItem *> *)list instead:(YTMUPlaylistItem *)old {
    NSMutableArray<YTMUPlaylistItem *> *left = [choices mutableCopy], *out = [NSMutableArray array], *again = [NSMutableArray array];
    while (out.count < n) {
        YTMUPlaylistItem *it = [self bestOf:left between:prev and:next in:list instead:old goal:old ? YTMUEnergyOf(old.features) : NAN];
        if (!it) {
            if (!again.count) break;
            left = again; again = [NSMutableArray array];
            continue;
        }
        it.why = [self whyOf:it];
        [out addObject:it];
        for (YTMUPlaylistItem *c in [left copy]) if (c == it || SameArtist(c, it)) { [left removeObjectIdenticalTo:c]; if (c != it) [again addObject:c]; }
    }
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)othersFor:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items count:(NSUInteger)n progress:(YTMUProgress)progress {
    if (index >= items.count) return @[];
    YTMUPlaylistItem *old = items[index];
    __block NSArray *out = @[];
    YTMUListPart *part = self.parts[old.part < self.parts.count ? old.part : 0];
    [self aside:[self part:part with:@{} songs:n] do:^{
        NSArray *choices = [self choices:n * 2 besides:items if:^BOOL(YTMUPlaylistItem *it) { return ![self.dropped containsObject:it.track.videoId ?: @""]; } asked:NO progress:progress];
        out = [self some:n of:choices between:index ? items[index - 1] : nil and:index + 1 < items.count ? items[index + 1] : nil in:items instead:old];
    }];
    [self settle:items];
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)fitting:(NSUInteger)n for:(NSArray<YTMUPlaylistItem *> *)items progress:(YTMUProgress)progress {
    __block NSArray *out = @[];
    [self aside:[self part:[self partFor:self.query] with:@{} songs:n] do:^{
        NSArray *choices = [self choices:n * 2 besides:items if:^BOOL(YTMUPlaylistItem *it) { return ![self.dropped containsObject:it.track.videoId ?: @""]; } asked:NO progress:progress];
        out = [self some:n of:choices between:nil and:nil in:items instead:nil];
    }];
    [self settle:items];
    return out;
}

// The length is theirs now: later changes don't fill it up again.
- (void)lengthOf:(NSArray<YTMUPlaylistItem *> *)list {
    if (self.query.minutes > 0 || self.query.count == list.count || !list.count) return;
    YTMUVibeQuery *q = [self.query copy];
    q.count = list.count;
    [self setQueryAndVector:q]; [self score]; [self settle:list];
}

- (NSArray<YTMUPlaylistItem *> *)choose:(YTMUPlaylistItem *)item at:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    if (index >= items.count || !item || [items containsObject:item]) return items;
    [self remember:items as:[NSString stringWithFormat:@"Swapped in %@", Quoted(item)]];
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    [self put:item instead:items[index] in:list];
    [self.dropped removeObject:item.track.videoId ?: @""];
    item.wish = @{};
    self.touched = @[item];
    [self settle:list];
    return list;
}

- (NSArray<YTMUPlaylistItem *> *)add:(NSArray<YTMUTrack *> *)songs to:(NSArray<YTMUPlaylistItem *> *)items at:(NSInteger)index progress:(YTMUProgress)progress {
    YTMULibrary *library = [YTMULibrary shared];
    [library beginForegroundWork];
    NSMutableArray<YTMUPlaylistItem *> *news = [NSMutableArray array];
    for (YTMUTrack *t in songs) {
        YTMUPlaylistItem *it = [self itemFor:t] ?: [self addTracks:@[t] discovery:![self.theirRecordings find:[YTMURecording of:t]]].firstObject;
        if (it && ![items containsObject:it] && ![news containsObject:it]) [news addObject:it];
    }
    if (news.count) {
        // How they sound says where they go.
        [self lookUp:[news valueForKey:@"track"] lookups:[self lookupsNeeded] | YTMULookupMetadata | YTMULookupDetails seconds:5 text:@"Getting to know the song" progress:progress from:0.1 to:0.6];
        [self measureSpeeds:news seconds:4 progress:progress from:0.6 to:0.95];
        [self remember:items as:[@"Added " stringByAppendingString:These(news)]];
        NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
        NSInteger at = index;
        for (YTMUPlaylistItem *it in news) {
            NSUInteger i = at >= 0 ? MIN((NSUInteger)at, list.count) : [self placeFor:it in:list];
            if (at >= 0) at++;
            it.part = list.count ? list[MIN(i, list.count - 1)].part : 0;
            it.held = NO; it.pin = 0; it.wish = @{};
            it.why = @"You put it in";
            [self.dropped removeObject:it.track.videoId ?: @""];
            [list insertObject:it atIndex:i];
        }
        [self score];
        [self lengthOf:list];
        [self settle:list];
        self.touched = news;
        items = list;
    }
    [library endForegroundWork];
    return news.count ? items : nil;
}

- (NSArray<YTMUPlaylistItem *> *)move:(NSUInteger)from to:(NSUInteger)to in:(NSArray<YTMUPlaylistItem *> *)items {
    if (from >= items.count || from == to) return items;
    YTMUPlaylistItem *it = items[from];
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    [list removeObjectAtIndex:from];
    to = MIN(to, list.count);
    [self remember:items as:[NSString stringWithFormat:@"Moved %@ to number %lu", Quoted(it), (unsigned long)to + 1]];
    [list insertObject:it atIndex:to];
    it.pin = 0;
    self.touched = @[it];
    return list;
}

- (NSArray<YTMUPlaylistItem *> *)pin:(NSUInteger)index first:(BOOL)first in:(NSArray<YTMUPlaylistItem *> *)items {
    if (index >= items.count) return items;
    YTMUPlaylistItem *it = items[index];
    [self remember:items as:[NSString stringWithFormat:@"%@ goes %@", Quoted(it), first ? @"first" : @"last"]];
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    [list removeObjectAtIndex:index];
    for (YTMUPlaylistItem *o in list) if (o.pin == (first ? 1 : -1)) o.pin = 0;
    [list insertObject:it atIndex:first ? 0 : list.count];
    it.pin = first ? 1 : -1;
    self.touched = @[it];
    return list;
}

- (NSArray<YTMUPlaylistItem *> *)flow:(NSString *)arc in:(NSArray<YTMUPlaylistItem *> *)items {
    NSString *name = @{@"peak": @"peak in the middle", @"build": @"build up", @"winddown": @"wind down", @"waves": @"waves"}[arc] ?: @"steady";
    [self remember:items as:[@"New flow: " stringByAppendingString:name]];
    YTMUVibeQuery *q = [self.query copy];
    q.arc = arc; q.stages = @[];
    return [self list:items flowing:q];
}

- (NSArray<YTMUPlaylistItem *> *)list:(NSArray<YTMUPlaylistItem *> *)items flowing:(YTMUVibeQuery *)q {
    // Which share of the list each was picked for ("half Tamil") stays.
    NSMapTable<YTMUPlaylistItem *, NSNumber *> *shares = [NSMapTable strongToStrongObjectsMapTable];
    for (YTMUPlaylistItem *it in items) [shares setObject:@(it.part < self.parts.count ? self.parts[it.part].share : 0) forKey:it];
    self.even = [q.arc isEqualToString:@"steady"];
    [self setQueryAndVector:q];
    [self score];
    // The wildest songs go to the wildest stages, as many as each is to have.
    NSUInteger stages = 1, planned = 0, given = 0;
    for (YTMUListPart *p in self.parts) { stages = MAX(stages, p.stage + 1); planned += p.songs; }
    NSMutableArray<NSMutableDictionary *> *rooms = [NSMutableArray array];
    double sum = 0;
    for (NSUInteger s = 0; s < stages; s++) {
        double energy = -1;
        for (YTMUListPart *p in self.parts) if (p.stage == s) { sum += p.songs; energy = p.query.energy; }
        NSUInteger upTo = s + 1 == stages ? items.count : (NSUInteger)lround(items.count * sum / MAX(1, planned));
        [rooms addObject:[@{@"stage": @(s), @"energy": @(energy), @"room": @(upTo - MIN(upTo, given))} mutableCopy]];
        given = MAX(given, upTo);
    }
    NSArray<YTMUPlaylistItem *> *wildest = [items sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
        double x = YTMUEnergyOf(a.features), y = YTMUEnergyOf(b.features);
        return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame;
    }];
    for (YTMUPlaylistItem *it in wildest) {
        NSMutableDictionary *best = nil;
        for (NSMutableDictionary *r in rooms) {
            if (![r[@"room"] integerValue]) continue;
            double more = [r[@"energy"] doubleValue] - [best[@"energy"] doubleValue];
            if (!best || more > 0.01 || (more > -0.01 && [r[@"room"] integerValue] > [best[@"room"] integerValue])) best = r; // stages alike take turns
        }
        best[@"room"] = @([best[@"room"] integerValue] - 1);
        NSUInteger stage = [best[@"stage"] unsignedIntegerValue], share = [[shares objectForKey:it] unsignedIntegerValue], part = NSNotFound;
        for (YTMUListPart *p in self.parts) if (p.stage == stage && (part == NSNotFound || p.share == share)) part = p.number;
        it.part = part == NSNotFound ? 0 : part;
    }
    [self settle:items];
    NSArray *out = [self pinned:[self arranged:items] as:items];
    [self settle:out];
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)change:(YTMUVibeQuery *)query in:(NSArray<YTMUPlaylistItem *> *)items as:(NSString *)what summary:(NSString **)summary progress:(YTMUProgress)progress {
    if (!Changes(self.query, query).count) { self.changed = NO; if (summary) *summary = @"Nothing changed"; return items; }
    if (OnlyFlows(self.query, query)) {
        NSArray *out = [self flow:query.arc in:items];
        self.changed = YES;
        if (summary) *summary = self.arrived;
        return out;
    }
    YTMURefinement *r = [YTMURefinement new];
    r.understood = r.queryChanged = YES; r.here = -1; r.edits = @[]; r.query = query; r.explanation = what;
    return [self apply:r to:items summary:summary progress:progress];
}

- (NSArray<YTMUPlaylistItem *> *)without:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress {
    NSString *name = item.features.artist.length ? item.features.artist : PrimaryPiece(item.track.artist);
    YTMUVibeQuery *q = [self.query copy];
    NSMutableArray *not = [q.excludeArtists ?: @[] mutableCopy], *wanted = [NSMutableArray array];
    [not addObject:name.lowercaseString ?: @""];
    for (NSString *a in q.artists) if (![Norm(a) isEqualToString:Norm(name)]) [wanted addObject:a];
    q.excludeArtists = not; q.artists = wanted;
    // Theirs that were locked or put in go too: it's said of one of them.
    YTMUListState *before = [self stateOf:items];
    for (YTMUPlaylistItem *it in items) if (SameArtist(it, item)) { it.held = NO; it.wish = nil; it.pin = 0; }
    NSArray *now = [self apply:nil query:q to:items as:^NSString *(NSArray *list) { return [@"No more " stringByAppendingString:name ?: @""]; } summary:summary progress:progress];
    if (self.changed && self.past.count) self.past[self.past.count - 1] = before;
    else [self restore:before];
    return now;
}

// What was said of the songs, as it was.
- (void)restore:(YTMUListState *)s {
    for (NSUInteger i = 0; i < s.items.count; i++) {
        s.items[i].held = [s.said[i][0] boolValue]; s.items[i].pin = [s.said[i][1] integerValue];
        s.items[i].wish = [s.said[i][2] isKindOfClass:[NSDictionary class]] ? s.said[i][2] : nil;
    }
}

- (NSArray<YTMUPlaylistItem *> *)moreLike:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress {
    YTMUVibeQuery *q = [self.query copy];
    NSMutableArray *seeds = [q.seeds ?: @[] mutableCopy];
    [seeds removeObject:[item label]];
    [seeds addObject:[item label]];
    while (seeds.count > 3) [seeds removeObjectAtIndex:0];
    q.seeds = seeds;
    return [self apply:nil query:q to:items as:^NSString *(NSArray *list) { return [@"More like " stringByAppendingString:Quoted(item)]; } summary:summary progress:progress];
}

- (NSArray<YTMUPlaylistItem *> *)lessLike:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress {
    NSUInteger at = [items indexOfObjectIdenticalTo:item];
    if (at == NSNotFound) { self.changed = NO; return items; }
    // Alike is more so than the others here are: halfway from the average to the closest.
    double mean = 0, most = 0;
    for (YTMUPlaylistItem *it in items) if (it != item) { double v = Alike(it, item); mean += v / MAX((NSUInteger)1, items.count - 1); most = MAX(most, v); }
    double much = mean + (most - mean) * 0.5;
    NSMutableArray<YTMUPlaylistItem *> *near = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) if (it != item && !it.held && Alike(it, item) > much) [near addObject:it];
    [near sortUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) { double x = Alike(a, item), y = Alike(b, item); return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame; }];
    NSMutableIndexSet *places = [NSMutableIndexSet indexSetWithIndex:at];
    for (NSUInteger i = 0; i < MIN(near.count, MAX((NSUInteger)1, items.count / 4)); i++) [places addIndex:[items indexOfObjectIdenticalTo:near[i]]];
    YTMUListEdit *e = [YTMUListEdit new];
    e.act = YTMUEditSwap; e.to = YTMUEditAnywhere;
    e.songs = [YTMUSongPick new];
    e.songs.places = places; e.songs.pointed = YES;
    YTMUListState *before = [self stateOf:items];
    self.unlike = [self.unlike ?: @[] arrayByAddingObject:@[item, @(much)]];
    NSArray *now = [self apply:@[e] query:nil to:items as:^NSString *(NSArray *list) { return [NSString stringWithFormat:@"Less like %@: %@", Quoted(item), NewIn(list, items) == 1 ? @"1 swapped" : [NSString stringWithFormat:@"%lu swapped", (unsigned long)NewIn(list, items)]]; } summary:summary progress:progress];
    if (self.changed && self.past.count) self.past[self.past.count - 1] = before;
    else self.unlike = before.unlike;
    return now;
}

- (NSArray<YTMUListVersion *> *)versions:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableArray *out = [NSMutableArray arrayWithObject:[YTMUListVersion text:self.arrived date:self.arrivedAt songs:items.count]];
    for (YTMUListState *s in self.past.reverseObjectEnumerator) [out addObject:[YTMUListVersion text:s.text date:s.date songs:s.items.count]];
    return out;
}

- (NSArray<YTMUPlaylistItem *> *)back:(NSUInteger)changes from:(NSArray<YTMUPlaylistItem *> *)items {
    if (!changes || changes > self.past.count) return items;
    [self.future addObject:[self stateOf:items]];
    for (NSUInteger i = 1; i < changes; i++) { [self.future addObject:self.past.lastObject]; [self.past removeLastObject]; }
    YTMUListState *s = self.past.lastObject;
    [self.past removeLastObject];
    self.touched = nil;
    return [self goTo:s];
}

// The parts they made themselves, by their names: cut where the fewest songs are under another's.
- (NSArray<YTMUListSection *> *)namedSectionsOf:(NSArray<YTMUPlaylistItem *> *)items {
    NSArray<NSDictionary *> *stages = self.query.stages;
    NSUInteger n = items.count, k = stages.count;
    if (!n || !k) return nil;
    // wrong[s][i]: how many of the first i songs are in the wrong place at best, when they're in the first s + 1 parts.
    NSUInteger *wrong = calloc(k * (n + 1), sizeof(NSUInteger)), *from = calloc(k * (n + 1), sizeof(NSUInteger));
    if (!wrong || !from) { free(wrong); free(from); return nil; }
    for (NSUInteger s = 0; s < k; s++) for (NSUInteger i = 0; i <= n; i++) {
        NSUInteger best = s ? wrong[(s - 1) * (n + 1) + i] : i ? NSNotFound : 0, at = i;
        if (i) {
            YTMUPlaylistItem *it = items[i - 1];
            NSUInteger stage = it.part < self.parts.count ? self.parts[it.part].stage : 0;
            NSUInteger on = wrong[s * (n + 1) + i - 1] + (stage != s);
            if (on < best) { best = on; at = from[s * (n + 1) + i - 1]; }
        }
        wrong[s * (n + 1) + i] = best; from[s * (n + 1) + i] = i ? at : 0;
    }
    NSMutableArray<YTMUListSection *> *out = [NSMutableArray array];
    for (NSUInteger s = k, end = n; s-- > 0;) {
        NSUInteger start = from[s * (n + 1) + end];
        NSString *name = [stages[s][@"name"] length] ? stages[s][@"name"] : [NSString stringWithFormat:@"Part %lu", (unsigned long)s + 1];
        if (end > start) [out insertObject:[YTMUListSection title:name range:NSMakeRange(start, end - start)] atIndex:0];
        end = start;
    }
    free(wrong); free(from);
    return out;
}

- (NSArray<YTMUListSection *> *)sectionsOf:(NSArray<YTMUPlaylistItem *> *)items {
    NSArray *one = @[[YTMUListSection title:@"Songs" range:NSMakeRange(0, items.count)]];
    NSUInteger n = items.count, least = MAX((NSUInteger)1, n / 6);
    if ([self.query.stages.firstObject[@"name"] length]) return [self namedSectionsOf:items] ?: one;
    if (n < 6 || ![self.query.arc isEqualToString:@"peak"] || self.query.stages.count) return one;
    // Where the wild part starts and ends, by how the songs are now: it holds after songs were moved.
    double *upTo = calloc(n + 1, sizeof(double));
    if (!upTo) return one;
    for (NSUInteger i = 0; i < n; i++) upTo[i + 1] = upTo[i] + YTMUEnergyOf(items[i].features);
    double best = 0;
    NSUInteger from = 0, to = 0;
    for (NSUInteger a = least; a + 2 * least <= n; a++) for (NSUInteger b = a + least; b + least <= n; b++) {
        double before = upTo[a] / a, mid = (upTo[b] - upTo[a]) / (b - a), after = (upTo[n] - upTo[b]) / (n - b);
        if (mid < before + 0.08 || mid < after + 0.08) continue;
        double much = (mid - (upTo[a] + upTo[n] - upTo[b]) / (n - (b - a))) * sqrt((double)(b - a) * (n - (b - a)));
        if (much > best) { best = much; from = a; to = b; }
    }
    free(upTo);
    if (!to) return one;
    return @[[YTMUListSection title:@"Warm-up" range:NSMakeRange(0, from)], [YTMUListSection title:@"Peak" range:NSMakeRange(from, to - from)], [YTMUListSection title:@"Cool-down" range:NSMakeRange(to, n - to)]];
}

- (NSTimeInterval)secondsOfAll:(NSArray<YTMUPlaylistItem *> *)items {
    double sum = 0;
    for (YTMUPlaylistItem *it in items) sum += [self secondsOf:it];
    return sum;
}

#pragma mark - Name and cover

// Asks the AI for a name while the songs are being looked up, from the request
// and the likeliest songs, so it's ready when they are.
- (void)startNaming {
    [self startNamingFrom:[self ranked]];
}

- (void)startNamingFrom:(NSArray<YTMUPlaylistItem *> *)items {
    if (![YTMUAIClient namesPlaylists]) return;
    YTMUVibeQuery *q = self.query;
    NSMutableArray *sample = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) { [sample addObject:[it label]]; if (sample.count >= 12) break; }
    NSString *summary = [q summary] ?: @"";
    dispatch_group_t group = dispatch_group_create();
    self.naming = group; self.namingQuery = q; self.aiName = nil;
    __weak YTMUPlaylistEngine *weakSelf = self;
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *named = [YTMUAIClient nameForRequest:q.said ?: @"" summary:summary tracks:sample error:nil];
        YTMUPlaylistEngine *engine = weakSelf;
        if (engine && engine.naming == group) engine.aiName = named;
    });
}

static NSString *StringIn(NSDictionary *d, NSString *key) {
    id v = [d isKindOfClass:[NSDictionary class]] ? d[key] : nil;
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static NSString *WhereFrom(NSArray<YTMUPlaylistItem *> *items) {
    NSUInteger found = 0;
    for (YTMUPlaylistItem *it in items) if (it.discovery) found++;
    return found ? [NSString stringWithFormat:@"%lu of yours, %lu new finds", (unsigned long)(items.count - found), (unsigned long)found] : @"all from your library";
}

+ (NSString *)describe:(NSArray<YTMUPlaylistItem *> *)items {
    return [NSString stringWithFormat:@"%lu %@ · %@", (unsigned long)items.count, items.count == 1 ? @"song" : @"songs", WhereFrom(items)];
}

+ (NSString *)describe:(NSArray<YTMUPlaylistItem *> *)items was:(NSString *)description {
    if (!description.length) return [self describe:items];
    NSRange from = [description rangeOfString:@"(?:all from your library|\\d+ of yours, \\d+ new finds)(?=\\)?$)" options:NSRegularExpressionSearch];
    if (from.location == NSNotFound) return description;
    description = [description stringByReplacingCharactersInRange:from withString:WhereFrom(items)];
    NSRange count = [description rangeOfString:@"^\\d+ songs?(?= · )" options:NSRegularExpressionSearch];
    return count.location == NSNotFound ? description
        : [description stringByReplacingCharactersInRange:count withString:[NSString stringWithFormat:@"%lu %@", (unsigned long)items.count, items.count == 1 ? @"song" : @"songs"]];
}

- (NSDictionary *)nameFor:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUVibeQuery *q = self.query;
    if (self.title.length) return @{@"title": self.title, @"description": [YTMUPlaylistEngine describe:items]};
    if ([YTMUAIClient namesPlaylists]) {
        // Usually asked while the songs were looked up; waits a few seconds at most.
        if (!self.naming || self.namingQuery != q) [self startNamingFrom:items];
        dispatch_group_t naming = self.naming;
        if (naming) dispatch_group_wait(naming, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)));
        NSDictionary *named = naming ? self.aiName : nil;
        NSString *title = StringIn(named, @"title"), *description = StringIn(named, @"description");
        if (title.length) return @{@"title": title, @"description": [NSString stringWithFormat:@"%@ (%@)", description ?: @"", WhereFrom(items)]};
    }

    // On the device: title from the strongest words of the request.
    NSSet *stop = [NSSet setWithArray:@[@"a", @"an", @"the", @"for", @"from", @"my", @"me", @"some", @"songs", @"song", @"music", @"playlist",
                                        @"make", @"with", @"and", @"to", @"of", @"in", @"on", @"liked", @"history", @"please", @"that", @"is",
                                        @"vocals", @"vocal", @"female", @"male", @"nothing", @"too", @"no", @"not", @"without", @"but", @"less", @"only",
                                        @"give", @"create", @"want", @"need", @"can", @"you", @"era", @"tracks", @"track", @"just", @"all", @"list"]];
    NSMutableArray *words = [NSMutableArray array];
    NSCharacterSet *split = [[NSCharacterSet letterCharacterSet] invertedSet];
    BOOL classical = [q.genres containsObject:@"classical"];
    for (NSString *w in [q.said.lowercaseString componentsSeparatedByCharactersInSet:split]) {
        if (w.length < 3 || [stop containsObject:w]) continue;
        // "classical english songs from the 2000s" was read as classic songs.
        [words addObject:(!classical && [w isEqualToString:@"classical"] ? @"classic" : w).capitalizedString];
        if (words.count >= 4) break;
    }
    // Stop before the exclusions ("nothing too sad").
    for (NSString *p in @[@"nothing", @"without", @"no ", @"not ", @"remove", @"except"]) {
        NSRange r = [q.said.lowercaseString rangeOfString:p];
        if (r.location != NSNotFound) {
            NSString *before = [q.said.lowercaseString substringToIndex:r.location];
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
                      summaryText.length ? @" · " : @"", summaryText ?: @"", WhereFrom(items)];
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
+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query variant:(NSUInteger)variant {
    const CGFloat size = 1000;
    title = title.length ? title : @"Your Mix";
    NSArray<UIColor *> *mood = [MXDream moodColorsForEnergy:query.energy valence:query.valence];
    __block uint64_t s = ((uint64_t)title.hash + variant * 0x9E3779B97F4A7C15ULL) | 1;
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
