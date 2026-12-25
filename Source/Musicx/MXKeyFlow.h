#import <UIKit/UIKit.h>

// Posted on the main thread when a key check starts or finishes, or a key is removed.
extern NSString *const MXKeyFlowChangedNotification;

// Adding an AI key, from anywhere in Musicx: the prompt, the check with Google
// or Anthropic before saving, and what happened. A key that works is saved even
// if the screen that asked closes meanwhile; the result then shows over
// whatever is open.
@interface MXKeyFlow : NSObject
// The provider whose key is being checked right now, or nil.
+ (NSString *)checkingProvider;
// The key prompt. text: what to put in the field (a key that didn't work, to
// fix); nil shows the saved key.
+ (void)askForKey:(NSString *)provider from:(UIViewController *)host text:(NSString *)text;
// The same for one that only answers when the one in use can't (otherTakesOver): the one in use stays.
+ (void)askForStandInKey:(NSString *)provider from:(UIViewController *)host;
// Takes a key off the phone; without it, the phone does it alone.
+ (void)removeKey:(NSString *)provider;
// For someone without a key: how to get a free Gemini key, or paste one.
+ (void)offerGeminiKeyFrom:(UIViewController *)host;
// Google AI Studio's key page.
+ (void)openKeyPage;
// Presents over whatever is open (the host, or the app's screen when the host
// has closed), once a controller on its way out has gone.
+ (void)present:(UIViewController *)controller from:(UIViewController *)host;
@end
