#import "MXStudioPrivate.h"
#import "MXCardSheet.h"
#import "MXChips.h"
#import "MXFormSheet.h"
#import "MXPlayer.h"
#import "MXStartPages.h"
#import "../AIPlaylist/YTMULibrary.h"

// The quick way to music: Play now, and cards of what they listen to, each a tap from playing or from
// being a list. MXDeck works them out; here they're shown and answered.

static NSTimeInterval Now(void) { return [NSDate date].timeIntervalSince1970; }

static NSString *SignatureOf(NSArray<YTMUCardRow *> *rows) {
    NSMutableString *all = [NSMutableString string];
    for (YTMUCardRow *r in rows) for (YTMUCard *c in r.cards) [all appendFormat:@"%@|%@|%@|%@\n", r.key, c.key, c.name, c.note];
    return all;
}

@implementation MXStudioViewController (Cards)

#pragma mark - What's there

- (UIView *)buildPlayNow {
    __weak typeof(self) weakSelf = self;
    self.playDisc = MXPlayDisc(40, nil, nil);
    UILabel *name = MXLabel(@"Play now", 20, UIFontWeightBold, MXDream.night);
    self.playNote = MXLabel(nil, 14.5, UIFontWeightMedium, [UIColor colorWithWhite:0 alpha:0.66]);
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, self.playNote]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 1;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[self.playDisc, texts]];
    line.spacing = 10;
    line.alignment = UIStackViewAlignmentCenter;
    self.playNow = [MXTap new];
    self.playNow.backgroundColor = [UIColor whiteColor];
    self.playNow.layer.cornerRadius = 16;
    self.playNow.layer.cornerCurve = kCACornerCurveContinuous;
    [self.playNow hold:line top:12 side:14 bottom:12];
    [self.playNow.heightAnchor constraintGreaterThanOrEqualToConstant:74].active = YES;
    self.playNow.accessibilityHint = @"Plays right away. Nothing is saved";
    self.playNow.onTap = ^{ [weakSelf playCard:nil]; };
    [self showPlayNow];
    return self.playNow;
}

- (void)showPlayNow {
    self.playNote.text = [@"Your songs for " stringByAppendingString:[YTMUStart whenAt:Now()]];
    self.playNow.accessibilityLabel = [@"Play now. " stringByAppendingString:self.playNote.text];
}

- (UIView *)buildMixRow {
    __weak typeof(self) weakSelf = self;
    self.mixRow = [[MXRow alloc] initWithSymbol:@"slider.horizontal.3" title:@"Pick and mix" note:@"Kind, feel, singing, length. No typing."];
    [self.mixRow showArrow];
    self.mixRow.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    self.mixRow.layer.cornerRadius = 14;
    self.mixRow.layer.cornerCurve = kCACornerCurveContinuous;
    self.mixRow.onTap = ^{ [weakSelf change:nil songs:NO from:weakSelf]; };
    return self.mixRow;
}

- (UIView *)buildDeck {
    __weak typeof(self) weakSelf = self;
    self.deckView = [MXDeckView new];
    self.deckView.onPlay = ^(YTMUCard *c) { [weakSelf playCard:c]; };
    self.deckView.onOpen = ^(YTMUCard *c) { [weakSelf openCard:c from:weakSelf]; };
    self.deckView.onMore = ^(YTMUCard *c) { [weakSelf moreOf:c from:weakSelf]; };
    self.deckView.onNew = ^{ [weakSelf newOnes]; };
    self.deckView.onAgain = ^{ [[MXDeck shared] refresh]; };
    self.deckView.onAll = ^(YTMUCardRow *r) { [weakSelf openRow:r]; };
    BOOL dice = [UIImage systemImageNamed:@"dice"] != nil;
    MXFlow *surprise = [[MXFlow alloc] initWithViews:@[MXChip(@"Surprise me", dice ? @"dice" : @"shuffle", NO, ^{ [weakSelf surprise]; })]];
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[self.deckView, surprise]];
    all.axis = UILayoutConstraintAxisVertical;
    all.spacing = 16;
    [self showDeck];
    return all;
}

