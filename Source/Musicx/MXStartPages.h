#import "MXPage.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUMadeLists.h"
#import "../AIPlaylist/YTMUStart.h"
#import "../AIPlaylist/YTMUMixes.h"

// The pages a playlist can start from, opened from the playlist screen: one of their own playlists,
// artists blended, parts one after the other. Each ends in +[MXStudioViewController make:from:].

// Holds them, over the playlist screen.
@interface MXStartNav : UINavigationController
+ (void)open:(UIViewController *)page from:(UIViewController *)studio; // with a way back, and their picture at the top right
@end

// A page with one thing to do at its bottom, over the keyboard when that's up.
@interface MXMakePage : MXPage
@property (nonatomic, strong, readonly) UIControl *go;
@property (nonatomic, readonly) NSString *goTitle; // "Create" unless a page says otherwise
- (void)make;
@end

// The words of a request as a query, read by the AI when there is one. Not on the main thread.
YTMUVibeQuery *MXReadWords(NSString *words, NSUInteger sources, BOOL *usedAI);

// Every artist to pick from: those they listen to, most first, then the others of their library.
NSArray<MXPick *> *MXArtistsToPick(YTMUListening *listening, NSArray<YTMUTrack *> *library, NSArray<NSString *> *without);

// Every playlist in this account's library, nil when it can't be read; what's known of those Musicx made
// is brought up to date with it. Not on the main thread.
NSArray<NSDictionary<NSString *, id> *> *MXTheirPlaylists(YTMUAccountPlace *place, NSError **error);

YTMUStart *MXOpenMade(YTMUMadeList *list); // opens it, with its songs as they are now

@interface MXMadePage : MXPickPage // those Musicx made, to open one
- (instancetype)initForAccount:(YTMUAccountPlace *)place;
@end

@interface MXMinePage : MXPickPage // their playlists, to pick one
- (instancetype)initForAccount:(YTMUAccountPlace *)place;
@end

@interface MXFromPage : MXPage // what to make of it
- (instancetype)initWithPlaylist:(NSDictionary<NSString *, id> *)playlist for:(YTMUAccountPlace *)place; // of MXTheirPlaylists
@end

@interface MXBlendPage : MXMakePage
@end

@interface MXPartsPage : MXMakePage
@end
