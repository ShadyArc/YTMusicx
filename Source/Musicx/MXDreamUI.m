#import "MXDreamUI.h"

#pragma mark - Helpers

static UIColor *Hex(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0 green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:alpha];
}

static UIColor *White(CGFloat alpha) {
    return [UIColor colorWithRed:1 green:1 blue:1 alpha:alpha];
}

static UIColor *Mix(UIColor *a, UIColor *b, CGFloat t) {
    CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
    if (![a getRed:&r1 green:&g1 blue:&b1 alpha:&a1] || ![b getRed:&r2 green:&g2 blue:&b2 alpha:&a2]) return t < 0.5 ? a : b;
    return [UIColor colorWithRed:r1 + (r2 - r1) * t green:g1 + (g2 - g1) * t blue:b1 + (b2 - b1) * t alpha:a1 + (a2 - a1) * t];
}

static void NoActions(void (^block)(void)) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    block();
    [CATransaction commit];
}

static CAMediaTimingFunction *EaseInOut(void) {
    return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
}

static void Spring(void (^animations)(void)) {
    [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:animations completion:nil];
}

static void Pin(UIView *v, UIView *to) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [to addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:to.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:to.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:to.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:to.trailingAnchor],
    ]];
}

// An endless back-and-forth animation that survives the app going to the background.
static CABasicAnimation *Loop(NSString *keyPath, id from, id to, CFTimeInterval duration) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:keyPath];
    a.fromValue = from;
    a.toValue = to;
    a.duration = duration;
    a.autoreverses = YES;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = EaseInOut();
    a.removedOnCompletion = NO;
    return a;
}

#pragma mark - Palette

@implementation MXDream

+ (UIColor *)night { return Hex(0x0D0A24, 1); }
+ (UIColor *)dusk { return Hex(0x26154A, 1); }
+ (UIColor *)pink { return Hex(0xFF8BD0, 1); }
+ (UIColor *)lavender { return Hex(0xA78BFA, 1); }
+ (UIColor *)sky { return Hex(0x7DD3FC, 1); }
+ (UIColor *)peach { return Hex(0xFFC59E, 1); }
+ (UIColor *)text { return White(0.96); }
+ (UIColor *)secondaryText { return White(0.66); }
+ (UIColor *)tertiaryText { return White(0.42); }

+ (NSArray *)accentCGColors {
    return @[(id)Hex(0xFF7EC8, 1).CGColor, (id)Hex(0xA78BFA, 1).CGColor, (id)Hex(0x6FC3FF, 1).CGColor];
}

+ (NSArray *)pastelCGColors {
    return @[(id)Hex(0xFFC4E6, 1).CGColor, (id)Hex(0xD9CCFF, 1).CGColor, (id)Hex(0xBDE6FF, 1).CGColor];
}

+ (NSArray<UIColor *> *)moodColorsForEnergy:(double)energy valence:(double)valence {
    NSArray<UIColor *> *dream = @[self.pink, self.lavender, self.sky, self.peach];
    NSArray<UIColor *> *cool = @[Hex(0x6C8CFF, 1), Hex(0x8B5CF6, 1), Hex(0x38BDF8, 1), Hex(0x5EEAD4, 1)];
    NSArray<UIColor *> *warm = @[Hex(0xFF7EB6, 1), Hex(0xFFB86B, 1), Hex(0xF472B6, 1), Hex(0xFDE68A, 1)];
    double e = energy < 0 ? 0.5 : MIN(1, energy);
    CGFloat alpha = 0.30 + 0.28 * e; // livelier music, brighter glow
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < 4; i++) {
        UIColor *c = dream[i];
        if (valence >= 0) {
            double v = MIN(1, valence);
            c = v < 0.5 ? Mix(cool[i], dream[i], v * 2) : Mix(dream[i], warm[i], (v - 0.5) * 2);
        }
        [out addObject:[c colorWithAlphaComponent:i == 3 ? alpha * 0.75 : alpha]];
    }
    return out;
}

+ (UIFont *)fixedRounded:(CGFloat)size weight:(UIFontWeight)weight {
    UIFont *font = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return rounded ? [UIFont fontWithDescriptor:rounded size:size] : font;
}

+ (UIFont *)rounded:(CGFloat)size weight:(UIFontWeight)weight {
    return [[UIFontMetrics defaultMetrics] scaledFontForFont:[self fixedRounded:size weight:weight] maximumPointSize:size * 1.3];
}

