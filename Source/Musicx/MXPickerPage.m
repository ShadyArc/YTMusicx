#import "MXPickerPage.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"
#import "MXFitPage.h"
#import "MXFormSheet.h"
#import "MXListViews.h"
#import "MXPickLinePage.h"

BOOL MXIsKept(YTMUCards *cards, YTMUCard *card) {
    for (YTMUCard *c in card ? cards.kept : @[]) if ([c.key isEqualToString:card.key]) return YES;
    return NO;
}

YTMUCard *MXKeepCard(YTMUCards *cards, YTMUCard *was, YTMUCard *now) {
    if (!MXIsKept(cards, was)) return [cards keep:now];
    if (!now.start) return [cards change:was to:[now query] songs:now.count];
    [cards letGo:was]; // of certain songs: those come along
    return [cards keep:now];
}

@interface MXFlip : UISwitch
@property (nonatomic, copy) NSString *kind;
@end
@implementation MXFlip
@end

// What a line is, and at its end what's chosen there: an arrow to its page, or a switch.
static UIView *Line(YTMUPickLine *l, UIView *end, void (^tapped)(void)) {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(l.icon, 18, UIImageSymbolWeightRegular)];
    icon.tintColor = MXDream.text;
    icon.contentMode = UIViewContentModeCenter;
    [icon.widthAnchor constraintEqualToConstant:26].active = YES;
    UILabel *title = MXLabel(l.title, 16, UIFontWeightRegular, MXDream.text);
    [title setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh + 1 forAxis:UILayoutConstraintAxisHorizontal];
    NSMutableArray<UIView *> *words = [NSMutableArray arrayWithObject:title];
    BOOL large = UIContentSizeCategoryIsAccessibilityCategory([UIApplication sharedApplication].preferredContentSizeCategory);
    if (!l.onOff) {
        UILabel *value = MXLabel(l.value, 15.5, l.set ? UIFontWeightSemibold : UIFontWeightRegular, l.set ? MXDream.text : MXDream.secondaryText);
        value.textAlignment = large ? NSTextAlignmentNatural : NSTextAlignmentRight;
        value.numberOfLines = 3;
        [words addObject:value];
    }
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:words];
    text.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    text.spacing = large ? 2 : 14;
    for (NSNumber *axis in @[@(UILayoutConstraintAxisHorizontal), @(UILayoutConstraintAxisVertical)]) {
        [end setContentHuggingPriority:UILayoutPriorityRequired forAxis:axis.integerValue];
        [end setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:axis.integerValue];
    }
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text, end]];
    all.spacing = 12;
    all.alignment = UIStackViewAlignmentCenter;
    UIView *row = nil;
    if (tapped) {
        MXTap *tap = [MXTap new];
        [tap hold:all top:10 side:16 bottom:10];
        tap.accessibilityLabel = l.title;
        tap.accessibilityValue = l.value;
        tap.onTap = tapped;
        row = tap;
    } else {
        row = [UIView new];
        MXFill(all, row, 10, 16, 10);
        title.isAccessibilityElement = NO; // the switch says it
        end.accessibilityLabel = l.title;
    }
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return row;
}

static UIView *Box(NSArray<UIView *> *rows) {
    UIStackView *in = [UIStackView new];
    in.axis = UILayoutConstraintAxisVertical;
    for (UIView *r in rows) {
        if (r != rows.firstObject) {
            UIView *hair = [UIView new];
            hair.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
            [hair.heightAnchor constraintEqualToConstant:1].active = YES;
            [in addArrangedSubview:hair];
        }
        [in addArrangedSubview:r];
    }
    UIView *box = [UIView new];
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    box.layer.cornerRadius = 16;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.clipsToBounds = YES;
    MXFill(in, box, 0, 0, 0);
    return MXInset(box, 0, 16, 16);
}

@implementation MXPickerPage {
    MXPicking *_work;
    MXPickBar *_bar;
    MXTap *_play, *_count; // _count: under the card's name, “41 of your songs fit”
    UILabel *_fit;
    UIControl *_keep, *_make;
    __weak MXFitPage *_fits;
    BOOL _went;
}

- (instancetype)initWithCard:(YTMUCard *)card {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _work = [[MXPicking alloc] initWithCard:card];
        self.title = card ? @"Change it" : @"Pick and mix";
    }
    return self;
}

- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; }

