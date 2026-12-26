#import "MXPage.h"
#import <objc/runtime.h>
#import "MXAskPage.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAccountPage.h"

static UIColor *White(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

void MXStyleBar(UIViewController *page) {
    UINavigationBarAppearance *top = [UINavigationBarAppearance new];
    [top configureWithTransparentBackground];
    NSDictionary *title = @{NSForegroundColorAttributeName: MXDream.text, NSFontAttributeName: [MXDream fixedRounded:17 weight:UIFontWeightSemibold]};
    BOOL titled = [page isKindOfClass:[MXPage class]] && ((MXPage *)page).titled;
    top.titleTextAttributes = titled ? title : @{NSForegroundColorAttributeName: [UIColor clearColor]};
    UINavigationBarAppearance *scrolled = [UINavigationBarAppearance new];
    [scrolled configureWithOpaqueBackground];
    scrolled.backgroundColor = MXDream.washTop;
    scrolled.shadowColor = [UIColor clearColor];
    scrolled.titleTextAttributes = title;
    page.navigationItem.standardAppearance = scrolled;
    page.navigationItem.scrollEdgeAppearance = top;
    page.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    page.navigationController.navigationBar.tintColor = MXDream.text;
    page.view.tintColor = MXDream.accent;
    // Which list the bar follows; iOS looks for it by itself only right under the page (iOS 15+).
    SEL follow = NSSelectorFromString(@"setContentScrollView:forEdge:");
    if (![page respondsToSelector:follow]) return;
    for (UIView *v in page.view.subviews) {
        if (![v isKindOfClass:[UIScrollView class]]) continue;
        ((void (*)(id, SEL, UIView *, NSUInteger))[page methodForSelector:follow])(page, follow, v, NSDirectionalRectEdgeTop);
        break;
    }
}

UILabel *MXLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = [MXDream rounded:size weight:weight];
    l.adjustsFontForContentSizeCategory = YES;
    l.textColor = color;
    l.numberOfLines = 0;
    return l;
}

UIImage *MXSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight) {
    return name.length ? [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]] : nil;
}

static void Fill(UIView *view, UIView *in, CGFloat top, CGFloat side, CGFloat bottom) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [in addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:in.topAnchor constant:top],
        [view.bottomAnchor constraintEqualToAnchor:in.bottomAnchor constant:-bottom],
        [view.leadingAnchor constraintEqualToAnchor:in.leadingAnchor constant:side],
        [view.trailingAnchor constraintEqualToAnchor:in.trailingAnchor constant:-side],
    ]];
}

void MXFill(UIView *view, UIView *in, CGFloat top, CGFloat side, CGFloat bottom) { Fill(view, in, top, side, bottom); }

UIView *MXInset(UIView *view, CGFloat top, CGFloat side, CGFloat bottom) {
    UIView *box = [UIView new];
    Fill(view, box, top, side, bottom);
    return box;
}

UIView *MXCard(UIView *content) {
    UIView *card = [UIView new];
    card.backgroundColor = White(0.09);
    card.layer.cornerRadius = 16;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    Fill(content, card, 14, 16, 14);
    return MXInset(card, 0, 16, 0);
}

CGFloat MXHeightOf(UIView *view, CGFloat width) {
    return ceil([view systemLayoutSizeFittingSize:CGSizeMake(MAX(width, 280), UILayoutFittingCompressedSize.height)
                    withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
}

static UIStackView *Stack(NSArray<UIView *> *views, BOOL down, CGFloat spacing) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = down ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    s.alignment = down ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
    s.spacing = spacing;
    return s;
}

UITextField *MXSearchField(NSString *hint) {
    UITextField *field = [UITextField new];
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:hint attributes:@{NSForegroundColorAttributeName: White(0.5)}];
    field.font = [MXDream fixedRounded:16 weight:UIFontWeightRegular];
    field.textColor = MXDream.text;
    field.tintColor = MXDream.accent;
    field.backgroundColor = White(0.1);
    field.layer.cornerRadius = 10;
    field.keyboardAppearance = UIKeyboardAppearanceDark;
    field.returnKeyType = UIReturnKeyDone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    UIImageView *glass = [[UIImageView alloc] initWithImage:MXSymbol(@"magnifyingglass", 16, UIImageSymbolWeightMedium)];
    glass.tintColor = MXDream.secondaryText;
    glass.contentMode = UIViewContentModeCenter;
    glass.frame = CGRectMake(0, 0, 40, 44);
    UIView *left = [[UIView alloc] initWithFrame:glass.frame]; // its size stays as it is in iOS 13
    [left addSubview:glass];
    [left.widthAnchor constraintEqualToConstant:40].active = YES;
    field.leftView = left;
    field.leftViewMode = UITextFieldViewModeAlways;
    [field.heightAnchor constraintEqualToConstant:44].active = YES;
    return field;
}

