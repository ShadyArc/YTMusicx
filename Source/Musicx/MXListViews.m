#import "MXListViews.h"
#import "../AIPlaylist/YTMUSongChecks.h"

static UIColor *White(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

static UIImageView *Icon(NSString *symbol, CGFloat size, UIImageSymbolWeight weight, UIColor *color) {
    UIImageView *v = [[UIImageView alloc] initWithImage:MXSymbol(symbol, size, weight)];
    v.contentMode = UIViewContentModeCenter;
    v.tintColor = color;
    return v;
}

static void Tight(UIView *view) {
    [view setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
}

#pragma mark - Songs

NSString *MXSongNote(YTMUPlaylistItem *item) {
    YTMUSongFeatures *f = item.features;
    NSString *artist = f.artist.length ? f.artist : item.track.artist;
    double tempo = [f tempo];
    if (tempo <= 0) return artist ?: @"";
    NSString *bpm = [NSString stringWithFormat:@"%d BPM", (int)llround(tempo)];
    return artist.length ? [NSString stringWithFormat:@"%@ · %@", artist, bpm] : bpm;
}

static UIImage *NewBadge(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *look = @{NSFontAttributeName: [MXDream fixedRounded:11 weight:UIFontWeightBold], NSForegroundColorAttributeName: MXDream.text};
        CGSize text = [@"New" sizeWithAttributes:look], size = CGSizeMake(ceil(text.width) + 11, 17);
        image = [[[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [White(0.2) setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:4] fill];
            [@"New" drawAtPoint:CGPointMake((size.width - text.width) / 2, (size.height - text.height) / 2) withAttributes:look];
        }] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    });
    return image;
}

NSAttributedString *MXNoteOfNew(NSString *note, BOOL isNew) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    if (isNew) {
        NSTextAttachment *badge = [NSTextAttachment new];
        badge.image = NewBadge();
        badge.bounds = CGRectMake(0, -3.5, badge.image.size.width, badge.image.size.height);
        [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:badge]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
    }
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:note ?: @""]];
    return out;
}

UIView *MXSongHead(YTMUPlaylistItem *item) {
    MXPicture *art = [[MXPicture alloc] initWithSide:52 round:NO];
    [art showSong:item.track.videoId];
    UILabel *title = MXLabel(item.track.title, 17, UIFontWeightSemibold, MXDream.text), *note = MXLabel(nil, 14.5, UIFontWeightRegular, MXDream.secondaryText);
    title.numberOfLines = 2;
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    note.attributedText = MXNoteOfNew(MXSongNote(item), item.discovery);
    note.numberOfLines = 2;
    note.accessibilityLabel = MXSongNote(item);
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[title, note]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[art, texts]];
    line.spacing = 13;
    line.alignment = UIStackViewAlignmentCenter;
    return MXInset(line, 4, 16, 12);
}

@implementation MXListCell {
    MXPicture *_art;
    UILabel *_title, *_note;
    UIImageView *_tick, *_lock, *_mark;
    MXTap *_more;
    UIStackView *_texts;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.selectedBackgroundView = [UIView new];
        self.selectedBackgroundView.backgroundColor = White(0.08);
        self.backgroundView = [UIView new];
        _tick = Icon(@"circle", 22, UIImageSymbolWeightRegular, MXDream.tertiaryText);
        [_tick.widthAnchor constraintEqualToConstant:28].active = YES;
        _art = [[MXPicture alloc] initWithSide:48 round:NO];
        _title = MXLabel(nil, 16, UIFontWeightMedium, MXDream.text);
        _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _title.numberOfLines = _note.numberOfLines = 1;
        _texts = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _note]];
        _texts.axis = UILayoutConstraintAxisVertical;
        _texts.spacing = 2;
        _texts.isAccessibilityElement = YES;
        [_texts setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
        [_texts setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        _lock = Icon(@"lock", 16, UIImageSymbolWeightMedium, MXDream.accent);
        _mark = Icon(nil, 18, UIImageSymbolWeightMedium, MXDream.text);
        [_mark.widthAnchor constraintEqualToConstant:32].active = YES;
        _more = MXDots(nil, nil);
        for (UIView *v in @[_tick, _lock, _mark, _more]) Tight(v);
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[_tick, _art, _texts, _lock, _mark, _more]];
        line.alignment = UIStackViewAlignmentCenter;
        line.spacing = 13;
        [line setCustomSpacing:4 afterView:_lock];
        [line setCustomSpacing:4 afterView:_texts];
        line.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:line];
        NSLayoutConstraint *low = [line.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6];
        low.priority = 999;
        [NSLayoutConstraint activateConstraints:@[
            low,
            [line.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6],
            [line.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [line.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-6],
        ]];
    }
    return self;
}

