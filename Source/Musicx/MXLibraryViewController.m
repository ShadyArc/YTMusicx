#import "MXLibraryViewController.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMULibraryInsights.h"

#pragma mark - Small pieces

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
    l.accessibilityTraits = UIAccessibilityTraitHeader;
    return l;
}

static NSString *Number(NSUInteger n) {
    static NSNumberFormatter *f; static dispatch_once_t once;
    dispatch_once(&once, ^{ f = [NSNumberFormatter new]; f.numberStyle = NSNumberFormatterDecimalStyle; });
    return [f stringFromNumber:@(n)];
}

static NSString *Percent(double share) {
    long p = lround(share * 100);
    return p == 0 && share > 0 ? @"<1%" : [NSString stringWithFormat:@"%ld%%", p];
}

static NSString *SongName(YTMUSongFeatures *f) {
    NSString *title = f.title ?: @"";
    return f.artist.length ? [NSString stringWithFormat:@"%@ — %@", title, f.artist] : title;
}

static UIImage *Symbol(NSString *name, CGFloat size) {
    return [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold]];
}

// A slim bar filled with the accent gradient up to `fraction`.
@interface MXLibraryBar : UIView
@property (nonatomic) double fraction;
@end

@implementation MXLibraryBar {
    CAGradientLayer *_fill;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        self.layer.cornerRadius = 3;
        self.clipsToBounds = YES;
        _fill = [CAGradientLayer layer];
        _fill.colors = [MXDream accentCGColors];
        _fill.startPoint = CGPointMake(0, 0.5);
        _fill.endPoint = CGPointMake(1, 0.5);
        _fill.cornerRadius = 3;
        [self.layer addSublayer:_fill];
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 6); }

- (void)setFraction:(double)fraction {
    _fraction = MAX(0, MIN(1, fraction));
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _fill.frame = CGRectMake(0, 0, self.bounds.size.width * _fraction, self.bounds.size.height);
}

@end

// "Hip-Hop/Rap   41%" over a bar.
static UIView *BarRow(NSString *name, NSString *value, double fraction) {
    UILabel *n = Text(name, [MXDream rounded:15 weight:UIFontWeightMedium], MXDream.text);
    n.numberOfLines = 1;
    UILabel *v = Text(value, [MXDream rounded:14 weight:UIFontWeightSemibold], MXDream.secondaryText);
    v.numberOfLines = 1;
    [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[n, v]];
    line.spacing = 8;
    MXLibraryBar *bar = [MXLibraryBar new];
    bar.fraction = fraction;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[line, bar]];
    row.axis = UILayoutConstraintAxisVertical;
    row.spacing = 6;
    row.isAccessibilityElement = YES;
    row.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name, value];
    return row;
}

// Bar rows for a breakdown, each bar relative to the biggest.
static NSArray<UIView *> *BarRows(NSArray<YTMUInsightRow *> *rows) {
    double top = 0;
    for (YTMUInsightRow *r in rows) top = MAX(top, r.share);
    NSMutableArray *views = [NSMutableArray array];
    for (YTMUInsightRow *r in rows) [views addObject:BarRow(r.name, Percent(r.share), top > 0 ? r.share / top : 0)];
    return views;
}

// A line with a small icon.
static UIView *FactRow(NSString *symbol, NSString *text) {
    UIImageView *icon = [[UIImageView alloc] initWithImage:Symbol(symbol, 14)];
    icon.tintColor = MXDream.secondaryText;
    icon.contentMode = UIViewContentModeCenter;
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [icon.widthAnchor constraintEqualToConstant:22].active = YES;
    UILabel *label = Text(text, [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.text);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, label]];
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentFirstBaseline;
    row.isAccessibilityElement = YES;
    row.accessibilityLabel = text;
    return row;
}

// A song the analysis just finished, with what it found.
static UIView *SongRow(YTMUSongFeatures *f) {
    UILabel *title = Text(f.title ?: @"", [MXDream rounded:15 weight:UIFontWeightSemibold], MXDream.text);
    title.numberOfLines = 1;
    UILabel *artist = Text(f.artist ?: @"", [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.secondaryText);
    artist.numberOfLines = 1;
    NSString *facts = [[YTMULibraryInsights factsFor:f] componentsJoinedByString:@" · "];
    UILabel *found = Text(facts, [MXDream rounded:13 weight:UIFontWeightMedium], MXDream.lavender);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[title, artist, found]];
    row.axis = UILayoutConstraintAxisVertical;
    row.spacing = 2;
    [row setCustomSpacing:5 afterView:artist];
    row.isAccessibilityElement = YES;
    row.accessibilityLabel = [NSString stringWithFormat:@"%@. %@", SongName(f), facts];
    return row;
}