UITextField *MXWordsField(NSString *hint) {
    UITextField *field = MXSearchField(hint);
    UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 15, 44)];
    [left.widthAnchor constraintEqualToConstant:15].active = YES;
    field.leftView = left;
    field.autocorrectionType = UITextAutocorrectionTypeDefault;
    return field;
}

static void Tight(UIView *view) {
    [view setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
}

MXTap *MXSmallButton(NSString *title, void (^tapped)(void)) {
    MXTap *more = [MXTap new];
    UILabel *words = MXLabel(title, 13, UIFontWeightSemibold, MXDream.text);
    words.numberOfLines = 1;
    Tight(words);
    [more hold:words top:8 side:13 bottom:8];
    more.layer.cornerRadius = 16;
    more.layer.borderWidth = 1;
    more.layer.borderColor = White(0.22).CGColor;
    more.accessibilityLabel = title;
    more.onTap = tapped;
    Tight(more);
    return more;
}

UIView *MXSectionHead(NSString *title, NSString *button, void (^tapped)(void)) {
    UILabel *name = MXLabel(title, 18, UIFontWeightBold, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    if (!button.length) return MXInset(name, 26, 16, 8);
    return MXInset(Stack(@[name, MXSmallButton(button, tapped)], NO, 12), 22, 16, 6);
}

#pragma mark - Scrolling

static BOOL LetsGo(UIView *view) { return ![view isKindOfClass:[UISwitch class]] && ![view isKindOfClass:[UITextField class]]; }

@implementation MXScrollView
- (BOOL)touchesShouldCancelInContentView:(UIView *)view { return LetsGo(view); }
@end
@implementation MXTableView
- (BOOL)touchesShouldCancelInContentView:(UIView *)view { return LetsGo(view); }
@end

@implementation MXPage

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    Fill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    _scroll = [MXScrollView new];
    _scroll.alwaysBounceVertical = YES;
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    Fill(_scroll, self.view, 0, 0, 0);
    _stack = Stack(@[], YES, 0);
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:_stack];
    UILayoutGuide *content = _scroll.contentLayoutGuide;
    NSLayoutConstraint *wide = [_stack.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-32],
        [content.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor],
        [_stack.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [_stack.widthAnchor constraintLessThanOrEqualToConstant:640], // on an iPad a page doesn't stretch
        wide,
    ]];
    if (self.asks) [MXAskBar addTo:self];
    MXStyleBar(self);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(colourChanged) name:MXThemeDidChangeNotification object:nil];
    [self fill];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)colourChanged {
    MXStyleBar(self);
    [self rebuild];
}

- (void)fill {}
- (BOOL)titled { return NO; }
- (BOOL)asks { return YES; }

- (void)rebuild {
    if (!self.isViewLoaded) return;
    CGPoint at = _scroll.contentOffset;
    for (UIView *v in [_stack.arrangedSubviews copy]) [v removeFromSuperview];
    [self fill];
    [self.view layoutIfNeeded];
    CGFloat last = _scroll.contentSize.height + _scroll.adjustedContentInset.bottom - _scroll.bounds.size.height;
    _scroll.contentOffset = CGPointMake(0, MAX(-_scroll.adjustedContentInset.top, MIN(at.y, last)));
}

@end

#pragma mark - Tapping

@implementation MXTap

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)tapped {
    if (!self.onTap) return;
    [MXDream tap];
    self.onTap();
}

- (void)hold:(UIView *)content top:(CGFloat)top side:(CGFloat)side bottom:(CGFloat)bottom {
    content.userInteractionEnabled = NO;
    Fill(content, self, top, side, bottom);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:highlighted ? 0.05 : 0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ self.alpha = highlighted ? 0.55 : 1; } completion:nil];
}

@end

@implementation MXAccountButton {
    UIImageView *_photo;
}

- (instancetype)initWithSide:(CGFloat)side {
    if ((self = [super initWithFrame:CGRectMake(0, 0, side, side)])) {
        self.accessibilityLabel = @"Your Musicx";
        self.layer.cornerRadius = side / 2;
        self.clipsToBounds = YES;
        _photo = [UIImageView new];
        _photo.tintColor = MXDream.text;
        [self hold:_photo top:0 side:0 bottom:0];
        [self.widthAnchor constraintEqualToConstant:side].active = YES;
        [self.heightAnchor constraintEqualToConstant:side].active = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(show) name:MXThemeDidChangeNotification object:nil];
        [self show];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)show {
    UIImage *photo = [MXDream accountPhoto];
    _photo.image = photo ?: MXSymbol(@"person.fill", 17, UIImageSymbolWeightMedium);
    _photo.contentMode = photo ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    self.backgroundColor = photo ? nil : MXDream.control;
}

@end

#pragma mark - Rows

@interface MXRow ()
- (void)showChosen:(BOOL)on;
@end

@implementation MXRow {
    UIView *_picture;
    UIStackView *_texts, *_line;
}

