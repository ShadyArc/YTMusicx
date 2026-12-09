#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

// Posted on the main thread while the library is being read or analyzed.
extern NSString *const YTMULibraryProgressNotification;

// The user's liked songs and history, plus songs this tweak saw them really
// listen to. Kept for the session and saved on the phone, so only the very
// first load waits for YouTube Music. Also runs the slow background lookup of
// song details (BPM, genre, lyrics…) for all of it, so later playlists use real
// data for every song.
@interface YTMULibrary : NSObject
+ (instancetype)shared;

- (NSArray<YTMUTrack *> *)tracks; // nil until loaded

// Blocking. Uses the copy saved on the phone when there is one (refreshing it in
// the background when it's older than 30 minutes); otherwise fetches it, calling
// progress(text) on a background thread as pages come in.
- (NSArray<YTMUTrack *> *)load:(NSError **)error progress:(void (^)(NSString *text))progress;
- (NSArray<YTMUTrack *> *)load:(NSError **)error;
- (BOOL)hasSavedCopy;       // read before, in this run or an earlier one
- (NSString *)loadingText;  // while fetching for someone who waits, e.g. "Reading your music… 300 liked", else nil

// Looks up every song not looked up yet. Stops when the app goes to the background.
- (void)analyzeInBackground;
- (BOOL)isAnalyzing;
- (NSUInteger)analyzedCount;
- (NSUInteger)totalCount;

// While a playlist is being made, the background analysis steps aside so the
// songs that playlist needs are looked up first. It carries on afterwards.
- (void)beginForegroundWork;
- (void)endForegroundWork;
@end