#pragma mark - Card

// A glass card: an icon and a small heading, then rows. Hidden while it has none.
@interface MXLibraryCard : MXGlassView
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol;
- (void)setRows:(NSArray<UIView *> *)rows;
@end

@implementation MXLibraryCard {
    UIStackView *_rows;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol {
    if ((self = [super initWithCornerRadius:22])) {
        UIImageView *icon = [[UIImageView alloc] initWithImage:Symbol(symbol, 13) ?: Symbol(@"music.note", 13)];
        icon.tintColor = MXDream.lavender;
        [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[icon, Heading(title)]];
        head.spacing = 8;
        head.alignment = UIStackViewAlignmentCenter;
        _rows = [UIStackView new];
        _rows.axis = UILayoutConstraintAxisVertical;
        _rows.spacing = 12;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[head, _rows]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 14;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:18],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-18],
            [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:18],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-18],
        ]];
        self.hidden = YES;
    }
    return self;
}

- (void)setRows:(NSArray<UIView *> *)rows {
    for (UIView *v in _rows.arrangedSubviews) {
        [_rows removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    for (UIView *v in rows) [_rows addArrangedSubview:v];
    self.hidden = rows.count == 0;
}

@end

#pragma mark - Screen

@interface MXLibraryViewController ()
@property (nonatomic, strong) UILabel *countLabel, *statusLabel, *soundHeader, *footnote;
@property (nonatomic, strong) MXProgressBar *bar;
@property (nonatomic, strong) UIView *fade;
@property (nonatomic, strong) CAGradientLayer *fadeLayer;
@property (nonatomic, strong) MXGradientButton *startButton;
@property (nonatomic, strong) MXLibraryCard *recentCard, *genresCard, *stylesCard, *moodCard, *soundCard, *decadesCard, *tempoCard, *languagesCard, *factsCard;
@property (nonatomic) BOOL refreshQueued, computing, computeAgain;
@property (nonatomic) NSTimeInterval lastInsights;
@end

@implementation MXLibraryViewController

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
    overline.attributedText = [[NSAttributedString alloc] initWithString:@"✦  YOUR LIBRARY" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:13 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.6}];
    MXGradientLabel *title = [MXGradientLabel new];
    title.label.font = [MXDream fixedRounded:36 weight:UIFontWeightHeavy];
    [title setText:@"Your sound"];
    title.accessibilityLabel = @"Your sound";
    title.accessibilityTraits = UIAccessibilityTraitHeader;

    self.countLabel = Text(nil, [MXDream rounded:22 weight:UIFontWeightSemibold], MXDream.text);
    self.bar = [MXProgressBar new];
    self.bar.showsPercent = YES;
    self.bar.steady = YES;
    self.statusLabel = Text(nil, [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    self.startButton = [[MXGradientButton alloc] initWithTitle:@"Analyze my library" symbol:@"waveform" height:52];
    [self.startButton addTarget:self action:@selector(start) forControlEvents:UIControlEventTouchUpInside];

    self.recentCard = [[MXLibraryCard alloc] initWithTitle:@"JUST ANALYZED" symbol:@"waveform"];
    self.soundHeader = Heading(@"YOUR SOUND SO FAR");
    self.soundHeader.hidden = YES;
    self.genresCard = [[MXLibraryCard alloc] initWithTitle:@"GENRES" symbol:@"music.note.list"];
    self.stylesCard = [[MXLibraryCard alloc] initWithTitle:@"STYLES, AS HEARD" symbol:@"tag"];
    self.moodCard = [[MXLibraryCard alloc] initWithTitle:@"MOOD" symbol:@"heart"];
    self.soundCard = [[MXLibraryCard alloc] initWithTitle:@"HOW IT SOUNDS" symbol:@"ear"];
    self.decadesCard = [[MXLibraryCard alloc] initWithTitle:@"DECADES" symbol:@"calendar"];
    self.tempoCard = [[MXLibraryCard alloc] initWithTitle:@"TEMPO" symbol:@"speedometer"];
    self.languagesCard = [[MXLibraryCard alloc] initWithTitle:@"LANGUAGES" symbol:@"globe"];
    self.factsCard = [[MXLibraryCard alloc] initWithTitle:@"GOOD TO KNOW" symbol:@"lightbulb"];
    self.footnote = Text(@"Details come from free song databases (Deezer and LRCLIB). Style and sound come from a music model on your phone that listens to each song's 30-second preview on Wi-Fi. Mood and style are estimates, so a few songs may be off.",
                         [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.footnote.hidden = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[overline, title, self.countLabel, self.bar, self.statusLabel, self.startButton,
                                                                         self.recentCard, self.soundHeader, self.genresCard, self.stylesCard, self.decadesCard,
                                                                         self.moodCard, self.soundCard, self.tempoCard, self.languagesCard, self.factsCard, self.footnote]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:10 afterView:overline];
    [stack setCustomSpacing:18 afterView:title];
    [stack setCustomSpacing:10 afterView:self.countLabel];
    [stack setCustomSpacing:10 afterView:self.bar];
    [stack setCustomSpacing:22 afterView:self.statusLabel];
    [stack setCustomSpacing:26 afterView:self.startButton];
    [stack setCustomSpacing:30 afterView:self.recentCard];
    [stack setCustomSpacing:20 afterView:self.factsCard];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    NSLayoutConstraint *fullWidth = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48];
    fullWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:64],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        fullWidth,
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];

    // Keeps the close button readable over the cards as they scroll under it.
    UIView *fade = [UIView new];
    fade.userInteractionEnabled = NO;
    self.fadeLayer = [CAGradientLayer layer];
    self.fadeLayer.colors = @[(id)[MXDream.night colorWithAlphaComponent:0.8].CGColor, (id)[MXDream.night colorWithAlphaComponent:0].CGColor];
    [fade.layer addSublayer:self.fadeLayer];
    self.fade = fade;
    MXGlassButton *close = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    close.accessibilityLabel = @"Close";
    [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *v in @[fade, close]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [fade.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [fade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [fade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [fade.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:60],
        [close.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [close.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scheduleRefresh)
                                                 name:YTMULibraryProgressNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged)
                                                 name:YTMUAccountDidChangeNotification object:nil];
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

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [[YTMULibrary shared] resumeIfWanted]; // carries on if it was started before
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)start {
    [MXDream tap];
    [[YTMULibrary shared] analyzeInBackground];
    [self refresh];
}

#pragma mark - Showing it

// Progress comes in often while the analysis runs: show it about once a second.
- (void)scheduleRefresh {
    if (self.refreshQueued) return;
    self.refreshQueued = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MXLibraryViewController *s = weakSelf;
        if (!s) return;
        s.refreshQueued = NO;
        [s refresh];
    });
}

- (NSString *)statusText {
    YTMULibrary *library = [YTMULibrary shared];
    YTMULibraryStage stage = library.stage;
    NSString *heard = [NSString stringWithFormat:@"%@ of %@", Number(MIN(library.heardCount, library.totalCount)), Number(library.totalCount)];
    if (library.isAnalyzing) {
        if (!library.totalCount) return @"Getting the list from YouTube Music first.";
        NSString *left = YTMUTimeLeftText(library.secondsLeft);
        NSString *keepOpen = [YTMULibrary autoAnalyze] ? @"It carries on while music plays, even from the home screen. Otherwise it pauses when you leave and carries on when you're back."
                                                       : @"It carries on while music plays, even from the home screen. Otherwise it stops when you leave.";
        if (library.isListening)
            return [NSString stringWithFormat:@"The music model is listening on Wi-Fi · %@ heard, most played first · %@. %@", heard, left ?: @"working out how long it takes", keepOpen];
        if (library.isMeasuring)
            return [NSString stringWithFormat:@"Every song is analyzed. Now measuring how fast each one is, so songs that mix well play next to each other · %@. %@", left ?: @"working out how long it takes", keepOpen];
        return [NSString stringWithFormat:@"Analyzing · %@. %@", left ?: @"working out how long it takes", keepOpen];
    }
    if (library.problem) return library.problem;
    if (stage == YTMULibraryStageDone) {
        NSString *done = @"Every song is analyzed. New songs you like or play get analyzed later, while the app is open.";
        if (![YTMUFeatureStore canListen]) return done;
        NSUInteger total = library.totalCount, listened = MIN(library.listenedCount, total);
        if (listened >= total) return [done stringByAppendingString:@" The music model has heard all of them."];
        return [NSString stringWithFormat:@"%@ The music model has heard %@ of them; the other %@ had no preview it could hear.", done, Number(listened), Number(total - listened)];
    }
    if (stage == YTMULibraryStageListening)
        return [NSString stringWithFormat:@"Every song's details are in. The music model has heard %@ so far. %@", heard,
                [YTMULibrary autoAnalyze] ? @"It carries on by itself on Wi-Fi next time YouTube Music opens, or carry on now." : @"Carry on whenever you like, on Wi-Fi."];
    if (library.totalCount && library.analyzedCount)
        return [YTMULibrary autoAnalyze] ? @"Paused · it carries on by itself next time YouTube Music opens, or carry on now."
                                         : @"Paused · carry on whenever you like.";
    NSString *intro = @"Not analyzed yet. It's needed for good results: Musicx AI then knows the tempo, genre, mood, year and language of every song you like or play, not just its title. It takes a few minutes, longer for a big library, while the app is open.";
    return [YTMUFeatureStore canListen] ? [intro stringByAppendingString:@" On Wi-Fi, a music model on your phone then listens to each song's 30-second preview to hear its style and mood."] : intro;
}

- (void)refresh {
    if (!self.isViewLoaded) return;
    YTMULibrary *library = [YTMULibrary shared];
    YTMULibraryStage stage = library.stage;
    BOOL listeningStage = stage == YTMULibraryStageListening;
    NSUInteger total = library.totalCount;
    // Once the details are in, the bar and count follow the listening.
    BOOL measuring = library.isMeasuring;
    NSUInteger done = MIN(measuring ? library.measuredCount : listeningStage ? library.heardCount : library.analyzedCount, total);
    BOOL running = library.isAnalyzing, complete = stage == YTMULibraryStageDone;

    if (total) self.countLabel.text = [NSString stringWithFormat:measuring ? @"%@ of %@ songs measured" : listeningStage ? @"%@ of %@ songs heard" : @"%@ of %@ songs", Number(done), Number(total)];
    else self.countLabel.text = running ? (library.loadingText ?: @"Reading your liked songs and history…") : @"Your liked songs and history";
    self.bar.hidden = total == 0;
    [self.bar setProgress:total ? (double)done / total : 0];
    self.statusLabel.text = [self statusText];
    self.startButton.hidden = running || complete;
    self.startButton.title = listeningStage ? @"Carry on listening" : done ? @"Carry on analyzing" : @"Analyze my library";

    NSMutableArray *recent = [NSMutableArray array];
    for (YTMUSongFeatures *f in library.recentlyAnalyzed) [recent addObject:SongRow(f)];
    [self.recentCard setRows:recent];

    // The facts take a moment for a big library: worked out off the main thread, every few seconds while it runs.
    if ([NSDate timeIntervalSinceReferenceDate] - self.lastInsights > 2 || !running) [self computeInsights];
}

// Another account signed in: its library, from the start.
- (void)accountChanged {
    [[YTMULibrary shared] refreshCounts];
    self.lastInsights = 0;
    [self refresh];
}

- (void)computeInsights {
    if (self.computing) { self.computeAgain = YES; return; }
    self.computing = YES;
    self.lastInsights = [NSDate timeIntervalSinceReferenceDate];
    __weak typeof(self) weakSelf = self;
    YTMULibrary *library = [YTMULibrary shared];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        YTMULibraryInsights *insights = [library insights];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXLibraryViewController *s = weakSelf;
            if (!s) return;
            s.computing = NO;
            if (library == [YTMULibrary shared]) [s showInsights:insights]; // not another account's
            if (s.computeAgain) { s.computeAgain = NO; [s computeInsights]; }
        });
    });
}

