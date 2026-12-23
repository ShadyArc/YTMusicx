#import <Foundation/Foundation.h>

// Which song comes next, before YouTube Music goes on to it. The app has no documented way to
// ask, so this looks through what its queue holds for a list of songs with the playing one in
// it: the next one in that list comes next. Every place it finds is checked against what
// really played, and only trusted while it's right. Read only; nothing is changed or sent.
@interface MXNextSong : NSObject
+ (instancetype)shared;
+ (void)queueMade:(id)controller;                              // a queue controller of the app; not kept alive
- (NSString *)after:(NSString *)videoId;                       // nil: not known, or not to be relied on. Main thread
- (void)song:(NSString *)videoId cameAfter:(NSString *)before; // a song ended by itself and this one followed
@end
