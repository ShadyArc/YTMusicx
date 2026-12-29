#import "MXStudioPrivate.h"
#import "MXChips.h"
#import "MXPlayer.h"
#import "MXPrefs.h"
#import "MXProbe.h"
#import "MXStartPages.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUUsual.h"

// The start screen under the request: which songs it may come from, what else to start from than words
// (the song that's playing, a playlist, artists, parts), and ideas for the time of day.

@implementation MXStudioViewController (Start)

static UIColor *RGB(int hex) { return [UIColor colorWithRed:(hex >> 16) / 255.0 green:(hex >> 8 & 255) / 255.0 blue:(hex & 255) / 255.0 alpha:1]; }

#pragma mark - Liked, History, New

- (NSUInteger)selectedSources {
    NSInteger picked = MXPrefInteger(MXStudioFromKey, 0) & (YTMULibrarySourceBoth | YTMULibrarySourceEverywhere);
    if (picked) return (NSUInteger)picked;
    // One of four choices, in builds before the three switches.
    NSUInteger old[] = {YTMULibrarySourceLiked, YTMULibrarySourceHistory, YTMULibrarySourceBoth, YTMULibrarySourceBoth | YTMULibrarySourceEverywhere};
    return old[MAX(0, MIN(3, MXPrefInteger(MXStudioSourceKey, 2)))];
}

- (UIView *)buildSources {
    self.sourceHolder = [UIStackView new];
    self.sourceHolder.axis = UILayoutConstraintAxisVertical;
    self.sourceCaption = MXLabel(nil, 13.5, UIFontWeightRegular, MXDream.secondaryText);
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[self.sourceHolder, MXInset(self.sourceCaption, 0, 4, 0)]];
    all.axis = UILayoutConstraintAxisVertical;
    all.spacing = 9;
    self.sourceLow = all;
    [self showSources];
    return all;
}

- (UIView *)buildSourceTop {
    self.sourceTopCaption = MXLabel(nil, 13.5, UIFontWeightRegular, MXDream.secondaryText);
    self.sourceTop = [[UIStackView alloc] initWithArrangedSubviews:@[[UIView new], MXInset(self.sourceTopCaption, 0, 4, 0)]];
    self.sourceTop.axis = UILayoutConstraintAxisVertical;
    self.sourceTop.spacing = 9;
    self.sourceTop.hidden = YES;
    return self.sourceTop;
}

- (void)showSources {
    [self.sourceHolder.arrangedSubviews.firstObject removeFromSuperview];
    [self.sourceHolder addArrangedSubview:[self sourceChips]];
    [self.sourceTop.arrangedSubviews.firstObject removeFromSuperview];
    [self.sourceTop insertArrangedSubview:[self sourceChips] atIndex:0];
    [self sayOfSources:[YTMUStart captionFor:[self selectedSources] newShare:[YTMUUsual shared].newShare]];
}

- (void)sayOfSources:(NSString *)text { self.sourceCaption.text = self.sourceTopCaption.text = text; }

- (UIView *)sourceChips {
    NSUInteger on = [self selectedSources];
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (NSArray *s in @[@[@"Liked", @"heart", @(YTMULibrarySourceLiked)], @[@"History", @"clock.arrow.circlepath", @(YTMULibrarySourceHistory)], @[@"New", @"sparkles", @(YTMULibrarySourceEverywhere)]]) {
        NSUInteger bit = [s[2] unsignedIntegerValue];
        MXTap *chip = MXChip(s[0], s[1], (on & bit) != 0, ^{ [weakSelf switchSource:bit]; });
        if (on & bit) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
        [chips addObject:chip];
    }
    return [[MXFlow alloc] initWithViews:chips];
}

- (void)switchSource:(NSUInteger)bit {
    NSUInteger now = [self selectedSources] ^ bit;
    if (!now) { // songs have to come from somewhere
        [MXDream warning];
        [self sayOfSources:[YTMUStart captionFor:0 newShare:0]];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.sourceCaption.text);
        return;
    }
    MXSetPrefInteger(MXStudioFromKey, (NSInteger)now);
    [self showSources];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.sourceCaption.text);
    [self readNow];
}

#pragma mark - What to start from

- (UIView *)buildStarts {
    self.startHolder = [UIStackView new];
    self.startHolder.axis = UILayoutConstraintAxisVertical;
    self.startHolder.spacing = 8;
    [self showStarts];
    return self.startHolder;
}

- (YTMUTrack *)playingSong {
    NSString *now = [MXPlayer playingId], *title = MXProbeTitleOf(now);
    if (!title.length) return nil;
    YTMUTrack *song = [YTMUTrack new];
    song.videoId = now;
    song.title = title;
    song.artist = MXProbeArtistOf(now);
    return song;
}