+ (UIImage *)sparklesWithPointSize:(CGFloat)pointSize canvas:(CGSize)canvas {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
    UIImage *symbol = [[UIImage systemImageNamed:@"sparkles" withConfiguration:config]
                       imageWithTintColor:[UIColor blackColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!symbol) return nil;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGSize s = symbol.size;
        [symbol drawInRect:CGRectMake((canvas.width - s.width) / 2, (canvas.height - s.height) / 2, s.width, s.height)];
        // Then the gradient over the whole canvas, kept only where the symbol is,
        // so nothing around the shape is filled in.
        CGContextSetBlendMode(ctx.CGContext, kCGBlendModeSourceIn);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)[MXDream accentCGColors], NULL);
        CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(canvas.width, canvas.height),
                                    kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

+ (BOOL)reduceMotion { return UIAccessibilityIsReduceMotionEnabled(); }

+ (void)tap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft] impactOccurred];
}

+ (void)select {
    [[UISelectionFeedbackGenerator new] selectionChanged];
}

+ (void)success {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

+ (void)warning {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning];
}

@end

#pragma mark - Background

static NSArray *GlowColors(UIColor *c) {
    CGFloat a = CGColorGetAlpha(c.CGColor);
    return @[(id)c.CGColor, (id)[c colorWithAlphaComponent:a * 0.42].CGColor, (id)[c colorWithAlphaComponent:0].CGColor];
}

static UIImage *DotImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = 1;
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(32, 32) format:format];
        image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[(id)White(1).CGColor, (id)White(0.35).CGColor, (id)White(0).CGColor];
            CGFloat locations[3] = {0, 0.25, 1};
            CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
            CGContextDrawRadialGradient(ctx.CGContext, g, CGPointMake(16, 16), 0, CGPointMake(16, 16), 16, 0);
            CGGradientRelease(g);
            CGColorSpaceRelease(space);
        }];
    });
    return image;
}

// Where the four glows sit: x and y as fractions of the view, and diameter
// relative to the shorter side.
static const CGFloat kGlowSpots[4][3] = {
    {0.10, 0.14, 1.45},
    {0.92, 0.38, 1.55},
    {0.16, 0.74, 1.40},
    {0.88, 0.97, 1.25},
};

@implementation MXDreamBackgroundView {
    CAGradientLayer *_base;
    NSArray<CAGradientLayer *> *_glows;
    CAEmitterLayer *_specks;
    CGSize _animatedSize;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = MXDream.night;

        _base = [CAGradientLayer layer];
        _base.colors = @[(id)MXDream.night.CGColor, (id)MXDream.dusk.CGColor];
        [self.layer addSublayer:_base];

        NSMutableArray *glows = [NSMutableArray array];
        for (UIColor *c in [MXDream moodColorsForEnergy:-1 valence:-1]) {
            CAGradientLayer *g = [CAGradientLayer layer];
            g.type = kCAGradientLayerRadial;
            g.startPoint = CGPointMake(0.5, 0.5);
            g.endPoint = CGPointMake(1, 1);
            g.colors = GlowColors(c);
            g.locations = @[@0, @0.45, @1];
            [self.layer addSublayer:g];
            [glows addObject:g];
        }
        _glows = glows;

        if (![MXDream reduceMotion]) {
            // Tiny specks of light that rise slowly and fade.
            _specks = [CAEmitterLayer layer];
            _specks.emitterShape = kCAEmitterLayerRectangle;
            _specks.emitterMode = kCAEmitterLayerSurface;
            _specks.renderMode = kCAEmitterLayerAdditive;
            CAEmitterCell *cell = [CAEmitterCell emitterCell];
            cell.contents = (__bridge id)DotImage().CGImage;
            cell.birthRate = 2.4;
            cell.lifetime = 10;
            cell.lifetimeRange = 4;
            cell.velocity = 7;
            cell.velocityRange = 5;
            cell.emissionLongitude = -M_PI_2;
            cell.emissionRange = M_PI_4;
            cell.scale = 0.11;
            cell.scaleRange = 0.06;
            cell.alphaRange = 0.45;
            cell.alphaSpeed = -0.08;
            cell.color = White(0.85).CGColor;
            _specks.emitterCells = @[cell];
            [self.layer addSublayer:_specks];
        }

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(restartAnimations)
                                                     name:UIApplicationWillEnterForegroundNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat side = MIN(size.width, size.height);
    NoActions(^{
        self->_base.frame = self.bounds;
        for (NSUInteger i = 0; i < self->_glows.count; i++) {
            CGFloat d = side * kGlowSpots[i][2];
            self->_glows[i].bounds = CGRectMake(0, 0, d, d);
            self->_glows[i].position = CGPointMake(size.width * kGlowSpots[i][0], size.height * kGlowSpots[i][1]);
        }
        self->_specks.frame = self.bounds;
        self->_specks.emitterPosition = CGPointMake(size.width / 2, size.height / 2);
        self->_specks.emitterSize = size;
    });
    if (!CGSizeEqualToSize(size, _animatedSize)) {
        _animatedSize = size;
        [self restartAnimations];
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self restartAnimations];
}

