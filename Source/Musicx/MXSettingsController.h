#import "MXPage.h"

// "Your Musicx": your picture, then everything for the Musicx features in four
// tabs (Listening, AI, Library, Settings), kept apart from YTMusicUltimate's
// settings. Opened by your picture in Musicx AI, and by "Musicx Settings" in
// YouTube Music's account menu.
@interface MXSettingsController : MXPage
// Ready to be shown over the whole screen, on a tab of YTMUAccountPage.h (-1: the one last looked at).
+ (UINavigationController *)screenOn:(NSInteger)tab fromStudio:(BOOL)fromStudio onClose:(void (^)(void))onClose;
// The same page to go on to from another one of Musicx's.
+ (instancetype)pageOn:(NSInteger)tab;
// Opened from Musicx AI itself: no "Open Musicx AI" button, and a back arrow.
@property (nonatomic) BOOL fromStudio;
// Called when the screen closes (e.g. so Musicx AI can show the AI now in use).
@property (nonatomic, copy) void (^onClose)(void);
@end
