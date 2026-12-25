#import "MXSettingsController.h"
#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXLibraryViewController.h"
#import "MXListeningTab.h"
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

static YTMUAccountTab sLastTab = YTMUAccountTabListening; // the tab last looked at, while the app runs

@interface MXSettingsController ()
@property (nonatomic) YTMUAccountTab tab;
@property (nonatomic, strong) MXListeningTab *listening;
@property (nonatomic) NSUInteger realListens;
// The header: your picture, the summary and the tabs. Made once.
@property (nonatomic, strong) UIView *header;
@property (nonatomic, strong) UIImageView *photoView;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UIView *photoHint;
@property (nonatomic, strong) NSArray<UIButton *> *chips;
// The Library tab's card, changed in place while songs are analyzed.
@property (nonatomic, strong) UILabel *libraryHead, *libraryNote, *libraryProblem;
@property (nonatomic, strong) UIProgressView *libraryBar;
@property (nonatomic, strong) UIView *problemBox;
@property (nonatomic, strong) MXRow *libraryRow;
@end

@implementation MXSettingsController

- (NSString *)title { return @"Your Musicx"; }

- (void)viewDidLoad {
    self.tab = sLastTab;
    self.listening = [[MXListeningTab alloc] initWithPage:self];
    __weak typeof(self) weakSelf = self;
    self.listening.changed = ^{ if (weakSelf.tab == YTMUAccountTabListening) [weakSelf rebuild]; };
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
    [self.listening refresh];
    [[YTMULibrary shared] refreshCounts];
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
    self.libraryHead = self.libraryNote = self.libraryProblem = nil;
    self.libraryBar = nil;
    self.problemBox = nil;
    self.libraryRow = nil;
    YTMUAccountHas has = self.listening.has | ([YTMUAIClient geminiKey].length ? YTMUAccountHasGeminiKey : 0);
    for (NSNumber *section in YTMUAccountSections(self.tab, has)) {
        switch ((YTMUAccountSection)section.integerValue) {
            case YTMUAccountSectionAI: [self fillAI]; break;
            case YTMUAccountSectionKeyHelp: [self fillKeyHelp]; break;
            case YTMUAccountSectionLibrary: [self fillLibrary]; break;
            case YTMUAccountSectionPlayback: [self fillPlayback]; break;
            case YTMUAccountSectionHome: [self fillHome]; break;
            case YTMUAccountSectionRecents: [self fillRecents]; break;
            case YTMUAccountSectionTest: [self fillTest]; break;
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
    [self.listening refresh];
    [[YTMULibrary shared] refreshCounts];
}

// Twice a second while the library is analyzed. Changed in place: filling the page again
// would drop a tap on one of its switches.
- (void)libraryProgress {
    if (!self.viewIfLoaded.window) return;
    [self showSummary];
    [self showLibrary];
}

#pragma mark - Lines

- (MXRow *)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note tap:(void (^)(void))tap {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    [self.stack addArrangedSubview:row];
    return row;
}

- (void)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note on:(BOOL)on toggled:(SEL)toggled {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    row.end = MXSwitch(on, self, toggled);
    [self.stack addArrangedSubview:row];
}

// A paragraph under what it's about.
- (void)say:(NSString *)text color:(UIColor *)color {
    [self.stack addArrangedSubview:MXInset(MXLabel(text, 13, UIFontWeightRegular, color), 6, 20, 4)];
}

- (void)head:(NSString *)title { [self.stack addArrangedSubview:MXSectionHead(title, nil, nil)]; }

// One of a few in a sheet, the one in use ticked.
static void Choice(MXSheet *sheet, NSString *name, NSString *note, NSString *symbol, BOOL current, void (^then)(void)) {
    MXRow *row = [sheet add:name note:note symbol:symbol then:then];
    if (!current) return;
    UIImageView *tick = [[UIImageView alloc] initWithImage:MXSymbol(@"checkmark", 16, UIImageSymbolWeightSemibold)];
    tick.tintColor = MXDream.text;
    tick.isAccessibilityElement = YES;
    tick.accessibilityLabel = @"In use";
    row.end = tick;
}

#pragma mark - AI

- (void)fillAI {
    NSString *provider = [YTMUAIClient provider];
    __weak typeof(self) weakSelf = self;
    [self head:@"Which AI?"];
    // The model the key really uses, by its name.
    [self line:@"cpu" title:@"AI to use" note:[provider isEqualToString:YTMUAIProviderDevice] ? @"Phone only" : [YTMUAIClient modelName] tap:^{ [weakSelf pickProvider]; }];
    if ([provider isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured]) {
        NSString *model = nil;
        for (NSDictionary *m in [YTMUAIClient availableModels]) if ([m[@"id"] isEqualToString:[YTMUAIClient model]]) model = m[@"title"];
        [self line:@"slider.horizontal.3" title:@"Claude model" note:model tap:^{ [weakSelf pickModel]; }];
    }
    NSString *why = [YTMUAIClient whyNotWorking];
    if ([YTMUAIClient isConfigured] && why) [self say:why color:[UIColor systemOrangeColor]];
    if (![YTMUAIClient isConfigured]) {
        [self say:@"Needed for good results: a free Gemini key lets Musicx AI understand requests the way you'd say them, and know your songs. Without one, your phone reads requests alone."
            color:MXDream.secondaryText];
    } else {
        NSString *reader = [YTMUAIClient modelName], *describer = [YTMUAIClient bulkModelName];
        NSString *who = [reader isEqualToString:describer]
            ? [NSString stringWithFormat:@"%@ reads your requests and describes songs.", reader]
            : [NSString stringWithFormat:@"%@ reads your requests and %@ describes songs.", reader, describer];
        NSString *gemini = [provider isEqualToString:YTMUAIProviderGemini]
            ? @" Each Gemini model has a small free daily limit; when one runs out, the next takes over. On Gemini's free tier, Google may use what's sent to improve its products."
            : @"";
        [self say:[NSString stringWithFormat:@"%@ Songs are always picked from your music and YouTube Music, so nothing is made up.%@", who, gemini] color:MXDream.secondaryText];
    }
    [self head:@"Keys"];
    [self keyLine:@"Gemini key (free)" provider:YTMUAIProviderGemini saved:[YTMUAIClient geminiKey].length > 0];
    [self keyLine:@"Claude key (paid)" provider:YTMUAIProviderClaude saved:[YTMUAIClient claudeKey].length > 0];
}

// Checking, not working, added or not.
- (void)keyLine:(NSString *)title provider:(NSString *)provider saved:(BOOL)saved {
    BOOL checking = [[MXKeyFlow checkingProvider] isEqualToString:provider], broken = saved && [YTMUAIClient keyProblemFor:provider];
    __weak typeof(self) weakSelf = self;
    MXRow *row = [self line:@"key" title:title note:checking ? @"Checking…" : broken ? @"Not working" : saved ? @"Added" : @"Not added" tap:^{
        if (![[MXKeyFlow checkingProvider] isEqualToString:provider]) [MXKeyFlow askForKey:provider from:weakSelf text:nil];
    }];
    if (checking) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        row.end = spinner;
    } else if (broken) {
        row.noteLabel.textColor = [UIColor systemOrangeColor];
    }
}

- (void)fillKeyHelp {
    [self head:@"How to get a free key"];
    [self line:@"safari" title:@"Get a free Gemini key" note:@"aistudio.google.com" tap:^{ [MXKeyFlow openKeyPage]; }];
    [self say:@"Sign in with a Google account, tap Get API key and copy it. No card needed. Then tap Gemini key above and paste it. The key stays in this phone's Keychain." color:MXDream.secondaryText];
}

- (void)pickProvider {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Which AI?" text:@"The AI only reads your request and describes songs. Picking and ordering songs always happens on your phone."];
    NSString *current = [YTMUAIClient provider];
    __weak typeof(self) weakSelf = self;
    for (NSArray *o in @[@[YTMUAIProviderGemini, @"Gemini", @"Free, with a key from Google", @"sparkles"],
                         @[YTMUAIProviderClaude, @"Claude", @"Paid, with your own key", @"text.bubble"],
                         @[YTMUAIProviderDevice, @"Phone only", @"Private. Understands less", @"iphone"]]) {
        NSString *provider = o[0];
        Choice(sheet, o[1], o[2], o[3], [current isEqualToString:provider], ^{
            BOOL needsKey = ([provider isEqualToString:YTMUAIProviderGemini] && ![YTMUAIClient geminiKey].length) ||
                            ([provider isEqualToString:YTMUAIProviderClaude] && ![YTMUAIClient claudeKey].length);
            if (needsKey) [MXKeyFlow askForKey:provider from:weakSelf text:nil];
            else { [YTMUAIClient setProvider:provider]; [weakSelf rebuild]; }
        });
    }
    [sheet showFrom:self];
}

- (void)pickModel {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Claude model" text:nil];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *m in [YTMUAIClient availableModels])
        Choice(sheet, m[@"title"], nil, @"text.bubble", [m[@"id"] isEqualToString:[YTMUAIClient model]], ^{
            [YTMUAIClient setModel:m[@"id"]];
            [weakSelf rebuild];
        });
    [sheet showFrom:self];
}

#pragma mark - Library

- (BOOL)canListen { return [[YTMUSoundModel shared] isAvailable] && !MXPrefBool(MXSoundListenOffKey); }

// How many songs are analyzed, a bar, and what's heard; then the switches.
- (void)fillLibrary {
    self.libraryHead = MXLabel(nil, 22, UIFontWeightHeavy, MXDream.text);
    self.libraryBar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.libraryBar.progressTintColor = MXDream.accent;
    self.libraryBar.trackTintColor = [UIColor colorWithWhite:1 alpha:0.12];
    self.libraryBar.layer.cornerRadius = 3;
    self.libraryBar.clipsToBounds = YES;
    self.libraryBar.isAccessibilityElement = NO;
    [self.libraryBar.heightAnchor constraintEqualToConstant:6].active = YES;
    self.libraryNote = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:@[self.libraryHead, self.libraryBar, self.libraryNote]];
    card.axis = UILayoutConstraintAxisVertical;
    card.spacing = 11;
    [self.stack addArrangedSubview:MXInset(MXCard(card), 14, 0, 0)];
    self.libraryProblem = MXLabel(nil, 14, UIFontWeightRegular, [UIColor systemOrangeColor]);
    self.problemBox = MXInset(self.libraryProblem, 10, 20, 0);
    [self.stack addArrangedSubview:self.problemBox];

    __weak typeof(self) weakSelf = self;
    self.libraryRow = [self line:@"music.note.list" title:@"Your library" note:nil tap:^{
        MXLibraryViewController *library = [MXLibraryViewController new];
        library.modalPresentationStyle = UIModalPresentationFullScreen;
        [weakSelf presentViewController:library animated:YES completion:nil];
    }];
    [self showLibrary];
    [self line:@"arrow.clockwise" title:@"Keep analyzing when the app is open" note:@"Also on the home or lock screen while music plays" on:[YTMULibrary autoAnalyze] toggled:@selector(autoAnalyzeSwitched:)];
    if ([[YTMUSoundModel shared] isAvailable])
        [self line:[UIImage systemImageNamed:@"ear"] ? @"ear" : @"waveform" title:@"Listen to songs" note:@"A 30-second preview of each, about 0.5 MB, on Wi-Fi or mobile data" on:!MXPrefBool(MXSoundListenOffKey) toggled:@selector(soundListenSwitched:)];
    [self say:@"Needed for good results: Musicx looks up the tempo, genre, mood, year and language of every song you like or play, so playlists use real details instead of song titles." color:MXDream.secondaryText];
    if ([[YTMUSoundModel shared] isAvailable])
        [self say:@"Listening is done by a music model on your phone. It hears each song's style, mood and voice, most played first, and deletes the preview right after." color:MXDream.secondaryText];
}

