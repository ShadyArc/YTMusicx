#import <UIKit/UIKit.h>

// What shows while Musicx listens: the words as they come, bars that move with the voice, a cross
// to forget it and a tick for "that's it".
@interface MXTalkCard : UIView
// typed: what the box had already, shown before what's said. solid: over a shade, not on the page.
- (instancetype)initWithTyped:(NSString *)typed solid:(BOOL)solid;
@property (nonatomic, copy) void (^onForget)(void), (^onDone)(void);
- (void)showWords:(NSString *)heard;
- (void)showLevel:(CGFloat)level; // how loud, 0 to 1
- (void)showEnding;               // the last words are still on their way
@end
