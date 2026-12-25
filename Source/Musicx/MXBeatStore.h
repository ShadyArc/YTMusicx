#import <Foundation/Foundation.h>
#import "../AIPlaylist/MusicModel/mx_beats.h"

// What the beat finder heard in each song's first and last minute, kept on the phone by
// video id. About songs, not about you: the same for every account.

typedef NS_ENUM(NSInteger, MXSongEdge) { MXSongStart, MXSongEnding };

typedef struct {
    mx_song_beats beats; // times in seconds of the song; .beats is 0 when it has no beat to find
    double seconds;      // how much of it was heard, at most MX_BEAT_SECONDS
    uint32_t codec;      // 'opus' or 'aac ': the same song starts a few hundredths later in one than in the other
} MXHeard;

@interface MXBeatStore : NSObject
+ (instancetype)shared;
- (BOOL)heard:(MXHeard *)out edge:(MXSongEdge)edge of:(NSString *)videoId;
- (void)keep:(MXHeard)heard edge:(MXSongEdge)edge of:(NSString *)videoId; // writes to disk: not on the main thread
- (void)clear; // all of it; heard again as songs are played
@end
