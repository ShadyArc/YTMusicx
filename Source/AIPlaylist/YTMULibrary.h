#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"
#import "YTMUSongFeatures.h"
#import "YTMULibraryInsights.h"
#import "YTMUAccount.h"

// Posted on the main thread while the library is being read or analyzed.
extern NSString *const YTMULibraryProgressNotification;

// The user's liked songs and history, plus songs this tweak saw them really
// listen to. Kept for the session and saved on the phone, so only the very
// first load waits for YouTube Music. Also runs the slow background lookup of
// song details (BPM, genre, lyrics…) for all of it, so later playlists use real
// data for every song. One per account; what's known about songs is shared by all.
@interface YTMULibrary : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in

- (NSArray<YTMUTrack *> *)tracks; // nil until loaded
- (BOOL)knows:(NSString *)videoId; // it's in their liked songs or history, as last read in this run

// Blocking. Uses the copy saved on the phone when there is one (refreshing it in
// the background when it's older than 30 minutes); otherwise fetches it, calling
// progress(text) on a background thread as pages come in.
- (NSArray<YTMUTrack *> *)load:(NSError **)error progress:(void (^)(NSString *text))progress;
- (NSArray<YTMUTrack *> *)load:(NSError **)error;
- (NSArray<YTMUTrack *> *)knownTracks; // the same songs as last read, never going online; nil until read once. Off the main thread
+ (BOOL)allLikesIn:(NSArray<YTMUTrack *> *)tracks; // every like was read, back to the first
- (BOOL)hasSavedCopy;       // read before, in this run or an earlier one
// Their own playlists, name -> video ids, as last read (with the library, in the background); nil until read once.
- (NSDictionary<NSString *, NSArray<NSString *> *> *)playlistLabels;
- (NSString *)loadingText;  // while fetching for someone who waits, e.g. "Reading your music… 300 liked", else nil

// Looks up every song not looked up yet, most played first, then has the music
// model listen to them (when listening is on). Stops when the app goes to
// the background.
- (void)analyzeInBackground;
- (BOOL)isAnalyzing;
// Paused by them: it stops now and stays so, whatever else would start it, until they carry on.
- (void)pause;
- (void)carryOn;
- (BOOL)isPaused;
- (NSUInteger)analyzedCount;
- (NSUInteger)totalCount;
- (BOOL)isListening;         // the listening part of a run is going on
- (NSUInteger)listenedCount; // songs the music model has listened to
- (NSUInteger)heardCount;    // songs whose listening is done: heard, nothing to hear, or given up on
- (BOOL)isMeasuring;         // the last part of a run: the speeds of songs heard by an earlier build
- (NSUInteger)measuredCount; // songs whose speed is measured, or can't be
- (YTMULibraryStage)stage;   // details to look up, still listening, or done
// Works out the counts from the copy on the phone, without going online, so
// they can be shown before any run (in the background; posts progress).
- (void)refreshCounts;
- (BOOL)isComplete;        // every song analyzed, and heard when listening is on
- (BOOL)wasStarted;        // an analysis has run at least once
// Whether the analysis carries on by itself whenever the app is open (on unless turned off).
+ (BOOL)autoAnalyze;
+ (void)setAutoAnalyze:(BOOL)on;
// Main thread: starts again if it was started before, the switch is on and the app is open.
- (void)resumeIfWanted;
// The player moved (called about once a second while music plays). Off screen the
// analysis carries on only while music plays.
- (void)notePlaying;
- (NSArray<YTMUSongFeatures *> *)recentlyAnalyzed; // newest first, at most 5
- (NSTimeInterval)secondsLeft;                     // at this run's pace; -1 unknown
- (NSString *)problem;                             // why the last run couldn't start, else nil

// While a playlist is being made, the background analysis steps aside so the
// songs that playlist needs are looked up first. It carries on afterwards.
- (void)beginForegroundWork;
- (void)endForegroundWork;
@end