- (void)showStarts {
    if (!self.startHolder) return;
    __weak typeof(self) weakSelf = self;
    YTMUTrack *song = [self playingSong];
    MXTile *this;
    if (song) {
        MXPicture *cover = [[MXPicture alloc] initWithSide:44 round:NO];
        [cover showSong:song.videoId];
        this = [[MXTile alloc] initWithPicture:cover name:@"This song" note:song.title];
        this.accessibilityHint = @"Makes a playlist of songs like it";
    } else {
        this = [[MXTile alloc] initWithSymbol:@"music.note" color:RGB(0x2f7d63) name:@"A song" note:@"More like it"];
        this.accessibilityHint = @"Pick a song to start from";
    }
    this.onTap = ^{ [weakSelf startFromSong]; };
    MXTile *playlist = [[MXTile alloc] initWithSymbol:@"music.note.list" color:MXDream.control name:@"A playlist" note:@"Grow or fix it"];
    playlist.accessibilityHint = @"Pick one of your playlists";
    playlist.onTap = ^{ [weakSelf startFromPlaylist]; };
    BOOL circles = [UIImage systemImageNamed:@"circlebadge.2"] != nil; // iOS 14
    MXTile *artists = [[MXTile alloc] initWithSymbol:circles ? @"circlebadge.2" : @"person.2" color:RGB(0x4d6ea8) name:@"Artists" note:@"Blend a few"];
    artists.accessibilityHint = @"Pick artists and how much of each";
    artists.onTap = ^{ [MXStartNav open:[MXBlendPage new] from:weakSelf]; };
    MXTile *parts = [[MXTile alloc] initWithSymbol:@"waveform.path.ecg" color:RGB(0xa3603a) name:@"Parts" note:@"Build it up"];
    parts.accessibilityHint = @"One part after the other";
    parts.onTap = ^{ [MXStartNav open:[MXPartsPage new] from:weakSelf]; };
    for (UIView *v in [self.startHolder.arrangedSubviews copy]) [v removeFromSuperview];
    for (NSArray *two in @[@[this, playlist], @[artists, parts]]) {
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:two];
        line.distribution = UIStackViewDistributionFillEqually;
        line.spacing = 8;
        [self.startHolder addArrangedSubview:line];
    }
}

// Its name can be known a moment after it started.
- (void)playingChanged {
    [self showStarts];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *wait in @[@2, @6])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, wait.longLongValue * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weakSelf showStarts]; });
}

- (void)startFromSong {
    YTMUTrack *song = [self playingSong];
    if (song) [self make:[YTMUStart likeSong:song]]; else [self pickSong];
}

- (void)pickSong {
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Pick a song" groups:nil];
    page.hint = @"Search or type a song";
    page.typed = YES;
    __weak MXPickPage *weakPage = page;
    page.onPick = ^(MXPick *pick) {
        YTMUTrack *song = pick.value;
        if (!song) { // typed: YouTube Music has it
            song = [YTMUTrack new];
            song.title = pick.title;
        }
        [MXStudioViewController make:[YTMUStart likeSong:song] from:weakPage];
    };
    [MXStartNav open:page from:self];
    YTMUAccountPlace *place = self.place;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<YTMUTrack *> *played = [(YTMUListenLog *)[place personal:[YTMUListenLog class]] playedTracks];
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        NSArray<YTMUTrack *> *all = [library hasSavedCopy] ? [library load:nil] : nil;
        NSMutableArray<MXPick *> *lately = [NSMutableArray array], *rest = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (NSArray *pair in @[@[played ?: @[], lately], @[all ?: @[], rest]])
            for (YTMUTrack *t in pair[0]) {
                if (!t.title.length || !t.videoId.length || [seen containsObject:t.videoId] || (pair[1] == lately && lately.count >= 30)) continue;
                [seen addObject:t.videoId];
                [pair[1] addObject:[MXPick song:t note:nil]];
            }
        NSMutableArray *groups = [NSMutableArray array];
        if (lately.count) [groups addObject:@[@"Played lately", lately]];
        if (rest.count) [groups addObject:@[lately.count ? @"Your songs" : @"", rest]];
        dispatch_async(dispatch_get_main_queue(), ^{ weakPage.groups = groups; });
    });
}

- (void)startFromPlaylist {
    if (!self.place.name) { [MXToast show:@"Sign in to YouTube Music to see your playlists" in:self.view]; return; }
    [MXStartNav open:[[MXMinePage alloc] initForAccount:self.place] from:self];
}

