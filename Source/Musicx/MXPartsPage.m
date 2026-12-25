#import "MXStartPages.h"
#import "MXDreamUI.h"
#import "MXChips.h"
#import "MXFormSheet.h"
#import "MXListViews.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUChips.h"
#import "../AIPlaylist/YTMURules.h"
#import "../AIPlaylist/YTMUUsual.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

// "Build in parts": what each part is like, in words, how long it is, and the order they come in.

// A small button in a card.
static MXTap *Small(NSString *symbol, NSString *says, void (^tapped)(void)) {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 15, UIImageSymbolWeightSemibold)];
    icon.tintColor = MXDream.text;
    icon.contentMode = UIViewContentModeCenter;
    MXTap *b = [MXTap new];
    [b hold:icon top:0 side:0 bottom:0];
    [b.widthAnchor constraintEqualToConstant:38].active = YES;
    [b.heightAnchor constraintEqualToConstant:44].active = YES;
    b.accessibilityLabel = says;
    b.onTap = tapped;
    return b;
}

@implementation MXPartsPage {
    YTMUPartsMix *_mix;
    NSUInteger _reading;               // bumped with every change
    NSArray<NSNumber *> *_energies;    // of the parts as they are; nil while they're read
    UILabel *_long, *_count;
    MXFlowLine *_line;
    UIStackView *_cards;
    CGFloat _from; // where the finger took a card
}

- (NSString *)title { return @"Build in parts"; }

- (void)viewDidLoad {
    _mix = YTMUPartsMix.ready.firstObject;
    [super viewDidLoad];
    [self readEnergies];
}

- (void)fill {
    _long = MXLabel(nil, 16, UIFontWeightSemibold, MXDream.text);
    _count = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    _count.textAlignment = NSTextAlignmentRight;
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[_long, _count]];
    _line = [MXFlowLine new];
    _line.isAccessibilityElement = NO;
    UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:@[top, _line]];
    card.axis = UILayoutConstraintAxisVertical;
    card.spacing = 8;
    [self.stack addArrangedSubview:MXInset(MXCard(card), 4, 0, 12)];
    _cards = [UIStackView new];
    _cards.axis = UILayoutConstraintAxisVertical;
    _cards.spacing = 8;
    for (NSUInteger i = 0; i < _mix.parts.count; i++) [_cards addArrangedSubview:[self cardFor:_mix.parts[i]]];
    [self.stack addArrangedSubview:_cards];
    [self showLine];

    __weak typeof(self) weakSelf = self;
    if (_mix.parts.count < YTMUPartsMix.most) {
        MXRow *add = [[MXRow alloc] initWithSymbol:@"plus" title:@"Add a part" note:nil];
        add.onTap = ^{ [weakSelf edit:NSNotFound]; };
        [self.stack addArrangedSubview:MXInset(add, 6, 0, 0)];
    }
    [self.stack addArrangedSubview:MXSectionHead(@"Ready to use", nil, nil)];
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (YTMUPartsMix *m in YTMUPartsMix.ready) {
        BOOL on = [m.name isEqualToString:_mix.name];
        MXTap *chip = MXChip(m.name, nil, on, ^{ [weakSelf use:m]; });
        if (on) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
        [chips addObject:chip];
    }
    [self.stack addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:chips], 2, 16, 16)];
}

- (void)use:(YTMUPartsMix *)mix {
    __weak typeof(self) weakSelf = self;
    void (^take)(void) = ^{
        MXPartsPage *me = weakSelf;
        if (!me) return;
        me->_mix = mix;
        [me changed];
    };
    if (_mix.name) take();
    else MXAsk(self, @"Replace your parts?", [NSString stringWithFormat:@"The parts of “%@” take their place.", mix.name], @"Replace", take);
}

#pragma mark - The line on top

- (void)changed {
    _energies = nil;
    [self rebuild];
    [self readEnergies];
}

- (void)readEnergies {
    NSUInteger mine = ++_reading;
    YTMUPartsMix *mix = [_mix copy]; // as it is now
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMURules *rules = [YTMURules shared];
        NSArray *energies = [mix energies:^YTMUVibeQuery *(NSString *words) {
            return [YTMUVibeInterpreter localInterpret:[rules meant:words] ?: words sources:YTMULibrarySourceBoth];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXPartsPage *me = weakSelf;
            if (!me || me->_reading != mine) return;
            me->_energies = energies;
            [me showLine];
        });
    });
}