- (void)showDeck {
    if (!self.deckView) return;
    MXDeck *deck = [MXDeck shared];
    BOOL in = [YTMUAccount shared].place.name != nil;
    self.cards = deck.cards;
    for (UIView *v in @[self.playNow, self.mixRow]) if (v.hidden == in) v.hidden = !in;
    NSArray<YTMUCardRow *> *rows = in ? deck.cards.rows : nil;
    if (rows.count) {
        NSString *now = SignatureOf(rows);
        if (![now isEqualToString:self.deckShown]) [self.deckView show:rows];
        self.deckShown = now;
        BOOL theirs = NO;
        for (YTMUCardRow *r in rows) theirs = theirs || ![r.key isEqualToString:@"doing"];
        [self.deckView say:self.deckBefore ? @"Getting others…" : theirs || deck.working ? nil : @"Like a few songs, and cards made for you show up here." button:nil];
        if (self.deckBefore && !deck.working && !deck.reading) {
            BOOL same = [self.deckBefore isEqualToString:now];
            self.deckBefore = nil;
            [self.deckView say:same ? @"Those are all for now. As you listen, there will be others." : nil button:nil];
        }
        if (self.view.window && self.state == MXStudioStateCompose && ![now isEqualToString:self.deckSeen]) {
            self.deckSeen = now;
            NSMutableArray<YTMUCard *> *all = [NSMutableArray array];
            for (YTMUCardRow *r in rows) [all addObjectsFromArray:r.cards];
            [deck.cards shown:all];
        }
        MXCardsPage *page = self.cardsPage;
        for (YTMUCardRow *r in page ? rows : @[]) if ([r.key isEqualToString:page.key]) [page show:r];
    } else {
        self.deckShown = nil;
        if (in && deck.reading) [self.deckView wait:@"Reading your music…"];
        else if (in && deck.working) [self.deckView wait:@"Getting your cards ready…"];
        else {
            [self.deckView show:@[]];
            [self.deckView say:!in ? nil : deck.problem ?: deck.noMusic ? @"Like a few songs, and cards made for you show up here." : nil button:deck.problem ? @"Try again" : nil];
        }
    }
    BOOL nothing = !in || (!rows.count && !deck.reading && !deck.working && !deck.problem && !deck.noMusic);
    if (self.deckView.hidden != nothing) self.deckView.hidden = nothing;
    if (self.ideaHolder.hidden != (rows.count > 0)) self.ideaHolder.hidden = rows.count > 0;
}

- (void)deckChanged:(NSNotification *)note {
    MXDeck *deck = [MXDeck shared];
    if (note.object && note.object != deck) return; // another account's
    [self showDeck];
    void (^then)(void) = self.whenRead;
    if (!then || deck.reading) return;
    self.whenRead = nil;
    if (!deck.problem) { then(); return; }
    [self stopTurning];
    [MXDream warning];
    [MXToast show:deck.problem in:[self seen]];
}

- (void)cardsOnScreen:(BOOL)on { [MXDeck shared].cards.onScreen = on; }

- (void)forgetCards {
    [self stopTurning];
    self.cards.onScreen = NO;
    self.deckShown = self.deckSeen = self.deckBefore = nil;
    [self showPlayNow];
    [self showDeck];
    if (self.view.window && self.state == MXStudioStateCompose) [self cardsOnScreen:YES];
    [[MXDeck shared] refresh];
}

- (void)newOnes {
    self.deckBefore = self.deckShown;
    [[MXDeck shared] newOnes];
    [self showDeck];
}

- (void)openRow:(YTMUCardRow *)row {
    __weak typeof(self) weakSelf = self;
    MXCardsPage *page = [[MXCardsPage alloc] initWithRow:row];
    __weak MXCardsPage *weakPage = page;
    page.onPlay = ^(YTMUCard *c) { [weakSelf playCard:c]; };
    page.onOpen = ^(YTMUCard *c) { [weakSelf openCard:c from:weakPage]; };
    page.onMore = ^(YTMUCard *c) { [weakSelf moreOf:c from:weakPage]; };
    self.cardsPage = page;
    [MXStartNav open:page from:self];
}

// What's in front now: a page over this screen, or this one.
- (UIView *)seen {
    UIViewController *over = self.presentedViewController;
    if ([over isKindOfClass:[UINavigationController class]]) over = ((UINavigationController *)over).topViewController;
    return over.view.window && !over.isBeingDismissed ? over.view : self.view;
}

#pragma mark - ▶

