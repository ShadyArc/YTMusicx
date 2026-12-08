#import "YTMUAIPlaylistViewController.h"
#import "YTMUAIClient.h"
#import "YTMUListenLog.h"
#import "YTMUInnerTube.h"
#import "YTMUTasteMemory.h"
#import "YTMUPlaylistEngine.h"
#import "YTMUVibeInterpreter.h"

static const NSUInteger kMaxLibraryTracks = 2500;

@interface YTMUAIPlaylistViewController () <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextView *promptView;
@property (nonatomic, strong) UILabel *placeholderLabel;
@property (nonatomic, strong) UISegmentedControl *sourceControl;
@property (nonatomic, strong) UIButton *generateButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) UIView *resultHeader;
@property (nonatomic, strong) UITextField *refineField;

@property (nonatomic, strong) NSArray<YTMUTrack *> *library;
@property (nonatomic, strong) YTMUPlaylistEngine *engine;
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *items;
@property (nonatomic, strong) NSMutableArray<YTMUPlaylistItem *> *removedItems; // for learning
@property (nonatomic, copy) NSString *playlistTitle, *playlistDescription, *understoodBy, *lastChange;
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic, assign) BOOL busy;
@property (atomic, assign) BOOL closed;
@property (atomic, assign) BOOL backgroundAnalysisRunning;
@end

@implementation YTMUAIPlaylistViewController

- (NSString *)title { return @"AI Playlist"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.removedItems = [NSMutableArray array];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"]
        style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"gearshape"]
        style:UIBarButtonItemStylePlain target:self action:@selector(showSettings)];

    self.toolbar = [UIToolbar new];
    self.toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    self.toolbar.hidden = YES;
    self.toolbar.items = @[
        [[UIBarButtonItem alloc] initWithTitle:@"Start over" style:UIBarButtonItemStylePlain target:self action:@selector(startOver)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
        [[UIBarButtonItem alloc] initWithTitle:@"Save to Library" style:UIBarButtonItemStyleDone target:self action:@selector(savePlaylist)]];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.tableHeaderView = [self buildHeader];
    self.tableView.sectionHeaderHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedSectionHeaderHeight = 260;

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

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(header.frame.size.height - size.height) > 0.5 || fabs(header.frame.size.width - width) > 0.5) {
        header.frame = CGRectMake(0, 0, width, size.height);
        self.tableView.tableHeaderView = header;
    }
}

- (UIView *)buildHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 260)];

    UILabel *intro = [UILabel new];
    intro.text = @"Describe a vibe. Songs come only from your liked songs and history, plus a few new finds like them, and it learns from what you keep.";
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
    self.placeholderLabel.text = @"e.g. chill indie for studying, female vocals, nothing too sad";
    self.placeholderLabel.numberOfLines = 0;
    self.placeholderLabel.font = self.promptView.font;
    self.placeholderLabel.textColor = [UIColor placeholderTextColor];
    self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptView addSubview:self.placeholderLabel];

    self.sourceControl = [[UISegmentedControl alloc] initWithItems:@[@"Liked + History", @"Liked", @"History"]];
    self.sourceControl.selectedSegmentIndex = 0;

    self.generateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.generateButton setTitle:@" Create playlist" forState:UIControlStateNormal];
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
        [self.promptView.heightAnchor constraintEqualToConstant:90],
        [self.generateButton.heightAnchor constraintEqualToConstant:48],
        [self.placeholderLabel.topAnchor constraintEqualToAnchor:self.promptView.topAnchor constant:10],
        [self.placeholderLabel.leadingAnchor constraintEqualToAnchor:self.promptView.leadingAnchor constant:13],
        [self.placeholderLabel.widthAnchor constraintEqualToAnchor:self.promptView.widthAnchor constant:-26],
    ]];
    return header;
}

