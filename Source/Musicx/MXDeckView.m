#import "MXDeckView.h"
#import "MXDreamUI.h"

static const NSUInteger kFirstKinds = 6;

#pragma mark - Colours

@interface MXSlope : UIView
@end
@implementation MXSlope
+ (Class)layerClass { return [CAGradientLayer class]; }
@end

static UIView *Slope(NSArray<UIColor *> *colors, NSArray<NSNumber *> *at, CGPoint from, CGPoint to) {
    MXSlope *v = [MXSlope new];
    CAGradientLayer *l = (CAGradientLayer *)v.layer;
    l.colors = @[(id)colors[0].CGColor, (id)colors[1].CGColor];
    l.locations = at;
    l.startPoint = from;
    l.endPoint = to;
    v.userInteractionEnabled = NO;
    return v;
}

// Two neighbouring colours, darker to the bottom, where the words are: white reads on every one of them.
static UIView *Paint(double hue, double radius) {
    UIView *v = [UIView new];
    v.userInteractionEnabled = NO;
    v.clipsToBounds = YES;
    v.layer.cornerRadius = radius;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    hue = hue - floor(hue);
    double next = fmod(hue + 0.11, 1);
    MXFill(Slope(@[[UIColor colorWithHue:hue saturation:0.76 brightness:0.62 alpha:1], [UIColor colorWithHue:next saturation:0.62 brightness:0.72 alpha:1]],
                 @[@0, @1], CGPointMake(0, 0), CGPointMake(1, 1)), v, 0, 0, 0);
    MXFill(Slope(@[[UIColor colorWithWhite:0 alpha:0], [UIColor colorWithWhite:0 alpha:0.58]], @[@0.05, @0.65], CGPointMake(0.5, 0), CGPointMake(0.5, 1)), v, 0, 0, 0);
    return v;
}

static UIImageView *Icon(NSString *name, CGFloat size) {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(name, size, UIImageSymbolWeightMedium) ?: MXSymbol(@"music.note", size, UIImageSymbolWeightMedium)];
    icon.tintColor = [UIColor whiteColor];
    icon.contentMode = UIViewContentModeCenter;
    icon.isAccessibilityElement = NO;
    return icon;
}

UIView *MXCardFace(YTMUCard *card, CGFloat side) {
    UIView *v = Paint(card.hue, 12);
    UIImageView *icon = Icon(card.icon, side * 0.3);
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:icon];
    [NSLayoutConstraint activateConstraints:@[
        [v.widthAnchor constraintEqualToConstant:side], [v.heightAnchor constraintEqualToConstant:side],
        [icon.centerXAnchor constraintEqualToAnchor:v.centerXAnchor], [icon.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
    ]];
    return v;
}

#pragma mark - ▶

static const NSInteger kSpinner = 0x4D585350;

// Easier to hit than it looks.
@interface MXDisc : MXTap
@end
@implementation MXDisc
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat more = MAX(0, (46 - self.bounds.size.width) / 2);
    return CGRectContainsPoint(CGRectInset(self.bounds, -more, -more), point);
}
@end

MXTap *MXPlayDisc(CGFloat side, NSString *what, void (^tapped)(void)) {
    MXDisc *disc = [MXDisc new];
    disc.backgroundColor = [UIColor whiteColor];
    disc.layer.cornerRadius = side / 2;
    UIImageView *play = [[UIImageView alloc] initWithImage:MXSymbol(@"play.fill", side * 0.4, UIImageSymbolWeightSemibold)];
    play.tintColor = MXDream.night;
    play.contentMode = UIViewContentModeCenter;
    play.transform = CGAffineTransformMakeTranslation(side * 0.035, 0); // a triangle looks off its middle
    [disc hold:play top:0 side:0 bottom:0];
    UIActivityIndicatorView *turns = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    turns.color = MXDream.night;
    turns.tag = kSpinner;
    turns.userInteractionEnabled = NO;
    turns.translatesAutoresizingMaskIntoConstraints = NO;
    [disc addSubview:turns];
    [NSLayoutConstraint activateConstraints:@[
        [disc.widthAnchor constraintEqualToConstant:side], [disc.heightAnchor constraintEqualToConstant:side],
        [turns.centerXAnchor constraintEqualToAnchor:disc.centerXAnchor], [turns.centerYAnchor constraintEqualToAnchor:disc.centerYAnchor],
    ]];
    disc.accessibilityLabel = what.length ? [@"Play " stringByAppendingString:what] : @"Play";
    disc.onTap = tapped;
    return disc;
}

