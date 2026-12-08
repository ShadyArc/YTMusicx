#import <UIKit/UIKit.h>

// Musicx AI: the screen where playlists are made from a vibe. A night sky of
// drifting pastel glows; type or pick a vibe, watch the orb while it works,
// then refine the result with words or swipes and save it to YouTube Music.
// Opened from the ✨ button in the top bar and from Musicx Settings.
@interface MXStudioViewController : UIViewController
// Pre-filled request.
@property (nonatomic, copy) NSString *initialPrompt;
@end
