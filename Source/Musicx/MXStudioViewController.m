#import "MXStudioPrivate.h"
#import "MXSettingsController.h"
#import "MXKeyFlow.h"
#import "MXPrefs.h"
#import "MXPlayer.h"
#import "MXTalkCard.h"
#import "../AIPlaylist/YTMUPlayLinks.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUSpoken.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"
#import "../AIPlaylist/YTMURules.h"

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

static NSString *Trimmed(NSString *s) {
    return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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

// A small capsule pointing at a setup step that's still missing: a coloured
// dot, a short line, a chevron. Grows to two lines on a narrow screen.
@interface MXBubble : UIControl
- (instancetype)initWithDot:(UIColor *)color;
- (void)setText:(NSString *)text dot:(UIColor *)color;
@end

@implementation MXBubble {
    UILabel *_label;
    UIView *_dot;
}

- (instancetype)initWithDot:(UIColor *)color {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        self.layer.cornerRadius = 17;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _dot = [UIView new];
        _dot.layer.cornerRadius = 3.5;
        _dot.layer.shadowRadius = 4;
        _dot.layer.shadowOpacity = 0.9;
        _dot.layer.shadowOffset = CGSizeZero;
        _label = Label(nil, [MXDream fixedRounded:13 weight:UIFontWeightSemibold], MXDream.text);
        _label.numberOfLines = 0;
        UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]]];
        chevron.tintColor = MXDream.tertiaryText;
        for (UIView *v in @[_dot, chevron]) {
            [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        }
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_dot, _label, chevron]];
        row.spacing = 8;
        row.alignment = UIStackViewAlignmentCenter;
        row.userInteractionEnabled = NO;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [_dot.widthAnchor constraintEqualToConstant:7],
            [_dot.heightAnchor constraintEqualToConstant:7],
            [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
            [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8],
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:13],
            [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:34],
        ]];
        [self setText:nil dot:color];
    }
    return self;
}

- (void)setText:(NSString *)text dot:(UIColor *)color {
    if (![_label.text isEqualToString:text]) _label.text = text;
    _dot.backgroundColor = color;
    _dot.layer.shadowColor = color.CGColor;
    self.accessibilityLabel = text;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.14 : 0.07];
        self.transform = highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - Studio

// The studio that closed to play its playlist: ✨ opens it again, playlist and all.
static MXStudioViewController *sKept;

@implementation MXStudioViewController

+ (instancetype)studio {
    MXStudioViewController *kept = sKept;
    sKept = nil;
    if (kept && !kept.presentingViewController && !kept.view.window) return kept;
    return [self new];
}

// The studio a page was opened from, if it was.
static MXStudioViewController *Under(UIViewController *page) {
    for (UIViewController *vc = page; vc; vc = vc.presentingViewController)
        if ([vc isKindOfClass:[MXStudioViewController class]]) return (MXStudioViewController *)vc;
    return nil;
}

// Does it in the studio the page was opened from, else in one over it.
static void InStudio(UIViewController *page, void (^then)(MXStudioViewController *)) {
    MXStudioViewController *under = Under(page);
    if (under) { [under dismissViewControllerAnimated:YES completion:^{ then(under); }]; return; }
    MXStudioViewController *studio = [MXStudioViewController studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [page presentViewController:studio animated:YES completion:^{ then(studio); }];
}

+ (void)make:(YTMUStart *)start from:(UIViewController *)page {
    if (start && page) InStudio(page, ^(MXStudioViewController *studio) { [studio make:start]; });
}

+ (void)makeFor:(NSString *)request from:(UIViewController *)page {
    if (!Trimmed(request).length || !page) return;
    InStudio(page, ^(MXStudioViewController *studio) {
        __weak MXStudioViewController *weakStudio = studio;
        [studio startOverAsking:^{ [weakStudio setPrompt:Trimmed(request)]; [weakStudio generate]; }];
    });
}

+ (void)play:(NSArray<YTMUTrack *> *)songs at:(NSUInteger)index from:(UIViewController *)page {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSUInteger start = NSNotFound;
    for (NSUInteger i = 0; i < songs.count; i++) {
        if (!songs[i].videoId.length) continue;
        if (i >= index && start == NSNotFound) start = ids.count;
        [ids addObject:songs[i].videoId];
    }
    if (start == NSNotFound) return;
    MXStudioViewController *under = Under(page);
    if (under.state == MXStudioStateResult && under.items.count) sKept = under; // ✨ brings it back
    [MXPlayer closeMusicxScreens:^{ [MXPlayer playIds:ids from:start savedPlaylist:nil done:nil]; }];
}

- (NSArray<YTMUPlaylistItem *> *)items { return self.shown.items; }

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    self.view.tintColor = MXDream.pink;

    self.hand = [YTMUByHand new];
    self.background = [MXDreamBackgroundView new];
    [self fill:self.background];
    [self buildComposer];
    [self buildDreaming];
    [self buildResult];
    [self buildCreatePill];
    [self buildTopBar];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(libraryProgress) name:YTMULibraryProgressNotification object:nil];
    [nc addObserver:self selector:@selector(playRecorded) name:YTMUListenLogDidRecordNotification object:nil];
    [nc addObserver:self selector:@selector(setupChanged) name:YTMUAIModelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(setupChanged) name:MXKeyFlowChangedNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:MXThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(accountChanged) name:YTMUAccountDidChangeNotification object:nil];
    self.place = [YTMUAccount shared].place;

    if (self.initialPrompt.length) self.promptView.text = self.initialPrompt;
    [self promptChanged];
    [self readNow];
    [self setState:MXStudioStateCompose animated:NO];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_placeholderTimer invalidate];
    [_buildingEngine cancel]; // closed while making a playlist: stop the work behind it
    [_engine cancel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRecents];
    [[YTMULibrary shared] refreshCounts]; // the bubble's percentage; it posts progress when counted
    [self setupChanged];
    [self startPlaceholderTimer];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Gets to know songs not looked up yet while you type, so the playlist is quicker.
    YTMULibrary *library = [YTMULibrary shared];
    if ([library hasSavedCopy]) [library analyzeInBackground];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self endTalk];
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
    [self fitPrompt];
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