// A dot for about each song.
- (void)showLine {
    _long.text = [YTMUChips lengthOf:_mix.minutes];
    _count.text = [NSString stringWithFormat:@"%lu parts", (unsigned long)_mix.parts.count];
    if (_energies.count != _mix.parts.count) return;
    NSMutableArray<NSNumber *> *levels = [NSMutableArray array];
    for (NSUInteger i = 0; i < _energies.count; i++) for (NSInteger n = MAX(1, lround(_mix.parts[i].minutes / 3.5)); n > 0; n--) [levels addObject:_energies[i]];
    [_line showLevels:levels];
}

#pragma mark - Parts

- (UIView *)cardFor:(YTMUMixPart *)part {
    UILabel *name = MXLabel(part.name.length ? part.name : @"Part", 16, UIFontWeightSemibold, MXDream.text), *words = MXLabel(part.words, 14, UIFontWeightRegular, MXDream.secondaryText);
    name.numberOfLines = 1;
    words.numberOfLines = 2;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, words]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    MXTap *edit = [MXTap new];
    [edit hold:texts top:10 side:0 bottom:10];
    edit.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name.text, part.words ?: @""];
    edit.accessibilityHint = @"Double tap to change it";
    [edit setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *minutes = MXLabel([NSString stringWithFormat:@"%ld min", (long)part.minutes], 14.5, UIFontWeightSemibold, MXDream.text);
    minutes.numberOfLines = 1;
    minutes.textAlignment = NSTextAlignmentCenter;
    minutes.adjustsFontSizeToFitWidth = YES;
    [minutes.widthAnchor constraintEqualToConstant:52].active = YES;
    UIImageView *grip = [[UIImageView alloc] initWithImage:MXSymbol(@"line.horizontal.3", 16, UIImageSymbolWeightMedium)];
    grip.tintColor = MXDream.secondaryText;
    grip.contentMode = UIViewContentModeCenter;
    grip.userInteractionEnabled = YES;
    [grip.widthAnchor constraintEqualToConstant:36].active = YES;
    [grip.heightAnchor constraintEqualToConstant:44].active = YES;
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
    drag.minimumPressDuration = 0; // at once: the page doesn't scroll instead
    [grip addGestureRecognizer:drag];

    UIView *card = [UIView new];
    __weak typeof(self) weakSelf = self;
    __weak UIView *weakCard = card;
    edit.onTap = ^{ [weakSelf edit:[weakSelf placeOf:weakCard]]; };
    MXTap *less = Small(@"minus", @"Shorter", ^{ [weakSelf longer:-5 card:weakCard label:minutes]; }), *more = Small(@"plus", @"Longer", ^{ [weakSelf longer:5 card:weakCard label:minutes]; });
    grip.isAccessibilityElement = YES;
    grip.accessibilityLabel = [@"Move " stringByAppendingString:name.text];
    grip.accessibilityCustomActions = @[
        [[UIAccessibilityCustomAction alloc] initWithName:@"Move up" target:self selector:@selector(moveUp:)],
        [[UIAccessibilityCustomAction alloc] initWithName:@"Move down" target:self selector:@selector(moveDown:)],
    ];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[edit, less, minutes, more, grip]];
    line.alignment = UIStackViewAlignmentCenter;
    card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    MXFill(line, card, 2, 14, 2);
    return MXInset(card, 0, 16, 0);
}

// `view`: a card, or something in it.
- (NSUInteger)placeOf:(UIView *)view {
    for (NSUInteger i = 0; i < _cards.arrangedSubviews.count; i++) if (view && [view isDescendantOfView:_cards.arrangedSubviews[i]]) return i;
    return NSNotFound;
}

- (void)longer:(NSInteger)minutes card:(UIView *)card label:(UILabel *)label {
    NSUInteger i = [self placeOf:card];
    if (i == NSNotFound) return;
    [_mix longer:minutes at:i];
    label.text = [NSString stringWithFormat:@"%ld min", (long)_mix.parts[i].minutes];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, label.text);
    [self showLine];
}

- (void)move:(NSUInteger)from to:(NSUInteger)to {
    [_mix move:from to:to];
    NSMutableArray *energies = [_energies mutableCopy];
    if (from < energies.count && to < energies.count) {
        NSNumber *e = energies[from];
        [energies removeObjectAtIndex:from];
        [energies insertObject:e atIndex:to];
    }
    _energies = energies;
    UIView *card = _cards.arrangedSubviews[from];
    [_cards insertArrangedSubview:card atIndex:to];
    [self showLine];
}

- (BOOL)moveUp:(UIAccessibilityCustomAction *)action { return [self step:-1]; }
- (BOOL)moveDown:(UIAccessibilityCustomAction *)action { return [self step:1]; }

// The card the reader is on.
- (BOOL)step:(NSInteger)by {
    id at = UIAccessibilityFocusedElement(UIAccessibilityNotificationVoiceOverIdentifier);
    NSUInteger from = [at isKindOfClass:[UIView class]] ? [self placeOf:at] : NSNotFound;
    if (from == NSNotFound || (NSInteger)from + by < 0 || from + by >= _mix.parts.count) return NO;
    [self move:from to:from + by];
    return YES;
}

