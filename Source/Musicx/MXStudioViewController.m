#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXSettingsController.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

typedef NS_ENUM(NSInteger, MXStudioState) {
    MXStudioStateCompose,
    MXStudioStateDreaming,
    MXStudioStateResult,
};

#pragma mark - Words

// Chip title, then the request it writes.
static NSArray<NSArray<NSString *> *> *Vibes(void) {
    return @[@[@"🌙  Late night drive", @"late night drive, moody synths, steady energy"],
             @[@"☔️  Rainy day", @"rainy day, soft and cozy, nothing too upbeat"],
             @[@"🔥  Gym energy", @"high energy workout songs, hype and fast"],
             @[@"📚  Deep focus", @"calm instrumental music to focus and study"],
             @[@"🌅  Golden hour", @"golden hour, warm and dreamy, feel good"],
             @[@"💔  In my feels", @"sad songs for when I'm in my feels"],
             @[@"🪩  Party", @"party songs, danceable and upbeat"],
             @[@"✨  Songs like…", @"songs like "]];
}

static NSArray<NSArray<NSString *> *> *Refinements(void) {
    return @[@[@"⚡️ More upbeat", @"more upbeat"], @[@"🌙 Calmer", @"calmer"], @[@"☀️ Happier", @"happier"],
             @[@"🌧 Moodier", @"moodier"], @[@"🧭 New finds", @"more new finds"], @[@"➕ Longer", @"longer"],
             @[@"➖ Shorter", @"shorter"]];
}

// Shown in the empty prompt, one after another.
static NSArray<NSString *> *Examples(void) {
    return @[@"rainy sunday morning, soft and warm…", @"songs like Blinding Lights", @"edm from my history for the gym",
             @"chill english songs from my liked songs", @"late night drive, moody synths", @"happy 2000s throwbacks, nothing too slow",
             @"focus music without lyrics"];
}

static NSArray<NSString *> *Surprises(void) {
    return @[@"sunday morning coffee, soft acoustic and warm", @"night swim, dreamy and floaty", @"main character energy, upbeat and confident",
             @"90s and 2000s throwbacks that still slap", @"cozy rainy evening, lo-fi and mellow", @"road trip singalongs, happy and loud",
             @"heartbreak but make it danceable", @"songs like Blinding Lights", @"stargazing, slow and spacey", @"sunset on the beach, warm and easy"];
}

static NSString *Ordinal(NSUInteger n) {
    NSUInteger m100 = n % 100, m10 = n % 10;
    NSString *suffix = (m100 >= 11 && m100 <= 13) ? @"th" : m10 == 1 ? @"st" : m10 == 2 ? @"nd" : m10 == 3 ? @"rd" : @"th";
    return [NSString stringWithFormat:@"%lu%@", (unsigned long)n, suffix];
}

static NSString *Trimmed(NSString *s) {
    return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *Capitalized(NSString *s) {
    return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s;
}

static UILabel *Label(NSString *text, UIFont *font, UIColor *color) {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = font;
    l.textColor = color;
    return l;
}

static UILabel *SectionHeader(NSString *text) {
    UILabel *l = [UILabel new];
    l.attributedText = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:12 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.tertiaryText, NSKernAttributeName: @2}];
    l.accessibilityTraits = UIAccessibilityTraitHeader;
    return l;
}

#pragma mark - Artwork

static NSCache<NSString *, UIImage *> *ArtCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 400; });
    return cache;
}

static UIImage *ArtPlaceholder(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56)];
        image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[(id)[MXDream.lavender colorWithAlphaComponent:0.55].CGColor, (id)[MXDream.sky colorWithAlphaComponent:0.35].CGColor];
            CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
            CGContextDrawLinearGradient(ctx.CGContext, g, CGPointZero, CGPointMake(56, 56), 0);
            CGGradientRelease(g);
            CGColorSpaceRelease(space);
            UIImage *note = [[UIImage systemImageNamed:@"music.note" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold]]
                             imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.85] renderingMode:UIImageRenderingModeAlwaysOriginal];
            CGSize s = note.size;
            [note drawInRect:CGRectMake((56 - s.width) / 2, (56 - s.height) / 2, s.width, s.height)];
        }];
    });
    return image;
}

// YouTube's thumbnails are 16:9 with the album art in the middle: keep the middle square.
static UIImage *SquareArt(UIImage *image) {
    CGSize s = image.size;
    CGFloat side = MIN(s.width, s.height);
    if (side <= 0) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 2;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56) format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGFloat k = 56 / side;
        [image drawInRect:CGRectMake(-(s.width - side) / 2 * k, -(s.height - side) / 2 * k, s.width * k, s.height * k)];
    }];
}

#pragma mark - Track cell

@interface MXTrackCell : UITableViewCell
- (void)configureWith:(YTMUPlaylistItem *)item index:(NSUInteger)index;
@end

@implementation MXTrackCell {
    UIView *_card;
    UILabel *_number, *_title, *_artist, *_meta, *_badge;
    UIImageView *_art;
    UIView *_energyTrack;
    CAGradientLayer *_energyFill;
    double _energy;
    NSString *_videoId;
    NSURLSessionDataTask *_task;
}

static const CGFloat kEnergyWidth = 40, kEnergyHeight = 4;

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _card = [UIView new];
        _card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
        _card.layer.cornerRadius = 18;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.layer.borderWidth = 1;
        _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
        _card.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_card];

        _number = Label(nil, [MXDream fixedRounded:13 weight:UIFontWeightBold], MXDream.tertiaryText);
        _number.textAlignment = NSTextAlignmentCenter;
        _art = [UIImageView new];
        _art.contentMode = UIViewContentModeScaleAspectFill;
        _art.clipsToBounds = YES;
        _art.layer.cornerRadius = 10;
        _art.layer.cornerCurve = kCACornerCurveContinuous;
        _title = Label(nil, [MXDream rounded:16 weight:UIFontWeightSemibold], MXDream.text);
        _artist = Label(nil, [MXDream rounded:14 weight:UIFontWeightRegular], MXDream.secondaryText);
        _meta = Label(nil, [MXDream fixedRounded:12 weight:UIFontWeightMedium], MXDream.tertiaryText);
        _meta.textAlignment = NSTextAlignmentRight;
        _badge = Label(nil, [MXDream fixedRounded:11 weight:UIFontWeightHeavy], MXDream.pink);
        _energyTrack = [UIView new];
        _energyTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        _energyTrack.layer.cornerRadius = 2;
        _energyTrack.clipsToBounds = YES;
        _energyFill = [CAGradientLayer layer];
        _energyFill.colors = [MXDream accentCGColors];
        _energyFill.startPoint = CGPointMake(0, 0.5);
        _energyFill.endPoint = CGPointMake(1, 0.5);
        _energyFill.cornerRadius = 2;
        [_energyTrack.layer addSublayer:_energyFill];

        UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _artist]];
        texts.axis = UILayoutConstraintAxisVertical;
        texts.spacing = 2;
        UIStackView *side = [[UIStackView alloc] initWithArrangedSubviews:@[_badge, _meta, _energyTrack]];
        side.axis = UILayoutConstraintAxisVertical;
        side.alignment = UIStackViewAlignmentTrailing;
        side.spacing = 5;
        for (UIView *v in @[_number, _art, texts, side]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [_card addSubview:v];
        }
        [side setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [side setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [texts setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        [NSLayoutConstraint activateConstraints:@[
            [_card.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:4],
            [_card.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-4],
            [_card.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_card.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [_card.heightAnchor constraintGreaterThanOrEqualToConstant:70],
            [_number.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:6],
            [_number.widthAnchor constraintEqualToConstant:26],
            [_number.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_art.leadingAnchor constraintEqualToAnchor:_number.trailingAnchor constant:4],
            [_art.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_art.widthAnchor constraintEqualToConstant:50],
            [_art.heightAnchor constraintEqualToConstant:50],
            [texts.leadingAnchor constraintEqualToAnchor:_art.trailingAnchor constant:12],
            [texts.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [texts.topAnchor constraintGreaterThanOrEqualToAnchor:_card.topAnchor constant:10],
            [texts.trailingAnchor constraintLessThanOrEqualToAnchor:side.leadingAnchor constant:-10],
            [side.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-14],
            [side.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_energyTrack.widthAnchor constraintEqualToConstant:kEnergyWidth],
            [_energyTrack.heightAnchor constraintEqualToConstant:kEnergyHeight],
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_task cancel];
    _task = nil;
}

- (void)configureWith:(YTMUPlaylistItem *)item index:(NSUInteger)index {
    YTMUSongFeatures *f = item.features;
    NSString *artist = f.artist.length ? f.artist : item.track.artist;
    _number.text = [NSString stringWithFormat:@"%lu", (unsigned long)index + 1];
    _title.text = item.track.title;
    _artist.text = artist;

    NSMutableArray *meta = [NSMutableArray array];
    if (f.bpm > 0) [meta addObject:[NSString stringWithFormat:@"%d BPM", (int)llround(f.bpm)]];
    if (f.year > 0) [meta addObject:[NSString stringWithFormat:@"%ld", (long)f.year]];
    _meta.text = [meta componentsJoinedByString:@" · "];
    _meta.hidden = meta.count == 0;
    if (item.discovery) { _badge.text = @"✦ NEW"; _badge.textColor = MXDream.pink; _badge.hidden = NO; }
    else if ([item.track.source isEqualToString:@"liked"]) { _badge.text = @"♥ LIKED"; _badge.textColor = MXDream.lavender; _badge.hidden = NO; }
    else _badge.hidden = YES;
    _energy = MAX(0, MIN(1, f.energy));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _energyFill.frame = CGRectMake(0, 0, MAX(kEnergyHeight, kEnergyWidth * _energy), kEnergyHeight);
    [CATransaction commit];
    _energyTrack.accessibilityElementsHidden = YES;

    self.isAccessibilityElement = YES;
    self.accessibilityLabel = [NSString stringWithFormat:@"%lu. %@%@%@", (unsigned long)index + 1, item.track.title ?: @"",
                               artist.length ? [@", " stringByAppendingString:artist] : @"", item.discovery ? @", new find" : @""];
    [self loadArt:item.track.videoId];
}

- (void)loadArt:(NSString *)videoId {
    _videoId = videoId;
    UIImage *cached = videoId ? [ArtCache() objectForKey:videoId] : nil;
    _art.image = cached ?: ArtPlaceholder();
    if (cached || !videoId.length) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/mqdefault.jpg", videoId]];
    if (!url) return;
    __weak typeof(self) weakSelf = self;
    _task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data ? SquareArt([UIImage imageWithData:data] ?: [UIImage new]) : nil;
        if (!image) return;
        [ArtCache() setObject:image forKey:videoId];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXTrackCell *cell = weakSelf;
            if (!cell || ![cell->_videoId isEqualToString:videoId]) return;
            [UIView transitionWithView:cell->_art duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ cell->_art.image = image; } completion:nil];
        });
    }];
    [_task resume];
}

