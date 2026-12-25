#import <UIKit/UIKit.h>
#import "../AIPlaylist/YTMUStart.h"

// Musicx AI: the screen where playlists are made from a vibe. A night sky of
// drifting pastel glows; type or pick a vibe, watch the orb while it works,
// then refine the result with words or swipes and save it to YouTube Music.
// Opened from the ✨ button in the top bar and from Musicx Settings.
@interface MXStudioViewController : UIViewController
// The studio to show: the one that closed to play its playlist, if any, else a new one.
+ (instancetype)studio;
// Pre-filled request.
@property (nonatomic, copy) NSString *initialPrompt;

// For Musicx's other pages. Both leave an unsaved playlist of the studio under the page as it is
// (making a new one asks first).
// Makes the playlist of a tile or a line: back in the studio the page was opened from, else in one over it.
+ (void)make:(YTMUStart *)start from:(UIViewController *)page;
// The same from words, as if they were typed there.
+ (void)makeFor:(NSString *)request from:(UIViewController *)page;
// Plays the song at index in YouTube Music's own player, with the songs after it queued.
+ (void)play:(NSArray<YTMUTrack *> *)songs at:(NSUInteger)index from:(UIViewController *)page;
@end
