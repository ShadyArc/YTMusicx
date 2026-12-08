#import <UIKit/UIKit.h>

// "Musicx Settings": everything for the Musicx features, kept apart from
// YTMusicUltimate's settings. Opened from the account menu, and from the
// gear in Musicx AI.
@interface MXSettingsController : UIViewController
// Opened from Musicx AI itself: no "open Musicx AI" card, and a Done button.
@property (nonatomic) BOOL fromStudio;
// Called when the screen closes (e.g. so Musicx AI can show the AI now in use).
@property (nonatomic, copy) void (^onClose)(void);
@end
