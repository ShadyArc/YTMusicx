#import "MXListeningTab.h"
#import "MXLibraryTab.h"
#import "MXDreamUI.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUArtistNames.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUListening.h"
#import "../AIPlaylist/YTMUTaste.h"

static const NSUInteger kPeriods = 3, kArtists = 12, kSongs = 5, kListed = 30;

static UIColor *Hex(NSUInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

static NSTimeInterval Now(void) { return [[NSDate date] timeIntervalSince1970]; }

#pragma mark - What there is to show

@interface MXPeriodFacts : NSObject
@property (nonatomic, copy) NSString *time, *note;
@property (nonatomic, copy) NSArray<YTMUListenBar *> *bars;
@property (nonatomic, copy) NSArray<NSString *> *sentences; // one for each bar
@property (nonatomic) NSUInteger picked;                    // the bar looked at
@property (nonatomic, copy) NSArray<MXPick *> *artists;     // with a song of theirs, for when there's no picture
@property (nonatomic, copy) NSArray<YTMUTrack *> *songs;
@end
@implementation MXPeriodFacts
@end

@interface MXListeningFacts : NSObject
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (nonatomic, copy) NSArray<MXPeriodFacts *> *periods;
@property (nonatomic, copy) NSArray<YTMUStart *> *starts;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *totals;
@property (nonatomic, copy) NSSet<NSString *> *known; // the artists they listen to, lowercased
@property (nonatomic) BOOL any;
- (NSString *)shown; // everything of it the page shows
@end
@implementation MXListeningFacts

- (NSString *)shown {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    void (^add)(id, NSString *) = ^(NSArray *of, NSString *key) { [all addObject:[[of valueForKey:key] componentsJoinedByString:@"\n"] ?: @""]; };
    for (MXPeriodFacts *p in self.periods) {
        [all addObject:[NSString stringWithFormat:@"%@\n%@\n%lu", p.time, p.note, (unsigned long)p.picked]];
        add(p.bars, @"seconds"); add(p.sentences, @"self");
        add(p.artists, @"title"); add(p.artists, @"note");
        add(p.songs, @"videoId"); add(p.songs, @"playCount");
    }
    add(self.starts, @"name"); add(self.starts, @"note");
    NSArray *kinds = [self.totals.allKeys sortedArrayUsingSelector:@selector(compare:)];
    add(kinds, @"self"); add([self.totals objectsForKeys:kinds notFoundMarker:@0], @"self");
    return [all componentsJoinedByString:@"\n\n"];
}

+ (instancetype)of:(YTMUListenLog *)log {
    MXListeningFacts *f = [self new];
    YTMUListening *l = [log listening];
    f.totals = [log totals];
    NSArray<YTMUTrack *> *all = [l songsSince:0 by:nil limit:NSUIntegerMax];
    NSMutableDictionary<NSString *, NSString *> *covers = [NSMutableDictionary dictionary];
    NSMutableArray *periods = [NSMutableArray array];
    for (NSUInteger p = 0; p < kPeriods; p++) {
        MXPeriodFacts *of = [MXPeriodFacts new];
        NSTimeInterval from = p == YTMUPeriodAll ? 0 : [l startOf:(YTMUPeriod)p];
        of.time = [YTMUListening timeOf:[l secondsIn:(YTMUPeriod)p]];
        of.note = [l noteFor:(YTMUPeriod)p];
        of.bars = [l barsFor:(YTMUPeriod)p];
        NSMutableArray *sentences = [NSMutableArray array], *artists = [NSMutableArray array];
        for (YTMUListenBar *bar in of.bars) [sentences addObject:[l sentenceFor:bar] ?: @""];
        of.sentences = sentences;
        of.picked = [YTMUListening startingBar:of.bars];
        for (NSArray *a in [l artistsSince:from limit:kArtists]) {
            NSString *cover = covers[a[0]] ?: [YTMUArtistNames songs:all by:a[0]].firstObject.videoId;
            if (cover) covers[a[0]] = cover;
            [artists addObject:[MXPick artist:a[0] note:YTMUCounted([a[1] unsignedIntegerValue], @"listen", @"listens") song:cover]];
        }
        of.artists = artists;
        of.songs = [l songsSince:from by:nil limit:kListed];
        [periods addObject:of];
    }
    f.periods = periods;
    f.any = l.first > 0;
    NSMutableSet *known = [NSMutableSet set];
    for (NSArray *a in [l artistsSince:0 limit:NSUIntegerMax]) [known addObject:[a[0] lowercaseString]];
    f.known = known;
    return f;
}

@end

static MXListeningFacts *sFacts; // the last worked out, so the page opens with them. Main thread.
static YTMUPeriod sPeriod;       // the one looked at last

static MXListeningFacts *Facts(void) { return sFacts.place && sFacts.place == [YTMUAccount shared].place ? sFacts : nil; }

static YTMUListenLog *Log(YTMUAccountPlace *place) { return [place personal:[YTMUListenLog class]]; }
static YTMULibrary *Library(YTMUAccountPlace *place) { return [place personal:[YTMULibrary class]]; }

// Reads what's there, without going online for it when it was never read. Off the main thread.
static NSArray<YTMUTrack *> *Tracks(YTMUAccountPlace *place) {
    YTMULibrary *library = Library(place);
    return [library hasSavedCopy] ? [library load:nil] : nil;
}

#pragma mark - A song in a list

MXRow *MXSongRow(UIViewController *page, NSArray<YTMUTrack *> *songs, NSUInteger index, NSString *note, void (^changed)(void)) {
    YTMUTrack *song = songs[index];
    MXPicture *cover = [[MXPicture alloc] initWithSide:48 round:NO];
    [cover showSong:song.videoId];
    MXRow *row = [[MXRow alloc] initWithPicture:cover title:song.title note:note];
    __weak UIViewController *weakPage = page;
    row.onTap = ^{ [MXStudioViewController play:songs at:index from:weakPage]; };
    row.end = MXDots(song.title, ^{ MXSongMore(weakPage, songs, index, changed); });
    return row;
}

void MXSongMore(UIViewController *page, NSArray<YTMUTrack *> *songs, NSUInteger index, void (^changed)(void)) {
    if (!page || index >= songs.count) return;
    YTMUTrack *song = songs[index];
    __weak UIViewController *weakPage = page;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:song.title text:song.artist];
    [sheet add:@"Play" note:nil symbol:@"play" then:^{ [MXStudioViewController play:songs at:index from:weakPage]; }];
    [sheet add:@"Make a playlist like it" note:nil symbol:@"music.note.list" then:^{ [MXStudioViewController make:[YTMUStart likeSong:song] from:weakPage]; }];
    NSString *artist = song.artist.length ? [YTMUListening artistOf:song.artist among:Facts().known ?: [NSSet set]] : nil;
    if (artist && ![weakPage isKindOfClass:[MXArtistPage class]])
        [sheet add:[@"More of " stringByAppendingString:artist] note:nil symbol:@"person" then:^{
            [weakPage.navigationController pushViewController:[[MXArtistPage alloc] initWithArtist:artist] animated:YES];
        }];
    [sheet add:@"What Musicx knows" note:@"Speed, kind, language, feel. Correct what's wrong" symbol:@"info.circle" then:^{
        [weakPage.navigationController pushViewController:[[MXSongPage alloc] initWithSong:song] animated:YES];
    }];
    YTMUTaste *taste = [YTMUTaste shared];
    YTMUNever *never = [taste neverFor:song];
    [sheet add:never ? @"Allow it in playlists again" : @"Never in a playlist" note:nil symbol:never ? @"checkmark.circle" : @"nosign" then:^{
        if (never) [taste allow:never]; else [taste neverPlaySong:song];
        [MXToast show:never ? @"It can be in new playlists again" : @"Not in any new playlist from now on" in:weakPage.view];
        if (changed) changed();
    }];
    YTMUListenLog *log = [YTMUListenLog shared];
    [[sheet add:@"Forget I played it" note:@"As if you never did" symbol:@"trash" then:^{
        [log forgetSongs:@[song.videoId]];
        [MXToast show:[NSString stringWithFormat:@"Forgot that you played “%@”", song.title] in:weakPage.view];
        if (changed) changed();
    }] makeRed];
    [sheet showFrom:weakPage];
}

