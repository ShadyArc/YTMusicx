#import "YTMUAIPlaylistViewController.h"
#import "YTMUAIClient.h"
#import "YTMUInnerTube.h"
#import "YTMUTasteMemory.h"

static const NSUInteger kMaxLibraryTracks = 2500;

@interface YTMUAIPlaylistViewController () <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextView *promptView;
@property (nonatomic, strong) UILabel *placeholderLabel;
@property (nonatomic, strong) UISegmentedControl *sourceControl;
@property (nonatomic, strong) UIButton *generateButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIToolbar *toolbar;

@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<YTMUTrack *> *> *libraryCache;
@property (nonatomic, strong) YTMUAIPlaylistResult *result;
@property (nonatomic, strong) NSMutableSet<NSString *> *deselected; // videoIds the user unticked
@property (nonatomic, copy) NSString *lastPrompt;
@property (nonatomic, assign) BOOL busy;
@end

@implementation YTMUAIPlaylistViewController

- (NSString *)title { return @"AI Playlist"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.libraryCache = [NSMutableDictionary dictionary];
    self.deselected = [NSMutableSet set];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"]
        style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"gearshape"]
        style:UIBarButtonItemStylePlain target:self action:@selector(showSettings)];

    self.toolbar = [UIToolbar new];
    self.toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    self.toolbar.hidden = YES;
    UIBarButtonItem *again = [[UIBarButtonItem alloc] initWithTitle:@"Try again" style:UIBarButtonItemStylePlain target:self action:@selector(generate)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *save = [[UIBarButtonItem alloc] initWithTitle:@"Save to Library" style:UIBarButtonItemStyleDone target:self action:@selector(savePlaylist)];
    self.toolbar.items = @[again, flex, save];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.tableHeaderView = [self buildHeader];

    [self.view addSubview:self.tableView];
    [self.view addSubview:self.toolbar];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.toolbar.topAnchor],
        [self.toolbar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.toolbar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.toolbar.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (![YTMUAIClient apiKey].length) [self askForApiKey];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                        withHorizontalFittingPriority:UILayoutPriorityRequired
                              verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(header.frame.size.height - size.height) > 0.5 || fabs(header.frame.size.width - width) > 0.5) {
        header.frame = CGRectMake(0, 0, width, size.height);
        self.tableView.tableHeaderView = header;
    }
}

- (UIView *)buildHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 260)];

    UILabel *intro = [UILabel new];
    intro.text = @"Describe the playlist you want. It's built from your liked songs and listening history, and gets better the more you rate it.";
    intro.numberOfLines = 0;
    intro.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    intro.textColor = [UIColor secondaryLabelColor];

    self.promptView = [UITextView new];
    self.promptView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.promptView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.promptView.layer.cornerRadius = 10;
    self.promptView.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    self.promptView.delegate = self;
    self.promptView.returnKeyType = UIReturnKeyGo;

    self.placeholderLabel = [UILabel new];
    self.placeholderLabel.text = @"e.g. chill English songs from my liked songs\nor upbeat EDM from my history for the gym";
    self.placeholderLabel.numberOfLines = 0;
    self.placeholderLabel.font = self.promptView.font;
    self.placeholderLabel.textColor = [UIColor placeholderTextColor];
    self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptView addSubview:self.placeholderLabel];

    self.sourceControl = [[UISegmentedControl alloc] initWithItems:@[@"Liked + History", @"Liked", @"History"]];
    self.sourceControl.selectedSegmentIndex = 0;

    self.generateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.generateButton setTitle:@"Create with AI" forState:UIControlStateNormal];
    [self.generateButton setImage:[UIImage systemImageNamed:@"sparkles"] forState:UIControlStateNormal];
    self.generateButton.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    self.generateButton.backgroundColor = [UIColor systemRedColor];
    self.generateButton.tintColor = [UIColor whiteColor];
    self.generateButton.layer.cornerRadius = 12;
    [self.generateButton addTarget:self action:@selector(generate) forControlEvents:UIControlEventTouchUpInside];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;

    self.statusLabel = [UILabel new];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.statusLabel.textColor = [UIColor secondaryLabelColor];

    UIStackView *status = [[UIStackView alloc] initWithArrangedSubviews:@[self.spinner, self.statusLabel]];
    status.spacing = 8;
    status.alignment = UIStackViewAlignmentCenter;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[intro, self.promptView, self.sourceControl, self.generateButton, status]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:header.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-8],
        [self.promptView.heightAnchor constraintEqualToConstant:96],
        [self.generateButton.heightAnchor constraintEqualToConstant:48],
        [self.placeholderLabel.topAnchor constraintEqualToAnchor:self.promptView.topAnchor constant:10],
        [self.placeholderLabel.leadingAnchor constraintEqualToAnchor:self.promptView.leadingAnchor constant:13],
        [self.placeholderLabel.widthAnchor constraintEqualToAnchor:self.promptView.widthAnchor constant:-26],
    ]];
    return header;
}