- (void)viewDidLoad {
    [super viewDidLoad];
    __weak typeof(self) weakSelf = self;
    _play = MXPlayDisc(54, @"these now", ^{ [weakSelf play]; });
    _make = MXButton(_work.card ? @"Make it" : @"Create", MXNarrow() ? nil : @"sparkles", YES, 54, ^{ [weakSelf make]; });
    _keep = MXButton(@"Keep", nil, NO, 54, ^{ [weakSelf keep]; });
    _bar = [[MXPickBar alloc] initWithButtons:@[_keep, _play, _make]];
    _bar.onSongs = ^{ [weakSelf showSongs]; };
    _bar.onWay = ^(YTMUPickWay *w) { MXPickerPage *s = weakSelf; if (s) [s changed:[s->_work.picker take:w]]; };
    [_bar addTo:self scroll:self.scroll];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(deckChanged:) name:MXDeckDidChangeNotification object:nil];
    [self showButtons];
    if (_work.wentOn) [MXUndoToast show:@"This is how you left it earlier" in:self.view above:_bar undo:^{ [weakSelf startOver]; }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak typeof(self) weakSelf = self;
    _work.onCount = ^{ [weakSelf counted]; };
    [self counted];
    if (self.isMovingToParentViewController || self.navigationController.isBeingPresented) return;
    [self refresh]; // back from one of its lines
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.toSongs || _went) return;
    _went = YES;
    [self showSongs];
}

- (void)deckChanged:(NSNotification *)note {
    MXDeck *deck = [MXDeck shared];
    if (note.object != deck || deck.reading || (_work.fitting && _work.picker.facts)) { [self counted]; return; }
    [_work readAgain];
    [self refresh];
}

- (void)refresh {
    [self rebuild];
    [self showButtons];
    [self counted];
}

- (void)setTurning:(BOOL)turning {
    _turning = turning;
    MXTurn(_play, turning);
    _fits.turning = turning;
}

#pragma mark - What's there

- (void)fill {
    NSArray<NSArray<YTMUPickLine *> *> *lines = [_work.picker lines];
    NSMutableArray<NSString *> *there = [NSMutableArray array];
    BOOL mix = !_work.card;
    if (mix) [self fillQuestions:there]; else [self fillHead];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSMutableArray<UIView *> *rows = [NSMutableArray array];
        for (YTMUPickLine *l in lines[i]) if (![there containsObject:l.kind]) [rows addObject:[self rowOf:l]];
        if (!rows.count) continue;
        if (mix && i == 0) [self.stack addArrangedSubview:MXSectionHead(@"And more", nil, nil)];
        [self.stack addArrangedSubview:Box(rows)];
    }
    if (!mix) return;
    __weak typeof(self) weakSelf = self;
    MXRow *keep = [[MXRow alloc] initWithSymbol:@"pin" title:@"Keep as a card" note:@"On top of the start screen, with other songs each time"];
    keep.onTap = ^{ [weakSelf keep]; };
    [self.stack addArrangedSubview:Box(@[keep])];
}

- (void)fillHead {
    __weak typeof(self) weakSelf = self;
    YTMUCard *card = _work.card;
    UILabel *name = MXLabel(card.name, 21, UIFontWeightBold, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    _fit = MXLabel(card.note, 15, UIFontWeightRegular, MXDream.secondaryText);
    UIImageView *arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.right", 11, UIImageSymbolWeightSemibold)];
    arrow.tintColor = MXDream.secondaryText;
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [arrow setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *fits = [[UIStackView alloc] initWithArrangedSubviews:@[_fit, arrow]];
    fits.spacing = 6;
    fits.alignment = UIStackViewAlignmentCenter;
    _count = [MXTap new];
    [_count hold:fits top:4 side:0 bottom:8];
    _count.accessibilityHint = @"Shows them, to leave some out";
    _count.onTap = ^{ [weakSelf showSongs]; };
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[_count, [UIView new]]];
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, line]];
    texts.axis = UILayoutConstraintAxisVertical;
    MXGlassButton *more = [MXGlassButton circleWithSymbol:@"ellipsis" size:40];
    more.accessibilityLabel = [@"More for " stringByAppendingString:card.name];
    [more addTarget:self action:@selector(openMore) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[MXCardFace(card, 76), texts, more]];
    head.spacing = 14;
    head.alignment = UIStackViewAlignmentCenter;
    [self.stack addArrangedSubview:MXInset(head, 8, 16, 18)];
    [self showFit];
}

- (void)showFit {
    YTMUFitting *f = _work.fitting;
    if (f) _fit.text = [_work.picker titleFor:f];
    _fit.alpha = _work.counting && f ? 0.55 : 1;
    _count.accessibilityLabel = _fit.text;
}