- (void)song:(NSString *)videoId title:(NSString *)title note:(NSString *)note isNew:(BOOL)isNew held:(BOOL)held {
    [_art showSong:videoId];
    _title.text = title;
    _note.attributedText = MXNoteOfNew(note, isNew);
    _lock.hidden = !held;
    _tick.hidden = _mark.hidden = _more.hidden = YES;
    _more.onTap = nil;
    _texts.accessibilityLabel = [NSString stringWithFormat:@"%@, %@%@%@", title ?: @"", note ?: @"", isNew ? @", new to you" : @"", held ? @", kept" : @""];
    _texts.accessibilityTraits = UIAccessibilityTraitButton;
    _texts.accessibilityHint = nil;
}

- (void)show:(YTMUPlaylistItem *)item more:(void (^)(void))more {
    [self song:item.track.videoId title:item.track.title note:MXSongNote(item) isNew:item.discovery held:item.held];
    _more.hidden = NO;
    _more.onTap = more;
    _more.accessibilityLabel = [@"More for " stringByAppendingString:item.track.title ?: @"this song"];
    _texts.accessibilityHint = @"Double tap to play it";
}

- (void)show:(YTMUPlaylistItem *)item picked:(BOOL)picked {
    [self song:item.track.videoId title:item.track.title note:MXSongNote(item) isNew:item.discovery held:item.held];
    _tick.hidden = NO;
    _tick.image = MXSymbol(picked ? @"checkmark.circle.fill" : @"circle", 22, UIImageSymbolWeightRegular);
    _tick.tintColor = picked ? [UIColor whiteColor] : MXDream.tertiaryText;
    if (picked) _texts.accessibilityTraits |= UIAccessibilityTraitSelected;
}

- (void)showSong:(NSString *)videoId title:(NSString *)title note:(NSString *)note isNew:(BOOL)isNew mark:(NSString *)symbol saying:(NSString *)what {
    [self song:videoId title:title note:note isNew:isNew held:NO];
    _mark.hidden = NO;
    _mark.image = MXSymbol(symbol, 18, UIImageSymbolWeightMedium);
    _texts.accessibilityHint = what;
}

- (void)setFresh:(BOOL)fresh {
    _fresh = fresh;
    self.backgroundView.backgroundColor = fresh ? White(0.09) : [UIColor clearColor];
}

@end

#pragma mark - Flow

NSString *MXShapeName(NSString *arc) {
    return @{@"peak": @"Peak in the middle", @"build": @"Build up", @"winddown": @"Wind down", @"waves": @"Waves"}[arc ?: @""] ?: @"Steady";
}

static double Shape(NSString *arc, double t) {
    if ([arc isEqualToString:@"peak"]) return exp(-pow((t - 0.5) / 0.19, 2));
    if ([arc isEqualToString:@"build"]) return t * t * (3 - 2 * t);
    if ([arc isEqualToString:@"winddown"]) return 1 - t * t * (3 - 2 * t);
    if ([arc isEqualToString:@"waves"]) return 0.5 - 0.5 * cos(t * 4.6 * M_PI);
    return 0.5;
}

UIView *MXShapeIcon(NSString *arc) {
    CGSize size = CGSizeMake(56, 26);
    UIImage *image = [[[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *line = [UIBezierPath bezierPath];
        for (int i = 0; i <= 48; i++) {
            CGPoint p = CGPointMake(2 + (size.width - 4) * i / 48.0, size.height - 3 - (size.height - 6) * Shape(arc, i / 48.0));
            if (i) [line addLineToPoint:p]; else [line moveToPoint:p];
        }
        line.lineWidth = 2.6;
        line.lineCapStyle = kCGLineCapRound;
        line.lineJoinStyle = kCGLineJoinRound;
        [[UIColor blackColor] setStroke];
        [line stroke];
    }] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImageView *v = [[UIImageView alloc] initWithImage:image];
    v.tintColor = MXDream.accent;
    v.contentMode = UIViewContentModeCenter;
    [v.widthAnchor constraintEqualToConstant:size.width].active = YES;
    [v.heightAnchor constraintEqualToConstant:36].active = YES;
    return v;
}

@implementation MXFlowLine {
    NSArray<NSNumber *> *_high; // 0 to 1
    NSArray<NSNumber *> *_held;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 84); }