// The top of the colour wash, so the fade under the buttons doesn't show as a band.
- (NSArray *)topFadeColors {
    return @[(id)[MXDream.washTop colorWithAlphaComponent:0.9].CGColor, (id)[MXDream.washTop colorWithAlphaComponent:0].CGColor];
}

- (void)themeChanged {
    self.topFadeLayer.colors = [self topFadeColors];
    [self showAccountPhoto];
}

// Your picture at the top right, like YouTube Music's: it opens your Musicx page. Until
// Musicx has found the picture, a person on the account colour.
- (void)showAccountPhoto {
    UIImage *photo = [MXDream accountPhoto];
    if (photo) {
        self.accountPhotoView.image = photo;
        self.accountPhotoView.contentMode = UIViewContentModeScaleAspectFill;
        self.accountButton.backgroundColor = nil;
    } else {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
        self.accountPhotoView.image = [UIImage systemImageNamed:@"person.fill" withConfiguration:config];
        self.accountPhotoView.tintColor = MXDream.text;
        self.accountPhotoView.contentMode = UIViewContentModeCenter;
        self.accountButton.backgroundColor = MXDream.control;
    }
}

- (void)buildTopBar {
    // Darkens the very top a little so the floating buttons and status bar stay readable over the list.
    self.topFade = [UIView new];
    self.topFade.userInteractionEnabled = NO;
    self.topFadeLayer = [CAGradientLayer layer];
    self.topFadeLayer.colors = [self topFadeColors];
    [self.topFade.layer addSublayer:self.topFadeLayer];

    self.leftButton = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    [self.leftButton addTarget:self action:@selector(leftTapped) forControlEvents:UIControlEventTouchUpInside];
    self.undoButton = [MXGlassButton circleWithSymbol:@"arrow.uturn.backward" size:40];
    self.undoButton.accessibilityLabel = @"Undo";
    [self.undoButton addTarget:self action:@selector(undo) forControlEvents:UIControlEventTouchUpInside];
    self.redoButton = [MXGlassButton circleWithSymbol:@"arrow.uturn.forward" size:40];
    self.redoButton.accessibilityLabel = @"Redo";
    [self.redoButton addTarget:self action:@selector(redo) forControlEvents:UIControlEventTouchUpInside];
    self.topTitle = MXLabel(@"Musicx AI", 17, UIFontWeightSemibold, MXDream.text);
    self.topTitle.accessibilityTraits = UIAccessibilityTraitHeader;
    self.topTitle.alpha = 0;

    self.accountButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.accountButton.accessibilityLabel = @"Your Musicx";
    self.accountButton.layer.cornerRadius = 18;
    self.accountButton.clipsToBounds = YES;
    [self.accountButton addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    self.accountPhotoView = [UIImageView new];
    self.accountPhotoView.contentMode = UIViewContentModeScaleAspectFill;
    self.accountPhotoView.userInteractionEnabled = NO;
    self.accountPhotoView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.accountButton addSubview:self.accountPhotoView];

    for (UIView *v in @[self.topFade, self.leftButton, self.topTitle, self.undoButton, self.redoButton, self.accountButton]) {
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
        [self.topTitle.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.topTitle.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
        [self.redoButton.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
        [self.redoButton.trailingAnchor constraintEqualToAnchor:self.accountButton.leadingAnchor constant:-12],
        [self.undoButton.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
        [self.undoButton.trailingAnchor constraintEqualToAnchor:self.redoButton.leadingAnchor constant:-8],
        [self.accountButton.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
        [self.accountButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
        [self.accountButton.widthAnchor constraintEqualToConstant:36],
        [self.accountButton.heightAnchor constraintEqualToConstant:36],
        [self.accountPhotoView.topAnchor constraintEqualToAnchor:self.accountButton.topAnchor],
        [self.accountPhotoView.bottomAnchor constraintEqualToAnchor:self.accountButton.bottomAnchor],
        [self.accountPhotoView.leadingAnchor constraintEqualToAnchor:self.accountButton.leadingAnchor],
        [self.accountPhotoView.trailingAnchor constraintEqualToAnchor:self.accountButton.trailingAnchor],
    ]];
    [self showAccountPhoto];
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

    UILabel *overlineText = [UILabel new];
    overlineText.attributedText = [[NSAttributedString alloc] initWithString:@"✦  MUSICX AI" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:13 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.6}];
    UIStackView *overline = [[UIStackView alloc] initWithArrangedSubviews:@[overlineText]];
    overline.spacing = 10;
    overline.alignment = UIStackViewAlignmentCenter;
    MXGradientLabel *line1 = [MXGradientLabel new], *line2 = [MXGradientLabel new];
    line1.label.font = line2.label.font = [MXDream fixedRounded:36 weight:UIFontWeightHeavy];
    [line1 setText:@"What's the vibe"];
    [line2 setText:[self whenText]];
    line1.accessibilityLabel = [NSString stringWithFormat:@"What's the vibe %@", [self whenText]];
    line2.isAccessibilityElement = NO;
    UILabel *sub = Label(@"Tell me a mood, a moment or a song you love, and I'll make the playlist.",
                         [MXDream rounded:16 weight:UIFontWeightRegular], MXDream.secondaryText);
    sub.numberOfLines = 0;

    // The prompt: a glass card.
    self.promptGlow = [UIView new];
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
    self.promptView.textContainerInset = UIEdgeInsetsMake(18, 18, 6, 18);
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

    // Under the words: something to start with or a way to start over, talking, and off it goes.
    __weak typeof(self) weakSelf = self;
    self.spareIcon = [UIImageView new];
    self.spareIcon.tintColor = MXDream.secondaryText;
    self.spareLabel = MXLabel(nil, 15, UIFontWeightSemibold, MXDream.secondaryText);
    self.spareLabel.numberOfLines = 1;
    UIStackView *spare = [[UIStackView alloc] initWithArrangedSubviews:@[self.spareIcon, self.spareLabel]];
    spare.spacing = 8;
    spare.alignment = UIStackViewAlignmentCenter;
    self.spareButton = [MXTap new];
    [self.spareButton hold:spare top:12 side:6 bottom:12];
    self.spareButton.onTap = ^{ [weakSelf spareTapped]; };
    self.micIcon = [[UIImageView alloc] initWithImage:MXSymbol(@"mic", 17, UIImageSymbolWeightSemibold)];
    self.micIcon.contentMode = UIViewContentModeCenter;
    self.micButton = [MXTap new];
    [self.micButton hold:self.micIcon top:0 side:0 bottom:0];
    self.micButton.layer.cornerRadius = 21;
    self.micButton.accessibilityLabel = @"Talk instead of typing";
    self.micButton.onTap = ^{ [weakSelf talkForPrompt]; };
    self.micButton.hidden = ![MXTalk allowedInThisBuild]; // iOS closes an app that asks without saying why
    self.createLabel = MXLabel(@"Create", 15, UIFontWeightSemibold, MXDream.night);
    self.createLabel.numberOfLines = 1;
    self.createButton = [MXTap new];
    [self.createButton hold:self.createLabel top:0 side:19 bottom:0];
    self.createButton.layer.cornerRadius = 21;
    self.createButton.accessibilityLabel = @"Create my playlist";
    self.createButton.onTap = ^{ [weakSelf generate]; };
    for (UIView *v in @[self.spareButton, self.micButton, self.createButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.promptCard.contentView addSubview:v];
    }
    [self.createButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.createLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *content = self.promptCard.contentView;
    self.promptHigh = [self.promptGlow.heightAnchor constraintEqualToConstant:164];
    self.promptLow = [self.promptView.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-60]; // over the buttons
    [NSLayoutConstraint activateConstraints:@[
        [self.promptCard.topAnchor constraintEqualToAnchor:self.promptGlow.topAnchor],
        [self.promptCard.bottomAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor],
        [self.promptCard.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor],
        [self.promptCard.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor],
        self.promptHigh,
        [self.promptView.topAnchor constraintEqualToAnchor:content.topAnchor],
        self.promptLow,
        [self.promptView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.promptView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.placeholderLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [self.placeholderLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [self.placeholderLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [self.spareButton.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
        [self.spareButton.centerYAnchor constraintEqualToAnchor:self.createButton.centerYAnchor],
        [self.spareButton.trailingAnchor constraintLessThanOrEqualToAnchor:self.micButton.leadingAnchor constant:-6],
        [self.micButton.widthAnchor constraintEqualToConstant:42],
        [self.micButton.heightAnchor constraintEqualToConstant:42],
        [self.micButton.trailingAnchor constraintEqualToAnchor:self.createButton.leadingAnchor constant:-8],
        [self.micButton.centerYAnchor constraintEqualToAnchor:self.createButton.centerYAnchor],
        [self.createButton.heightAnchor constraintEqualToConstant:42],
        [self.createButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
        [self.createButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
    ]];

    UILabel *vibesHeader = SectionHeader(@"TRY A VIBE");
    UIScrollView *vibes = [self chipRow:Vibes() action:@selector(vibeTapped:)];
    vibes.clipsToBounds = NO; // chips run on past the margins as you scroll
    UILabel *fromHeader = SectionHeader(@"MADE FROM");
    self.sourcePicker = [[MXPillPicker alloc] initWithItems:@[@"♥ Liked", @"↺ History", @"✦ Both", @"🌍 Everywhere"]];
    self.sourcePicker.selectedIndex = MAX(0, MIN(3, MXPrefInteger(MXStudioSourceKey, 2)));
    [self.sourcePicker addTarget:self action:@selector(sourceChanged) forControlEvents:UIControlEventValueChanged];
    self.sourceCaption = Label(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.sourceCaption.numberOfLines = 0;
    self.sourceCaption.textAlignment = NSTextAlignmentCenter;
    [self updateSourceCaption];

    self.recentHeader = SectionHeader(@"RECENT");
    self.recentStack = [UIStackView new];
    self.recentStack.axis = UILayoutConstraintAxisVertical;
    self.recentStack.spacing = 8;

    self.footerLabel = Label(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.footerLabel.numberOfLines = 0;
    self.footerLabel.textAlignment = NSTextAlignmentCenter;

    // Small bubbles for the setup steps still missing, under the subtitle.
    self.subtitleLabel = sub;
    self.libraryBubble = [[MXBubble alloc] initWithDot:MXDream.sky];
    [self.libraryBubble addTarget:self action:@selector(libraryBubbleTapped) forControlEvents:UIControlEventTouchUpInside];
    self.keyBubble = [[MXBubble alloc] initWithDot:MXDream.pink];
    [self.keyBubble addTarget:self action:@selector(keyBubbleTapped) forControlEvents:UIControlEventTouchUpInside];
    self.bubbleStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.libraryBubble, self.keyBubble]];
    self.bubbleStack.axis = UILayoutConstraintAxisVertical;
    self.bubbleStack.alignment = UIStackViewAlignmentLeading;
    self.bubbleStack.spacing = 8;

    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[overline, line1, line2, sub, self.bubbleStack]];
    head.spacing = 12;
    [head setCustomSpacing:10 afterView:overline];
    [head setCustomSpacing:0 afterView:line1];
    [head setCustomSpacing:14 afterView:sub];
    UIStackView *rest = [[UIStackView alloc] initWithArrangedSubviews:@[vibesHeader, vibes, fromHeader, self.sourcePicker, self.sourceCaption,
                                                                        self.recentHeader, self.recentStack, self.footerLabel]];
    rest.spacing = 12;
    [rest setCustomSpacing:26 afterView:vibes];
    [rest setCustomSpacing:8 afterView:self.sourcePicker];
    [rest setCustomSpacing:34 afterView:self.sourceCaption];
    [rest setCustomSpacing:28 afterView:self.recentStack];
    self.headStack = head;
    self.restStack = rest;
    UIView *chips = [self buildChips];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[head, self.promptGlow, chips, rest]];
    head.axis = rest.axis = stack.axis = UILayoutConstraintAxisVertical;
    [stack setCustomSpacing:24 afterView:head];
    [stack setCustomSpacing:22 afterView:self.promptGlow];
    [stack setCustomSpacing:28 afterView:chips];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    self.composerStack = stack;
    [self updateBubbles];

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

- (void)libraryProgress {
    [self updateFooter];
    [self updateBubbles];
    // While the library is read for a playlist, say how far it has got (also when
    // another part of the app started reading it and this playlist waits for it).
    NSString *text = [YTMULibrary shared].loadingText;
    if (self.loadingLibrary && self.state == MXStudioStateDreaming && text.length) [self setDreamStatusText:text];
}

- (void)updateFooter {
    NSString *ai = ![YTMUAIClient isConfigured] ? @"Everything runs on your phone."
        : [YTMUAIClient whyNotWorking] ?: [NSString stringWithFormat:@"%@ helps understand your words and songs.", [YTMUAIClient modelName]];
    self.footerLabel.text = [NSString stringWithFormat:@"Songs only ever come from your music and YouTube Music.\n%@", ai];
}

// Another account, or nobody, is signed in. A playlist made for the last one, or being made,
// is closed; what was typed stays. One being saved is still noted for the account it's for.
- (void)accountChanged {
    MXStudioViewController *me = self; // sKept may be all that holds it
    if (sKept == me) sKept = nil;
    YTMUAccountPlace *now = [YTMUAccount shared].place;
    if (me.findingAccount || now == me.place) return; // the one being made takes whoever it turns out to be
    NSString *text = YTMUSwitchedText(!now.name, !me.place.name);
    me.place = now;
    [me endTalk];
    [me closeListPages]; // about that playlist, or what was typed
    me.loadingLibrary = NO;
    if (me.state != MXStudioStateCompose || me.busy) [me startOver];
    else { [me reloadRecents]; [me setupChanged]; }
    [me readNow]; // other artists, and rules of its own
    [[YTMULibrary shared] refreshCounts];
    if (text && me.view.window) [MXToast show:text in:me.view];
}

// A key was added, checked or removed, the model changed, or settings closed.
- (void)setupChanged {
    [self updateFooter];
    [self updateBubbles];
}

#pragma mark - Bubbles

// What the library bubble says, or nil when the library is analyzed.
- (NSString *)libraryBubbleText {
    YTMULibrary *library = [YTMULibrary shared];
    YTMULibraryStage stage = library.stage;
    if (stage == YTMULibraryStageDone) return nil;
    NSUInteger total = library.totalCount;
    if (stage == YTMULibraryStageListening) { // the details are in: listening is a bonus, said quietly
        long heard = total ? (long)floor(100.0 * MIN(library.heardCount, total) / total) : 0;
        return library.isAnalyzing ? [NSString stringWithFormat:@"Listening to your songs · %ld%%", heard]
                                   : [NSString stringWithFormat:@"Songs %ld%% heard · tap to continue", heard];
    }
    long percent = total ? (long)floor(100.0 * MIN(library.analyzedCount, total) / total) : 0;
    if (library.isAnalyzing) return total ? [NSString stringWithFormat:@"Analyzing your library · %ld%%", percent] : @"Analyzing your library…";
    if (![library wasStarted] || (!total && library.problem)) return @"Library not analyzed · needed for good results";
    return total ? [NSString stringWithFormat:@"Library %ld%% analyzed · tap to continue", percent] : nil; // counts on their way
}

- (void)updateBubbles {
    if (!self.bubbleStack) return;
    NSString *library = [self libraryBubbleText];
    [self.libraryBubble setText:library dot:MXDream.sky];

    NSString *key = nil;
    UIColor *keyDot = MXDream.pink;
    if ([MXKeyFlow checkingProvider]) key = @"Checking your AI key…";
    else if (![YTMUAIClient isConfigured]) // a saved key they chose not to use is their choice
        key = [YTMUAIClient geminiKey].length || [YTMUAIClient claudeKey].length ? nil : @"No AI key · needed for good results";
    else if ([YTMUAIClient keyProblemFor:[YTMUAIClient provider]]) { key = @"AI key not working · tap to fix"; keyDot = MXDream.peach; }
    [self.keyBubble setText:key dot:keyDot];

    BOOL showLibrary = library != nil, showKey = key != nil, any = showLibrary || showKey;
    BOOL same = self.libraryBubble.hidden == !showLibrary && self.keyBubble.hidden == !showKey && self.bubbleStack.hidden == !any;
    void (^change)(void) = ^{
        // Only what changes: setting hidden again inside an animation confuses UIStackView.
        if (self.libraryBubble.hidden != !showLibrary) self.libraryBubble.hidden = !showLibrary;
        if (self.keyBubble.hidden != !showKey) self.keyBubble.hidden = !showKey;
        if (self.bubbleStack.hidden != !any) self.bubbleStack.hidden = !any;
        self.libraryBubble.alpha = showLibrary;
        self.keyBubble.alpha = showKey;
    };
    if (same || !self.view.window) { change(); return; }
    [UIView animateWithDuration:0.3 animations:^{
        change();
        [self.composer layoutIfNeeded];
    }];
}

- (void)libraryBubbleTapped {
    [MXDream tap];
    YTMULibrary *library = [YTMULibrary shared];
    if (!library.isAnalyzing && ![library isComplete]) [library carryOn]; // start, or go on
    [self openSettingsOn:YTMUAccountTabLibrary];
}

- (void)keyBubbleTapped {
    if ([MXKeyFlow checkingProvider]) return;
    if (![YTMUAIClient isConfigured]) {
        [MXDream tap];
        [MXKeyFlow offerGeminiKeyFrom:self];
    } else {
        [self openSettings]; // the key that stopped working, to fix
    }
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
    self.progressBar = [MXProgressBar new];
    self.progressBar.showsPercent = YES;
    // Only the very first time, while the liked songs and history are read for the first time.
    self.dreamHint = Label(@"The first one takes a little longer while I read your liked songs and history.",
                           [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    self.dreamHint.numberOfLines = 0;
    self.dreamHint.textAlignment = NSTextAlignmentCenter;
    self.dreamHint.hidden = YES;
    MXGlassButton *cancel = [[MXGlassButton alloc] initWithTitle:@"Cancel" symbol:nil height:40];
    [cancel addTarget:self action:@selector(cancelDreaming) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.orb, self.dreamStatus, self.progressBar, self.dreamHint, cancel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    [stack setCustomSpacing:28 afterView:self.orb];
    [stack setCustomSpacing:18 afterView:self.dreamStatus];
    [stack setCustomSpacing:20 afterView:self.progressBar];
    [stack setCustomSpacing:32 afterView:self.dreamHint];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dreaming addSubview:stack];
    NSLayoutConstraint *wide = [stack.widthAnchor constraintEqualToAnchor:self.dreaming.widthAnchor constant:-64];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [stack.centerXAnchor constraintEqualToAnchor:self.dreaming.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.dreaming.centerYAnchor constant:-16],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:420],
        [self.orb.widthAnchor constraintEqualToConstant:210],
        [self.orb.heightAnchor constraintEqualToConstant:210],
        [self.progressBar.widthAnchor constraintEqualToAnchor:stack.widthAnchor multiplier:0.8],
        [self.progressBar.widthAnchor constraintLessThanOrEqualToConstant:300],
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

#pragma mark - States

- (void)setState:(MXStudioState)state animated:(BOOL)animated {
    self.state = state;
    [self endTalk];
    if (state != MXStudioStateResult) [MXUndoToast hideIn:self.view];
    [self.view endEditing:YES];
    [self stopTyping];
    NSArray<UIView *> *views = @[self.composer, self.dreaming, self.tableView, self.changeBar];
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
        self.leftButton.alpha = self.accountButton.alpha = self.topFade.alpha = chrome ? 1 : 0;
        [self updateListButtons];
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
    self.leftButton.userInteractionEnabled = self.accountButton.userInteractionEnabled = chrome;
    if (animated) [UIView animateWithDuration:0.5 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:done];
    else { apply(); done(YES); }
    [self updateTableInsets];
}

- (void)leftTapped {
    if (self.state == MXStudioStateResult) [self startOverAsking];
    else if (self.typing) [self stopTyping];
    else [self close];
}

- (void)close {
    if (sKept == self) sKept = nil;
    [self.placeholderTimer invalidate];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)openSettings {
    [MXDream tap];
    [self openSettingsOn:-1];
}

- (void)openSettingsOn:(NSInteger)tab {
    __weak typeof(self) weakSelf = self;
    [self presentViewController:[MXSettingsController screenOn:tab fromStudio:YES onClose:^{ [weakSelf setupChanged]; }] animated:YES completion:nil];
}

#pragma mark - Prompt

- (void)promptChanged {
    self.placeholderLabel.hidden = self.promptView.text.length > 0;
    BOOL empty = !Trimmed(self.promptView.text).length && !self.hand.any;
    // With nothing typed talking is what stands out; then making the playlist.
    UIColor *quiet = [UIColor colorWithWhite:1 alpha:0.13];
    self.micButton.backgroundColor = empty ? [UIColor whiteColor] : quiet;
    self.micIcon.tintColor = empty ? MXDream.night : MXDream.text;
    self.createButton.backgroundColor = empty ? quiet : [UIColor whiteColor];
    self.createLabel.textColor = empty ? [UIColor colorWithWhite:1 alpha:0.5] : MXDream.night;
    self.spareIcon.image = MXSymbol(!empty ? @"xmark" : [UIImage systemImageNamed:@"dice"] ? @"dice" : @"shuffle", 15, UIImageSymbolWeightSemibold);
    self.spareLabel.text = self.spareButton.accessibilityLabel = empty ? @"Surprise me" : @"Clear";
    self.createPill.enabled = !empty;
    [self fitPrompt];
}

- (void)spareTapped {
    if (!self.promptView.text.length && !self.hand.any) { [self surprise]; return; }
    self.promptView.text = nil;
    [self.hand clear];
    [self promptChanged];
    [self readNow];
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
    [self.hand clear];
    [self promptChanged];
    [self readNow];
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
        case 3: return YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
        default: return YTMULibrarySourceBoth;
    }
}

- (void)sourceChanged {
    MXSetPrefInteger(MXStudioSourceKey, self.sourcePicker.selectedIndex);
    [UIView transitionWithView:self.sourceCaption duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self updateSourceCaption]; } completion:nil];
    [self readNow];
}

- (void)updateSourceCaption {
    NSArray *captions = @[@"Only songs you've liked.",
                          @"Only songs you've played.",
                          @"Songs you've liked or played.",
                          @"Your music plus new finds from all of YouTube Music."];
    NSInteger i = self.sourcePicker.selectedIndex;
    self.sourceCaption.text = captions[MAX(0, MIN(i, (NSInteger)captions.count - 1))];
}

#pragma mark - Talking

// Listens, shows the words as they come, and leaves them in the box: nothing is made or changed
// until they say so.
- (void)talkForChange {
    if (self.talk || self.talkOver || self.busy) return;
    __weak typeof(self) weakSelf = self;
    self.talkOver = [MXTalkOver on:self typed:self.changeField.text done:^(NSString *text) {
        weakSelf.talkOver = nil;
        if (text) weakSelf.changeField.text = text;
    }];
}

- (void)talkForPrompt {
    if (self.talk || self.talkOver || self.busy) return;
    [self.view endEditing:YES];
    MXTalk *talk = [MXTalk new];
    self.talk = talk;
    NSString *typed = self.promptView.text;
    __weak typeof(self) weakSelf = self;
    __block __weak MXTalkCard *card = nil;
    // Not before the microphone is really open: iOS may still be asking whether it may.
    MXTalkCard *(^shown)(void) = ^MXTalkCard *{
        MXStudioViewController *s = weakSelf;
        if (!card && s.talk && !s.talkView) card = [s showTalk:typed];
        return card;
    };
    talk.onLevel = ^(CGFloat level) { [shown() showLevel:level]; };
    talk.onWords = ^(NSString *text) { [shown() showWords:text]; };
    __weak MXTalk *weakTalk = talk;
    talk.onEnd = ^(NSString *text, NSString *problem, BOOL inSettings) {
        // After it has put the sound back and is done with itself.
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || !weakTalk || s.talk != weakTalk) return;
            [s endTalk];
            if (problem) { [MXTalkOver say:problem inSettings:inSettings on:s]; return; }
            if (!text.length) { [MXToast show:@"I didn't hear anything" in:s.view]; return; }
            [MXDream success];
            [s setPrompt:[YTMUSpoken adding:text to:typed]];
            if (MXPrefBool(MXCreateWhenDoneKey)) [s generate];
        });
    };
    [talk startWithArtists:[MXTalkOver artists]];
}

// In the place of the prompt; the rest of the page steps back.
- (MXTalkCard *)showTalk:(NSString *)typed {
    MXTalkCard *card = [[MXTalkCard alloc] initWithTyped:typed solid:NO];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakSelf = self;
    __weak MXTalkCard *weakCard = card;
    card.onForget = ^{ [weakSelf endTalk]; };
    card.onDone = ^{ [weakCard showEnding]; [weakSelf.talk stop]; };
    self.talkView = card;
    [self.promptGlow addSubview:card];
    UILabel *hint = MXLabel(@"Changed your mind? Just say so: “no wait, make it 30”.", 14, UIFontWeightRegular, MXDream.secondaryText);
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    self.talkHint = hint;
    [self.composer addSubview:hint];
    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:self.promptGlow.topAnchor],
        [card.bottomAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor],
        [card.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor],
        [hint.topAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor constant:14],
        [hint.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor constant:6],
        [hint.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor constant:-6],
    ]];
    self.composer.scrollEnabled = NO;
    [self scrollPromptIntoView];
    card.alpha = hint.alpha = 0;
    [UIView animateWithDuration:0.25 animations:^{
        card.alpha = hint.alpha = 1;
        [self composerSteppedBack:YES];
    }];
    return card;
}

- (void)composerSteppedBack:(BOOL)back {
    self.promptCard.alpha = back ? 0 : 1;
    self.headStack.alpha = back ? 0.3 : 1;
    self.bubbleStack.alpha = self.chipStack.alpha = self.restStack.alpha = back ? 0 : 1;
}

// Over: done, forgotten, or the page goes elsewhere. What was said is taken in onEnd.
- (void)endTalk {
    [self.talkOver cancel];
    self.talkOver = nil;
    [self.talk cancel];
    self.talk = nil;
    UIView *view = self.talkView, *hint = self.talkHint;
    if (!view) return;
    self.talkView = nil;
    self.talkHint = nil;
    view.userInteractionEnabled = NO;
    self.composer.scrollEnabled = YES;
    [UIView animateWithDuration:0.2 animations:^{
        view.alpha = hint.alpha = 0;
        [self composerSteppedBack:NO];
    } completion:^(BOOL done) { [view removeFromSuperview]; [hint removeFromSuperview]; }];
}

#pragma mark - Create

- (void)generate {
    if (self.busy) return;
    NSString *prompt = Trimmed(self.promptView.text);
    if (!prompt.length && !self.hand.any) {
        [MXDream warning];
        [self shakePrompt];
        [self.promptView becomeFirstResponder];
        return;
    }
    [self createFor:prompt start:nil];
}

// The playlist of a tile or a line of another page.
- (void)make:(YTMUStart *)start {
    __weak typeof(self) weakSelf = self;
    [self startOverAsking:^{ [weakSelf createFor:nil start:start]; }];
}

// From what they typed, or from a start made elsewhere.
- (void)createFor:(NSString *)prompt start:(YTMUStart *)start {
    if (self.busy) return;
    NSUInteger sources = [self selectedSources];
    YTMUByHand *hand = [self.hand copy]; // they may go on changing chips after a cancel
    NSUInteger token = ++self.generation;
    self.busy = YES;
    BOOL firstTime = ![[YTMULibrary shared] hasSavedCopy];
    self.findingAccount = YES;
    self.dreamHint.hidden = !firstTime;
    NSString *first = start ? [NSString stringWithFormat:@"Making “%@”…", start.title] : @"Reading your request…";
    self.dreamStatus.text = firstTime ? @"Reading your liked songs and history…" : first;
    [self.progressBar reset];
    [self.progressBar setProgress:0.02];
    self.loadingLibrary = YES;
    [self setState:MXStudioStateDreaming animated:YES];

    __weak typeof(self) weakSelf = self;
    // What's happening now (nil keeps the text) and how far along it all is, 0...1.
    void (^report)(NSString *, double) = ^(NSString *text, double fraction) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            if (text.length) [s setDreamStatusText:text];
            [s.progressBar setProgress:fraction];
        });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // The request is read while the library loads.
        __block YTMUVibeQuery *query = nil;
        __block NSString *readBy = nil, *whyNot = nil; // the AI that read it, or why none did
        dispatch_group_t reading = dispatch_group_create();
        dispatch_group_async(reading, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL ai = NO;
            if (start) {
                YTMUVibeQuery *q = [start query];
                // What to pick is known already; an AI knows more artists like them.
                if (start.words && [YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking]) {
                    YTMUVibeQuery *read = [YTMUVibeInterpreter interpret:start.words sources:q.sources usedAI:&ai];
                    if (ai && read.similarArtists.count) q.similarArtists = read.similarArtists;
                }
                [[YTMUUsual shared] fill:q];
                query = q;
                return;
            }
            YTMURules *rules = [YTMURules shared]; // their own words, and what to always remember
            [YTMUVibeInterpreter learnPlaylists:[[YTMULibrary shared] playlistLabels].allKeys];
            YTMUVibeQuery *q = rules ? [rules interpret:prompt byHand:hand sources:sources usedAI:&ai] : [YTMUVibeInterpreter interpret:prompt sources:sources usedAI:&ai];
            query = q;
            // Named now: another model can take over later if a free limit runs out.
            readBy = ai ? [YTMUAIClient modelName] : nil;
            if (!ai && [YTMUAIClient keyProblemFor:[YTMUAIClient provider]])
                whyNot = [NSString stringWithFormat:@"Your %@ key isn't working, so your phone read this request. Tap your picture at the top right to see why.", [YTMUAIClient providerName]];
            else if (!ai) whyNot = [YTMUAIClient whyNotWorking];
        });

        // Who's signed in may still be being checked, just after a switch: whose music it is comes first.
        [[YTMUAccount shared] passWithin:5];
        __block YTMULibrary *library = nil;
        dispatch_sync(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            library = [YTMULibrary shared];
            s.findingAccount = NO;
            s.place = [YTMUAccount shared].place;
            s.dreamHint.hidden = [library hasSavedCopy];
        });
        if (!library) return; // cancelled
        NSError *error = nil;
        __block NSUInteger pages = 0;
        NSArray *tracks = [library load:&error progress:^(NSString *text) {
            pages++;
            report(text, MIN(0.1, 0.02 + pages * 0.004));
        }];
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) weakSelf.loadingLibrary = NO; });
        if (!tracks || (!tracks.count && !(query.sources & YTMULibrarySourceEverywhere))) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) [weakSelf failWith:error]; });
            return;
        }
        if (weakSelf.generation != token) return; // cancelled, or another account's now
        [YTMUVibeInterpreter learnArtistsFrom:tracks];
        if (dispatch_group_wait(reading, DISPATCH_TIME_NOW) != 0) {
            NSString *who = [YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking]
                ? [NSString stringWithFormat:@"%@ is reading your request…", [YTMUAIClient modelName]] : @"Reading your request…";
            report(start ? first : who, 0.1);
            dispatch_group_wait(reading, DISPATCH_TIME_FOREVER);
        }
        if (!start) { // artists only known once the library is in; then what they chose themselves
            [YTMUVibeInterpreter applyKnownArtistsTo:query];
            YTMURules *rules = [YTMURules shared];
            query = rules ? [rules settle:query byHand:hand sources:sources] : [hand over:query];
        }
        if (weakSelf.generation != token) return;

        YTMUPlaylistEngine *engine = [[YTMUPlaylistEngine alloc] initWithLibrary:tracks];
        engine.playlistLabels = [library playlistLabels]; // their own playlists, by name
        weakSelf.buildingEngine = engine;
        if (weakSelf.generation != token) return; // cancelled just now
        engine.title = start.title;
        void (^step)(NSString *, double) = ^(NSString *text, double fraction) { report(text, 0.12 + 0.8 * MAX(0, MIN(1, fraction))); };
        NSArray *items = start.songs ? [engine listOf:start.songs for:query progress:step] : [engine buildFor:query progress:step];
        NSDictionary *name = nil;
        UIImage *cover = nil;
        if (items.count && weakSelf.generation == token) {
            report(@"Giving it a name…", 0.94);
            name = [engine nameFor:items];
            cover = [YTMUPlaylistEngine coverWithTitle:name[@"title"] query:engine.query variant:0];
        }
        MXShownList *list = items.count ? [MXShownList of:items in:engine] : nil;
        NSString *model = readBy;

        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            s.busy = NO;
            if (s.buildingEngine == engine) s.buildingEngine = nil;
            if (!items.count) {
                [s setState:MXStudioStateCompose animated:YES];
                [MXDream warning];
                [MXToast show:engine.shortfallNote.length ? engine.shortfallNote : @"Nothing fit that. Try something broader." in:s.view];
                return;
            }
            [s.progressBar setProgress:1];
            s.engine = engine;
            s.engineQueue = dispatch_queue_create("musicx.studio.list", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
            s.playlistTitle = name[@"title"];
            s.playlistDescription = name[@"description"];
            s.cover = cover;
            s.coverVariant = 0;
            s.understoodBy = model;
            s.fromPlays = start != nil;
            s.savedPlaylistId = nil;
            s.savedIds = nil;
            s.fresh = nil;
            s.changeField.text = nil;
            [s show:list];
            [s.tableView setContentOffset:CGPointMake(0, -s.tableView.adjustedContentInset.top) animated:NO];
            [s setState:MXStudioStateResult animated:YES];
            [MXDream success];
            if (whyNot) [MXToast show:whyNot in:s.view];
            [[YTMULibrary shared] analyzeInBackground]; // the rest of the library, for next time
        });
    });
}

