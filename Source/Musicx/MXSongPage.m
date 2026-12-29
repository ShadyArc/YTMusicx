#import "MXLibraryTab.h"
#import "MXDreamUI.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMULibraryInsights.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUListening.h"
#import "../AIPlaylist/YTMUMixing.h"
#import "../AIPlaylist/YTMUSongCard.h"
#import "../AIPlaylist/YTMUTaste.h"

static const double kMixes = 0.5; // the chance from which two songs count as mixing on the beat

static NSString *Symbol(NSString *name, NSString *older) { return [UIImage systemImageNamed:name] ? name : older; }

static NSString *SymbolFor(NSString *what) {
    if ([what isEqualToString:YTMUFixSpeed]) return Symbol(@"metronome", @"speedometer");
    if ([what isEqualToString:YTMUFixKind]) return @"tag";
    if ([what isEqualToString:YTMUFixLanguage]) return @"globe";
    if ([what isEqualToString:YTMUFixFeel]) return Symbol(@"face.smiling", @"smiley");
    if ([what isEqualToString:YTMUFixYear]) return @"calendar";
    return @"mic";
}

@implementation MXSongPage {
    YTMUTrack *_song;
    YTMUAccountPlace *_place;
    YTMUSongFeatures *_known;
    // Once counted.
    YTMUListenStats *_stats;
    NSTimeInterval _since;
    NSInteger _mixes;
    BOOL _looking, _gone;
}

- (instancetype)initWithSong:(YTMUTrack *)song {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _song = song;
        _place = [YTMUAccount shared].place;
        _mixes = -1;
        self.title = song.title;
    }
    return self;
}

- (void)viewDidLoad {
    [self find];
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(shelfChanged) name:MXShelfDidChangeNotification object:nil];
    if (!MXShelf()) MXShelfRefresh();
    [self lookUp];
    [self count];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _gone = NO;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController) _gone = YES;
}

// What's known of any copy they have is known of the song.
- (void)find {
    YTMUShelfSong *s = [MXShelf() songFor:_song.videoId];
    _known = s.features ?: [[YTMUFeatureStore shared] featuresFor:_song.videoId];
}

- (void)shelfChanged {
    [self find];
    [self rebuild];
    [self count];
}

// Not looked up yet: it is now, so there's something to see and correct.
- (void)lookUp {
    BOOL listens = [YTMUFeatureStore canListen];
    if (!_song.videoId.length || (_known && [YTMULibraryInsights isAnalyzed:_known] && (!listens || _known.soundDone))) return;
    _looking = YES;
    YTMUTrack *song = _song;
    __weak typeof(self) weakSelf = self;
    BOOL (^gone)(void) = ^BOOL { MXSongPage *me = weakSelf; return !me || me->_gone; };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUFeatureStore *store = [YTMUFeatureStore shared];
        [store baseFeaturesFor:@[song]];
        [store enrich:@[song] lookups:YTMULookupAll progress:nil shouldStop:gone];
        if (listens && !gone()) [store enrich:@[song] lookups:YTMULookupSound | YTMULookupSpeed progress:nil shouldStop:gone];
        [store save];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXSongPage *me = weakSelf;
            if (!me) return;
            me->_looking = NO;
            [me find];
            [me rebuild];
            MXShelfRefresh();
        });
    });
}

- (void)count {
    YTMUAccountPlace *place = _place;
    YTMUShelf *shelf = MXShelf();
    YTMUShelfSong *here = [shelf songFor:_song.videoId];
    YTMUSongFeatures *known = _known;
    NSArray<NSString *> *ids = here ? [@[here.track.videoId] arrayByAddingObjectsFromArray:here.track.otherCopies ?: @[]] : _song.videoId ? @[_song.videoId] : @[];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUListenLog *log = [place personal:[YTMUListenLog class]];
        YTMUListenStats *stats = nil; // of the copy they play
        for (NSString *vid in ids) {
            YTMUListenStats *of = [log statsFor:vid];
            if (of && (!stats || of.attended > stats.attended)) stats = of;
        }
        NSTimeInterval since = [log listening].first;
        NSInteger mixes = -1; // can't be told without its beat
        if (shelf.songs.count && known.speedDone && known.speed > 0) {
            mixes = 0;
            for (YTMUShelfSong *s in shelf.songs) if (s != here && s.features && YTMUMixChance(known, s.features) >= kMixes) mixes++;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MXSongPage *me = weakSelf;
            if (!me) return;
            BOOL same = me->_mixes == mixes && me->_since == since && me->_stats.attended == stats.attended && me->_stats.skips == stats.skips;
            me->_stats = stats;
            me->_since = since;
            me->_mixes = mixes;
            if (!same) [me rebuild];
        });
    });
}

