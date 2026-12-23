#import "MXSettingsController.h"
#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXLibraryViewController.h"
#import "MXPrefs.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUSoundModel.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "MXProbe.h"
#import "MXSmoothChanges.h"

static const NSInteger kLibraryBarTag = 0x4D58424C, kLibraryHeadTag = 0x4D584C48, kLibraryNoteTag = 0x4D584C4E;
static YTMUAccountTab sLastTab = YTMUAccountTabListening; // the tab last looked at, while the app runs

@interface MXSettingsController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSString *libraryFooter; // as last shown
@property (nonatomic) YTMUAccountTab tab;
@property (nonatomic, strong) NSArray<NSNumber *> *sections;  // what the tab shows
@property (nonatomic, strong) NSArray<NSArray *> *artists;    // the artists you play most: name, listens
// The header: your picture, the summary and the tabs.
@property (nonatomic, strong) UIImageView *photoView;
@property (nonatomic, strong) UILabel *summaryLabel, *photoHint;
@property (nonatomic, strong) NSArray<UIButton *> *chips;
@end

@implementation MXSettingsController

- (NSString *)title { return @"Your Musicx"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.tintColor = MXDream.accent;
    self.view.backgroundColor = MXDream.night;
    self.tab = sLastTab;

    [self styleBar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged)
                                                 name:MXThemeDidChangeNotification object:nil];

    if (self.navigationController.viewControllers.firstObject == self) {
        UIImage *back = [UIImage systemImageNamed:self.fromStudio ? @"chevron.left" : @"xmark"];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:back style:UIBarButtonItemStylePlain
                                                                                target:self action:@selector(close)];
        self.navigationItem.leftBarButtonItem.accessibilityLabel = self.fromStudio ? @"Back to Musicx AI" : @"Close";
        self.navigationItem.leftBarButtonItem.tintColor = MXDream.text;
    }

    // A plain YouTube Music list on the colour of your picture.
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.backgroundView = [MXDreamBackgroundView new];
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
    self.tableView.tableHeaderView = [self buildHeader];
    [self rebuildSections];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(libraryProgress)
                                                 name:YTMULibraryProgressNotification object:nil];
    // The Gemini model is looked up once a key is added; show it when it's known.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(modelChanged)
                                                 name:YTMUAIModelDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keysChanged)
                                                 name:MXKeyFlowChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged)
                                                 name:YTMUAccountDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [[YTMULibrary shared] refreshCounts];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if ((self.isBeingDismissed || self.navigationController.isBeingDismissed) && self.onClose) self.onClose();
}

// The header sizes itself to its content and the screen's width.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (!header || width <= 0) return;
    self.summaryLabel.preferredMaxLayoutWidth = self.photoHint.preferredMaxLayoutWidth = width - 48;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(header.frame.size.height - size.height) > 0.5 || fabs(header.frame.size.width - width) > 0.5) {
        header.frame = CGRectMake(0, 0, width, size.height);
        self.tableView.tableHeaderView = header;
    }
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Header

