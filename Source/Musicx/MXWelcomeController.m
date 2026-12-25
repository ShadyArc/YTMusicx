#import "MXWelcomeController.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXKeyPage.h"
#import "MXSettingsController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMULibrary.h"

// One step on a card: what it is and why, how far it is, and its buttons.
@interface MXStepCard : UIView
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) MXProgressBar *bar;
@property (nonatomic, strong) UIStackView *buttons;
@end
@implementation MXStepCard

- (instancetype)initWithSymbol:(NSString *)symbol color:(UIColor *)color title:(NSString *)title text:(NSString *)text {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
        self.layer.cornerRadius = 16;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 20, UIImageSymbolWeightMedium)];
        icon.contentMode = UIViewContentModeCenter;
        icon.tintColor = MXDream.text;
        icon.backgroundColor = color;
        icon.layer.cornerRadius = 8;
        icon.layer.cornerCurve = kCACornerCurveContinuous;
        icon.clipsToBounds = YES;
        [icon.widthAnchor constraintEqualToConstant:44].active = YES;
        [icon.heightAnchor constraintEqualToConstant:44].active = YES;
        UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[icon, [UIView new]]];
        UILabel *name = MXLabel(title, 19, UIFontWeightBold, MXDream.text);
        name.accessibilityTraits = UIAccessibilityTraitHeader;
        _status = MXLabel(nil, 15, UIFontWeightMedium, MXDream.text);
        _bar = [MXProgressBar new];
        _bar.showsPercent = YES;
        _bar.steady = YES;
        _buttons = [UIStackView new];
        _buttons.spacing = 10;
        _buttons.distribution = UIStackViewDistributionFillEqually;
        UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[top, name, MXLabel(text, 15, UIFontWeightRegular, MXDream.secondaryText), _status, _bar, _buttons]];
        in.axis = UILayoutConstraintAxisVertical;
        in.spacing = 12;
        [in setCustomSpacing:4 afterView:name];
        MXFill(in, self, 16, 16, 16);
    }
    return self;
}

@end

@implementation MXWelcomeController {
    MXStepCard *_library, *_key;
    UIControl *_start, *_see, *_get, *_paste;
    MXGradientButton *_startTitle;
    MXGlassButton *_leave;
}

+ (UIViewController *)screen {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[self new]];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return nav;
}

- (NSString *)title { return @"First steps"; }
- (BOOL)asks { return NO; }

- (void)viewDidLoad {
    [self buildCards];
    [super viewDidLoad];
    UIBarButtonItem *x = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"] style:UIBarButtonItemStylePlain target:self action:@selector(leave)];
    x.accessibilityLabel = @"Not now";
    x.tintColor = MXDream.text;
    self.navigationItem.leftBarButtonItem = x;

    // Always in reach at the bottom.
    __weak typeof(self) weakSelf = self;
    _leave = (MXGlassButton *)MXButton(@"Not now", nil, NO, 50, ^{ [weakSelf leave]; });
    _leave.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_leave];
    NSLayoutConstraint *wide = [_leave.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-32];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        wide, [_leave.widthAnchor constraintLessThanOrEqualToConstant:608],
        [_leave.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_leave.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8],
    ]];
    self.scroll.contentInset = UIEdgeInsetsMake(0, 0, 60, 0);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[YTMULibraryProgressNotification, MXKeyFlowChangedNotification, YTMUAIModelDidChangeNotification,
                             UIApplicationDidBecomeActiveNotification, YTMUAccountDidChangeNotification])
        [center addObserver:self selector:@selector(refresh) name:name object:nil];
    [self refresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[YTMULibrary shared] refreshCounts];
    [self refresh];
}

// Made once and changed in place: the library's progress comes twice a second, and filling the
// page again would drop a tap.
- (void)buildCards {
    __weak typeof(self) weakSelf = self;
    _library = [[MXStepCard alloc] initWithSymbol:@"waveform" color:MXDream.control title:@"Get to know your music"
        text:@"Looks up the speed, mood and language of the songs you like and play. It takes a few minutes and carries on while you listen."];
    _start = MXButton(@"Start", nil, YES, 46, ^{ [[YTMULibrary shared] carryOn]; [weakSelf refresh]; });
    _see = MXButton(@"See what it finds", nil, NO, 46, ^{ [weakSelf.navigationController pushViewController:[MXSettingsController pageOn:YTMUAccountTabLibrary] animated:YES]; });
    _startTitle = (MXGradientButton *)_start;
    for (UIView *b in @[_start, _see]) [_library.buttons addArrangedSubview:b];
    _key = [[MXStepCard alloc] initWithSymbol:@"bubble.left" color:[UIColor colorWithRed:0.3 green:0.43 blue:0.66 alpha:1] title:@"Add a free AI key"
        text:@"Then it understands you when you talk normally. Free from Google, no card."];
    _key.bar.hidden = YES;
    _get = MXButton(@"Get a key", nil, YES, 46, ^{ [weakSelf.navigationController pushViewController:[MXKeyPage new] animated:YES]; });
    _paste = MXButton(@"Paste key", nil, NO, 46, ^{ [MXKeyFlow askForKey:[weakSelf keyProvider] ?: YTMUAIProviderGemini from:weakSelf text:nil]; });
    for (UIView *b in @[_get, _paste]) [_key.buttons addArrangedSubview:b];
}

