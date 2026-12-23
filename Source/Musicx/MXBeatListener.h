#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// Listens along for the beat. While a song plays it holds on to the first and the last
// minute of its audio, as YouTube Music's player loads it, finds the beats and bars in
// them (MusicModel/mx_beats.h, on the phone) and keeps those in MXBeatStore, so later song
// changes can put the two songs' beats on top of each other. Nothing is downloaded, and
// the audio is dropped once it's been heard. Songs it knows already cost nothing.
@interface MXBeatListener : NSObject
+ (instancetype)shared;

// What YouTube's player loads, on its own clock (any thread).
- (void)player:(id)renderer loads:(CMSampleBufferRef)buffer from:(double)start to:(double)end;
- (void)playerStartsOver:(id)renderer;

// A few times a second while it plays: the song `renderer` is playing, how far that
// player's clock is ahead of the song's time, and the song's length and time in seconds.
- (void)song:(NSString *)videoId playsOn:(id)renderer clockAhead:(double)ahead length:(double)length at:(double)now;

// Lets go of everything it holds: it's turned off, or a video is playing.
- (void)forget;
@end
