#import "MXPicking.h"

// One line of "Change it": all it can be, theirs first with how many songs that is, a field for anything
// else, and the same to leave out.
@interface MXPickLinePage : MXPage
- (instancetype)initWithPicking:(MXPicking *)work kind:(NSString *)kind;
@property (nonatomic, copy) void (^onChange)(void), (^onSongs)(void);
@end

// Chips to pick from, with how many of their songs each is. again: something was picked, or what it says changed.
UIView *MXPickChips(MXPicking *work, NSArray<YTMUPick *> *picks, NSArray<UIView *> *more, void (^tapped)(YTMUPick *pick));
void MXPickNumbers(MXPicking *work, UIView *in); // fills in the numbers of all chips in a view