#pragma mark - The tab

@implementation MXListeningTab {
    __weak MXPage *_page;
    BOOL _working, _again, _shown;
    // The card and what goes with its period.
    UILabel *_time, *_note, *_sentence;
    MXBars *_bars;
    UIStackView *_artists, *_repeat;
}

- (instancetype)initWithPage:(MXPage *)page {
    if ((self = [super init])) _page = page;
    return self;
}

- (YTMUAccountHas)has {
    MXListeningFacts *f = Facts();
    YTMUAccountHas has = 0;
    if (f.any) has |= YTMUAccountHasPlays;
    if (f.periods[YTMUPeriodAll].artists.count) has |= YTMUAccountHasArtists;
    if (f.periods[YTMUPeriodAll].songs.count) has |= YTMUAccountHasRepeat;
    if (f.starts.count) has |= YTMUAccountHasStarts;
    return has;
}

- (void)refresh {
    if (_working) { _again = YES; return; }
    _working = YES;
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUListenLog *log = Log(place);
        MXListeningFacts *facts = [MXListeningFacts of:log];
        facts.place = place;
        dispatch_async(dispatch_get_main_queue(), ^{
            // The tiles take the library, which may have to be read first.
            facts.starts = Facts().starts;
            for (NSUInteger p = 0; p < kPeriods; p++) { // the bar they're looking at stays
                MXPeriodFacts *old = Facts().periods[p], *new = facts.periods[p];
                if (old && old.picked < new.bars.count && [old.bars[old.picked].name isEqualToString:new.bars[old.picked].name]) new.picked = old.picked;
            }
            [weakSelf show:facts];
        });
        NSArray<YTMUStart *> *starts = [YTMUStart startsFrom:[log listening] library:Tracks(place) now:Now()];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXListeningTab *me = weakSelf;
            if (!me) { facts.starts = starts; return; }
            me->_working = NO;
            MXListeningFacts *whole = [MXListeningFacts new];
            whole.place = place; whole.periods = facts.periods; whole.totals = facts.totals; whole.known = facts.known; whole.any = facts.any;
            whole.starts = starts;
            [me show:whole];
            if (me->_again) { me->_again = NO; [me refresh]; }
        });
    });
}