@end

#pragma mark - Small controls

// A tappable glass row (recent requests).
@interface MXPressRow : UIControl
@property (nonatomic, copy) NSString *payload;
@end

@implementation MXPressRow
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.13 : 0.06];
        self.transform = highlighted ? CGAffineTransformMakeScale(0.98, 0.98) : CGAffineTransformIdentity;
    } completion:nil];
}
@end

// One of the three "how did it feel" answers.
@interface MXMoodTile : UIControl
@property (nonatomic) NSInteger rating;
@property (nonatomic) BOOL chosen;
- (instancetype)initWithEmoji:(NSString *)emoji caption:(NSString *)caption rating:(NSInteger)rating;
@end

@implementation MXMoodTile

- (instancetype)initWithEmoji:(NSString *)emoji caption:(NSString *)caption rating:(NSInteger)rating {
    if ((self = [super initWithFrame:CGRectZero])) {
        _rating = rating;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        self.layer.cornerRadius = 20;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
        UILabel *e = Label(emoji, [UIFont systemFontOfSize:30], MXDream.text);
        UILabel *c = Label(caption, [MXDream fixedRounded:13 weight:UIFontWeightSemibold], MXDream.secondaryText);
        c.adjustsFontSizeToFitWidth = YES;
        c.minimumScaleFactor = 0.75;
        UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[e, c]];
        s.axis = UILayoutConstraintAxisVertical;
        s.alignment = UIStackViewAlignmentCenter;
        s.spacing = 4;
        s.userInteractionEnabled = NO;
        s.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:s];
        [NSLayoutConstraint activateConstraints:@[
            [s.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [s.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [s.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:6],
            [self.heightAnchor constraintEqualToConstant:88],
        ]];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = caption;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)setChosen:(BOOL)chosen {
    _chosen = chosen;
    [UIView animateWithDuration:0.25 animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:chosen ? 0.17 : 0.07];
    }];
    self.layer.borderColor = (chosen ? MXDream.pink : [UIColor colorWithWhite:1 alpha:0.12]).CGColor;
    self.accessibilityTraits = UIAccessibilityTraitButton | (chosen ? UIAccessibilityTraitSelected : 0);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.6 initialSpringVelocity:0.5
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ self.transform = highlighted ? CGAffineTransformMakeScale(0.94, 0.94) : CGAffineTransformIdentity; }
                     completion:nil];
}

@end

#pragma mark - Studio

@interface MXStudioViewController () <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UITextFieldDelegate>
// Always there
@property (nonatomic, strong) MXDreamBackgroundView *background;
@property (nonatomic, strong) UIView *topFade;
@property (nonatomic, strong) CAGradientLayer *topFadeLayer;
@property (nonatomic, strong) MXGlassButton *leftButton, *settingsButton;
// Compose
@property (nonatomic, strong) UIScrollView *composer;
@property (nonatomic, strong) UIView *promptGlow;
@property (nonatomic, strong) MXGlassView *promptCard;
@property (nonatomic, strong) UITextView *promptView;
@property (nonatomic, strong) UILabel *placeholderLabel, *recentHeader, *footerLabel;
@property (nonatomic, strong) UIStackView *recentStack;
@property (nonatomic, strong) MXPillPicker *sourcePicker;
@property (nonatomic, strong) MXGradientButton *createButton;
@property (nonatomic, strong) NSTimer *placeholderTimer;
@property (nonatomic) NSUInteger placeholderIndex;
// Dreaming
@property (nonatomic, strong) UIView *dreaming;
@property (nonatomic, strong) MXOrbView *orb;
@property (nonatomic, strong) UILabel *dreamStatus;
// Result
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) MXGlassView *refineBar;
@property (nonatomic, strong) UITextField *refineField;
@property (nonatomic, strong) MXGradientButton *sendButton, *saveButton;
@property (nonatomic, strong) NSLayoutConstraint *refineBottom;
// Rating
@property (nonatomic, strong) UIView *ratingOverlay;
@property (nonatomic, strong) UITextField *ratingNote;
@property (nonatomic, strong) NSArray<MXMoodTile *> *ratingTiles;
@property (nonatomic, strong) NSLayoutConstraint *ratingBottom;
@property (nonatomic, copy) NSString *ratingSession;
@property (nonatomic) NSInteger ratingValue;
// State
@property (nonatomic) MXStudioState state;
@property (nonatomic) NSUInteger generation;   // bumped to drop work that's no longer wanted
@property (nonatomic) CGFloat keyboardLift;
@property (nonatomic) BOOL busy, saved;
@property (nonatomic, strong) YTMUPlaylistEngine *engine;
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *items;
@property (nonatomic, strong) NSMutableArray<YTMUPlaylistItem *> *removedItems; // for learning
@property (nonatomic, copy) NSString *playlistTitle, *playlistDescription, *understoodBy;
@property (nonatomic, strong) UIImage *cover;
@end

@implementation MXStudioViewController

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    self.view.tintColor = MXDream.pink;
    self.removedItems = [NSMutableArray array];

    self.background = [MXDreamBackgroundView new];
    [self fill:self.background];
    [self buildComposer];
    [self buildDreaming];
    [self buildResult];
    [self buildTopBar];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(updateFooter) name:YTMULibraryProgressNotification object:nil];

    if (self.initialPrompt.length) self.promptView.text = self.initialPrompt;
    [self promptChanged];
    [self setState:MXStudioStateCompose animated:NO];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_placeholderTimer invalidate];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRecents];
    [self updateFooter];
    [self startPlaceholderTimer];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.placeholderTimer invalidate];
    self.placeholderTimer = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [[YTMUFeatureStore shared] save]; });
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.topFadeLayer.frame = self.topFade.bounds;
    [CATransaction commit];
    self.promptGlow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.promptGlow.bounds cornerRadius:26].CGPath;
    [self sizeHero];
    [self updateTableInsets];
}