- (void)showInsights:(YTMULibraryInsights *)in {
    BOOL any = in.analyzedCount > 0 || in.listenedCount > 0 || in.unheardCount > 0;
    self.soundHeader.hidden = !any;
    self.footnote.hidden = !any;
    [self.genresCard setRows:BarRows(in.genres)];
    [self.stylesCard setRows:BarRows(in.styles)];
    [self.moodCard setRows:in.analyzedCount ? BarRows(in.moods) : @[]];

    // What the music model heard: how many songs, how they sound, and the voices.
    NSMutableArray *sound = [NSMutableArray array];
    if (in.listenedCount) {
        [sound addObject:FactRow(@"waveform", [NSString stringWithFormat:@"The music model has listened to %@ %@.", Number(in.listenedCount),
                                               in.listenedCount == 1 ? @"song" : @"songs"])];
        [sound addObjectsFromArray:BarRows(in.soundMoods)];
        if (in.electronicShare >= 0)
            [sound addObject:FactRow(@"bolt", [NSString stringWithFormat:@"%@ of them sound electronic.", Percent(in.electronicShare)])];
        if (in.femaleShare >= 0)
            [sound addObject:FactRow(@"music.mic", [NSString stringWithFormat:@"Of the songs with a clear lead voice, %@ are sung by women and %@ by men.",
                                                    Percent(in.femaleShare), Percent(1 - in.femaleShare)])];
    }
    // Songs it can't hear: matched on their details only.
    if (in.unheardCount)
        [sound addObject:FactRow(@"speaker.slash",
                                 [NSString stringWithFormat:@"It can't hear %@ %@: Deezer has no preview of %@. %@ matched on %@ details only.",
                                  Number(in.unheardCount), in.unheardCount == 1 ? @"song" : @"songs", in.unheardCount == 1 ? @"it" : @"them",
                                  in.unheardCount == 1 ? @"It's" : @"They're", in.unheardCount == 1 ? @"its" : @"their"])];
    [self.soundCard setRows:sound];
    [self.decadesCard setRows:BarRows(in.decades)];
    [self.languagesCard setRows:BarRows(in.languages)];

    NSMutableArray *tempo = [NSMutableArray array];
    if (in.averageBPM > 0) {
        [tempo addObject:FactRow(@"speedometer", [NSString stringWithFormat:@"Average tempo: %ld BPM", lround(in.averageBPM)])];
        if (in.fastest) [tempo addObject:FactRow(@"hare", [NSString stringWithFormat:@"Fastest: %@ · %ld BPM", SongName(in.fastest), lround(in.fastest.tempo)])];
        if (in.slowest && in.slowest != in.fastest)
            [tempo addObject:FactRow(@"tortoise", [NSString stringWithFormat:@"Slowest: %@ · %ld BPM", SongName(in.slowest), lround(in.slowest.tempo)])];
    }
    [self.tempoCard setRows:tempo];

    NSMutableArray *facts = [NSMutableArray array];
    if (in.artistCount) {
        NSMutableArray *top = [NSMutableArray array];
        for (YTMUInsightRow *r in in.artists) [top addObject:[NSString stringWithFormat:@"%@ (%@)", r.name, Number(r.count)]];
        [facts addObject:FactRow(@"person.2", [NSString stringWithFormat:@"%@ %@. Most songs by %@.", Number(in.artistCount),
                                               in.artistCount == 1 ? @"artist" : @"artists", [top componentsJoinedByString:@", "]])];
    }
    if (in.explicitShare >= 0)
        [facts addObject:FactRow(@"e.square", [NSString stringWithFormat:@"%@ of your songs are explicit.", Percent(in.explicitShare)])];
    if (in.instrumentalCount)
        [facts addObject:FactRow(@"music.note", [NSString stringWithFormat:@"%@ %@ no vocals.", Number(in.instrumentalCount),
                                                 in.instrumentalCount == 1 ? @"song has" : @"songs have"])];
    if (in.oldest)
        [facts addObject:FactRow(@"clock", [NSString stringWithFormat:@"Oldest: %@ (%ld)", SongName(in.oldest), (long)[YTMULibraryInsights yearOf:in.oldest]])];
    if (in.newest && in.newest != in.oldest)
        [facts addObject:FactRow(@"star", [NSString stringWithFormat:@"Newest: %@ (%ld)", SongName(in.newest), (long)[YTMULibraryInsights yearOf:in.newest]])];
    [self.factsCard setRows:facts];
}

@end