#pragma mark - Your Musicx playlists

- (UIView *)buildMade {
    self.madeHolder = [UIStackView new];
    self.madeHolder.axis = UILayoutConstraintAxisVertical;
    self.madeHolder.spacing = 12;
    [self showMade];
    return self.madeHolder;
}

- (void)showMade {
    if (!self.madeHolder) return;
    NSArray<YTMUMadeList *> *lists = [YTMUMadeLists shared].shown;
    for (UIView *v in [self.madeHolder.arrangedSubviews copy]) [v removeFromSuperview];
    self.madeHolder.hidden = !lists.count;
    if (!lists.count) return;
    __weak typeof(self) weakSelf = self;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[MXStartHead(@"Your Musicx playlists")]];
    head.alignment = UIStackViewAlignmentCenter;
    head.spacing = 12;
    if (lists.count > 2) [head addArrangedSubview:MXSmallButton(@"See all", ^{ [MXStartNav open:[[MXMadePage alloc] initForAccount:weakSelf.place] from:weakSelf]; })];
    [self.madeHolder addArrangedSubview:head];
    UIStackView *row = [UIStackView new];
    row.spacing = 14;
    row.alignment = UIStackViewAlignmentTop;
    for (YTMUMadeList *list in [lists subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, lists.count))]) {
        MXPicture *cover = [[MXPicture alloc] initWithSide:132 round:NO];
        [cover showMade:list];
        UILabel *name = MXLabel(list.title, 15, UIFontWeightMedium, MXDream.text), *note = MXLabel(list.songs ? YTMUCounted(list.songs, @"song", @"songs") : @" ", 13.5, UIFontWeightRegular, MXDream.secondaryText);
        name.numberOfLines = note.numberOfLines = 1;
        UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[cover, name, note]];
        in.axis = UILayoutConstraintAxisVertical;
        in.spacing = 1;
        [in setCustomSpacing:8 afterView:cover];
        MXTap *tile = [MXTap new];
        [tile hold:in top:0 side:0 bottom:0];
        [tile.widthAnchor constraintEqualToConstant:132].active = YES;
        tile.accessibilityLabel = list.songs ? [NSString stringWithFormat:@"%@, %@", list.title, note.text] : list.title;
        tile.accessibilityHint = @"Opens it, to play or change";
        tile.onTap = ^{ [weakSelf make:MXOpenMade(list)]; };
        [row addArrangedSubview:tile];
    }
    MXScrollView *shelf = [MXScrollView new];
    shelf.showsHorizontalScrollIndicator = NO;
    shelf.clipsToBounds = NO; // goes on to the edges of the screen
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [shelf addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.bottomAnchor],
        [row.leadingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.trailingAnchor],
        [row.heightAnchor constraintEqualToAnchor:shelf.frameLayoutGuide.heightAnchor],
    ]];
    [self.madeHolder addArrangedSubview:shelf];
}

- (void)refreshMade {
    static NSTimeInterval last;
    static __weak YTMUAccountPlace *whose;
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (!place.name || (whose == place && now - last < 60)) return;
    if (![YTMUInnerTube madePlaylistsIn:place].count) return; // nothing was ever saved
    last = now;
    whose = place;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray *all = MXTheirPlaylists(place, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!all && whose == place) last = 0; // no answer: again next time
            else if (place == [YTMUAccount shared].place) [weakSelf showMade];
        });
    });
}

#pragma mark - Ideas

- (UIView *)buildIdeas {
    self.ideaHolder = [UIStackView new];
    self.ideaHolder.axis = UILayoutConstraintAxisVertical;
    self.ideaHolder.spacing = 12;
    [self showIdeas];
    return self.ideaHolder;
}

- (void)showIdeas {
    NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    for (UIView *v in [self.ideaHolder.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (NSArray<NSString *> *idea in [YTMUStart ideasAt:hour]) {
        NSString *words = idea[1];
        [chips addObject:MXChip(idea[0], nil, NO, ^{ [weakSelf usePrompt:words]; })];
    }
    NSString *when = hour >= 5 && hour < 11 ? @"this morning" : hour >= 11 && hour < 17 ? @"today" : @"tonight";
    [self.ideaHolder addArrangedSubview:MXStartHead([@"Ideas for " stringByAppendingString:when])];
    [self.ideaHolder addArrangedSubview:[[MXFlow alloc] initWithViews:chips]];
}

@end

UILabel *MXStartHead(NSString *text) {
    UILabel *l = MXLabel(text, 18, UIFontWeightBold, MXDream.text);
    l.accessibilityTraits = UIAccessibilityTraitHeader;
    return l;
}
