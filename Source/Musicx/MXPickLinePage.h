#import "MXPicking.h"

// One line of "Change it": all it can be, theirs first with how many songs that is, a field for anything
// else, and the same to leave out.
@interface MXPickLinePage : MXPage
- (instancetype)initWithPicking:(MXPicking *)work kind:(NSString *)kind;
@property (nonatomic, copy) void (^onChange)(void), (^onSongs)(void);
@end

// Chips to pick from; MXPickNumbers fills in how many of their songs each is, for all chips in a view.
UIView *MXPickChips(NSArray<YTMUPick *> *picks, void (^tapped)(YTMUPick *pick));
void MXPickNumbers(MXPicking *work, UIView *in);
void MXPickFocus(UIView *in, YTMUPick *pick); // VoiceOver stays on the chip that was tapped, once they were made anew
