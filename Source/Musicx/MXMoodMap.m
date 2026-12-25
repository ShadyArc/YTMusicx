#import "MXLibraryTab.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAccountPage.h"

static const CGFloat kDot = 3, kEdge = 8; // a dot's radius; how far the outermost ones stay from the edge

@implementation MXMoodMap {
    NSArray<CAShapeLayer *> *_dots;  // of each corner
    CAShapeLayer *_cross;
    CALayer *_light;                 // behind the corner picked
    NSArray<MXTap *> *_corners;
    NSArray<UIView *> *_edges;       // "Full of energy", "Calm", "Sad", "Happy"
    NSArray<YTMUShelfSong *> *_songs;
    YTMUShelfCorner _picked;
    CGSize _drawn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    self.layer.cornerRadius = 12;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    [self.heightAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.73].active = YES;

    _light = [CALayer layer];
    _light.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06].CGColor;
    [self.layer addSublayer:_light];
    _cross = [CAShapeLayer layer];
    _cross.strokeColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    _cross.lineWidth = 1;
    [self.layer addSublayer:_cross];
    NSMutableArray *dots = [NSMutableArray array], *corners = [NSMutableArray array], *edges = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSInteger c = 0; c < 4; c++) {
        CAShapeLayer *l = [CAShapeLayer layer];
        [self.layer addSublayer:l];
        [dots addObject:l];
        MXTap *corner = [MXTap new];
        corner.onTap = ^{
            MXMoodMap *me = weakSelf;
            if (me && me->_picked != c && me.onPick) me.onPick((YTMUShelfCorner)c);
        };
        [self addSubview:corner];
        [corners addObject:corner];
    }
    for (NSString *text in @[@"Full of energy", @"Calm", @"Sad", @"Happy"]) {
        UILabel *l = [UILabel new];
        l.text = text;
        l.font = [MXDream fixedRounded:12.5 weight:UIFontWeightSemibold];
        l.textColor = [UIColor colorWithWhite:1 alpha:0.86];
        l.textAlignment = NSTextAlignmentCenter;
        l.backgroundColor = [UIColor colorWithRed:0.07 green:0.06 blue:0.075 alpha:0.62]; // readable over the dots
        l.layer.cornerRadius = 6;
        l.clipsToBounds = YES;
        l.isAccessibilityElement = NO; // the corners are named
        [self addSubview:l];
        [edges addObject:l];
    }
    _dots = dots; _corners = corners; _edges = edges;
    return self;
}

- (void)show:(NSArray<YTMUShelfSong *> *)songs picked:(YTMUShelfCorner)corner {
    _songs = [songs copy];
    _picked = corner;
    _drawn = CGSizeZero;
    NSUInteger counts[4] = {0, 0, 0, 0};
    for (YTMUShelfSong *s in songs) if (s.felt) counts[YTMUCornerOf(s.energy, s.happiness)]++;
    for (NSInteger c = 0; c < 4; c++) {
        MXTap *tap = _corners[c];
        tap.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", YTMUCornerName((YTMUShelfCorner)c), YTMUCounted(counts[c], @"song", @"songs")];
        tap.accessibilityTraits = UIAccessibilityTraitButton | (c == corner ? UIAccessibilityTraitSelected : 0);
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (CGSizeEqualToSize(size, _drawn) || size.width <= 0) return;
    _drawn = size;
    CGFloat w = size.width / 2, h = size.height / 2;
    CGMutablePathRef paths[4];
    for (int c = 0; c < 4; c++) paths[c] = CGPathCreateMutable();
    for (YTMUShelfSong *s in _songs) {
        if (!s.felt) continue;
        CGFloat x = kEdge + s.happiness * (size.width - 2 * kEdge), y = kEdge + (1 - s.energy) * (size.height - 2 * kEdge);
        CGPathAddEllipseInRect(paths[YTMUCornerOf(s.energy, s.happiness)], NULL, CGRectMake(x - kDot, y - kDot, 2 * kDot, 2 * kDot));
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSInteger c = 0; c < 4; c++) {
        CGRect corner = CGRectMake(c % 2 * w, c / 2 * h, w, h);
        _corners[c].frame = corner;
        if (c == _picked) _light.frame = corner;
        _dots[c].fillColor = MXDream.accent.CGColor;
        _dots[c].opacity = c == _picked ? 1 : 0.36;
        _dots[c].path = paths[c];
        CGPathRelease(paths[c]);
    }
    UIBezierPath *cross = [UIBezierPath bezierPath];
    [cross moveToPoint:CGPointMake(w, 0)]; [cross addLineToPoint:CGPointMake(w, size.height)];
    [cross moveToPoint:CGPointMake(0, h)]; [cross addLineToPoint:CGPointMake(size.width, h)];
    _cross.path = cross.CGPath;
    [CATransaction commit];
    NSArray<NSValue *> *middles = @[@(CGPointMake(w, 18)), @(CGPointMake(w, size.height - 18)), @(CGPointMake(0, h)), @(CGPointMake(size.width, h))];
    for (NSUInteger i = 0; i < 4; i++) {
        UIView *l = _edges[i];
        CGSize fits = [l sizeThatFits:CGSizeMake(200, 40)];
        fits = CGSizeMake(ceil(fits.width) + 12, ceil(fits.height) + 6);
        CGPoint at = middles[i].CGPointValue;
        if (i == 2) at.x = 6 + fits.width / 2;
        if (i == 3) at.x = size.width - 6 - fits.width / 2;
        l.frame = CGRectMake(round(at.x - fits.width / 2), round(at.y - fits.height / 2), fits.width, fits.height);
    }
}

@end
