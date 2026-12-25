#import <Foundation/Foundation.h>

// Links for playing the studio's songs in YouTube Music's own player without saving
// anything: YouTube makes a temporary, unsaved list from a set of songs. Plain values,
// so they're tested off the phone.

// The songs to play when one is tapped: it and the ones after it, at most limit.
NSArray<NSString *> *YTMUPlayOrder(NSArray<NSString *> *ids, NSUInteger start, NSUInteger limit);

// A YouTube link that answers with a temporary list of these songs (at most 50; odd ids
// are left out), or nil when none is left.
NSURL *YTMUTemporaryListURL(NSArray<NSString *> *ids);

// The temporary list's id from where that link sends you ("...&list=TLGG..."), or nil.
NSString *YTMUTemporaryListId(NSString *location);

// A YouTube Music link to the song, in the list when there is one; nil for odd ids.
NSURL *YTMUWatchLink(NSString *videoId, NSString *listId);

// The song a link to YouTube or YouTube Music is to, also with words around it; nil when there's none.
NSString *YTMUSongInLink(NSString *text);
