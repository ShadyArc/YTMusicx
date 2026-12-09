#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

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
@property (nonatomic) NSTimeInterval lastFull;
- (NSUInteger)attended;  // full + partial
@end

@interface YTMUListenLog : NSObject
+ (instancetype)shared;

// The user can turn listening tracking off in Musicx Settings. Off: nothing is
// recorded, and what was recorded is still used until cleared.
+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;

// From the player hooks.
- (void)playerAt:(double)position duration:(double)duration videoId:(NSString *)videoId;
// From the touch hook and similar: the user is present.
- (void)userInteracted;
- (void)appWillResignActive;

// Title and artist of the song playing, from the player, so songs you really
// listened to can be used even when YouTube Music's history page leaves them out.
- (BOOL)needsDetailsFor:(NSString *)videoId;
- (void)noteTitle:(NSString *)title author:(NSString *)author forVideoId:(NSString *)videoId;

- (YTMUListenStats *)statsFor:(NSString *)videoId;   // nil if never seen by this tweak
// Songs really listened to (full or partial listens with someone there), most
// listened first, as library tracks (source "history", playCount = real listens).
- (NSArray<YTMUTrack *> *)listenedTracks;
// Artists by real listens, most first: @[@[name, @listens], ...].
- (NSArray<NSArray *> *)topArtists:(NSUInteger)limit;
- (BOOL)hasData;                                      // at least a few plays logged
- (NSDictionary<NSString *, NSNumber *> *)totals;    // counts per kind, for display
- (void)reset;
@end
