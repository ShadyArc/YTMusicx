#import "MXSettingsController.h"
#import "MXAITab.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXLibraryTab.h"
#import "MXListeningTab.h"
#import "MXSettingsTab.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUAccountPage.h"

static YTMUAccountTab sLastTab = YTMUAccountTabListening; // the tab last looked at, while the app runs

@interface MXSettingsController ()
@property (nonatomic) YTMUAccountTab tab;
@property (nonatomic, strong) MXListeningTab *listening;
@property (nonatomic, strong) MXLibraryTab *library;
@property (nonatomic, strong) MXAITab *ai;
@property (nonatomic, strong) MXSettingsTab *settings;
@property (nonatomic) NSUInteger realListens;
// The header: your picture, the summary and the tabs. Made once.
@property (nonatomic, strong) UIView *header;
@property (nonatomic, strong) UIImageView *photoView;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UIView *photoHint;
@property (nonatomic, strong) NSArray<UIButton *> *chips;
@end

@implementation MXSettingsController

+ (UINavigationController *)screenOn:(NSInteger)tab fromStudio:(BOOL)fromStudio onClose:(void (^)(void))onClose {
    if (tab >= 0) sLastTab = (YTMUAccountTab)tab;
    MXSettingsController *page = [MXSettingsController new];
    page.fromStudio = fromStudio;
    page.onClose = onClose;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return nav;
}

+ (instancetype)pageOn:(NSInteger)tab {
    sLastTab = (YTMUAccountTab)tab;
    MXSettingsController *page = [MXSettingsController new];
    page.fromStudio = YES; // it leads back
    return page;
}

- (NSString *)title { return @"Your Musicx"; }

- (void)viewDidLoad {
    self.tab = sLastTab;
    self.listening = [[MXListeningTab alloc] initWithPage:self];
    __weak typeof(self) weakSelf = self;
    self.listening.changed = ^{ if (weakSelf.tab == YTMUAccountTabListening) [weakSelf rebuild]; };
    self.library = [[MXLibraryTab alloc] initWithPage:self];
    self.ai = [[MXAITab alloc] initWithPage:self];
    self.settings = [[MXSettingsTab alloc] initWithPage:self];
    self.header = [self buildHeader];
    [super viewDidLoad];

    if (self.navigationController.viewControllers.firstObject == self) {
        UIImage *back = [UIImage systemImageNamed:self.fromStudio ? @"chevron.left" : @"xmark"];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:back style:UIBarButtonItemStylePlain
                                                                                target:self action:@selector(close)];
        self.navigationItem.leftBarButtonItem.accessibilityLabel = self.fromStudio ? @"Back to Musicx AI" : @"Close";
        self.navigationItem.leftBarButtonItem.tintColor = MXDream.text;
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(libraryProgress) name:YTMULibraryProgressNotification object:nil];
    // The Gemini model is looked up once a key is added; show it when it's known.
    [center addObserver:self selector:@selector(keysChanged) name:YTMUAIModelDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(keysChanged) name:MXKeyFlowChangedNotification object:nil];
    [center addObserver:self selector:@selector(accountChanged) name:YTMUAccountDidChangeNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
    [self refresh];
}

- (void)refresh {
    [self.listening refresh];
    [[YTMULibrary shared] refreshCounts];
    if (self.tab == YTMUAccountTabLibrary) MXShelfRefresh();
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if ((self.isBeingDismissed || self.navigationController.isBeingDismissed) && self.onClose) self.onClose();
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)fill {
    NSDictionary *t = [[YTMUListenLog shared] totals];
    self.realListens = [t[@"full"] unsignedIntegerValue] + [t[@"partial"] unsignedIntegerValue];
    [self showPhoto];
    [self showSummary];
    [self styleChips];
    [self.stack addArrangedSubview:self.header];
    for (NSNumber *section in YTMUAccountSections(self.tab, self.listening.has)) {
        switch ((YTMUAccountSection)section.integerValue) {
            case YTMUAccountSectionAI: [self.ai fill:self.stack]; break;
            case YTMUAccountSectionLibrary: [self.library fill:self.stack]; break;
            case YTMUAccountSectionPlaying: case YTMUAccountSectionNewPlaylists: case YTMUAccountSectionTalking:
            case YTMUAccountSectionLook: case YTMUAccountSectionData: case YTMUAccountSectionHelp:
                [self.settings fill:self.stack section:section.integerValue];
                break;
            default: [self.listening fill:self.stack section:section.integerValue]; break;
        }
    }
}

#pragma mark - Header

