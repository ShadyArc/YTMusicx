#import "MXWelcomeController.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXLibraryViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMULibrary.h"

static UILabel *Text(NSString *text, UIFont *font, UIColor *color) {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = font;
    l.textColor = color;
    l.numberOfLines = 0;
    return l;
}

static UILabel *Heading(NSString *text) {
    UILabel *l = [UILabel new];
    l.attributedText = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:12 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.tertiaryText, NSKernAttributeName: @2}];
    return l;
}

static NSString *Number(NSUInteger n) {
    static NSNumberFormatter *f; static dispatch_once_t once;
    dispatch_once(&once, ^{ f = [NSNumberFormatter new]; f.numberStyle = NSNumberFormatterDecimalStyle; });
    return [f stringFromNumber:@(n)];
}

static UIStackView *Column(NSArray<UIView *> *views, CGFloat spacing) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = spacing;
    return s;
}

// One step on glass: "STEP 1", its title, why it's needed, then what's happening and its buttons.
static MXGlassView *StepCard(NSString *step, NSString *title, NSString *why, NSArray<UIView *> *rest) {
    UILabel *t = Text(title, [MXDream rounded:21 weight:UIFontWeightBold], MXDream.text);
    t.accessibilityTraits = UIAccessibilityTraitHeader;
    UILabel *w = Text(why, [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    UIStackView *stack = Column([@[Heading(step), t, w] arrayByAddingObjectsFromArray:rest], 12);
    [stack setCustomSpacing:6 afterView:stack.arrangedSubviews[0]];
    [stack setCustomSpacing:6 afterView:t];
    [stack setCustomSpacing:16 afterView:w];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    MXGlassView *card = [[MXGlassView alloc] initWithCornerRadius:24];
    [card.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-20],
    ]];
    return card;
}

@interface MXWelcomeController ()
@property (nonatomic, strong) UILabel *libraryCount, *libraryNote, *libraryDone, *libraryProblem;
@property (nonatomic, strong) MXProgressBar *libraryBar;
@property (nonatomic, strong) MXGradientButton *startButton;
@property (nonatomic, strong) MXGlassButton *findingButton, *foundButton;
@property (nonatomic, strong) UILabel *keyStatus, *keyDone, *keyNote, *keyProblem;
@property (nonatomic, strong) MXGradientButton *getKeyButton;
@property (nonatomic, strong) MXGlassButton *pasteButton;
@property (nonatomic, strong) MXGradientButton *doneButton;
@property (nonatomic, strong) MXGlassButton *notNowButton;
@property (nonatomic, strong) UILabel *laterLabel;
@property (nonatomic, strong) UIView *fade;
@property (nonatomic, strong) CAGradientLayer *fadeLayer;
@end