// Each glow drifts and breathes on its own slow cycle.
- (void)restartAnimations {
    CGSize size = self.bounds.size;
    if ([MXDream reduceMotion] || size.width <= 0 || size.height <= 0) return;
    for (NSUInteger i = 0; i < _glows.count; i++) {
        CAGradientLayer *g = _glows[i];
        CGPoint p = g.position;
        CGFloat dx = size.width * (i % 2 ? -0.16 : 0.14), dy = size.height * (i < 2 ? 0.07 : -0.06);
        [g addAnimation:Loop(@"position", [NSValue valueWithCGPoint:p], [NSValue valueWithCGPoint:CGPointMake(p.x + dx, p.y + dy)], 13 + 3.5 * i)
                 forKey:@"drift"];
        [g addAnimation:Loop(@"transform.scale", @0.88, @1.12, 9 + 2.2 * i) forKey:@"breathe"];
    }
}

- (void)setMoodEnergy:(double)energy valence:(double)valence animated:(BOOL)animated {
    NSArray<UIColor *> *colors = [MXDream moodColorsForEnergy:energy valence:valence];
    for (NSUInteger i = 0; i < _glows.count && i < colors.count; i++) {
        CAGradientLayer *g = _glows[i];
        NSArray *to = GlowColors(colors[i]);
        if (animated) {
            CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"colors"];
            a.fromValue = g.presentationLayer.colors ?: g.colors;
            a.toValue = to;
            a.duration = 1.8;
            a.timingFunction = EaseInOut();
            [g addAnimation:a forKey:@"mood"];
        }
        NoActions(^{ g.colors = to; });
    }
}

@end

#pragma mark - Glass

@implementation MXGlassView

- (instancetype)initWithCornerRadius:(CGFloat)radius {
    if ((self = [super initWithFrame:CGRectZero])) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        blur.userInteractionEnabled = NO;
        Pin(blur, self);
        UIView *tint = [UIView new];
        tint.userInteractionEnabled = NO;
        tint.backgroundColor = White(0.05);
        Pin(tint, self);
        _contentView = [UIView new];
        Pin(_contentView, self);

        self.layer.cornerRadius = radius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = White(0.13).CGColor;
        self.clipsToBounds = YES;
    }
    return self;
}

@end

#pragma mark - Gradient button

@implementation MXGradientButton {
    CAGradientLayer *_gradient;
    CAGradientLayer *_shine;
    UIImageView *_icon;
    UILabel *_label;
    UIStackView *_stack;
    UIActivityIndicatorView *_spinner;
    CGFloat _height;
    CGFloat _shineWidth;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height {
    if ((self = [super initWithFrame:CGRectZero])) {
        _height = height;

        _gradient = [CAGradientLayer layer];
        _gradient.colors = [MXDream accentCGColors];
        _gradient.startPoint = CGPointMake(0, 0.5);
        _gradient.endPoint = CGPointMake(1, 0.5);
        _gradient.masksToBounds = YES;
        [self.layer addSublayer:_gradient];

        _shine = [CAGradientLayer layer];
        _shine.colors = @[(id)White(0).CGColor, (id)White(0.38).CGColor, (id)White(0).CGColor];
        _shine.startPoint = CGPointMake(0, 0.5);
        _shine.endPoint = CGPointMake(1, 0.5);
        [_gradient addSublayer:_shine];

        self.layer.shadowColor = MXDream.lavender.CGColor;
        self.layer.shadowOpacity = 0.55;
        self.layer.shadowRadius = height > 48 ? 18 : 12;
        self.layer.shadowOffset = CGSizeMake(0, height > 48 ? 8 : 4);

        _icon = [UIImageView new];
        _icon.tintColor = [UIColor whiteColor];
        _icon.contentMode = UIViewContentModeCenter;
        _label = [UILabel new];
        _label.font = [MXDream fixedRounded:height > 52 ? 18 : 16 weight:UIFontWeightBold];
        _label.textColor = [UIColor whiteColor];
        _stack = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, _label]];
        _stack.spacing = 8;
        _stack.alignment = UIStackViewAlignmentCenter;
        _stack.userInteractionEnabled = NO;
        _stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_stack];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.color = [UIColor whiteColor];
        _spinner.hidesWhenStopped = YES;
        _spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_spinner];

        NSMutableArray *constraints = [@[
            [_stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:height],
        ] mutableCopy];
        if (title.length) [constraints addObject:[self.widthAnchor constraintGreaterThanOrEqualToAnchor:_stack.widthAnchor constant:44]];
        else [constraints addObject:[self.widthAnchor constraintEqualToConstant:height]];
        [NSLayoutConstraint activateConstraints:constraints];

        self.title = title;
        self.symbol = symbol;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.text = title;
    _label.hidden = title.length == 0;
    self.accessibilityLabel = title;
}