- (void)dragged:(UILongPressGestureRecognizer *)drag {
    NSUInteger i = [self placeOf:drag.view];
    if (i == NSNotFound) return;
    UIView *box = _cards.arrangedSubviews[i];
    CGFloat y = [drag locationInView:_cards].y;
    if (drag.state == UIGestureRecognizerStateBegan) {
        [MXDream select];
        _from = y - box.center.y;
        [UIView animateWithDuration:0.15 animations:^{ box.alpha = 0.85; box.transform = CGAffineTransformMakeScale(1.03, 1.03); }];
        [_cards bringSubviewToFront:box];
        return;
    }
    if (drag.state == UIGestureRecognizerStateChanged) {
        CGFloat middle = y - _from;
        for (NSUInteger n = 0; n < _cards.arrangedSubviews.count; n++) {
            UIView *other = _cards.arrangedSubviews[n];
            if (n == i || !(n < i ? middle < other.center.y : middle > other.center.y)) continue;
            [MXDream select];
            [self move:i to:n];
            [UIView animateWithDuration:0.2 animations:^{ [self->_cards layoutIfNeeded]; }];
            break;
        }
        // Its own place in the stack moves under it: from there to the finger.
        box.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, middle - box.center.y), 1.03, 1.03);
        return;
    }
    if (drag.state == UIGestureRecognizerStatePossible) return;
    [UIView animateWithDuration:0.2 animations:^{ box.alpha = 1; box.transform = CGAffineTransformIdentity; }];
}

// NSNotFound: a new one.
- (void)edit:(NSUInteger)i {
    BOOL new = i == NSNotFound;
    if (!new && i >= _mix.parts.count) return;
    YTMUMixPart *was = new ? [YTMUMixPart name:[NSString stringWithFormat:@"Part %lu", (unsigned long)_mix.parts.count + 1] words:@"" minutes:15] : _mix.parts[i];
    MXFormSheet *sheet = [[MXFormSheet alloc] initWithTitle:new ? @"A new part" : @"Change this part"
        lines:@[@[@"Name", was.name ?: @"", @"Warm-up"], @[@"What it's like", was.words ?: @"", @"slow and warm, tamil, no drums"]]
        help:@"Say it the way you'd ask for a playlist: a mood, a language, an artist, a speed."];
    __block YTMUMixPart *now = nil;
    sheet.save = ^NSString *(NSArray<NSString *> *texts) {
        // The same words were fine; others have to mean something.
        if (![texts[1] isEqualToString:was.words]) {
            YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:[[YTMURules shared] meant:texts[1]] ?: texts[1] sources:YTMULibrarySourceBoth];
            if (![YTMUChips in:q usual:[YTMUUsual shared].songs].count && !q.vibeText.length) return @"I didn't get that. Try a mood, a language, an artist or a speed.";
        }
        now = [YTMUMixPart name:texts[0] words:texts[1] minutes:was.minutes];
        return nil;
    };
    __weak typeof(self) weakSelf = self;
    sheet.saved = ^{ [weakSelf put:now at:i]; };
    if (!new && _mix.parts.count > 2) {
        __weak MXFormSheet *weakSheet = sheet;
        MXRow *gone = [[MXRow alloc] initWithSymbol:@"trash" title:@"Remove this part" note:nil];
        [gone makeRed];
        gone.onTap = ^{ [weakSheet closeThen:^{ [weakSelf takeOut:i]; }]; };
        [sheet addView:gone];
    }
    [sheet showFrom:self];
}

- (void)put:(YTMUMixPart *)part at:(NSUInteger)i {
    if (!part) return;
    if (i == NSNotFound) [_mix add:part]; else [_mix put:part at:i];
    [self changed];
}

- (void)takeOut:(NSUInteger)i {
    [_mix remove:i];
    [self changed];
}

- (void)make {
    YTMUPartsMix *mix = _mix;
    [MXStudioViewController make:[YTMUStart made:mix.name reads:^YTMUVibeQuery *(NSUInteger sources, BOOL *usedAI) {
        NSObject *lock = [NSObject new];
        __block BOOL any = NO;
        YTMUVibeQuery *q = [mix reading:^YTMUVibeQuery *(NSString *words) {
            BOOL ai = NO;
            YTMUVibeQuery *part = MXReadWords(words, sources, &ai);
            @synchronized (lock) { any = any || ai; }
            return part;
        }];
        if (usedAI) *usedAI = any;
        return q;
    }] from:self];
}

@end
