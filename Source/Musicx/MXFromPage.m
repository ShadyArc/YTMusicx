#import "MXStartPages.h"
#import "MXDreamUI.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUFromPlaylist.h"
#import "../AIPlaylist/YTMUInnerTube.h"

// "A playlist": their playlists, and what to make of the one they pick. Here it's only read; saving is up to them (MXStudioSave).

@implementation MXMinePage {
    YTMUAccountPlace *_place;
}

- (instancetype)initForAccount:(YTMUAccountPlace *)place {
    if ((self = [super initWithTitle:@"Pick a playlist" groups:nil])) {
        _place = place;
        self.hint = @"Search your playlists";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self load];
}

- (void)load {
    self.groups = nil;
    YTMUAccountPlace *place = _place;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSDictionary<NSString *, id> *> *all = MXTheirPlaylists(place, &error);
        NSMutableArray<MXPick *> *picks = [NSMutableArray array];
        for (NSDictionary *p in all) {
            MXPick *pick = [MXPick new];
            pick.title = p[@"title"];
            pick.picture = p[@"picture"] ?: @"";
            pick.note = p[@"songs"] ? YTMUCounted([p[@"songs"] unsignedIntegerValue], @"song", @"songs") : nil;
            pick.value = p;
            [picks addObject:pick];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MXMinePage *me = weakSelf;
            if (!me || place != [YTMUAccount shared].place) return;
            if (!all) [me say:error.localizedDescription ?: @"Your playlists couldn't be read." button:@"Try again" then:^{ [weakSelf load]; }];
            else if (!picks.count) [me say:@"There are no playlists in your library yet." button:nil then:nil];
            else {
                me.onPick = ^(MXPick *pick) {
                    [weakSelf.view endEditing:YES];
                    [weakSelf.navigationController pushViewController:[[MXFromPage alloc] initWithPlaylist:pick.value for:place] animated:YES];
                };
                me.groups = @[@[@"", picks]];
            }
        });
    });
}

@end

#pragma mark - What to take out

@interface MXCleanPage : MXMakePage
- (instancetype)initWith:(YTMUFromPlaylist *)from drops:(NSArray<YTMUSongToDrop *> *)drops then:(void (^)(NSArray<YTMUSongToDrop *> *))then;
@end

@implementation MXCleanPage {
    YTMUFromPlaylist *_from;
    NSArray<YTMUSongToDrop *> *_drops;
    NSMutableIndexSet *_picked;
    void (^_then)(NSArray<YTMUSongToDrop *> *);
}

- (instancetype)initWith:(YTMUFromPlaylist *)from drops:(NSArray<YTMUSongToDrop *> *)drops then:(void (^)(NSArray<YTMUSongToDrop *> *))then {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _from = from;
        _drops = [drops copy];
        _picked = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, drops.count)];
        _then = [then copy];
        self.title = @"Clean it up";
    }
    return self;
}

- (NSString *)goTitle { return [NSString stringWithFormat:@"Leave out %@", YTMUCounted(_picked.count, @"song", @"songs")]; }

- (void)fill {
    UILabel *head = MXLabel([NSString stringWithFormat:@"%@. Untick what should stay.", [YTMUFromPlaylist lineFor:_drops]], 15, UIFontWeightRegular, MXDream.secondaryText);
    [self.stack addArrangedSubview:MXInset(head, 8, 16, 12)];
    for (NSUInteger i = 0; i < _drops.count; i++) {
        MXPicture *cover = [[MXPicture alloc] initWithSide:48 round:NO];
        [cover showSong:_drops[i].song.videoId];
        MXRow *row = [[MXRow alloc] initWithPicture:cover title:_drops[i].song.title note:_drops[i].why];
        UIImageView *tick = [UIImageView new];
        tick.contentMode = UIViewContentModeCenter;
        [self tick:tick row:row on:YES];
        row.end = tick;
        __weak typeof(self) weakSelf = self;
        __weak MXRow *weakRow = row;
        __weak UIImageView *weakTick = tick;
        row.onTap = ^{ [weakSelf toggle:i tick:weakTick row:weakRow]; };
        [self.stack addArrangedSubview:row];
    }
}

