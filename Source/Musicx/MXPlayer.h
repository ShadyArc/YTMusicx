#import <UIKit/UIKit.h>

// Another song is on: +playingId. On the main thread.
static NSString *const MXPlayingChangedNotification = @"MusicxPlayingChanged";

// Plays the studio's songs in YouTube Music's own player, without saving anything.
//
// Musicx's screens are closed first, because a play command sent from a screen
// presented over the app doesn't reach the player. The song is then started from
// YouTube Music's main screen, with the songs after it queued behind it: from the
// saved playlist when there is one, else from a temporary, unsaved YouTube list.
// It checks that the song really started; if not, it hands YouTube Music the song's
// music.youtube.com link the way an opened link arrives, and last plays the song alone.
@interface MXPlayer : NSObject

// Plays ids[start], then the songs after it. savedPlaylist: the saved playlist's id, or nil.
// done(YES) once the player is on the song, done(NO) if no way worked.
+ (void)playIds:(NSArray<NSString *> *)ids from:(NSUInteger)start savedPlaylist:(NSString *)savedPlaylist
           done:(void (^)(BOOL started))done;

// From the player's ticks (YTPlayerViewController): which song it is on.
+ (void)playerTick:(id)player;

// The song the player is on, nil when nothing has played yet.
+ (NSString *)playingId;

// Pauses the music while Musicx needs the sound for something else. NO when nothing was playing.
+ (BOOL)hold;
// Plays on where hold stopped it.
+ (void)goOn;

// What's on top of everything in the app now, to open a page from.
+ (UIViewController *)topScreen;

// Closes Musicx's screens (and only those), then calls done.
+ (void)closeMusicxScreens:(void (^)(void))done;

@end