- (void)setSymbol:(NSString *)symbol {
    _symbol = [symbol copy];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:_height > 52 ? 18 : 16 weight:UIImageSymbolWeightBold];
    _icon.image = symbol.length ? [UIImage systemImageNamed:symbol withConfiguration:config] : nil;
    _icon.hidden = _icon.image == nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    NoActions(^{
        self->_gradient.frame = b;
        self->_gradient.cornerRadius = b.size.height / 2;
        self->_shine.frame = CGRectMake(-b.size.width * 0.6, 0, b.size.width * 0.6, b.size.height);
    });
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, 8, 4) cornerRadius:b.size.height / 2].CGPath;
    if (fabs(b.size.width - _shineWidth) > 0.5) {
        _shineWidth = b.size.width;
        [_shine removeAnimationForKey:@"shine"];
    }
    [self startShine];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self startShine];
}

// A soft highlight that sweeps across every few seconds.
- (void)startShine {
    CGFloat w = self.bounds.size.width;
    if ([MXDream reduceMotion] || w <= 0 || [_shine animationForKey:@"shine"]) return;
    CABasicAnimation *sweep = [CABasicAnimation animationWithKeyPath:@"position.x"];
    sweep.fromValue = @(-w * 0.3);
    sweep.toValue = @(w * 1.3);
    sweep.duration = 1.4;
    sweep.timingFunction = EaseInOut();
    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[sweep];
    group.duration = 4.6;
    group.repeatCount = HUGE_VALF;
    group.removedOnCompletion = NO;
    [_shine addAnimation:group forKey:@"shine"];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    Spring(^{ self.transform = highlighted ? CGAffineTransformMakeScale(0.96, 0.96) : CGAffineTransformIdentity; });
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1 : 0.5;
}

- (void)setLoading:(BOOL)loading {
    _loading = loading;
    _stack.alpha = loading ? 0 : 1;
    if (loading) [_spinner startAnimating]; else [_spinner stopAnimating];
    self.userInteractionEnabled = !loading;
}

@end

#pragma mark - Glass button

@implementation MXGlassButton {
    UIView *_fill;
    UIImageView *_icon;
    UILabel *_label;
    CGFloat _height;
    CGFloat _baseFill;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height blurred:(BOOL)blurred {
    if ((self = [super initWithFrame:CGRectZero])) {
        _height = height;
        _baseFill = blurred ? 0.05 : 0.08;
        self.clipsToBounds = YES;
        self.layer.cornerRadius = height / 2;
        self.layer.borderWidth = 1;
        self.layer.borderColor = White(0.14).CGColor;

        if (blurred) {
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
            blur.userInteractionEnabled = NO;
            Pin(blur, self);
        }
        _fill = [UIView new];
        _fill.userInteractionEnabled = NO;
        _fill.backgroundColor = White(_baseFill);
        Pin(_fill, self);

        _icon = [UIImageView new];
        _icon.tintColor = MXDream.text;
        _icon.contentMode = UIViewContentModeCenter;
        _label = [UILabel new];
        _label.font = [MXDream fixedRounded:height >= 46 ? 16 : 15 weight:UIFontWeightSemibold];
        _label.textColor = MXDream.text;
        _label.text = title;
        _label.hidden = title.length == 0;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, _label]];
        stack.spacing = 7;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.userInteractionEnabled = NO;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:height],
            title.length ? [self.widthAnchor constraintGreaterThanOrEqualToAnchor:stack.widthAnchor constant:height >= 46 ? 40 : 30]
                         : [self.widthAnchor constraintEqualToConstant:height],
        ]];
        self.symbol = symbol;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.accessibilityLabel = title;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height {
    return [self initWithTitle:title symbol:symbol height:height blurred:NO];
}

