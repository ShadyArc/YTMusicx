#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import "../AIPlaylist/MusicModel/mx_change.h"

typedef NS_ENUM(NSInteger, MXOpeningState) {
    MXOpeningLoading, // taking in the song's first seconds
    MXOpeningPlaying, // plays them in step with YouTube's player, at the volume you set
    MXOpeningFailed,  // it can't (see `trouble`): use YouTube's own sound
};

// Plays the next song's part in a mix on a player of our own, rising with its bass held back,
// in step with YouTube's player, which plays the same thing silently. YouTube gives no
// way to change its own sound, only its volume. Once the bass is back in full the two
// sound the same, so the song can move over to YouTube's player unheard.
@interface MXOpening : NSObject
+ (BOOL)isPossible; // iOS 14.5 and later: players can be started at an exact moment
@property (atomic, readonly) MXOpeningState state;
@property (atomic, copy, readonly) NSString *trouble;

// The song's buffers in order, as YouTube loads them. Any thread; keeps the buffer, so
// give it a copy.
- (void)add:(CMSampleBufferRef)buffer;

// Starts, silent, in step with YouTube's player. The song rises as the mix says, and its bass
// comes back over the same time. (Its volume, set below, is on top of that.)
- (void)startWith:(AVSampleBufferRenderSynchronizer *)theirs mix:(mx_change)mix;

@property (nonatomic, readonly) BOOL isUnderway; // plays, so a check of its clock means something
- (double)offFrom:(AVSampleBufferRenderSynchronizer *)theirs; // seconds ahead of YouTube's; NAN if unknown
- (BOOL)isWholeAt:(double)clock;                 // its bass is back: it sounds just like YouTube's
- (BOOL)hasSoundAt:(double)clock;                // it was given the sound for this moment
- (void)setVolume:(float)volume;
- (void)pause;
- (void)alignWith:(AVSampleBufferRenderSynchronizer *)theirs; // in step again, also after a pause
- (void)stop;                                    // for good
- (NSString *)facts;                             // how the decoding went, for the test log
@end