// The five things most would say first, each with a few to tap and a way to all of them.
- (void)fillQuestions:(NSMutableArray<NSString *> *)there {
    __weak typeof(self) weakSelf = self;
    for (NSArray<NSString *> *a in @[@[@"music", @"What kind?"], @[@"feel", @"How should it feel?"], @[@"voice", @"How much singing?"], @[@"songs", @"Which songs?"], @[@"length", @"How long?"]]) {
        NSString *kind = a[0];
        YTMUPickGroup *few = [_work.picker few:kind];
        if (!few.picks.count) continue;
        [there addObject:kind];
        NSUInteger more = [_work.picker moreThanFew:kind];
        MXTap *all = MXSmallButton(more ? [NSString stringWithFormat:@"+ %lu", (unsigned long)more] : @"More", ^{ [weakSelf open:kind]; });
        all.accessibilityLabel = [NSString stringWithFormat:@"More for: %@", a[1]];
        UILabel *name = MXLabel(a[1], 18, UIFontWeightBold, MXDream.text);
        name.accessibilityTraits = UIAccessibilityTraitHeader;
        UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[name, all]];
        head.alignment = UIStackViewAlignmentCenter;
        head.spacing = 12;
        [self.stack addArrangedSubview:MXInset(head, there.count > 1 ? 20 : 8, 16, 10)];
        [self.stack addArrangedSubview:MXInset(MXPickChips(few.picks, ^(YTMUPick *p) { [weakSelf tapped:p]; }), 0, 16, 0)];
    }
    MXPickNumbers(_work, self.stack);
}

- (UIView *)rowOf:(YTMUPickLine *)l {
    if (l.onOff) {
        MXFlip *flip = [MXFlip new];
        flip.onTintColor = MXDream.control;
        flip.on = l.set;
        flip.kind = l.kind;
        [flip addTarget:self action:@selector(flipped:) forControlEvents:UIControlEventValueChanged];
        return Line(l, flip, nil);
    }
    __weak typeof(self) weakSelf = self;
    NSString *kind = l.kind;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.right", 13, UIImageSymbolWeightSemibold)];
    arrow.tintColor = MXDream.secondaryText;
    return Line(l, arrow, ^{ [weakSelf open:kind]; });
}

- (void)counted {
    [_bar show:_work];
    [self showFit];
    [self showMake];
}

// “Create with 4 songs” when that's all there are.
- (void)showMake {
    YTMUFitting *f = _work.fitting;
    BOOL few = f.most && !_work.counting && [_work.picker isShort:f];
    if (_work.counting && f) return;
    NSString *title = _work.card ? @"Make it" : few ? [NSString stringWithFormat:f.most == 1 ? @"Create with 1 song" : @"Create with %lu songs", (unsigned long)f.most] : @"Create";
    ((MXGradientButton *)_make).title = title;
}

- (void)showButtons {
    _keep.hidden = !_work.card; // on Pick and mix it's a line at the end
    _bar.quiet = _work.card != nil;
    YTMUCards *cards = [MXDeck shared].cards;
    BOOL kept = MXIsKept(cards, _work.card), changed = _work.picker.changed;
    NSString *name = kept && !changed ? @"Kept" : MXNarrow() ? @"Keep" : kept ? @"Save card" : @"Keep card";
    ((MXGlassButton *)_keep).title = name;
    _keep.accessibilityLabel = name;
    _keep.accessibilityHint = kept ? @"Keeps what you changed on the card" : @"As a card on top of those made for you";
    _keep.enabled = !kept || changed;
    _keep.alpha = _keep.enabled ? 1 : 0.5;
    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray array];
    for (UIBarButtonItem *b in self.navigationItem.rightBarButtonItems) if (b.customView) [items addObject:b]; // their picture
    if (_work.picker.canUndo) {
        UIBarButtonItem *undo = [[UIBarButtonItem alloc] initWithImage:MXSymbol(@"arrow.uturn.left", 17, UIImageSymbolWeightMedium) style:UIBarButtonItemStylePlain target:self action:@selector(undo)];
        undo.accessibilityLabel = @"Undo";
        undo.tintColor = MXDream.text;
        [items addObject:undo];
    }
    self.navigationItem.rightBarButtonItems = items;
}

#pragma mark - Changing it

- (void)open:(NSString *)kind {
    __weak typeof(self) weakSelf = self;
    MXPickLinePage *page = [[MXPickLinePage alloc] initWithPicking:_work kind:kind];
    page.onChange = ^{ if (weakSelf.onStop) weakSelf.onStop(); };
    page.onSongs = ^{ [weakSelf showSongs]; };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)showSongs {
    if (_fits && self.navigationController.topViewController == _fits) return;
    __weak typeof(self) weakSelf = self;
    MXFitPage *page = [[MXFitPage alloc] initWithPicking:_work];
    page.turning = self.turning;
    page.onPlay = ^{ [weakSelf play]; };
    page.onMake = ^{ [weakSelf make]; };
    page.onChange = ^{ if (weakSelf.onStop) weakSelf.onStop(); };
    _fits = page;
    [self.navigationController pushViewController:page animated:YES];
}