- (void)tick:(UIImageView *)tick row:(MXRow *)row on:(BOOL)on {
    tick.image = MXSymbol(on ? @"checkmark.circle.fill" : @"circle", 22, UIImageSymbolWeightRegular);
    tick.tintColor = on ? [UIColor whiteColor] : MXDream.tertiaryText;
    tick.isAccessibilityElement = YES;
    tick.accessibilityLabel = on ? @"Goes" : @"Stays";
}

- (void)toggle:(NSUInteger)i tick:(UIImageView *)tick row:(MXRow *)row {
    BOOL on = ![_picked containsIndex:i];
    if (on) [_picked addIndex:i]; else [_picked removeIndex:i];
    [self tick:tick row:row on:on];
    ((MXGradientButton *)self.go).title = self.goTitle;
    self.go.enabled = _picked.count > 0;
}

- (void)colourChanged { MXStyleBar(self); } // what's ticked stays as it is

- (void)make { if (_picked.count) _then([_drops objectsAtIndexes:_picked]); }

@end

#pragma mark - One of them

@implementation MXFromPage {
    NSDictionary<NSString *, id> *_playlist;
    YTMUAccountPlace *_place;
    BOOL _made; // by Musicx
    YTMUFromPlaylist *_from; // nil until its songs are read
    NSArray<YTMUTrack *> *_all; // those, repeats too
    NSArray<YTMUSongToDrop *> *_drops;
    NSString *_problem;
    NSUInteger _read;
    UILabel *_about;
}

- (instancetype)initWithPlaylist:(NSDictionary<NSString *, id> *)playlist for:(YTMUAccountPlace *)place {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _playlist = [playlist copy];
        _place = place;
        _made = [[YTMUInnerTube madePlaylistsIn:place] containsObject:playlist[@"id"]];
        self.title = playlist[@"title"];
    }
    return self;
}

- (BOOL)asks { return NO; }

- (void)viewDidLoad {
    [super viewDidLoad];
    [self load];
}

- (void)load {
    _problem = nil;
    _read = 0;
    [self rebuild];
    NSString *listId = _playlist[@"id"], *name = _playlist[@"title"];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<YTMUTrack *> *songs = [YTMUInnerTube songsOfPlaylist:listId page:^(NSUInteger count) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf haveRead:count]; });
        } error:&error];
        YTMUFromPlaylist *from = songs ? [[YTMUFromPlaylist alloc] initWithName:name songs:songs] : nil;
        NSArray *drops = [from toCleanUp];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXFromPage *me = weakSelf;
            if (!me) return;
            me->_from = from;
            me->_all = songs;
            me->_drops = drops;
            me->_problem = from ? nil : error.localizedDescription ?: @"Its songs couldn't be read.";
            [me rebuild];
        });
    });
}

- (void)haveRead:(NSUInteger)count {
    _read = count;
    if (!_from) _about.text = [self about];
}

- (NSString *)about {
    if (_problem) return _problem;
    if (_from) return _from.songs.count ? YTMUCounted(_from.songs.count, @"song", @"songs") : @"There are no songs in it";
    return _read ? [NSString stringWithFormat:@"Reading its songs… %lu", (unsigned long)_read] : @"Reading its songs…";
}