- (instancetype)initWithPicture:(UIView *)picture title:(NSString *)title note:(NSString *)note {
    if ((self = [super initWithFrame:CGRectZero])) {
        _picture = picture;
        _titleLabel = MXLabel(title, 16, UIFontWeightMedium, MXDream.text);
        _titleLabel.numberOfLines = 2;
        _noteLabel = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _noteLabel.numberOfLines = 3;
        _texts = Stack(@[_titleLabel, _noteLabel], YES, 1);
        _texts.isAccessibilityElement = YES; // read as one, also when something else in the row can be tapped
        _texts.accessibilityTraits = UIAccessibilityTraitButton;
        _line = Stack(picture ? @[picture, _texts] : @[_texts], NO, 13);
        _line.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_line];
        [_texts setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
        self.isAccessibilityElement = NO;
        for (UIView *v in picture ? @[picture, _texts] : @[_texts]) v.userInteractionEnabled = NO;
        NSLayoutConstraint *snug = [self.heightAnchor constraintEqualToConstant:0]; // no higher than it needs to be
        snug.priority = UILayoutPriorityFittingSizeLevel;
        [NSLayoutConstraint activateConstraints:@[
            snug,
            [_line.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:7],
            [_line.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-7],
            [_line.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_line.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
            [_line.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:note.length || picture ? 62 : 52],
        ]];
        [self setNote:note];
    }
    return self;
}

- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title note:(NSString *)note {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 19, UIImageSymbolWeightRegular)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = White(0.78);
    [icon.widthAnchor constraintEqualToConstant:32].active = YES;
    [icon.heightAnchor constraintEqualToConstant:36].active = YES;
    return [self initWithPicture:icon title:title note:note];
}

- (void)setNote:(NSString *)note {
    _noteLabel.text = note;
    _noteLabel.hidden = !note.length;
    _texts.accessibilityLabel = note.length ? [NSString stringWithFormat:@"%@, %@", _titleLabel.text, note] : _titleLabel.text;
}

// Touches go through the line to the row, but for what's at its end.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == _line ? self : hit;
}

- (void)setEnd:(UIView *)end {
    [_end removeFromSuperview];
    _end = end;
    if (!end) return;
    Tight(end);
    [_line addArrangedSubview:end];
    BOOL sw = [end isKindOfClass:[UISwitch class]];
    if (sw) { end.accessibilityLabel = _titleLabel.text; end.accessibilityHint = _noteLabel.text; }
    _texts.isAccessibilityElement = !sw;
}

- (void)showArrow {
    UIImageView *arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.right", 13, UIImageSymbolWeightSemibold)];
    arrow.tintColor = MXDream.tertiaryText;
    arrow.userInteractionEnabled = NO;
    self.end = arrow;
}

- (void)makeRed {
    _titleLabel.textColor = [UIColor systemRedColor];
    _picture.tintColor = [UIColor systemRedColor];
}

- (void)showChosen:(BOOL)on {
    if (on) _texts.accessibilityTraits |= UIAccessibilityTraitSelected;
    _picture.tintColor = on ? MXDream.text : MXDream.tertiaryText;
}

- (void)setHighlighted:(BOOL)highlighted { [super setHighlighted:highlighted && self.onTap]; }

@end

MXRow *MXRadio(NSString *title, NSString *note, BOOL on, void (^tapped)(void)) {
    MXRow *row = [[MXRow alloc] initWithSymbol:on ? @"largecircle.fill.circle" : @"circle" title:title note:note];
    [row showChosen:on];
    row.onTap = tapped;
    return row;
}