// Your picture big at the top, a line about your music, then the tabs as chips.
- (UIView *)buildHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 300)];

    self.photoView = [UIImageView new];
    self.photoView.clipsToBounds = YES;
    self.photoView.layer.cornerRadius = 42;
    self.photoView.isAccessibilityElement = NO;
    UILabel *name = [UILabel new];
    name.text = @"Your Musicx";
    name.font = [MXDream fixedRounded:24 weight:UIFontWeightHeavy];
    name.textColor = MXDream.text;
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    self.summaryLabel = [UILabel new];
    self.summaryLabel.font = [MXDream rounded:13 weight:UIFontWeightRegular];
    self.summaryLabel.textColor = MXDream.secondaryText;
    self.summaryLabel.textAlignment = NSTextAlignmentCenter;
    self.summaryLabel.numberOfLines = 0;
    self.photoHint = [UILabel new];
    self.photoHint.text = @"Your picture shows here once Musicx has found it. To help, open YouTube Music's account menu once (tap your picture at the top right).";
    self.photoHint.font = [MXDream rounded:12 weight:UIFontWeightRegular];
    self.photoHint.textColor = MXDream.tertiaryText;
    self.photoHint.textAlignment = NSTextAlignmentCenter;
    self.photoHint.numberOfLines = 0;

    NSMutableArray<UIView *> *items = [NSMutableArray arrayWithArray:@[self.photoView, name, self.summaryLabel, self.photoHint]];
    if (!self.fromStudio) {
        MXGradientButton *open = [[MXGradientButton alloc] initWithTitle:@"Open Musicx AI" symbol:@"sparkles" height:40];
        [open addTarget:self action:@selector(openStudio) forControlEvents:UIControlEventTouchUpInside];
        [items addObject:open];
    }
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:items];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 4;
    [stack setCustomSpacing:12 afterView:self.photoView];
    [stack setCustomSpacing:8 afterView:self.summaryLabel];
    [stack setCustomSpacing:14 afterView:self.photoHint];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:stack];

    NSMutableArray<UIButton *> *chips = [NSMutableArray array];
    for (NSInteger t = 0; t < YTMUAccountTabCount; t++) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
        chip.tag = t;
        [chip setTitle:YTMUAccountTabName(t) forState:UIControlStateNormal];
        chip.titleLabel.font = [MXDream fixedRounded:14 weight:UIFontWeightSemibold];
        chip.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
        chip.layer.cornerRadius = 8;
        chip.layer.cornerCurve = kCACornerCurveContinuous;
        [chip.heightAnchor constraintEqualToConstant:34].active = YES;
        [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [chips addObject:chip];
    }
    self.chips = chips;
    // In a sideways scroller, like YouTube Music's chips, so they fit on small phones.
    UIStackView *chipRow = [[UIStackView alloc] initWithArrangedSubviews:chips];
    chipRow.spacing = 8;
    chipRow.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *chipScroll = [UIScrollView new];
    chipScroll.showsHorizontalScrollIndicator = NO;
    chipScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [chipScroll addSubview:chipRow];
    [header addSubview:chipScroll];

    [NSLayoutConstraint activateConstraints:@[
        [self.photoView.widthAnchor constraintEqualToConstant:84],
        [self.photoView.heightAnchor constraintEqualToConstant:84],
        [stack.topAnchor constraintEqualToAnchor:header.topAnchor constant:4],
        [stack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-24],
        [self.summaryLabel.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor],
        [self.photoHint.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor],
        [chipScroll.topAnchor constraintEqualToAnchor:stack.bottomAnchor constant:14],
        [chipScroll.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [chipScroll.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [chipScroll.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-2],
        [chipScroll.heightAnchor constraintEqualToConstant:34],
        [chipRow.topAnchor constraintEqualToAnchor:chipScroll.contentLayoutGuide.topAnchor],
        [chipRow.bottomAnchor constraintEqualToAnchor:chipScroll.contentLayoutGuide.bottomAnchor],
        [chipRow.leadingAnchor constraintEqualToAnchor:chipScroll.contentLayoutGuide.leadingAnchor constant:16],
        [chipRow.trailingAnchor constraintEqualToAnchor:chipScroll.contentLayoutGuide.trailingAnchor constant:-16],
        [chipRow.heightAnchor constraintEqualToAnchor:chipScroll.frameLayoutGuide.heightAnchor],
    ]];
    [self showPhoto];
    [self styleChips];
    return header;
}

// Your picture, or a person in the account colour until it's found.
- (void)showPhoto {
    UIImage *photo = [MXDream accountPhoto];
    if (photo) {
        self.photoView.image = photo;
        self.photoView.contentMode = UIViewContentModeScaleAspectFill;
        self.photoView.backgroundColor = nil;
    } else {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:40 weight:UIImageSymbolWeightRegular];
        self.photoView.image = [UIImage systemImageNamed:@"person.fill" withConfiguration:config];
        self.photoView.tintColor = MXDream.text;
        self.photoView.contentMode = UIViewContentModeCenter;
        self.photoView.backgroundColor = MXDream.control;
    }
    self.photoHint.hidden = photo != nil;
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
    self.tab = chip.tag;
    sLastTab = self.tab;
    [self styleChips];
    [self rebuildSections];
    [UIView transitionWithView:self.tableView duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self.tableView reloadData]; } completion:nil];
}

- (NSUInteger)realListens {
    NSDictionary *t = [[YTMUListenLog shared] totals];
    return [t[@"full"] unsignedIntegerValue] + [t[@"partial"] unsignedIntegerValue];
}

- (void)rebuildSections {
    NSMutableArray<NSArray *> *artists = [NSMutableArray array];
    for (NSArray *a in [[YTMUListenLog shared] topArtists:3])
        if (a.count >= 2 && [a[0] isKindOfClass:[NSString class]]) [artists addObject:a];
    self.artists = artists;
    self.sections = YTMUAccountSections(self.tab, [YTMUListenLog isEnabled], artists.count > 0, [YTMUAIClient geminiKey].length > 0);
    YTMULibrary *library = [YTMULibrary shared];
    self.summaryLabel.text = YTMUAccountSummary([self realListens], [YTMUListenLog isEnabled], library.analyzedCount, library.totalCount);
}