- (void)fill {
    UILabel *big = MXLabel(@"Two steps for great playlists", 34, UIFontWeightHeavy, MXDream.text);
    big.accessibilityTraits = UIAccessibilityTraitHeader;
    [self.stack addArrangedSubview:MXInset(big, 8, 20, 22)];
    [self.stack addArrangedSubview:MXInset(_library, 0, 16, 12)];
    [self.stack addArrangedSubview:MXInset(_key, 0, 16, 16)];
    [self.stack addArrangedSubview:MXInset(MXLabel(@"Both can wait: tap your picture in Musicx AI to find them again.", 13, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 8)];
}

- (BOOL)accessibilityPerformEscape {
    [self leave];
    return YES;
}

- (void)leave { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }

#pragma mark - Where each step is

// The key this step is about: the one in use, else a Gemini key.
- (NSString *)keyProvider { return [YTMUAIClient isConfigured] ? [YTMUAIClient provider] : YTMUAIProviderGemini; }

static void Show(MXStepCard *card, NSString *text, UIColor *color) {
    card.status.text = text;
    card.status.textColor = color;
    card.status.hidden = !text.length;
}

- (void)refresh {
    if (!_leave) return;
    BOOL library = [self showLibrary], key = [self showKey];
    _leave.title = library && key ? @"Done" : @"Not now";
}

// YES once the step needs nothing more from them: done, or running and carrying on by itself.
- (BOOL)showLibrary {
    YTMULibrary *l = [YTMULibrary shared];
    // The step is done once the details are in; listening carries on by itself.
    BOOL complete = l.stage != YTMULibraryStageDetails, running = l.isAnalyzing && !complete;
    NSUInteger total = l.totalCount, done = MIN(l.analyzedCount, total);
    NSString *problem = running ? nil : l.problem;
    BOOL paused = !running && !complete && !problem && [l wasStarted] && total > 0;
    NSString *far = [NSString stringWithFormat:@"%lu of %@", (unsigned long)done, YTMUCounted(total, @"song", @"songs")];
    if (complete) Show(_library, [NSString stringWithFormat:@"✓ It knows your music · %@", YTMUCounted(total, @"song", @"songs")], MXDream.accent);
    else if (problem) Show(_library, problem, [UIColor systemOrangeColor]);
    else if (running) Show(_library, total ? far : l.loadingText ?: @"Reading your liked songs and history…", MXDream.text);
    else Show(_library, paused ? [@"Paused · " stringByAppendingString:far] : nil, MXDream.text);
    _library.bar.hidden = !total || !(running || paused);
    [_library.bar setProgress:total ? (double)done / total : 0];
    _startTitle.title = problem ? @"Try again" : paused ? @"Carry on" : @"Start";
    _start.hidden = running || complete;
    _see.hidden = !(running || paused || complete);
    return complete || running || (paused && [YTMULibrary autoAnalyze]);
}

// YES once a key is saved and works.
- (BOOL)showKey {
    NSString *checking = [MXKeyFlow checkingProvider], *provider = [self keyProvider];
    BOOL configured = [YTMUAIClient isConfigured];
    NSString *problem = configured ? [YTMUAIClient keyProblemFor:provider] : nil;
    BOOL works = configured && !problem && !checking;
    if (checking) Show(_key, [NSString stringWithFormat:@"Checking your key with %@…", [checking isEqualToString:YTMUAIProviderGemini] ? @"Google" : @"Anthropic"], MXDream.text);
    else if (problem) Show(_key, problem, [UIColor systemOrangeColor]);
    else if (works) Show(_key, [NSString stringWithFormat:@"✓ Your key works · %@", [YTMUAIClient modelName]], MXDream.accent);
    else Show(_key, nil, nil);
    _get.hidden = works || checking || ![provider isEqualToString:YTMUAIProviderGemini];
    _paste.hidden = works || checking;
    _key.buttons.hidden = _get.hidden && _paste.hidden;
    return works;
}

@end