MXTap *MXDots(NSString *what, void (^tapped)(void)) {
    MXTap *dots = [MXTap new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(@"ellipsis", 16, UIImageSymbolWeightBold)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = MXDream.text;
    icon.transform = CGAffineTransformMakeRotation(M_PI_2); // upright, like YouTube Music's
    [dots hold:icon top:0 side:0 bottom:0];
    [dots.widthAnchor constraintEqualToConstant:40].active = YES;
    [dots.heightAnchor constraintEqualToConstant:44].active = YES;
    dots.accessibilityLabel = [@"More for " stringByAppendingString:what ?: @""];
    dots.onTap = tapped;
    return dots;
}

@interface MXTapped : NSObject
@property (nonatomic, copy) void (^block)(void);
@end
@implementation MXTapped
- (void)go { if (self.block) self.block(); }
@end

UIControl *MXButton(NSString *title, NSString *symbol, BOOL main, CGFloat height, void (^tapped)(void)) {
    UIControl *b = main ? [[MXGradientButton alloc] initWithTitle:title symbol:symbol height:height] : [[MXGlassButton alloc] initWithTitle:title symbol:symbol height:height];
    MXTapped *t = [MXTapped new];
    t.block = tapped;
    objc_setAssociatedObject(b, @selector(go), t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [b addTarget:t action:@selector(go) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

UISwitch *MXSwitch(BOOL on, id target, SEL action) {
    UISwitch *sw = [UISwitch new];
    sw.onTintColor = MXDream.control;
    sw.on = on;
    [sw addTarget:target action:action forControlEvents:UIControlEventValueChanged];
    return sw;
}

#pragma mark - A few choices

@implementation MXSegments {
    NSArray<UIButton *> *_buttons;
    BOOL _solid;
}

- (instancetype)initWithItems:(NSArray<NSString *> *)items solid:(BOOL)solid {
    if ((self = [super initWithFrame:CGRectZero])) {
        _solid = solid;
        _selectedIndex = -1;
        self.backgroundColor = White(0.08);
        self.layer.cornerRadius = 10;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        NSMutableArray *buttons = [NSMutableArray array];
        for (NSString *item in items) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.tag = (NSInteger)buttons.count;
            [b setTitle:item forState:UIControlStateNormal];
            b.titleLabel.font = [MXDream fixedRounded:items.count > 3 || !solid ? 14 : 13 weight:UIFontWeightSemibold];
            b.titleLabel.adjustsFontSizeToFitWidth = YES;
            b.titleLabel.minimumScaleFactor = 0.8;
            b.layer.cornerRadius = 8;
            b.layer.cornerCurve = kCACornerCurveContinuous;
            [b addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
            [buttons addObject:b];
        }
        _buttons = buttons;
        UIStackView *row = Stack(buttons, NO, 0);
        row.alignment = UIStackViewAlignmentFill;
        row.distribution = UIStackViewDistributionFillEqually;
        Fill(row, self, 3, 3, 3);
        [self.heightAnchor constraintEqualToConstant:solid && items.count <= 3 ? 42 : 40].active = YES;
        [self style];
    }
    return self;
}

- (void)style {
    for (UIButton *b in _buttons) {
        BOOL on = b.tag == _selectedIndex;
        b.backgroundColor = !on ? nil : _solid ? [UIColor whiteColor] : White(0.19);
        [b setTitleColor:!on ? White(0.72) : _solid ? MXDream.night : MXDream.text forState:UIControlStateNormal];
        b.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _selectedIndex = selectedIndex;
    [self style];
}

- (void)picked:(UIButton *)b {
    if (b.tag == _selectedIndex) return;
    [MXDream select];
    self.selectedIndex = b.tag;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end

#pragma mark - Bars

@interface MXBar : MXTap
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *name;
@property (nonatomic) CGFloat part; // of the tallest
@property (nonatomic) BOOL grown;
@end
@implementation MXBar
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    CGFloat wide = MIN(22, MAX(3, s.width - 3)), room = s.height - 24, high = self.grown ? MAX(3, room * self.part) : 3;
    self.bar.frame = CGRectMake((s.width - wide) / 2, room - high, wide, high);
    self.bar.layer.cornerRadius = MIN(4, MIN(high, wide) / 2);
    self.name.frame = CGRectMake(s.width / 2 - 30, s.height - 17, 60, 17);
}
@end

@implementation MXBars {
    NSArray<MXBar *> *_columns;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self.heightAnchor constraintEqualToConstant:122].active = YES;
    return self;
}

- (void)show:(NSArray<YTMUListenBar *> *)bars picked:(NSUInteger)picked growing:(BOOL)growing {
    for (MXBar *c in _columns) [c removeFromSuperview];
    double most = 0;
    for (YTMUListenBar *b in bars) most = MAX(most, b.seconds);
    NSMutableArray<MXBar *> *columns = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < bars.count; i++) {
        MXBar *c = [MXBar new];
        c.part = most > 0 ? bars[i].seconds / most : 0;
        c.bar = [UIView new];
        c.bar.userInteractionEnabled = NO;
        c.bar.backgroundColor = MXDream.accent;
        c.bar.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner; // standing on the ground
        c.name = [UILabel new];
        c.name.text = bars[i].label;
        c.name.textAlignment = NSTextAlignmentCenter;
        [c addSubview:c.bar];
        [c addSubview:c.name];
        c.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", bars[i].name, [YTMUListening timeOf:bars[i].seconds]];
        c.onTap = ^{ [weakSelf pick:i]; };
        [self addSubview:c];
        [columns addObject:c];
    }
    _columns = columns;
    [self mark:picked];
    [self setNeedsLayout];
    if (!growing || [MXDream reduceMotion]) { for (MXBar *c in columns) c.grown = YES; return; }
    [self layoutIfNeeded];
    for (MXBar *c in columns) { [c layoutIfNeeded]; c.grown = YES; [c setNeedsLayout]; }
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{ for (MXBar *c in columns) [c layoutIfNeeded]; } completion:nil];
}

- (void)pick:(NSUInteger)index {
    [self mark:index];
    if (self.onPick) self.onPick(index);
}

- (void)mark:(NSUInteger)picked {
    for (NSUInteger i = 0; i < _columns.count; i++) {
        BOOL on = i == picked;
        _columns[i].bar.alpha = on ? 1 : 0.55;
        _columns[i].name.textColor = on ? MXDream.text : White(0.62);
        _columns[i].name.font = [MXDream fixedRounded:13 weight:on ? UIFontWeightSemibold : UIFontWeightRegular];
        _columns[i].accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    NSUInteger n = _columns.count;
    if (!n) return;
    CGFloat wide = self.bounds.size.width / n;
    // With many months only as many names as there's room for, the last one always.
    NSUInteger every = MAX(1, (NSUInteger)ceil(34 / MAX(1, wide)));
    for (NSUInteger i = 0; i < n; i++) {
        _columns[i].frame = CGRectMake(wide * i, 0, wide, self.bounds.size.height);
        _columns[i].name.hidden = (n - 1 - i) % every != 0;
    }
}

@end

#pragma mark - Shares

@implementation MXShares {
    NSArray<UIView *> *_parts;
    NSArray<NSNumber *> *_values;
}

+ (UIColor *)colorAt:(NSUInteger)index {
    static const CGFloat steps[] = {1, 0.62, 0.38, 0.2};
    return [MXDream.accent colorWithAlphaComponent:steps[MIN(index, 3)]];
}

- (instancetype)initWithValues:(NSArray<NSNumber *> *)values {
    if ((self = [super initWithFrame:CGRectZero])) {
        _values = [values copy];
        NSMutableArray *parts = [NSMutableArray array];
        for (NSUInteger i = 0; i < values.count; i++) {
            UIView *part = [UIView new];
            part.backgroundColor = [MXShares colorAt:i];
            [self addSubview:part];
            [parts addObject:part];
        }
        _parts = parts;
        self.layer.cornerRadius = 5;
        self.clipsToBounds = YES;
        self.isAccessibilityElement = NO; // the lines under it say the same
        [self.heightAnchor constraintEqualToConstant:16].active = YES;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    double sum = 0;
    NSUInteger some = 0;
    for (NSNumber *v in _values) if (v.doubleValue > 0) { sum += v.doubleValue; some++; }
    CGFloat room = self.bounds.size.width - 2 * (some ? some - 1 : 0) - 3 * some, x = 0; // each at least 3 wide, 2 between
    for (NSUInteger i = 0; i < _parts.count; i++) {
        double v = _values[i].doubleValue;
        _parts[i].hidden = v <= 0;
        if (v <= 0) continue;
        CGFloat wide = 3 + MAX(0, room) * v / sum;
        _parts[i].frame = CGRectMake(x, 0, wide, self.bounds.size.height);
        x += wide + 2;
    }
}

@end

#pragma mark - Tiles

@implementation MXTile

- (instancetype)initWithSymbol:(NSString *)symbol color:(UIColor *)color name:(NSString *)name note:(NSString *)note {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 18, UIImageSymbolWeightSemibold)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = [UIColor whiteColor];
    icon.backgroundColor = color;
    icon.layer.cornerRadius = 6;
    icon.clipsToBounds = YES;
    [icon.widthAnchor constraintEqualToConstant:44].active = YES;
    [icon.heightAnchor constraintEqualToConstant:44].active = YES;
    return [self initWithPicture:icon name:name note:note];
}

- (instancetype)initWithPicture:(UIView *)picture name:(NSString *)name note:(NSString *)note {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = White(0.08);
        self.layer.cornerRadius = 10;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        UILabel *n = MXLabel(name, 14.5, UIFontWeightSemibold, MXDream.text), *t = MXLabel(note, 13, UIFontWeightRegular, MXDream.secondaryText);
        n.numberOfLines = t.numberOfLines = 1;
        for (UILabel *l in @[n, t]) { l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.8; }
        [self hold:Stack(@[picture, Stack(@[n, t], YES, 1)], NO, 11) top:9 side:9 bottom:9];
        self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name, note];
        self.accessibilityHint = @"Makes a playlist";
    }
    return self;
}

@end

#pragma mark - Chips

@implementation MXFlow {
    NSLayoutConstraint *_high;
}

- (instancetype)initWithViews:(NSArray<UIView *> *)views {
    if ((self = [super initWithFrame:CGRectZero])) {
        for (UIView *v in views) [self addSubview:v];
        _high = [self.heightAnchor constraintEqualToConstant:0];
        _high.active = YES;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, x = 0, y = 0, high = 0;
    if (width <= 0) return;
    for (UIView *v in self.subviews) {
        CGSize s = [v systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
        s.width = MIN(ceil(s.width), width);
        if (x > 0 && x + s.width > width) { x = 0; y += high + 8; high = 0; }
        v.frame = CGRectMake(x, y, s.width, ceil(s.height));
        x += s.width + 8;
        high = MAX(high, ceil(s.height));
    }
    if (fabs(_high.constant - (y + high)) > 0.5) _high.constant = y + high;
}

@end

#pragma mark - Sheets

@implementation MXSheet {
    UIView *_shade, *_panel;
    UIStackView *_stack;
    BOOL _open;
}

- (instancetype)initWithTitle:(NSString *)title text:(NSString *)text {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _stack = Stack(@[], YES, 0);
        if (title.length) {
            UILabel *l = MXLabel(title, 18, UIFontWeightBold, MXDream.text);
            l.accessibilityTraits = UIAccessibilityTraitHeader;
            [_stack addArrangedSubview:MXInset(l, 6, 20, 4)];
        }
        if (text.length) [_stack addArrangedSubview:MXInset(MXLabel(text, 14.5, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 8)];
    }
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)addView:(UIView *)view { [_stack addArrangedSubview:view]; }

- (MXRow *)add:(NSString *)name note:(NSString *)note symbol:(NSString *)symbol then:(void (^)(void))then {
    MXRow *row = symbol ? [[MXRow alloc] initWithSymbol:symbol title:name note:note] : [[MXRow alloc] initWithPicture:nil title:name note:note];
    __weak typeof(self) weakSelf = self;
    row.onTap = ^{ [weakSelf closeThen:then]; };
    [_stack addArrangedSubview:row];
    return row;
}

- (MXRow *)choose:(NSString *)name note:(NSString *)note symbol:(NSString *)symbol chosen:(BOOL)chosen then:(void (^)(void))then {
    MXRow *row = [self add:name note:note symbol:symbol then:then];
    if (!chosen) return row;
    UIImageView *tick = [[UIImageView alloc] initWithImage:MXSymbol(@"checkmark", 16, UIImageSymbolWeightSemibold)];
    tick.tintColor = MXDream.text;
    tick.isAccessibilityElement = YES;
    tick.accessibilityLabel = @"In use";
    row.end = tick;
    return row;
}

- (void)showFrom:(UIViewController *)page {
    if (page.presentedViewController) return; // tapped twice
    [page presentViewController:self animated:NO completion:nil]; // comes up by itself
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.view.accessibilityViewIsModal = YES;
    self.view.tintColor = MXDream.accent;
    _shade = [UIView new];
    _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    _shade.alpha = 0;
    [_shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
    Fill(_shade, self.view, 0, 0, 0);

    _panel = [UIView new];
    _panel.backgroundColor = [UIColor colorWithRed:0.13 green:0.11 blue:0.133 alpha:1];
    _panel.layer.cornerRadius = 18;
    _panel.layer.cornerCurve = kCACornerCurveContinuous;
    _panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    _panel.clipsToBounds = YES;
    _panel.hidden = YES;
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_panel];
    UIView *grip = [UIView new];
    grip.backgroundColor = White(0.25);
    grip.layer.cornerRadius = 2;
    MXScrollView *scroll = [MXScrollView new];
    scroll.alwaysBounceVertical = NO;
    for (UIView *v in @[grip, scroll]) { v.translatesAutoresizingMaskIntoConstraints = NO; [_panel addSubview:v]; }
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_stack];
    NSLayoutConstraint *all = [scroll.heightAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.heightAnchor], // as high as what's in it
                       *wide = [_panel.widthAnchor constraintEqualToAnchor:self.view.widthAnchor];
    all.priority = 700;
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        all, wide,
        [_panel.widthAnchor constraintLessThanOrEqualToConstant:640],
        [_panel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_panel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_panel.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.88],
        [grip.topAnchor constraintEqualToAnchor:_panel.topAnchor constant:9],
        [grip.centerXAnchor constraintEqualToAnchor:_panel.centerXAnchor],
        [grip.widthAnchor constraintEqualToConstant:38],
        [grip.heightAnchor constraintEqualToConstant:4],
        [scroll.topAnchor constraintEqualToAnchor:grip.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12],
        [_stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [_stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [_stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
    UIPanGestureRecognizer *pull = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pulled:)];
    pull.cancelsTouchesInView = YES;
    [_panel addGestureRecognizer:pull];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

// What's in it stays above the keyboard.
- (void)keyboardMoves:(NSNotification *)n {
    CGRect board = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat under = self.view.safeAreaInsets.bottom - self.additionalSafeAreaInsets.bottom;
    CGFloat over = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(board) - under);
    self.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, over, 0);
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] ?: 0.25 delay:0
                        options:[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16 animations:^{ [self.view layoutIfNeeded]; } completion:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_open) return;
    _open = YES;
    [self.view layoutIfNeeded];
    _panel.hidden = NO;
    BOOL still = [MXDream reduceMotion];
    if (still) _panel.alpha = 0; else _panel.transform = CGAffineTransformMakeTranslation(0, _panel.bounds.size.height);
    [UIView animateWithDuration:0.36 delay:0 usingSpringWithDamping:0.94 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self->_shade.alpha = 1;
        self->_panel.alpha = 1;
        self->_panel.transform = CGAffineTransformIdentity;
    } completion:^(BOOL done) { UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self->_stack); }];
}