void MXTurn(MXTap *disc, BOOL on) {
    UIActivityIndicatorView *turns = [disc viewWithTag:kSpinner];
    if (!turns || turns.isAnimating == on) return;
    if (on) [turns startAnimating]; else [turns stopAnimating];
    for (UIView *v in disc.subviews) if (v != turns) v.hidden = on;
}

#pragma mark - A card

@interface MXCardTap : MXTap
@property (nonatomic, strong) YTMUCard *card;
@property (nonatomic, strong) MXTap *disc;
@property (nonatomic, copy) void (^onMore)(void);
@end

@implementation MXCardTap

- (void)listen {
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.minimumPressDuration = 0.4;
    [self addGestureRecognizer:hold];
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan || !self.onMore) return;
    [MXDream tap];
    self.onMore();
}

- (void)readOut { // one button, with the rest as its actions
    self.accessibilityLabel = self.card.note.length ? [NSString stringWithFormat:@"%@, %@", self.card.name, self.card.note] : self.card.name;
    self.accessibilityHint = @"Makes the playlist";
    self.accessibilityCustomActions = @[
        [[UIAccessibilityCustomAction alloc] initWithName:@"Play now" target:self selector:@selector(playIt)],
        [[UIAccessibilityCustomAction alloc] initWithName:@"Change it, keep it, or hide it" target:self selector:@selector(moreIt)],
    ];
}
- (BOOL)playIt { if (self.disc.onTap) self.disc.onTap(); return YES; }
- (BOOL)moreIt { if (self.onMore) self.onMore(); return YES; }

@end

typedef void (^MXWithCard)(YTMUCard *card);

static MXCardTap *Tile(YTMUCard *card, CGFloat wide, CGFloat high, MXWithCard play, MXWithCard open, MXWithCard more) {
    MXCardTap *tile = [MXCardTap new];
    tile.card = card;
    UIView *paint = Paint(card.hue, 14);
    MXFill(paint, tile, 0, 0, 0);
    UIImageView *icon = Icon(card.icon, 20);
    UILabel *name = MXLabel(card.name, 16.5, UIFontWeightBold, [UIColor whiteColor]), *note = MXLabel(card.note, 13, UIFontWeightMedium, [UIColor colorWithWhite:1 alpha:0.86]);
    name.numberOfLines = note.numberOfLines = 2;
    note.hidden = !card.note.length;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, note]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    texts.userInteractionEnabled = NO;
    MXDisc *dots = [MXDisc new];
    UIImageView *three = Icon(@"ellipsis", 17);
    [dots hold:three top:0 side:0 bottom:0];
    dots.isAccessibilityElement = NO; // in the card's actions
    dots.onTap = ^{ more(card); };
    tile.disc = MXPlayDisc(36, card.name, ^{ play(card); });
    tile.onTap = ^{ open(card); };
    tile.onMore = ^{ more(card); };
    for (UIView *v in @[icon, texts, dots, tile.disc]) { v.translatesAutoresizingMaskIntoConstraints = NO; [tile addSubview:v]; }
    NSLayoutConstraint *snug = [tile.heightAnchor constraintEqualToConstant:high];
    snug.priority = UILayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        snug, [tile.heightAnchor constraintGreaterThanOrEqualToConstant:high],
        [icon.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:12],
        [icon.centerYAnchor constraintEqualToAnchor:tile.disc.centerYAnchor],
        [icon.widthAnchor constraintGreaterThanOrEqualToConstant:22],
        [tile.disc.topAnchor constraintEqualToAnchor:tile.topAnchor constant:9],
        [tile.disc.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-9],
        [dots.trailingAnchor constraintEqualToAnchor:tile.disc.leadingAnchor constant:-4],
        [dots.centerYAnchor constraintEqualToAnchor:tile.disc.centerYAnchor],
        [dots.widthAnchor constraintEqualToConstant:36], [dots.heightAnchor constraintEqualToConstant:36],
        [texts.topAnchor constraintGreaterThanOrEqualToAnchor:tile.disc.bottomAnchor constant:5],
        [texts.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:12],
        [texts.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-10],
        [texts.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor constant:-12],
    ]];
    if (wide > 0) [tile.widthAnchor constraintEqualToConstant:wide].active = YES;
    [name setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [note setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [tile listen];
    [tile readOut];
    return tile;
}

// A kind, or something they're doing: a smaller one, as high as a finger.
static MXCardTap *Chip(YTMUCard *card, BOOL counted, MXWithCard play, MXWithCard open, MXWithCard more) {
    MXCardTap *chip = [MXCardTap new];
    chip.card = card;
    chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.13];
    chip.layer.cornerRadius = 22;
    chip.disc = MXPlayDisc(30, card.name, ^{ play(card); });
    UILabel *name = MXLabel(counted && card.count ? [NSString stringWithFormat:@"%@ · %lu", card.name, (unsigned long)card.count] : card.name, 14.5, UIFontWeightSemibold, MXDream.text);
    name.numberOfLines = 1;
    for (UIView *v in @[chip.disc, name]) { v.translatesAutoresizingMaskIntoConstraints = NO; [chip addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [chip.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        [chip.disc.leadingAnchor constraintEqualToAnchor:chip.leadingAnchor constant:7],
        [chip.disc.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [name.leadingAnchor constraintEqualToAnchor:chip.disc.trailingAnchor constant:9],
        [name.trailingAnchor constraintEqualToAnchor:chip.trailingAnchor constant:-16],
        [name.topAnchor constraintEqualToAnchor:chip.topAnchor constant:8],
        [name.bottomAnchor constraintEqualToAnchor:chip.bottomAnchor constant:-8],
    ]];
    chip.onTap = ^{ open(card); };
    chip.onMore = ^{ more(card); };
    [chip listen];
    [chip readOut];
    return chip;
}

#pragma mark - Rows

static UIStackView *Pile(NSArray<UIView *> *views, CGFloat gap) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = gap;
    return s;
}

// Two and two; one left over goes all the way across.
static UIView *Pairs(NSArray<UIView *> *tiles) {
    NSMutableArray<UIView *> *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < tiles.count; i += 2) {
        if (i + 1 == tiles.count) { [lines addObject:tiles[i]]; break; }
        UIStackView *two = [[UIStackView alloc] initWithArrangedSubviews:@[tiles[i], tiles[i + 1]]];
        two.distribution = UIStackViewDistributionFillEqually;
        two.spacing = 10;
        [lines addObject:two];
    }
    return Pile(lines, 10);
}