#pragma mark - Text view

- (void)textViewDidChange:(UITextView *)textView {
    self.placeholderLabel.hidden = textView.text.length > 0;
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if ([text isEqualToString:@"\n"]) { [self generate]; return NO; }
    return YES;
}

#pragma mark - State

- (void)setStatus:(NSString *)text busy:(BOOL)busy {
    self.busy = busy;
    self.statusLabel.text = text;
    busy ? [self.spinner startAnimating] : [self.spinner stopAnimating];
    self.generateButton.enabled = !busy;
    self.generateButton.alpha = busy ? 0.5 : 1;
    for (UIBarButtonItem *item in self.toolbar.items) item.enabled = !busy;
    [self.view setNeedsLayout];
}

- (YTMULibrarySource)selectedSources {
    switch (self.sourceControl.selectedSegmentIndex) {
        case 1: return YTMULibrarySourceLiked;
        case 2: return YTMULibrarySourceHistory;
        default: return YTMULibrarySourceLiked | YTMULibrarySourceHistory;
    }
}

- (void)showError:(NSError *)error {
    [self setStatus:nil busy:NO];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't do that"
        message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Generate

- (void)generate {
    if (self.busy) return;
    NSString *prompt = [self.promptView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!prompt.length) { [self.promptView becomeFirstResponder]; return; }
    if (![YTMUAIClient apiKey].length) { [self askForApiKey]; return; }
    [self.view endEditing:YES];

    YTMULibrarySource sources = [self selectedSources];
    NSArray<YTMUTrack *> *cached = self.libraryCache[@(sources)];
    [self setStatus:cached ? @"Asking the AI…" : @"Reading your liked songs and history…" busy:YES];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<YTMUTrack *> *library = cached;
        if (!library) {
            library = [YTMUInnerTube fetchLibrary:sources maxTracks:kMaxLibraryTracks error:&error];
            if (!library) { dispatch_async(dispatch_get_main_queue(), ^{ [self showError:error]; }); return; }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.libraryCache[@(sources)] = library;
                [self setStatus:[NSString stringWithFormat:@"Asking the AI to pick from %lu songs…", (unsigned long)library.count] busy:YES];
            });
        }

        YTMUAIPlaylistResult *result = [YTMUAIClient generatePlaylistForRequest:prompt library:library
                                                                   tasteContext:[[YTMUTasteMemory shared] promptContext]
                                                                          error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!result) { [self showError:error]; return; }
            self.result = result;
            self.lastPrompt = prompt;
            [self.deselected removeAllObjects];
            self.toolbar.hidden = result.tracks.count == 0;
            [self setStatus:result.tracks.count
                ? [NSString stringWithFormat:@"%lu songs. Untick any that don't fit, then save.", (unsigned long)result.tracks.count]
                : @"Nothing in your library fit that request."
                       busy:NO];
            [self.tableView reloadData];
        });
    });
}

#pragma mark - Save + learn

- (void)savePlaylist {
    if (self.busy || !self.result) return;
    NSMutableArray *ids = [NSMutableArray array];
    for (YTMUTrack *t in self.result.tracks) if (![self.deselected containsObject:t.videoId]) [ids addObject:t.videoId];
    if (!ids.count) return;

    UIAlertController *name = [UIAlertController alertControllerWithTitle:@"Name your playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [name addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = self.result.name; f.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [name addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [name addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *title = name.textFields.firstObject.text.length ? name.textFields.firstObject.text : self.result.name;
        [self createPlaylistNamed:title videoIds:ids];
    }]];
    [self presentViewController:name animated:YES completion:nil];
}

- (void)createPlaylistNamed:(NSString *)title videoIds:(NSArray *)ids {
    [self setStatus:@"Saving to your library…" busy:YES];
    NSString *description = self.result.playlistDescription;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:description videoIds:ids error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!playlistId) { [self showError:error]; return; }
            [self setStatus:[NSString stringWithFormat:@"Saved \"%@\" to your library.", title] busy:NO];

            NSMutableArray *kept = [NSMutableArray array], *removed = [NSMutableArray array];
            for (YTMUTrack *t in self.result.tracks) {
                NSString *label = t.artist.length ? [NSString stringWithFormat:@"%@ – %@", t.title, t.artist] : t.title;
                [([self.deselected containsObject:t.videoId] ? removed : kept) addObject:label];
            }
            NSString *sessionId = [[YTMUTasteMemory shared] recordSessionWithPrompt:self.lastPrompt
                                                                       playlistName:title kept:kept removed:removed];
            [self askForRatingOfSession:sessionId];
        });
    });
}

