#import <Foundation/Foundation.h>
#import "YTMUSoundLabels.h"

// Runs the music model (MusicModel/ in the tweak's bundle) on audio files on the
// phone: decode, mix to mono, resample to 16 kHz, then mx_listen.
@interface YTMUSoundModel : NSObject
+ (instancetype)shared;

// The model files are in the bundle (and haven't failed to load).
- (BOOL)isAvailable;

// Any file AVAudioFile reads, e.g. a Deezer MP3 preview (the first minute is used).
// nil when it can't be decoded or is shorter than about 2 seconds. Blocking; safe from
// several threads at once.
- (YTMUSoundLabels *)labelsForAudioFile:(NSURL *)url;

// The song's speed in beats a minute, and how steady it is (0-1), from 20 seconds of the file;
// 0 when there's no beat to go by. NO when it can't be measured. Blocking; one at a time.
- (BOOL)hearsBeats; // the beat finder's file is in the bundle (and hasn't failed to load)
- (BOOL)speedOfAudioFile:(NSURL *)url bpm:(double *)bpm steady:(double *)steady;

// Frees the model (about 30 MB) once no listening is using it; it loads again when
// needed. It also frees itself after a minute without listening.
- (void)unload;
@end