- (void)show:(MXListeningFacts *)facts {
    if (facts.place != [YTMUAccount shared].place) return; // another account's by now
    BOOL same = [[Facts() shown] isEqualToString:[facts shown]]; // then the page stays as it is, under their finger
    sFacts = facts;
    if (!same && self.changed) self.changed();
}

- (void)fill:(UIStackView *)stack section:(YTMUAccountSection)section {
    switch (section) {
        case YTMUAccountSectionHours: [stack addArrangedSubview:[self card]]; break;
        case YTMUAccountSectionArtists:
            _artists = [self box];
            [stack addArrangedSubview:_artists];
            [self fillArtists];
            break;
        case YTMUAccountSectionRepeat:
            _repeat = [self box];
            [stack addArrangedSubview:_repeat];
            [self fillRepeat];
            break;
        case YTMUAccountSectionStarts: [self fillStarts:stack]; break;
        case YTMUAccountSectionLearns: [self fillLearns:stack]; break;
        default: break;
    }
}

- (UIStackView *)box {
    UIStackView *box = [UIStackView new];
    box.axis = UILayoutConstraintAxisVertical;
    return box;
}

- (MXPeriodFacts *)period { return Facts().periods[sPeriod]; }

#pragma mark - How long

- (UIView *)card {
    UIStackView *card = [self box];
    MXListeningFacts *facts = Facts();
    if (!facts.any) {
        [card addArrangedSubview:MXLabel(!facts ? @"Counting…" : @"Nothing yet", 22, UIFontWeightHeavy, MXDream.text)];
        if (facts) {
            UILabel *how = MXLabel([YTMUListenLog isEnabled] ? @"Play some music: songs you listen to most of the way count, skips don't." : @"Learning from how you listen is off, so nothing is counted.",
                                   14, UIFontWeightRegular, MXDream.secondaryText);
            [card addArrangedSubview:MXInset(how, 6, 0, 0)];
        }
        _bars = nil;
        return MXInset(MXCard(card), 14, 0, 0);
    }
    MXSegments *periods = [[MXSegments alloc] initWithItems:@[@"Week", @"Month", @"All time"] solid:NO];
    periods.selectedIndex = sPeriod;
    [periods addTarget:self action:@selector(periodPicked:) forControlEvents:UIControlEventValueChanged];
    _time = MXLabel(nil, 34, UIFontWeightHeavy, MXDream.text);
    _time.font = [MXDream fixedRounded:34 weight:UIFontWeightHeavy];
    _time.numberOfLines = 1;
    _time.adjustsFontSizeToFitWidth = YES;
    _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    _bars = [MXBars new];
    __weak typeof(self) weakSelf = self;
    _bars.onPick = ^(NSUInteger index) {
        [weakSelf period].picked = index;
        [weakSelf showSentence];
    };
    UIView *line = [UIView new];
    line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.11];
    [line.heightAnchor constraintEqualToConstant:1].active = YES;
    _sentence = MXLabel(nil, 14, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.82]);
    _sentence.accessibilityTraits |= UIAccessibilityTraitUpdatesFrequently;
    for (UIView *v in @[periods, _time, _note, _bars, line, _sentence]) [card addArrangedSubview:v];
    [card setCustomSpacing:14 afterView:periods];
    [card setCustomSpacing:4 afterView:_time];
    [card setCustomSpacing:16 afterView:_note];
    [card setCustomSpacing:12 afterView:_bars];
    [card setCustomSpacing:11 afterView:line];
    [self showPeriodGrowing:!_shown];
    _shown = YES;
    return MXInset(MXCard(card), 14, 0, 0);
}

