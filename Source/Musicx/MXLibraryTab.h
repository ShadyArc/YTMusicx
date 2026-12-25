#import "MXPage.h"
#import "../AIPlaylist/YTMUShelf.h"

// The Library tab of "Your Musicx" and the pages behind it: how far the listening is, their music on
// a map of how it feels, lists by genre, decade, speed and language, and one song with everything
// Musicx knows about it, to correct.

// Their library to look through, as last worked out, of the account signed in; nil until then. Main thread.
extern NSString *const MXShelfDidChangeNotification;
YTMUShelf *MXShelf(void);
void MXShelfRefresh(void); // worked out again in the background; the notification says when it's there

@interface MXLibraryTab : NSObject
- (instancetype)initWithPage:(MXPage *)page;
- (void)fill:(UIStackView *)stack;
- (void)progress; // the analysis moved on: what's different is changed in place
@end

// Every song as a dot, sad to happy across and calm to full of energy up, with one corner picked.
@interface MXMoodMap : UIView
@property (nonatomic, copy) void (^onPick)(YTMUShelfCorner corner);
- (void)show:(NSArray<YTMUShelfSong *> *)songs picked:(YTMUShelfCorner)corner;
@end

// The songs in some places of the shelf (YTMUShelf.h), to narrow down, search, play and make a playlist of.
@interface MXSongsPage : UIViewController
- (instancetype)initWithKeys:(NSArray<NSString *> *)keys;
@end

// One song: what's known about it, each detail to correct, and how it went between them.
@interface MXSongPage : MXPage
- (instancetype)initWithSong:(YTMUTrack *)song;
@end

// Songs they have more than one copy of: which one to use in playlists.
@interface MXCopiesPage : MXPage
- (instancetype)initWithSongs:(NSArray<NSArray<YTMUTrack *> *> *)songs;
@end

// A playlist of exactly these, in the order they're in; asks how many of a long list.
void MXMakeList(UIViewController *page, NSArray<YTMUShelfSong *> *songs, NSString *title, YTMUShelfOrder order);