+ (instancetype)circleWithSymbol:(NSString *)symbol size:(CGFloat)size {
    return [[self alloc] initWithTitle:nil symbol:symbol height:size blurred:YES];
}

- (void)setSymbol:(NSString *)symbol {
    _symbol = [symbol copy];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:_height >= 46 ? 17 : 15 weight:UIImageSymbolWeightSemibold];
    _icon.image = symbol.length ? [UIImage systemImageNamed:symbol withConfiguration:config] : nil;
    _icon.hidden = _icon.image == nil;
}

- (void)setSelectedLook:(BOOL)selectedLook {
    _selectedLook = selectedLook;
    _fill.backgroundColor = White(selectedLook ? 0.18 : _baseFill);
    self.layer.borderColor = (selectedLook ? [MXDream.pink colorWithAlphaComponent:0.85] : White(0.14)).CGColor;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    Spring(^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity;
        self->_fill.backgroundColor = White(highlighted ? 0.2 : (self.selectedLook ? 0.18 : self->_baseFill));
    });
}

@end

#pragma mark - Gradient label

@implementation MXGradientLabel {
    CAGradientLayer *_gradient;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _gradient = [CAGradientLayer layer];
        _gradient.colors = [MXDream pastelCGColors];
        _gradient.startPoint = CGPointMake(0, 0.5);
        _gradient.endPoint = CGPointMake(1, 0.5);
        [self.layer addSublayer:_gradient];
        _label = [UILabel new];
        _label.textColor = [UIColor whiteColor]; // only its shape matters: it masks the gradient
        _label.adjustsFontSizeToFitWidth = YES;
        _label.minimumScaleFactor = 0.6;
        self.maskView = _label;
        [self setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitHeader;
    }
    return self;
}

- (void)setText:(NSString *)text {
    _label.text = text;
    self.accessibilityLabel = text;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (CGSize)intrinsicContentSize {
    return [_label intrinsicContentSize];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = self.bounds;
    // The gradient spans the text, not the empty space after it.
    CGFloat textWidth = MIN(self.bounds.size.width, [_label intrinsicContentSize].width);
    NoActions(^{ self->_gradient.frame = CGRectMake(0, 0, MAX(1, textWidth), self.bounds.size.height); });
}

@end

#pragma mark - Pill picker

@implementation MXPillPicker {
    NSArray<UILabel *> *_labels;
    UIView *_thumb;
    CAGradientLayer *_thumbGradient;
}

- (instancetype)initWithItems:(NSArray<NSString *> *)items {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = White(0.07);
        self.layer.borderWidth = 1;
        self.layer.borderColor = White(0.12).CGColor;

        _thumb = [UIView new];
        _thumb.userInteractionEnabled = NO;
        _thumb.layer.shadowColor = MXDream.lavender.CGColor;
        _thumb.layer.shadowOpacity = 0.5;
        _thumb.layer.shadowRadius = 10;
        _thumb.layer.shadowOffset = CGSizeMake(0, 3);
        _thumbGradient = [CAGradientLayer layer];
        _thumbGradient.colors = [MXDream accentCGColors];
        _thumbGradient.startPoint = CGPointMake(0, 0.5);
        _thumbGradient.endPoint = CGPointMake(1, 0.5);
        [_thumb.layer addSublayer:_thumbGradient];
        [self addSubview:_thumb];

        NSMutableArray *labels = [NSMutableArray array];
        UIStackView *stack = [UIStackView new];
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.userInteractionEnabled = NO;
        for (NSString *item in items) {
            UILabel *l = [UILabel new];
            l.text = item;
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [MXDream fixedRounded:15 weight:UIFontWeightSemibold];
            l.adjustsFontSizeToFitWidth = YES;
            l.minimumScaleFactor = 0.6;
            l.isAccessibilityElement = YES;
            [stack addArrangedSubview:l];
            [labels addObject:l];
        }
        _labels = labels;
        Pin(stack, self);
        [self.heightAnchor constraintEqualToConstant:48].active = YES;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
        self.accessibilityElements = labels;
        [self updateLabels];
    }
    return self;
}

