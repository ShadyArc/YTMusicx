#import "MXLibraryTab.h"
#import "MXDreamUI.h"
#import "MXListeningTab.h"
#import "MXPrefs.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUSoundModel.h"

static const NSUInteger kRows = 8; // of a list before "Show all"

static NSTimeInterval Now(void) { return [[NSDate date] timeIntervalSince1970]; }

#pragma mark - The shelf

NSString *const MXShelfDidChangeNotification = @"MXShelfDidChangeNotification";

static YTMUShelf *sShelf;
static YTMUAccountPlace *sOf;    // whose it is
static NSTimeInterval sTook = 0; // working it out, the last time
static BOOL sWorking, sAgain;

YTMUShelf *MXShelf(void) { return sOf && sOf == [YTMUAccount shared].place ? sShelf : nil; }

void MXShelfRefresh(void) {
    if (sWorking) { sAgain = YES; return; }
    sWorking = YES;
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTimeInterval began = Now();
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        YTMUListenLog *log = [place personal:[YTMUListenLog class]];
        YTMUFeatureStore *store = [YTMUFeatureStore shared];
        YTMUShelf *shelf = [YTMUShelf shelfOf:[library knownTracks] ?: @[] song:^YTMUSongFeatures *(NSString *vid) { return [store featuresFor:vid]; }
                                        stats:^YTMUListenStats *(NSString *vid) { return [log statsFor:vid]; }
                                       picked:^BOOL(YTMUTrack *t) { return [store isPicked:t]; }
                                    canListen:[YTMUFeatureStore canListen] now:began];
        NSTimeInterval took = Now() - began;
        dispatch_async(dispatch_get_main_queue(), ^{
            sWorking = NO;
            sShelf = shelf;
            sOf = place;
            sTook = took;
            [[NSNotificationCenter defaultCenter] postNotificationName:MXShelfDidChangeNotification object:nil];
            if (sAgain) { sAgain = NO; MXShelfRefresh(); }
        });
    });
}

#pragma mark - A playlist of some of them

void MXMakeList(UIViewController *page, NSArray<YTMUShelfSong *> *songs, NSString *title, YTMUShelfOrder order) {
    NSArray<YTMUTrack *> *tracks = [songs valueForKey:@"track"];
    __weak UIViewController *weakPage = page;
    void (^make)(NSUInteger) = ^(NSUInteger n) {
        [MXStudioViewController make:[YTMUStart these:[tracks subarrayWithRange:NSMakeRange(0, MIN(n, tracks.count))] title:title] from:weakPage];
    };
    NSArray<NSNumber *> *sizes = YTMUListSizes(tracks.count);
    if (!sizes.count) { make(tracks.count); return; }
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"How many songs?" text:[NSString stringWithFormat:@"It takes the first ones of these, %@.", [YTMUShelf orderName:order].lowercaseString]];
    for (NSNumber *n in sizes) {
        NSUInteger size = n.unsignedIntegerValue;
        [sheet add:size == tracks.count ? [@"All " stringByAppendingString:YTMUCounted(size, @"song", @"songs")] : YTMUCounted(size, @"song", @"songs")
              note:nil symbol:nil then:^{ make(size); }];
    }
    [sheet showFrom:page];
}

#pragma mark - The tab

static NSInteger sCorner = -1;       // the one they picked on the map, while the app runs
static YTMUShelfBy sBy;              // the list looked at last
static BOOL sAll[4];                 // which of them are shown in full

@implementation MXLibraryTab {
    __weak MXPage *_page;
    // The card at the top.
    UILabel *_head, *_note, *_problem;
    UIProgressView *_bar;
    UIView *_problemBox;
    MXGlassButton *_go;
    // What's under it, each filled again only when it's different.
    UIStackView *_feel, *_look, *_rows, *_worth, *_heard;
    MXMoodMap *_map;
    UILabel *_corner, *_cornerCount;
    MXGlassButton *_see, *_make;
    NSString *_rowsShown, *_worthShown, *_heardShown;
    NSTimeInterval _asked; // when the shelf was last worked out for the progress
    BOOL _waiting;
}