- (void)pulled:(UIPanGestureRecognizer *)pull {
    CGFloat y = MAX(0, [pull translationInView:self.view].y);
    if (pull.state == UIGestureRecognizerStateChanged) {
        _panel.transform = CGAffineTransformMakeTranslation(0, y);
        _shade.alpha = 1 - MIN(1, y / MAX(1, _panel.bounds.size.height));
    } else if (pull.state == UIGestureRecognizerStateEnded || pull.state == UIGestureRecognizerStateCancelled) {
        if (pull.state == UIGestureRecognizerStateEnded && (y > 110 || [pull velocityInView:self.view].y > 700)) { [self close]; return; }
        [UIView animateWithDuration:0.25 animations:^{ self->_panel.transform = CGAffineTransformIdentity; self->_shade.alpha = 1; }];
    }
}

- (void)close { [self closeThen:nil]; }

- (void)closeThen:(void (^)(void))then {
    if (self.isBeingDismissed || !self.view.userInteractionEnabled) return;
    self.view.userInteractionEnabled = NO;
    BOOL still = [MXDream reduceMotion];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self->_shade.alpha = 0;
        if (still) self->_panel.alpha = 0; else self->_panel.transform = CGAffineTransformMakeTranslation(0, self->_panel.bounds.size.height);
    } completion:^(BOOL done) { [self dismissViewControllerAnimated:NO completion:then]; }];
}