// Cover, name, how the request was understood, and the refine box.
- (UIView *)buildResultHeader {
    UIView *v = [UIView new];

    UIImageView *cover = [[UIImageView alloc] initWithImage:self.cover];
    cover.layer.cornerRadius = 10;
    cover.clipsToBounds = YES;
    cover.userInteractionEnabled = YES;
    [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(shareCover)]];

    UILabel *title = [UILabel new];
    title.text = self.playlistTitle;
    title.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    title.numberOfLines = 2;
    title.textColor = [UIColor labelColor];
    title.userInteractionEnabled = YES;
    [title addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rename)]];

    UILabel *desc = [UILabel new];
    desc.text = self.playlistDescription;
    desc.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    desc.textColor = [UIColor secondaryLabelColor];
    desc.numberOfLines = 0;

    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[title, desc]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 4;
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[cover, texts]];
    top.spacing = 12;
    top.alignment = UIStackViewAlignmentCenter;

    UILabel *understood = [UILabel new];
    NSString *summary = [self.engine.query summary];
    understood.text = [NSString stringWithFormat:@"Understood %@: %@%@", self.understoodBy ?: @"on your phone",
                       summary.length ? summary : @"general vibe", self.lastChange.length ? [NSString stringWithFormat:@"\nLast change: %@", self.lastChange] : @""];
    understood.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    understood.textColor = [UIColor secondaryLabelColor];
    understood.numberOfLines = 0;

    self.refineField = [UITextField new];
    self.refineField.placeholder = @"Refine: more upbeat, less rap, swap the 3rd song…";
    self.refineField.borderStyle = UITextBorderStyleRoundedRect;
    self.refineField.returnKeyType = UIReturnKeyDone;
    self.refineField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.refineField.delegate = self;

    UIStackView *chips = [UIStackView new];
    chips.spacing = 6;
    chips.distribution = UIStackViewDistributionFillEqually;
    for (NSString *chip in @[@"More upbeat", @"Calmer", @"Happier", @"More new finds"]) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:chip forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.backgroundColor = [UIColor tertiarySystemFillColor];
        b.layer.cornerRadius = 14;
        b.tintColor = [UIColor labelColor];
        [b addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [chips addArrangedSubview:b];
    }

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[top, understood, self.refineField, chips]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:v.topAnchor constant:8],
        [stack.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:v.bottomAnchor constant:-8],
        [cover.widthAnchor constraintEqualToConstant:110],
        [cover.heightAnchor constraintEqualToConstant:110],
        [chips.heightAnchor constraintEqualToConstant:30],
    ]];
    return v;
}

#pragma mark - Input

- (void)textViewDidChange:(UITextView *)textView {
    self.placeholderLabel.hidden = textView.text.length > 0;
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if ([text isEqualToString:@"\n"]) { [self generate]; return NO; }
    return YES;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    NSString *text = [textField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [textField resignFirstResponder];
    if (text.length) [self refineWith:text];
    return YES;
}

- (void)chipTapped:(UIButton *)sender {
    [self refineWith:sender.currentTitle];
}

#pragma mark - State

- (void)setStatus:(NSString *)text busy:(BOOL)busy {
    self.busy = busy;
    self.statusLabel.text = text;
    busy ? [self.spinner startAnimating] : [self.spinner stopAnimating];
    self.generateButton.enabled = !busy;
    self.generateButton.alpha = busy ? 0.5 : 1;
    self.refineField.enabled = !busy;
    for (UIBarButtonItem *item in self.toolbar.items) item.enabled = !busy;
    [self.view setNeedsLayout];
}

- (void (^)(NSString *))statusBlock {
    __weak typeof(self) weakSelf = self;
    return ^(NSString *text) { dispatch_async(dispatch_get_main_queue(), ^{ weakSelf.statusLabel.text = text; }); };
}

- (NSUInteger)selectedSources {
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

- (void)showResults {
    self.playlistTitle = self.playlistTitle ?: @"AI Playlist";
    self.toolbar.hidden = self.items.count == 0;
    [self.tableView reloadData];
}

#pragma mark - Create

- (void)generate {
    if (self.busy) return;
    NSString *prompt = [self.promptView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!prompt.length) { [self.promptView becomeFirstResponder]; return; }
    [self.view endEditing:YES];
    NSUInteger sources = [self selectedSources];
    [self setStatus:self.library ? @"Reading your request…" : @"Reading your liked songs and history…" busy:YES];
    void (^status)(NSString *) = [self statusBlock];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        if (!self.library) {
            NSArray *library = [YTMUInnerTube fetchLibrary:YTMULibrarySourceLiked | YTMULibrarySourceHistory maxTracks:kMaxLibraryTracks error:&error];
            if (!library) { dispatch_async(dispatch_get_main_queue(), ^{ [self showError:error]; }); return; }
            self.library = library;
        }
        status(@"Reading your request…");
        BOOL usedAI = NO;
        YTMUVibeQuery *query = [YTMUVibeInterpreter interpret:prompt sources:sources tasteProfile:[YTMUTasteMemory shared].profile usedAI:&usedAI];

        YTMUPlaylistEngine *engine = [[YTMUPlaylistEngine alloc] initWithLibrary:self.library];
        NSArray *items = [engine buildFor:query status:status];
        status(@"Naming it…");
        NSDictionary *name = [engine nameFor:items];
        UIImage *cover = [YTMUPlaylistEngine coverWithTitle:name[@"title"] query:engine.query];

        dispatch_async(dispatch_get_main_queue(), ^{
            self.engine = engine;
            self.items = items;
            [self.removedItems removeAllObjects];
            self.playlistTitle = name[@"title"];
            self.playlistDescription = name[@"description"];
            self.cover = cover;
            self.understoodBy = usedAI ? [@"by " stringByAppendingString:[YTMUAIClient providerName]] : @"on your phone";
            self.lastChange = nil;
            [self setStatus:items.count ? @"Swipe a song to swap or remove it, or type a change above the list." : @"Nothing in your library fit that. Try a broader request." busy:NO];
            [self showResults];
            [self analyzeLibraryInBackground];
        });
    });
}

