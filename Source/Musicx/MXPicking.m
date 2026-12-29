#import "MXPicking.h"
#import "MXDeck.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUUsual.h"

static NSTimeInterval Now(void) { return [NSDate date].timeIntervalSince1970; }
static const NSUInteger kHandful = 6;

@implementation MXPicking {
    MXDeck *_deck;
    NSUInteger _turn, _numbersTurn;
    NSMutableDictionary<NSString *, NSNumber *> *_known; // by what was counted
}

- (instancetype)initWithCard:(YTMUCard *)card {
    if ((self = [super init])) {
        _deck = [MXDeck shared];
        _known = [NSMutableDictionary dictionary];
        [self is:card];
        YTMUVibeQuery *half = [_deck.cards halfwayFor:card.key at:Now()];
        if (half) [_picker goOnWith:half];
        _wentOn = _picker.changed;
        [self count];
    }
    return self;
}

- (void)is:(YTMUCard *)card {
    _card = card;
    _picker = [YTMUPicker with:[card query] songs:card.start.songs ?: card.start.among facts:_deck.facts usual:[YTMUUsual shared]];
}

- (void)changed {
    [_deck.cards halfway:_picker.changed ? _picker.query : nil for:_card.key at:Now()];
    [self count];
}

- (void)done { [_deck.cards halfway:nil for:_card.key at:Now()]; }

- (void)readAgain {
    if (_deck.facts) _picker.facts = _deck.facts;
    [_known removeAllObjects];
    [self count];
}

- (void)count {
    NSUInteger turn = ++_turn;
    _counting = YES;
    _ways = nil;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf countNow:turn]; });
}

- (void)countNow:(NSUInteger)turn {
    if (turn != _turn) return; // they tapped on
    __weak typeof(self) weakSelf = self;
    BOOL (^still)(void) = ^BOOL { MXPicking *s = weakSelf; return s && s->_turn == turn; };
    NSArray<YTMUTrack *> *among = _picker.songs;
    [_deck count:_picker.query among:among still:still then:^(YTMUFitting *f) {
        MXPicking *s = weakSelf;
        if (!s) return;
        s->_counting = NO;
        s->_fitting = f;
        if (s.onCount) s.onCount();
        if (![s->_picker isShort:f]) return;
        YTMUPicker *copy = [s->_picker copy];
        [s->_deck ask:^id(YTMUPlaylistEngine *engine) {
            if (!still()) return nil;
            engine.only = among;
            return [copy waysFrom:f fits:^YTMUFitting *(YTMUVibeQuery *q) { return still() ? [engine whatFits:q] : nil; }];
        } then:^(NSArray<YTMUPickWay *> *ways) {
            MXPicking *me = weakSelf;
            if (!ways || !still()) return;
            me->_ways = [ways copy];
            if (me.onCount) me.onCount();
        }];
    }];
}

- (YTMUCard *)now {
    if (_card && !_picker.changed) return _card;
    YTMUCard *c = [_picker cardNamed:_card.name songs:_fitting.sure.count];
    return _card ? [c lookingLike:_card] : c;
}

- (YTMUStart *)start {
    if (_card && !_picker.changed) return [_deck startOf:_card];
    YTMUStart *start = [_picker startNamed:_card.name fitting:_counting ? nil : _fitting];
    start.card = [self now].key; // other songs each time
    return start;
}

- (void)numbersOf:(NSArray<YTMUPick *> *)picks each:(void (^)(YTMUPick *, NSUInteger))each {
    NSUInteger turn = ++_numbersTurn;
    NSMutableArray<NSArray *> *left = [NSMutableArray array];
    for (YTMUPick *p in picks) {
        if (!p.counts) continue;
        YTMUVibeQuery *q = [_picker queryWith:p];
        NSString *key = q.dictionaryValue.description;
        NSNumber *known = _known[key];
        if (known) each(p, known.unsignedIntegerValue); else if (q) [left addObject:@[p, q, key]];
    }
    [self numbers:left from:0 turn:turn each:each];
}

- (void)numbers:(NSArray<NSArray *> *)left from:(NSUInteger)at turn:(NSUInteger)turn each:(void (^)(YTMUPick *, NSUInteger))each {
    if (at >= left.count) return;
    NSArray<NSArray *> *few = [left subarrayWithRange:NSMakeRange(at, MIN(kHandful, left.count - at))];
    NSArray<YTMUTrack *> *among = _picker.songs;
    __weak typeof(self) weakSelf = self;
    BOOL (^still)(void) = ^BOOL { MXPicking *s = weakSelf; return s && s->_numbersTurn == turn; };
    [_deck ask:^id(YTMUPlaylistEngine *engine) {
        if (!still()) return nil;
        engine.only = among;
        NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
        for (NSArray *a in few) @autoreleasepool { [counts addObject:@([engine whatFits:a[1]].sure.count)]; }
        return counts;
    } then:^(NSArray<NSNumber *> *counts) {
        MXPicking *s = weakSelf;
        if (!s || counts.count != few.count) return;
        for (NSUInteger i = 0; i < few.count; i++) {
            s->_known[few[i][2]] = counts[i];
            if (still()) each(few[i][0], counts[i].unsignedIntegerValue);
        }
        if (still()) [s numbers:left from:at + kHandful turn:turn each:each];
    }];
}

