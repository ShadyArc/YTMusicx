#import <UIKit/UIKit.h>

// Talking instead of typing: listens through the microphone and turns it into text with
// iOS's own speech recognition. Pauses the music meanwhile. Main thread.
@interface MXTalk : NSObject

@property (nonatomic, copy) void (^onWords)(NSString *text); // everything heard so far
@property (nonatomic, copy) void (^onLevel)(CGFloat level);  // how loud, 0 to 1, many times a second
// Once. The finished text, nil when nothing was said; or a problem to show, with whether
// it's one to put right in iOS's Settings.
@property (nonatomic, copy) void (^onEnd)(NSString *text, NSString *problem, BOOL inSettings);
@property (nonatomic, readonly) BOOL listening;

// Artists to listen for, most played first.
- (void)startWithArtists:(NSArray<NSString *> *)artists;
- (void)stop;   // they're done: what was heard counts
- (void)cancel; // forget it; onEnd isn't called

// This build was allowed to listen (tools/ipa/allow-talking.py). iOS closes an app that asks without it.
+ (BOOL)allowedInThisBuild;

// The language it listens in, as chosen in Your Musicx: "ta", or "" for the phone's.
@property (class, nonatomic, copy) NSString *language;
+ (NSArray<NSString *> *)languages;            // iOS can listen in
+ (NSString *)nameOf:(NSString *)language;     // "Tamil", "Your phone's language"
@end
