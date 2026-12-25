#import "MXListeningTab.h"
#import "MXDreamUI.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUArtistNames.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUTaste.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

@implementation MXArtistPage {
    NSString *_name;
    YTMUAccountPlace *_place;
    // Once counted.
    NSArray<YTMUTrack *> *_songs;
    NSString *_about;
    NSArray<MXPick *> *_others; // to blend with, most listened first
    UILabel *_leaningNote;
}

- (instancetype)initWithArtist:(NSString *)name {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _name = [name copy];
        _place = [YTMUAccount shared].place;
        self.title = name;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self count];
}

- (void)count {
    YTMUAccountPlace *place = _place;
    NSString *name = _name;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUListening *l = [(YTMUListenLog *)[place personal:[YTMUListenLog class]] listening];
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        NSArray<YTMUTrack *> *tracks = [library hasSavedCopy] ? [library load:nil] : nil;
        NSArray<YTMUTrack *> *songs = [l songsSince:0 by:name limit:10];
        NSString *since = [l noteFor:YTMUPeriodAll];
        NSString *about = YTMUArtistNote([l listensTo:name since:0], [since hasPrefix:@"Since"] ? since : nil, [YTMUArtistNames songs:tracks by:name].count);
        // Everyone else they listen to, then those only in their library.
        NSMutableArray<MXPick *> *others = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet setWithObject:[YTMUVibeInterpreter normalizedName:name]];
        void (^add)(NSString *, NSString *) = ^(NSString *artist, NSString *note) {
            NSString *n = [YTMUVibeInterpreter normalizedName:artist];
            if (!n.length || [seen containsObject:n]) return;
            [seen addObject:n];
            [others addObject:[MXPick artist:artist note:note song:nil]];
        };
        for (NSArray *a in [l artistsSince:0 limit:500]) add(a[0], YTMUCounted([a[1] unsignedIntegerValue], @"listen", @"listens"));
        for (YTMUTrack *t in tracks) if (others.count < 1500) add([YTMUArtistNames partsOf:t.artist].lastObject ? t.artist : nil, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            MXArtistPage *me = weakSelf;
            if (!me) return;
            me->_songs = songs;
            me->_about = about;
            me->_others = others;
            [me rebuild];
        });
    });
}

- (void)fill {
    MXPicture *face = [[MXPicture alloc] initWithSide:128 round:YES];
    [face showArtist:_name song:_songs.firstObject.videoId];
    UILabel *name = MXLabel(_name, 24, UIFontWeightHeavy, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    UILabel *about = MXLabel(_about.length ? _about : @" ", 14, UIFontWeightRegular, MXDream.secondaryText);
    name.textAlignment = about.textAlignment = NSTextAlignmentCenter;
    UIStackView *hero = [[UIStackView alloc] initWithArrangedSubviews:@[face, name, about]];
    hero.axis = UILayoutConstraintAxisVertical;
    hero.alignment = UIStackViewAlignmentCenter;
    hero.spacing = 4;
    [hero setCustomSpacing:14 afterView:face];
    [self.stack addArrangedSubview:MXInset(hero, 6, 32, 0)];

    UILabel *part = MXLabel(@"In your playlists", 15, UIFontWeightSemibold, MXDream.text);
    [self.stack addArrangedSubview:MXInset(part, 22, 20, 10)];
    MXSegments *often = [[MXSegments alloc] initWithItems:@[@"Never", @"Less", @"Normal", @"More"] solid:YES];
    YTMUTaste *taste = [_place personal:[YTMUTaste class]];
    YTMULeaning leaning = [taste leaningOf:[YTMUTaste keyForArtist:_name]];
    often.selectedIndex = leaning + 2;
    [often addTarget:self action:@selector(leaningPicked:) forControlEvents:UIControlEventValueChanged];
    [self.stack addArrangedSubview:MXInset(often, 0, 16, 0)];
    _leaningNote = MXLabel(YTMULeaningNote(leaning), 14, UIFontWeightRegular, MXDream.secondaryText);
    [self.stack addArrangedSubview:MXInset(_leaningNote, 9, 20, 0)];

    [self.stack addArrangedSubview:MXSectionHead(@"Make something", nil, nil)];
    __weak typeof(self) weakSelf = self;
    YTMUStart *best = [YTMUStart bestOf:_name], *alike = [YTMUStart alike:_name];
    [self line:@"music.note.list" title:[NSString stringWithFormat:@"The best of %@, for you", _name] note:best.note tap:^{ [MXStudioViewController make:best from:weakSelf]; }];
    [self line:@"person.2" title:alike.name note:alike.note tap:^{ [MXStudioViewController make:alike from:weakSelf]; }];
    [self line:@"circle.lefthalf.fill" title:@"Blend with another artist" note:nil tap:^{ [weakSelf blend]; }];

    if (!_songs.count) return;
    [self.stack addArrangedSubview:MXSectionHead(@"You play these most", nil, nil)];
    for (NSUInteger i = 0; i < _songs.count; i++) {
        NSString *played = YTMUPlayedNote(_songs[i].playCount);
        played = [[played substringToIndex:1].uppercaseString stringByAppendingString:[played substringFromIndex:1]];
        [self.stack addArrangedSubview:MXSongRow(self, _songs, i, played, ^{ [weakSelf count]; })];
    }
}

- (void)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note tap:(void (^)(void))tap {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    [self.stack addArrangedSubview:row];
}

- (void)leaningPicked:(MXSegments *)often {
    YTMULeaning leaning = (YTMULeaning)(often.selectedIndex - 2);
    [(YTMUTaste *)[_place personal:[YTMUTaste class]] set:leaning for:[YTMUTaste keyForArtist:_name] name:_name];
    _leaningNote.text = YTMULeaningNote(leaning);
}

- (void)blend {
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:[NSString stringWithFormat:@"Blend %@ with", _name] groups:@[@[@"", _others ?: @[]]]];
    page.hint = @"Search or type an artist";
    page.typed = YES;
    NSString *name = _name;
    __weak MXPickPage *weakPage = page;
    page.onPick = ^(MXPick *pick) { [MXStudioViewController make:[YTMUStart blendOf:name with:pick.title] from:weakPage]; };
    [self.navigationController pushViewController:page animated:YES];
}

@end