- (void)showLibrary {
    if (!self.libraryHead) return;
    YTMULibrary *library = [YTMULibrary shared];
    BOOL listens = [self canListen];
    self.libraryHead.text = YTMULibraryHeadline(library.totalCount, library.analyzedCount, library.isAnalyzing);
    self.libraryNote.text = YTMULibraryNote(library.totalCount, library.analyzedCount, library.heardCount, listens, library.isAnalyzing);
    [self.libraryBar setProgress:(float)YTMULibraryProgress(library.totalCount, library.analyzedCount, library.heardCount, listens) animated:self.libraryBar.window != nil];
    NSString *problem = library.isAnalyzing ? nil : library.problem;
    if (problem.length) self.libraryProblem.text = problem;
    if (self.problemBox.hidden != !problem.length) self.problemBox.hidden = !problem.length;
    NSString *detail = [self libraryDetail];
    if (![self.libraryRow.noteLabel.text isEqualToString:detail]) [self.libraryRow setNote:detail];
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

// Off: nothing more is downloaded, even mid-run. On: carries on, like the analysis.
- (void)soundListenSwitched:(UISwitch *)sw {
    MXSetPrefBool(MXSoundListenOffKey, !sw.on);
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
    [self showLibrary]; // the card's bar and line count listening, or not
}

- (void)autoAnalyzeSwitched:(UISwitch *)sw {
    [YTMULibrary setAutoAnalyze:sw.on];
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
}

#pragma mark - Settings

- (void)fillPlayback {
    [self head:@"Playback"];
    [self line:@"waveform" title:@"Smooth song changes" note:@"On the beat, about 8 seconds" on:[MXSmoothChanges isEnabled] toggled:@selector(smoothChangesSwitched:)];
    [self say:@"Songs with a steady beat and about the same speed are mixed on the beat. The others get a short fade, and silence at the end of a song is cut. Albums played in order and videos play as they are.\n\nTo find the beat of a next song you haven't played here yet, about 0.5 MB of it is downloaded, on Wi-Fi or mobile data, also in Low Data Mode."
        color:MXDream.secondaryText];
}

- (void)fillHome {
    [self head:@"Home screen"];
    [self line:@"sparkles" title:@"✨ button in the top bar" note:@"Next to cast and search. Opens Musicx AI" on:!MXPrefBool(MXHideTopButtonKey) toggled:@selector(topButtonSwitched:)];
}

- (void)fillRecents {
    [self head:@"Musicx AI"];
    __weak typeof(self) weakSelf = self;
    [[self line:@"trash" title:@"Clear recent requests" note:nil tap:^{
        YTMUAccountPlace *place = [YTMUAccount shared].place; // the one asked about, also after a switch
        MXAsk(weakSelf, YTMUClearRecentsTitle([YTMUAccount shared].known), @"The Recent list in Musicx AI is cleared. Playlists you saved stay in your library.", @"Clear", ^{
            [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] reset];
            [MXToast show:@"Recent requests cleared" in:weakSelf.view];
        });
    }] makeRed];
}

- (void)fillTest {
    [self head:@"Test"];
    BOOL any = [[NSFileManager defaultManager] fileExistsAtPath:MXProbeLogPath()];
    MXRow *row = [self line:@"square.and.arrow.up" title:@"Share test log" note:any ? nil : @"Nothing yet" tap:nil];
    __weak typeof(self) weakSelf = self;
    __weak MXRow *weakRow = row;
    row.onTap = ^{ [weakSelf shareTestLogFrom:weakRow]; };
    [self say:@"Temporary. Notes the songs you play (title and artist, unless “Learn from how I listen” is off or you listen privately), how YouTube Music gets their audio, how song changes went, the beats Musicx heard, and where it looked for your picture. It holds no links or account details, and stays on your phone until you share it."
        color:MXDream.secondaryText];
}

- (void)topButtonSwitched:(UISwitch *)sw { MXSetPrefBool(MXHideTopButtonKey, !sw.on); }
- (void)smoothChangesSwitched:(UISwitch *)sw { [MXSmoothChanges setEnabled:sw.on]; }

- (void)shareTestLogFrom:(UIView *)row {
    NSString *path = MXProbeLogPath();
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = row ?: self.view;
    [self presentViewController:share animated:YES completion:nil];
}

@end