- (void)fill:(UIView *)v {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
}

// A full-width container that centres v.
- (UIView *)centered:(UIView *)v {
    UIView *box = [UIView new];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:box.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
        [v.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [v.leadingAnchor constraintGreaterThanOrEqualToAnchor:box.leadingAnchor],
    ]];
    return box;
}

- (UIScrollView *)chipRow:(NSArray<NSArray<NSString *> *> *)chips action:(SEL)action {
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.alwaysBounceHorizontal = YES;
    UIStackView *row = [UIStackView new];
    row.spacing = 8;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSArray<NSString *> *c in chips) {
        MXGlassButton *chip = [[MXGlassButton alloc] initWithTitle:c[0] symbol:nil height:38];
        chip.payload = c[1];
        [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:chip];
    }
    [scroll addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [scroll.heightAnchor constraintEqualToConstant:38],
    ]];
    return scroll;
}

#pragma mark - Building: top bar

- (void)buildTopBar {
    // Darkens the very top a little so the floating buttons and status bar stay readable over the list.
    self.topFade = [UIView new];
    self.topFade.userInteractionEnabled = NO;
    self.topFadeLayer = [CAGradientLayer layer];
    self.topFadeLayer.colors = @[(id)[MXDream.night colorWithAlphaComponent:0.8].CGColor, (id)[MXDream.night colorWithAlphaComponent:0].CGColor];
    [self.topFade.layer addSublayer:self.topFadeLayer];

    self.leftButton = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    [self.leftButton addTarget:self action:@selector(leftTapped) forControlEvents:UIControlEventTouchUpInside];
    self.settingsButton = [MXGlassButton circleWithSymbol:@"gearshape" size:40];
    self.settingsButton.accessibilityLabel = @"Musicx Settings";
    [self.settingsButton addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *v in @[self.topFade, self.leftButton, self.settingsButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.topFade.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.topFade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.topFade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.topFade.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:60],
        [self.leftButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.leftButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.settingsButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.settingsButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    ]];
}

#pragma mark - Building: compose

- (NSString *)whenText {
    NSInteger h = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    return h >= 5 && h < 12 ? @"this morning?" : h >= 12 && h < 18 ? @"today?" : @"tonight?";
}

- (void)buildComposer {
    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.composer = scroll;
    [self fill:scroll];

    UILabel *overline = [UILabel new];
    overline.attributedText = [[NSAttributedString alloc] initWithString:@"✦  MUSICX AI" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:13 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.6}];
    MXGradientLabel *line1 = [MXGradientLabel new], *line2 = [MXGradientLabel new];
    line1.label.font = line2.label.font = [MXDream fixedRounded:36 weight:UIFontWeightHeavy];
    [line1 setText:@"What's the vibe"];
    [line2 setText:[self whenText]];
    line1.accessibilityLabel = [NSString stringWithFormat:@"What's the vibe %@", [self whenText]];
    line2.isAccessibilityElement = NO;
    UILabel *sub = Label(@"Tell me a mood, a moment or a song you love. I'll make the playlist from your own music.",
                         [MXDream rounded:16 weight:UIFontWeightRegular], MXDream.secondaryText);
    sub.numberOfLines = 0;

    // The prompt: a glass card that glows while you type.
    self.promptGlow = [UIView new];
    self.promptGlow.layer.shadowColor = MXDream.lavender.CGColor;
    self.promptGlow.layer.shadowRadius = 24;
    self.promptGlow.layer.shadowOpacity = 0;
    self.promptGlow.layer.shadowOffset = CGSizeZero;
    self.promptCard = [[MXGlassView alloc] initWithCornerRadius:26];
    self.promptCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptGlow addSubview:self.promptCard];

    self.promptView = [UITextView new];
    self.promptView.backgroundColor = [UIColor clearColor];
    self.promptView.textColor = MXDream.text;
    self.promptView.font = [MXDream rounded:20 weight:UIFontWeightMedium];
    self.promptView.tintColor = MXDream.pink;
    self.promptView.keyboardAppearance = UIKeyboardAppearanceDark;
    self.promptView.returnKeyType = UIReturnKeyGo;
    self.promptView.textContainerInset = UIEdgeInsetsMake(18, 18, 54, 18);
    self.promptView.textContainer.lineFragmentPadding = 0;
    self.promptView.delegate = self;
    self.promptView.accessibilityLabel = @"Describe the playlist";
    self.promptView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptCard.contentView addSubview:self.promptView];

    self.placeholderLabel = Label(Examples().firstObject, self.promptView.font, [UIColor colorWithWhite:1 alpha:0.36]);
    self.placeholderLabel.numberOfLines = 2;
    self.placeholderLabel.userInteractionEnabled = NO;
    self.placeholderLabel.isAccessibilityElement = NO;
    self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptCard.contentView addSubview:self.placeholderLabel];

    MXGlassButton *surprise = [[MXGlassButton alloc] initWithTitle:@"🎲  Surprise me" symbol:nil height:34];
    [surprise addTarget:self action:@selector(surprise) forControlEvents:UIControlEventTouchUpInside];
    surprise.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptCard.contentView addSubview:surprise];

    UIView *content = self.promptCard.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [self.promptCard.topAnchor constraintEqualToAnchor:self.promptGlow.topAnchor],
        [self.promptCard.bottomAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor],
        [self.promptCard.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor],
        [self.promptCard.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor],
        [self.promptGlow.heightAnchor constraintEqualToConstant:164],
        [self.promptView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.promptView.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [self.promptView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.promptView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.placeholderLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [self.placeholderLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [self.placeholderLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [surprise.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
        [surprise.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
    ]];

    UILabel *vibesHeader = SectionHeader(@"TRY A VIBE");
    UIScrollView *vibes = [self chipRow:Vibes() action:@selector(vibeTapped:)];
    vibes.clipsToBounds = NO; // chips run on past the margins as you scroll
    UILabel *fromHeader = SectionHeader(@"MADE FROM");
    self.sourcePicker = [[MXPillPicker alloc] initWithItems:@[@"♥  Liked", @"↺  History", @"✦  Both"]];
    self.sourcePicker.selectedIndex = 2;

    self.createButton = [[MXGradientButton alloc] initWithTitle:@"Create my playlist" symbol:@"sparkles" height:58];
    [self.createButton addTarget:self action:@selector(generate) forControlEvents:UIControlEventTouchUpInside];

    self.recentHeader = SectionHeader(@"RECENT");
    self.recentStack = [UIStackView new];
    self.recentStack.axis = UILayoutConstraintAxisVertical;
    self.recentStack.spacing = 8;

    self.footerLabel = Label(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.footerLabel.numberOfLines = 0;
    self.footerLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[overline, line1, line2, sub, self.promptGlow, vibesHeader, vibes,
                                                                         fromHeader, self.sourcePicker, self.createButton,
                                                                         self.recentHeader, self.recentStack, self.footerLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:10 afterView:overline];
    [stack setCustomSpacing:0 afterView:line1];
    [stack setCustomSpacing:12 afterView:line2];
    [stack setCustomSpacing:24 afterView:sub];
    [stack setCustomSpacing:28 afterView:self.promptGlow];
    [stack setCustomSpacing:26 afterView:vibes];
    [stack setCustomSpacing:30 afterView:self.sourcePicker];
    [stack setCustomSpacing:34 afterView:self.createButton];
    [stack setCustomSpacing:28 afterView:self.recentStack];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    NSLayoutConstraint *fullWidth = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48];
    fullWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:64],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        fullWidth,
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
}

- (UIView *)recentRowFor:(NSDictionary *)session {
    MXPressRow *row = [MXPressRow new];
    row.payload = session[@"prompt"];
    row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    row.layer.cornerRadius = 18;
    row.layer.cornerCurve = kCACornerCurveContinuous;
    row.layer.borderWidth = 1;
    row.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.08].CGColor;
    [row addTarget:self action:@selector(recentTapped:) forControlEvents:UIControlEventTouchUpInside];

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"clock.arrow.circlepath"]];
    icon.tintColor = MXDream.lavender;
    icon.contentMode = UIViewContentModeCenter;
    UILabel *prompt = Label(session[@"prompt"], [MXDream rounded:15 weight:UIFontWeightMedium], MXDream.text);
    NSString *name = [session[@"name"] isKindOfClass:[NSString class]] ? session[@"name"] : @"";
    UILabel *named = Label(name.length ? name : @"Not saved", [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[prompt, named]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.left"]];
    arrow.tintColor = MXDream.tertiaryText;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[icon, texts, arrow]];
    line.spacing = 12;
    line.alignment = UIStackViewAlignmentCenter;
    line.userInteractionEnabled = NO;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:line];
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [line.topAnchor constraintEqualToAnchor:row.topAnchor constant:12],
        [line.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-12],
        [line.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14],
        [line.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14],
        [icon.widthAnchor constraintEqualToConstant:24],
    ]];
    row.isAccessibilityElement = YES;
    row.accessibilityLabel = [NSString stringWithFormat:@"Use again: %@", session[@"prompt"]];
    row.accessibilityTraits = UIAccessibilityTraitButton;
    return row;
}

