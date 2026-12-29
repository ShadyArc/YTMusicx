#import "MXPage.h"
#import "../AIPlaylist/YTMUPicker.h"

// What a long press or ⋯ on a card opens: the few things one changes most, right there, and the rest.
@interface MXCardSheet : MXSheet
- (instancetype)initWithCard:(YTMUCard *)card;
// The card as it is after what they tapped, or the one it was opened with.
@property (nonatomic, copy) void (^onPlay)(YTMUCard *card), (^onMake)(YTMUCard *card), (^onKeep)(YTMUCard *card), (^onChange)(YTMUCard *card), (^onSongs)(YTMUCard *card);
@property (nonatomic, copy) void (^onLetGo)(void), (^onRename)(void), (^onLess)(void), (^onHide)(void);
@end
