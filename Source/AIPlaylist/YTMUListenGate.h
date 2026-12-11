#import <Foundation/Foundation.h>

// How many songs the music model listens to at once, across every run: two, or one
// while listening quietly (the app in the background, so iOS doesn't stop it for using
// too much processor). Downloads don't go through the gate: the next previews
// download while the model works.
@interface YTMUListenGate : NSObject
+ (instancetype)shared;
@property (nonatomic) BOOL quiet;
- (void)enter; // waits for a place
- (void)leave;
@end