- (instancetype)initWithPage:(MXPage *)page {
    if ((self = [super init])) {
        _page = page;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(showShelf) name:MXShelfDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

static UIStackView *Box(void) {
    UIStackView *box = [UIStackView new];
    box.axis = UILayoutConstraintAxisVertical;
    return box;
}

static void Empty(UIStackView *box) { for (UIView *v in [box.arrangedSubviews copy]) [v removeFromSuperview]; }

- (void)open:(UIViewController *)page { [_page.navigationController pushViewController:page animated:YES]; }

- (void)fill:(UIStackView *)stack {
    [stack addArrangedSubview:[self card]];
    _problem = MXLabel(nil, 14, UIFontWeightRegular, [UIColor systemOrangeColor]);
    _problemBox = MXInset(_problem, 10, 20, 0);
    [stack addArrangedSubview:_problemBox];
    [self showCard];

    _feel = Box(); _look = Box(); _worth = Box(); _heard = Box();
    _map = nil; _rows = nil;
    _rowsShown = _worthShown = _heardShown = nil;
    for (UIView *box in @[_feel, _look, _worth, _heard]) [stack addArrangedSubview:box];
    [self showShelf];

    BOOL model = [[YTMUSoundModel shared] isAvailable];
    [stack addArrangedSubview:MXInset([UIView new], 0, 0, 12)];
    if (model) {
        MXRow *listen = [[MXRow alloc] initWithSymbol:[UIImage systemImageNamed:@"ear"] ? @"ear" : @"waveform" title:@"Listen to songs"
                                                 note:@"30 seconds of each, about 0.5 MB, on Wi-Fi or mobile data"];
        listen.end = MXSwitch(!MXPrefBool(MXSoundListenOffKey), self, @selector(listenSwitched:));
        [stack addArrangedSubview:listen];
    }
    MXRow *carry = [[MXRow alloc] initWithSymbol:@"arrow.clockwise" title:@"Carry on by itself" note:@"While YouTube Music is open or playing"];
    carry.end = MXSwitch([YTMULibrary autoAnalyze], self, @selector(carryOnSwitched:));
    [stack addArrangedSubview:carry];
    NSString *what = model ? @"A music model on your phone hears each song's style, mood and voice. The 30 seconds are deleted right after. Speed, genre, year and language are looked up."
                           : @"Speed, genre, year and language are looked up for every song you like or play.";
    [stack addArrangedSubview:MXInset(MXLabel(what, 13, UIFontWeightRegular, MXDream.secondaryText), 6, 20, 4)];
}

#pragma mark - How far it is

- (UIView *)card {
    _head = MXLabel(nil, 17, UIFontWeightBold, MXDream.text);
    _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _bar.progressTintColor = [UIColor whiteColor];
    _bar.trackTintColor = [UIColor colorWithWhite:1 alpha:0.16];
    _bar.layer.cornerRadius = 2;
    _bar.clipsToBounds = YES;
    _bar.isAccessibilityElement = NO;
    [_bar.heightAnchor constraintEqualToConstant:4].active = YES;
    UIStackView *words = Box();
    for (UIView *v in @[_head, _note, _bar]) [words addArrangedSubview:v];
    words.spacing = 2;
    [words setCustomSpacing:10 afterView:_note];
    _go = [[MXGlassButton alloc] initWithTitle:nil symbol:@"play.fill" height:44];
    [_go addTarget:self action:@selector(goTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:@[words, _go]];
    card.alignment = UIStackViewAlignmentCenter;
    card.spacing = 14;
    return MXInset(MXCard(card), 14, 0, 0);
}

static BOOL Runs(YTMULibrary *library) { return library.isAnalyzing && !library.isPaused; }

- (void)showCard {
    if (!_head) return;
    YTMULibrary *library = [YTMULibrary shared];
    BOOL listens = [YTMUFeatureStore canListen], runs = Runs(library);
    NSUInteger total = library.totalCount, analyzed = library.analyzedCount, heard = library.heardCount;
    _head.text = YTMULibraryHeadline(total, analyzed, heard, listens, library.isAnalyzing);
    _note.text = YTMULibraryNote(total, analyzed, heard, listens, library.isAnalyzing, library.isPaused, library.secondsLeft);
    [_bar setProgress:(float)YTMULibraryProgress(total, analyzed, heard, listens) animated:_bar.window != nil];
    BOOL done = [library isComplete];
    if (_go.hidden != done) _go.hidden = done;
    NSString *symbol = runs ? @"pause.fill" : @"play.fill";
    if (![_go.symbol isEqualToString:symbol]) _go.symbol = symbol;
    _go.accessibilityLabel = runs ? @"Pause" : total ? @"Carry on" : @"Start";
    NSString *problem = library.isAnalyzing ? nil : library.problem;
    if (problem.length) _problem.text = problem;
    if (_problemBox.hidden != !problem.length) _problemBox.hidden = !problem.length;
}

- (void)goTapped {
    [MXDream tap];
    YTMULibrary *library = [YTMULibrary shared];
    if (Runs(library)) [library pause]; else [library carryOn];
    [self showCard];
}

// The counts at once; the map and the lists every few seconds, less often when working them out takes long.
- (void)progress {
    [self showCard];
    if (_waiting) return;
    _waiting = YES;
    NSTimeInterval wait = MAX(0, _asked + MAX(4, 20 * sTook) - Now());
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MXLibraryTab *me = weakSelf;
        if (!me) return;
        me->_waiting = NO;
        me->_asked = Now();
        MXPage *page = me->_page;
        if (page.viewIfLoaded.window) MXShelfRefresh();
    });
}

- (void)listenSwitched:(UISwitch *)sw {
    MXSetPrefBool(MXSoundListenOffKey, !sw.on);
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
    [self showCard]; // counts listening, or not
    MXShelfRefresh();
}

- (void)carryOnSwitched:(UISwitch *)sw {
    [YTMULibrary setAutoAnalyze:sw.on];
    if (sw.on) [[YTMULibrary shared] resumeIfWanted];
}

#pragma mark - What's in it

- (void)showShelf {
    if (!_feel) return;
    YTMUShelf *shelf = MXShelf();
    [self showFeel:shelf];
    [self showLook:shelf];
    [self showWorth:shelf];
    [self showHeard:shelf];
}

static NSString *Place(NSInteger corner) { return [NSString stringWithFormat:@"c:%ld", (long)corner]; }

// The corner picked, or the fullest.
static YTMUShelfCorner Corner(YTMUShelf *shelf) {
    if (sCorner >= 0) return (YTMUShelfCorner)sCorner;
    NSInteger fullest = 0;
    for (NSInteger c = 1; c < 4; c++) if ([shelf countOf:Place(c)] > [shelf countOf:Place(fullest)]) fullest = c;
    return (YTMUShelfCorner)fullest;
}

- (void)showFeel:(YTMUShelf *)shelf {
    BOOL any = NO;
    for (NSInteger c = 0; c < 4; c++) if ([shelf countOf:Place(c)]) any = YES;
    if (_feel.hidden != !any) _feel.hidden = !any;
    if (!any) return;
    if (!_map) {
        Empty(_feel);
        [_feel addArrangedSubview:MXSectionHead(@"How your music feels", nil, nil)];
        _map = [MXMoodMap new];
        __weak typeof(self) weakSelf = self;
        _map.onPick = ^(YTMUShelfCorner corner) { sCorner = corner; [weakSelf showFeel:MXShelf()]; };
        [_feel addArrangedSubview:MXInset(_map, 2, 16, 0)];
        _corner = MXLabel(nil, 16, UIFontWeightBold, MXDream.text);
        _cornerCount = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        UIStackView *words = Box();
        [words addArrangedSubview:_corner];
        [words addArrangedSubview:_cornerCount];
        _see = [[MXGlassButton alloc] initWithTitle:@"See" symbol:nil height:40];
        _make = [[MXGlassButton alloc] initWithTitle:@"Playlist" symbol:nil height:40];
        _make.selectedLook = YES;
        [_see addTarget:self action:@selector(seeCorner) forControlEvents:UIControlEventTouchUpInside];
        [_make addTarget:self action:@selector(makeOfCorner) forControlEvents:UIControlEventTouchUpInside];
        for (UIView *b in @[_see, _make]) {
            [b setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [b setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        }
        UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:@[words, _see, _make]];
        card.alignment = UIStackViewAlignmentCenter;
        card.spacing = 8;
        [_feel addArrangedSubview:MXInset(MXCard(card), 8, 0, 0)];
    }
    YTMUShelfCorner corner = Corner(shelf);
    NSUInteger count = [shelf countOf:Place(corner)];
    [_map show:shelf.songs picked:corner];
    _corner.text = YTMUCornerName(corner);
    _cornerCount.text = count ? YTMUCounted(count, @"song", @"songs") : @"No songs here";
    _see.hidden = _make.hidden = !count;
    _see.accessibilityLabel = [NSString stringWithFormat:@"See the %@", YTMUCounted(count, @"song", @"songs")];
    _make.accessibilityLabel = @"Make a playlist of them";
}

- (void)seeCorner {
    [MXDream tap];
    [self open:[[MXSongsPage alloc] initWithKeys:@[Place(Corner(MXShelf()))]]];
}

- (void)makeOfCorner {
    [MXDream tap];
    NSArray<NSString *> *keys = @[Place(Corner(MXShelf()))];
    MXPage *page = _page;
    if (page) MXMakeList(page, [MXShelf() songsIn:keys search:nil order:YTMUShelfPlayed], [YTMUShelf titleOf:keys], YTMUShelfPlayed);
}

- (void)showLook:(YTMUShelf *)shelf {
    if (_look.hidden != !shelf.songs.count) _look.hidden = !shelf.songs.count;
    if (!shelf.songs.count) return;
    if (!_rows) {
        Empty(_look);
        __weak typeof(self) weakSelf = self;
        [_look addArrangedSubview:MXSectionHead(@"Look through your songs", @"See all", ^{ [weakSelf open:[[MXSongsPage alloc] initWithKeys:@[]]]; })];
        MXSegments *by = [[MXSegments alloc] initWithItems:@[@"Genre", @"Decade", @"Speed", @"Language"] solid:NO];
        by.selectedIndex = sBy;
        [by addTarget:self action:@selector(byPicked:) forControlEvents:UIControlEventValueChanged];
        [_look addArrangedSubview:MXInset(by, 2, 16, 6)];
        _rows = Box();
        [_look addArrangedSubview:_rows];
    }
    [self showRows:shelf];
}

- (void)byPicked:(MXSegments *)by {
    sBy = (YTMUShelfBy)by.selectedIndex;
    [self showRows:MXShelf()];
}

- (void)showRows:(YTMUShelf *)shelf {
    NSArray<YTMUShelfRow *> *rows = [shelf rowsBy:sBy];
    NSUInteger shown = sAll[sBy] || rows.count <= kRows + 1 ? rows.count : kRows;
    NSString *all = [NSString stringWithFormat:@"%ld %lu %@ %@", (long)sBy, (unsigned long)shown, [[rows valueForKey:@"key"] componentsJoinedByString:@","], [[rows valueForKey:@"count"] componentsJoinedByString:@","]];
    if ([all isEqualToString:_rowsShown]) return;
    _rowsShown = all;
    Empty(_rows);
    if (!rows.count) {
        [_rows addArrangedSubview:MXInset(MXLabel(@"Nothing known yet. It fills in as your songs are looked up.", 14, UIFontWeightRegular, MXDream.secondaryText), 6, 20, 6)];
        return;
    }
    __weak typeof(self) weakSelf = self;
    for (YTMUShelfRow *r in [rows subarrayWithRange:NSMakeRange(0, shown)]) [_rows addArrangedSubview:[self row:r]];
    if (shown == rows.count) return;
    MXTap *more = [MXTap new];
    NSString *text = [NSString stringWithFormat:@"Show all %lu", (unsigned long)rows.count];
    [more hold:MXLabel(text, 15, UIFontWeightSemibold, MXDream.text) top:12 side:20 bottom:12];
    more.accessibilityLabel = text;
    more.onTap = ^{ sAll[sBy] = YES; [weakSelf showRows:MXShelf()]; };
    [_rows addArrangedSubview:more];
}

// "Tamil film", a bar against the fullest, 178.
- (UIView *)row:(YTMUShelfRow *)r {
    NSString *number = [NSNumberFormatter localizedStringFromNumber:@(r.count) numberStyle:NSNumberFormatterDecimalStyle];
    UILabel *name = MXLabel(r.name, 15, UIFontWeightMedium, MXDream.text), *count = MXLabel(number, 15, UIFontWeightRegular, MXDream.secondaryText);
    name.numberOfLines = 2;
    count.numberOfLines = 1;
    count.textAlignment = NSTextAlignmentRight;
    [count setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *track = [UIView new], *bar = [UIView new];
    track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    bar.backgroundColor = MXDream.accent;
    track.layer.cornerRadius = bar.layer.cornerRadius = 4;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [track addSubview:bar];
    UIImageView *arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.right", 12, UIImageSymbolWeightSemibold)];
    arrow.tintColor = MXDream.tertiaryText;
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[name, track, count, arrow]];
    line.alignment = UIStackViewAlignmentCenter;
    line.spacing = 12;
    MXTap *tap = [MXTap new];
    [tap hold:line top:8 side:20 bottom:8];
    [NSLayoutConstraint activateConstraints:@[
        [name.widthAnchor constraintEqualToAnchor:line.widthAnchor multiplier:0.34],
        [count.widthAnchor constraintGreaterThanOrEqualToConstant:36],
        [track.heightAnchor constraintEqualToConstant:8],
        [bar.leadingAnchor constraintEqualToAnchor:track.leadingAnchor],
        [bar.topAnchor constraintEqualToAnchor:track.topAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:track.bottomAnchor],
        [bar.widthAnchor constraintEqualToAnchor:track.widthAnchor multiplier:MAX(0.05, r.share)],
        [tap.heightAnchor constraintGreaterThanOrEqualToConstant:47],
    ]];
    tap.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", r.name, YTMUCounted(r.count, @"song", @"songs")];
    __weak typeof(self) weakSelf = self;
    tap.onTap = ^{ [weakSelf open:[[MXSongsPage alloc] initWithKeys:@[r.key]]]; };
    return tap;
}

- (void)showWorth:(YTMUShelf *)shelf {
    NSUInteger missing = [shelf countOf:@"m:missing"], twice = shelf.doubles.count, never = [shelf countOf:@"m:unplayed"];
    NSString *all = [NSString stringWithFormat:@"%lu %lu %lu", (unsigned long)missing, (unsigned long)twice, (unsigned long)never];
    if ([all isEqualToString:_worthShown]) return;
    _worthShown = all;
    Empty(_worth);
    _worth.hidden = !(missing || twice || never);
    if (_worth.hidden) return;
    [_worth addArrangedSubview:MXSectionHead(@"Worth a look", nil, nil)];
    __weak typeof(self) weakSelf = self;
    void (^line)(NSString *, NSString *, NSString *, void (^)(void)) = ^(NSString *symbol, NSString *title, NSString *note, void (^tap)(void)) {
        MXLibraryTab *me = weakSelf;
        MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
        [row showArrow];
        row.onTap = tap;
        if (me) [me->_worth addArrangedSubview:row];
    };
    if (missing) line(@"questionmark.circle", YTMUWorthLook(@"m:missing", missing), @"Tell it what they are, or leave them",
                      ^{ [weakSelf open:[[MXSongsPage alloc] initWithKeys:@[@"m:missing"]]]; });
    if (twice) line(@"square.on.square", YTMUWorthLook(@"doubles", twice), @"Pick the one you want in playlists",
                    ^{ [weakSelf open:[[MXCopiesPage alloc] initWithSongs:MXShelf().doubles]]; });
    if (never) line([UIImage systemImageNamed:@"clock.arrow.circlepath"] ? @"clock.arrow.circlepath" : @"clock", YTMUWorthLook(@"m:unplayed", never), nil,
                    ^{ [weakSelf open:[[MXSongsPage alloc] initWithKeys:@[@"m:unplayed"]]]; });
}

- (void)showHeard:(YTMUShelf *)shelf {
    NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    BOOL heard = YES;
    for (YTMUSongFeatures *f in [YTMULibrary shared].recentlyAnalyzed) {
        YTMUTrack *t = [shelf songFor:f.videoId].track;
        if (!t) {
            t = [YTMUTrack new];
            t.videoId = f.videoId; t.title = f.title; t.artist = f.artist;
        }
        if (!t.title.length || [songs containsObject:t]) continue;
        if (!f.sound) heard = NO;
        [songs addObject:t];
        [notes addObject:YTMUSongNote(f) ?: t.artist ?: @""];
    }
    NSString *all = [[[songs valueForKey:@"videoId"] arrayByAddingObjectsFromArray:notes] componentsJoinedByString:@"\n"];
    if ([all isEqualToString:_heardShown]) return;
    _heardShown = all;
    Empty(_heard);
    _heard.hidden = !songs.count;
    MXPage *page = _page;
    if (!songs.count || !page) return;
    [_heard addArrangedSubview:MXSectionHead(heard ? @"Just heard" : @"Just looked up", nil, nil)];
    for (NSUInteger i = 0; i < songs.count; i++) [_heard addArrangedSubview:MXSongRow(page, songs, i, notes[i], ^{ MXShelfRefresh(); })];
}

@end