static UIView *Sideways(NSArray<UIView *> *tiles) {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:tiles];
    row.spacing = 10;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    MXScrollView *shelf = [MXScrollView new];
    shelf.showsHorizontalScrollIndicator = NO;
    shelf.clipsToBounds = NO; // goes on to the edges of the screen
    [shelf addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.bottomAnchor],
        [row.leadingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.trailingAnchor],
        [row.heightAnchor constraintEqualToAnchor:shelf.frameLayoutGuide.heightAnchor],
    ]];
    return shelf;
}

static UIView *Head(NSString *title, NSString *button, void (^tapped)(void)) {
    UILabel *name = MXLabel(title, 18, UIFontWeightBold, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:button ? @[name, MXSmallButton(button, tapped)] : @[name]];
    head.alignment = UIStackViewAlignmentCenter;
    head.spacing = 12;
    return head;
}

static void TurnIn(UIView *view, NSString *key) {
    if ([view isKindOfClass:[MXCardTap class]]) { MXCardTap *t = (MXCardTap *)view; MXTurn(t.disc, key && [t.card.key isEqualToString:key]); return; }
    for (UIView *v in view.subviews) TurnIn(v, key);
}

@implementation MXDeckView {
    UIStackView *_rows, *_said;
    BOOL _waiting;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.axis = UILayoutConstraintAxisVertical;
        self.spacing = 14;
        _rows = Pile(@[], 28);
        _said = Pile(@[], 10);
        _said.hidden = YES;
        _empty = YES;
        [self addArrangedSubview:_rows];
        [self addArrangedSubview:_said];
    }
    return self;
}

- (void)setTurning:(NSString *)turning {
    _turning = [turning copy];
    TurnIn(_rows, turning);
}

- (void)clear {
    for (UIView *v in [_rows.arrangedSubviews copy]) [v removeFromSuperview];
}