- (void)turn:(NSString *)key {
    MXTurn(self.playDisc, [key isEqualToString:@"now"]);
    self.deckView.turning = self.cardsPage.turning = key;
    self.pickerPage.turning = key != nil;
}

- (void)stopTurning {
    self.playTurn++;
    self.whenRead = nil;
    [self turn:nil];
}

- (void)playCard:(YTMUCard *)card { [self playCard:card waited:NO]; }

- (void)playCard:(YTMUCard *)card waited:(BOOL)waited {
    if (self.busy) return;
    [self stopTurning]; // the last one they tap plays
    NSUInteger turn = self.playTurn;
    __weak typeof(self) weakSelf = self;
    if (card.fresh) { // songs to be found first: that shows, and then it plays by itself
        void (^make)(void) = ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.playTurn != turn || s.busy) return;
            [s.cards tapped:card];
            s.playsWhenMade = card.name;
            [s createFor:nil start:[[MXDeck shared] startOf:card]];
        };
        if (self.presentedViewController) [self dismissViewControllerAnimated:YES completion:make]; else make();
        return;
    }
    [self turn:card ? card.key : @"now"];
    MXDeck *deck = [MXDeck shared];
    if (![[YTMULibrary shared] hasSavedCopy]) { // only the first time
        if (waited) { [self stopTurning]; [MXDream warning]; [MXToast show:@"Your songs couldn't be read just now. Try again in a moment." in:[self seen]]; return; }
        self.whenRead = ^{ [weakSelf playCard:card waited:YES]; };
        [MXToast show:@"Reading your music first. It plays as soon as that's done." in:[self seen]];
        [deck refresh];
        return;
    }
    [deck songsOf:card then:^(NSArray<YTMUTrack *> *songs) {
        MXStudioViewController *s = weakSelf;
        if (!s || s.playTurn != turn || deck != [MXDeck shared]) return;
        [s stopTurning];
        if (songs.count) { MXPlayAtOnce(songs, [s sayingOf:card songs:songs], [YTMUStart played:songs title:card ? card.name : [@"For " stringByAppendingString:[YTMUStart whenAt:Now()]] asked:[card query] ?: [s forNow:songs.count]]); return; }
        [MXDream warning];
        if (!card) { [MXToast show:@"There's nothing to play yet. Like a few songs, or say what you want to hear." in:[s seen]]; return; }
        if (s.pickerPage.view.window) { [MXToast show:@"None of your songs fit this. Below is what would bring some." in:[s seen]]; return; }
        if (s.pickerPage.navigationController) { [MXToast show:@"No songs are left to play. Put some back first." in:[s seen]]; return; }
        [s change:card songs:NO from:s.cardsPage.view.window ? s.cardsPage : s];
        [MXToast show:@"None of your songs fit this one now. You can loosen it here." in:[s seen]];
    }];
}

- (YTMUVibeQuery *)forNow:(NSUInteger)count {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.count = (NSInteger)count;
    q.countSaid = YES;
    return q;
}

// “25 songs for this afternoon”, “9 songs from “Calm”, all there are so far”.
- (NSString *)sayingOf:(YTMUCard *)card songs:(NSArray<YTMUTrack *> *)songs {
    NSUInteger n = songs.count;
    NSString *many = n == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)n];
    if (!card) return [NSString stringWithFormat:@"%@ for %@", many, [YTMUStart whenAt:Now()]];
    YTMUVibeQuery *q = [card query];
    BOOL enough = n >= 12 || card.start.songs || (q.countSaid && q.count > 0 && (NSUInteger)q.count <= n) || (q.minutes > 0 && n * 3.5 >= q.minutes * 0.8);
    return [NSString stringWithFormat:enough ? @"%@ from “%@”" : @"%@ from “%@”, all there are so far", many, card.name];
}

#pragma mark - A card's list, and the rest

- (void)openCard:(YTMUCard *)card from:(UIViewController *)page {
    [self stopTurning];
    [self.cards tapped:card];
    YTMUStart *start = [[MXDeck shared] startOf:card];
    if (page == self) [self make:start]; else [MXStudioViewController make:start from:page];
}