@implementation MXWelcomeController

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    self.view.tintColor = MXDream.pink;

    MXDreamBackgroundView *sky = [MXDreamBackgroundView new];
    [self pin:sky];
    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    [self pin:scroll];

    UILabel *overline = [UILabel new];
    overline.attributedText = [[NSAttributedString alloc] initWithString:@"✦  MUSICX AI" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:13 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.6}];
    MXGradientLabel *line1 = [MXGradientLabel new], *line2 = [MXGradientLabel new];
    line1.label.font = line2.label.font = [MXDream fixedRounded:36 weight:UIFontWeightHeavy];
    [line1 setText:@"Two steps for"];
    [line2 setText:@"good playlists"];
    line1.accessibilityLabel = @"Two steps for good playlists";
    line1.accessibilityTraits = UIAccessibilityTraitHeader;
    line2.isAccessibilityElement = NO;
    UILabel *sub = Text(@"Musicx AI makes playlists from a vibe. These two steps are needed for good results; without them it can only guess.",
                        [MXDream rounded:16 weight:UIFontWeightRegular], MXDream.secondaryText);

    // Step 1: the library.
    self.libraryCount = Text(nil, [MXDream rounded:17 weight:UIFontWeightSemibold], MXDream.text);
    self.libraryBar = [MXProgressBar new];
    self.libraryBar.showsPercent = YES;
    self.libraryBar.steady = YES;
    self.libraryNote = Text(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.libraryDone = Text(nil, [MXDream rounded:16 weight:UIFontWeightSemibold], MXDream.lavender);
    self.libraryProblem = Text(nil, [MXDream rounded:14 weight:UIFontWeightMedium], MXDream.peach);
    self.startButton = [[MXGradientButton alloc] initWithTitle:@"Start" symbol:@"waveform" height:50];
    [self.startButton addTarget:self action:@selector(startLibrary) forControlEvents:UIControlEventTouchUpInside];
    self.findingButton = [[MXGlassButton alloc] initWithTitle:@"See what it's finding" symbol:@"magnifyingglass" height:46];
    [self.findingButton addTarget:self action:@selector(openLibrary) forControlEvents:UIControlEventTouchUpInside];
    self.foundButton = [[MXGlassButton alloc] initWithTitle:@"See your sound" symbol:nil height:46];
    [self.foundButton addTarget:self action:@selector(openLibrary) forControlEvents:UIControlEventTouchUpInside];
    MXGlassView *libraryCard = StepCard(@"STEP 1", @"Get to know your library",
        @"Looks up the tempo, genre, mood, year and language of every song you like or play. Without it, Musicx AI only knows song titles. Takes a few minutes with the app open, longer for a big library.",
        @[self.libraryCount, self.libraryBar, self.libraryNote, self.libraryDone, self.libraryProblem,
          self.startButton, self.findingButton, self.foundButton]);

    // Step 2: the key.
    self.keyStatus = Text(nil, [MXDream rounded:15 weight:UIFontWeightMedium], MXDream.secondaryText);
    self.keyDone = Text(nil, [MXDream rounded:16 weight:UIFontWeightSemibold], MXDream.lavender);
    self.keyNote = Text(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.keyProblem = Text(nil, [MXDream rounded:14 weight:UIFontWeightMedium], MXDream.peach);
    self.getKeyButton = [[MXGradientButton alloc] initWithTitle:@"Get a free key" symbol:@"safari" height:50];
    [self.getKeyButton addTarget:self action:@selector(getKey) forControlEvents:UIControlEventTouchUpInside];
    self.pasteButton = [[MXGlassButton alloc] initWithTitle:@"Paste key" symbol:@"doc.on.clipboard" height:46];
    [self.pasteButton addTarget:self action:@selector(pasteKey) forControlEvents:UIControlEventTouchUpInside];
    MXGlassView *keyCard = StepCard(@"STEP 2", @"Add a free AI key",
        @"Lets Musicx AI understand requests the way you'd say them, and know your songs. Gemini keys are free: sign in at aistudio.google.com, tap Get API key, and copy it.",
        @[self.keyStatus, self.keyDone, self.keyNote, self.keyProblem, self.getKeyButton, self.pasteButton]);

    // Bottom.
    self.doneButton = [[MXGradientButton alloc] initWithTitle:@"Done" symbol:nil height:52];
    [self.doneButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    self.notNowButton = [[MXGlassButton alloc] initWithTitle:@"Not now" symbol:nil height:46];
    [self.notNowButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    self.laterLabel = Text(@"You can do these later: tap your picture at the top right of Musicx AI.",
                           [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.laterLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *stack = Column(@[overline, line1, line2, sub, libraryCard, keyCard, self.doneButton, self.notNowButton, self.laterLabel], 14);
    [stack setCustomSpacing:10 afterView:overline];
    [stack setCustomSpacing:0 afterView:line1];
    [stack setCustomSpacing:12 afterView:line2];
    [stack setCustomSpacing:26 afterView:sub];
    [stack setCustomSpacing:28 afterView:keyCard];
    [stack setCustomSpacing:10 afterView:self.notNowButton];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    NSLayoutConstraint *fullWidth = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48];
    fullWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:64],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-28],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        fullWidth,
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];

    // Close, top left like the other Musicx screens, over a fade so it stays readable.
    self.fade = [UIView new];
    self.fade.userInteractionEnabled = NO;
    self.fadeLayer = [CAGradientLayer layer];
    self.fadeLayer.colors = @[(id)[MXDream.night colorWithAlphaComponent:0.8].CGColor, (id)[MXDream.night colorWithAlphaComponent:0].CGColor];
    [self.fade.layer addSublayer:self.fadeLayer];
    MXGlassButton *closeButton = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    closeButton.accessibilityLabel = @"Not now";
    [closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *v in @[self.fade, closeButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.fade.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.fade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.fade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.fade.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:60],
        [closeButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [closeButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
    ]];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[YTMULibraryProgressNotification, MXKeyFlowChangedNotification, YTMUAIModelDidChangeNotification,
                             UIApplicationDidBecomeActiveNotification, YTMUAccountDidChangeNotification])
        [nc addObserver:self selector:@selector(refresh) name:name object:nil];
    [self refresh];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)pin:(UIView *)v {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.fadeLayer.frame = self.fade.bounds;
    [CATransaction commit];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[YTMULibrary shared] refreshCounts];
    [self refresh];
}