- (void)fill {
    __weak typeof(self) weakSelf = self;
    MXPicture *cover = [[MXPicture alloc] initWithSide:150 round:NO];
    [cover showSong:_song.videoId];
    UILabel *name = MXLabel(_song.title, 23, UIFontWeightHeavy, MXDream.text), *artist = MXLabel(_song.artist, 15, UIFontWeightRegular, MXDream.secondaryText);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    name.textAlignment = artist.textAlignment = NSTextAlignmentCenter;
    MXGradientButton *play = [[MXGradientButton alloc] initWithTitle:@"Play" symbol:@"play.fill" height:44];
    MXGlassButton *start = [[MXGlassButton alloc] initWithTitle:@"Start a playlist" symbol:@"music.note.list" height:44];
    start.accessibilityHint = @"Makes a playlist of songs like it";
    [play addTarget:self action:@selector(playTapped) forControlEvents:UIControlEventTouchUpInside];
    [start addTarget:self action:@selector(startTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[play, start]];
    buttons.spacing = 8;
    UIStackView *hero = [[UIStackView alloc] initWithArrangedSubviews:@[cover, name, artist, buttons]];
    hero.axis = UILayoutConstraintAxisVertical;
    hero.alignment = UIStackViewAlignmentCenter;
    hero.spacing = 3;
    [hero setCustomSpacing:14 afterView:cover];
    [hero setCustomSpacing:16 afterView:artist];
    [self.stack addArrangedSubview:MXInset(hero, 6, 24, 0)];

    [self.stack addArrangedSubview:MXSectionHead(@"What Musicx knows", nil, nil)];
    for (YTMUSongFact *fact in YTMUSongFacts(_known ?: [YTMUSongFeatures new])) {
        NSString *value = fact.known || !_looking ? fact.value : @"Looking it up…";
        MXRow *row = [[MXRow alloc] initWithSymbol:SymbolFor(fact.what) title:fact.name note:fact.fixed ? [value stringByAppendingString:@" · fixed by you"] : value];
        if (fact.fixed) {
            NSMutableAttributedString *marked = [[NSMutableAttributedString alloc] initWithString:row.noteLabel.text];
            [marked addAttribute:NSForegroundColorAttributeName value:MXDream.accent range:NSMakeRange(value.length + 3, marked.length - value.length - 3)];
            row.noteLabel.attributedText = marked;
        }
        UIImageView *pencil = [[UIImageView alloc] initWithImage:MXSymbol(@"pencil", 17, UIImageSymbolWeightRegular)];
        pencil.tintColor = MXDream.secondaryText;
        row.end = pencil;
        row.onTap = ^{ [weakSelf fix:fact]; };
        [self.stack addArrangedSubview:row];
    }

    [self.stack addArrangedSubview:MXSectionHead(@"You and this song", nil, nil)];
    [self.stack addArrangedSubview:MXInset(MXLabel(YTMUSongStory([MXShelf() songFor:_song.videoId].track ?: _song, _stats, _since, _mixes, [[NSDate date] timeIntervalSince1970]),
                                                   15, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 8)];
    NSArray<YTMUTrack *> *copies = [MXShelf() copiesOf:[MXShelf() songFor:_song.videoId]];
    if (copies.count > 1) {
        MXRow *twice = [[MXRow alloc] initWithSymbol:@"square.on.square" title:copies.count == 2 ? @"You have it twice" : [NSString stringWithFormat:@"You have it %lu times", (unsigned long)copies.count]
                                                note:@"Pick the one you want in playlists"];
        [twice showArrow];
        twice.onTap = ^{ [weakSelf.navigationController pushViewController:[[MXCopiesPage alloc] initWithSongs:@[copies]] animated:YES]; };
        [self.stack addArrangedSubview:twice];
    }
    YTMUTaste *taste = [_place personal:[YTMUTaste class]];
    YTMUNever *never = [taste neverFor:_song];
    YTMUTrack *song = _song;
    MXRow *no = [[MXRow alloc] initWithSymbol:never ? @"checkmark.circle" : @"nosign" title:never ? @"Allow it in playlists again" : @"Never put it in a playlist" note:nil];
    no.onTap = ^{
        if (never) [taste allow:never]; else [taste neverPlaySong:song];
        [MXToast show:never ? @"It can be in new playlists again" : @"Not in any new playlist from now on" in:weakSelf.view];
        [weakSelf rebuild];
    };
    [self.stack addArrangedSubview:no];
}

- (void)playTapped { [MXDream tap]; [MXStudioViewController play:@[_song] at:0 from:self]; }
- (void)startTapped { [MXDream tap]; [MXStudioViewController make:[YTMUStart likeSong:_song] from:self]; }

#pragma mark - Correcting it

- (void)fix:(YTMUSongFact *)fact {
    NSMutableArray<NSString *> *languages = [NSMutableArray array];
    for (YTMUShelfRow *r in [MXShelf() rowsBy:YTMUShelfByLanguage]) if ([r.key hasPrefix:@"l:"]) [languages addObject:[r.key substringFromIndex:2]];
    YTMUSongFeatures *known = _known ?: [YTMUSongFeatures new];
    NSString *what = fact.what;
    BOOL speed = [what isEqualToString:YTMUFixSpeed], number = speed || [what isEqualToString:YTMUFixYear],
         more = [what isEqualToString:YTMUFixKind] || [what isEqualToString:YTMUFixLanguage];
    NSArray<YTMUSongChoice *> *choices = YTMUSongChoices(what, known, languages, NO);
    if (!choices.count && number && !fact.fixed) { [self type:fact]; return; }
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:fact.name text:@"Pick what is right. It is used from now on."];
    __weak typeof(self) weakSelf = self;
    for (YTMUSongChoice *c in choices) {
        double times = speed && known.tempo > 0 ? [c.value doubleValue] / known.tempo : 1;
        [sheet choose:c.name note:times > 1.5 ? @"Twice as fast" : times < 0.75 ? @"Half as fast" : nil symbol:nil chosen:c.chosen
                 then:^{ [weakSelf set:what to:c.value]; }];
    }
    if (number) [sheet add:@"Something else…" note:nil symbol:nil then:^{ [weakSelf type:fact]; }];
    if (more) [sheet add:@"Something else…" note:nil symbol:nil then:^{ [weakSelf pickFromAll:fact]; }];
    if (fact.fixed) [sheet add:@"Take back what I said" note:@"What Musicx found is used again" symbol:@"arrow.uturn.left" then:^{ [weakSelf set:what to:nil]; }];
    [sheet showFrom:self];
}

- (void)set:(NSString *)what to:(id)value {
    [[YTMUFeatureStore shared] fix:what of:_song to:value];
    [MXDream success];
    [self find];
    [self rebuild];
    MXShelfRefresh();
    [MXToast show:value ? @"Got it. That's used from now on" : @"What Musicx found is used again" in:self.view];
}

- (void)pickFromAll:(YTMUSongFact *)fact {
    NSMutableArray<MXPick *> *picks = [NSMutableArray array];
    for (YTMUSongChoice *c in YTMUSongChoices(fact.what, _known ?: [YTMUSongFeatures new], nil, YES)) {
        MXPick *p = [MXPick new];
        p.title = c.name;
        p.note = c.chosen ? @"As it is now" : nil;
        p.value = c.value;
        [picks addObject:p];
    }
    BOOL kind = [fact.what isEqualToString:YTMUFixKind];
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:kind ? @"What kind of music is it?" : @"Which language is it in?" groups:@[@[@"", picks]]];
    page.hint = kind ? @"Search kinds of music" : @"Search languages";
    __weak typeof(self) weakSelf = self;
    page.onPick = ^(MXPick *pick) {
        [weakSelf.navigationController popViewControllerAnimated:YES];
        [weakSelf set:fact.what to:pick.value];
    };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)type:(YTMUSongFact *)fact {
    BOOL speed = [fact.what isEqualToString:YTMUFixSpeed];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:speed ? @"How fast is it?" : @"When did it come out?"
                                                               message:speed ? @"In beats a minute, from 40 to 240." : @"The year of this recording." preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = a;
    __weak typeof(self) weakSelf = self;
    [a addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = speed ? UIKeyboardTypeDecimalPad : UIKeyboardTypeNumberPad;
        field.placeholder = speed ? @"118" : @"2019";
        field.keyboardAppearance = UIKeyboardAppearanceDark;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSInteger year = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] component:NSCalendarUnitYear fromDate:[NSDate date]];
        NSNumber *value = YTMUTypedFix(fact.what, weakAlert.textFields.firstObject.text, year);
        if (value) { [weakSelf set:fact.what to:value]; return; }
        [MXDream warning];
        [MXToast show:speed ? @"That has to be a number from 40 to 240" : [NSString stringWithFormat:@"That has to be a year from 1900 to %ld", (long)year] in:weakSelf.view];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - Songs they have twice

