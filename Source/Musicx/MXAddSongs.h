#import <UIKit/UIKit.h>
@class MXStudioViewController;

// Songs to add to the playlist: ones that fit it, any song by search, or a pasted link. Each goes in at once,
// where it mixes best.
@interface MXAddSongs : UIViewController
// done: how many of them stayed in, and how many changes that took (to undo). Not called when nothing was changed.
+ (instancetype)pageFor:(MXStudioViewController *)studio done:(void (^)(NSUInteger added, NSUInteger changes))done;
@end