- (void)askForRatingOfSession:(NSString *)sessionId {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Saved to your library"
        message:@"How well did it fit? Your answer teaches the AI your taste." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"👍 Spot on" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self learnFromSession:sessionId rating:1 note:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"👎 Not quite…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self askForNoteOfSession:sessionId rating:-1];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Add a note…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self askForNoteOfSession:sessionId rating:0];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Skip" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        [self learnFromSession:sessionId rating:0 note:nil];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)askForNoteOfSession:(NSString *)sessionId rating:(NSInteger)rating {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What should be different?"
        message:@"e.g. \"too slow\", \"no Hindi songs\", \"more like Avicii\"" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:nil];
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self learnFromSession:sessionId rating:rating note:a.textFields.firstObject.text];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// Folds this session's feedback into the taste profile in the background.
- (void)learnFromSession:(NSString *)sessionId rating:(NSInteger)rating note:(NSString *)note {
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];
    [memory setRating:rating note:note forSession:sessionId];
    NSDictionary *s = [memory sessionWithId:sessionId];
    if (!s) return;
    if (rating == 0 && !note.length && ![s[@"removed"] count] && memory.profile.length) return; // nothing new to learn

    NSString *feedback = [NSString stringWithFormat:
        @"Asked for: %@\nKept: %@\nRemoved: %@\nRating: %@\nNote: %@",
        s[@"prompt"], [s[@"kept"] componentsJoinedByString:@"; "],
        [s[@"removed"] count] ? [s[@"removed"] componentsJoinedByString:@"; "] : @"none",
        rating > 0 ? @"liked the playlist" : rating < 0 ? @"disliked the playlist" : @"no rating",
        note.length ? note : @"none"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *profile = [YTMUAIClient updatedProfileFrom:memory.profile feedback:feedback error:nil];
        if (profile.length) [memory setProfile:profile];
    });
}

#pragma mark - Settings

- (void)showSettings {
    NSString *modelTitle = [YTMUAIClient model];
    for (NSDictionary *m in [YTMUAIClient availableModels]) if ([m[@"id"] isEqualToString:modelTitle]) modelTitle = m[@"title"];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"AI Playlist settings"
        message:[NSString stringWithFormat:@"Model: %@", modelTitle] preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Claude API key" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self askForApiKey]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Change model" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self pickModel]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"What the AI has learned" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self showProfile]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Forget my taste" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { [self confirmReset]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)askForApiKey {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Claude API key"
        message:@"Create a key at console.anthropic.com and paste it here. It's stored in this device's Keychain and only sent to Anthropic. Using it is billed to your Anthropic account."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"sk-ant-…";
        f.secureTextEntry = YES;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.text = [YTMUAIClient apiKey];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [YTMUAIClient setApiKey:a.textFields.firstObject.text];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)pickModel {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Model" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *m in [YTMUAIClient availableModels]) {
        BOOL current = [m[@"id"] isEqualToString:[YTMUAIClient model]];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", current ? @"✓ " : @"", m[@"title"]]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [YTMUAIClient setModel:m[@"id"]]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showProfile {
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];
    NSString *text = memory.profile.length ? memory.profile
        : @"Nothing yet. Save a few playlists and rate them, and a summary of your taste will appear here.";
    text = [text stringByAppendingFormat:@"\n\n(%lu playlists remembered)", (unsigned long)memory.sessions.count];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What the AI has learned" message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)confirmReset {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Forget your taste?"
        message:@"The AI will start over without your past ratings. Playlists you saved stay in your library." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Forget" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[YTMUTasteMemory shared] reset];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.result ? 1 : 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.result.tracks.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.result.name;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.result.playlistDescription;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"track"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"track"];
    YTMUTrack *t = self.result.tracks[indexPath.row];
    BOOL on = ![self.deselected containsObject:t.videoId];
    cell.textLabel.text = t.title;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@", t.artist ?: @"",
                                 [t.source isEqualToString:@"history"] ? @"  ·  from history" : @""];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.textLabel.alpha = on ? 1 : 0.4;
    cell.detailTextLabel.alpha = on ? 1 : 0.4;
    cell.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = [UIColor systemRedColor];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    YTMUTrack *t = self.result.tracks[indexPath.row];
    if ([self.deselected containsObject:t.videoId]) [self.deselected removeObject:t.videoId];
    else [self.deselected addObject:t.videoId];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