- (void)reloadRecents {
    for (UIView *v in self.recentStack.arrangedSubviews) {
        [self.recentStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *s in [[YTMUTasteMemory shared].sessions reverseObjectEnumerator]) {
        NSString *prompt = [s[@"prompt"] isKindOfClass:[NSString class]] ? Trimmed(s[@"prompt"]) : nil;
        if (!prompt.length || [seen containsObject:prompt.lowercaseString]) continue;
        [seen addObject:prompt.lowercaseString];
        [self.recentStack addArrangedSubview:[self recentRowFor:s]];
        if (seen.count >= 4) break;
    }
    self.recentHeader.hidden = self.recentStack.hidden = seen.count == 0;
}

- (void)updateFooter {
    NSString *ai = [YTMUAIClient isConfigured]
        ? [NSString stringWithFormat:@"%@ helps understand your words.", [YTMUAIClient providerName]]
        : @"Everything runs on your phone.";
    YTMULibrary *library = [YTMULibrary shared];
    NSString *analysis = library.isAnalyzing && library.totalCount
        ? [NSString stringWithFormat:@"\nGetting to know your library · %lu of %lu songs", (unsigned long)library.analyzedCount, (unsigned long)library.totalCount]
        : @"";
    self.footerLabel.text = [NSString stringWithFormat:@"Songs only ever come from your library and YouTube Music.\n%@%@", ai, analysis];
}

#pragma mark - Building: dreaming

- (void)buildDreaming {
    self.dreaming = [UIView new];
    [self fill:self.dreaming];

    self.orb = [MXOrbView new];
    self.dreamStatus = Label(nil, [MXDream rounded:20 weight:UIFontWeightSemibold], MXDream.text);
    self.dreamStatus.numberOfLines = 0;
    self.dreamStatus.textAlignment = NSTextAlignmentCenter;
    self.dreamStatus.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
    UILabel *hint = Label(@"The first one takes a minute while I get to know your music.",
                          [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    hint.numberOfLines = 0;
    hint.textAlignment = NSTextAlignmentCenter;
    MXGlassButton *cancel = [[MXGlassButton alloc] initWithTitle:@"Cancel" symbol:nil height:40];
    [cancel addTarget:self action:@selector(cancelDreaming) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.orb, self.dreamStatus, hint, cancel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    [stack setCustomSpacing:28 afterView:self.orb];
    [stack setCustomSpacing:32 afterView:hint];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dreaming addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.dreaming.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.dreaming.centerYAnchor constant:-16],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:self.dreaming.widthAnchor constant:-64],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:420],
        [self.orb.widthAnchor constraintEqualToConstant:210],
        [self.orb.heightAnchor constraintEqualToConstant:210],
    ]];
}

- (void)setDreamStatusText:(NSString *)text {
    if (!text.length || [self.dreamStatus.text isEqualToString:text]) return;
    // Counting up ("12/120") just updates; a new step fades in.
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
    NSString *(^shape)(NSString *) = ^(NSString *s) { return [[s componentsSeparatedByCharactersInSet:digits] componentsJoinedByString:@""]; };
    if (self.dreamStatus.text && [shape(self.dreamStatus.text) isEqualToString:shape(text)]) { self.dreamStatus.text = text; return; }
    [UIView transitionWithView:self.dreamStatus duration:0.4 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ self.dreamStatus.text = text; } completion:nil];
}

#pragma mark - Building: result

- (void)buildResult {
    UITableView *t = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    t.backgroundColor = [UIColor clearColor];
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.showsVerticalScrollIndicator = NO;
    t.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 78;
    t.dataSource = self;
    t.delegate = self;
    [t registerClass:[MXTrackCell class] forCellReuseIdentifier:@"track"];
    UILabel *hint = Label(@"Swipe a song left to swap or remove it, right for more like it.",
                          [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    hint.numberOfLines = 0;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.frame = CGRectMake(0, 0, 320, 64);
    t.tableFooterView = hint;
    self.tableView = t;
    [self fill:t];

    self.refineBar = [[MXGlassView alloc] initWithCornerRadius:28];
    self.refineBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.refineBar];
    UIView *content = self.refineBar.contentView;

    UIScrollView *chips = [self chipRow:Refinements() action:@selector(refineChipTapped:)];
    chips.contentInset = UIEdgeInsetsMake(0, 12, 0, 12);
    chips.contentOffset = CGPointMake(-12, 0);
    chips.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:chips];

    UIView *field = [UIView new];
    field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    field.layer.cornerRadius = 22;
    field.layer.borderWidth = 1;
    field.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:field];

    self.refineField = [UITextField new];
    self.refineField.textColor = MXDream.text;
    self.refineField.font = [MXDream rounded:16 weight:UIFontWeightMedium];
    self.refineField.tintColor = MXDream.pink;
    self.refineField.keyboardAppearance = UIKeyboardAppearanceDark;
    self.refineField.returnKeyType = UIReturnKeySend;
    self.refineField.delegate = self;
    self.refineField.translatesAutoresizingMaskIntoConstraints = NO;
    [self setRefinePlaceholder:@"Tell me what to change…"];
    [field addSubview:self.refineField];

    self.sendButton = [[MXGradientButton alloc] initWithTitle:nil symbol:@"arrow.up" height:44];
    self.sendButton.accessibilityLabel = @"Apply change";
    [self.sendButton addTarget:self action:@selector(sendRefine) forControlEvents:UIControlEventTouchUpInside];
    self.sendButton.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.sendButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.refineBottom = [self.refineBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8];
    NSLayoutConstraint *wide = [self.refineBar.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-20];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        self.refineBottom, wide,
        [self.refineBar.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.refineBar.widthAnchor constraintLessThanOrEqualToConstant:640],
        [chips.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [chips.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [chips.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:chips.bottomAnchor constant:10],
        [field.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
        [field.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
        [field.heightAnchor constraintEqualToConstant:44],
        [field.trailingAnchor constraintEqualToAnchor:self.sendButton.leadingAnchor constant:-8],
        [self.sendButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
        [self.sendButton.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
        [self.refineField.leadingAnchor constraintEqualToAnchor:field.leadingAnchor constant:16],
        [self.refineField.trailingAnchor constraintEqualToAnchor:field.trailingAnchor constant:-10],
        [self.refineField.topAnchor constraintEqualToAnchor:field.topAnchor],
        [self.refineField.bottomAnchor constraintEqualToAnchor:field.bottomAnchor],
    ]];
}

- (void)setRefinePlaceholder:(NSString *)text {
    self.refineField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:text ?: @""
        attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.4]}];
}

