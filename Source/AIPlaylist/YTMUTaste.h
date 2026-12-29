#import <Foundation/Foundation.h>
#import "YTMUAccount.h"
#import "YTMUSongFeatures.h"
#import "YTMUVibeQuery.h"
#import "YTMUListenLog.h"

// What someone wants more, less or nothing of in every new playlist, one per account (taste.json).
// What it worked out from their listening counts a little on its own; what they set here counts
// more. A request always wins: nothing it asks for by name is held back.

typedef NS_ENUM(NSInteger, YTMULeaning) { YTMULeaningNever = -2, YTMULeaningLess = -1, YTMULeaningNormal = 0, YTMULeaningMore = 1 };

@class YTMURecordings;

// One thing about their listening. Keys: "g:Hip-Hop/Rap" a genre, "l:ta" a language, "f:calm" a feel,
// "a:mira sol" an artist.
@interface YTMUTasteFact : NSObject
@property (nonatomic, copy) NSString *key, *name;
@property (nonatomic, copy) NSString *note;           // "34% of what you play", "You skip it most times"
@property (nonatomic) NSUInteger plays;               // real listens
@property (nonatomic) double share;                   // of those
@property (nonatomic) double lean;                    // what it does to a playlist when left at Normal, -0.12 to 0.05
@property (nonatomic) YTMUDayPart goodPart;           // skipped, but not in this part of the day
@end

@interface YTMUTasteFacts : NSObject
// From the plays of YTMUListenLog. songs: what's known of a song; theirs: ids of the songs in their library,
// which say what they like while there's too little listening to go by. Most of it first, feels last.
+ (NSArray<YTMUTasteFact *> *)factsIn:(NSArray<NSDictionary *> *)plays songs:(YTMUSongFeatures *(^)(NSString *videoId))songs
                               theirs:(NSArray<NSString *> *)theirs now:(NSTimeInterval)now;
+ (NSArray<NSString *> *)kindsOf:(YTMUSongFeatures *)f; // keys of the music it is
+ (NSArray<NSString *> *)feelsOf:(YTMUSongFeatures *)f;
+ (NSString *)nameOf:(NSString *)key;                   // "Hip-Hop/Rap", "Tamil", "Slow and calm"
@property (class, nonatomic, readonly) NSArray<NSString *> *feels;
@property (class, nonatomic, readonly) NSArray<NSString *> *kinds; // the kinds of music to pick from, whether they play them or not
@end

typedef NS_ENUM(NSInteger, YTMUNeverKind) { YTMUNeverArtist, YTMUNeverSong, YTMUNeverMusic, YTMUNeverWords };

@interface YTMUNever : NSObject
@property (nonatomic, readonly) YTMUNeverKind kind;
@property (nonatomic, copy, readonly) NSString *name; // to show: "Mira Sol", "Sped-up versions"
@end

// What their taste adds to the score of a song, for one request at one part of the day. Not for use by
// several threads at once.
@interface YTMUTasteLean : NSObject
- (double)of:(YTMUSongFeatures *)f artist:(NSString *)artist; // -0.6 to 0.3
@end

@interface YTMUTaste : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in

+ (NSString *)keyForArtist:(NSString *)name;
- (YTMULeaning)leaningOf:(NSString *)key;
- (void)set:(YTMULeaning)leaning for:(NSString *)key name:(NSString *)name; // Never: also in `never`
@property (nonatomic, readonly) NSArray<NSString *> *leaningKeys;           // those not at Normal
- (NSString *)nameOf:(NSString *)key;                                       // to show, artists too
- (void)goBack; // everything back to Normal; what's never to be played stays

@property (nonatomic, copy, readonly) NSArray<YTMUNever *> *never; // in the order added
- (void)neverPlaySong:(YTMUTrack *)song;
- (YTMUNever *)neverFor:(YTMUTrack *)song; // that it's never to be played, as this or another copy; nil if it may be
// "no Christmas songs", "sped-up versions", "Hindi". nil when that's done, else why it can't be.
- (NSString *)neverPlay:(NSString *)words;
- (void)allow:(YTMUNever *)never;
- (void)putBack:(YTMUNever *)never; // one allowed again, as it was

// For the engine: the request with what's never to be played ruled out, but for what it asks for itself.
- (YTMUVibeQuery *)followedBy:(YTMUVibeQuery *)query;
// What `read` rules out, added to `q`, but for what was asked for by name. Also for the rules they set (YTMURules).
+ (void)rule:(YTMUVibeQuery *)read outOf:(YTMUVibeQuery *)q asked:(YTMUVibeQuery *)query;
+ (NSArray<NSString *> *)checkable:(NSArray<NSString *> *)terms;     // without those that are only a piece of a sentence
- (YTMURecordings *)songsLeftOut:(NSString *)prompt;                 // each recording as its YTMUNever
- (NSSet<NSString *> *)artistsAt:(YTMULeaning)leaning;              // normalized names
- (YTMUTasteLean *)leanFor:(YTMUVibeQuery *)query in:(YTMUDayPart)part;
// Worked out from the listening so far; kept until there's more of it.
- (NSArray<YTMUTasteFact *> *)factsWith:(NSArray<NSString *> *)theirs;
@end