#pragma mark - Refine

- (void)refineWith:(NSString *)text {
    if (self.busy || !self.engine) return;
    [self setStatus:@"Updating…" busy:YES];
    void (^status)(NSString *) = [self statusBlock];
    NSArray *current = self.items;
    NSMutableArray *titles = [NSMutableArray array];
    for (YTMUPlaylistItem *it in current) [titles addObject:[it label]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL usedAI = NO;
        YTMURefinement *r = [YTMUVibeInterpreter refine:self.engine.query with:text currentTitles:titles usedAI:&usedAI];
        NSString *summary = nil;
        NSArray *updated = [self.engine apply:r to:current summary:&summary status:status];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self noteRemovedFrom:current keeping:updated];
            self.items = updated;
            self.lastChange = summary;
            self.refineField.text = nil;
            [self setStatus:summary busy:NO];
            [self showResults];
        });
    });
}

// Songs that dropped out because of a user action count as "removed" for learning.
- (void)noteRemovedFrom:(NSArray<YTMUPlaylistItem *> *)before keeping:(NSArray<YTMUPlaylistItem *> *)after {
    NSMutableSet *ids = [NSMutableSet set];
    for (YTMUPlaylistItem *it in after) [ids addObject:it.track.videoId];
    for (YTMUPlaylistItem *it in before) if (![ids containsObject:it.track.videoId]) [self.removedItems addObject:it];
}

#pragma mark - Background analysis

// Looks up the rest of the library slowly while this screen is open, so the
// next playlists use real metadata for every song.
- (void)analyzeLibraryInBackground {
    if (self.backgroundAnalysisRunning || !self.library.count) return;
    self.backgroundAnalysisRunning = YES;
    NSArray *library = self.library;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[YTMUFeatureStore shared] enrich:library gender:NO progress:^(NSUInteger done, NSUInteger total) {
            if (done % 25 == 0 || done == total) dispatch_async(dispatch_get_main_queue(), ^{
                YTMUAIPlaylistViewController *s = weakSelf;
                if (s && !s.busy) s.statusLabel.text = [NSString stringWithFormat:@"Getting to know your library in the background: %lu/%lu songs", (unsigned long)done, (unsigned long)total];
            });
        } shouldStop:^BOOL { return weakSelf == nil || weakSelf.closed; }];
        dispatch_async(dispatch_get_main_queue(), ^{ weakSelf.backgroundAnalysisRunning = NO; });
    });
}

#pragma mark - Save + learn

- (void)rename {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Rename playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = self.playlistTitle; f.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *t = a.textFields.firstObject.text;
        if (!t.length) return;
        self.playlistTitle = t;
        self.cover = [YTMUPlaylistEngine coverWithTitle:t query:self.engine.query];
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)shareCover {
    if (!self.cover) return;
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[self.cover] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.view;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)startOver {
    self.items = nil;
    self.engine = nil;
    self.toolbar.hidden = YES;
    [self setStatus:nil busy:NO];
    [self.tableView reloadData];
    [self.promptView becomeFirstResponder];
}

