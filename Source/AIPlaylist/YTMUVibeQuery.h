#import <Foundation/Foundation.h>

// The structured form of a playlist request ("chill indie for studying,
// female vocals, nothing too sad"). Produced by YTMUVibeInterpreter, consumed
// by YTMUPlaylistEngine. Numbers are 0...1 unless noted; a negative value or
// 0 for a range bound means "not specified".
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
@property (nonatomic, copy) NSArray<NSString *> *excludeGenres;   // hard filter
@property (nonatomic, copy) NSArray<NSString *> *excludeTerms;    // words that must not appear in title/artist/tags
@property (nonatomic, copy) NSArray<NSString *> *excludeArtists;
@property (nonatomic, copy) NSArray<NSString *> *artists;         // "10 Juice WRLD songs": only songs by these
@property (nonatomic, copy) NSArray<NSString *> *languages;       // ISO codes, e.g. "en", "hi"
@property (nonatomic, copy) NSArray<NSString *> *excludeLanguages;
@property (nonatomic, copy) NSString *vocals;        // "any", "female", "male", "instrumental"
@property (nonatomic) NSInteger yearFrom, yearTo;    // 0 = any
@property (nonatomic) BOOL allowExplicit;

// "songs like X": the songs or artists the user named as references, and
// (when an AI is set up) artists that sound similar to them.
@property (nonatomic, copy) NSArray<NSString *> *seeds;
@property (nonatomic, copy) NSArray<NSString *> *similarArtists;

// "My top songs", "my favs", "what I play most": their own favourites, ranked by how much
// they listen to them lately, not by the request's wording.
@property (nonatomic) BOOL favorites;

@property (nonatomic) NSUInteger count;              // songs wanted, 1...100
@property (nonatomic, copy) NSString *arc;           // "steady", "build", "peak", "winddown"
@property (nonatomic) double discovery;              // share of songs from outside the library, 0...1 (only with YTMULibrarySourceEverywhere)
@property (nonatomic) NSUInteger sources;            // YTMULibrarySource bits

- (NSDictionary *)dictionaryValue;
+ (instancetype)queryWithDictionary:(NSDictionary *)dict;
+ (instancetype)defaultQuery;

// Short human-readable summary, e.g. "low energy · 70–110 BPM · indie · female vocals · not sad".
- (NSString *)summary;
@end