- (void)showPeriodGrowing:(BOOL)growing {
    MXPeriodFacts *p = [self period];
    _time.text = p.time;
    _note.text = p.note;
    _note.hidden = !p.note.length;
    [_bars show:p.bars picked:p.picked growing:growing];
    [self showSentence];
}

- (void)showSentence {
    MXPeriodFacts *p = [self period];
    _sentence.text = p.picked < p.sentences.count ? p.sentences[p.picked] : nil;
}

- (void)periodPicked:(MXSegments *)periods {
    sPeriod = (YTMUPeriod)periods.selectedIndex;
    [self showPeriodGrowing:YES];
    [self fillArtists];
    [self fillRepeat];
}

static void Empty(UIStackView *box) { for (UIView *v in [box.arrangedSubviews copy]) [v removeFromSuperview]; }

#pragma mark - Artists and songs

- (void)fillArtists {
    Empty(_artists);
    NSArray<MXPick *> *artists = [self period].artists;
    _artists.hidden = !artists.count;
    if (!artists.count) return;
    [_artists addArrangedSubview:MXSectionHead(@"Artists you play most", nil, nil)];
    UIStackView *faces = [UIStackView new];
    faces.spacing = 14;
    faces.alignment = UIStackViewAlignmentTop;
    __weak typeof(self) weakSelf = self;
    for (MXPick *a in artists) {
        MXPicture *face = [[MXPicture alloc] initWithSide:88 round:YES];
        [face showArtist:a.artist song:a.videoId];
        UILabel *name = MXLabel(a.title, 14, UIFontWeightSemibold, MXDream.text), *note = MXLabel(a.note, 13, UIFontWeightRegular, MXDream.secondaryText);
        name.textAlignment = note.textAlignment = NSTextAlignmentCenter;
        name.numberOfLines = note.numberOfLines = 1;
        UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[face, name, note]];
        in.axis = UILayoutConstraintAxisVertical;
        in.alignment = UIStackViewAlignmentCenter;
        in.spacing = 1;
        [in setCustomSpacing:8 afterView:face];
        for (UILabel *l in @[name, note]) [l.widthAnchor constraintLessThanOrEqualToConstant:94].active = YES;
        MXTap *tap = [MXTap new];
        [tap hold:in top:0 side:0 bottom:0];
        [tap.widthAnchor constraintEqualToConstant:94].active = YES;
        tap.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", a.title, a.note];
        tap.onTap = ^{ [weakSelf open:[[MXArtistPage alloc] initWithArtist:a.artist]]; };
        [faces addArrangedSubview:tap];
    }
    MXScrollView *scroll = [MXScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    faces.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:faces];
    [NSLayoutConstraint activateConstraints:@[
        [faces.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [faces.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [faces.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [faces.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [scroll.heightAnchor constraintEqualToAnchor:faces.heightAnchor],
    ]];
    [_artists addArrangedSubview:MXInset(scroll, 4, 0, 0)];
}

- (void)fillRepeat {
    Empty(_repeat);
    NSArray<YTMUTrack *> *songs = [self period].songs;
    _repeat.hidden = !songs.count;
    if (!songs.count) return;
    YTMUStart *start = [YTMUStart repeatOf:songs];
    __weak typeof(self) weakSelf = self;
    [_repeat addArrangedSubview:MXSectionHead(@"On repeat", start ? @"Make a playlist" : nil, ^{ [weakSelf make:start]; })];
    for (NSUInteger i = 0; i < MIN(songs.count, kSongs); i++) {
        NSString *note = [NSString stringWithFormat:@"%@ · %@", songs[i].artist, YTMUPlayedNote(songs[i].playCount)];
        [_repeat addArrangedSubview:MXSongRow(_page, songs, i, note, ^{ [weakSelf refresh]; })];
    }
}

- (void)open:(UIViewController *)page { [_page.navigationController pushViewController:page animated:YES]; }
- (void)make:(YTMUStart *)start { [MXStudioViewController make:start from:_page]; }

#pragma mark - Playlists to make of it

- (void)fillStarts:(UIStackView *)stack {
    [stack addArrangedSubview:MXSectionHead(@"Turn it into a playlist", nil, nil)];
    NSArray<YTMUStart *> *starts = Facts().starts;
    UIStackView *rows = [self box];
    rows.spacing = 8;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < starts.count; i += 2) {
        UIStackView *row = [UIStackView new];
        row.spacing = 8;
        row.distribution = UIStackViewDistributionFillEqually;
        for (NSUInteger j = i; j < i + 2; j++) {
            YTMUStart *s = j < starts.count ? starts[j] : nil;
            if (!s) { [row addArrangedSubview:[UIView new]]; continue; }
            NSString *symbol = @"music.note.list";
            UIColor *color = Hex(0x8a4a7e);
            if (s.kind == YTMUStartForgotten) symbol = @"heart";
            else if (s.kind == YTMUStartDayPart) {
                symbol = @[@"moon.stars", @"sunrise", @"sun.max", @"moon"][(NSUInteger)MAX(0, s.dayPart)];
                color = Hex(0x4d6ea8);
            } else if (s.kind == YTMUStartNew) {
                symbol = [UIImage systemImageNamed:@"leaf"] ? @"leaf" : @"sparkles";
                color = Hex(0x3f7a55);
            } else if (s.kind == YTMUStartMonth) { symbol = @"calendar"; color = Hex(0xa3603a); }
            MXTile *tile = [[MXTile alloc] initWithSymbol:symbol color:color name:s.name note:s.note];
            tile.onTap = ^{ [weakSelf make:s]; };
            [row addArrangedSubview:tile];
        }
        [rows addArrangedSubview:row];
    }
    [stack addArrangedSubview:MXInset(rows, 2, 16, 0)];
}

#pragma mark - What it learns

static MXRow *Line(NSString *symbol, NSString *title, NSString *note, void (^tap)(void)) {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    return row;
}

static NSUInteger Total(NSDictionary *totals, NSString *kind) { return [totals[kind] unsignedIntegerValue]; }

- (void)fillLearns:(UIStackView *)stack {
    __weak typeof(self) weakSelf = self;
    NSDictionary *t = Facts().totals ?: @{};
    BOOL on = [YTMUListenLog isEnabled];
    NSTimeInterval until = [YTMUListenLog privateUntil];
    [stack addArrangedSubview:MXSectionHead(@"What Musicx learns", nil, nil)];
    [stack addArrangedSubview:Line(@"slider.horizontal.3", @"Your taste", @"See what it thinks you like, and correct it", ^{ [weakSelf open:[MXTastePage new]]; })];
    if (on) [stack addArrangedSubview:Line(until > Now() ? @"eye.slash" : @"moon", @"Listen privately", YTMUPrivateNote(until, Now()), ^{ [weakSelf askPrivately]; })];
    [stack addArrangedSubview:Line(@"questionmark.circle", @"What counts as listening",
        YTMUCountsNote(Total(t, @"full") + Total(t, @"partial"), Total(t, @"skip") + Total(t, @"sampled") + Total(t, @"unattended")), ^{ [weakSelf showCounts]; })];
    MXRow *learn = [[MXRow alloc] initWithSymbol:[UIImage systemImageNamed:@"ear"] ? @"ear" : @"waveform" title:@"Learn from how I listen" note:YTMULearnNote([YTMUAccount shared].known)];
    learn.end = MXSwitch(on, self, @selector(learnSwitched:));
    [stack addArrangedSubview:learn];
    MXRow *forget = Line(@"trash", @"Forget something", @"A day, an artist, a song or everything", ^{ [weakSelf askForget]; });
    [forget makeRed];
    [stack addArrangedSubview:forget];
}

- (void)learnSwitched:(UISwitch *)sw {
    [YTMUListenLog setEnabled:sw.on];
    // After the switch has moved: filling again replaces it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (self.changed) self.changed(); });
}

- (void)askPrivately {
    BOOL on = [YTMUListenLog privateUntil] > Now();
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Listen privately" text:@"Musicx learns nothing until it ends. YouTube Music still keeps its own history."];
    __weak typeof(self) weakSelf = self;
    void (^set)(NSTimeInterval, NSString *) = ^(NSTimeInterval until, NSString *say) {
        MXListeningTab *me = weakSelf;
        [YTMUListenLog listenPrivatelyUntil:until];
        [MXToast show:say in:me->_page.view];
        if (me.changed) me.changed();
    };
    [sheet add:@"For an hour" note:nil symbol:@"timer" then:^{ set(Now() + 3600, @"Not learning for the next hour"); }];
    [sheet add:@"Until tomorrow morning" note:nil symbol:@"moon" then:^{ set([YTMUListening morningAfter:Now()], @"Not learning until tomorrow morning"); }];
    if (on) [sheet add:@"End it now" note:nil symbol:@"ear" then:^{ set(0, @"Learning from how you listen again"); }];
    else [sheet add:@"Not now" note:nil symbol:@"xmark" then:nil];
    [sheet showFrom:_page];
}

- (void)showCounts {
    NSDictionary *t = Facts().totals ?: @{};
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"What counts as listening" text:@"Only real listens teach it what you like. The rest is left out."];
    NSUInteger real = Total(t, @"full") + Total(t, @"partial"), tried = Total(t, @"tried");
    NSMutableArray *lines = [@[@[@"Real listens", @"Counted as liking", @(real)], @[@"Skips", @"Under 30 seconds", t[@"skip"] ?: @0],
                               @[@"Away or asleep", @"It played on by itself", t[@"unattended"] ?: @0], @[@"Quick previews", @"Jumped around in the song", t[@"sampled"] ?: @0]] mutableCopy];
    NSMutableArray *values = [NSMutableArray array];
    for (NSArray *l in lines) [values addObject:l[2]];
    if (real + Total(t, @"skip") + Total(t, @"unattended") + Total(t, @"sampled")) [sheet addView:MXInset([[MXShares alloc] initWithValues:values], 8, 20, 8)];
    if (tried) [lines addObject:@[@"Tried out from Musicx AI", @"Counted apart", @(tried)]];
    NSNumberFormatter *number = [NSNumberFormatter new];
    number.numberStyle = NSNumberFormatterDecimalStyle;
    for (NSUInteger i = 0; i < lines.count; i++) {
        UIView *dot = [UIView new], *mark = [UIView new];
        dot.backgroundColor = i < 4 ? [MXShares colorAt:i] : nil;
        dot.layer.cornerRadius = 6;
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        [mark addSubview:dot];
        [NSLayoutConstraint activateConstraints:@[
            [mark.widthAnchor constraintEqualToConstant:20], [mark.heightAnchor constraintEqualToConstant:20],
            [dot.widthAnchor constraintEqualToConstant:12], [dot.heightAnchor constraintEqualToConstant:12],
            [dot.centerXAnchor constraintEqualToAnchor:mark.centerXAnchor], [dot.centerYAnchor constraintEqualToAnchor:mark.centerYAnchor],
        ]];
        MXRow *row = [[MXRow alloc] initWithPicture:mark title:lines[i][0] note:lines[i][1]];
        UILabel *n = MXLabel([number stringFromNumber:lines[i][2]], 17, UIFontWeightSemibold, MXDream.text);
        n.numberOfLines = 1;
        row.end = n;
        row.noteLabel.superview.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@", lines[i][0], n.text, lines[i][1]];
        row.noteLabel.superview.accessibilityTraits = UIAccessibilityTraitStaticText;
        n.isAccessibilityElement = NO;
        [sheet addView:row];
    }
    [sheet showFrom:_page];
}

#pragma mark - Forgetting

- (void)askForget {
    YTMUAccountPlace *place = [YTMUAccount shared].place; // what's forgotten is this account's, also after a switch
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUListening *l = [Log(place) listening];
        YTMUListenBar *today = [l days:1].firstObject;
        if (![today.name isEqualToString:@"Today"]) today = nil;
        NSUInteger songs = today ? [l songsFrom:today.from to:DBL_MAX] : 0;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf askForgetIn:place today:today songs:songs listening:l]; });
    });
}

