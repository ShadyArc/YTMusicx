#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@class YTPlayerViewController;

// Smooth song changes, the way Apple Music makes them
// (docs/research/apple-music-transitions.md).
//
// YouTube Music plays one song at a time: its player hands the audio to an
// AVSampleBufferAudioRenderer. Near the end of a song, the last seconds it has
// already loaded are kept. Early enough for the next song to be in when it's
// due (learned from recent changes), that ending starts on a player of our own,
// silent and in step with YouTube's; the sound moves across to it; then YouTube,
// silent, is sent to the end of the song, so it goes on to the next one just as
// if the song had ended. The old song fades on its own time and the next comes in
// at the exact moment it's due (YouTube's start is held until then), while the old one is
// already sinking. Its first seconds play on a player of our own too, with the bass held
// back while it rises (MXOpening), so two basses never sound at once. Silence you can't
// hear at the end of a song is cut. Albums played in order and videos
// are left as they are. Off in Your Musicx (Settings).
@interface MXSmoothChanges : NSObject

+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;

// Called from the hooks in SmoothChanges.x. Safe from any thread unless marked.
+ (BOOL)isOurs:(id)object; // our own renderers and synchronizers, which the hooks leave alone
+ (void)markOurs:(id)object;
+ (void)playerTick:(YTPlayerViewController *)player; // main thread
+ (void)renderer:(AVSampleBufferAudioRenderer *)renderer willEnqueue:(CMSampleBufferRef)buffer;
+ (BOOL)rendererWantsMore:(AVSampleBufferAudioRenderer *)renderer; // load a song's ending early
+ (void)rendererWillFlush:(AVSampleBufferAudioRenderer *)renderer;
+ (float)volumeFor:(AVSampleBufferAudioRenderer *)renderer wanted:(float)volume; // what to really set
+ (void)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer added:(id)renderer;
+ (void)synchronizerWillChange:(AVSampleBufferRenderSynchronizer *)synchronizer time:(CMTime)time; // invalid time: rate only
// YouTube starts a player (`call` names how, for the test log). YES: it was started here
// instead, held until the next song is due.
+ (BOOL)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer starts:(float)rate time:(CMTime)time by:(NSString *)call;
+ (void)videoFrameShown;
+ (void)playbackStartedFromPlaylist:(NSString *)playlistId; // main thread; nil when none
@end
