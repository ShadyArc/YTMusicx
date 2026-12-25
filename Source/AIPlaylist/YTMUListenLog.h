#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"
#import "YTMUAccount.h"

// How a song was really listened to, per song, built from what this tweak
// sees while the app plays. YouTube Music's own history only says a song was
// played, so these are what tell real listens apart from noise:
//
//  full        listened to most of it (70%+, or played to the end)
//  partial     a fair part, then moved on
//  skip        under 30 seconds, then the user moved on
//  sampled     jumped around inside the song (checking it out), didn't finish
//  unattended  played on its own while nobody was there (asleep, phone left
//              playing): autoplay continuing for a long time with no touches,
//              skips, pauses or seeks
//
// Only full and partial listens with someone present count as liking a song.
@interface YTMUListenStats : NSObject
@property (nonatomic) NSUInteger full, partial, skips, sampled, unattended;
// Plays started from the studio to try a song out: never a skip, never a listen that shapes taste.
@property (nonatomic) NSUInteger tried;
// Skips since the last full listen, counted by day (several skips in a day are one),
// each fading by half every 60 days. Skipping a song the first time it's heard counts 0.4.
@property (nonatomic) double skipWeight;
@property (nonatomic) NSTimeInterval lastSkip; // the latest of those skips, 0 when none
// Real listens (full or partial, someone there, not tried out) by part of the day,
// indexed by YTMUDayPart; nil when none.
@property (nonatomic, copy) NSArray<NSNumber *> *dayParts;
@property (nonatomic) NSTimeInterval lastFull;
- (NSUInteger)attended;  // full + partial
@end

// Parts of the day, by the phone's clock: night 21-4, morning 5-11, afternoon 12-16, evening 17-20.
typedef NS_ENUM(NSInteger, YTMUDayPart) {
    YTMUDayPartNone = -1, YTMUDayPartNight = 0, YTMUDayPartMorning, YTMUDayPartAfternoon, YTMUDayPartEvening,
};
FOUNDATION_EXPORT YTMUDayPart YTMUDayPartAt(NSTimeInterval time);

// Posted on the main queue each time a play is recorded.
extern NSString *const YTMUListenLogDidRecordNotification;

@class YTMUListening;

// One per account: each has its own listens (listens.json in its place).
@interface YTMUListenLog : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in
- (void)save; // now, not a little later

// The user can turn listening tracking off in Musicx Settings, for the whole phone. Off: nothing is
// recorded, and what was recorded is still used until cleared.
+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;

// Listening privately (a party, a friend on the phone), for the whole phone too: nothing is recorded
// until then. 0 when it isn't on, or to end it.
+ (NSTimeInterval)privateUntil;
+ (void)listenPrivatelyUntil:(NSTimeInterval)time;
+ (BOOL)isRecording; // turned on, and not listening privately
// A song playing privately. YouTube Music's own history will have it: it's not taken from there,
// unless it was theirs before.
- (void)playedPrivately:(NSString *)videoId theirs:(BOOL)theirs;

// From the player hooks.
- (void)playerAt:(double)position duration:(double)duration videoId:(NSString *)videoId;
// A smooth song change is leaving this song a few seconds early: it ended by itself.
- (void)songEndingByItself:(NSString *)videoId;
// From the touch hook and similar: the user is present.
- (void)userInteracted;
- (void)appWillResignActive;

// Title and artist of the song playing, from the player, so songs you really
// listened to can be used even when YouTube Music's history page leaves them out.
- (BOOL)hasNameFor:(NSString *)videoId;
- (void)noteTitle:(NSString *)title author:(NSString *)author forVideoId:(NSString *)videoId;
- (NSArray<NSString *> *)unnamed;                     // songs played whose name isn't known
- (void)nameFrom:(NSArray<YTMUTrack *> *)tracks;      // fills those in from songs that are

// Songs started from the studio to try them out: their plays in the next few hours are trying
// out, counted apart (not a skip when moved on from, not taste when played through).
- (void)markTryingOut:(NSArray<NSString *> *)videoIds;
// How trying these out went: @{@"played": songs tried, @"through": played through or most of
// the way, @"skipped": moved on from early}.
- (NSDictionary<NSString *, NSNumber *> *)tryingOutFor:(NSArray<NSString *> *)videoIds;
// Stats from a list of recorded plays (oldest first), as of `now`.
+ (NSDictionary<NSString *, YTMUListenStats *> *)statsFromPlays:(NSArray<NSDictionary *> *)plays now:(NSTimeInterval)now;
// One line for the studio from tryingOutFor:, or nil when none were tried.
+ (NSString *)scorecardFor:(NSDictionary<NSString *, NSNumber *> *)tried of:(NSUInteger)total;

- (YTMUListenStats *)statsFor:(NSString *)videoId;   // nil if never seen by this tweak
// Songs really listened to (full or partial listens with someone there), most
// listened first, as library tracks (source "history", playCount = real listens).
- (NSArray<YTMUTrack *> *)listenedTracks;
// Every song played whose name is known, newest first, each once: skips and tries too.
// For the music model to listen to; not songs they like.
- (NSArray<YTMUTrack *> *)playedTracks;
// Artists by real listens, most first: @[@[name, @listens], ...].
- (NSArray<NSArray *> *)topArtists:(NSUInteger)limit;
- (BOOL)hasData;                                      // at least a few plays logged
- (NSDictionary<NSString *, NSNumber *> *)totals;    // counts per kind, for display
- (NSArray<NSDictionary *> *)allPlays;                // as recorded, oldest first
- (YTMUListening *)listening;                         // the same in numbers to show: how long, when, what

// Forgetting: as if it was never played. A song with no play left is left out of YouTube Music's
// history as well (that itself stays as it is), until it's really listened to again.
- (NSUInteger)forgetFrom:(NSTimeInterval)from to:(NSTimeInterval)to; // the number of plays forgotten
- (NSUInteger)forgetSongs:(NSArray<NSString *> *)videoIds;
- (void)leaveOut:(NSArray<NSString *> *)videoIds;     // only from the history
- (void)reset;                                        // everything, also what was left out
// Songs from YouTube Music's lists as Musicx is to see them: without those left out. A liked one
// stays, as if it was never played.
- (NSArray<YTMUTrack *> *)withoutForgotten:(NSArray<YTMUTrack *> *)tracks;
@end