- (void)askForgetIn:(YTMUAccountPlace *)place today:(YTMUListenBar *)today songs:(NSUInteger)songs listening:(YTMUListening *)l {
    if (!_page.view.window) return;
    __weak typeof(self) weakSelf = self;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Forget something" text:@"Musicx acts as if you never played it. Your YouTube Music history stays."];
    if (songs) [sheet add:@"Today" note:YTMUCounted(songs, @"song", @"songs") symbol:@"calendar" then:^{
        [weakSelf ask:@"Forget today?" in:place say:@"Forgot today" on:nil forget:^{ [Log(place) forgetFrom:today.from to:DBL_MAX]; }];
    }];
    [sheet add:@"Some days" note:@"A party, a road trip" symbol:@"calendar.badge.minus" then:^{ [weakSelf pickDaysOf:l in:place]; }];
    [sheet add:@"An artist or a song" note:nil symbol:@"music.note" then:^{ [weakSelf pickMusicOf:l in:place]; }];
    [[sheet add:@"Everything" note:nil symbol:@"trash" then:^{
        MXAsk([weakSelf page], YTMUForgetAllTitle([YTMUAccount shared].known), @"All listens, skips and previews are forgotten, so playlists stop favouring them. Nothing in YouTube Music changes.", @"Forget", ^{
            [weakSelf forget:^{
                YTMUListenLog *log = Log(place);
                [log reset];
                [log leaveOut:[Tracks(place) valueForKey:@"videoId"]]; // nor from YouTube Music's own history
            } say:@"Forgot everything" on:nil];
        });
    }] makeRed];
    [sheet showFrom:_page];
}