// Everything again: after a switch, a key or a reset changed what shows.
- (void)refresh {
    [self rebuildSections];
    [self showPhoto];
    [self.tableView reloadData];
    [self.view setNeedsLayout];
}

- (YTMUAccountSection)kindAt:(NSInteger)section {
    return section >= 0 && section < (NSInteger)self.sections.count ? self.sections[section].integerValue : YTMUAccountSectionCount;
}

- (NSInteger)indexOfKind:(YTMUAccountSection)kind {
    NSUInteger i = [self.sections indexOfObject:@(kind)];
    return i == NSNotFound ? -1 : (NSInteger)i;
}

- (void)reloadKind:(YTMUAccountSection)kind {
    NSInteger i = [self indexOfKind:kind];
    if (i >= 0 && self.tableView.window)
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:i] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)openStudio {
    [MXDream tap];
    MXStudioViewController *studio = [MXStudioViewController studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:studio animated:YES completion:nil];
}

- (void)modelChanged {
    [self reloadKind:YTMUAccountSectionAI];
}

- (void)accountChanged {
    [self refresh];
    [[YTMULibrary shared] refreshCounts];
}

- (void)keysChanged {
    if (self.tableView.window) [self refresh];
}

// Twice a second while the library is analyzed. Only the count and the bar change in
// place: reloading the section would drop a tap on its switch. The section reloads
// only when its footer (a problem) changes.
- (void)libraryProgress {
    if (!self.tableView.window) return;
    YTMULibrary *library = [YTMULibrary shared];
    self.summaryLabel.text = YTMUAccountSummary([self realListens], [YTMUListenLog isEnabled], library.analyzedCount, library.totalCount);
    NSInteger index = [self indexOfKind:YTMUAccountSectionLibrary];
    if (index < 0) return;
    NSString *footer = [self tableView:self.tableView titleForFooterInSection:index];
    if (![footer isEqualToString:self.libraryFooter]) {
        self.libraryFooter = footer;
        [UIView performWithoutAnimation:^{
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:index] withRowAnimation:UITableViewRowAnimationNone];
        }];
        return;
    }
    UITableViewCell *card = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:index]];
    ((UILabel *)[card.contentView viewWithTag:kLibraryHeadTag]).text = [self libraryHeadline];
    ((UILabel *)[card.contentView viewWithTag:kLibraryNoteTag]).text = [self libraryNote];
    [(UIProgressView *)[card.contentView viewWithTag:kLibraryBarTag] setProgress:[self libraryFraction] animated:YES];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:index]];
    NSString *detail = [self libraryDetail];
    if (cell && ![cell.detailTextLabel.text isEqualToString:detail]) {
        cell.detailTextLabel.text = detail;
        [cell setNeedsLayout];
    }
}

- (BOOL)canListen {
    return [[YTMUSoundModel shared] isAvailable] && !MXPrefBool(MXSoundListenOffKey);
}

- (float)libraryFraction {
    YTMULibrary *library = [YTMULibrary shared];
    return (float)YTMULibraryProgress(library.totalCount, library.analyzedCount, library.heardCount, [self canListen]);
}

- (NSString *)libraryHeadline {
    YTMULibrary *library = [YTMULibrary shared];
    return YTMULibraryHeadline(library.totalCount, library.analyzedCount, library.isAnalyzing);
}

- (NSString *)libraryNote {
    YTMULibrary *library = [YTMULibrary shared];
    return YTMULibraryNote(library.totalCount, library.analyzedCount, library.heardCount, [self canListen], library.isAnalyzing);
}