- (void)fill {
    MXPicture *cover = [[MXPicture alloc] initWithSide:150 round:NO];
    cover.layer.cornerRadius = 8;
    [cover showLink:_playlist[@"picture"]];
    UILabel *name = MXLabel(_playlist[@"title"], 26, UIFontWeightBold, MXDream.text);
    name.textAlignment = NSTextAlignmentCenter;
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    _about = MXLabel([self about], 14.5, UIFontWeightRegular, MXDream.secondaryText);
    _about.textAlignment = NSTextAlignmentCenter;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[cover, name, _about]];
    head.axis = UILayoutConstraintAxisVertical;
    head.alignment = UIStackViewAlignmentCenter;
    head.spacing = 4;
    [head setCustomSpacing:14 afterView:cover];
    [self.stack addArrangedSubview:MXInset(head, 4, 24, 16)];

    __weak typeof(self) weakSelf = self;
    if (_problem) {
        [self.stack addArrangedSubview:MXInset(MXButton(@"Try again", nil, NO, 48, ^{ [weakSelf load]; }), 0, 16, 0)];
        return;
    }
    NSString *line = [YTMUFromPlaylist lineFor:_drops];
    if (line) line = [[line substringToIndex:1].uppercaseString stringByAppendingString:[line substringFromIndex:1]];
    [self line:@"text.badge.plus" title:@"Add more like it" note:@"Finds songs with the same feel" tap:^{ [weakSelf grow]; }];
    [self line:@"plus.square.on.square" title:@"Make a twin" note:@"Same feel, all different songs" tap:^{ [weakSelf make:YTMUFromTwin more:0 of:nil]; }];
    [self line:@"wand.and.stars" title:@"Clean it up" note:line ?: (_from ? @"No repeats, and nothing you always skip" : @"Repeats, and songs you always skip") tap:^{ [weakSelf clean]; }];
    [self line:@"waveform.path.ecg" title:@"Put it in a better order" note:@"Neighbours that mix well" tap:^{ [weakSelf make:YTMUFromOrder more:0 of:nil]; }];
    [self line:@"bubble.left" title:@"Tell me what to change" note:@"“Take out the sad ones”" tap:^{ [weakSelf change]; }];
    UILabel *safe = MXLabel(@"Your playlist stays as it is while you try things. At the end you can update it, or save a copy.", 14, UIFontWeightRegular, MXDream.secondaryText);
    [self.stack addArrangedSubview:MXInset(MXCard(safe), 16, 0, 0)];
}

// Quiet until its songs are there.
- (void)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note tap:(void (^)(void))tap {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    row.enabled = _from.songs.count > 0;
    if (!row.enabled) row.alpha = 0.45;
    [self.stack addArrangedSubview:row];
}

- (void)make:(YTMUFromAct)act more:(NSUInteger)more of:(YTMUFromPlaylist *)from {
    [self go:[from ?: _from start:act more:more]];
}

- (void)go:(YTMUStart *)start {
    if (!start) return;
    YTMUMadeLists *made = [_place personal:[YTMUMadeLists class]];
    if (start.act == YTMUFromTwin) start.title = [made nameFor:start.title];
    else {
        // It's still this one: saving can bring it up to date.
        YTMUMadeList *list = [[made listFor:_playlist[@"id"]] copy] ?: [YTMUMadeList new];
        list.playlistId = _playlist[@"id"];
        list.title = _playlist[@"title"];
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (YTMUTrack *t in _all) if (t.videoId.length) [ids addObject:t.videoId];
        list.ids = ids;
        list.theirs = !_made;
        start.list = list;
    }
    [MXStudioViewController make:start from:self];
}

- (void)grow {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"How many more?" text:@"They go in where they fit best."];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *n in @[@10, @20, @30, @50])
        [sheet add:[NSString stringWithFormat:@"%@ songs", n] note:nil symbol:nil then:^{ [weakSelf make:YTMUFromGrow more:n.unsignedIntegerValue of:nil]; }];
    [sheet showFrom:self];
}

- (void)clean {
    if (!_drops.count) { [MXToast show:@"Nothing to clean up: no repeats, and nothing you always skip" in:self.view]; return; }
    YTMUFromPlaylist *from = _from;
    __weak typeof(self) weakSelf = self;
    MXCleanPage *page = [[MXCleanPage alloc] initWith:from drops:_drops then:^(NSArray<YTMUSongToDrop *> *drops) {
        YTMUFromPlaylist *left = [from without:drops];
        if (left.songs.count) [weakSelf make:YTMUFromOpen more:0 of:left];
    }];
    [self.navigationController pushViewController:page animated:YES];
}

- (void)change {
    YTMUStart *start = [_from start:YTMUFromOpen more:0];
    start.asks = YES;
    [self go:start];
}

@end