- (MXPage *)page { return _page; }

- (void)ask:(NSString *)title in:(YTMUAccountPlace *)place say:(NSString *)say on:(UIViewController *)page forget:(void (^)(void))forget {
    __weak typeof(self) weakSelf = self;
    MXAsk(page ?: _page, title, @"This can't be undone. Your YouTube Music history stays.", @"Forget", ^{ [weakSelf forget:forget say:say on:page]; });
}

// Off the main thread: it can be thousands of plays. page: one to go back from.
- (void)forget:(void (^)(void))forget say:(NSString *)say on:(UIViewController *)page {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        forget();
        dispatch_async(dispatch_get_main_queue(), ^{
            MXPage *back = [weakSelf page];
            if (page && page.navigationController.topViewController == page) [page.navigationController popViewControllerAnimated:YES];
            [MXToast show:say in:back.view];
            [weakSelf refresh];
        });
    });
}

- (void)pickDaysOf:(YTMUListening *)l in:(YTMUAccountPlace *)place {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<MXPick *> *days = [NSMutableArray array];
        for (YTMUListenBar *d in [l days:120]) {
            MXPick *p = [MXPick new];
            p.title = d.name;
            p.note = [NSString stringWithFormat:@"%@ · %@", [YTMUListening timeOf:d.seconds], YTMUCounted([l songsFrom:d.from to:d.to], @"song", @"songs")];
            p.value = d;
            [days addObject:p];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Which days?" groups:@[@[@"", days]]];
            NSString *(^many)(NSUInteger) = ^NSString *(NSUInteger n) { return YTMUCounted(n, @"day", @"days"); };
            page.doneTitle = ^NSString *(NSUInteger n) { return n ? [@"Forget " stringByAppendingString:many(n)] : @"Pick one or more days"; };
            __weak MXPickPage *weakPage = page;
            page.onDone = ^(NSArray<MXPick *> *picks) {
                [weakSelf ask:[NSString stringWithFormat:@"Forget %@?", picks.count == 1 ? picks[0].title : many(picks.count)] in:place
                          say:[@"Forgot " stringByAppendingString:many(picks.count)] on:weakPage forget:^{
                    for (MXPick *p in picks) { YTMUListenBar *d = p.value; [Log(place) forgetFrom:d.from to:d.to]; }
                }];
            };
            [weakSelf open:page];
        });
    });
}

