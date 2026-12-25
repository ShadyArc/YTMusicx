#import <UIKit/UIKit.h>

// Talking over any page: it goes dark, a card at the bottom shows the words as they come.
@interface MXTalkOver : NSObject
// typed: what the box had already. done: that with what was said after it; nil when it was forgotten,
// nothing was heard or it couldn't listen (which is said on the page). Once, unless cancelled.
+ (instancetype)on:(UIViewController *)page typed:(NSString *)typed done:(void (^)(NSString *text))done;
- (void)cancel;

// Whose names to expect: who they play most, then who they have most songs of.
+ (NSArray<NSString *> *)artists;
+ (void)say:(NSString *)problem inSettings:(BOOL)inSettings on:(UIViewController *)page;
@end
