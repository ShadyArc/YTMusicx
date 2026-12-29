#import "MXPickLinePage.h"
#import "MXDreamUI.h"
#import "MXListViews.h"

static const NSUInteger kMostChips = 60; // of a group; the others by typing

#pragma mark - A chip with a number

@interface MXPickChip : MXTap
@property (nonatomic, strong) YTMUPick *pick;
@property (nonatomic, strong) UILabel *number;
@end
@implementation MXPickChip
- (void)count:(NSUInteger)songs {
    self.number.text = [NSString stringWithFormat:@"· %lu", (unsigned long)songs];
    [self.superview setNeedsLayout]; // four digits need a little more room
    self.accessibilityValue = songs == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)songs];
}
@end

static MXPickChip *Chip(YTMUPick *p, void (^tapped)(YTMUPick *)) {
    MXPickChip *chip = [MXPickChip new];
    chip.pick = p;
    UIColor *color = p.chosen ? MXDream.night : MXDream.text;
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[MXLabel(p.text, 14.5, UIFontWeightSemibold, color)]];
    in.spacing = 4;
    in.alignment = UIStackViewAlignmentCenter;
    if (p.counts) { // room for it from the start, so nothing moves when it comes
        chip.number = MXLabel(@" ", 14.5, UIFontWeightSemibold, color);
        chip.number.numberOfLines = 1;
        [chip.number.widthAnchor constraintGreaterThanOrEqualToConstant:32].active = YES;
        [in addArrangedSubview:chip.number];
    }
    chip.backgroundColor = p.chosen ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.13];
    chip.layer.cornerRadius = 8;
    [chip hold:in top:11 side:13 bottom:11];
    chip.accessibilityLabel = p.text;
    if (p.chosen) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
    chip.onTap = ^{ tapped(p); };
    return chip;
}

UIView *MXPickChips(NSArray<YTMUPick *> *picks, void (^tapped)(YTMUPick *)) {
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (YTMUPick *p in picks) [chips addObject:Chip(p, tapped)];
    return [[MXFlow alloc] initWithViews:chips];
}

static void Gather(UIView *in, NSMutableArray<MXPickChip *> *all) {
    if ([in isKindOfClass:[MXPickChip class]]) { [all addObject:(MXPickChip *)in]; return; }
    for (UIView *v in in.subviews) Gather(v, all);
}

void MXPickNumbers(MXPicking *work, UIView *in) {
    NSMutableArray<MXPickChip *> *all = [NSMutableArray array];
    Gather(in, all);
    NSMapTable<YTMUPick *, MXPickChip *> *of = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsWeakMemory];
    for (MXPickChip *c in all) [of setObject:c forKey:c.pick];
    [work numbersOf:[all valueForKey:@"pick"] each:^(YTMUPick *pick, NSUInteger songs) { [[of objectForKey:pick] count:songs]; }];
}

void MXPickFocus(UIView *in, YTMUPick *pick) {
    if (!pick || !UIAccessibilityIsVoiceOverRunning()) return;
    NSMutableArray<MXPickChip *> *all = [NSMutableArray array];
    Gather(in, all);
    for (MXPickChip *c in all) {
        if (![c.pick.kind isEqualToString:pick.kind] || ![c.pick.text isEqualToString:pick.text]) continue;
        UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, c);
        return;
    }
}

#pragma mark - The page

@interface MXPickLinePage () <UITextFieldDelegate>
@end

@implementation MXPickLinePage {
    MXPicking *_work;
    NSString *_kind;
    NSInteger _side;
    UITextField *_field;
    UILabel *_problem;
    UIStackView *_first, *_groups; // over the field, and under it
    BOOL _typing;
    MXPickBar *_bar;
}

- (instancetype)initWithPicking:(MXPicking *)work kind:(NSString *)kind {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _work = work;
        _kind = [kind copy];
        self.title = [work.picker line:kind].title;
    }
    return self;
}

- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; }

- (void)viewDidLoad {
    [super viewDidLoad];
    __weak typeof(self) weakSelf = self;
    _bar = [[MXPickBar alloc] initWithButtons:@[MXButton(@"Done", nil, YES, 54, ^{ [weakSelf.navigationController popViewControllerAnimated:YES]; })]];
    _bar.onSongs = ^{ if (weakSelf.onSongs) weakSelf.onSongs(); };
    _bar.onWay = ^(YTMUPickWay *w) { MXPickLinePage *s = weakSelf; if (s) [s changed:[s->_work.picker take:w] at:nil]; };
    [_bar addTo:self scroll:self.scroll];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak typeof(self) weakSelf = self;
    _work.onCount = ^{ [weakSelf counted]; };
    [self counted];
    [self showGroups]; // something may have been left out meanwhile
}

- (void)counted { [_bar show:_work]; }

- (NSArray<YTMUPickSide *> *)sides { return [_work.picker sidesOf:_kind]; }
- (YTMUPickSide *)side {
    NSArray<YTMUPickSide *> *sides = [self sides];
    return sides.count ? sides[(NSUInteger)MAX(0, MIN(_side, (NSInteger)sides.count - 1))] : nil;
}

