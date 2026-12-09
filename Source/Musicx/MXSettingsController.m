#import "MXSettingsController.h"
#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXPrefs.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMULibrary.h"

typedef NS_ENUM(NSInteger, MXSection) {
    MXSectionAI,
    MXSectionListening,
    MXSectionLibrary,
    MXSectionHome,
    MXSectionReset,
    MXSectionCount
};

@interface MXSettingsController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSString *checkingProvider; // whose key is being checked right now
@end

@implementation MXSettingsController

- (NSString *)title { return @"Musicx Settings"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.tintColor = MXDream.lavender;
    self.view.backgroundColor = MXDream.night;

    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithDefaultBackground];
    bar.backgroundColor = [MXDream.night colorWithAlphaComponent:0.7];
    bar.titleTextAttributes = @{NSForegroundColorAttributeName: MXDream.text,
                                NSFontAttributeName: [MXDream fixedRounded:17 weight:UIFontWeightSemibold]};
    self.navigationItem.standardAppearance = bar;
    self.navigationItem.scrollEdgeAppearance = bar;

    if (self.navigationController.viewControllers.firstObject == self) {
        if (self.fromStudio)
            self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                                   target:self action:@selector(close)];
        else
            self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"]
                                                                                     style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    }

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = [UIColor clearColor];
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
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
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
    MXStudioViewController *studio = [MXStudioViewController new];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:studio animated:YES completion:nil];
}

- (void)modelChanged {
    if (self.tableView.window)
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MXSectionAI] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)libraryProgress {
    if (self.tableView.window)
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MXSectionLibrary] withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - Rows

- (BOOL)claudeActive {
    return [[YTMUAIClient provider] isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MXSectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: return [self claudeActive] ? 4 : 3;
        case MXSectionListening: return [YTMUListenLog isEnabled] ? 6 : 2;
        case MXSectionLibrary: return 1;
        case MXSectionHome: return 1;
        case MXSectionReset: return 2;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: return @"AI";
        case MXSectionListening: return @"Learning from your listening";
        case MXSectionLibrary: return @"Your library";
        case MXSectionHome: return @"Home screen";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case MXSectionAI: {
            if (![YTMUAIClient isConfigured])
                return @"Musicx AI works fully on your phone with no account. A free Gemini key makes it understand loose requests better and know more songs.";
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
        case MXSectionLibrary:
            return @"Looks up details like tempo, genre and mood for every song in your liked songs and history, so playlists use real data for all of them. Runs while the app is open.";
        case MXSectionHome:
            return @"A ✨ button in the top bar, next to cast and search, opens Musicx AI.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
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
                sw.onTintColor = MXDream.lavender;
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
                                  @[@"While away or asleep (not counted)", @"moon.zzz", t[@"unattended"] ?: @0]];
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
            YTMULibrary *library = [YTMULibrary shared];
            cell.textLabel.text = @"Analyze my whole library now";
            cell.imageView.image = [UIImage systemImageNamed:@"waveform"];
            if (library.isAnalyzing) {
                cell.detailTextLabel.text = library.totalCount
                    ? [NSString stringWithFormat:@"%lu of %lu", (unsigned long)library.analyzedCount, (unsigned long)library.totalCount]
                    : @"Starting…";
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else if (library.totalCount) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu of %lu done", (unsigned long)library.analyzedCount, (unsigned long)library.totalCount];
            }
            break;
        }

        case MXSectionHome: {
            cell.textLabel.text = @"✨ button in the top bar";
            cell.imageView.image = [UIImage systemImageNamed:@"sparkles"];
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = MXDream.lavender;
            sw.on = !MXPrefBool(MXHideTopButtonKey);
            [sw addTarget:self action:@selector(toggleTopButton:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }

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
                if (![self.checkingProvider isEqualToString:provider]) [self askForKey:provider];
            }
            else [self pickModelFrom:indexPath];
            break;
        case MXSectionListening:
            if (row == [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1) [self showLearned];
            break;
        case MXSectionLibrary:
            if (![YTMULibrary shared].isAnalyzing) {
                [[YTMULibrary shared] analyzeInBackground];
                [self libraryProgress];
            }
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
            if (needsKey) [self askForKey:pid];
            else { [YTMUAIClient setProvider:pid]; [self.tableView reloadData]; }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

- (void)askForKey:(NSString *)provider {
    [self askForKey:provider text:nil];
}

// text: what to show in the field (a key that didn't work, to fix); nil shows the saved key.
- (void)askForKey:(NSString *)provider text:(NSString *)text {
    BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini];
    NSString *title = gemini ? @"Gemini API key (free)" : @"Claude API key (paid)";
    NSString *message = gemini
        ? @"Get a free key at aistudio.google.com (sign in with Google, then \"Get API key\"). No card needed. On the free tier Google may use what you send (your requests and song titles) to improve its products. The key stays in this device's Keychain."
        : @"A key from console.anthropic.com. API use is billed by Anthropic separately from Claude Pro or Max subscriptions. The key stays in this device's Keychain.";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = gemini ? @"AIza…" : @"sk-ant-…";
        f.secureTextEntry = YES;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.text = text ?: (gemini ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]);
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if ((gemini ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]).length)
        [a addAction:[UIAlertAction actionWithTitle:@"Remove key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            if (gemini) [YTMUAIClient setGeminiKey:nil]; else [YTMUAIClient setClaudeKey:nil];
            if ([[YTMUAIClient provider] isEqualToString:provider]) [YTMUAIClient setProvider:YTMUAIProviderDevice];
            [self.tableView reloadData];
        }]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Check and Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *key = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (key.length) [self checkKey:key provider:provider];
    }]];
    [self showAlert:a];
}