@implementation MXCopiesPage {
    NSArray<NSArray<YTMUTrack *> *> *_songs;
    YTMUAccountPlace *_place;
}

- (instancetype)initWithSongs:(NSArray<NSArray<YTMUTrack *> *> *)songs {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _songs = [songs copy];
        _place = [YTMUAccount shared].place;
        self.title = @"Songs you have twice";
    }
    return self;
}

- (void)fill {
    UILabel *head = MXLabel(self.title, 28, UIFontWeightHeavy, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    [self.stack addArrangedSubview:MXInset(head, 0, 20, 4)];
    [self.stack addArrangedSubview:MXInset(MXLabel(@"Pick the one you want in playlists. The others stay in your library.", 15, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 14)];
    YTMUFeatureStore *store = [YTMUFeatureStore shared];
    YTMUListenLog *log = [_place personal:[YTMUListenLog class]];
    __weak typeof(self) weakSelf = self;
    for (NSArray<YTMUTrack *> *copies in _songs) {
        UIStackView *rows = [UIStackView new];
        rows.axis = UILayoutConstraintAxisVertical;
        for (YTMUTrack *copy in copies) {
            BOOL on = [store isPicked:copy];
            UIImageView *dot = [[UIImageView alloc] initWithImage:MXSymbol(on ? @"checkmark.circle.fill" : @"circle", 22, UIImageSymbolWeightRegular)];
            dot.tintColor = on ? [UIColor whiteColor] : MXDream.tertiaryText;
            dot.contentMode = UIViewContentModeCenter;
            [dot.widthAnchor constraintEqualToConstant:26].active = YES;
            MXPicture *cover = [[MXPicture alloc] initWithSide:48 round:NO];
            [cover showSong:copy.videoId];
            UIStackView *left = [[UIStackView alloc] initWithArrangedSubviews:@[dot, cover]];
            left.alignment = UIStackViewAlignmentCenter;
            left.spacing = 12;
            MXRow *row = [[MXRow alloc] initWithPicture:left title:copy.title note:[self noteFor:copy listens:[log statsFor:copy.videoId].attended]];
            if (on) row.noteLabel.superview.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitSelected;
            row.onTap = ^{ [weakSelf pick:copy among:copies]; };
            MXTap *play = [MXTap new];
            UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(@"play.fill", 16, UIImageSymbolWeightSemibold)];
            icon.contentMode = UIViewContentModeCenter;
            icon.tintColor = MXDream.text;
            [play hold:icon top:0 side:0 bottom:0];
            [play.widthAnchor constraintEqualToConstant:44].active = YES;
            [play.heightAnchor constraintEqualToConstant:44].active = YES;
            play.accessibilityLabel = [@"Play " stringByAppendingString:copy.title ?: @""];
            play.onTap = ^{ [MXStudioViewController play:@[copy] at:0 from:weakSelf]; };
            row.end = play;
            [rows addArrangedSubview:row];
        }
        UIView *card = [UIView new];
        card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        card.layer.cornerRadius = 12;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        MXFill(rows, card, 4, 0, 4);
        [self.stack addArrangedSubview:MXInset(card, 0, 16, 10)];
    }
}

// "Luna Park · Video · 3:45 · Liked · played 12 times"
- (NSString *)noteFor:(YTMUTrack *)copy listens:(NSUInteger)listens {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (copy.artist.length) [parts addObject:copy.artist];
    if ([copy.kind isEqualToString:@"video"]) [parts addObject:@"Video"];
    if (copy.duration) [parts addObject:[NSString stringWithFormat:@"%lu:%02lu", (unsigned long)(copy.duration / 60), (unsigned long)(copy.duration % 60)]];
    if ([copy.source isEqualToString:@"liked"]) [parts addObject:@"Liked"];
    if (listens) [parts addObject:YTMUPlayedNote(listens)];
    return [parts componentsJoinedByString:@" · "];
}

- (void)pick:(YTMUTrack *)copy among:(NSArray<YTMUTrack *> *)copies {
    [[YTMUFeatureStore shared] pick:copy among:copies];
    [self rebuild];
    MXShelfRefresh();
}

@end
