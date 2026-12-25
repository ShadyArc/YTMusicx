#import <UIKit/UIKit.h>
@class MXStudioViewController;

// The whole list to change by hand: drag to move, tick several to keep, swap, move to the top or remove.
// Each change is made at once; Cancel takes back all that were made here.
@interface MXListEdit : UIViewController
+ (instancetype)pageFor:(MXStudioViewController *)studio;
@end
