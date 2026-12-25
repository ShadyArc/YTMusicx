#import "MXTalkCard.h"
#import "MXDreamUI.h"
#import "MXPage.h"
#import "../AIPlaylist/YTMUSpoken.h"

// The last seconds of the voice, newest at the right.
@interface MXVoiceBars : UIView
- (void)add:(CGFloat)level;
@end
@implementation MXVoiceBars {
    NSMutableArray<NSNumber *> *_levels;
    CFTimeInterval _last;
    CGFloat _loudest; // since the last bar
}

static const CGFloat kBar = 3, kGap = 4;

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _levels = [NSMutableArray array];
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        self.userInteractionEnabled = NO;
        self.isAccessibilityElement = NO;
    }
    return self;
}

- (void)add:(CGFloat)level {
    _loudest = MAX(_loudest, level);
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _last < 0.07) return;
    _last = now;
    [_levels addObject:@(_loudest)];
    _loudest = 0;
    if (_levels.count > 200) [_levels removeObjectsInRange:NSMakeRange(0, 100)];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGSize s = self.bounds.size;
    NSInteger n = (NSInteger)floor((s.width + kGap) / (kBar + kGap)), have = (NSInteger)_levels.count;
    CGFloat x = (s.width - (n * (kBar + kGap) - kGap)) / 2;
    [MXDream.accent setFill];
    for (NSInteger i = 0; i < n; i++, x += kBar + kGap) {
        NSInteger at = have - n + i;
        CGFloat high = kBar + (at >= 0 ? _levels[at].doubleValue : 0) * (s.height - kBar);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, (s.height - high) / 2, kBar, high) cornerRadius:kBar / 2] fill];
    }
}
@end

@implementation MXTalkCard {
    NSString *_typed, *_said, *_standing; // _standing: the words that were there a moment ago
    UITextView *_words;
    MXVoiceBars *_bars;
    MXTap *_done;
    NSUInteger _turn;
}

static MXTap *Circle(NSString *symbol, BOOL white, NSString *what) {
    MXTap *t = [MXTap new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 16, UIImageSymbolWeightSemibold)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = white ? MXDream.night : MXDream.text;
    [t hold:icon top:0 side:0 bottom:0];
    t.backgroundColor = [UIColor colorWithWhite:1 alpha:white ? 1 : 0.14];
    t.layer.cornerRadius = 22;
    [t.widthAnchor constraintEqualToConstant:44].active = YES;
    [t.heightAnchor constraintEqualToConstant:44].active = YES;
    t.accessibilityLabel = what;
    return t;
}

- (instancetype)initWithTyped:(NSString *)typed solid:(BOOL)solid {
    if ((self = [super initWithFrame:CGRectZero])) {
        _typed = [typed copy] ?: @"";
        self.backgroundColor = solid ? [UIColor colorWithRed:0.2 green:0.19 blue:0.205 alpha:1] : [UIColor colorWithWhite:1 alpha:0.13];
        self.layer.cornerRadius = 12; // like the card it stands in for
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.5;
        self.layer.borderColor = MXDream.accent.CGColor;
        self.layer.shadowColor = MXDream.accent.CGColor;
        self.layer.shadowRadius = 20;
        self.layer.shadowOpacity = 0.4;
        self.layer.shadowOffset = CGSizeZero;

        _words = [UITextView new];
        _words.backgroundColor = [UIColor clearColor];
        _words.editable = _words.selectable = NO;
        _words.userInteractionEnabled = NO;
        _words.textContainerInset = UIEdgeInsetsMake(18, 18, 4, 18);
        _words.textContainer.lineFragmentPadding = 0;
        _bars = [MXVoiceBars new];
        MXTap *forget = Circle(@"xmark", NO, @"Forget it");
        _done = Circle(@"checkmark", YES, @"Done");
        __weak typeof(self) weakSelf = self;
        forget.onTap = ^{ if (weakSelf.onForget) weakSelf.onForget(); };
        _done.onTap = ^{ if (weakSelf.onDone) weakSelf.onDone(); };
        for (UIView *v in @[_words, forget, _bars, _done]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
        [NSLayoutConstraint activateConstraints:@[
            [_words.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_words.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_words.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_words.bottomAnchor constraintEqualToAnchor:forget.topAnchor constant:-6],
            [forget.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
            [forget.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],
            [_done.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
            [_done.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],
            [_bars.leadingAnchor constraintEqualToAnchor:forget.trailingAnchor constant:18],
            [_bars.trailingAnchor constraintEqualToAnchor:_done.leadingAnchor constant:-18],
            [_bars.centerYAnchor constraintEqualToAnchor:forget.centerYAnchor],
            [_bars.heightAnchor constraintEqualToConstant:36],
        ]];
        [self show];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:12].CGPath;
    [self toTheEnd];
}

// The newest words are always there to see.
- (void)toTheEnd {
    [_words layoutIfNeeded];
    _words.contentOffset = CGPointMake(0, MAX(0, _words.contentSize.height - _words.bounds.size.height));
}

- (BOOL)accessibilityPerformEscape { if (self.onForget) self.onForget(); return YES; }

- (void)showWords:(NSString *)heard {
    if ([heard isEqualToString:_said]) return;
    _standing = _said;
    _said = [heard copy];
    [self show];
    // Said a moment ago and not changed since: they stand too.
    NSUInteger turn = ++_turn;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MXTalkCard *me = weakSelf;
        if (!me || me->_turn != turn) return;
        me->_standing = me->_said;
        [me show];
    });
}

- (void)show {
    UIFont *font = [MXDream rounded:20 weight:UIFontWeightMedium];
    UIColor *dim = [UIColor colorWithWhite:1 alpha:0.5];
    if (!_said.length && !_typed.length) {
        _words.attributedText = [[NSAttributedString alloc] initWithString:@"Listening…" attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: dim}];
        return;
    }
    NSString *whole = [YTMUSpoken adding:_said to:_typed];
    NSUInteger unsure = _said.length - MIN(_said.length, [YTMUSpoken standing:_said since:_standing]);
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:whole attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: MXDream.text}];
    if (unsure && unsure <= whole.length) [text addAttribute:NSForegroundColorAttributeName value:dim range:NSMakeRange(whole.length - unsure, unsure)];
    _words.attributedText = text;
    [self toTheEnd];
}

- (void)showLevel:(CGFloat)level { [_bars add:level]; }

- (void)showEnding {
    _done.enabled = NO;
    _standing = _said;
    [self show];
    [UIView animateWithDuration:0.2 animations:^{ self->_done.alpha = 0.5; self->_bars.alpha = 0.35; }];
}

@end
