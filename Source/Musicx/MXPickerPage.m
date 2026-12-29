#import "MXPickerPage.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"
#import "MXFitPage.h"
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

@implementation MXPickerPage {
    MXPicking *_work;
    MXPickBar *_bar;
    MXTap *_play;
    UIControl *_keep;
    UIStackView *_ways;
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
    _keep = MXButton(@"Keep", nil, NO, 54, ^{ [weakSelf keep]; });
    _bar = [[MXPickBar alloc] initWithButtons:@[_keep, _play, MXButton(_work.card ? @"Make it" : @"Create", @"sparkles", YES, 54, ^{ [weakSelf make]; })]];
    _bar.onSongs = ^{ [weakSelf showSongs:YES]; };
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
    [self showSongs:YES];
}

- (void)deckChanged:(NSNotification *)note {
    MXDeck *deck = [MXDeck shared];
    if (note.object != deck || deck.reading || (_work.fitting && _work.picker.facts)) { [_bar show:_work]; return; }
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

- (UIView *)box:(NSArray<UIView *> *)rows {
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:rows];
    in.axis = UILayoutConstraintAxisVertical;
    UIView *box = [UIView new];
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    box.layer.cornerRadius = 16;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.clipsToBounds = YES;
    MXFill(in, box, 4, 0, 4);
    return MXInset(box, 0, 16, 12);
}

- (void)fill {
    _ways = [UIStackView new];
    _ways.axis = UILayoutConstraintAxisVertical;
    NSArray<NSArray<YTMUPickLine *> *> *lines = [_work.picker lines];
    NSMutableArray<NSString *> *there = [NSMutableArray array];
    if (_work.card) {
        [self fillHead];
        [self.stack addArrangedSubview:_ways];
    } else [self fillQuestions:there];
    BOOL mix = !_work.card;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSMutableArray<UIView *> *rows = [NSMutableArray array];
        for (YTMUPickLine *l in lines[i]) if (![there containsObject:l.kind]) [rows addObject:[self rowOf:l]];
        if (!rows.count) continue;
        if (mix && i == 0) [self.stack addArrangedSubview:MXSectionHead(@"And more", nil, nil)];
        else if (i == 1 && !mix) [self.stack addArrangedSubview:MXSectionHead(@"Finer", nil, nil)];
        [self.stack addArrangedSubview:[self box:rows]];
    }
    [self showWays];
}

- (void)fillHead {
    __weak typeof(self) weakSelf = self;
    YTMUCard *card = _work.card;
    UILabel *name = MXLabel(card.name, 21, UIFontWeightBold, MXDream.text), *note = MXLabel(_work.picker.says ?: card.note, 14.5, UIFontWeightRegular, MXDream.secondaryText);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, note]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 3;
    if (_work.picker.changed) {
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[MXSmallButton(@"As it was", ^{ [weakSelf startOver]; }), [UIView new]]];
        [texts addArrangedSubview:line];
        [texts setCustomSpacing:9 afterView:note];
    }
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[MXCardFace(card, 72), texts]];
    head.spacing = 15;
    head.alignment = UIStackViewAlignmentCenter;
    [self.stack addArrangedSubview:MXInset(head, 8, 16, 18)];
}

// The five things most would say first, each with a few to tap and a way to all of them.
- (void)fillQuestions:(NSMutableArray<NSString *> *)there {
    __weak typeof(self) weakSelf = self;
    for (NSArray<NSString *> *a in @[@[@"music", @"What kind?"], @[@"feel", @"How should it feel?"], @[@"voice", @"How much singing?"], @[@"songs", @"New songs too?"], @[@"length", @"How long?"]]) {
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
        [self.stack addArrangedSubview:MXInset(head, there.count > 1 ? 22 : 8, 16, 10)];
        [self.stack addArrangedSubview:MXInset(MXPickChips(_work, few.picks, nil, ^(YTMUPick *p) { [weakSelf tapped:p]; }), 0, 16, 0)];
        if (there.count == 1) [self.stack addArrangedSubview:_ways];
    }
    MXPickNumbers(_work, self.stack);
}

