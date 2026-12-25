#import "MXPage.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUStart.h"

// The Listening tab of "Your Musicx" and the pages behind it: how long, which artists and songs, what
// to make of it, what Musicx learns from it, and forgetting some of it.
@interface MXListeningTab : NSObject
- (instancetype)initWithPage:(MXPage *)page;
@property (nonatomic, copy) void (^changed)(void); // there's something else to show: fill again
@property (nonatomic, readonly) YTMUAccountHas has;
- (void)refresh;                                   // worked out again, in the background
- (void)fill:(UIStackView *)stack section:(YTMUAccountSection)section;
@end

// A song in a list of a page: tapped, it plays with the ones after it; ⋮ has the rest.
// changed: something about the song was changed from there.
MXRow *MXSongRow(UIViewController *page, NSArray<YTMUTrack *> *songs, NSUInteger index, NSString *note, void (^changed)(void));
void MXSongMore(UIViewController *page, NSArray<YTMUTrack *> *songs, NSUInteger index, void (^changed)(void)); // what its ⋮ opens

// One artist: how much they're played, how often they may come in playlists, playlists of them.
@interface MXArtistPage : MXPage
- (instancetype)initWithArtist:(NSString *)name;
@end

// What Musicx thinks they like, to correct.
@interface MXTastePage : MXPage
@end
