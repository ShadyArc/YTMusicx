#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// The clocks of two players next to each other: YouTube's and one of ours. Seconds; NAN
// when unknown.

#define MX_START_AHEAD 0.12 // seconds: a start is set this far ahead, so both players get there

// A player's clock now. While a start at a set moment is still ahead, its own currentTime
// stands still at the start; this counts towards it.
double MXClockNow(AVSampleBufferRenderSynchronizer *player);

// How far ahead of `theirs` ours is, both read at one moment.
double MXClocksApart(AVSampleBufferRenderSynchronizer *ours, AVSampleBufferRenderSynchronizer *theirs);

// Starts ours, from a moment just ahead, to run `apart` ahead of theirs, but not before its
// clock reaches `first` (invalid: no such limit): it waits for that. NO if theirs isn't
// running or this iOS can't (before 14.5).
BOOL MXFollowClock(AVSampleBufferRenderSynchronizer *ours, AVSampleBufferRenderSynchronizer *theirs, double apart, CMTime first);
