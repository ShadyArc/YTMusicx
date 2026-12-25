#import <Foundation/Foundation.h>

// One part of a playlist asked for in parts: "half tamil", "start slow".
@interface YTMURequestPart : NSObject
@property (nonatomic, copy) NSString *text; // what it should be: "tamil", "slow"
@property (nonatomic) double share;         // of the playlist, 0-1
@property (nonatomic) NSInteger minutes;    // when the request says ("warm up for 10 minutes"), else 0
@property (nonatomic) double energy;        // what its place says by itself (a warm-up, a peak), -1 nothing
@end

// What a phrase says about songs: nothing a song can be checked for, only how they feel, or which
// kind they are (a genre, language, artist, singer, year, new or known).
typedef NS_ENUM(NSInteger, YTMUPhraseSays) { YTMUPhraseSaysNothing, YTMUPhraseSaysFeeling, YTMUPhraseSaysKind };

// How a request wants the playlist put together, apart from what kind of songs: how long, in
// which parts, how many by one artist, hits or hidden gems, what they're about. Works on
// lowercase text with numbers as digits. Plain rules, tested on Linux.
@interface YTMURequestParts : NSObject
@property (nonatomic) NSInteger minutes;    // the length asked for, 0 = none
@property (nonatomic) NSInteger count;      // from parts with numbers ("10 tamil songs and 5 english songs"), 0 = none
@property (nonatomic) NSInteger perArtist;  // most songs by one artist, 0 = not said
@property (nonatomic) NSInteger maxSeconds, minSeconds; // how long each song may be, 0 = not said
@property (nonatomic) BOOL startKnown;      // "start with a song I know"
@property (nonatomic, copy) NSString *popularity;           // "hits", "hidden" or ""
@property (nonatomic, copy) NSArray<NSString *> *themes;    // what the songs are about
@property (nonatomic, copy) NSArray<NSString *> *notThemes; // "no songs about breakups"
@property (nonatomic) BOOL forgotten;       // songs they haven't played for long
@property (nonatomic, copy) NSArray<YTMURequestPart *> *shares; // side by side: mixed through the playlist
@property (nonatomic, copy) NSArray<YTMURequestPart *> *stages; // one after the other
@property (nonatomic, copy) NSString *rest; // the text without all that

// `means`: whether a phrase names something a song can be checked for (a language, an artist, a
// feeling…). "Half X, half Y" only counts when both sides do.
+ (instancetype)partsOf:(NSString *)text means:(YTMUPhraseSays (^)(NSString *phrase))means;

// "twenty five songs" -> "25 songs", "a dozen" -> "12".
+ (NSString *)digitized:(NSString *)text;

// "2 hours", "an hour and a half" -> minutes; 0 when no length is given.
+ (NSInteger)minutesIn:(NSString *)text;

// "No songs over 6 minutes": the longest and shortest each may be, in seconds, taken out of the text.
// NO, and neither set, when it says neither.
+ (BOOL)eachIn:(NSMutableString *)text most:(NSInteger *)most least:(NSInteger *)least;
@end