- (void)show:(NSArray<YTMUCardRow *> *)rows {
    BOOL first = _waiting && self.window && ![MXDream reduceMotion];
    _waiting = NO;
    [self clear];
    __weak typeof(self) weakSelf = self;
    MXWithCard play = ^(YTMUCard *c) { if (weakSelf.onPlay) weakSelf.onPlay(c); }, open = ^(YTMUCard *c) { if (weakSelf.onOpen) weakSelf.onOpen(c); },
               more = ^(YTMUCard *c) { if (weakSelf.onMore) weakSelf.onMore(c); };
    for (YTMUCardRow *r in rows) {
        if (!r.cards.count) continue;
        BOOL kinds = [r.key isEqualToString:@"kinds"], chips = kinds || [r.key isEqualToString:@"doing"], you = [r.key isEqualToString:@"you"];
        NSMutableArray<UIView *> *in = [NSMutableArray array];
        NSArray<YTMUCard *> *cards = kinds && r.cards.count > kFirstKinds + 1 ? [r.cards subarrayWithRange:NSMakeRange(0, kFirstKinds)] : r.cards;
        for (YTMUCard *c in cards) [in addObject:chips ? Chip(c, kinds, play, open, more) : Tile(c, you ? 0 : 156, you ? 112 : 148, play, open, more)];
        NSString *button = you ? @"New ones" : cards.count < r.cards.count ? [NSString stringWithFormat:@"See all %lu", (unsigned long)r.cards.count] : nil;
        UIView *head = Head(r.name, button, ^{ if (you) { if (weakSelf.onNew) weakSelf.onNew(); } else if (weakSelf.onAll) weakSelf.onAll(r); });
        [_rows addArrangedSubview:Pile(@[head, chips ? [[MXFlow alloc] initWithViews:in] : you ? Pairs(in) : Sideways(in)], 12)];
    }
    _empty = !_rows.arrangedSubviews.count;
    _rows.hidden = _empty;
    self.turning = _turning;
    if (!first) return;
    _rows.alpha = 0;
    [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_rows.alpha = 1; } completion:nil];
}

- (void)wait:(NSString *)text {
    if (!_waiting) {
        [self clear];
        NSMutableArray<UIView *> *tiles = [NSMutableArray array];
        for (NSUInteger i = 0; i < 4; i++) {
            UIView *v = [UIView new];
            v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
            v.layer.cornerRadius = 14;
            v.layer.cornerCurve = kCACornerCurveContinuous;
            [v.heightAnchor constraintEqualToConstant:112].active = YES;
            [tiles addObject:v];
        }
        UIView *pairs = Pairs(tiles);
        pairs.isAccessibilityElement = NO;
        [_rows addArrangedSubview:Pile(@[Head(@"Made for you", nil, nil), pairs], 12)];
        _rows.hidden = NO;
        _rows.alpha = 1;
        if (![MXDream reduceMotion]) {
            CABasicAnimation *breathe = [CABasicAnimation animationWithKeyPath:@"opacity"];
            breathe.fromValue = @1; breathe.toValue = @0.45;
            breathe.duration = 1.1; breathe.autoreverses = YES; breathe.repeatCount = HUGE_VALF;
            [pairs.layer addAnimation:breathe forKey:@"breathe"];
        }
    }
    _waiting = _empty = YES;
    [self say:text button:nil];
}

- (void)say:(NSString *)text button:(NSString *)button {
    for (UIView *v in [_said.arrangedSubviews copy]) [v removeFromSuperview];
    if (_said.hidden != !text.length) _said.hidden = !text.length;
    if (!text.length) return;
    [_said addArrangedSubview:MXInset(MXLabel(text, 14.5, UIFontWeightRegular, MXDream.secondaryText), 0, 4, 0)];
    if (!button) return;
    __weak typeof(self) weakSelf = self;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[MXSmallButton(button, ^{ if (weakSelf.onAgain) weakSelf.onAgain(); }), [UIView new]]];
    [_said addArrangedSubview:MXInset(line, 0, 4, 0)];
}

@end

@implementation MXCardsPage {
    YTMUCardRow *_row;
}

- (instancetype)initWithRow:(YTMUCardRow *)row {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _row = row;
        self.title = row.name;
    }
    return self;
}

- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; }

- (void)fill {
    __weak typeof(self) weakSelf = self;
    MXWithCard play = ^(YTMUCard *c) { if (weakSelf.onPlay) weakSelf.onPlay(c); }, open = ^(YTMUCard *c) { if (weakSelf.onOpen) weakSelf.onOpen(c); },
               more = ^(YTMUCard *c) { if (weakSelf.onMore) weakSelf.onMore(c); };
    NSMutableArray<UIView *> *tiles = [NSMutableArray array];
    for (YTMUCard *c in _row.cards) [tiles addObject:Tile(c, 0, 112, play, open, more)];
    [self.stack addArrangedSubview:MXInset(Pairs(tiles), 10, 16, 0)];
    TurnIn(self.stack, _turning);
}

- (void)show:(YTMUCardRow *)row {
    _row = row;
    [self rebuild];
}

- (NSString *)key { return _row.key; }

- (void)setTurning:(NSString *)turning {
    _turning = [turning copy];
    if (self.isViewLoaded) TurnIn(self.stack, turning);
}

@end
