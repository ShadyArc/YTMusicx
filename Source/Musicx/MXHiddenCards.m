#import "MXHiddenCards.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"

@implementation MXHiddenCards

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) self.title = @"Hidden cards";
    return self;
}

- (BOOL)titled { return YES; }

- (void)fill {
    YTMUCards *cards = [MXDeck shared].cards;
    NSArray<YTMUCard *> *hidden = cards.hidden, *less = cards.less;
    if (!hidden.count && !less.count) {
        [self.stack addArrangedSubview:MXInset(MXLabel(@"No cards are hidden.", 16, UIFontWeightRegular, MXDream.secondaryText), 16, 20, 16)];
        return;
    }
    [self show:hidden under:hidden.count && less.count ? @"Never shown" : nil];
    [self show:less under:@"Fewer like these"];
    __weak typeof(self) weakSelf = self;
    if (hidden.count + less.count > 1)
        [self.stack addArrangedSubview:MXInset(MXButton(@"Bring all back", nil, NO, 50, ^{ [cards bringAllBack]; [weakSelf back]; }), 20, 16, 8)];
}

- (void)show:(NSArray<YTMUCard *> *)these under:(NSString *)title {
    if (!these.count) return;
    if (title) [self.stack addArrangedSubview:MXSectionHead(title, nil, nil)];
    YTMUCards *cards = [MXDeck shared].cards;
    __weak typeof(self) weakSelf = self;
    for (YTMUCard *c in these) {
        MXRow *row = [[MXRow alloc] initWithPicture:MXCardFace(c, 48) title:c.name note:c.note];
        MXTap *bring = MXSmallButton(@"Bring back", ^{ [cards bringBack:c]; [weakSelf back]; });
        bring.accessibilityLabel = [@"Bring back " stringByAppendingString:c.name];
        row.end = bring;
        [self.stack addArrangedSubview:row];
    }
}

- (void)back {
    [MXDream success];
    [[MXDeck shared] refresh]; // they come from the next working out
    [self rebuild];
}

@end
