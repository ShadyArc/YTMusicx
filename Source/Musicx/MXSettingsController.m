#import "MXSettingsController.h"
#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "MXLibraryViewController.h"
#import "MXPrefs.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUSoundModel.h"
#import "MXProbe.h"
#import "MXSmoothChanges.h"

typedef NS_ENUM(NSInteger, MXSection) {
    MXSectionAI,
    MXSectionListening,
    MXSectionLibrary,
    MXSectionPlayback,
    MXSectionHome,
    MXSectionTest,
    MXSectionReset,
    MXSectionCount
};

@interface MXSettingsController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSString *libraryFooter; // as last shown
@end

@implementation MXSettingsController

- (NSString *)title { return @"Musicx Settings"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.tintColor = MXDream.lavender;
    self.view.backgroundColor = MXDream.night;

    [self styleBar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged)
                                                 name:MXThemeDidChangeNotification object:nil];

    if (self.navigationController.viewControllers.firstObject == self) {
        if (self.fromStudio)
            self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                                   target:self action:@selector(close)];
        else
            self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"]
                                                                                     style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    }

    // A plain YouTube Music list with bold headings, on the colour wash.
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = [UIColor clearColor];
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
    if (!self.fromStudio) self.tableView.tableHeaderView = [self studioCard];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(libraryProgress)
                                                 name:YTMULibraryProgressNotification object:nil];
    // The Gemini model is looked up once a key is added; show it when it's known.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(modelChanged)
                                                 name:YTMUAIModelDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keysChanged)
                                                 name:MXKeyFlowChangedNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    [[YTMULibrary shared] refreshCounts];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if ((self.isBeingDismissed || self.navigationController.isBeingDismissed) && self.onClose) self.onClose();
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// A small piece of the Musicx AI sky, with the way in.
- (UIView *)studioCard {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 214)];

    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.cornerRadius = 24;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [header addSubview:card];

    MXDreamBackgroundView *sky = [MXDreamBackgroundView new];
    sky.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:sky];

    UILabel *overline = [UILabel new];
    overline.attributedText = [[NSAttributedString alloc] initWithString:@"✦  MUSICX AI" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:12 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.4}];
    UILabel *title = [UILabel new];
    title.text = @"Playlists from a vibe";
    title.font = [MXDream fixedRounded:24 weight:UIFontWeightBold];
    title.textColor = MXDream.text;
    UILabel *subtitle = [UILabel new];
    subtitle.text = @"Describe a mood, a moment or a song you love.";
    subtitle.font = [MXDream fixedRounded:15 weight:UIFontWeightRegular];
    subtitle.textColor = MXDream.secondaryText;
    subtitle.numberOfLines = 2;
    MXGradientButton *open = [[MXGradientButton alloc] initWithTitle:@"Open Musicx AI" symbol:@"sparkles" height:44];
    [open addTarget:self action:@selector(openStudio) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[overline, title, subtitle, open]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentLeading;
    stack.spacing = 6;
    [stack setCustomSpacing:16 afterView:subtitle];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:header.topAnchor constant:12],
        [card.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-6],
        [card.leadingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.trailingAnchor],
        [sky.topAnchor constraintEqualToAnchor:card.topAnchor],
        [sky.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [sky.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [sky.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-20],
        [stack.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    ]];
    header.preservesSuperviewLayoutMargins = YES;
    return header;
}

- (void)openStudio {
    [MXDream tap];
    MXStudioViewController *studio = [MXStudioViewController studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:studio animated:YES completion:nil];
}

- (void)modelChanged {
    if (self.tableView.window)
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MXSectionAI] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)keysChanged {
    if (self.tableView.window) [self.tableView reloadData];
}

