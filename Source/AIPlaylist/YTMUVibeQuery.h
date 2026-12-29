#import <Foundation/Foundation.h>

// One thing a request says: "Tamil", "Not sad".
@interface YTMUPoint : NSObject
@property (nonatomic, copy, readonly) NSString *kind; // length, count, artist, like, parts, feel, energy, speed, music, about, version, voice, years, language, known, limit, no, shape, theirs, new, word
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, copy, readonly) NSDictionary *without; // the settings (dictionaryValue) that make the request not say it
+ (instancetype)kind:(NSString *)kind text:(NSString *)text;
@end

// The structured form of a playlist request ("chill indie for studying,
// female vocals, nothing too sad"). Produced by YTMUVibeInterpreter, consumed
// by YTMUPlaylistEngine. Numbers are 0...1 unless noted; a negative value or
// 0 for a range bound means "not specified".
// The most songs a new list can have.
FOUNDATION_EXPORT const NSUInteger YTMUMostSongs;

@interface YTMUVibeQuery : NSObject <NSCopying>

@property (nonatomic, copy) NSString *prompt;        // what the user typed
@property (nonatomic, copy) NSString *vibeText;      // text used for vector search
@property (nonatomic, copy) NSArray<NSString *> *moods;

@property (nonatomic) double energy;                 // target, -1 = any
@property (nonatomic) double valence;                // target happiness, -1 = any
@property (nonatomic) double minValence;             // "nothing too sad", -1 = none
@property (nonatomic) double maxEnergy;              // "nothing too intense", -1 = none
@property (nonatomic) double minTempo, maxTempo;     // BPM, 0 = any

@property (nonatomic, copy) NSArray<NSString *> *genres;          // wanted (soft boost)
@property (nonatomic, copy) NSArray<NSString *> *styles;          // narrower than a genre: "soft rock", "deep house" (names of YTMUVocabulary's styles)
@property (nonatomic, copy) NSArray<NSString *> *excludeGenres;   // hard filter
@property (nonatomic, copy) NSArray<NSString *> *excludeTerms;    // words that must not appear in title/artist/tags; "about:rain": what they mustn't be about
@property (nonatomic, copy) NSArray<NSString *> *excludeArtists;
@property (nonatomic, copy) NSArray<NSString *> *artists;         // "10 Juice WRLD songs": only songs by these
@property (nonatomic, copy) NSArray<NSString *> *languages;       // ISO codes, e.g. "en", "hi"
@property (nonatomic, copy) NSArray<NSString *> *excludeLanguages;
@property (nonatomic, copy) NSString *vocals;        // "any", "female", "male", "instrumental"
@property (nonatomic) NSInteger yearFrom, yearTo;    // 0 = any
@property (nonatomic) BOOL allowExplicit;
@property (nonatomic) BOOL onlyThat;                 // "only the slow ones": fewer songs rather than any that feel different

// "songs like X": the songs or artists the user named as references, and
// (when an AI is set up) artists that sound similar to them.
@property (nonatomic, copy) NSArray<NSString *> *seeds;
@property (nonatomic, copy) NSArray<NSString *> *similarArtists;

// "My top songs", "my favs", "what I play most": their own favourites, ranked by how much
// they listen to them lately, not by the request's wording.
@property (nonatomic) BOOL favorites;

@property (nonatomic) NSUInteger count;              // songs wanted, 1...300 for a new list
@property (nonatomic) BOOL countSaid;                // ...in the request, not just how many it usually is
@property (nonatomic) BOOL everything;               // "all my techno songs": every one of theirs that fits, as many as a list can have
@property (nonatomic) NSInteger minutes;             // length asked for ("45 min"), 0 = by count
@property (nonatomic, copy) NSString *arc;           // "steady", "build", "peak", "winddown", "waves"
@property (nonatomic) double discovery;              // share of songs from outside the library, 0...1 (only with YTMULibrarySourceEverywhere)
@property (nonatomic) BOOL newAsked;                 // new songs were asked for in words: `discovery` is what's wanted, not just allowed
@property (nonatomic) NSUInteger sources;            // YTMULibrarySource bits

// Parts asked for. `shares` run side by side ("half tamil half english"), `stages` one after the
// other ("start slow, go crazy in the middle"). Each is the settings it changes, under the names
// of dictionaryValue (partKeys), with "share" (0...1, adding up to 1), "text" (the words), and
// "new"/"known" for songs new to them or theirs. Empty, or two or more.
@property (nonatomic, copy) NSArray<NSDictionary *> *shares;
@property (nonatomic, copy) NSArray<NSDictionary *> *stages;
@property (nonatomic) NSInteger perArtist;           // most songs by one artist, 0 = not said
@property (nonatomic) NSInteger maxSeconds, minSeconds; // how long each song may be, 0 = not said
@property (nonatomic) BOOL startKnown;               // opens with a song they know
@property (nonatomic, copy) NSString *typed;         // what they said, where `prompt` has the meaning of their own words in it; else nil
@property (nonatomic, copy) NSString *popularity;    // "hits", "hidden" or ""
@property (nonatomic, copy) NSArray<NSString *> *themes; // what the songs are about: "summer"
@property (nonatomic) BOOL forgotten;                // songs they haven't played for long
@property (nonatomic, copy) NSArray<NSString *> *versions; // only these recordings: "remix", "live", "sped up"… (as YTMUSongFeatures.version)
@property (nonatomic) BOOL anyVersion;               // new songs may be remixes and live versions too
@property (nonatomic) BOOL plainOrder;               // not ordered for mixing
@property (nonatomic, copy) NSArray<NSString *> *leftOut; // video ids of songs they tapped away; no copy of them comes either
@property (nonatomic, copy) NSArray<NSString *> *settled; // settings (as in dictionaryValue) they chose by hand, whatever is usual for their playlists

// The settings a part can change.
@property (class, nonatomic, readonly) NSArray<NSString *> *partKeys;
// The whole request as it is for one part.
- (YTMUVibeQuery *)queryForPart:(NSDictionary *)part;
// A share or stage as it's to be read: "half techno, half Tamil" has a techno half in any language, though the whole
// list's languages are Tamil. What only the others say is taken back; what's said of the whole list holds.
- (NSDictionary *)own:(NSDictionary *)part among:(NSArray<NSDictionary *> *)parts;

- (NSDictionary *)dictionaryValue;
+ (instancetype)queryWithDictionary:(NSDictionary *)dict;
+ (instancetype)defaultQuery;

@property (nonatomic, copy, readonly) NSString *eachText; // "up to 6 min each", nil when any length will do
@property (nonatomic, copy, readonly) NSString *said; // the request in their words, to show and to name it by

// What it says, piece by piece, to show as chips.
- (NSArray<YTMUPoint *> *)points;
// Short human-readable summary, e.g. "low energy · 70–110 BPM · indie · female vocals · not sad".
- (NSString *)summary;
@end