- (void)savePlaylist {
    if (self.busy || !self.items.count) return;
    NSMutableArray *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.items) [ids addObject:it.track.videoId];
    NSString *title = self.playlistTitle, *description = self.playlistDescription;
    [self setStatus:@"Saving to your library…" busy:YES];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:description videoIds:ids error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!playlistId) { [self showError:error]; return; }
            [self setStatus:[NSString stringWithFormat:@"Saved \"%@\" to your library. Tap the cover to save the artwork.", title] busy:NO];
            NSMutableArray *kept = [NSMutableArray array], *removed = [NSMutableArray array];
            for (YTMUPlaylistItem *it in self.items) [kept addObject:[it label]];
            for (YTMUPlaylistItem *it in self.removedItems) [removed addObject:[it label]];
            NSString *sessionId = [[YTMUTasteMemory shared] recordSessionWithPrompt:self.engine.query.prompt playlistName:title kept:kept removed:removed];
            [self askForRatingOfSession:sessionId];
        });
    });
}

- (void)askForRatingOfSession:(NSString *)sessionId {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Saved to your library"
        message:@"How well did it fit? Your answer shapes the next playlists." preferredStyle:UIAlertControllerStyleAlert];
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
        message:@"e.g. \"too slow\", \"no Hindi songs\", \"never Drake\"" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:nil];
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self learnFromSession:sessionId rating:rating note:a.textFields.firstObject.text];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)learnFromSession:(NSString *)sessionId rating:(NSInteger)rating note:(NSString *)note {
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];
    [memory setRating:rating note:note forSession:sessionId];

    NSMutableArray *kept = [NSMutableArray array], *removed = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.items) [kept addObject:it.features];
    for (YTMUPlaylistItem *it in self.removedItems) [removed addObject:it.features];
    [memory learnFromKept:kept removed:removed rating:rating];

    // "no Hindi songs", "never Drake" become rules for every later playlist.
    if (note.length) [memory addStandingRulesFrom:[YTMUVibeInterpreter localInterpret:note sources:3]];

    // With an AI key, also keep a written summary of the user's taste.
    NSDictionary *s = [memory sessionWithId:sessionId];
    if ([YTMUAIClient isConfigured] && s) {
        NSString *feedback = [NSString stringWithFormat:@"Asked for: %@\nKept: %@\nRemoved: %@\nRating: %@\nNote: %@",
            s[@"prompt"], [s[@"kept"] componentsJoinedByString:@"; "],
            [s[@"removed"] count] ? [s[@"removed"] componentsJoinedByString:@"; "] : @"none",
            rating > 0 ? @"liked the playlist" : rating < 0 ? @"disliked the playlist" : @"no rating", note.length ? note : @"none"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *profile = [YTMUAIClient updatedProfileFrom:memory.profile feedback:feedback error:nil];
            if (profile.length) [memory setProfile:profile];
        });
    }
    [self.removedItems removeAllObjects];
}

#pragma mark - Settings

- (void)showSettings {
    NSString *provider = [YTMUAIClient provider];
    BOOL claude = [provider isEqualToString:YTMUAIProviderClaude] && [YTMUAIClient isConfigured];
    NSString *message = [YTMUAIClient isConfigured]
        ? [NSString stringWithFormat:@"Using %@ to understand requests and describe songs. Songs are always picked from your library and YouTube Music, never made up.", [YTMUAIClient providerName]]
        : @"Running fully on your phone. A free Gemini key makes it understand looser requests and know songs better.";
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"AI Playlist" message:message preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"What it has learned" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self showProfile]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Analyze my whole library now" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self analyzeNow]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"AI: which one to use" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self pickProvider]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:[YTMUAIClient geminiKey].length ? @"Gemini API key" : @"Add a free Gemini API key" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self askForKey:YTMUAIProviderGemini]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:[YTMUAIClient claudeKey].length ? @"Claude API key" : @"Add a Claude API key (paid)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self askForKey:YTMUAIProviderClaude]; }]];
    if (claude) [sheet addAction:[UIAlertAction actionWithTitle:@"Claude model" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self pickModel]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Forget…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { [self confirmReset]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickProvider {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Which AI?"
        message:@"The AI only reads your request and describes songs. Picking songs and ordering them always happens on your phone."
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
            else [YTMUAIClient setProvider:pid];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)analyzeNow {
    if (self.library) { [self analyzeLibraryInBackground]; return; }
    [self setStatus:@"Reading your liked songs and history…" busy:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray *library = [YTMUInnerTube fetchLibrary:YTMULibrarySourceLiked | YTMULibrarySourceHistory maxTracks:kMaxLibraryTracks error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!library) { [self showError:error]; return; }
            self.library = library;
            [self setStatus:@"Starting…" busy:NO];
            [self analyzeLibraryInBackground];
        });
    });
}