- (void)updateTableInsets {
    CGFloat bottom = self.state == MXStudioStateResult ? self.refineBar.frame.size.height + 20 + self.keyboardLift : 20;
    UIEdgeInsets inset = UIEdgeInsetsMake(52, 0, bottom, 0);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.tableView.contentInset, inset)) {
        self.tableView.contentInset = inset;
        self.tableView.verticalScrollIndicatorInsets = inset;
    }
}

// Cover, name, how the request was understood, and the main buttons.
- (void)rebuildHero {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : self.view.bounds.size.width;
    CGFloat textWidth = MIN(520, width - 48);
    UIView *hero = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 600)];

    // Cover, floating gently, with a glow in the playlist's colours.
    UIView *coverWrap = [UIView new];
    UIColor *glow = [MXDream moodColorsForEnergy:self.engine.query.energy valence:self.engine.query.valence].firstObject;
    coverWrap.layer.shadowColor = [glow colorWithAlphaComponent:1].CGColor;
    coverWrap.layer.shadowOpacity = 0.55;
    coverWrap.layer.shadowRadius = 32;
    coverWrap.layer.shadowOffset = CGSizeMake(0, 16);
    UIImageView *cover = [[UIImageView alloc] initWithImage:self.cover];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 30;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.userInteractionEnabled = YES;
    cover.isAccessibilityElement = YES;
    cover.accessibilityLabel = @"Playlist cover. Double tap to share it.";
    cover.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitImage;
    [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(shareCover)]];
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    [coverWrap addSubview:cover];
    CGFloat side = MIN(240, width * 0.62);
    [NSLayoutConstraint activateConstraints:@[
        [cover.topAnchor constraintEqualToAnchor:coverWrap.topAnchor],
        [cover.bottomAnchor constraintEqualToAnchor:coverWrap.bottomAnchor],
        [cover.leadingAnchor constraintEqualToAnchor:coverWrap.leadingAnchor],
        [cover.trailingAnchor constraintEqualToAnchor:coverWrap.trailingAnchor],
        [cover.widthAnchor constraintEqualToConstant:side],
        [cover.heightAnchor constraintEqualToConstant:side],
    ]];
    coverWrap.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:30].CGPath;
    if (![MXDream reduceMotion]) {
        CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        bob.fromValue = @(-4);
        bob.toValue = @(5);
        bob.duration = 3.4;
        bob.autoreverses = YES;
        bob.repeatCount = HUGE_VALF;
        bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        bob.removedOnCompletion = NO;
        [coverWrap.layer addAnimation:bob forKey:@"bob"];
    }

    // Title with a pencil: tap to rename.
    UILabel *title = [UILabel new];
    NSMutableAttributedString *titleText = [[NSMutableAttributedString alloc] initWithString:self.playlistTitle ?: @"Your Mix" attributes:@{
        NSFontAttributeName: [MXDream rounded:28 weight:UIFontWeightBold], NSForegroundColorAttributeName: MXDream.text}];
    if (!self.saved) {
        UIImage *pencil = [[UIImage systemImageNamed:@"pencil" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]
                           imageWithTintColor:MXDream.tertiaryText renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (pencil) {
            NSTextAttachment *a = [NSTextAttachment new];
            a.image = pencil;
            [titleText appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
            [titleText appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        }
    }
    title.attributedText = titleText;
    title.numberOfLines = 3;
    title.textAlignment = NSTextAlignmentCenter;
    title.preferredMaxLayoutWidth = textWidth;
    title.userInteractionEnabled = YES;
    title.accessibilityTraits = UIAccessibilityTraitHeader | UIAccessibilityTraitButton;
    title.accessibilityHint = @"Double tap to rename";
    [title addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rename)]];

    UILabel *desc = Label(self.playlistDescription, [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    desc.numberOfLines = 0;
    desc.textAlignment = NSTextAlignmentCenter;
    desc.preferredMaxLayoutWidth = textWidth;

    // How the request was read.
    NSString *summary = [self.engine.query summary];
    NSString *by = self.understoodBy ? [NSString stringWithFormat:@"Understood by %@", self.understoodBy] : @"Understood on your phone";
    UILabel *understood = Label([NSString stringWithFormat:@"✦  %@ · %@", by, summary.length ? summary : @"general vibe"],
                                [MXDream rounded:13 weight:UIFontWeightMedium], [UIColor colorWithWhite:1 alpha:0.78]);
    understood.numberOfLines = 0;
    understood.textAlignment = NSTextAlignmentCenter;
    understood.preferredMaxLayoutWidth = textWidth - 32;
    UIView *pill = [UIView new];
    pill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    pill.layer.cornerRadius = 16;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 1;
    pill.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.1].CGColor;
    understood.translatesAutoresizingMaskIntoConstraints = NO;
    [pill addSubview:understood];
    [NSLayoutConstraint activateConstraints:@[
        [understood.topAnchor constraintEqualToAnchor:pill.topAnchor constant:9],
        [understood.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-9],
        [understood.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:16],
        [understood.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-16],
    ]];

    // Buttons.
    self.saveButton = [[MXGradientButton alloc] initWithTitle:self.saved ? @"Saved to Library" : @"Save to Library"
                                                       symbol:self.saved ? @"checkmark" : @"plus" height:50];
    self.saveButton.userInteractionEnabled = !self.saved;
    [self.saveButton addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *again = [[MXGlassButton alloc] initWithTitle:@"New" symbol:@"arrow.counterclockwise" height:50];
    again.accessibilityLabel = @"Start a new playlist";
    [again addTarget:self action:@selector(startOverAsking) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *share = [[MXGlassButton alloc] initWithTitle:nil symbol:@"square.and.arrow.up" height:50];
    share.accessibilityLabel = @"Share cover";
    [share addTarget:self action:@selector(shareCover) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.saveButton, again, share]];
    buttons.spacing = 10;

    // Counts.
    NSUInteger fresh = 0;
    for (YTMUPlaylistItem *it in self.items) if (it.discovery) fresh++;
    NSString *counts = fresh
        ? [NSString stringWithFormat:@"%lu SONGS  ·  %lu YOURS  ·  %lu NEW", (unsigned long)self.items.count, (unsigned long)(self.items.count - fresh), (unsigned long)fresh]
        : [NSString stringWithFormat:@"%lu SONGS  ·  ALL FROM YOUR LIBRARY", (unsigned long)self.items.count];
    UILabel *countLabel = SectionHeader(counts);
    countLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[[self centered:coverWrap], title, desc, [self centered:pill],
                                                                         [self centered:buttons], countLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:28 afterView:stack.arrangedSubviews[0]];
    [stack setCustomSpacing:6 afterView:title];
    [stack setCustomSpacing:16 afterView:desc];
    [stack setCustomSpacing:22 afterView:stack.arrangedSubviews[3]];
    [stack setCustomSpacing:26 afterView:stack.arrangedSubviews[4]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [hero addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:hero.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:hero.bottomAnchor constant:-12],
        [stack.centerXAnchor constraintEqualToAnchor:hero.centerXAnchor],
        [stack.widthAnchor constraintEqualToConstant:textWidth],
        [pill.widthAnchor constraintLessThanOrEqualToConstant:textWidth],
    ]];
    self.tableView.tableHeaderView = hero;
    [self sizeHero];
}

- (void)sizeHero {
    UIView *hero = self.tableView.tableHeaderView;
    if (!hero) return;
    CGFloat w = self.tableView.bounds.size.width;
    if (w <= 0) return;
    CGSize size = [hero systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                      withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(hero.frame.size.height - size.height) > 0.5 || fabs(hero.frame.size.width - w) > 0.5) {
        hero.frame = CGRectMake(0, 0, w, size.height);
        self.tableView.tableHeaderView = hero;
    }
}

#pragma mark - States

- (void)setState:(MXStudioState)state animated:(BOOL)animated {
    self.state = state;
    [self.view endEditing:YES];
    NSArray<UIView *> *views = @[self.composer, self.dreaming, self.tableView, self.refineBar];
    NSArray<NSNumber *> *shown = @[@(state == MXStudioStateCompose), @(state == MXStudioStateDreaming),
                                   @(state == MXStudioStateResult), @(state == MXStudioStateResult)];
    BOOL chrome = state != MXStudioStateDreaming;
    self.leftButton.symbol = state == MXStudioStateResult ? @"chevron.left" : @"xmark";
    self.leftButton.accessibilityLabel = state == MXStudioStateResult ? @"Back" : @"Close";

    if (state == MXStudioStateDreaming) [self.orb startAnimating];
    for (NSUInteger i = 0; i < views.count; i++) {
        if (shown[i].boolValue && views[i].hidden) {
            views[i].hidden = NO;
            views[i].alpha = 0;
            views[i].transform = animated ? CGAffineTransformMakeScale(1.03, 1.03) : CGAffineTransformIdentity;
        }
    }
    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < views.count; i++) {
            views[i].alpha = shown[i].boolValue ? 1 : 0;
            views[i].transform = shown[i].boolValue ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.97, 0.97);
        }
        self.leftButton.alpha = self.settingsButton.alpha = self.topFade.alpha = chrome ? 1 : 0;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        if (self.state != state) return; // a newer change is under way
        for (NSUInteger i = 0; i < views.count; i++) {
            views[i].hidden = !shown[i].boolValue;
            views[i].transform = CGAffineTransformIdentity;
        }
        if (state != MXStudioStateDreaming) [self.orb stopAnimating];
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,
            state == MXStudioStateDreaming ? self.dreamStatus : state == MXStudioStateResult ? self.tableView.tableHeaderView : nil);
    };
    self.leftButton.userInteractionEnabled = self.settingsButton.userInteractionEnabled = chrome;
    if (animated) [UIView animateWithDuration:0.5 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:done];
    else { apply(); done(YES); }
    [self updateTableInsets];
}