// The card at the top of the Library tab: how many songs are analyzed, a bar, and what's heard.
- (UITableViewCell *)libraryCardCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = [UIColor clearColor];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.separatorInset = UIEdgeInsetsMake(0, 10000, 0, 0);
    MXGlassView *card = [[MXGlassView alloc] initWithCornerRadius:12];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *head = [UILabel new];
    head.tag = kLibraryHeadTag;
    head.text = [self libraryHeadline];
    head.font = [MXDream fixedRounded:22 weight:UIFontWeightHeavy];
    head.textColor = MXDream.text;
    head.adjustsFontSizeToFitWidth = YES;
    head.minimumScaleFactor = 0.7;
    UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    bar.tag = kLibraryBarTag;
    bar.progressTintColor = MXDream.accent;
    bar.trackTintColor = [UIColor colorWithWhite:1 alpha:0.12];
    bar.progress = [self libraryFraction];
    bar.layer.cornerRadius = 2;
    bar.clipsToBounds = YES;
    bar.isAccessibilityElement = NO;
    UILabel *note = [UILabel new];
    note.tag = kLibraryNoteTag;
    note.text = [self libraryNote];
    note.font = [MXDream fixedRounded:13 weight:UIFontWeightRegular];
    note.textColor = MXDream.secondaryText;
    note.numberOfLines = 0;
    UIStackView *inside = [[UIStackView alloc] initWithArrangedSubviews:@[head, bar, note]];
    inside.axis = UILayoutConstraintAxisVertical;
    inside.spacing = 10;
    inside.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:inside];
    [cell.contentView addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [bar.heightAnchor constraintEqualToConstant:4],
        [inside.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:14],
        [inside.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-14],
        [inside.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:16],
        [inside.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-16],
        [card.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:4],
        [card.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
        [card.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [card.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
    ]];
    cell.isAccessibilityElement = YES;
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@. %@", head.text, note.text];
    return cell;
}

#pragma mark - Rows

- (BOOL)claudeActive {
    return [[YTMUAIClient provider] isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured];
}

// Clear at the top so your picture's colour shows through, and no title over the
// header's own; the colour and the title once scrolled.
- (void)styleBar {
    NSDictionary *title = @{NSForegroundColorAttributeName: MXDream.text,
                            NSFontAttributeName: [MXDream fixedRounded:17 weight:UIFontWeightSemibold]};
    UINavigationBarAppearance *top = [UINavigationBarAppearance new];
    [top configureWithTransparentBackground];
    top.titleTextAttributes = @{NSForegroundColorAttributeName: [UIColor clearColor]};
    UINavigationBarAppearance *scrolled = [UINavigationBarAppearance new];
    [scrolled configureWithOpaqueBackground];
    scrolled.backgroundColor = MXDream.washTop;
    scrolled.shadowColor = [UIColor clearColor];
    scrolled.titleTextAttributes = title;
    self.navigationItem.standardAppearance = scrolled;
    self.navigationItem.scrollEdgeAppearance = top;
}

- (void)themeChanged {
    self.view.tintColor = MXDream.accent;
    [self styleBar];
    [self refresh];
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.text = [self tableView:tableView titleForHeaderInSection:section]; // as written, not in capitals
    header.textLabel.font = [MXDream fixedRounded:18 weight:UIFontWeightBold];
    header.textLabel.textColor = MXDream.text;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ([self kindAt:section]) {
        case YTMUAccountSectionStats: return 1;
        case YTMUAccountSectionArtists: return self.artists.count;
        case YTMUAccountSectionListening: return [YTMUListenLog isEnabled] ? 2 : 1;
        case YTMUAccountSectionClearListening: return 1;
        case YTMUAccountSectionAI: return [self claudeActive] ? 4 : 3;
        case YTMUAccountSectionKeyHelp: return 1;
        case YTMUAccountSectionLibrary: return [[YTMUSoundModel shared] isAvailable] ? 4 : 3; // "Listen to songs" when the model is there
        case YTMUAccountSectionPlayback: return 1;
        case YTMUAccountSectionHome: return 1;
        case YTMUAccountSectionRecents: return 1;
        case YTMUAccountSectionTest: return 1;
        default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ([self kindAt:section]) {
        case YTMUAccountSectionArtists: return @"Artists you play most";
        case YTMUAccountSectionListening: return @"Learning from your listening";
        case YTMUAccountSectionAI: return @"AI";
        case YTMUAccountSectionKeyHelp: return @"How to get a free key";
        case YTMUAccountSectionLibrary: return @"Your library";
        case YTMUAccountSectionPlayback: return @"Playback";
        case YTMUAccountSectionHome: return @"Home screen";
        case YTMUAccountSectionRecents: return @"Musicx AI";
        case YTMUAccountSectionTest: return @"Test";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch ([self kindAt:section]) {
        case YTMUAccountSectionAI: {
            if (![YTMUAIClient isConfigured])
                return @"Needed for good results: a free Gemini key lets Musicx AI understand requests the way you'd say them, and know your songs. Without one, your phone reads requests alone.";
            NSString *reader = [YTMUAIClient modelName], *describer = [YTMUAIClient bulkModelName], *why = [YTMUAIClient whyNotWorking];
            NSString *who = [reader isEqualToString:describer]
                ? [NSString stringWithFormat:@"%@ reads your requests and describes songs.", reader]
                : [NSString stringWithFormat:@"%@ reads your requests and %@ describes songs.", reader, describer];
            NSString *gemini = [[YTMUAIClient provider] isEqualToString:YTMUAIProviderGemini]
                ? @" Each Gemini model has a small free daily limit; when one runs out, the next takes over. On Gemini's free tier, Google may use what's sent to improve its products."
                : @"";
            return [NSString stringWithFormat:@"%@%@ Songs are always picked from your music and YouTube Music, so nothing is made up.%@",
                    why ? [why stringByAppendingString:@"\n\n"] : @"", who, gemini];
        }
        case YTMUAccountSectionKeyHelp:
            return @"Sign in with a Google account, tap Get API key and copy it. No card needed. Then tap Gemini API key above and paste it. The key stays in this phone's Keychain.";
        case YTMUAccountSectionListening:
            return YTMUListeningNote([YTMUListenLog isEnabled], [YTMUAccount shared].known);
        case YTMUAccountSectionLibrary: {
            NSString *problem = [YTMULibrary shared].isAnalyzing ? nil : [YTMULibrary shared].problem;
            NSString *about = @"Needed for good results: looks up the tempo, genre, mood, year and language of every song you like or play, so playlists use real details instead of song titles. Runs while YouTube Music is open, and keeps going on the home screen or lock screen while music plays.";
            if ([[YTMUSoundModel shared] isAvailable])
                about = [about stringByAppendingString:@"\n\nListen to songs: on Wi-Fi, a music model on your phone listens to a 30-second preview of each song (about 0.5 MB, deleted right after) to hear its style, mood and voice. Most played first."];
            return problem ? [NSString stringWithFormat:@"%@\n\n%@", problem, about] : about;
        }
        case YTMUAccountSectionPlayback:
            return @"Songs with a steady beat and about the same speed are mixed on the beat for about 8 seconds. The others get a short fade, and silence at the end of a song is cut. Albums played in order and videos play as they are.\n\nTo find the beat of a next song you haven't played here yet, about 0.5 MB of it is downloaded, on Wi-Fi or mobile data, also in Low Data Mode.";
        case YTMUAccountSectionHome:
            return @"A ✨ button in the top bar, next to cast and search, opens Musicx AI.";
        case YTMUAccountSectionTest:
            return @"Temporary. Notes the songs you play (title and artist, unless \"Learn from how I listen\" is off), how YouTube Music gets their audio, how song changes went, the beats Musicx heard, and where it looked for your picture. It holds no links or account details, and stays on your phone until you share it.";
        default:
            return nil;
    }
}

#pragma mark - Listening counts

// One count as a card: the number big, what it is, and whether it counts.
static UIView *CountCard(NSString *number, NSString *what, NSString *note, BOOL wide) {
    MXGlassView *card = [[MXGlassView alloc] initWithCornerRadius:12];
    UILabel *n = [UILabel new];
    n.text = number;
    n.font = [MXDream fixedRounded:24 weight:UIFontWeightHeavy];
    n.textColor = MXDream.text;
    if (wide) [n setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal]; // at the right edge
    UILabel *w = [UILabel new];
    w.text = what;
    w.font = [MXDream fixedRounded:13 weight:UIFontWeightRegular];
    w.textColor = MXDream.secondaryText;
    w.adjustsFontSizeToFitWidth = YES;
    w.minimumScaleFactor = 0.8;
    UILabel *t = [UILabel new];
    t.text = note;
    t.font = [MXDream fixedRounded:11 weight:UIFontWeightRegular];
    t.textColor = MXDream.tertiaryText;
    t.numberOfLines = 2;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:wide ? @[w, t] : @[n, w, t]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 2;
    UIStackView *inside = wide ? [[UIStackView alloc] initWithArrangedSubviews:@[words, n]] : words;
    if (wide) inside.alignment = UIStackViewAlignmentCenter;
    inside.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:inside];
    [NSLayoutConstraint activateConstraints:@[
        [inside.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:12],
        [inside.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-12],
        [inside.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:14],
        [inside.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-14],
    ]];
    card.isAccessibilityElement = YES;
    card.accessibilityLabel = [NSString stringWithFormat:@"%@ %@, %@", number, what, note];
    return card;
}

- (UITableViewCell *)countsCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = [UIColor clearColor];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.separatorInset = UIEdgeInsetsMake(0, 10000, 0, 0);
    NSDictionary *t = [[YTMUListenLog shared] totals];
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    NSString *(^count)(id) = ^NSString *(id v) { return [f stringFromNumber:@([v unsignedIntegerValue])] ?: @"0"; };
    UIStackView *(^pair)(UIView *, UIView *) = ^UIStackView *(UIView *a, UIView *b) {
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[a, b]];
        row.distribution = UIStackViewDistributionFillEqually;
        row.alignment = UIStackViewAlignmentFill;
        row.spacing = 10;
        return row;
    };
    UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:@[
        pair(CountCard(count(@([self realListens])), @"Real listens", @"counted as liking", NO),
             CountCard(count(t[@"skip"]), @"Skips", @"under 30 seconds, not counted", NO)),
        pair(CountCard(count(t[@"sampled"]), @"Quick previews", @"not counted", NO),
             CountCard(count(t[@"unattended"]), @"Away or asleep", @"not counted", NO)),
        CountCard(count(t[@"tried"]), @"Tried out from Musicx AI", @"counted apart", YES)]];
    grid.axis = UILayoutConstraintAxisVertical;
    grid.spacing = 10;
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:grid];
    [NSLayoutConstraint activateConstraints:@[
        [grid.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:4],
        [grid.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-4],
        [grid.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [grid.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
    ]];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTMUAccountSection kind = [self kindAt:indexPath.section];
    if (kind == YTMUAccountSectionStats) return [self countsCell];
    if (kind == YTMUAccountSectionLibrary && indexPath.row == 0) return [self libraryCardCell];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = [UIColor clearColor]; // a plain YouTube Music list on the colour wash
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.imageView.tintColor = MXDream.accent;
    NSInteger row = indexPath.row;

    switch (kind) {
        case YTMUAccountSectionArtists: {
            NSArray *a = self.artists[row];
            NSUInteger n = [a[1] unsignedIntegerValue];
            cell.textLabel.text = a[0];
            cell.imageView.image = [UIImage systemImageNamed:@"music.mic"];
            cell.imageView.tintColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu %@", (unsigned long)n, n == 1 ? @"listen" : @"listens"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }

        case YTMUAccountSectionListening: {
            if (row == 0) {
                cell.textLabel.text = @"Learn from how I listen";
                cell.imageView.image = [UIImage systemImageNamed:@"ear"];
                UISwitch *sw = [UISwitch new];
                sw.onTintColor = MXDream.control;
                sw.on = [YTMUListenLog isEnabled];
                [sw addTarget:self action:@selector(toggleListening:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else {
                cell.textLabel.text = @"What it has learned";
                cell.imageView.image = [UIImage systemImageNamed:@"lightbulb"];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            break;
        }

        case YTMUAccountSectionClearListening:
        case YTMUAccountSectionRecents:
            cell.textLabel.text = kind == YTMUAccountSectionRecents ? @"Clear recent requests" : @"Clear listening log";
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.imageView.image = [UIImage systemImageNamed:@"trash"];
            cell.imageView.tintColor = [UIColor systemRedColor];
            break;

        case YTMUAccountSectionAI: {
            NSString *provider = [YTMUAIClient provider];
            if (row == 0) {
                cell.textLabel.text = @"AI to use";
                cell.imageView.image = [UIImage systemImageNamed:@"cpu"];
                // The model the key really uses, e.g. "Gemini 2.5 Flash" or "Claude Opus 5.5".
                cell.detailTextLabel.text = [provider isEqualToString:YTMUAIProviderDevice] ? @"Phone only" : [YTMUAIClient modelName];
                cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
                cell.detailTextLabel.minimumScaleFactor = 0.75;
            } else if (row == 1) {
                cell.textLabel.text = @"Gemini API key (free)";
                cell.imageView.image = [UIImage systemImageNamed:@"key"];
                [self showKeyStateIn:cell provider:YTMUAIProviderGemini];
            } else if (row == 2) {
                cell.textLabel.text = @"Claude API key (paid)";
                cell.imageView.image = [UIImage systemImageNamed:@"key"];
                [self showKeyStateIn:cell provider:YTMUAIProviderClaude];
            } else {
                cell.textLabel.text = @"Claude model";
                cell.imageView.image = [UIImage systemImageNamed:@"slider.horizontal.3"];
                for (NSDictionary *m in [YTMUAIClient availableModels])
                    if ([m[@"id"] isEqualToString:[YTMUAIClient model]]) cell.detailTextLabel.text = m[@"title"];
            }
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }

        case YTMUAccountSectionKeyHelp:
            cell.textLabel.text = @"Get a free Gemini key";
            cell.imageView.image = [UIImage systemImageNamed:@"safari"];
            cell.detailTextLabel.text = @"aistudio.google.com";
            cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
            cell.detailTextLabel.minimumScaleFactor = 0.75;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;

        case YTMUAccountSectionLibrary: {
            if (row == 1) {
                cell.textLabel.text = @"Your library";
                cell.imageView.image = [UIImage systemImageNamed:@"waveform"];
                cell.detailTextLabel.text = [self libraryDetail];
                cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
                cell.detailTextLabel.minimumScaleFactor = 0.7;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else if (row == 3) {
                cell.textLabel.text = @"Listen to songs";
                cell.imageView.image = [UIImage systemImageNamed:@"ear"] ?: [UIImage systemImageNamed:@"waveform"];
                UISwitch *sw = [UISwitch new];
                sw.onTintColor = MXDream.control;
                sw.on = !MXPrefBool(MXSoundListenOffKey);
                [sw addTarget:self action:@selector(toggleSoundListening:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else {
                cell.textLabel.text = @"Keep analyzing when the app is open";
                cell.textLabel.adjustsFontSizeToFitWidth = YES;
                cell.textLabel.minimumScaleFactor = 0.75;
                cell.imageView.image = [UIImage systemImageNamed:@"arrow.clockwise"];
                UISwitch *sw = [UISwitch new];
                sw.onTintColor = MXDream.control;
                sw.on = [YTMULibrary autoAnalyze];
                [sw addTarget:self action:@selector(toggleAutoAnalyze:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            break;
        }

        case YTMUAccountSectionPlayback: {
            cell.textLabel.text = @"Smooth song changes";
            cell.imageView.image = [UIImage systemImageNamed:@"waveform"];
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = MXDream.control;
            sw.on = [MXSmoothChanges isEnabled];
            [sw addTarget:self action:@selector(toggleSmoothChanges:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }

        case YTMUAccountSectionHome: {
            cell.textLabel.text = @"✨ button in the top bar";
            cell.imageView.image = [UIImage systemImageNamed:@"sparkles"];
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = MXDream.control;
            sw.on = !MXPrefBool(MXHideTopButtonKey);
            [sw addTarget:self action:@selector(toggleTopButton:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }

        case YTMUAccountSectionTest:
            cell.textLabel.text = @"Share test log";
            cell.imageView.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
            cell.detailTextLabel.text = [[NSFileManager defaultManager] fileExistsAtPath:MXProbeLogPath()] ? nil : @"Nothing yet";
            break;

        default:
            break;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    return [tableView cellForRowAtIndexPath:indexPath].selectionStyle != UITableViewCellSelectionStyleNone;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = indexPath.row;
    switch ([self kindAt:indexPath.section]) {
        case YTMUAccountSectionAI:
            if (row == 0) [self pickProviderFrom:indexPath];
            else if (row == 1 || row == 2) {
                NSString *provider = row == 1 ? YTMUAIProviderGemini : YTMUAIProviderClaude;
                if (![[MXKeyFlow checkingProvider] isEqualToString:provider]) [MXKeyFlow askForKey:provider from:self text:nil];
            }
            else [self pickModelFrom:indexPath];
            break;
        case YTMUAccountSectionKeyHelp:
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://aistudio.google.com/apikey"] options:@{} completionHandler:nil];
            break;
        case YTMUAccountSectionListening:
            if (row == 1) [self showLearned];
            break;
        case YTMUAccountSectionLibrary:
            if (row == 1) {
                MXLibraryViewController *library = [MXLibraryViewController new];
                library.modalPresentationStyle = UIModalPresentationFullScreen;
                [self presentViewController:library animated:YES completion:nil];
            }
            break;
        case YTMUAccountSectionTest:
            [self shareTestLogFrom:indexPath];
            break;
        case YTMUAccountSectionRecents:
            [self confirmReset:YES];
            break;
        case YTMUAccountSectionClearListening:
            [self confirmReset:NO];
            break;
        default:
            break;
    }
}

#pragma mark - Actions

- (void)toggleListening:(UISwitch *)sw {
    [YTMUListenLog setEnabled:sw.on];
    [self refresh];
}

- (void)toggleTopButton:(UISwitch *)sw {
    MXSetPrefBool(MXHideTopButtonKey, !sw.on);
}

- (void)toggleSmoothChanges:(UISwitch *)sw {
    [MXSmoothChanges setEnabled:sw.on];
}

// Off: nothing more is downloaded, even mid-run. On: carries on, like the analysis.
- (void)toggleSoundListening:(UISwitch *)sw {
    MXSetPrefBool(MXSoundListenOffKey, !sw.on);
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
    [self libraryProgress]; // the card's bar and line count listening, or not
}

- (void)toggleAutoAnalyze:(UISwitch *)sw {
    [YTMULibrary setAutoAnalyze:sw.on];
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
}

// "1,240 of 2,500", "All 2,500 done" or "Not analyzed".
- (NSString *)libraryDetail {
    YTMULibrary *library = [YTMULibrary shared];
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    NSString *done = [f stringFromNumber:@(library.analyzedCount)], *total = [f stringFromNumber:@(library.totalCount)];
    if (library.isAnalyzing && !library.totalCount) return @"Starting…";
    if ([library isComplete]) return [NSString stringWithFormat:@"All %@ done", total];
    if (library.stage == YTMULibraryStageListening)
        return [NSString stringWithFormat:@"%@ of %@ heard", [f stringFromNumber:@(MIN(library.heardCount, library.totalCount))], total];
    if (library.totalCount && (library.analyzedCount || library.isAnalyzing)) return [NSString stringWithFormat:@"%@ of %@", done, total];
    return @"Not analyzed";
}

- (void)presentSheet:(UIAlertController *)sheet from:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickProviderFrom:(NSIndexPath *)indexPath {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Which AI?"
        message:@"The AI only reads your request and describes songs. Picking and ordering songs always happens on your phone."
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSString *current = [YTMUAIClient provider];
    NSArray *options = @[@[YTMUAIProviderDevice, @"Phone only (no account, private)"],
                         @[YTMUAIProviderGemini, @"Gemini (free key)"],
                         @[YTMUAIProviderClaude, @"Claude (paid API key)"]];
    for (NSArray *o in options) {
        NSString *pid = o[0];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", [current isEqualToString:pid] ? @"✓ " : @"", o[1]]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            BOOL needsKey = ([pid isEqualToString:YTMUAIProviderGemini] && ![YTMUAIClient geminiKey].length) ||
                            ([pid isEqualToString:YTMUAIProviderClaude] && ![YTMUAIClient claudeKey].length);
            if (needsKey) [MXKeyFlow askForKey:pid from:self text:nil];
            else { [YTMUAIClient setProvider:pid]; [self refresh]; }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

// The key row's right side: checking, not working, added or not.
- (void)showKeyStateIn:(UITableViewCell *)cell provider:(NSString *)provider {
    BOOL saved = ([provider isEqualToString:YTMUAIProviderGemini] ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]).length > 0;
    if ([[MXKeyFlow checkingProvider] isEqualToString:provider]) {
        cell.detailTextLabel.text = @"Checking…";
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        cell.accessoryView = spinner;
    } else if (saved && [YTMUAIClient keyProblemFor:provider]) {
        cell.detailTextLabel.text = @"Not working";
        cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
    } else {
        cell.detailTextLabel.text = saved ? @"Added" : @"Not added";
    }
}

- (void)pickModelFrom:(NSIndexPath *)indexPath {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Claude model" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *m in [YTMUAIClient availableModels]) {
        BOOL current = [m[@"id"] isEqualToString:[YTMUAIClient model]];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", current ? @"✓ " : @"", m[@"title"]]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [YTMUAIClient setModel:m[@"id"]]; [self.tableView reloadData]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

// What playlists are shaped by: real listens, as this tweak saw them.
- (void)showLearned {
    YTMUListenLog *log = [YTMUListenLog shared];
    NSMutableArray *parts = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];
    for (NSArray *a in [log topArtists:8]) {
        if (a.count < 2 || ![a[0] isKindOfClass:[NSString class]]) continue;
        NSUInteger n = [a[1] unsignedIntegerValue];
        [names addObject:[NSString stringWithFormat:@"%@ (%lu %@)", a[0], (unsigned long)n, n == 1 ? @"listen" : @"listens"]];
    }
    if (names.count) [parts addObject:[@"Artists you listen to most:\n" stringByAppendingString:[names componentsJoinedByString:@"\n"]]];
    NSDictionary *t = [log totals];
    NSUInteger real = [t[@"full"] unsignedIntegerValue] + [t[@"partial"] unsignedIntegerValue];
    NSUInteger skipped = [t[@"skip"] unsignedIntegerValue] + [t[@"sampled"] unsignedIntegerValue] + [t[@"unattended"] unsignedIntegerValue];
    if (real || skipped)
        [parts addObject:[NSString stringWithFormat:@"%lu real %@ counted, %lu skips and previews left out.",
                          (unsigned long)real, real == 1 ? @"listen" : @"listens", (unsigned long)skipped]];
    NSString *text = parts.count
        ? [parts componentsJoinedByString:@"\n\n"]
        : @"Nothing yet. Play some music: songs you listen to most of the way count, skips don't.";
    text = [text stringByAppendingString:@"\n\nPlaylists favour songs and artists you really listen to, and your liked songs. Making or saving playlists doesn't change this."];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What it has learned" message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)shareTestLogFrom:(NSIndexPath *)indexPath {
    NSString *path = MXProbeLogPath();
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = [self.tableView cellForRowAtIndexPath:indexPath] ?: self.view;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)confirmReset:(BOOL)recents {
    YTMUAccountPlace *place = [YTMUAccount shared].place; // the one asked about, also after a switch
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:YTMUClearTitle(recents, [YTMUAccount shared].known)
        message:recents ? @"The Recent list in Musicx AI is cleared. Playlists you saved stay in your library."
                        : @"Recorded listens, skips and previews are cleared, so playlists stop favouring them. Nothing in YouTube Music changes."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Clear" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        if (recents) [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] reset];
        else [(YTMUListenLog *)[place personal:[YTMUListenLog class]] reset];
        [self refresh];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