- (CGRect)thumbFrame {
    CGFloat inset = 4, n = MAX(1, _labels.count);
    CGFloat w = (self.bounds.size.width - inset * 2) / n;
    return CGRectMake(inset + w * _selectedIndex, inset, w, MAX(0, self.bounds.size.height - inset * 2));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2;
    [self placeThumb];
}

- (void)placeThumb {
    _thumb.frame = [self thumbFrame];
    CGFloat r = _thumb.bounds.size.height / 2;
    _thumb.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_thumb.bounds cornerRadius:r].CGPath;
    NoActions(^{
        self->_thumbGradient.frame = self->_thumb.bounds;
        self->_thumbGradient.cornerRadius = r;
    });
}

- (void)updateLabels {
    for (NSUInteger i = 0; i < _labels.count; i++) {
        BOOL on = (NSInteger)i == _selectedIndex;
        _labels[i].textColor = on ? [UIColor whiteColor] : White(0.68);
        _labels[i].accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _selectedIndex = MAX(0, MIN(selectedIndex, (NSInteger)_labels.count - 1));
    [self updateLabels];
    [self setNeedsLayout];
}

- (void)tapped:(UITapGestureRecognizer *)g {
    if (!_labels.count || self.bounds.size.width <= 0) return;
    NSInteger i = (NSInteger)([g locationInView:self].x / (self.bounds.size.width / _labels.count));
    i = MAX(0, MIN(i, (NSInteger)_labels.count - 1));
    if (i == _selectedIndex) return;
    _selectedIndex = i;
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.4 options:0
                     animations:^{ [self placeThumb]; } completion:nil];
    [UIView transitionWithView:self duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{ [self updateLabels]; } completion:nil];
    [MXDream select];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end

#pragma mark - Progress bar

@implementation MXProgressBar {
    UIView *_track;
    CAGradientLayer *_fill, *_shine;
    CALayer *_mask;
    UILabel *_percent;
    NSTimer *_timer;
    double _shown, _target;
    CFTimeInterval _lastTick;
    int _lastPercent;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _track = [UIView new];
        _track.backgroundColor = White(0.12);
        _track.clipsToBounds = YES;
        [self addSubview:_track];

        // The gradient spans the whole track; the mask shows the part that's done.
        _fill = [CAGradientLayer layer];
        _fill.colors = [MXDream accentCGColors];
        _fill.startPoint = CGPointMake(0, 0.5);
        _fill.endPoint = CGPointMake(1, 0.5);
        _mask = [CALayer layer];
        _mask.backgroundColor = [UIColor whiteColor].CGColor;
        _fill.mask = _mask;
        [_track.layer addSublayer:_fill];

        // A soft light that keeps sliding along the finished part.
        _shine = [CAGradientLayer layer];
        _shine.colors = @[(id)White(0).CGColor, (id)White(0.55).CGColor, (id)White(0).CGColor];
        _shine.startPoint = CGPointMake(0, 0.5);
        _shine.endPoint = CGPointMake(1, 0.5);
        [_fill addSublayer:_shine];

        _percent = [UILabel new];
        _percent.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
        _percent.textColor = MXDream.secondaryText;
        _percent.textAlignment = NSTextAlignmentRight;
        _percent.hidden = YES;
        [self addSubview:_percent];
        _lastPercent = -1;

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"Progress";
        self.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
        [self show];
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(UIViewNoIntrinsicMetric, _showsPercent ? 18 : 3);
}

- (void)setShowsPercent:(BOOL)showsPercent {
    _showsPercent = showsPercent;
    _percent.hidden = !showsPercent;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat labelWidth = _showsPercent ? 44 : 0;
    CGFloat h = _showsPercent ? 6 : b.size.height;
    _track.frame = CGRectMake(0, (b.size.height - h) / 2, MAX(0, b.size.width - labelWidth), h);
    _track.layer.cornerRadius = h / 2;
    _percent.frame = CGRectMake(b.size.width - labelWidth, 0, labelWidth, b.size.height);
    NoActions(^{
        self->_fill.frame = self->_track.bounds;
        self->_shine.frame = CGRectMake(-60, 0, 60, h);
    });
    [_shine removeAnimationForKey:@"slide"];
    [self startShine];
    [self show];
}

- (void)startShine {
    CGFloat w = _track.bounds.size.width;
    if ([MXDream reduceMotion] || w <= 0 || [_shine animationForKey:@"slide"]) return;
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position.x"];
    slide.fromValue = @(-30);
    slide.toValue = @(w + 30);
    slide.duration = 1.6;
    slide.repeatCount = HUGE_VALF;
    slide.timingFunction = EaseInOut();
    slide.removedOnCompletion = NO;
    [_shine addAnimation:slide forKey:@"slide"];
}

- (void)show {
    CGFloat w = _track.bounds.size.width, h = _track.bounds.size.height;
    NoActions(^{
        self->_mask.frame = CGRectMake(0, 0, w * self->_shown, h);
        self->_mask.cornerRadius = h / 2;
    });
    int percent = (int)floor(_shown * 100 + 0.0001);
    if (percent != _lastPercent) {
        _lastPercent = percent;
        _percent.text = [NSString stringWithFormat:@"%d%%", percent];
        self.accessibilityValue = _percent.text;
    }
}

- (void)setProgress:(double)progress {
    double p = MAX(0, MIN(1, progress));
    _target = _steady ? p : MAX(_target, p);
    [self run];
}

- (void)reset {
    _shown = _target = 0;
    [self show];
    [self run];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) { [self startShine]; [self run]; }
    else [self stop];
}