// Twice a second while the library is analyzed. Only the count changes in
// place: reloading the section would drop a tap on its switch. The section
// reloads only when its footer (a problem) changes.
- (void)libraryProgress {
    if (!self.tableView.window) return;
    NSString *footer = [self tableView:self.tableView titleForFooterInSection:MXSectionLibrary];
    if (![footer isEqualToString:self.libraryFooter]) {
        self.libraryFooter = footer;
        [UIView performWithoutAnimation:^{
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MXSectionLibrary] withRowAnimation:UITableViewRowAnimationNone];
        }];
        return;
    }
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:MXSectionLibrary]];
    NSString *detail = [self libraryDetail];
    if (cell && ![cell.detailTextLabel.text isEqualToString:detail]) {
        cell.detailTextLabel.text = detail;
        [cell setNeedsLayout];
    }
}

#pragma mark - Rows

- (BOOL)claudeActive {
    return [[YTMUAIClient provider] isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured];
}

// Clear at the top so the account colour shows through; the colour itself once scrolled.
- (void)styleBar {
    NSDictionary *title = @{NSForegroundColorAttributeName: MXDream.text,
                            NSFontAttributeName: [MXDream fixedRounded:17 weight:UIFontWeightSemibold]};
    UINavigationBarAppearance *top = [UINavigationBarAppearance new];
    [top configureWithTransparentBackground];
    top.titleTextAttributes = title;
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
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.text = [self tableView:tableView titleForHeaderInSection:section]; // as written, not in capitals
    header.textLabel.font = [MXDream fixedRounded:18 weight:UIFontWeightBold];
    header.textLabel.textColor = MXDream.text;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MXSectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: return [self claudeActive] ? 4 : 3;
        case MXSectionListening: return [YTMUListenLog isEnabled] ? 7 : 2;
        case MXSectionLibrary: return [[YTMUSoundModel shared] isAvailable] ? 3 : 2; // "Listen to songs" when the model is there
        case MXSectionPlayback: return 1;
        case MXSectionHome: return 1;
        case MXSectionTest: return 1;
        case MXSectionReset: return 2;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: return @"AI";
        case MXSectionListening: return @"Learning from your listening";
        case MXSectionLibrary: return @"Your library";
        case MXSectionPlayback: return @"Playback";
        case MXSectionHome: return @"Home screen";
        case MXSectionTest: return @"Test";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: {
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
        case MXSectionListening:
            return [YTMUListenLog isEnabled]
                ? @"Only real listens count as liking a song. Skips (under 30 seconds), quick previews and songs that kept playing while you were away or asleep are not counted."
                : @"Off: no plays are recorded. History songs are still used, with less weight.";
        case MXSectionLibrary: {
            NSString *problem = [YTMULibrary shared].isAnalyzing ? nil : [YTMULibrary shared].problem;
            NSString *about = @"Needed for good results: looks up the tempo, genre, mood, year and language of every song you like or play, so playlists use real details instead of song titles. Runs while YouTube Music is open, and keeps going on the home screen or lock screen while music plays.";
            if ([[YTMUSoundModel shared] isAvailable])
                about = [about stringByAppendingString:@"\n\nListen to songs: on Wi-Fi, a music model on your phone listens to a 30-second preview of each song (about 0.5 MB, deleted right after) to hear its style, mood and voice. Most played first."];
            return problem ? [NSString stringWithFormat:@"%@\n\n%@", problem, about] : about;
        }
        case MXSectionPlayback:
            return @"Like Apple Music: each song fades into the next over 2 seconds, and silence at the end of a song is cut. Albums played in order and videos play as they are.";
        case MXSectionHome:
            return @"A ✨ button in the top bar, next to cast and search, opens Musicx AI.";
        case MXSectionTest:
            return @"Temporary. Notes how YouTube Music gets each song's audio, for the first 20 songs you play. It holds no song names or links.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = [UIColor clearColor]; // a plain YouTube Music list on the colour wash
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.imageView.tintColor = MXDream.lavender;
    NSInteger row = indexPath.row;

    switch (indexPath.section) {
        case MXSectionAI: {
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

        case MXSectionListening: {
            NSInteger last = [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1;
            if (row == 0) {
                cell.textLabel.text = @"Learn from how I listen";
                cell.imageView.image = [UIImage systemImageNamed:@"ear"];
                UISwitch *sw = [UISwitch new];
                sw.onTintColor = MXDream.control;
                sw.on = [YTMUListenLog isEnabled];
                [sw addTarget:self action:@selector(toggleListening:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else if (row == last) {
                cell.textLabel.text = @"What it has learned";
                cell.imageView.image = [UIImage systemImageNamed:@"lightbulb"];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                NSDictionary *t = [[YTMUListenLog shared] totals];
                NSArray *rows = @[@[@"Real listens (counted)", @"checkmark.circle", @([t[@"full"] integerValue] + [t[@"partial"] integerValue])],
                                  @[@"Skips (not counted)", @"forward", t[@"skip"] ?: @0],
                                  @[@"Quick previews (not counted)", @"eye", t[@"sampled"] ?: @0],
                                  @[@"While away or asleep (not counted)", @"moon.zzz", t[@"unattended"] ?: @0],
                                  @[@"Tried out from the studio (not counted)", @"play.circle", t[@"tried"] ?: @0]];
                NSArray *r = rows[row - 1];
                cell.textLabel.text = r[0];
                cell.textLabel.adjustsFontSizeToFitWidth = YES;
                cell.imageView.image = [UIImage systemImageNamed:r[1]];
                cell.imageView.tintColor = [UIColor secondaryLabelColor];
                cell.detailTextLabel.text = [r[2] stringValue];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            break;
        }

        case MXSectionLibrary: {
            if (row == 0) {
                cell.textLabel.text = @"Your library";
                cell.imageView.image = [UIImage systemImageNamed:@"waveform"];
                cell.detailTextLabel.text = [self libraryDetail];
                cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
                cell.detailTextLabel.minimumScaleFactor = 0.7;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else if (row == 2) {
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

        case MXSectionPlayback: {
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

        case MXSectionHome: {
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

        case MXSectionTest:
            cell.textLabel.text = @"Share test log";
            cell.imageView.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
            cell.detailTextLabel.text = [[NSFileManager defaultManager] fileExistsAtPath:MXProbeLogPath()] ? nil : @"Nothing yet";
            break;
        case MXSectionReset:
            cell.textLabel.text = row == 0 ? @"Clear recent requests" : @"Clear listening log";
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.imageView.image = [UIImage systemImageNamed:@"trash"];
            cell.imageView.tintColor = [UIColor systemRedColor];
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
    switch (indexPath.section) {
        case MXSectionAI:
            if (row == 0) [self pickProviderFrom:indexPath];
            else if (row == 1 || row == 2) {
                NSString *provider = row == 1 ? YTMUAIProviderGemini : YTMUAIProviderClaude;
                if (![[MXKeyFlow checkingProvider] isEqualToString:provider]) [MXKeyFlow askForKey:provider from:self text:nil];
            }
            else [self pickModelFrom:indexPath];
            break;
        case MXSectionListening:
            if (row == [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1) [self showLearned];
            break;
        case MXSectionLibrary:
            if (row == 0) {
                MXLibraryViewController *library = [MXLibraryViewController new];
                library.modalPresentationStyle = UIModalPresentationFullScreen;
                [self presentViewController:library animated:YES completion:nil];
            }
            break;
        case MXSectionTest:
            [self shareTestLogFrom:indexPath];
            break;
        case MXSectionReset:
            [self confirmReset:row == 0];
            break;
    }
}

#pragma mark - Actions

- (void)toggleListening:(UISwitch *)sw {
    [YTMUListenLog setEnabled:sw.on];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MXSectionListening] withRowAnimation:UITableViewRowAnimationAutomatic];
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
            else { [YTMUAIClient setProvider:pid]; [self.tableView reloadData]; }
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
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:recents ? @"Clear recent requests?" : @"Clear listening log?"
        message:recents ? @"The Recent list in Musicx AI is cleared. Playlists you saved stay in your library."
                        : @"Recorded listens, skips and previews are cleared, so playlists stop favouring them. Nothing in YouTube Music changes."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Clear" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        if (recents) [[YTMUTasteMemory shared] reset]; else [[YTMUListenLog shared] reset];
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