// The key row's right side: checking, not working, added or not.
- (void)showKeyStateIn:(UITableViewCell *)cell provider:(NSString *)provider {
    BOOL saved = ([provider isEqualToString:YTMUAIProviderGemini] ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]).length > 0;
    if ([self.checkingProvider isEqualToString:provider]) {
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

// Asks Google or Anthropic whether the key works, and only then saves it. Its
// row says it's checking meanwhile.
- (void)checkKey:(NSString *)key provider:(NSString *)provider {
    self.checkingProvider = provider;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSDictionary *> *models = [YTMUAIClient checkKey:key provider:provider error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini];
            if (models) { // it works: save it, even if this screen was closed meanwhile
                if (gemini) [YTMUAIClient setGeminiKey:key];
                else {
                    [YTMUAIClient setClaudeKey:key];
                    if (![[models valueForKey:@"id"] containsObject:[YTMUAIClient model]]) [YTMUAIClient setModel:models.firstObject[@"id"]];
                }
            }
            MXSettingsController *s = weakSelf;
            if (!s) return;
            s.checkingProvider = nil;
            [s.tableView reloadData];
            if (models) [s keyWorksFor:provider models:models];
            else [s key:key failedFor:provider because:error.localizedDescription];
        });
    });
}

- (void)keyWorksFor:(NSString *)provider models:(NSArray<NSDictionary *> *)models {
    BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini];
    NSString *reader = [YTMUAIClient modelName], *describer = [YTMUAIClient bulkModelName], *uses;
    if (!gemini) uses = [NSString stringWithFormat:@"Musicx AI uses %@. You can pick another under “Claude model”.", reader];
    else if ([reader isEqualToString:describer]) uses = [NSString stringWithFormat:@"Musicx AI uses %@.", reader];
    else uses = [NSString stringWithFormat:@"Musicx AI reads your requests with %@ and describes songs with %@. When a model's free daily limit runs out, the next one takes over.", reader, describer];
    NSString *message = [NSString stringWithFormat:@"Models it can use for Musicx AI:\n%@\n\n%@", [[models valueForKey:@"name"] componentsJoinedByString:@"\n"], uses];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:gemini ? @"Your Gemini key works" : @"Your Claude key works"
                                                               message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self showAlert:a];
    [MXDream success];
}

- (void)key:(NSString *)key failedFor:(NSString *)provider because:(NSString *)why {
    BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini];
    BOOL hasOld = (gemini ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]).length > 0;
    NSString *message = [NSString stringWithFormat:@"%@\n\n%@", why.length ? why : @"The key couldn't be checked.",
                         hasOld ? @"It wasn't saved. Your earlier key is still used." : @"It wasn't saved."];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"That key didn't work" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Try Again" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self askForKey:provider text:key];
    }]];
    [self showAlert:a];
    [MXDream warning];
}

// Shows an alert over whatever is open, once an alert on its way out has gone.
- (void)showAlert:(UIAlertController *)alert {
    UIViewController *top = self;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    if (top.presentedViewController.isBeingDismissed) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf showAlert:alert]; });
        return;
    }
    [top presentViewController:alert animated:YES completion:nil];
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
