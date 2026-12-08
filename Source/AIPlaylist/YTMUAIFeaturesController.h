#import <UIKit/UIKit.h>

// "AI Features": one place for everything AI. Create a playlist, see recent
// ones, pick the AI (phone only, Gemini or Claude) and its keys, see and
// control what's learned from listening, and the top-bar shortcut.
// Opened from YTMusicUltimate settings and from the sparkles button in the top bar.
@interface YTMUAIFeaturesController : UIViewController
@end

// Preference keys (in the "YTMUltimate" defaults dictionary).
static NSString *const YTMUAIHideTopButtonKey = @"hideAIButton";
