#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

// Posted on the main thread while the library is being analyzed.
extern NSString *const YTMULibraryProgressNotification;

// The user's liked songs and history, fetched once and kept for the session,
// plus the slow background lookup of song details (BPM, genre, lyrics…) for
// all of it, so later playlists use real data for every song.
@interface YTMULibrary : NSObject
+ (instancetype)shared;

- (NSArray<YTMUTrack *> *)tracks;                // nil until loaded
- (NSArray<YTMUTrack *> *)load:(NSError **)error; // blocking; refetched after 30 minutes

// Looks up every song not looked up yet. Stops when the app goes to the background.
- (void)analyzeInBackground;
- (BOOL)isAnalyzing;
- (NSUInteger)analyzedCount;
- (NSUInteger)totalCount;
@end