- (void)askForKey:(NSString *)provider {
    BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini];
    NSString *title = gemini ? @"Gemini API key (free)" : @"Claude API key (optional)";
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
    [a addAction:[UIAlertAction actionWithTitle:@"Remove key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        if (gemini) [YTMUAIClient setGeminiKey:nil]; else [YTMUAIClient setClaudeKey:nil];
        if ([[YTMUAIClient provider] isEqualToString:provider]) [YTMUAIClient setProvider:YTMUAIProviderDevice];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *key = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (gemini) [YTMUAIClient setGeminiKey:key]; else [YTMUAIClient setClaudeKey:key];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)pickModel {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Claude model" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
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
    NSMutableArray *parts = [NSMutableArray array];
    NSString *aff = [memory topAffinitiesSummary], *rules = [memory standingRulesSummary];
    if (aff.length) [parts addObject:aff];
    if (rules.length) [parts addObject:[@"Always: " stringByAppendingString:rules]];
    if (memory.profile.length) [parts addObject:memory.profile];
    NSString *library = self.library ? [NSString stringWithFormat:@"\n%lu of %lu library songs analyzed.",
        (unsigned long)[[YTMUFeatureStore shared] enrichedCountFor:self.library], (unsigned long)self.library.count] : @"";
    NSString *text = parts.count ? [parts componentsJoinedByString:@"\n\n"] : @"Nothing yet. Save and rate a few playlists, and swipe away songs that don't fit.";
    text = [text stringByAppendingFormat:@"\n\n%lu playlists remembered.%@", (unsigned long)memory.sessions.count, library];
    NSDictionary *t = [[YTMUListenLog shared] totals];
    NSInteger heard = [t[@"full"] integerValue] + [t[@"partial"] integerValue];
    NSInteger ignored = [t[@"skip"] integerValue] + [t[@"sampled"] integerValue] + [t[@"unattended"] integerValue];
    if (heard + ignored > 0)
        text = [text stringByAppendingFormat:@"\n\nListening: %ld real listens counted. Not counted as liking: %@ skips, %@ quick previews, %@ played while you were away or asleep.",
                (long)heard, t[@"skip"], t[@"sampled"], t[@"unattended"]];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What it has learned" message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)confirmReset {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Forget what?"
        message:@"Playlists you saved stay in your library." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Learned taste (likes, dislikes, rules)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[YTMUTasteMemory shared] reset];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Listening log (skips, full listens)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[YTMUListenLog shared] reset];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Both" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[YTMUTasteMemory shared] reset];
        [[YTMUListenLog shared] reset];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)close {
    self.closed = YES;
    [[YTMUFeatureStore shared] save];
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.engine ? 1 : 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    self.resultHeader = [self buildResultHeader];
    return self.resultHeader;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"track"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"track"];
    YTMUPlaylistItem *it = self.items[indexPath.row];
    YTMUSongFeatures *f = it.features;
    cell.textLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)indexPath.row + 1, it.track.title];
    NSMutableArray *meta = [NSMutableArray array];
    if (f.artist.length) [meta addObject:f.artist];
    if (f.bpm > 0) [meta addObject:[NSString stringWithFormat:@"%d BPM", (int)f.bpm]];
    if (f.year > 0) [meta addObject:[NSString stringWithFormat:@"%ld", (long)f.year]];
    if (it.discovery) [meta addObject:@"✦ new find"];
    else if ([it.track.source isEqualToString:@"liked"]) [meta addObject:@"♥"];
    cell.detailTextLabel.text = [meta componentsJoinedByString:@" · "];
    cell.detailTextLabel.textColor = it.discovery ? [UIColor systemRedColor] : [UIColor secondaryLabelColor];

    // A small energy bar: how the playlist flows.
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 10 + 26 * f.energy)];
    bar.backgroundColor = [UIColor colorWithHue:0.6 - 0.6 * f.energy saturation:0.7 brightness:0.9 alpha:1];
    bar.layer.cornerRadius = 3;
    cell.accessoryView = bar;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        NSMutableArray *m = [self.items mutableCopy];
        [self.removedItems addObject:m[indexPath.row]];
        [m removeObjectAtIndex:indexPath.row];
        self.items = m;
        [tableView reloadData];
        done(YES);
    }];
    UIContextualAction *swap = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Swap"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        NSArray *before = self.items;
        self.items = [self.engine swapItemAt:indexPath.row in:self.items];
        [self noteRemovedFrom:before keeping:self.items];
        [tableView reloadData];
        done(YES);
    }];
    swap.backgroundColor = [UIColor systemIndigoColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove, swap]];
}

@end