- (void)show:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableArray<NSNumber *> *each = [NSMutableArray array], *held = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) { [each addObject:@(MAX(0, MIN(1, YTMUEnergyOf(it.features))))]; [held addObject:@(it.held)]; }
    [self showLevels:each];
    _held = held;
}

- (void)showLevels:(NSArray<NSNumber *> *)each {
    NSUInteger n = each.count;
    NSMutableArray<NSNumber *> *high = [NSMutableArray array];
    // Softened by the songs beside it, so the way it goes shows; steady music stays flat.
    double least = 1, most = 0;
    for (NSUInteger i = 0; i < n; i++) {
        double before = each[i ? i - 1 : i].doubleValue, after = each[i + 1 < n ? i + 1 : i].doubleValue, v = 0.25 * before + 0.5 * each[i].doubleValue + 0.25 * after;
        [high addObject:@(v)];
        least = MIN(least, v);
        most = MAX(most, v);
    }
    double spread = MAX(0.4, most - least), from = (least + most) / 2 - spread / 2;
    for (NSUInteger i = 0; i < n; i++) high[i] = @((high[i].doubleValue - from) / spread);
    _high = high;
    _held = nil;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    NSUInteger n = _high.count;
    if (!n) return;
    CGFloat side = 7, top = 8, tall = self.bounds.size.height - top - 14, wide = self.bounds.size.width - side * 2;
    CGPoint (^at)(NSInteger) = ^CGPoint(NSInteger i) {
        NSUInteger k = (NSUInteger)MAX(0, MIN(i, (NSInteger)n - 1));
        return CGPointMake(side + (n > 1 ? wide * k / (n - 1) : wide / 2), top + tall * (1 - self->_high[k].doubleValue));
    };
    UIBezierPath *line = [UIBezierPath bezierPath];
    [line moveToPoint:at(0)];
    for (NSInteger i = 0; i + 1 < (NSInteger)n; i++) {
        CGPoint a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2);
        [line addCurveToPoint:c controlPoint1:CGPointMake(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6) controlPoint2:CGPointMake(c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6)];
    }
    UIColor *color = MXDream.accent;
    if (n > 1) {
        UIBezierPath *under = [line copy];
        [under addLineToPoint:CGPointMake(at((NSInteger)n - 1).x, self.bounds.size.height)];
        [under addLineToPoint:CGPointMake(at(0).x, self.bounds.size.height)];
        [under closePath];
        [[color colorWithAlphaComponent:0.2] setFill];
        [under fill];
        line.lineWidth = 2.4;
        [color setStroke];
        [line stroke];
    }
    // A dot for each song, as long as they stay apart.
    BOOL dots = n == 1 || wide / (n - 1) >= 9;
    [[UIColor whiteColor] setFill];
    for (NSUInteger i = 0; i < n; i++) {
        BOOL held = i < _held.count && _held[i].boolValue;
        if (!dots && !held) continue;
        CGPoint p = at((NSInteger)i);
        CGFloat r = held ? 5.2 : 3;
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - r, p.y - r, r * 2, r * 2)] fill];
    }
}

@end

#pragma mark - Buttons

static const NSInteger kActIcon = 41, kActName = 42;

MXTap *MXAct(NSString *symbol, NSString *name, BOOL main, void (^tapped)(void)) {
    CGFloat side = main ? 64 : 48;
    UIView *circle = [UIView new];
    circle.backgroundColor = main ? [UIColor whiteColor] : White(0.12);
    circle.layer.cornerRadius = side / 2;
    UIImageView *icon = Icon(symbol, main ? 26 : 19, main ? UIImageSymbolWeightBold : UIImageSymbolWeightMedium, main ? MXDream.night : MXDream.text);
    icon.tag = kActIcon;
    MXFill(icon, circle, 0, 0, 0);
    circle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = MXLabel(name, 13, UIFontWeightMedium, White(0.85));
    label.font = [MXDream fixedRounded:13 weight:UIFontWeightMedium];
    label.numberOfLines = 1;
    label.textAlignment = NSTextAlignmentCenter;
    label.tag = kActName;
    label.hidden = main;
    UIStackView *both = [[UIStackView alloc] initWithArrangedSubviews:@[circle, label]];
    both.axis = UILayoutConstraintAxisVertical;
    both.alignment = UIStackViewAlignmentCenter;
    both.spacing = 7;
    MXTap *act = [MXTap new];
    [act hold:both top:0 side:0 bottom:0];
    [NSLayoutConstraint activateConstraints:@[
        [circle.widthAnchor constraintEqualToConstant:side],
        [circle.heightAnchor constraintEqualToConstant:side],
        [act.widthAnchor constraintGreaterThanOrEqualToConstant:side],
    ]];
    act.accessibilityLabel = name;
    act.onTap = tapped;
    return act;
}

