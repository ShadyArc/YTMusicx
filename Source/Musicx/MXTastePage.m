#import "MXListeningTab.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUTaste.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

@implementation MXTastePage {
    YTMUAccountPlace *_place;
    YTMUTaste *_taste;
    NSArray<YTMUTasteFact *> *_facts; // nil until worked out
}

- (NSString *)title { return @"Your taste"; }
- (BOOL)titled { return YES; }

- (void)viewDidLoad {
    _place = [YTMUAccount shared].place;
    _taste = [_place personal:[YTMUTaste class]];
    [super viewDidLoad];
    YTMUAccountPlace *place = _place;
    YTMUTaste *taste = _taste;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        NSArray *tracks = [library hasSavedCopy] ? [library load:nil] : nil;
        NSArray<YTMUTasteFact *> *facts = [taste factsWith:[tracks valueForKey:@"videoId"] ?: @[]];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXTastePage *me = weakSelf;
            if (!me) return;
            me->_facts = facts ?: @[];
            [me rebuild];
        });
    });
}

- (void)fill {
    NSString *what = !_facts ? @"Working out what you like…"
                   : _facts.count ? @"Musicx worked this out from what you play. Change anything that's wrong."
                   : @"Musicx doesn't know your taste yet. Play some music, or add what you never want to hear.";
    [self.stack addArrangedSubview:MXInset(MXLabel(what, 15, UIFontWeightRegular, MXDream.secondaryText), 4, 16, 0)];
    if (!_facts) return;

    // What they set themselves is there too, also when it's no longer among what they play.
    NSMutableArray<NSArray *> *music = [NSMutableArray array], *feels = [NSMutableArray array], *artists = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (YTMUTasteFact *f in _facts) {
        [seen addObject:f.key];
        [[f.key hasPrefix:@"f:"] ? feels : music addObject:@[f.key, f.name, f.note ?: @""]];
    }
    for (NSString *key in _taste.leaningKeys) {
        if ([seen containsObject:key]) continue;
        [[key hasPrefix:@"a:"] ? artists : [key hasPrefix:@"f:"] ? feels : music addObject:@[key, [_taste nameOf:key], @"Set by you"]];
    }
    [self lines:music under:@"Kinds of music"];
    [self lines:feels under:@"Feel"];
    [self lines:artists under:@"Artists"];

    __weak typeof(self) weakSelf = self;
    [self.stack addArrangedSubview:MXSectionHead(@"Never play", @"Add", ^{ [weakSelf add]; })];
    NSArray<YTMUNever *> *never = _taste.never;
    if (never.count) {
        NSMutableArray<UIView *> *chips = [NSMutableArray array];
        for (YTMUNever *n in never) {
            MXTap *chip = [MXTap new];
            UILabel *name = MXLabel(n.name, 14, UIFontWeightSemibold, MXDream.text);
            name.numberOfLines = 1;
            UIImageView *x = [[UIImageView alloc] initWithImage:MXSymbol(@"xmark", 11, UIImageSymbolWeightBold)];
            x.tintColor = MXDream.secondaryText;
            [x setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [x setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[name, x]];
            in.spacing = 8;
            in.alignment = UIStackViewAlignmentCenter;
            [chip hold:in top:9 side:13 bottom:9];
            chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
            chip.layer.cornerRadius = 8;
            chip.accessibilityLabel = [NSString stringWithFormat:@"Allow %@ again", n.name];
            chip.onTap = ^{
                MXTastePage *me = weakSelf;
                if (!me) return;
                [me->_taste allow:n];
                [me rebuild];
                [MXToast show:[n.name stringByAppendingString:@" can be in new playlists again"] in:me.view];
            };
            [chips addObject:chip];
        }
        [self.stack addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:chips], 2, 16, 4)];
    } else {
        [self.stack addArrangedSubview:MXInset(MXLabel(@"An artist, a song, a kind of music, or anything you can say, like “sped-up versions”.", 14, UIFontWeightRegular, MXDream.secondaryText), 0, 16, 4)];
    }

    if (!_taste.leaningKeys.count) return;
    MXRow *back = [[MXRow alloc] initWithSymbol:@"arrow.uturn.backward" title:@"Go back to what it worked out" note:never.count ? @"What you never want to hear stays" : nil];
    back.onTap = ^{
        MXTastePage *me = weakSelf;
        if (!me) return;
        [me->_taste goBack];
        [me rebuild];
        [MXToast show:@"Back to what you play" in:me.view];
    };
    [self.stack addArrangedSubview:MXInset(back, 14, 0, 0)];
}

- (void)lines:(NSArray<NSArray *> *)lines under:(NSString *)title {
    if (!lines.count) return;
    [self.stack addArrangedSubview:MXSectionHead(title, nil, nil)];
    for (NSArray *l in lines) {
        NSString *key = l[0], *name = l[1];
        YTMULeaning leaning = [_taste leaningOf:key];
        MXRow *row = [[MXRow alloc] initWithPicture:nil title:name note:leaning == YTMULeaningNever ? @"Never played, see below" : l[2]];
        MXSegments *often = [[MXSegments alloc] initWithItems:@[@"Less", @"Normal", @"More"] solid:YES];
        [often.widthAnchor constraintEqualToConstant:186].active = YES;
        often.selectedIndex = leaning == YTMULeaningNever ? -1 : leaning + 1;
        often.accessibilityIdentifier = key;
        for (UIView *b in often.subviews.firstObject.subviews) b.accessibilityHint = name; // whose choice it is
        [often addTarget:self action:@selector(leaningPicked:) forControlEvents:UIControlEventValueChanged];
        row.end = often;
        [self.stack addArrangedSubview:row];
    }
}