@end

#pragma mark - The bar

BOOL MXNarrow(void) { return [UIScreen mainScreen].bounds.size.width < 350; }

@implementation MXPickBar {
    UIStackView *_all, *_in, *_ways;
    UIView *_box;
    MXScrollView *_shelf;
    MXTap *_line;
    UILabel *_title, *_note;
    UIImageView *_arrow;
    NSArray<YTMUPickWay *> *_shown;
    NSLayoutConstraint *_low;
    __weak UIViewController *_page;
    __weak UIScrollView *_scroll;
    CGFloat _keyboard;
}

- (instancetype)initWithButtons:(NSArray<UIView *> *)buttons {
    if ((self = [super initWithFrame:CGRectZero])) {
        _title = MXLabel(nil, 16.5, UIFontWeightBold, MXDream.text);
        _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _title.numberOfLines = _note.numberOfLines = 2;
        UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _note]];
        texts.axis = UILayoutConstraintAxisVertical;
        texts.spacing = 2;
        _arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.right", 13, UIImageSymbolWeightSemibold)];
        _arrow.tintColor = MXDream.secondaryText;
        [_arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_arrow setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[texts, _arrow]];
        line.spacing = 12;
        line.alignment = UIStackViewAlignmentCenter;
        _line = [MXTap new];
        [_line hold:line top:11 side:16 bottom:11];
        [_line.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        __weak typeof(self) weakSelf = self;
        _line.onTap = ^{ if (weakSelf.onSongs) weakSelf.onSongs(); };

        _ways = [UIStackView new];
        _ways.spacing = 8;
        _ways.translatesAutoresizingMaskIntoConstraints = NO;
        _shelf = [MXScrollView new];
        _shelf.showsHorizontalScrollIndicator = NO;
        _shelf.contentInset = UIEdgeInsetsMake(0, 16, 0, 16);
        _shelf.hidden = YES;
        [_shelf addSubview:_ways];
        [NSLayoutConstraint activateConstraints:@[
            [_ways.topAnchor constraintEqualToAnchor:_shelf.contentLayoutGuide.topAnchor],
            [_ways.bottomAnchor constraintEqualToAnchor:_shelf.contentLayoutGuide.bottomAnchor constant:-14],
            [_ways.leadingAnchor constraintEqualToAnchor:_shelf.contentLayoutGuide.leadingAnchor],
            [_ways.trailingAnchor constraintEqualToAnchor:_shelf.contentLayoutGuide.trailingAnchor],
            [_ways.heightAnchor constraintEqualToAnchor:_shelf.frameLayoutGuide.heightAnchor constant:-14],
        ]];
        _in = [[UIStackView alloc] initWithArrangedSubviews:@[_line, _shelf]];
        _in.axis = UILayoutConstraintAxisVertical;
        _box = [UIView new];
        _box.backgroundColor = MXDream.dusk; // what scrolls under it doesn't show through
        _box.layer.cornerRadius = 16;
        _box.layer.cornerCurve = kCACornerCurveContinuous;
        _box.clipsToBounds = YES;
        MXFill(_in, _box, 0, 0, 0);

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:buttons];
        row.spacing = 8; // all of them fit on the narrowest phone
        row.alignment = UIStackViewAlignmentCenter;
        for (UIView *b in buttons) { // no wider than their words, but for the last
            if (b == buttons.lastObject) break;
            NSLayoutConstraint *snug = [b.widthAnchor constraintEqualToConstant:0];
            snug.priority = UILayoutPriorityDefaultLow;
            snug.active = YES;
        }
        _all = [[UIStackView alloc] initWithArrangedSubviews:@[_box, row]];
        _all.axis = UILayoutConstraintAxisVertical;
        _all.spacing = 10;
        MXShade *shade = [MXShade new];
        shade.userInteractionEnabled = NO;
        for (UIView *v in @[shade, _all]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
        _low = [_all.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor constant:-12];
        NSLayoutConstraint *wide = [_all.widthAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.widthAnchor constant:-32];
        wide.priority = 999;
        [NSLayoutConstraint activateConstraints:@[
            _low, wide,
            [_all.widthAnchor constraintLessThanOrEqualToConstant:560],
            [_all.centerXAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.centerXAnchor],
            [_all.topAnchor constraintEqualToAnchor:self.topAnchor constant:24],
            [shade.topAnchor constraintEqualToAnchor:self.topAnchor], [shade.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [shade.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [shade.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        ]];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)addTo:(UIViewController *)page scroll:(UIScrollView *)scroll {
    _page = page;
    _scroll = scroll;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [page.view addSubview:self];
    [NSLayoutConstraint activateConstraints:@[
        [self.leadingAnchor constraintEqualToAnchor:page.view.leadingAnchor], [self.trailingAnchor constraintEqualToAnchor:page.view.trailingAnchor],
        [self.bottomAnchor constraintEqualToAnchor:page.view.bottomAnchor],
    ]];
    // Hidden comes as a change of its frame too.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

// Over it a finger scrolls the page.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self || hit == _all ? nil : hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIScrollView *scroll = _scroll;
    CGFloat low = MAX(0, _all.bounds.size.height + 28 + _keyboard);
    if (fabs(scroll.contentInset.bottom - low) < 0.5) return;
    UIEdgeInsets inset = scroll.contentInset;
    inset.bottom = low;
    scroll.contentInset = scroll.scrollIndicatorInsets = inset;
}

- (void)keyboardMoves:(NSNotification *)n {
    UIViewController *page = _page;
    if (!page.view.window || page.presentedViewController) return;
    CGRect board = [page.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    _keyboard = MAX(0, CGRectGetMaxY(page.view.bounds) - CGRectGetMinY(board) - page.view.safeAreaInsets.bottom);
    _low.constant = -12 - _keyboard;
    [self setNeedsLayout];
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] ?: 0.25 delay:0
                        options:[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16 animations:^{ [page.view layoutIfNeeded]; } completion:nil];
}

- (void)show:(MXPicking *)work {
    MXDeck *deck = [MXDeck shared];
    YTMUFitting *f = work.fitting;
    BOOL unread = !f && ![[YTMULibrary shared] hasSavedCopy], few = !work.counting && [work.picker isShort:f];
    BOOL none = !f && !unread && deck.noMusic; // nothing to count: a new account
    [self showWays:work.counting || (few && !work.ways) ? nil : few ? work.ways : @[]];
    NSString *title = f ? [work.picker titleFor:f] : unread ? deck.problem ?: @"Reading your music…" : none ? @"You don't have songs yet" : @"Counting your songs…";
    NSString *note = f ? [work.picker noteFor:f] : unread ? @"You can go on choosing meanwhile." : none ? @"Like a few, or ask for new ones under “Which songs?”." : work.picker.says;
    if (_shown.count) note = note.length ? [note stringByAppendingString:@" You could:"] : @"You could:";
    BOOL news = ![_title.text isEqualToString:title] && f && !work.counting;
    _title.text = title;
    _note.text = note;
    if (_note.hidden != !note.length) _note.hidden = !note.length;
    _title.alpha = work.counting && f ? 0.55 : 1;
    BOOL more = f.sure.count + f.unheard.count > 0 && self.onSongs, hide = self.quiet && !few && !(work.counting && !_box.hidden);
    if (_box.hidden != hide) _box.hidden = hide;
    _arrow.hidden = !more;
    _line.userInteractionEnabled = more;
    _line.accessibilityLabel = note.length ? [NSString stringWithFormat:@"%@. %@", title, note] : title;
    _line.accessibilityTraits = more ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    _line.accessibilityHint = more ? @"Shows them, to leave some out" : nil;
    [self setNeedsLayout];
    if (news && UIAccessibilityIsVoiceOverRunning()) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, title);
}

// nil: not known yet. Those there stay until then, so nothing jumps, but can't be tapped: they'd go back to what was.
- (void)showWays:(NSArray<YTMUPickWay *> *)ways {
    _shelf.userInteractionEnabled = ways != nil;
    _shelf.alpha = ways ? 1 : 0.5;
    if (!ways || ways == _shown) return;
    _shown = ways;
    for (UIView *v in [_ways.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    for (YTMUPickWay *w in ways) {
        UILabel *text = MXLabel(w.text, 14.5, UIFontWeightMedium, MXDream.text), *brings = MXLabel(w.brings, 14.5, UIFontWeightBold, MXDream.text);
        text.numberOfLines = brings.numberOfLines = 1;
        brings.hidden = !w.brings.length;
        UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[text, brings]];
        in.spacing = 12;
        MXTap *chip = [MXTap new];
        chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        chip.layer.cornerRadius = 10;
        [chip hold:in top:12 side:14 bottom:12];
        chip.accessibilityLabel = w.brings.length ? [NSString stringWithFormat:@"%@, %@", w.text, w.brings] : w.text;
        chip.onTap = ^{ if (weakSelf.onWay) weakSelf.onWay(w); };
        [_ways addArrangedSubview:chip];
    }
    _shelf.contentOffset = CGPointMake(-_shelf.contentInset.left, 0);
    if (_shelf.hidden != !ways.count) _shelf.hidden = !ways.count;
}

@end