- (void)fill {
    NSArray<YTMUPickSide *> *sides = [self sides];
    if (sides.count > 1) {
        MXSegments *which = [[MXSegments alloc] initWithItems:[sides valueForKey:@"name"] solid:YES];
        which.selectedIndex = _side;
        [which addTarget:self action:@selector(sidePicked:) forControlEvents:UIControlEventValueChanged];
        [self.stack addArrangedSubview:MXInset(which, 8, 16, 8)];
    }
    _first = [UIStackView new];
    _first.axis = UILayoutConstraintAxisVertical;
    [self.stack addArrangedSubview:_first];
    NSString *hint = [self side].hint;
    _field = nil;
    _typing = NO;
    if (hint) {
        _field = MXWordsField(hint);
        _field.delegate = self;
        _field.autocorrectionType = UITextAutocorrectionTypeNo;
        [_field addTarget:self action:@selector(typing) forControlEvents:UIControlEventEditingChanged];
        [self.stack addArrangedSubview:MXInset(_field, 10, 16, 4)];
    }
    _problem = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    _problem.hidden = YES;
    UIStackView *box = [[UIStackView alloc] initWithArrangedSubviews:@[_problem]];
    box.axis = UILayoutConstraintAxisVertical;
    [self.stack addArrangedSubview:MXInset(box, 0, 20, 0)];
    _groups = [UIStackView new];
    _groups.axis = UILayoutConstraintAxisVertical;
    [self.stack addArrangedSubview:_groups];
    [self showGroups];
}

- (void)sidePicked:(MXSegments *)which {
    _side = which.selectedIndex;
    [self rebuild];
}

// Theirs, the field, and all the others under it. While they type only what goes with it, all under the field.
- (void)showGroups {
    if (!_groups) return;
    for (UIStackView *s in @[_first, _groups]) for (UIView *v in [s.arrangedSubviews copy]) [v removeFromSuperview];
    NSString *typed = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<YTMUPickGroup *> *groups = [self side].groups;
    BOOL two = _field && !_typing && [groups.lastObject.title isEqualToString:@"Everything else"];
    __weak typeof(self) weakSelf = self;
    for (YTMUPickGroup *g in groups) {
        UIStackView *in = two && g != groups.lastObject ? _first : _groups;
        NSMutableArray<YTMUPick *> *picks = [NSMutableArray array];
        NSUInteger left = 0;
        for (YTMUPick *p in g.picks) {
            if (typed.length && [p.text rangeOfString:typed options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) continue;
            if (picks.count < kMostChips || p.chosen) [picks addObject:p]; else left++;
        }
        if (!picks.count) continue;
        if (g.title) [(two && in == _groups ? _first : in) addArrangedSubview:MXSectionHead(g.title, nil, nil)];
        [in addArrangedSubview:MXInset(MXPickChips(picks, ^(YTMUPick *p) { [weakSelf tapped:p]; }), g.title && !(two && in == _groups) ? 4 : 12, 16, 4)];
        if (left) [in addArrangedSubview:MXInset(MXLabel([NSString stringWithFormat:@"%lu more. Type a name to find one.", (unsigned long)left], 14, UIFontWeightRegular, MXDream.secondaryText), 8, 20, 0)];
    }
    if (typed.length && !_groups.arrangedSubviews.count)
        [_groups addArrangedSubview:MXInset(MXLabel([NSString stringWithFormat:@"Tap Done on the keyboard to use “%@”.", typed], 14.5, UIFontWeightRegular, MXDream.secondaryText), 12, 20, 0)];
    MXPickNumbers(_work, self.stack);
}

- (void)textFieldDidBeginEditing:(UITextField *)field {
    if (_typing) return;
    _typing = YES;
    [self showGroups];
    [self.view layoutIfNeeded];
    [self.scroll setContentOffset:CGPointMake(0, -self.scroll.adjustedContentInset.top) animated:NO];
}

- (void)textFieldDidEndEditing:(UITextField *)field {
    if (field.text.length) return; // what goes with it stays there to tap
    _typing = NO;
    [self showGroups];
}

- (void)tapped:(YTMUPick *)pick {
    NSString *said = [_work.picker tap:pick];
    _field.text = nil;
    if (!_field.isFirstResponder) _typing = NO;
    [self changed:said at:pick];
}

- (void)changed:(NSString *)said at:(YTMUPick *)pick {
    _problem.hidden = YES;
    [_work changed];
    if (self.onChange) self.onChange();
    [self showGroups];
    [self counted];
    MXPickFocus(self.stack, pick);
    __weak typeof(self) weakSelf = self;
    if (said) [MXUndoToast show:said in:self.view above:_bar undo:^{ [weakSelf undo]; }]; else [MXUndoToast hideIn:self.view];
}

- (void)undo {
    [_work.picker undo];
    [self changed:nil at:nil];
}

#pragma mark - Typed

- (void)typing {
    _problem.hidden = YES;
    [self showGroups];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSString *text = [field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length) { [field resignFirstResponder]; return NO; }
    // One of those there, by its name; else in their words.
    YTMUPickSide *side = [self side];
    for (YTMUPickGroup *g in side.groups) for (YTMUPick *p in g.picks) {
        if ([p.text compare:text options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] != NSOrderedSame) continue;
        field.text = nil;
        if (p.chosen) [self showGroups]; else { [MXDream select]; [self tapped:p]; }
        return NO;
    }
    NSString *said = nil;
    if (![_work.picker type:text in:side said:&said]) {
        [MXDream warning];
        _problem.text = said ?: [NSString stringWithFormat:@"“%@” doesn't say anything here. Try it in other words.", text];
        _problem.hidden = NO;
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _problem.text);
        return NO;
    }
    [MXDream select];
    field.text = nil;
    [self changed:said at:nil];
    return NO;
}

@end