- (void)leaningPicked:(MXSegments *)often {
    NSString *key = often.accessibilityIdentifier;
    BOOL was = [_taste leaningOf:key] == YTMULeaningNever;
    BOOL any = _taste.leaningKeys.count > 0;
    [_taste set:(YTMULeaning)(often.selectedIndex - 1) for:key name:[_taste nameOf:key]];
    // Only when something else on the page changes with it: the list below, or the way back.
    if (was || any != (_taste.leaningKeys.count > 0)) [self rebuild];
}

#pragma mark - Never play

- (void)add {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Never play" text:@"Not in any new playlist, unless you ask for it by name."];
    __weak typeof(self) weakSelf = self;
    [sheet add:@"An artist" note:nil symbol:@"person" then:^{ [weakSelf pickMusic:YES]; }];
    [sheet add:@"A song" note:nil symbol:@"music.note" then:^{ [weakSelf pickMusic:NO]; }];
    [sheet add:@"A kind of music" note:nil symbol:@"guitars" then:^{ [weakSelf pickKind]; }];
    [sheet add:@"Say it" note:@"“No songs with kids singing”" symbol:@"text.bubble" then:^{ [weakSelf sayIt:nil why:nil]; }];
    [sheet showFrom:self];
}

- (void)added:(NSString *)name {
    [self.navigationController popToViewController:self animated:YES];
    [self rebuild];
    [MXToast show:[NSString stringWithFormat:@"%@: not in any new playlist", name] in:self.view];
}

// What they played and what's in their library.
- (void)pickMusic:(BOOL)artists {
    YTMUAccountPlace *place = _place;
    YTMUTaste *taste = _taste;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUListenLog *log = [place personal:[YTMUListenLog class]];
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        NSArray<YTMUTrack *> *tracks = [library hasSavedCopy] ? [library load:nil] : nil;
        NSMutableArray<MXPick *> *picks = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        if (artists) {
            void (^take)(NSString *, NSString *) = ^(NSString *name, NSString *note) {
                NSString *n = [YTMUVibeInterpreter normalizedName:name ?: @""];
                if (!n.length || [seen containsObject:n]) return;
                [seen addObject:n];
                [picks addObject:[MXPick artist:name note:note song:nil]];
            };
            for (NSArray *a in [[log listening] artistsSince:0 limit:500]) take(a[0], YTMUCounted([a[1] unsignedIntegerValue], @"listen", @"listens"));
            for (YTMUTrack *t in tracks) take(t.artist, nil);
        } else {
            for (NSArray<YTMUTrack *> *from in @[[log playedTracks] ?: @[], tracks ?: @[]]) for (YTMUTrack *t in from) {
                if (!t.videoId.length || !t.title.length || [seen containsObject:t.videoId]) continue;
                [seen addObject:t.videoId];
                [picks addObject:[MXPick song:t note:nil]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MXPickPage *page = [[MXPickPage alloc] initWithTitle:artists ? @"Never play an artist" : @"Never play a song" groups:@[@[@"", picks]]];
            page.hint = artists ? @"Search or type an artist" : @"Search your songs";
            page.typed = artists;
            page.onPick = ^(MXPick *pick) {
                if (artists) [taste set:YTMULeaningNever for:[YTMUTaste keyForArtist:pick.title] name:pick.title];
                else [taste neverPlaySong:pick.value];
                [weakSelf added:pick.title];
            };
            [weakSelf.navigationController pushViewController:page animated:YES];
        });
    });
}

- (void)pickKind {
    NSMutableArray<MXPick *> *theirs = [NSMutableArray array], *rest = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (YTMUTasteFact *f in _facts) {
        if ([f.key hasPrefix:@"f:"]) continue;
        MXPick *p = [MXPick new];
        p.title = f.name; p.note = f.note; p.value = f.key;
        [seen addObject:f.key];
        [theirs addObject:p];
    }
    for (NSString *key in [YTMUTasteFacts kinds]) {
        if ([seen containsObject:key]) continue;
        MXPick *p = [MXPick new];
        p.title = [YTMUTasteFacts nameOf:key]; p.value = key;
        [rest addObject:p];
    }
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Never play a kind of music" groups:theirs.count ? @[@[@"You play", theirs], @[@"The rest", rest]] : @[@[@"", rest]]];
    page.hint = @"Search";
    YTMUTaste *taste = _taste;
    __weak typeof(self) weakSelf = self;
    page.onPick = ^(MXPick *pick) {
        [taste set:YTMULeaningNever for:pick.value name:pick.title];
        [weakSelf added:pick.title];
    };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)sayIt:(NSString *)words why:(NSString *)why {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"What do you never want to hear?" message:why preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = words;
        f.placeholder = @"Sped-up versions";
        f.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        MXTastePage *me = weakSelf;
        if (!me) return;
        NSString *said = weakAlert.textFields.firstObject.text;
        NSString *no = [me->_taste neverPlay:said];
        if (no) { [me sayIt:said why:no]; return; } // what's wrong with it, and the words to change
        [me rebuild];
        [MXToast show:@"Not in any new playlist from now on" in:me.view];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