void MXSetAct(MXTap *act, NSString *symbol, NSString *name) {
    UIImageView *icon = [act viewWithTag:kActIcon];
    icon.image = MXSymbol(symbol, 19, UIImageSymbolWeightMedium);
    ((UILabel *)[act viewWithTag:kActName]).text = act.accessibilityLabel = name;
}

#pragma mark - The field

@interface MXChangeField () <UITextViewDelegate>
@end

@implementation MXChangeField {
    UITextView *_field;
    UILabel *_hintLabel;
    MXTap *_button;
    UIImageView *_icon;
    UIActivityIndicatorView *_spinner;
    NSLayoutConstraint *_high;
}

- (void)startTyping { [_field becomeFirstResponder]; }

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.17 green:0.155 blue:0.18 alpha:1];
        self.layer.cornerRadius = 26;
        _field = [UITextView new];
        _field.backgroundColor = [UIColor clearColor];
        _field.textColor = MXDream.text;
        _field.tintColor = MXDream.accent;
        _field.font = [MXDream fixedRounded:17 weight:UIFontWeightRegular];
        _field.keyboardAppearance = UIKeyboardAppearanceDark;
        _field.returnKeyType = UIReturnKeySend;
        _field.enablesReturnKeyAutomatically = YES;
        _field.textContainerInset = UIEdgeInsetsMake(15, 0, 15, 0);
        _field.textContainer.lineFragmentPadding = 0;
        _field.delegate = self;
        _hintLabel = MXLabel(nil, 17, UIFontWeightRegular, White(0.62));
        _hintLabel.font = _field.font;
        _hintLabel.numberOfLines = 1;
        _hintLabel.isAccessibilityElement = NO;
        _icon = Icon(@"mic.fill", 17, UIImageSymbolWeightSemibold, MXDream.night);
        _button = [MXTap new];
        [_button hold:_icon top:0 side:0 bottom:0];
        _button.backgroundColor = [UIColor whiteColor];
        _button.layer.cornerRadius = 20;
        __weak typeof(self) weakSelf = self;
        _button.onTap = ^{ [weakSelf tapped]; };
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.color = MXDream.text;
        _progress = [MXProgressBar new];
        _progress.hidden = YES;
        for (UIView *v in @[_field, _hintLabel, _button, _spinner, _progress]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
        _high = [_field.heightAnchor constraintEqualToConstant:52];
        [NSLayoutConstraint activateConstraints:@[
            _high,
            [_field.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_field.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_field.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:20],
            [_field.trailingAnchor constraintEqualToAnchor:_button.leadingAnchor constant:-10],
            [_hintLabel.leadingAnchor constraintEqualToAnchor:_field.leadingAnchor],
            [_hintLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_field.trailingAnchor],
            [_hintLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_button.widthAnchor constraintEqualToConstant:40],
            [_button.heightAnchor constraintEqualToConstant:40],
            [_button.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [_button.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
            [_spinner.centerXAnchor constraintEqualToAnchor:_button.centerXAnchor],
            [_spinner.centerYAnchor constraintEqualToAnchor:_button.centerYAnchor],
            [_progress.leadingAnchor constraintEqualToAnchor:_field.leadingAnchor],
            [_progress.trailingAnchor constraintEqualToAnchor:_field.trailingAnchor],
            [_progress.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-7],
            [_progress.heightAnchor constraintEqualToConstant:3],
        ]];
        [self changed];
    }
    return self;
}

- (NSString *)text { return _field.text; }
- (void)setText:(NSString *)text { _field.text = text; [self changed]; }
- (NSString *)hint { return _hintLabel.text; }
- (void)setHint:(NSString *)hint { _hintLabel.text = _field.accessibilityLabel = hint; }
- (void)setOnTalk:(void (^)(void))onTalk { _onTalk = [onTalk copy]; [self changed]; }

- (NSString *)said { return [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }

- (void)changed {
    BOOL some = [self said].length > 0, talk = !some && self.onTalk;
    _hintLabel.hidden = _field.text.length > 0;
    _icon.image = MXSymbol(talk ? @"mic.fill" : @"arrow.up", 17, UIImageSymbolWeightSemibold);
    _button.accessibilityLabel = talk ? @"Say a change" : @"Make this change";
    _button.hidden = self.working || (!some && !talk);
    [self fit];
}

- (void)fit {
    CGFloat wide = _field.bounds.size.width;
    CGFloat need = wide > 0 && _field.text.length ? ceil([_field sizeThatFits:CGSizeMake(wide, CGFLOAT_MAX)].height) : 52, high = MAX(52, MIN(need, 124));
    _field.scrollEnabled = need > 124;
    if (fabs(_high.constant - high) > 0.5) _high.constant = high;
}

- (void)layoutSubviews { [super layoutSubviews]; [self fit]; }

- (void)setWorking:(BOOL)working {
    _working = working;
    if (working) [_spinner startAnimating]; else [_spinner stopAnimating];
    _field.editable = !working;
    _progress.hidden = !working;
    if (working) [_progress reset];
    [self changed];
}

- (void)tapped {
    NSString *text = [self said];
    if (text.length) { if (self.onSend) self.onSend(text); }
    else if (self.onTalk) self.onTalk();
}

- (void)textViewDidChange:(UITextView *)textView { [self changed]; }
- (void)textViewDidBeginEditing:(UITextView *)textView { if (self.onTyping) self.onTyping(YES); }
- (void)textViewDidEndEditing:(UITextView *)textView { if (self.onTyping) self.onTyping(NO); }

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (![text isEqualToString:@"\n"]) return YES;
    if ([self said].length && self.onSend) self.onSend([self said]);
    return NO;
}

@end

#pragma mark - What was done

@implementation MXUndoToast

static const NSInteger kUndoToast = 0x4D585544;

+ (void)hideIn:(UIView *)view {
    UIView *old = [view viewWithTag:kUndoToast];
    old.tag = 0;
    [UIView animateWithDuration:0.2 animations:^{ old.alpha = 0; } completion:^(BOOL done) { [old removeFromSuperview]; }];
}

+ (void)show:(NSString *)text in:(UIView *)view above:(UIView *)below undo:(void (^)(void))undo {
    if (!text.length || !view) return;
    UIView *old = [view viewWithTag:kUndoToast];
    [old removeFromSuperview];
    UIView *toast = [UIView new];
    toast.tag = kUndoToast;
    toast.backgroundColor = [UIColor colorWithRed:0.953 green:0.933 blue:0.953 alpha:1];
    toast.layer.cornerRadius = 12;
    toast.layer.cornerCurve = kCACornerCurveContinuous;
    toast.layer.shadowOpacity = 0.5;
    toast.layer.shadowRadius = 14;
    toast.layer.shadowOffset = CGSizeMake(0, 6);
    UILabel *label = MXLabel(text, 14.5, UIFontWeightMedium, [UIColor colorWithRed:0.08 green:0.063 blue:0.08 alpha:1]);
    label.numberOfLines = 3;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[label]];
    line.alignment = UIStackViewAlignmentCenter;
    line.spacing = 6;
    __weak UIView *weakView = view;
    if (undo) {
        MXTap *button = [MXTap new];
        UILabel *name = MXLabel(@"Undo", 14.5, UIFontWeightBold, MXDream.control);
        name.numberOfLines = 1;
        [button hold:name top:13 side:12 bottom:13];
        button.accessibilityLabel = @"Undo";
        button.onTap = ^{ [MXUndoToast hideIn:weakView]; undo(); };
        Tight(button);
        [line addArrangedSubview:button];
    } else [label.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [toast addSubview:line];
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:toast];
    UILayoutGuide *safe = view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [toast.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-24];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [toast.widthAnchor constraintLessThanOrEqualToConstant:616],
        [toast.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [toast.bottomAnchor constraintEqualToAnchor:below ? below.topAnchor : safe.bottomAnchor constant:-10],
        [line.topAnchor constraintEqualToAnchor:toast.topAnchor constant:2],
        [line.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-2],
        [line.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:16],
        [line.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:undo ? -4 : -16],
    ]];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
    toast.alpha = 0;
    toast.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        toast.alpha = 1;
        toast.transform = CGAffineTransformIdentity;
    } completion:nil];
    double seconds = MAX(undo ? 5 : 3, MIN(7, text.length / 18.0));
    __weak UIView *weakToast = toast;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakToast.superview && weakToast.tag == kUndoToast) [MXUndoToast hideIn:weakView];
    });
}

@end
