#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import "../AIPlaylist/MusicModel/mx_change.h"

// Plays the old song's ending on a player of our own during a change, with everything the
// change does to it (MusicModel/mx_ending.h): its speed, highs, bass and volume. It takes over
// from YouTube's player in step, silent, so the sound can move across unheard. The change is
// kept here, because it moves on for as long as the next song's start isn't set, and
// that depends on how much of this sound is made. Times are the old song's own unless said.
@interface MXEnding : NSObject
@property (atomic, readonly) BOOL isReady;            // can be started
@property (atomic, copy, readonly) NSString *trouble; // why it can't play; nil while all is well
@property (atomic, readonly) mx_change change;        // as it stands now
@property (nonatomic, readonly) AVSampleBufferRenderSynchronizer *synchronizer;
@property (nonatomic, readonly) double now;           // the change's clock
@property (nonatomic, readonly) BOOL isUnderway;      // plays, so a check of its clock means something

// The song's buffers from a little before `now` up to its end, on YouTube's player's clock, which
// is `ahead` ahead of the song's time. `volume`: what YouTube set.
- (instancetype)initWithBuffers:(NSArray *)buffers clockAhead:(double)ahead now:(double)now volume:(float)volume change:(mx_change)change;

// Starts in step with YouTube's player, `correction` seconds later (from an earlier try).
- (BOOL)startWith:(AVSampleBufferRenderSynchronizer *)theirs correction:(double)correction;
- (double)offFrom:(AVSampleBufferRenderSynchronizer *)theirs; // seconds ahead of YouTube's; NAN if unknown
- (void)setShare:(double)share;                               // 0 to 1: how much of the sound is ours
- (void)setPaused:(BOOL)paused;
- (void)stop;                                                 // for good

// Another song is next now, or more is known about it (mx_change_again). Before YouTube goes on.
- (void)planAgain:(mx_change_facts)facts;

// The next song, on its own player's clock (mx_change.h).
- (mx_change_start_at)nextStartsAt:(double)at loaded:(double)loaded;
- (BOOL)nextSoundsFrom:(double)sound;                         // YES when that moved where it comes in
- (void)nextArrivedAt:(double)at;
- (void)nextIsOther:(const mx_song_beats *)beats;
// How loud it is from where it comes in, `enter`, as it's heard (mx_loud.h): after a much quieter ending it
// lands lower and rises (mx_change_match). `done`, on a queue of ours: how loud the old song is before it, NAN when that can't be told,
// and in words how loud every 5 of its last 20 seconds are, for the test log.
- (void)nextIsAsLoudAs:(double)level from:(double)enter done:(void (^)(double old, NSString *before, mx_change change))done;
- (void)nextStartIsOff;                                       // ...and it won't be there then, after all
- (void)settle;                                               // it runs: nothing moves any more
@end
