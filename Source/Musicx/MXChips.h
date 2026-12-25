#import "MXPage.h"
#import "../AIPlaylist/YTMUChips.h"

// What a request says, as chips to tap, and the sheets that change them.

NSString *MXChipSymbol(NSString *kind); // for a kind of YTMUPoint or YTMUChip
// White for what they said, dark for the rest. A tap opens it, or adds it. symbol can be nil.
MXTap *MXChip(NSString *text, NSString *symbol, BOOL said, void (^tapped)(void));
UIView *MXQuietChip(NSString *text, NSString *symbol); // only to look at

// "How long?" with its choices, the one in use ticked, and a field for anything else.
@interface MXChipSheet : MXSheet
// pick: something was chosen; gives the chip as it is now, for those where several can be on.
// typed: what they typed as settings, nil when it says nothing of the kind.
+ (instancetype)sheetFor:(YTMUChip *)chip pick:(YTMUChip *(^)(NSDictionary *settings))pick typed:(NSDictionary *(^)(NSString *text, YTMUChip *chip))typed;
// What can be added, to pick one of.
+ (MXSheet *)adding:(NSArray<YTMUChip *> *)chips then:(void (^)(YTMUChip *chip))then;
@end
