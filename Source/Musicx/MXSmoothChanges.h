#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@class YTPlayerViewController;

// Smooth song changes, the way Apple Music makes them
// (docs/research/apple-music-transitions.md).
//
// YouTube Music plays one song at a time: its player hands the audio to an
// AVSampleBufferAudioRenderer. Near the end of a song, the last seconds it has
// already loaded are kept. At the fade point YouTube is sent to the end of the
// song, so it goes on to the next one just as if the song had ended, while the
// kept ending plays on a player of our own. The two cross-fade over Apple's 2 s
// with constant power. Silence at the end of a song is cut; silence at the start
// of the next is covered by the old song's ending. Albums played in order and
// videos are left as they are. Off in Musicx Settings.
@interface MXSmoothChanges : NSObject

+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;

// Called from the hooks in SmoothChanges.x. Safe from any thread unless marked.
+ (BOOL)isOurs:(id)object; // our own renderer and synchronizer, which the hooks leave alone
+ (void)playerTick:(YTPlayerViewController *)player; // main thread
+ (void)renderer:(AVSampleBufferAudioRenderer *)renderer willEnqueue:(CMSampleBufferRef)buffer;
+ (void)rendererWillFlush:(AVSampleBufferAudioRenderer *)renderer;
+ (float)volumeFor:(AVSampleBufferAudioRenderer *)renderer wanted:(float)volume; // what to really set
+ (void)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer added:(id)renderer;
+ (void)synchronizerWillChange:(AVSampleBufferRenderSynchronizer *)synchronizer time:(CMTime)time; // invalid time: rate only
+ (void)videoFrameShown;
+ (void)playbackStartedFromPlaylist:(NSString *)playlistId; // main thread; nil when none
@end
