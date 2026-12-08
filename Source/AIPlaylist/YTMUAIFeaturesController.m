#import "YTMUAIFeaturesController.h"
#import "YTMUAIPlaylistViewController.h"
#import "YTMUAIClient.h"
#import "YTMUListenLog.h"
#import "YTMUTasteMemory.h"

typedef NS_ENUM(NSInteger, YTMUAISection) {
    YTMUAISectionPlaylists,
    YTMUAISectionAI,
    YTMUAISectionListening,
    YTMUAISectionShortcut,
    YTMUAISectionReset,
    YTMUAISectionCount
};

static const NSUInteger kRecentShown = 5;

static UIColor *Accent(void) { return [UIColor colorWithRed:230/255.0 green:75/255.0 blue:75/255.0 alpha:1]; }

static BOOL Pref(NSString *key) {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"][key] boolValue];
}

static void SetPref(NSString *key, BOOL value) {
    NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"]];
    prefs[key] = @(value);
    [[NSUserDefaults standardUserDefaults] setObject:prefs forKey:@"YTMUltimate"];
}

@interface YTMUAIFeaturesController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSArray<NSDictionary *> *recent;
@end

@implementation YTMUAIFeaturesController

- (NSString *)title { return @"AI Features"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    // Opened on its own (top-bar button): needs its own close button.
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"]
            style:UIBarButtonItemStylePlain target:self action:@selector(close)];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    NSArray *sessions = [[[YTMUTasteMemory shared] sessions] reverseObjectEnumerator].allObjects;
    NSMutableArray *recent = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *s in sessions) {
        NSString *prompt = s[@"prompt"];
        if (![prompt length] || [seen containsObject:[prompt lowercaseString]]) continue;
        [seen addObject:[prompt lowercaseString]];
        [recent addObject:s];
        if (recent.count >= kRecentShown) break;
    }
    self.recent = recent;
    [self.tableView reloadData];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)openCreatorWithPrompt:(NSString *)prompt {
    YTMUAIPlaylistViewController *vc = [YTMUAIPlaylistViewController new];
    vc.initialPrompt = prompt;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - Rows

- (BOOL)claudeActive {
    return [[YTMUAIClient provider] isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return YTMUAISectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case YTMUAISectionPlaylists: return 1 + self.recent.count;
        case YTMUAISectionAI: return [self claudeActive] ? 4 : 3;
        case YTMUAISectionListening: return [YTMUListenLog isEnabled] ? 6 : 2;
        case YTMUAISectionShortcut: return 1;
        case YTMUAISectionReset: return 2;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case YTMUAISectionPlaylists: return self.recent.count ? @"Playlists · tap a recent one to make it again" : @"Playlists";
        case YTMUAISectionAI: return @"AI";
        case YTMUAISectionListening: return @"Learning from your listening";
        case YTMUAISectionShortcut: return @"Shortcut";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case YTMUAISectionPlaylists:
            return @"Describe a mood, or ask for songs like one you love (\"songs like Blinding Lights\"). Songs come from your liked songs, your history and YouTube Music, then you refine and save.";
        case YTMUAISectionAI:
            return [YTMUAIClient isConfigured]
                ? [NSString stringWithFormat:@"%@ reads your requests and describes songs. Songs are always picked from your library and YouTube Music, so nothing is made up.%@",
                   [YTMUAIClient providerName],
                   [[YTMUAIClient provider] isEqualToString:YTMUAIProviderGemini] ? @" On Gemini's free tier, Google may use what's sent to improve its products." : @""]
                : @"Works fully on your phone with no account. Add a free Gemini key for better understanding of loose requests and better knowledge of songs.";
        case YTMUAISectionListening:
            return [YTMUListenLog isEnabled]
                ? @"Only real listens count as liking a song. Skips (under 30 seconds), quick previews and songs that kept playing while you were away or asleep are not counted."
                : @"Off: no plays are recorded. History songs are still used, with less weight.";
        case YTMUAISectionShortcut:
            return @"A ✨ button in the top bar, next to search and cast, opens this page.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    NSInteger row = indexPath.row;

    switch (indexPath.section) {
        case YTMUAISectionPlaylists:
            if (row == 0) {
                cell.textLabel.text = @"Create an AI playlist";
                cell.textLabel.textColor = Accent();
                cell.textLabel.font = [UIFont boldSystemFontOfSize:17];
                cell.imageView.image = [UIImage systemImageNamed:@"sparkles"];
                cell.imageView.tintColor = Accent();
            } else {
                NSDictionary *s = self.recent[row - 1];
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
                cell.textLabel.text = [s[@"name"] length] ? s[@"name"] : s[@"prompt"];
                cell.detailTextLabel.text = s[@"prompt"];
                cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
                cell.imageView.image = [UIImage systemImageNamed:@"clock.arrow.circlepath"];
                cell.imageView.tintColor = [UIColor secondaryLabelColor];
            }
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;

        case YTMUAISectionAI: {
            NSString *provider = [YTMUAIClient provider];
            if (row == 0) {
                cell.textLabel.text = @"AI to use";
                cell.imageView.image = [UIImage systemImageNamed:@"cpu"];
                cell.detailTextLabel.text = [provider isEqualToString:YTMUAIProviderGemini] ? @"Gemini"
                                          : [provider isEqualToString:YTMUAIProviderClaude] ? @"Claude" : @"Phone only";
            } else if (row == 1) {
                cell.textLabel.text = @"Gemini API key (free)";
                cell.imageView.image = [UIImage systemImageNamed:@"key"];
                cell.detailTextLabel.text = [YTMUAIClient geminiKey].length ? @"Added" : @"Not added";
            } else if (row == 2) {
                cell.textLabel.text = @"Claude API key (paid)";
                cell.imageView.image = [UIImage systemImageNamed:@"key"];
                cell.detailTextLabel.text = [YTMUAIClient claudeKey].length ? @"Added" : @"Not added";
            } else {
                cell.textLabel.text = @"Claude model";
                cell.imageView.image = [UIImage systemImageNamed:@"slider.horizontal.3"];
                for (NSDictionary *m in [YTMUAIClient availableModels])
                    if ([m[@"id"] isEqualToString:[YTMUAIClient model]]) cell.detailTextLabel.text = m[@"title"];
            }
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }

        case YTMUAISectionListening: {
            if (row == 0) {
                cell.textLabel.text = @"Learn from how I listen";
                cell.imageView.image = [UIImage systemImageNamed:@"ear"];
                UISwitch *sw = [UISwitch new];
                sw.onTintColor = Accent();
                sw.on = [YTMUListenLog isEnabled];
                [sw addTarget:self action:@selector(toggleListening:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else if (row == [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1) {
                cell.textLabel.text = @"What it has learned";
                cell.imageView.image = [UIImage systemImageNamed:@"brain"] ?: [UIImage systemImageNamed:@"lightbulb"];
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

        case YTMUAISectionShortcut: {
            cell.textLabel.text = @"AI button in the top bar";
            cell.imageView.image = [UIImage systemImageNamed:@"sparkles"];
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = Accent();
            sw.on = !Pref(YTMUAIHideTopButtonKey);
            [sw addTarget:self action:@selector(toggleTopButton:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }

        case YTMUAISectionReset:
            cell.textLabel.text = row == 0 ? @"Forget learned taste" : @"Clear listening log";
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.imageView.image = [UIImage systemImageNamed:@"trash"];
            cell.imageView.tintColor = [UIColor systemRedColor];
            break;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    return cell.selectionStyle != UITableViewCellSelectionStyleNone;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = indexPath.row;
    switch (indexPath.section) {
        case YTMUAISectionPlaylists:
            [self openCreatorWithPrompt:row == 0 ? nil : self.recent[row - 1][@"prompt"]];
            break;
        case YTMUAISectionAI:
            if (row == 0) [self pickProviderFrom:indexPath];
            else if (row == 1) [self askForKey:YTMUAIProviderGemini];
            else if (row == 2) [self askForKey:YTMUAIProviderClaude];
            else [self pickModelFrom:indexPath];
            break;
        case YTMUAISectionListening:
            if (row == [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1) [self showLearned];
            break;
        case YTMUAISectionReset:
            [self confirmReset:row == 0];
            break;
    }
}

#pragma mark - Actions

- (void)toggleListening:(UISwitch *)sw {
    [YTMUListenLog setEnabled:sw.on];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:YTMUAISectionListening] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)toggleTopButton:(UISwitch *)sw {
    SetPref(YTMUAIHideTopButtonKey, !sw.on);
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
            else { [YTMUAIClient setProvider:pid]; [self reload]; }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

- (void)askForKey:(NSString *)provider {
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
        f.text = gemini ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if ((gemini ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey]).length)
        [a addAction:[UIAlertAction actionWithTitle:@"Remove key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            if (gemini) [YTMUAIClient setGeminiKey:nil]; else [YTMUAIClient setClaudeKey:nil];
            if ([[YTMUAIClient provider] isEqualToString:provider]) [YTMUAIClient setProvider:YTMUAIProviderDevice];
            [self reload];
        }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *key = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!key.length) return;
        if (gemini) [YTMUAIClient setGeminiKey:key]; else [YTMUAIClient setClaudeKey:key];
        [self reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)pickModelFrom:(NSIndexPath *)indexPath {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Claude model" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *m in [YTMUAIClient availableModels]) {
        BOOL current = [m[@"id"] isEqualToString:[YTMUAIClient model]];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", current ? @"✓ " : @"", m[@"title"]]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [YTMUAIClient setModel:m[@"id"]]; [self reload]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

- (void)showLearned {
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];
    NSMutableArray *parts = [NSMutableArray array];
    NSString *aff = [memory topAffinitiesSummary], *rules = [memory standingRulesSummary];
    if (aff.length) [parts addObject:aff];
    if (rules.length) [parts addObject:[@"Always: " stringByAppendingString:rules]];
    if (memory.profile.length) [parts addObject:memory.profile];
    NSString *text = parts.count ? [parts componentsJoinedByString:@"\n\n"]
                                 : @"Nothing yet. Save and rate a few playlists, and swipe away songs that don't fit.";
    text = [text stringByAppendingFormat:@"\n\n%lu playlists remembered.", (unsigned long)memory.sessions.count];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What it has learned" message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)confirmReset:(BOOL)taste {
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:taste ? @"Forget learned taste?" : @"Clear listening log?"
        message:taste ? @"Learned likes, dislikes, rules and recent playlists are cleared. Playlists you saved stay in your library."
                      : @"Recorded listens, skips and previews are cleared. Nothing in YouTube Music changes."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:taste ? @"Forget" : @"Clear" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        if (taste) [[YTMUTasteMemory shared] reset]; else [[YTMUListenLog shared] reset];
        [self reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
