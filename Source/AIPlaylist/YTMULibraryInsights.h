#import <Foundation/Foundation.h>
#import "YTMUSongFeatures.h"

// One line of a breakdown: "Hip-Hop/Rap", 412 songs, 0.41 of the songs where
// that fact is known.
@interface YTMUInsightRow : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSUInteger count;
@property (nonatomic) double share;
@end

// Facts about the user's library for the Your Library screen, from the songs
// that have been looked up (tempo, genre, year, language, mood estimates…).
// Songs not analyzed yet are left out, so the facts fill in as it goes.
@interface YTMULibraryInsights : NSObject
+ (instancetype)insightsFor:(NSArray<YTMUSongFeatures *> *)songs;
+ (BOOL)isAnalyzed:(YTMUSongFeatures *)f; // details, genre and lyrics looked up

@property (nonatomic, readonly) NSUInteger analyzedCount;
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *genres;    // top 5, most first
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *decades;   // oldest first, e.g. "1990s"
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *moods;     // always the four moods, in their order
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *languages; // top 4, most first
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *artists;   // top 3 by number of songs
@property (nonatomic, readonly) NSUInteger artistCount;
@property (nonatomic, readonly) double averageBPM;                    // 0 = unknown
@property (nonatomic, strong, readonly) YTMUSongFeatures *fastest, *slowest, *oldest, *newest;
@property (nonatomic, readonly) double explicitShare;                 // -1 = unknown
@property (nonatomic, readonly) NSUInteger instrumentalCount;

// What the music model heard, from every song it has listened to (looked up or not).
@property (nonatomic, readonly) NSUInteger listenedCount;
@property (nonatomic, readonly) NSUInteger unheardCount;  // tried, but it can't hear them: no preview to listen to
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *styles;     // each song's top style ("House"), top 5, most first
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *soundMoods; // songs that sound danceable, relaxed, happy, sad, party or intense: top 4, most first
@property (nonatomic, readonly) double femaleShare;                    // of the songs with a singer it's sure of, sung by women; -1 = unknown
@property (nonatomic, readonly) double electronicShare;                // songs that sound electronic; -1 = unknown
// "Electronic---House" -> "House".
+ (NSString *)styleName:(NSString *)style;

// "rap/hip hop" and "hip hop" -> "Hip-Hop/Rap", "films/games" -> "Film & Game Music".
+ (NSString *)genreName:(NSString *)genre;
// "Happy & upbeat", "Dark & intense", "Chill & warm" or "Moody & mellow".
+ (NSString *)moodOf:(YTMUSongFeatures *)f;
// When the recording came out: the AI's year when it knows, else the album's. 0 = unknown.
+ (NSInteger)yearOf:(YTMUSongFeatures *)f;
// What's known about one song, e.g. @[@"84 BPM", @"Hip-Hop/Rap", @"2018", @"English", @"Moody & mellow"].
+ (NSArray<NSString *> *)factsFor:(YTMUSongFeatures *)f;
@end

// Seconds until the rest is analyzed, at the pace of this run so far; -1 until
// it has done 10 songs and run 10 seconds.
NSTimeInterval YTMUSecondsLeft(NSUInteger doneThisRun, NSTimeInterval elapsed, NSUInteger remaining);
// "Less than a minute left", "About 7 min left", "About 1 h 5 min left"; nil when unknown (< 0).
NSString *YTMUTimeLeftText(NSTimeInterval seconds);
// The order songs are analyzed and listened to in, what they play lately first: YouTube
// Music's Replay Mix, then the songs this tweak saw them really listen to most (listens:
// video id -> count), then the songs played most recently in the history, then the most
// history plays, then liked songs, then the rest, each in their original order.
NSArray<YTMUTrack *> *YTMUMostPlayedFirst(NSArray<YTMUTrack *> *tracks, NSDictionary<NSString *, NSNumber *> *listens);
// The songs played (newest first) first, each once, using the library's copy when it has one;
// then the rest of tracks in their order.
NSArray<YTMUTrack *> *YTMUPlayedFirst(NSArray<YTMUTrack *> *tracks, NSArray<YTMUTrack *> *played);

// Whether the library analysis may carry on: always on screen; off screen only while
// music plays (YouTube Music is kept awake by it), i.e. the player moved in the last
// few seconds. `sinceMusic`: seconds since the player last moved.
BOOL YTMUAnalysisMayGoOn(BOOL onScreen, NSTimeInterval sinceMusic);

// Where the library analysis stands: details (tempo, genre, lyrics…) still to look up,
// details done and the music model still listening, or done. With listening off,
// done once the details are.
typedef NS_ENUM(NSInteger, YTMULibraryStage) {
    YTMULibraryStageDetails,
    YTMULibraryStageListening,
    YTMULibraryStageDone,
};
YTMULibraryStage YTMULibraryStageFor(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen);
// Why an analysis couldn't start, or nil when it could: read is whether the
// library could be read at all, songs how many it has, signedIn whether
// YouTube Music has a signed-in account to read it with.
NSString *YTMULibraryProblemText(BOOL read, NSUInteger songs, BOOL signedIn);