- (void)run {
    if (_timer || !self.window) return;
    _lastTick = 0;
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *t) {
        MXProgressBar *bar = weakSelf;
        if (bar) [bar tick]; else [t invalidate];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stop {
    [_timer invalidate];
    _timer = nil;
}

- (BOOL)onScreen {
    if (!self.window) return NO;
    for (UIView *v = self; v; v = v.superview) if (v.hidden || v.alpha < 0.01) return NO;
    return YES;
}

- (void)tick {
    if (![self onScreen]) { [self stop]; return; }
    CFTimeInterval now = CACurrentMediaTime();
    double dt = _lastTick > 0 ? MIN(0.1, now - _lastTick) : 1.0 / 30;
    _lastTick = now;
    double shown = _shown;
    if (shown < _target || (_steady && shown > _target)) {
        // A step finished (or the count changed): catch up within about half a second.
        shown += (_target - shown) * MIN(1, dt * 6);
        if (fabs(_target - shown) < 0.002) shown = _target;
    } else if (!_steady) {
        // Waiting for the next step: creep on toward a little past it, slower and slower.
        double ceiling = MIN(0.97, _target + 0.07);
        if (ceiling > shown) shown += (ceiling - shown) * dt * 0.08;
    }
    if (fabs(shown - _shown) < 0.00005) return;
    _shown = shown;
    [self show];
}

- (void)dealloc {
    [_timer invalidate];
}

@end

#pragma mark - Orb

@implementation MXOrbView {
    CAGradientLayer *_halo, *_core, *_shade, *_gloss;
    CALayer *_ball;
    BOOL _wantsAnimation;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;

        _halo = [CAGradientLayer layer];
        _halo.type = kCAGradientLayerRadial;
        _halo.startPoint = CGPointMake(0.5, 0.5);
        _halo.endPoint = CGPointMake(1, 1);
        _halo.colors = @[(id)[MXDream.lavender colorWithAlphaComponent:0.6].CGColor,
                         (id)[MXDream.pink colorWithAlphaComponent:0.22].CGColor,
                         (id)[MXDream.pink colorWithAlphaComponent:0].CGColor];
        _halo.locations = @[@0.3, @0.62, @1];
        [self.layer addSublayer:_halo];

        _ball = [CALayer layer];
        _ball.masksToBounds = YES;
        [self.layer addSublayer:_ball];

        // Colours swirl inside the ball...
        _core = [CAGradientLayer layer];
        _core.type = kCAGradientLayerConic;
        _core.startPoint = CGPointMake(0.5, 0.5);
        _core.endPoint = CGPointMake(0.5, 0);
        _core.colors = @[(id)MXDream.pink.CGColor, (id)MXDream.lavender.CGColor, (id)MXDream.sky.CGColor,
                         (id)MXDream.peach.CGColor, (id)MXDream.pink.CGColor];
        [_ball addSublayer:_core];

        // ...with a darker rim and a soft highlight, so it reads as a sphere.
        _shade = [CAGradientLayer layer];
        _shade.type = kCAGradientLayerRadial;
        _shade.startPoint = CGPointMake(0.5, 0.5);
        _shade.endPoint = CGPointMake(1, 1);
        _shade.colors = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0].CGColor,
                          (id)[MXDream.night colorWithAlphaComponent:0.45].CGColor];
        _shade.locations = @[@0, @0.55, @1];
        [_ball addSublayer:_shade];

        _gloss = [CAGradientLayer layer];
        _gloss.type = kCAGradientLayerRadial;
        _gloss.startPoint = CGPointMake(0.34, 0.28);
        _gloss.endPoint = CGPointMake(0.95, 0.9);
        _gloss.colors = @[(id)White(0.7).CGColor, (id)White(0.15).CGColor, (id)White(0).CGColor];
        _gloss.locations = @[@0, @0.35, @1];
        [_ball addSublayer:_gloss];
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(200, 200); }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat d = MIN(b.size.width, b.size.height), ball = d * 0.6;
    CGPoint center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    NoActions(^{
        self->_halo.bounds = CGRectMake(0, 0, d, d);
        self->_halo.position = center;
        self->_ball.bounds = CGRectMake(0, 0, ball, ball);
        self->_ball.position = center;
        self->_ball.cornerRadius = ball / 2;
        // Bigger than the ball so the spinning square always covers it.
        self->_core.bounds = CGRectMake(0, 0, ball * 1.5, ball * 1.5);
        self->_core.position = CGPointMake(ball / 2, ball / 2);
        self->_shade.frame = self->_ball.bounds;
        self->_gloss.frame = self->_ball.bounds;
    });
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && _wantsAnimation) [self startAnimating];
}

