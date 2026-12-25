#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@class YTPlayerViewController;

// Smooth song changes (docs/research/apple-music-transitions.md, section 7).
//
// YouTube Music plays one song at a time: its player hands the audio to an
// AVSampleBufferAudioRenderer. Near the end of a song, what it has loaded of the ending is
// kept. In time for the next song, that ending starts on a player of our own (MXEnding),
// silent and in step with YouTube's; the sound moves across to it; then YouTube, silent, is
// sent to the end of the song, so it goes on to the next one just as if the song had ended.
// Its start is held until the exact moment it's due.
//
// What the change sounds like is planned in MusicModel/mx_change.h, from the beats of both
// songs (MXBeatStore) when they were heard before: an 8-second mix on the beat when their
// speeds match, a short fade when they don't; or as chosen in Your Musicx (YTMUSongChanges). In a mix the next song's first seconds play on a
// player of our own too (MXOpening), with the bass held back. Silence you can't hear at the end
// of a song is cut. Albums played in order and videos are left as they are. Off in Your Musicx
// (Settings).
@interface MXSmoothChanges : NSObject

+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;
// Goes to just before the end of the song playing, to hear how it changes. nil, or why it can't.
// Main thread.
+ (NSString *)hearNext;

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