- (void)leftTapped {
    if (self.state == MXStudioStateResult) [self startOverAsking];
    else [self close];
}

- (void)close {
    [self.placeholderTimer invalidate];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)openSettings {
    [MXDream tap];
    MXSettingsController *settings = [MXSettingsController new];
    settings.fromStudio = YES;
    __weak typeof(self) weakSelf = self;
    settings.onClose = ^{ [weakSelf updateFooter]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Prompt

- (void)promptChanged {
    BOOL empty = self.promptView.text.length == 0;
    self.placeholderLabel.hidden = !empty;
}

- (void)textViewDidChange:(UITextView *)textView {
    [self promptChanged];
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if ([text isEqualToString:@"\n"]) { [self generate]; return NO; }
    return YES;
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    [self setPromptGlowing:YES];
    [self scrollPromptIntoView];
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    [self setPromptGlowing:NO];
}

- (void)setPromptGlowing:(BOOL)on {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    a.fromValue = @(self.promptGlow.layer.presentationLayer.shadowOpacity);
    a.toValue = @(on ? 0.6f : 0.f);
    a.duration = 0.35;
    [self.promptGlow.layer addAnimation:a forKey:@"glow"];
    self.promptGlow.layer.shadowOpacity = on ? 0.6f : 0.f;
    self.promptCard.layer.borderColor = [UIColor colorWithWhite:1 alpha:on ? 0.3 : 0.13].CGColor;
}

- (void)scrollPromptIntoView {
    CGRect r = [self.composer convertRect:self.promptGlow.bounds fromView:self.promptGlow];
    [self.composer scrollRectToVisible:CGRectInset(r, 0, -24) animated:YES];
}

- (void)startPlaceholderTimer {
    [self.placeholderTimer invalidate];
    if ([MXDream reduceMotion]) return;
    __weak typeof(self) weakSelf = self;
    self.placeholderTimer = [NSTimer scheduledTimerWithTimeInterval:3.4 repeats:YES block:^(NSTimer *timer) {
        MXStudioViewController *s = weakSelf;
        if (!s) { [timer invalidate]; return; }
        if (s.placeholderLabel.hidden || s.state != MXStudioStateCompose) return;
        NSArray *examples = Examples();
        s.placeholderIndex = (s.placeholderIndex + 1) % examples.count;
        [UIView transitionWithView:s.placeholderLabel duration:0.6 options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{ s.placeholderLabel.text = examples[s.placeholderIndex]; } completion:nil];
    }];
}

- (void)setPrompt:(NSString *)text {
    self.promptView.text = text;
    [self promptChanged];
    // A little bounce so it's clear the words landed.
    if (![MXDream reduceMotion]) {
        CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        pop.values = @[@1, @1.025, @0.995, @1];
        pop.duration = 0.4;
        [self.promptGlow.layer addAnimation:pop forKey:@"pop"];
    }
}

- (void)vibeTapped:(MXGlassButton *)chip {
    [MXDream tap];
    [self setPrompt:chip.payload];
    if ([chip.payload hasSuffix:@" "]) [self.promptView becomeFirstResponder]; // "songs like …": type the song
}

- (void)surprise {
    [MXDream tap];
    NSArray *options = Surprises();
    NSString *pick = options[arc4random_uniform((uint32_t)options.count)];
    if ([pick isEqualToString:self.promptView.text]) pick = options[(([options indexOfObject:pick] + 1) % options.count)];
    [self setPrompt:pick];
}

- (void)recentTapped:(MXPressRow *)row {
    [MXDream tap];
    [self setPrompt:row.payload];
    [self.composer setContentOffset:CGPointMake(0, -self.composer.adjustedContentInset.top) animated:YES];
}

- (void)shakePrompt {
    CAKeyframeAnimation *shake = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    shake.values = @[@0, @-10, @10, @-6, @6, @-2, @0];
    shake.duration = 0.45;
    [self.promptGlow.layer addAnimation:shake forKey:@"shake"];
}

- (NSUInteger)selectedSources {
    switch (self.sourcePicker.selectedIndex) {
        case 0: return YTMULibrarySourceLiked;
        case 1: return YTMULibrarySourceHistory;
        default: return YTMULibrarySourceLiked | YTMULibrarySourceHistory;
    }
}

#pragma mark - Create

- (void)generate {
    if (self.busy) return;
    NSString *prompt = Trimmed(self.promptView.text);
    if (!prompt.length) {
        [MXDream warning];
        [self shakePrompt];
        [self.promptView becomeFirstResponder];
        return;
    }
    [MXDream tap];
    NSUInteger sources = [self selectedSources];
    NSUInteger token = ++self.generation;
    self.busy = YES;
    self.dreamStatus.text = [YTMULibrary shared].tracks ? @"Reading your request…" : @"Reading your liked songs and history…";
    [self setState:MXStudioStateDreaming animated:YES];

    __weak typeof(self) weakSelf = self;
    void (^status)(NSString *) = ^(NSString *text) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weakSelf.generation == token) [weakSelf setDreamStatusText:text];
        });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray *library = [[YTMULibrary shared] load:&error];
        if (!library) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) [weakSelf failWith:error]; });
            return;
        }
        status(@"Reading your request…");
        BOOL usedAI = NO;
        YTMUVibeQuery *query = [YTMUVibeInterpreter interpret:prompt sources:sources tasteProfile:[YTMUTasteMemory shared].profile usedAI:&usedAI];
        YTMUPlaylistEngine *engine = [[YTMUPlaylistEngine alloc] initWithLibrary:library];
        NSArray *items = [engine buildFor:query status:status];
        status(@"Giving it a name…");
        NSDictionary *name = [engine nameFor:items];
        UIImage *cover = [YTMUPlaylistEngine coverWithTitle:name[@"title"] query:engine.query];

        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            s.busy = NO;
            if (!items.count) {
                [s setState:MXStudioStateCompose animated:YES];
                [MXDream warning];
                [MXToast show:@"Nothing in your music fit that. Try something broader." in:s.view];
                return;
            }
            s.engine = engine;
            s.items = items;
            [s.removedItems removeAllObjects];
            s.playlistTitle = name[@"title"];
            s.playlistDescription = name[@"description"];
            s.cover = cover;
            s.understoodBy = usedAI ? [YTMUAIClient providerName] : nil;
            s.saved = NO;
            [s.background setMoodEnergy:engine.query.energy valence:engine.query.valence animated:YES];
            [s rebuildHero];
            [s.tableView reloadData];
            [s.tableView setContentOffset:CGPointMake(0, -s.tableView.adjustedContentInset.top) animated:NO];
            [s setState:MXStudioStateResult animated:YES];
            [MXDream success];
            [[YTMULibrary shared] analyzeInBackground];
        });
    });
}

