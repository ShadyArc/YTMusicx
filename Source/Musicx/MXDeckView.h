#import "MXPage.h"
#import "../AIPlaylist/YTMUDeck.h"

// The cards of the start screen as they're drawn. On each: ▶ plays it at once, ⋯ or a long press has the
// rest, and a tap anywhere else makes its list.

UIView *MXCardFace(YTMUCard *card, CGFloat side); // a small square of its colours, with its icon
MXTap *MXPlayDisc(CGFloat side, NSString *what, void (^tapped)(void)); // white and round
void MXTurn(MXTap *disc, BOOL on);                // its songs are being picked

@interface MXDeckView : UIStackView
@property (nonatomic, copy) void (^onPlay)(YTMUCard *card), (^onOpen)(YTMUCard *card), (^onMore)(YTMUCard *card);
@property (nonatomic, copy) void (^onNew)(void), (^onAgain)(void), (^onAll)(YTMUCardRow *row);
- (void)show:(NSArray<YTMUCardRow *> *)rows;
- (void)wait:(NSString *)text;                     // empty ones, with what it's doing
- (void)say:(NSString *)text button:(NSString *)button; // under what's there; the button calls onAgain. nil: nothing
@property (nonatomic, copy) NSString *turning;     // the key of the card whose ▶ turns
@property (nonatomic, readonly) BOOL empty;
@end

// Every card of a row: a page of its own.
@interface MXCardsPage : MXPage
- (instancetype)initWithRow:(YTMUCardRow *)row;
- (void)show:(YTMUCardRow *)row; // as it is now
@property (nonatomic, copy, readonly) NSString *key; // the row's
@property (nonatomic, copy) void (^onPlay)(YTMUCard *card), (^onOpen)(YTMUCard *card), (^onMore)(YTMUCard *card);
@property (nonatomic, copy) NSString *turning;
@end
