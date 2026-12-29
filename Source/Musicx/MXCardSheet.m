#import "MXCardSheet.h"
#import "MXChips.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"
#import "MXListViews.h"
#import "MXPickerPage.h"
#import "../AIPlaylist/YTMUUsual.h"

@implementation MXCardSheet {
    YTMUCard *_card;
    YTMUPicker *_picker;
    UILabel *_note;
    UIStackView *_choices;
    MXTap *_keep;
    BOOL _kept;
    NSUInteger _turn, _songs;
}

- (instancetype)initWithCard:(YTMUCard *)card {
    if ((self = [super initWithTitle:nil text:nil])) {
        _card = card;
        _songs = card.count;
        _picker = [YTMUPicker with:[card query] songs:card.start.songs ?: card.start.among facts:[MXDeck shared].facts usual:[YTMUUsual shared]];
        [self build];
    }
    return self;
}

- (YTMUCard *)now {
    return _picker.changed ? [[_picker cardNamed:_card.name songs:_songs] lookingLike:_card] : _card;
}

- (void)build {
    __weak typeof(self) weakSelf = self;
    UILabel *name = MXLabel(_card.name, 20, UIFontWeightBold, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    _note = MXLabel(_card.note, 14, UIFontWeightRegular, MXDream.secondaryText);
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, _note]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[MXCardFace(_card, 58), texts]];
    head.spacing = 14;
    head.alignment = UIStackViewAlignmentCenter;
    [self addView:MXInset(head, 4, 20, 14)];

    _choices = [UIStackView new];
    _choices.axis = UILayoutConstraintAxisVertical;
    _choices.spacing = 8;
    [self addView:MXInset(_choices, 0, 20, 16)];
    [self fill];

    _kept = MXIsKept([MXDeck shared].cards, _card);
    MXTap *play = MXAct(@"play.fill", nil, YES, ^{ [weakSelf end:weakSelf.onPlay]; });
    play.accessibilityLabel = @"Play now";
    _keep = MXAct(@"pin", @"Keep on top", NO, ^{ [weakSelf keep]; });
    [self showKeep];
    MXTap *make = MXAct(@"sparkles", @"Make a list", NO, ^{ [weakSelf end:weakSelf.onMake]; });
    UIStackView *acts = [[UIStackView alloc] initWithArrangedSubviews:@[_keep, play, make]];
    acts.distribution = UIStackViewDistributionFillEqually;
    acts.alignment = UIStackViewAlignmentTop;
    [self addView:MXInset(acts, 0, 12, 10)];

    [self add:@"Change everything" note:@"Kind, feel, artists, years, and more" symbol:@"slider.horizontal.3" then:nil].onTap = ^{ [weakSelf end:weakSelf.onChange]; };
    [self add:@"See the songs" note:@"And leave some out" symbol:@"music.note.list" then:nil].onTap = ^{ [weakSelf end:weakSelf.onSongs]; };
    [self add:@"Rename" note:nil symbol:@"pencil" then:nil].onTap = ^{ [weakSelf closeThen:weakSelf.onRename]; };
    if (_kept) return; // what they keep themselves they let go
    [self add:@"Fewer like this" note:nil symbol:@"hand.thumbsdown" then:nil].onTap = ^{ [weakSelf closeThen:weakSelf.onLess]; };
    [self add:@"Don't show this one again" note:nil symbol:@"eye.slash" then:nil].onTap = ^{ [weakSelf closeThen:weakSelf.onHide]; };
}

// A kept one that was changed here is saved; one that wasn't is let go.
- (void)showKeep { if (_kept) MXSetAct(_keep, _picker.changed ? @"checkmark" : @"pin.slash", _picker.changed ? @"Save change" : @"Don't keep"); }
- (void)keep { if (_kept && !_picker.changed) [self closeThen:self.onLetGo]; else [self end:self.onKeep]; }

- (void)end:(void (^)(YTMUCard *))with {
    YTMUCard *card = [self now];
    [self closeThen:^{ if (with) with(card); }];
}

- (void)fill {
    for (UIView *v in [_choices.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    for (NSArray<NSString *> *a in @[@[@"length", @"How long"], @[@"feel", @"Feel"], @[@"songs", @"New songs"]]) {
        if (_picker.songs && [a[0] isEqualToString:@"songs"]) continue; // it's of certain songs
        YTMUPickGroup *few = [_picker few:a[0]];
        if (few.picks.count < 2) continue;
        NSMutableArray<UIView *> *chips = [NSMutableArray array];
        for (YTMUPick *p in few.picks) {
            MXTap *chip = MXChip(p.text, nil, p.chosen, ^{ [weakSelf tapped:p]; });
            if (p.chosen) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
            [chips addObject:chip];
        }
        UILabel *what = MXLabel(a[1], 13.5, UIFontWeightSemibold, MXDream.secondaryText);
        [_choices addArrangedSubview:what];
        MXFlow *flow = [[MXFlow alloc] initWithViews:chips];
        [_choices addArrangedSubview:flow];
        [_choices setCustomSpacing:14 afterView:flow];
    }
    _choices.superview.hidden = !_choices.arrangedSubviews.count;
}

- (void)tapped:(YTMUPick *)pick {
    NSString *said = [_picker tap:pick];
    [self fill];
    [self showKeep];
    NSUInteger turn = ++_turn;
    __weak typeof(self) weakSelf = self;
    BOOL (^still)(void) = ^BOOL { MXCardSheet *s = weakSelf; return s && s->_turn == turn; };
    if (said) _note.text = said;
    [[MXDeck shared] count:_picker.query among:_picker.songs still:still then:^(YTMUFitting *f) {
        MXCardSheet *s = weakSelf;
        if (!s) return;
        s->_songs = f.sure.count;
        NSString *title = [s->_picker titleFor:f], *more = said ?: [s->_picker isShort:f] ? [s->_picker noteFor:f] : nil;
        s->_note.text = more.length ? [NSString stringWithFormat:@"%@. %@", title, more] : title;
    }];
}

@end