- (void)cancelDreaming {
    self.generation++;
    self.busy = NO;
    [self setState:MXStudioStateCompose animated:YES];
}

- (void)failWith:(NSError *)error {
    self.busy = NO;
    [self setState:MXStudioStateCompose animated:YES];
    [self showError:error];
}

- (void)showError:(NSError *)error {
    [MXDream warning];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't do that"
        message:error.localizedDescription ?: @"Something went wrong. Try again in a moment." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)startOverAsking {
    if (self.saved || !self.items.count) { [self startOver]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Start a new one?"
        message:@"This playlist isn't saved yet." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Keep it" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Start new" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self startOver]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)startOver {
    self.generation++;
    self.busy = NO;
    self.engine = nil;
    self.items = nil;
    self.saved = NO;
    [self.removedItems removeAllObjects];
    [self.background setMoodEnergy:-1 valence:-1 animated:YES];
    [self reloadRecents];
    [self updateFooter];
    [self setState:MXStudioStateCompose animated:YES];
}

#pragma mark - Refine

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.ratingNote) { [self finishRating]; return NO; }
    [self sendRefine];
    return NO;
}

- (void)sendRefine {
    NSString *text = Trimmed(self.refineField.text);
    if (!text.length) { [self.refineField becomeFirstResponder]; return; }
    [self refineWith:text];
}

- (void)refineChipTapped:(MXGlassButton *)chip {
    [self refineWith:chip.payload];
}

- (void)refineWith:(NSString *)text {
    if (self.busy || !self.engine || !text.length) return;
    [MXDream tap];
    [self.view endEditing:YES];
    self.busy = YES;
    self.sendButton.loading = YES;
    NSString *typed = self.refineField.text;
    self.refineField.text = nil;
    [self setRefinePlaceholder:@"Updating…"];

    NSArray *current = self.items;
    NSMutableArray *titles = [NSMutableArray array];
    for (YTMUPlaylistItem *it in current) [titles addObject:[it label]];
    YTMUPlaylistEngine *engine = self.engine;
    NSUInteger token = self.generation;
    __weak typeof(self) weakSelf = self;
    void (^status)(NSString *) = ^(NSString *s) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) [weakSelf setRefinePlaceholder:s]; });
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL usedAI = NO;
        YTMURefinement *r = [YTMUVibeInterpreter refine:engine.query with:text currentTitles:titles usedAI:&usedAI];
        NSString *summary = nil;
        NSArray *updated = [engine apply:r to:current summary:&summary status:status];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s) return;
            s.sendButton.loading = NO;
            [s setRefinePlaceholder:@"Tell me what to change…"];
            if (s.generation != token) return; // started over meanwhile
            s.busy = NO;
            if (!updated.count) {
                s.refineField.text = typed;
                [MXToast show:@"Couldn't find songs for that change." in:s.view];
                return;
            }
            [s noteRemovedFrom:current keeping:updated];
            s.items = updated;
            s.saved = NO;
            [s.background setMoodEnergy:engine.query.energy valence:engine.query.valence animated:YES];
            [s rebuildHero];
            [UIView transitionWithView:s.tableView duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ [s.tableView reloadData]; } completion:nil];
            [MXToast show:Capitalized(summary.length ? summary : @"Updated") in:s.view];
            [MXDream success];
        });
    });
}

// Songs that dropped out because of something the user did count as "removed" for learning.
- (void)noteRemovedFrom:(NSArray<YTMUPlaylistItem *> *)before keeping:(NSArray<YTMUPlaylistItem *> *)after {
    NSMutableSet *ids = [NSMutableSet set];
    for (YTMUPlaylistItem *it in after) [ids addObject:it.track.videoId];
    for (YTMUPlaylistItem *it in before) if (![ids containsObject:it.track.videoId]) [self.removedItems addObject:it];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MXTrackCell *cell = [tableView dequeueReusableCellWithIdentifier:@"track" forIndexPath:indexPath];
    [cell configureWith:self.items[indexPath.row] index:indexPath.row];
    return cell;
}

- (void)listChanged {
    self.saved = NO;
    [self rebuildHero];
    [UIView transitionWithView:self.tableView duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self.tableView reloadData]; } completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.busy) return nil;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        if (indexPath.row >= (NSInteger)self.items.count) { done(NO); return; }
        NSMutableArray *m = [self.items mutableCopy];
        [self.removedItems addObject:m[indexPath.row]];
        [m removeObjectAtIndex:indexPath.row];
        self.items = m;
        [MXDream tap];
        [self listChanged];
        done(YES);
    }];
    remove.backgroundColor = [UIColor colorWithRed:1 green:0.36 blue:0.55 alpha:1];
    remove.image = [UIImage systemImageNamed:@"trash"];

    UIContextualAction *swap = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Swap"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        if (indexPath.row >= (NSInteger)self.items.count) { done(NO); return; }
        NSArray *before = self.items;
        NSArray *after = [self.engine swapItemAt:indexPath.row in:self.items];
        if (!after.count || [after isEqualToArray:before]) {
            [MXToast show:@"No other song fits there." in:self.view];
            done(NO);
            return;
        }
        self.items = after;
        [self noteRemovedFrom:before keeping:after];
        [MXDream tap];
        [self listChanged];
        done(YES);
    }];
    swap.backgroundColor = MXDream.lavender;
    swap.image = [UIImage systemImageNamed:@"arrow.triangle.2.circlepath"] ?: [UIImage systemImageNamed:@"arrow.2.squarepath"];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove, swap]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.busy) return nil;
    UIContextualAction *more = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"More like this"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        done(YES);
        [self refineWith:[NSString stringWithFormat:@"more like the %@ song", Ordinal(indexPath.row + 1)]];
    }];
    more.backgroundColor = [UIColor colorWithRed:0.31 green:0.62 blue:1 alpha:1];
    more.image = [UIImage systemImageNamed:@"sparkles"];
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[more]];
    config.performsFirstActionWithFullSwipe = YES;
    return config;
}

#pragma mark - Name, cover, save

- (void)rename {
    if (self.busy) return;
    if (self.saved) { [MXToast show:@"Already saved. Rename it in your library." in:self.view]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Name your playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = self.playlistTitle;
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *t = Trimmed(weakAlert.textFields.firstObject.text);
        if (!t.length) return;
        self.playlistTitle = t;
        self.cover = [YTMUPlaylistEngine coverWithTitle:t query:self.engine.query];
        [self rebuildHero];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)shareCover {
    if (!self.cover) return;
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[self.cover] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.tableView.tableHeaderView ?: self.view;
    vc.popoverPresentationController.sourceRect = (self.tableView.tableHeaderView ?: self.view).bounds;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)save {
    if (self.busy || !self.items.count || self.saved) return;
    [MXDream tap];
    self.busy = YES;
    self.saveButton.loading = YES;
    NSArray<YTMUPlaylistItem *> *items = self.items, *removedItems = [self.removedItems copy];
    NSMutableArray *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) [ids addObject:it.track.videoId];
    NSString *title = self.playlistTitle, *description = self.playlistDescription, *prompt = self.engine.query.prompt;
    NSUInteger token = self.generation;
    MXGradientButton *button = self.saveButton;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:description videoIds:ids error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            button.loading = NO;
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            if (!playlistId) { if (current) [self showError:error]; return; }
            NSMutableArray *kept = [NSMutableArray array], *removed = [NSMutableArray array];
            for (YTMUPlaylistItem *it in items) [kept addObject:[it label]];
            for (YTMUPlaylistItem *it in removedItems) [removed addObject:[it label]];
            NSString *sessionId = [[YTMUTasteMemory shared] recordSessionWithPrompt:prompt playlistName:title kept:kept removed:removed];
            [self reloadRecents];
            if (!current || !self.view.window) {
                // Started a new one or closed meanwhile: still learn from this one, without a rating.
                [self learnFromSession:sessionId items:items removed:removedItems rating:0 note:nil];
                return;
            }
            self.saved = YES;
            [MXDream success];
            [self rebuildHero];
            [self showRatingFor:sessionId];
        });
    });
}

#pragma mark - Rating