- (BOOL)accessibilityPerformEscape { [self close]; return YES; }

@end

#pragma mark - Picking from a long list

@implementation MXPick
+ (instancetype)artist:(NSString *)name note:(NSString *)note song:(NSString *)videoId {
    MXPick *p = [self new];
    p.title = p.artist = name; p.note = note; p.videoId = videoId; p.value = name;
    return p;
}
+ (instancetype)song:(YTMUTrack *)song note:(NSString *)note {
    MXPick *p = [self new];
    p.title = song.title; p.note = note ?: song.artist; p.videoId = song.videoId; p.value = song;
    return p;
}
@end

@interface MXPickCell : UITableViewCell
- (void)show:(MXPick *)pick picked:(BOOL)picked several:(BOOL)several;
@end
@implementation MXPickCell {
    MXPicture *_round, *_square;
    UILabel *_title, *_note;
    UIImageView *_mark;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.selectedBackgroundView = [UIView new];
        self.selectedBackgroundView.backgroundColor = White(0.08);
        _round = [[MXPicture alloc] initWithSide:48 round:YES];
        _square = [[MXPicture alloc] initWithSide:48 round:NO];
        _title = MXLabel(nil, 16, UIFontWeightMedium, MXDream.text);
        _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _title.numberOfLines = 2;
        _note.numberOfLines = 1;
        _mark = [UIImageView new];
        _mark.contentMode = UIViewContentModeCenter;
        Tight(_mark);
        Fill(Stack(@[_round, _square, Stack(@[_title, _note], YES, 1), _mark], NO, 13), self.contentView, 7, 16, 7);
        [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:56].active = YES;
    }
    return self;
}
- (void)show:(MXPick *)pick picked:(BOOL)picked several:(BOOL)several {
    _round.hidden = !pick.artist;
    _square.hidden = pick.artist || (!pick.videoId && !pick.picture && !pick.made);
    if (pick.artist) [_round showArtist:pick.artist song:pick.videoId];
    else if (pick.made) [_square showMade:pick.made];
    else if (pick.picture) [_square showLink:pick.picture];
    else if (pick.videoId) [_square showSong:pick.videoId];
    _title.text = pick.title;
    _note.text = pick.note;
    _note.hidden = !pick.note.length;
    _mark.hidden = !several;
    _mark.image = MXSymbol(picked ? @"checkmark.circle.fill" : @"circle", 22, UIImageSymbolWeightRegular);
    _mark.tintColor = picked ? [UIColor whiteColor] : MXDream.tertiaryText;
    self.accessibilityTraits = UIAccessibilityTraitButton | (picked ? UIAccessibilityTraitSelected : 0);
}
@end