// Your picture with a line about your music, then the tabs as chips.
- (UIView *)buildHeader {
    self.photoView = [UIImageView new];
    self.photoView.clipsToBounds = YES;
    self.photoView.layer.cornerRadius = 32;
    self.photoView.isAccessibilityElement = NO;
    UILabel *name = MXLabel(@"Your Musicx", 24, UIFontWeightHeavy, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    self.summaryLabel = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[name, self.summaryLabel]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 2;
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[self.photoView, words]];
    top.spacing = 14;
    top.alignment = UIStackViewAlignmentCenter;

    self.photoHint = MXInset(MXLabel(@"Your picture shows here once Musicx has found it. To help, open YouTube Music's account menu once (tap your picture at the top right).",
                                     13, UIFontWeightRegular, MXDream.tertiaryText), 10, 20, 0);

    NSMutableArray<UIButton *> *chips = [NSMutableArray array];
    for (NSInteger t = 0; t < YTMUAccountTabCount; t++) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
        chip.tag = t;
        [chip setTitle:YTMUAccountTabName(t) forState:UIControlStateNormal];
        chip.titleLabel.font = [MXDream fixedRounded:14 weight:UIFontWeightSemibold];
        chip.contentEdgeInsets = UIEdgeInsetsMake(0, 13, 0, 13);
        chip.layer.cornerRadius = 8;
        chip.layer.cornerCurve = kCACornerCurveContinuous;
        [chip.heightAnchor constraintEqualToConstant:36].active = YES;
        [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [chips addObject:chip];
    }
    self.chips = chips;
    // In a sideways scroller, like YouTube Music's chips, so they fit on small phones; else in the middle.
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:chips];
    row.spacing = 8;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    MXScrollView *scroll = [MXScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    [scroll addSubview:row];
    UILayoutGuide *content = scroll.contentLayoutGuide, *frame = scroll.frameLayoutGuide;
    NSLayoutConstraint *snug = [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor];
    snug.priority = UILayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        [self.photoView.widthAnchor constraintEqualToConstant:64],
        [self.photoView.heightAnchor constraintEqualToConstant:64],
        snug,
        [content.widthAnchor constraintGreaterThanOrEqualToAnchor:frame.widthAnchor],
        [row.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [row.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:16],
        [row.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-16],
        [row.topAnchor constraintEqualToAnchor:content.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [scroll.heightAnchor constraintEqualToAnchor:row.heightAnchor],
    ]];

    NSMutableArray<UIView *> *all = [NSMutableArray arrayWithObjects:MXInset(top, 4, 20, 0), self.photoHint, nil];
    if (!self.fromStudio) {
        MXGradientButton *open = [[MXGradientButton alloc] initWithTitle:@"Open Musicx AI" symbol:@"sparkles" height:44];
        [open addTarget:self action:@selector(openStudio) forControlEvents:UIControlEventTouchUpInside];
        [all addObject:MXInset(open, 14, 16, 0)];
    }
    [all addObject:MXInset(scroll, 16, 0, 0)];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:all];
    header.axis = UILayoutConstraintAxisVertical;
    return header;
}

// Your picture, or a person in the account colour until it's found.
- (void)showPhoto {
    UIImage *photo = [MXDream accountPhoto];
    self.photoView.image = photo ?: MXSymbol(@"person.fill", 30, UIImageSymbolWeightRegular);
    self.photoView.contentMode = photo ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    self.photoView.tintColor = MXDream.text;
    self.photoView.backgroundColor = photo ? nil : MXDream.control;
    self.photoHint.hidden = photo != nil;
}

- (void)showSummary {
    YTMULibrary *library = [YTMULibrary shared];
    self.summaryLabel.text = YTMUAccountSummary(self.realListens, library.analyzedCount, library.totalCount);
}

- (void)styleChips {
    for (UIButton *chip in self.chips) {
        BOOL on = chip.tag == self.tab;
        chip.backgroundColor = on ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.1];
        [chip setTitleColor:on ? MXDream.night : MXDream.text forState:UIControlStateNormal];
        chip.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)chipTapped:(UIButton *)chip {
    if (chip.tag == self.tab) return;
    [MXDream tap];
    self.tab = sLastTab = chip.tag;
    [UIView transitionWithView:self.stack duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{ [self rebuild]; } completion:nil];
    if (self.tab == YTMUAccountTabLibrary) MXShelfRefresh();
}

- (void)openStudio {
    MXStudioViewController *studio = [MXStudioViewController studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:studio animated:YES completion:nil];
}

#pragma mark - What changes meanwhile

- (void)keysChanged {
    if (self.tab == YTMUAccountTabAI) [self rebuild];
}

// What's open over the page is about the account that was there.
- (void)accountChanged {
    if ([self.presentedViewController isKindOfClass:[MXSheet class]] && !self.presentedViewController.isBeingDismissed)
        [self dismissViewControllerAnimated:NO completion:nil];
    if ([self.navigationController.viewControllers containsObject:self]) [self.navigationController popToViewController:self animated:NO];
    [self rebuild];
    [self refresh];
}

// Twice a second while the library is analyzed. Changed in place: filling the page again
// would drop a tap on one of its switches.
- (void)libraryProgress {
    if (!self.viewIfLoaded.window) return;
    [self showSummary];
    if (self.tab == YTMUAccountTabLibrary) [self.library progress];
}

@end
