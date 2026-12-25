#import "MXPage.h"

// "Ask or change anything": the box at the bottom of every page of "Your Musicx", with the microphone,
// and the page it opens, where questions are answered and settings changed (YTMUAsk.h).
@interface MXAskBar : UIView
+ (void)addTo:(MXPage *)page; // under everything on it, with room for it at the end
@end

@interface MXAskPage : MXPage
// Over the page, ready to type or already listening; back to it when the page was opened from there.
+ (void)openFrom:(UIViewController *)page talking:(BOOL)talking;
@end
