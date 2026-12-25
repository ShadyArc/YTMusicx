#import "MXChangesPage.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUUsual.h"

// A number with − and + on a card; for VoiceOver one thing to swipe up and down on.
@interface MXStepper : UIView
- (instancetype)initWithTitle:(NSString *)title says:(NSString *(^)(NSInteger value))says step:(NSInteger)step from:(NSInteger)lowest to:(NSInteger)highest value:(NSInteger)value changed:(void (^)(NSInteger value))changed;
@end

@implementation MXStepper {
    NSString *(^_says)(NSInteger);
    void (^_changed)(NSInteger);
    NSInteger _step, _lowest, _highest, _value;
    UILabel *_number;
    MXTap *_less, *_more;
}

static MXTap *Round(NSString *symbol) {
    MXTap *b = [MXTap new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 17, UIImageSymbolWeightMedium)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = MXDream.text;
    [b hold:icon top:0 side:0 bottom:0];
    [b.widthAnchor constraintEqualToConstant:44].active = YES;
    [b.heightAnchor constraintEqualToConstant:44].active = YES;
    return b;
}

- (instancetype)initWithTitle:(NSString *)title says:(NSString *(^)(NSInteger))says step:(NSInteger)step from:(NSInteger)lowest to:(NSInteger)highest value:(NSInteger)value changed:(void (^)(NSInteger))changed {
    if ((self = [super initWithFrame:CGRectZero])) {
        _says = [says copy]; _changed = [changed copy];
        _step = step; _lowest = lowest; _highest = highest; _value = value;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        UILabel *name = MXLabel(title, 16, UIFontWeightSemibold, MXDream.text);
        _number = MXLabel(nil, 16, UIFontWeightMedium, MXDream.text);
        _number.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
        _number.textAlignment = NSTextAlignmentCenter;
        _number.numberOfLines = 1;
        [_number.widthAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
        _less = Round(@"minus");
        _more = Round(@"plus");
        __weak typeof(self) weakSelf = self;
        _less.onTap = ^{ [weakSelf go:-1]; };
        _more.onTap = ^{ [weakSelf go:1]; };
        for (UIView *v in @[_number, _less, _more]) [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_number setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[name, _less, _number, _more]];
        line.alignment = UIStackViewAlignmentCenter;
        UIView *in = [UIView new];
        MXFill(line, in, 0, 0, 0);
        in.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:in];
        [NSLayoutConstraint activateConstraints:@[
            [in.topAnchor constraintEqualToAnchor:self.topAnchor constant:9], [in.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-9],
            [in.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16], [in.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        ]];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = title;
        self.accessibilityTraits = UIAccessibilityTraitAdjustable;
        [self show];
    }
    return self;
}

- (void)show {
    _number.text = _says(_value);
    self.accessibilityValue = _number.text;
    _less.enabled = _value > _lowest;
    _more.enabled = _value < _highest;
    _less.alpha = _less.enabled ? 1 : 0.3;
    _more.alpha = _more.enabled ? 1 : 0.3;
}

- (void)go:(NSInteger)way { // from 27, said in the ask box: to 25 or 30
    NSInteger to = way > 0 ? (_value / _step + 1) * _step : ((_value + _step - 1) / _step - 1) * _step;
    to = MAX(_lowest, MIN(_highest, to));
    if (to == _value) return;
    _value = to;
    [self show];
    _changed(_value);
}
- (void)accessibilityIncrement { [self go:1]; }
- (void)accessibilityDecrement { [self go:-1]; }

@end

@implementation MXNewPlaylistsPage {
    MXRow *_back;
}

- (NSString *)title { return @"New playlists"; }
- (BOOL)titled { return YES; }

- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self rebuild]; }

- (void)number:(NSString *)title says:(NSString *(^)(NSInteger))says step:(NSInteger)step from:(NSInteger)lowest to:(NSInteger)highest value:(NSInteger)value changed:(void (^)(NSInteger))changed {
    __weak typeof(self) weakSelf = self;
    [self.stack addArrangedSubview:MXInset([[MXStepper alloc] initWithTitle:title says:says step:step from:lowest to:highest value:value changed:^(NSInteger v) { changed(v); [weakSelf showBack]; }], 0, 16, 8)];
}

- (void)toggle:(NSString *)symbol title:(NSString *)title note:(NSString *)note on:(BOOL)on action:(SEL)action {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    row.end = MXSwitch(on, self, action);
    [self.stack addArrangedSubview:row];
}

- (void)fill {
    YTMUUsual *u = [YTMUUsual shared];
    __weak typeof(self) weakSelf = self;
    [self.stack addArrangedSubview:MXInset(MXLabel(@"Used when you don't say it yourself.", 15, UIFontWeightRegular, MXDream.secondaryText), 4, 20, 12)];
    [self number:@"Songs" says:^NSString *(NSInteger v) { return [NSString stringWithFormat:@"%ld", (long)v]; } step:5 from:5 to:100 value:u.songs changed:^(NSInteger v) { u.songs = v; }];
    [self number:@"New to you" says:^NSString *(NSInteger v) { return [NSString stringWithFormat:@"%ld%%", (long)v]; } step:10 from:10 to:100 value:lround(u.newShare * 100) changed:^(NSInteger v) { u.newShare = v / 100.0; }];
    [self number:@"Most by one artist" says:^NSString *(NSInteger v) { return v ? [NSString stringWithFormat:@"%ld", (long)v] : @"Auto"; } step:1 from:0 to:10 value:u.perArtist changed:^(NSInteger v) { u.perArtist = v; }];
    [self toggle:@"e.square" title:@"Explicit songs" note:@"Off: only clean ones" on:!u.clean action:@selector(explicitSwitched:)];
    [self toggle:@"music.mic" title:@"Remixes and live versions" note:@"Off: only when you ask for them" on:u.anyVersion action:@selector(versionsSwitched:)];
    [self toggle:@"waveform" title:@"Order them to mix well" note:@"Neighbours close in speed" on:!u.plainOrder action:@selector(orderSwitched:)];
    [self.stack addArrangedSubview:MXSectionHead(@"Who can see them", nil, nil)];
    [@[@"Only you", @"Anyone with the link", @"Everyone"] enumerateObjectsUsingBlock:^(NSString *who, NSUInteger i, BOOL *stop) {
        [self.stack addArrangedSubview:MXRadio(who, nil, u.whoSees == (YTMUWhoSees)i, ^{ u.whoSees = (YTMUWhoSees)i; [weakSelf rebuild]; })];
    }];
    [self.stack addArrangedSubview:MXInset(MXLabel(@"“New to you” counts when songs may come from everywhere. Playlists you have stay as they are.", 13, UIFontWeightRegular, MXDream.secondaryText), 10, 20, 6)];
    _back = [[MXRow alloc] initWithSymbol:@"arrow.counterclockwise" title:@"Put it all back" note:@"As Musicx comes"];
    _back.onTap = ^{ [u putBack]; [weakSelf rebuild]; [MXToast show:@"Back as Musicx comes" in:weakSelf.view]; };
    [self.stack addArrangedSubview:_back];
    [self showBack];
}

- (void)showBack { _back.hidden = ![YTMUUsual shared].changed; }

- (void)explicitSwitched:(UISwitch *)sw { [YTMUUsual shared].clean = !sw.on; [self showBack]; }
- (void)versionsSwitched:(UISwitch *)sw { [YTMUUsual shared].anyVersion = sw.on; [self showBack]; }
- (void)orderSwitched:(UISwitch *)sw { [YTMUUsual shared].plainOrder = !sw.on; [self showBack]; }

@end