- (void)changed:(NSString *)said {
    [_work changed];
    if (self.onStop) self.onStop();
    [self shown:said];
}

- (void)shown:(NSString *)said {
    [self refresh];
    __weak typeof(self) weakSelf = self;
    if (said) [MXUndoToast show:said in:self.view above:_bar undo:^{ [weakSelf undo]; }]; else [MXUndoToast hideIn:self.view];
}

- (void)tapped:(YTMUPick *)pick {
    [self changed:[_work.picker tap:pick]];
    MXPickFocus(self.stack, pick);
}

- (void)flipped:(MXFlip *)flip {
    [MXDream select];
    NSString *said = [_work.picker flip:flip.kind], *kind = flip.kind;
    [_work changed];
    if (self.onStop) self.onStop();
    [self counted];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ // once it has moved over
        MXPickerPage *s = weakSelf;
        [s shown:said];
        if (UIAccessibilityIsVoiceOverRunning()) [s focus:kind in:s.stack];
    });
}

- (void)focus:(NSString *)kind in:(UIView *)view {
    if ([view isKindOfClass:[MXFlip class]] && [((MXFlip *)view).kind isEqualToString:kind]) { UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, view); return; }
    for (UIView *v in view.subviews) [self focus:kind in:v];
}

- (void)undo { [MXDream tap]; [_work.picker undo]; [self changed:nil]; }
- (void)startOver { [_work.picker asItWas]; [self changed:nil]; }

- (void)openMore {
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:_work.card.name text:nil];
    [sheet add:@"See the songs" note:@"And leave some out" symbol:@"music.note.list" then:^{ [weakSelf showSongs]; }];
    [sheet add:@"Rename" note:nil symbol:@"pencil" then:^{ [weakSelf rename]; }];
    if (_work.picker.changed) [sheet add:@"As it was" note:@"Without what you changed" symbol:@"arrow.counterclockwise" then:^{ [weakSelf startOver]; }];
    if (MXIsKept([MXDeck shared].cards, _work.card)) [sheet add:@"Don't keep on top" note:nil symbol:@"pin.slash" then:^{ [weakSelf letGo]; }];
    [sheet showFrom:self];
}

- (void)rename {
    YTMUCards *cards = [MXDeck shared].cards;
    YTMUCard *card = _work.card;
    __block YTMUCard *mine = nil;
    MXFormSheet *form = [[MXFormSheet alloc] initWithTitle:@"Rename" lines:@[@[@"", card.name, @"Name"]] help:@"A card with a name of yours stays on top."];
    form.save = ^NSString *(NSArray<NSString *> *texts) {
        NSString *name = [texts.firstObject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!name.length) return @"It needs a name.";
        mine = [cards rename:card to:name];
        return nil;
    };
    __weak typeof(self) weakSelf = self;
    form.saved = ^{ [weakSelf isNow:mine]; };
    [form showFrom:self];
}

// The card is another one now; what was changed and not saved yet stays changed.
- (void)isNow:(YTMUCard *)card {
    if (!card) return;
    YTMUVibeQuery *half = _work.picker.changed ? [_work.picker.query copy] : nil;
    [_work done];
    [_work is:card];
    if (half) [_work.picker goOnWith:half];
    [_work changed];
    [self refresh];
    if (self.onKept) self.onKept();
}

- (void)letGo {
    [[MXDeck shared].cards letGo:_work.card];
    [self showButtons];
    if (self.onKept) self.onKept();
    [MXToast show:@"Not kept any more" in:self.view];
}

#pragma mark - And then

- (void)play {
    if (self.turning) { if (self.onStop) self.onStop(); return; } // a second tap: never mind
    if (self.onPlay) self.onPlay([_work now]);
}

- (void)make {
    YTMUStart *start = [_work start];
    [_work done];
    if (self.onMake) self.onMake(start);
}

- (void)keep {
    YTMUCards *cards = [MXDeck shared].cards;
    BOOL kept = MXIsKept(cards, _work.card);
    [_work done];
    YTMUCard *card = MXKeepCard(cards, _work.card, [_work now]);
    [_work is:card];
    [_work changed];
    [MXDream success];
    self.title = @"Change it";
    [self refresh];
    if (self.onKept) self.onKept();
    [MXUndoToast show:[NSString stringWithFormat:kept ? @"“%@” is changed" : @"“%@” is on top of your cards now", card.name] in:self.view above:_bar undo:nil];
}

@end