// VoiceOver's escape gesture closes it, like "Not now".
- (BOOL)accessibilityPerformEscape {
    [self close];
    return YES;
}

#pragma mark - Actions

- (void)startLibrary {
    [MXDream tap];
    [[YTMULibrary shared] analyzeInBackground];
    [self refresh];
}

- (void)openLibrary {
    [MXDream tap];
    MXLibraryViewController *library = [MXLibraryViewController new];
    library.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:library animated:YES completion:nil];
}

- (void)getKey {
    [MXDream tap];
    [MXKeyFlow openKeyPage];
}

- (void)pasteKey {
    [MXDream tap];
    [MXKeyFlow askForKey:[self keyProvider] from:self text:nil];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Showing where each step is

// The key this step is about: the one in use, else a Gemini key.
- (NSString *)keyProvider {
    return [YTMUAIClient isConfigured] ? [YTMUAIClient provider] : YTMUAIProviderGemini;
}

- (void)refresh {
    if (!self.isViewLoaded) return;
    BOOL libraryReady = [self showLibrary], keyReady = [self showKey];
    BOOL both = libraryReady && keyReady;
    self.doneButton.hidden = !both;
    self.notNowButton.hidden = both;
    self.laterLabel.hidden = both;
}

// YES once the step needs nothing more from them: done, or running and carrying on by itself.
- (BOOL)showLibrary {
    YTMULibrary *library = [YTMULibrary shared];
    // The step is done once the details are in; listening carries on by itself.
    BOOL complete = library.stage != YTMULibraryStageDetails, running = library.isAnalyzing && !complete;
    NSUInteger total = library.totalCount, done = MIN(library.analyzedCount, total);
    NSString *problem = running ? nil : library.problem;
    BOOL paused = !running && !complete && !problem && [library wasStarted] && total > 0;

    if (running && !total) self.libraryCount.text = library.loadingText ?: @"Reading your liked songs and history…";
    else if (running) self.libraryCount.text = [NSString stringWithFormat:@"Analyzing · %@ of %@", Number(done), Number(total)];
    else if (paused) self.libraryCount.text = [NSString stringWithFormat:@"Paused · %@ of %@", Number(done), Number(total)];
    self.libraryCount.hidden = !(running || paused);
    self.libraryBar.hidden = !total || !(running || paused);
    [self.libraryBar setProgress:total ? (double)done / total : 0];
    self.libraryNote.text = running ? @"It carries on while you use YouTube Music, so you can close this." : nil;
    self.libraryNote.hidden = !running;
    self.libraryDone.text = complete ? [NSString stringWithFormat:@"✓ Every song analyzed · %@ songs", Number(total)] : nil;
    self.libraryDone.hidden = !complete;
    self.libraryProblem.text = problem;
    self.libraryProblem.hidden = !problem;
    self.startButton.title = problem ? @"Try again" : paused ? @"Carry on" : @"Start";
    self.startButton.hidden = running || complete;
    self.findingButton.hidden = !(running || paused);
    self.foundButton.hidden = !complete;
    return complete || running || (paused && [YTMULibrary autoAnalyze]);
}

// YES once a key is saved and works.
- (BOOL)showKey {
    NSString *checking = [MXKeyFlow checkingProvider];
    BOOL configured = [YTMUAIClient isConfigured];
    NSString *provider = [self keyProvider];
    NSString *problem = configured ? [YTMUAIClient keyProblemFor:provider] : nil;
    BOOL works = configured && !problem && !checking;

    self.keyStatus.text = checking ? [NSString stringWithFormat:@"Checking your key with %@…",
                                      [checking isEqualToString:YTMUAIProviderGemini] ? @"Google" : @"Anthropic"] : nil;
    self.keyStatus.hidden = !checking;
    self.keyDone.text = works ? [NSString stringWithFormat:@"✓ %@ key works · %@", [YTMUAIClient providerName], [YTMUAIClient modelName]] : nil;
    self.keyDone.hidden = !works;
    NSString *note = works ? [YTMUAIClient whyNotWorking] : nil; // e.g. the free limit is used up for now
    self.keyNote.text = note;
    self.keyNote.hidden = !note;
    self.keyProblem.text = checking ? nil : problem;
    self.keyProblem.hidden = checking || !problem;
    self.getKeyButton.hidden = works || checking || ![provider isEqualToString:YTMUAIProviderGemini];
    self.pasteButton.hidden = works || checking;
    return works;
}

@end