// Its page with every setting, or straight to the songs in it. card nil: Pick and mix.
- (void)change:(YTMUCard *)card songs:(BOOL)songs from:(UIViewController *)page {
    if (!page || page.presentedViewController) return;
    [self stopTurning];
    __weak typeof(self) weakSelf = self;
    MXPickerPage *picker = [[MXPickerPage alloc] initWithCard:card];
    __weak MXPickerPage *weakPicker = picker;
    picker.toSongs = songs;
    picker.onPlay = ^(YTMUCard *c) { [weakSelf playCard:c]; };
    picker.onStop = ^{ [weakSelf stopTurning]; };
    picker.onMake = ^(YTMUStart *start) { [MXStudioViewController make:start from:weakPicker]; };
    picker.onKept = ^{ [weakSelf showDeck]; };
    self.pickerPage = picker;
    if (page == self) [MXStartNav open:picker from:self]; else [page.navigationController pushViewController:picker animated:YES];
}

- (void)moreOf:(YTMUCard *)card from:(UIViewController *)page {
    if (!page) return;
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakPage = page;
    MXCardSheet *sheet = [[MXCardSheet alloc] initWithCard:card];
    sheet.onPlay = ^(YTMUCard *c) { [weakSelf playCard:c]; };
    sheet.onMake = ^(YTMUCard *c) { [weakSelf openCard:c from:weakPage]; };
    sheet.onChange = ^(YTMUCard *c) { [weakSelf change:c songs:NO from:weakPage]; };
    sheet.onSongs = ^(YTMUCard *c) { [weakSelf change:c songs:YES from:weakPage]; };
    YTMUCards *cards = self.cards;
    // Each can be taken back.
    void (^done)(NSString *, void (^)(void)) = ^(NSString *text, void (^undo)(void)) {
        [weakSelf showDeck];
        [MXUndoToast show:text in:weakPage.view above:nil undo:undo ? ^{ undo(); [weakSelf showDeck]; } : nil];
    };
    sheet.onKeep = ^(YTMUCard *c) {
        BOOL was = MXIsKept(cards, card);
        YTMUCard *kept = MXKeepCard(cards, card, c);
        done([NSString stringWithFormat:was ? @"“%@” is changed" : @"“%@” stays on top", kept.name], ^{ if (was) MXKeepCard(cards, kept, card); else [cards letGo:kept]; });
    };
    sheet.onLetGo = ^{
        [cards letGo:card];
        done([NSString stringWithFormat:@"“%@” isn't kept any more", card.name], ^{ [cards keep:card]; });
    };
    sheet.onLess = ^{
        [cards lessLike:card];
        done(@"There will be fewer like it", ^{ [cards bringBack:card]; });
    };
    sheet.onHide = ^{
        [cards hide:card];
        done([NSString stringWithFormat:@"“%@” won't be shown again", card.name], ^{ [cards bringBack:card]; });
    };
    sheet.onRename = ^{
        MXFormSheet *form = [[MXFormSheet alloc] initWithTitle:@"Rename" lines:@[@[@"", card.name, @"Name"]] help:@"A card with a name of yours stays on top."];
        form.save = ^NSString *(NSArray<NSString *> *texts) {
            NSString *name = [texts.firstObject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (!name.length) return @"It needs a name.";
            [cards rename:card to:name];
            return nil;
        };
        form.saved = ^{ [weakSelf showDeck]; };
        [form showFrom:weakPage];
    };
    [sheet showFrom:page];
}

#pragma mark - A playlist as a card

- (void)keepAsCard {
    if (self.busy || !self.items.count) return;
    YTMUCards *cards = [MXDeck shared].cards;
    YTMUCard *card = [YTMUCard cardOfList:self.playlistTitle asked:self.shown.query songs:[self.items valueForKey:@"track"] among:self.madeAmong];
    if (!cards || !card) { [MXDream warning]; [MXToast show:@"Sign in to YouTube Music to keep cards" in:self.view]; return; }
    BOOL there = MXIsKept(cards, card);
    YTMUCard *kept = [cards keep:card];
    [cards gave:[self.items valueForKeyPath:@"track.videoId"] for:kept.key];
    [MXDream success];
    __weak typeof(self) weakSelf = self;
    [MXUndoToast show:[NSString stringWithFormat:@"“%@” is on top of your cards now", kept.name] in:self.view above:self.changeBar undo:there ? nil : ^{
        [cards letGo:kept];
        [MXToast show:@"Not kept" in:weakSelf.view];
    }];
}

@end