- (void)pickMusicOf:(YTMUListening *)l in:(YTMUAccountPlace *)place {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<YTMUTrack *> *played = [Log(place) playedTracks];
        NSMutableArray<MXPick *> *artists = [NSMutableArray array], *songs = [NSMutableArray array];
        for (NSArray *a in [l artistsSince:0 limit:500]) [artists addObject:[MXPick artist:a[0] note:YTMUCounted([a[1] unsignedIntegerValue], @"listen", @"listens") song:nil]];
        for (YTMUTrack *t in played) [songs addObject:[MXPick song:t note:nil]];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Forget an artist or a song" groups:@[@[@"Artists", artists], @[@"Songs", songs]]];
            page.hint = @"Search what you've played";
            __weak MXPickPage *weakPage = page;
            page.onPick = ^(MXPick *pick) {
                [weakSelf ask:[NSString stringWithFormat:@"Forget “%@”?", pick.title] in:place say:[NSString stringWithFormat:@"Forgot “%@”", pick.title] on:weakPage forget:^{
                    NSArray *ids = pick.artist ? [[YTMUArtistNames songs:played by:pick.artist] arrayByAddingObjectsFromArray:[YTMUArtistNames songs:Tracks(place) by:pick.artist]] : @[pick.value];
                    [Log(place) forgetSongs:[ids valueForKey:@"videoId"]];
                }];
            };
            [weakSelf open:page];
        });
    });
}

@end