- (void)cancelDreaming {
    self.generation++;
    [self.buildingEngine cancel];
    self.buildingEngine = nil;
    self.busy = NO;
    self.loadingLibrary = NO;
    self.findingAccount = NO;
    self.place = [YTMUAccount shared].place;
    [self reloadRecents]; // perhaps another account's by now
    [self setState:MXStudioStateCompose animated:YES];
}

- (void)failWith:(NSError *)error {
    self.busy = NO;
    self.loadingLibrary = NO;
    [self reloadRecents];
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

- (void)startOverAsking { [self startOverAsking:nil]; }

- (void)startOverAsking:(void (^)(void))then {
    if (self.saved || !self.items.count) {
        if (!then || self.state != MXStudioStateCompose || self.busy) [self startOver];
        if (then) then();
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Start a new one?"
        message:@"This playlist isn't saved yet." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Keep it" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Start new" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self startOver];
        if (then) then();
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)startOver {
    self.generation++;
    [self.buildingEngine cancel];
    self.buildingEngine = nil;
    [self.engine cancel]; // a change still being made
    self.busy = NO;
    self.engine = nil;
    self.engineQueue = nil;
    self.shown = nil;
    self.savedPlaylistId = nil;
    self.savedIds = nil;
    self.changeField.working = NO;
    [self.background setMoodEnergy:-1 valence:-1 animated:YES];
    [self reloadRecents];
    [self setupChanged];
    [self setState:MXStudioStateCompose animated:YES];
}

#pragma mark - Play

// Plays the whole list.
- (void)playAll {
    if (self.busy || !self.items.count) return;
    [MXDream tap];
    [self playFrom:0];
}

// Plays in YouTube Music's own player, from the song at row on, with the rest queued after it.
// Nothing is saved: a saved playlist is played as it is, an unsaved one through a temporary
// YouTube list. This screen closes so the player can take over, and is kept, so ✨ brings
// the playlist back.
- (void)playFrom:(NSUInteger)row {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSUInteger start = NSNotFound;
    for (NSUInteger i = 0; i < self.items.count; i++) {
        NSString *videoId = self.items[i].track.videoId;
        if (!videoId.length) continue;
        if (i >= row && start == NSNotFound) start = ids.count;
        [ids addObject:videoId];
    }
    if (start == NSNotFound) return;
    [[YTMUListenLog shared] markTryingOut:YTMUPlayOrder(ids, start, 50)];
    NSString *saved = self.saved ? self.savedPlaylistId : nil;
    sKept = self;
    [MXPlayer closeMusicxScreens:^{
        [MXPlayer playIds:ids from:start savedPlaylist:saved done:nil];
    }];
}

- (void)playRecorded {
    if (self.state == MXStudioStateResult && self.items.count && !self.busy) [self rebuildHero];
}

#pragma mark - Keyboard

- (void)keyboardWillChange:(NSNotification *)n {
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:end fromView:nil];
    BOOL hiding = [n.name isEqualToString:UIKeyboardWillHideNotification];
    CGFloat overlap = hiding ? 0 : MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    self.keyboardLift = MAX(0, overlap - self.view.safeAreaInsets.bottom);

    self.changeBottom.constant = -8 - self.keyboardLift;
    self.pillBottom.constant = -12 - self.keyboardLift;
    UIEdgeInsets inset = self.composer.contentInset;
    inset.bottom = self.keyboardLift + (self.typing ? 84 : 0); // and the button over it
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