@interface MXPickPage () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end
@implementation MXPickPage {
    NSArray<NSArray *> *_shown;
    NSMutableArray<MXPick *> *_picked;
    MXTableView *_table;
    UITextField *_field;
    MXGradientButton *_done;
    NSLayoutConstraint *_low;
}

- (instancetype)initWithTitle:(NSString *)title groups:(NSArray<NSArray *> *)groups {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        self.title = title;
        _groups = _shown = [groups copy];
        _picked = [NSMutableArray array];
    }
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)setGroups:(NSArray<NSArray *> *)groups {
    _groups = [groups copy];
    if (!self.isViewLoaded) { _shown = _groups; return; }
    [self typedMore];
    [self showWaiting];
}

- (void)showWaiting {
    if (_groups) { _table.backgroundView = nil; return; }
    UIActivityIndicatorView *wheel = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    wheel.color = MXDream.secondaryText;
    [wheel startAnimating];
    _table.backgroundView = wheel;
}

- (void)say:(NSString *)text button:(NSString *)button then:(void (^)(void))then {
    self.groups = @[];
    UILabel *words = MXLabel(text, 16, UIFontWeightRegular, MXDream.secondaryText);
    words.textAlignment = NSTextAlignmentCenter;
    UIStackView *in = Stack(button ? @[words, MXButton(button, nil, NO, 44, then)] : @[words], YES, 16);
    in.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *box = [UIView new];
    [box addSubview:in];
    [NSLayoutConstraint activateConstraints:@[
        [in.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [in.topAnchor constraintEqualToAnchor:box.topAnchor constant:90],
        [in.widthAnchor constraintEqualToAnchor:box.widthAnchor constant:-80],
    ]];
    _table.backgroundView = box;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    Fill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    MXStyleBar(self);

    UILabel *head = MXLabel(self.title, 24, UIFontWeightHeavy, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    UIStackView *top = Stack(@[head], YES, 14);
    if (self.hint) {
        _field = MXSearchField(self.hint);
        _field.delegate = self;
        [_field addTarget:self action:@selector(typedMore) forControlEvents:UIControlEventEditingChanged];
        [top addArrangedSubview:_field];
    }
    _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 62;
    _table.dataSource = self;
    _table.delegate = self;
    [_table registerClass:[MXPickCell class] forCellReuseIdentifier:@"pick"];
    [self showWaiting];
    for (UIView *v in @[top, _table]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    _low = [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
        [top.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [top.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_table.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:4],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        _low,
    ]];
    if (self.doneTitle) {
        _done = [[MXGradientButton alloc] initWithTitle:self.doneTitle(0) symbol:nil height:50];
        _done.translatesAutoresizingMaskIntoConstraints = NO;
        _done.enabled = NO;
        [_done addTarget:self action:@selector(end) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:_done];
        [NSLayoutConstraint activateConstraints:@[
            [_done.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [_done.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
            [_done.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        ]];
        _table.contentInset = UIEdgeInsetsMake(0, 0, 74, 0);
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)keyboard:(NSNotification *)n {
    CGRect frame = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    _low.constant = -MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(frame));
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{ [self.view layoutIfNeeded]; }];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }

static NSString *Folded(NSString *s) { return [s ?: @"" stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil]; }

- (void)typedMore {
    NSString *typed = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], *want = Folded(typed);
    if (!want.length) { _shown = _groups; [_table reloadData]; return; }
    NSMutableArray *shown = [NSMutableArray array];
    BOOL same = NO;
    for (NSArray *group in _groups) {
        NSMutableArray<MXPick *> *first = [NSMutableArray array], *rest = [NSMutableArray array];
        for (MXPick *p in group[1]) {
            NSString *title = Folded(p.title);
            if ([title isEqualToString:want]) same = YES;
            if ([title hasPrefix:want]) [first addObject:p];
            else if ([title rangeOfString:want].location != NSNotFound || [Folded(p.note) rangeOfString:want].location != NSNotFound) [rest addObject:p];
        }
        [first addObjectsFromArray:rest];
        if (first.count) [shown addObject:@[group[0], first]];
    }
    if (self.typed && !same) {
        MXPick *p = [MXPick new];
        p.title = typed;
        p.note = @"As you typed it";
        [shown addObject:@[@"", @[p]]];
    }
    _shown = shown;
    [_table reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)_shown.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)[_shown[section][1] count]; }
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *name = _shown[section][0];
    return name.length ? MXInset(MXLabel(name, 16, UIFontWeightBold, MXDream.text), 16, 16, 6) : [UIView new];
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [_shown[section][0] length] ? MXHeightOf([self tableView:tableView viewForHeaderInSection:section], tableView.bounds.size.width) : 8;
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section { return [UIView new]; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 0.01; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MXPickCell *cell = [tableView dequeueReusableCellWithIdentifier:@"pick" forIndexPath:indexPath];
    MXPick *p = _shown[indexPath.section][1][indexPath.row];
    [cell show:p picked:[_picked containsObject:p] several:self.doneTitle != nil];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MXPick *p = _shown[indexPath.section][1][indexPath.row];
    if (!self.doneTitle) { [MXDream tap]; if (self.onPick) self.onPick(p); return; }
    [MXDream select];
    if ([_picked containsObject:p]) [_picked removeObject:p]; else [_picked addObject:p];
    [(MXPickCell *)[tableView cellForRowAtIndexPath:indexPath] show:p picked:[_picked containsObject:p] several:YES];
    _done.title = self.doneTitle(_picked.count);
    _done.enabled = _picked.count > 0;
}

- (void)end { if (_picked.count && self.onDone) self.onDone([_picked copy]); }

@end

@implementation MXShade
+ (Class)layerClass { return [CAGradientLayer class]; }
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        CAGradientLayer *g = (CAGradientLayer *)self.layer;
        g.colors = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0.92].CGColor, (id)MXDream.night.CGColor];
        g.locations = @[@0, @0.42, @1];
        self.userInteractionEnabled = NO;
    }
    return self;
}
@end

void MXAsk(UIViewController *page, NSString *title, NSString *text, NSString *button, void (^then)(void)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:button style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { then(); }]];
    [page presentViewController:a animated:YES completion:nil];
}