- (void)showRatingFor:(NSString *)sessionId {
    [self.ratingOverlay removeFromSuperview];
    self.ratingSession = sessionId;
    self.ratingValue = 0;

    UIView *overlay = [UIView new];
    overlay.backgroundColor = [UIColor colorWithRed:0.02 green:0.01 blue:0.08 alpha:0.6];
    [self fill:overlay];
    self.ratingOverlay = overlay;
    UIControl *outside = [UIControl new];
    outside.translatesAutoresizingMaskIntoConstraints = NO;
    [outside addTarget:self action:@selector(skipRating) forControlEvents:UIControlEventTouchUpInside];
    outside.accessibilityLabel = @"Not now";
    [overlay addSubview:outside];

    MXGlassView *card = [[MXGlassView alloc] initWithCornerRadius:30];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [overlay addSubview:card];

    UILabel *title = Label(@"Saved ✨ How does it feel?", [MXDream rounded:24 weight:UIFontWeightBold], MXDream.text);
    title.numberOfLines = 0;
    UILabel *sub = Label(@"It's in your library now. Your answer shapes the next playlists.",
                         [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    sub.numberOfLines = 0;

    NSMutableArray *tiles = [NSMutableArray array];
    for (NSArray *t in @[@[@"😍", @"Loved it", @1], @[@"🙂", @"It's okay", @0], @[@"😕", @"Not quite", @-1]]) {
        MXMoodTile *tile = [[MXMoodTile alloc] initWithEmoji:t[0] caption:t[1] rating:[t[2] integerValue]];
        [tile addTarget:self action:@selector(moodTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tiles addObject:tile];
    }
    self.ratingTiles = tiles;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:tiles];
    row.distribution = UIStackViewDistributionFillEqually;
    row.spacing = 10;

    UIView *field = [UIView new];
    field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    field.layer.cornerRadius = 16;
    field.layer.borderWidth = 1;
    field.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    self.ratingNote = [UITextField new];
    self.ratingNote.textColor = MXDream.text;
    self.ratingNote.font = [MXDream rounded:15 weight:UIFontWeightRegular];
    self.ratingNote.tintColor = MXDream.pink;
    self.ratingNote.keyboardAppearance = UIKeyboardAppearanceDark;
    self.ratingNote.returnKeyType = UIReturnKeyDone;
    self.ratingNote.delegate = self;
    self.ratingNote.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Anything to change next time? (optional)"
        attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.4]}];
    self.ratingNote.translatesAutoresizingMaskIntoConstraints = NO;
    [field addSubview:self.ratingNote];

    MXGradientButton *done = [[MXGradientButton alloc] initWithTitle:@"Done" symbol:nil height:52];
    [done addTarget:self action:@selector(finishRating) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *later = [[MXGlassButton alloc] initWithTitle:@"Not now" symbol:nil height:40];
    [later addTarget:self action:@selector(skipRating) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, sub, row, field, done, [self centered:later]]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    [stack setCustomSpacing:6 afterView:title];
    [stack setCustomSpacing:20 afterView:sub];
    [stack setCustomSpacing:18 afterView:field];
    [stack setCustomSpacing:8 afterView:done];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:stack];

    UILayoutGuide *safe = overlay.safeAreaLayoutGuide;
    self.ratingBottom = [card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12 - self.keyboardLift];
    NSLayoutConstraint *wide = [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-24];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [outside.topAnchor constraintEqualToAnchor:overlay.topAnchor],
        [outside.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor],
        [outside.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor],
        [outside.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor],
        self.ratingBottom, wide,
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.widthAnchor constraintLessThanOrEqualToConstant:520],
        [card.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12],
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-14],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:22],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-22],
        [field.heightAnchor constraintEqualToConstant:48],
        [self.ratingNote.leadingAnchor constraintEqualToAnchor:field.leadingAnchor constant:14],
        [self.ratingNote.trailingAnchor constraintEqualToAnchor:field.trailingAnchor constant:-14],
        [self.ratingNote.topAnchor constraintEqualToAnchor:field.topAnchor],
        [self.ratingNote.bottomAnchor constraintEqualToAnchor:field.bottomAnchor],
    ]];

    [self.view layoutIfNeeded];
    overlay.alpha = 0;
    card.transform = CGAffineTransformMakeTranslation(0, 420);
    [UIView animateWithDuration:0.3 animations:^{ overlay.alpha = 1; }];
    [UIView animateWithDuration:0.6 delay:0.05 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:0
                     animations:^{ card.transform = CGAffineTransformIdentity; } completion:nil];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, title);
}

- (void)moodTapped:(MXMoodTile *)tile {
    [MXDream select];
    self.ratingValue = tile.rating;
    for (MXMoodTile *t in self.ratingTiles) t.chosen = t == tile;
}

- (void)finishRating {
    [self learnFromSession:self.ratingSession items:self.items removed:[self.removedItems copy] rating:self.ratingValue note:Trimmed(self.ratingNote.text)];
    [self.removedItems removeAllObjects];
    [self dismissRating];
    [MXToast show:@"Thanks, noted for next time ✨" in:self.view];
}

- (void)skipRating {
    [self learnFromSession:self.ratingSession items:self.items removed:[self.removedItems copy] rating:0 note:nil];
    [self.removedItems removeAllObjects];
    [self dismissRating];
}

- (void)dismissRating {
    UIView *overlay = self.ratingOverlay;
    self.ratingOverlay = nil;
    self.ratingBottom = nil;
    self.ratingNote = nil;
    [self.view endEditing:YES];
    [UIView animateWithDuration:0.3 animations:^{ overlay.alpha = 0; } completion:^(BOOL f) { [overlay removeFromSuperview]; }];
}

- (void)learnFromSession:(NSString *)sessionId items:(NSArray<YTMUPlaylistItem *> *)items
                 removed:(NSArray<YTMUPlaylistItem *> *)removedItems rating:(NSInteger)rating note:(NSString *)note {
    if (!sessionId) return;
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];
    [memory setRating:rating note:note forSession:sessionId];

    NSMutableArray *kept = [NSMutableArray array], *removed = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) if (it.features) [kept addObject:it.features];
    for (YTMUPlaylistItem *it in removedItems) if (it.features) [removed addObject:it.features];
    [memory learnFromKept:kept removed:removed rating:rating];

    // "no Hindi songs", "never Drake" become rules for every later playlist.
    if (note.length) [memory addStandingRulesFrom:[YTMUVibeInterpreter localInterpret:note sources:3]];

    // With an AI key, also keep a written summary of the user's taste.
    NSDictionary *s = [memory sessionWithId:sessionId];
    if ([YTMUAIClient isConfigured] && s) {
        NSString *feedback = [NSString stringWithFormat:@"Asked for: %@\nKept: %@\nRemoved: %@\nRating: %@\nNote: %@",
            s[@"prompt"], [s[@"kept"] componentsJoinedByString:@"; "],
            [s[@"removed"] count] ? [s[@"removed"] componentsJoinedByString:@"; "] : @"none",
            rating > 0 ? @"liked the playlist" : rating < 0 ? @"disliked the playlist" : @"no rating", note.length ? note : @"none"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *profile = [YTMUAIClient updatedProfileFrom:memory.profile feedback:feedback error:nil];
            if (profile.length) [memory setProfile:profile];
        });
    }
}

#pragma mark - Keyboard

- (void)keyboardWillChange:(NSNotification *)n {
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:end fromView:nil];
    BOOL hiding = [n.name isEqualToString:UIKeyboardWillHideNotification];
    CGFloat overlap = hiding ? 0 : MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    self.keyboardLift = MAX(0, overlap - self.view.safeAreaInsets.bottom);

    self.refineBottom.constant = -8 - self.keyboardLift;
    self.ratingBottom.constant = -12 - self.keyboardLift;
    UIEdgeInsets inset = self.composer.contentInset;
    inset.bottom = self.keyboardLift;
    self.composer.contentInset = inset;
    self.composer.verticalScrollIndicatorInsets = inset;
    [self updateTableInsets];

    double duration = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    NSUInteger curve = [n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
    [UIView animateWithDuration:duration delay:0 options:(curve << 16) | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ [self.view layoutIfNeeded]; } completion:nil];
    if (!hiding && self.promptView.isFirstResponder) [self scrollPromptIntoView];
}

@end
