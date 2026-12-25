#import <Foundation/Foundation.h>
#import "YTMUSongFeatures.h"

// What's asked of songs all over the library: is one looked up, and what is its genre called.
@interface YTMULibraryInsights : NSObject
+ (BOOL)isAnalyzed:(YTMUSongFeatures *)f; // details, genre and lyrics looked up
// "rap/hip hop" and "hip hop" -> "Hip-Hop/Rap", "films/games" -> "Film & Game Music".
+ (NSString *)genreName:(NSString *)genre;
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
