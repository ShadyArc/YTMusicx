#import <Foundation/Foundation.h>

// A next song that never played here has no beat to mix by. While the song before it is still
// on, this gets its first minute from YouTube in a small copy (about 0.5 MB), without the
// account, and has it heard (MXBeatListener), so even its first mix can be on the beat. On any
// connection, Low Data Mode included. It's a bonus: without it the first change is a short fade,
// and from then on the song is known.
@interface MXFirstMinute : NSObject
+ (instancetype)shared;
// Say it as often as you like, on any thread: this song is next. Does nothing when its start is
// known already, was asked for before, or can't be used; a song wanted before it is let go.
- (void)want:(NSString *)videoId;
@end