- (void)startAnimating {
    _wantsAnimation = YES;
    if ([MXDream reduceMotion]) return;
    [self stopAnimatingLayers];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0;
    spin.toValue = @(2 * M_PI);
    spin.duration = 5.5;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [_core addAnimation:spin forKey:@"spin"];
    [_halo addAnimation:Loop(@"transform.scale", @0.82, @1.08, 2.0) forKey:@"pulse"];
    [_halo addAnimation:Loop(@"opacity", @0.65, @1, 2.0) forKey:@"glow"];
    [_ball addAnimation:Loop(@"transform.scale", @0.96, @1.04, 2.0) forKey:@"breathe"];
}

- (void)stopAnimatingLayers {
    [_core removeAllAnimations];
    [_halo removeAllAnimations];
    [_ball removeAllAnimations];
}

- (void)stopAnimating {
    _wantsAnimation = NO;
    [self stopAnimatingLayers];
}

@end

#pragma mark - Toast

@implementation MXToast

+ (void)show:(NSString *)text in:(UIView *)view {
    if (!text.length || !view) return;
    static const NSInteger kToastTag = 0x4D58544F;
    [[view viewWithTag:kToastTag] removeFromSuperview];

    MXGlassView *toast = [[MXGlassView alloc] initWithCornerRadius:22];
    toast.tag = kToastTag;
    toast.userInteractionEnabled = NO;
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [MXDream rounded:15 weight:UIFontWeightSemibold];
    label.textColor = MXDream.text;
    label.numberOfLines = 4;
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [toast.contentView addSubview:label];
    // Long enough to read: about a second per 20 characters, 2.6 to 6 seconds.
    double seconds = MAX(2.6, MIN(6.0, text.length / 20.0));
    [view addSubview:toast];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:toast.contentView.topAnchor constant:12],
        [label.bottomAnchor constraintEqualToAnchor:toast.contentView.bottomAnchor constant:-12],
        [label.leadingAnchor constraintEqualToAnchor:toast.contentView.leadingAnchor constant:18],
        [label.trailingAnchor constraintEqualToAnchor:toast.contentView.trailingAnchor constant:-18],
        [toast.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [toast.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:6],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor constant:-48],
    ]];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);

    toast.alpha = 0;
    toast.transform = CGAffineTransformMakeTranslation(0, -24);
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.3 options:0 animations:^{
        toast.alpha = 1;
        toast.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!toast.superview) return;
            [UIView animateWithDuration:0.35 animations:^{
                toast.alpha = 0;
                toast.transform = CGAffineTransformMakeTranslation(0, -16);
            } completion:^(BOOL done) { [toast removeFromSuperview]; }];
        });
    }];
}

@end
