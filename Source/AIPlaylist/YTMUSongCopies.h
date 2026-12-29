#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

// Copies of one recording: the song and its music video, a lyrics or visualizer upload, a
// remaster. They are one song: one place in a playlist, their plays added up. Other versions
// (live, remix, acoustic, sped up, slowed, cover, instrumental…) are other songs. Plain
// Foundation, so it is tested on Linux.

// One upload, read for which recording it is: the songs its title may name, everyone (and the film) named with
// it, and which version it says it is. "Song (Lyrics)", "Artist - Song | Official Music Video" from a label's
// channel and "Film - Song Video | Singer" can all be one recording.
@interface YTMURecording : NSObject
+ (instancetype)of:(YTMUTrack *)track;
- (BOOL)isSameAs:(YTMURecording *)other;
@property (nonatomic, readonly) NSArray<NSString *> *names; // who the title names; nobody when it says it's a cover
@end

// Recordings with something kept for each. Not for use by several threads at once.
@interface YTMURecordings : NSObject
@property (nonatomic, readonly) NSUInteger count;
+ (instancetype)with:(NSArray<YTMUTrack *> *)tracks; // each as its track
- (void)add:(YTMURecording *)recording as:(id)what;
- (id)find:(YTMURecording *)recording; // what the first copy of it was added as
- (NSArray *)findAll:(YTMURecording *)recording;
@end

@interface YTMUSongCopies : NSObject
// A recording's name to save things under: the artist, the title and any words in the title that aren't packaging
// ("Official Video", "Lyrics", "Remastered 2011", "feat. X"…). "" with no title. Copies whose titles are written
// quite differently have different ones: whether two are the same is YTMURecording's to say.
+ (NSString *)keyForTitle:(NSString *)title artist:(NSString *)artistInfo;
// One track per recording, where its first copy was. The one kept is the most played (plays),
// then the song rather than its video. When there are copies it's a new track: plays added
// up, the most recent ranks, liked if any copy is, and the others' ids in otherCopies. A video
// is named as the song is, when that is among them: "Song" by its singer, not what a label's
// channel wrote. The tracks given are never changed.
+ (NSArray<YTMUTrack *> *)mergeCopies:(NSArray<YTMUTrack *> *)tracks plays:(NSUInteger (^)(YTMUTrack *track))plays;
// A title's decorations, joined: its (…) and […] parts and what follows its last " - ". *base
// gets the title without them, and without the artist's name in front ("Artist - Song").
+ (NSString *)decorationsOf:(NSString *)title artist:(NSString *)artist base:(NSString **)base;
// Which recording a title says it is, in the words of YTMUVersionWords: "Song (DJ X Remix)" and "Song DJ Remix" are "remix".
+ (NSString *)versionOf:(NSString *)title artist:(NSString *)artist;
// Whether that only says how a recording was put up: "Official Music Video", "Remastered 2011", "feat. X".
+ (BOOL)isPackaging:(NSString *)part;
@end
