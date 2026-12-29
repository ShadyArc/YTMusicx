#import "MXPicking.h"

// The songs that fit, one by one: a tap leaves one out, another puts it back.
@interface MXFitPage : UIViewController
- (instancetype)initWithPicking:(MXPicking *)work;
@property (nonatomic) BOOL turning;
@property (nonatomic, copy) void (^onPlay)(void), (^onMake)(void), (^onChange)(void);
@end