- (UIView *)rowOf:(YTMUPickLine *)l {
    __weak typeof(self) weakSelf = self;
    NSString *kind = l.kind;
    MXRow *row = [[MXRow alloc] initWithSymbol:l.icon title:l.title note:l.onOff ? nil : l.value];
    if (l.onOff) {
        MXFlip *flip = [MXFlip new];
        flip.onTintColor = MXDream.control;
        flip.on = l.set;
        flip.kind = kind;
        [flip addTarget:self action:@selector(flipped:) forControlEvents:UIControlEventValueChanged];
        row.end = flip;
        return row;
    }
    row.noteLabel.textColor = l.set ? MXDream.text : MXDream.secondaryText;
    [row showArrow];
    row.onTap = ^{ [weakSelf open:kind]; };
    return row;
}

- (void)counted {
    [_bar show:_work];
    [self showWays];
}

// What would bring more, when there are too few.
- (void)showWays {
    for (UIView *v in [_ways.arrangedSubviews copy]) [v removeFromSuperview];
    if (!_work.ways.count || _work.counting) return;
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *rows = [NSMutableArray array];
    [rows addObject:MXInset(MXLabel(_work.fitting.sure.count ? @"That's not many. You could:" : @"Nothing fits. You could:", 15, UIFontWeightSemibold, MXDream.text), 10, 16, 4)];
    for (YTMUPickWay *w in _work.ways) {
        MXRow *row = [[MXRow alloc] initWithPicture:nil title:w.text note:nil];
        UILabel *brings = MXLabel(w.brings, 14.5, UIFontWeightSemibold, MXDream.secondaryText);
        brings.numberOfLines = 1;
        row.end = brings;
        row.accessibilityLabel = w.brings.length ? [NSString stringWithFormat:@"%@, %@", w.text, w.brings] : w.text;
        row.onTap = ^{ [weakSelf take:w]; };
        [rows addObject:row];
    }
    [_ways addArrangedSubview:MXInset([self box:rows], _work.card ? 0 : 16, 0, 0)];
}

- (void)showButtons {
    YTMUCards *cards = [MXDeck shared].cards;
    BOOL kept = MXIsKept(cards, _work.card), changed = _work.picker.changed;
    NSString *name = kept && !changed ? @"Kept" : @"Keep";
    if ([_keep isKindOfClass:[MXGlassButton class]]) ((MXGlassButton *)_keep).title = name;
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
    page.onSongs = ^{ [weakSelf showSongs:YES]; };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)showSongs:(BOOL)animated {
    if (self.navigationController.topViewController == _fits) return;
    __weak typeof(self) weakSelf = self;
    MXFitPage *page = [[MXFitPage alloc] initWithPicking:_work];
    page.turning = self.turning;
    page.onPlay = ^{ [weakSelf play]; };
    page.onMake = ^{ [weakSelf make]; };
    page.onChange = ^{ if (weakSelf.onStop) weakSelf.onStop(); };
    _fits = page;
    [self.navigationController pushViewController:page animated:animated];
}

- (void)changed:(NSString *)said {
    [_work changed];
    if (self.onStop) self.onStop();
    [self refresh];
    __weak typeof(self) weakSelf = self;
    if (said) [MXUndoToast show:said in:self.view above:_bar undo:^{ [weakSelf undo]; }]; else [MXUndoToast hideIn:self.view];
}

- (void)tapped:(YTMUPick *)pick { [self changed:[_work.picker tap:pick]]; }
- (void)flipped:(MXFlip *)flip { [MXDream select]; [self changed:[_work.picker flip:flip.kind]]; }
- (void)take:(YTMUPickWay *)way { [self changed:[_work.picker take:way]]; }
- (void)undo { [MXDream tap]; [_work.picker undo]; [self changed:nil]; }
- (void)startOver { [_work.picker asItWas]; [self changed:nil]; }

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
