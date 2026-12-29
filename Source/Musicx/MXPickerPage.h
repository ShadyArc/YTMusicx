#import "MXPage.h"
#import "../AIPlaylist/YTMUCards.h"
#import "../AIPlaylist/YTMUPicker.h"

// "Change it" for a card, "Pick and mix" without one: everything a playlist can be told, by taps, with how
// many of their songs fit at every step. What it's worked out with is YTMUPicker; MXDeck counts.
@interface MXPickerPage : MXPage
- (instancetype)initWithCard:(YTMUCard *)card;     // nil: Pick and mix
@property (nonatomic) BOOL toSongs;                // straight on to the songs that fit
@property (nonatomic) BOOL turning;                // its ▶ was tapped, and its songs are being picked
@property (nonatomic, copy) void (^onPlay)(YTMUCard *card), (^onMake)(YTMUStart *start);
@property (nonatomic, copy) void (^onStop)(void);  // something was changed: what's being picked isn't it any more
@property (nonatomic, copy) void (^onKept)(void);
@end

// Keeps a card as it is now, in the place of the one it was when that's kept too.
YTMUCard *MXKeepCard(YTMUCards *cards, YTMUCard *was, YTMUCard *now);
BOOL MXIsKept(YTMUCards *cards, YTMUCard *card);
