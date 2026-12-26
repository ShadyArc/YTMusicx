#import "MXStudioPrivate.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUPlaylistUpdate.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUUsual.h"

// Name, cover, and the way into their library. A playlist Musicx made is brought up to date in place; one
// it didn't make is only changed after they say so, and a copy is always there too.

static NSString *Trimmed(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }

@implementation MXStudioViewController (Save)

- (BOOL)saved {
    return self.origin && self.items.count && [self.origin.ids isEqualToArray:[self ids]] && [self.origin.title isEqualToString:self.playlistTitle ?: @""];
}

- (void)showSaveAct {
    if (!self.saveAct || self.busy) return; // "Saving…" says it itself
    BOOL saved = [self saved], update = self.origin && !self.origin.theirs;
    MXSetAct(self.saveAct, saved ? @"checkmark" : update ? @"arrow.up" : @"bookmark", saved ? @"Saved" : update ? @"Update" : @"Save");
}

- (void)say:(NSString *)text undo:(void (^)(void))undo {
    if (self.view.window) [MXUndoToast show:text in:self.view above:self.changeBar undo:undo];
}

- (NSString *)otherName {
    NSString *title = self.playlistTitle ?: @"Your Mix", *name = [[YTMUMadeLists shared] nameFor:title];
    return [name isEqualToString:title] ? [YTMUMadeLists copyOf:title besides:@[title]] : name;
}

// What's kept of it, once it's saved as `playlistId` with these songs.
- (YTMUMadeList *)record:(NSString *)playlistId title:(NSString *)title details:(NSString *)details ids:(NSArray<NSString *> *)ids {
    YTMUMadeList *l = [YTMUMadeList new];
    BOOL same = [self.origin.playlistId isEqualToString:playlistId ?: @""];
    l.playlistId = playlistId;
    l.title = title;
    l.details = details;
    l.query = self.shown.query.dictionaryValue;
    l.ids = ids;
    l.kept = [self lockedIds];
    l.cover = self.coverVariant;
    l.from = self.madeFrom;
    l.basis = self.engine.basisName;
    l.picture = same ? self.origin.picture : nil;
    l.changed = [NSDate date].timeIntervalSince1970;
    l.made = same && self.origin.made > 0 ? self.origin.made : l.changed;
    l.theirs = same && self.origin.theirs;
    return l;
}

- (NSArray<NSString *> *)lockedIds {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.items) if (it.held && it.track.videoId.length) [ids addObject:it.track.videoId];
    return ids;
}

- (void)keepLook {
    if (!self.origin || self.origin.theirs || ![self saved]) return;
    YTMUMadeLists *made = [self.place personal:[YTMUMadeLists class]];
    YTMUMadeList *l = [[made listFor:self.origin.playlistId] copy];
    NSArray<NSString *> *kept = [self lockedIds];
    if (!l || (l.cover == self.coverVariant && [l.kept ?: @[] isEqualToArray:kept])) return;
    l.cover = self.coverVariant;
    l.kept = kept;
    [made put:l];
}

#pragma mark - Saving

- (void)save {
    if (self.busy || !self.items.count) return;
    if ([self saved]) { [self say:@"It's in your library already" undo:nil]; return; }
    [MXDream tap];
    if (!self.origin) [self saveNew:self.playlistTitle];
    else if (self.origin.theirs) [self chooseWhere];
    else [self update];
}

- (void)saveCopy {
    if (self.busy || !self.items.count) return;
    [self saveNew:[self otherName]];
}

- (void)saveNew:(NSString *)title {
    if (self.busy) return;
    self.busy = YES;
    MXSetAct(self.saveAct, @"ellipsis", @"Saving…");
    NSArray<YTMUPlaylistItem *> *items = self.items;
    NSArray<NSString *> *ids = [self ids];
    NSString *details = [YTMUPlaylistEngine describe:items was:self.playlistDescription], *prompt = self.shown.query.said;
    BOOL copy = self.origin != nil;
    NSUInteger token = self.generation;
    YTMUAccountPlace *place = [YTMUAccount shared].place; // whose playlist it is, also after a switch
    YTMUMadeList *record = [self record:nil title:title details:details ids:ids];
    record.theirs = NO;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUPlaylistUpdate create:title details:details ids:ids privacy:[(YTMUUsual *)[place personal:[YTMUUsual class]] privacy] error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            if (!playlistId) { if (current) { [self showSaveAct]; [self showError:error]; } return; }
            // Kept for the Recent list only: what you listen to is what shapes later playlists.
            NSMutableArray *kept = [NSMutableArray array];
            for (YTMUPlaylistItem *it in items) [kept addObject:[it label]];
            [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] recordSessionWithPrompt:prompt playlistName:title songs:kept];
            [YTMUInnerTube noteMadePlaylist:playlistId in:place]; // never read back as one of theirs
            record.playlistId = playlistId;
            [(YTMUMadeLists *)[place personal:[YTMUMadeLists class]] put:record];
            [self reloadRecents];
            if (!current) return;
            self.origin = record;
            self.playlistDescription = details;
            if (![title isEqualToString:self.playlistTitle]) { self.playlistTitle = title; [self drawCover]; }
            [self updateListButtons];
            [MXDream success];
            [self say:copy ? [NSString stringWithFormat:@"Saved as “%@”. Changes go to this one now", title] : @"Saved to your library" undo:nil];
        });
    });
}

#pragma mark - One that's there already

// It isn't one of Musicx's own: they say what happens to it.
- (void)chooseWhere {
    __weak typeof(self) weakSelf = self;
    NSString *name = self.origin.title;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:[NSString stringWithFormat:@"“%@” is your own playlist", name] text:@"Nothing in it has changed so far."];
    [sheet add:@"Save as a new playlist" note:[NSString stringWithFormat:@"“%@”. Yours stays as it is", [self otherName]] symbol:@"plus.square.on.square" then:^{ [weakSelf saveCopy]; }];
    [sheet add:[NSString stringWithFormat:@"Update “%@”", name] note:@"It becomes this list. You see what changes first" symbol:@"arrow.up" then:^{ [weakSelf update]; }];
    [sheet showFrom:self];
}

// Looks at how it is there now. Asks when it isn't Musicx's, or when somebody changed it since; else it's done.
- (void)update {
    if (self.busy || !self.origin) return;
    self.busy = YES;
    MXSetAct(self.saveAct, @"ellipsis", @"Updating…");
    NSUInteger token = self.generation;
    YTMUMadeList *origin = self.origin;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSString *> *there = [YTMUPlaylistUpdate songsIn:origin.playlistId error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.generation != token) return;
            self.busy = NO;
            [self showSaveAct];
            if (!there) { [self couldnt:error]; return; }
            NSArray<NSString *> *ids = [self ids];
            if ([YTMUPlaylistUpdate changed:there since:origin.ids]) [self askAbout:there];
            else if (origin.theirs) [self confirm:there];
            else [self put:ids over:there reopen:NO];
        });
    });
}

- (void)confirm:(NSArray<NSString *> *)there {
    if (!self.view.window) return;
    __weak typeof(self) weakSelf = self;
    NSArray<NSString *> *ids = [self ids];
    NSString *name = self.origin.title, *what = [YTMUPlaylistUpdate whatChanges:there to:ids] ?: @"The songs stay as they are.";
    if (![name isEqualToString:self.playlistTitle]) what = [what stringByAppendingFormat:@" Its new name is “%@”.", self.playlistTitle];
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:[NSString stringWithFormat:@"Update “%@”?", name] text:what];
    [sheet add:@"Update it" note:@"You can undo it right after" symbol:@"arrow.up" then:^{ [weakSelf put:ids over:there reopen:NO]; }];
    [sheet add:@"Save as a new playlist instead" note:nil symbol:@"plus.square.on.square" then:^{ [weakSelf saveCopy]; }];
    [sheet showFrom:self];
}

- (void)askAbout:(NSArray<NSString *> *)there {
    if (!self.view.window) return;
    __weak typeof(self) weakSelf = self;
    NSArray<NSString *> *ids = [self ids], *both = [YTMUPlaylistUpdate join:ids was:self.origin.ids there:there];
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:[NSString stringWithFormat:@"“%@” isn't the same in your library", self.origin.title] text:@"Songs were added or taken out there since you opened it here, or there are some Musicx couldn't open."];
    if (both.count) [sheet add:@"Keep both changes" note:[YTMUPlaylistUpdate whatChanges:there to:both] ?: @"It stays as it is there now" symbol:@"arrow.triangle.merge" then:^{ [weakSelf put:both over:there reopen:YES]; }];
    [sheet add:@"Make it exactly this list" note:[YTMUPlaylistUpdate whatChanges:there to:ids] symbol:@"arrow.up" then:^{ [weakSelf put:ids over:there reopen:NO]; }];
    [sheet add:@"Save as a new playlist" note:nil symbol:@"plus.square.on.square" then:^{ [weakSelf saveCopy]; }];
    [sheet showFrom:self];
}

- (void)couldnt:(NSError *)error {
    if (!self.view.window) return;
    [MXDream warning];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't update it" message:error.localizedDescription ?: @"Something went wrong. Try again in a moment." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Save as new" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self saveCopy]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// Makes it these songs. `there`: how it is now, for Undo. reopen: other songs came in than this list has.
- (void)put:(NSArray<NSString *> *)ids over:(NSArray<NSString *> *)there reopen:(BOOL)reopen {
    if (self.busy || !self.origin) return;
    self.busy = YES;
    MXSetAct(self.saveAct, @"ellipsis", @"Updating…");
    NSUInteger token = self.generation;
    YTMUMadeList *was = self.origin;
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    NSString *title = self.playlistTitle, *details = was.theirs ? nil : [YTMUPlaylistEngine describe:self.items was:self.playlistDescription];
    BOOL renamed = ![title isEqualToString:was.title], described = details && ![details isEqualToString:was.details ?: @""];
    YTMUMadeList *record = [self record:was.playlistId title:title details:details ids:ids];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        YTMUPlaylistUpdate *done = [YTMUPlaylistUpdate bring:was.playlistId to:ids title:renamed ? title : nil details:described ? details : nil error:&error];
        // Part of it may be done: what's there now is what the next try is measured by.
        NSArray<NSString *> *now = done ? done.there : [YTMUPlaylistUpdate songsIn:was.playlistId error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            YTMUMadeLists *made = [place personal:[YTMUMadeLists class]];
            if (!done) {
                if (now) { YTMUMadeList *part = [was copy]; part.ids = now; [self is:part current:current in:made]; }
                if (current) { [self showSaveAct]; [self couldnt:error]; }
                return;
            }
            record.ids = now;
            [self is:record current:current in:made];
            if (!current) return;
            if (details) self.playlistDescription = details;
            [self updateListButtons];
            [MXDream success];
            if (reopen) { [self openAgain:record]; return; }
            NSUInteger no = done.refused.count;
            NSString *text = no ? [NSString stringWithFormat:@"Updated, but YouTube Music wouldn't take %@", no == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)no]]
                                : [NSString stringWithFormat:@"“%@” is up to date", title];
            __weak typeof(self) weakSelf = self;
            [self say:text undo:^{ [weakSelf putBack:was.playlistId to:there title:renamed ? was.title : nil details:described ? was.details : nil]; }];
        });
    });
}

- (void)is:(YTMUMadeList *)list current:(BOOL)current in:(YTMUMadeLists *)made {
    [made put:list]; // only one of Musicx's own
    if (current) self.origin = list;
    [self showMade];
}

// The playlist there as it was before the update; the list here stays.
- (void)putBack:(NSString *)playlistId to:(NSArray<NSString *> *)ids title:(NSString *)title details:(NSString *)details {
    if (self.busy || ![self.origin.playlistId isEqualToString:playlistId]) return; // another one is open by now
    self.busy = YES;
    MXSetAct(self.saveAct, @"ellipsis", @"Undoing…");
    NSUInteger token = self.generation;
    YTMUMadeList *now = [self.origin copy];
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        YTMUPlaylistUpdate *done = [YTMUPlaylistUpdate bring:now.playlistId to:ids title:title details:details error:&error];
        NSArray<NSString *> *there = done ? done.there : [YTMUPlaylistUpdate songsIn:now.playlistId error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            if (there) now.ids = there;
            if (done && title) now.title = title;
            if (done && details) now.details = details;
            [self is:now current:current in:[place personal:[YTMUMadeLists class]]];
            if (!current) return;
            [self showSaveAct];
            if (!done) { [self couldnt:error]; return; }
            [self say:[NSString stringWithFormat:@"“%@” is as it was before", now.title] undo:nil];
        });
    });
}

- (void)openAgain:(YTMUMadeList *)list {
    NSString *playlistId = list.playlistId;
    [self createFor:nil start:[YTMUStart again:list songs:^NSArray<YTMUTrack *> *(NSError **error) { return [YTMUInnerTube songsOfPlaylist:playlistId page:nil error:error]; }]];
}

- (void)makeAnother {
    if (self.busy || !self.items.count) return;
    YTMUStart *start = [YTMUStart another:[self otherName] asked:self.shown.query of:[self.items valueForKey:@"track"]];
    start.basis = self.engine.basisName;
    [self make:start];
}

#pragma mark - Name and cover

- (void)rename {
    if (self.busy) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Name your playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = self.playlistTitle;
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *t = Trimmed(weakAlert.textFields.firstObject.text);
        if (!t.length || self.busy || !self.items.count) return;
        self.playlistTitle = t;
        [self drawCover];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)drawCover {
    self.cover = [YTMUPlaylistEngine coverWithTitle:self.playlistTitle query:self.shown.query variant:self.coverVariant];
    [self rebuildHero];
}

- (void)newCover {
    self.coverVariant++;
    [UIView transitionWithView:self.tableView duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ [self drawCover]; } completion:nil];
    [MXDream success];
    __weak typeof(self) weakSelf = self;
    [self say:@"New cover. Not it? Change it again" undo:^{
        MXStudioViewController *s = weakSelf;
        if (!s.coverVariant || !s.engine) return;
        s.coverVariant--;
        [s drawCover];
    }];
}

- (void)shareCover {
    if (!self.cover) return;
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[self.cover] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.view;
    vc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), 120, 1, 1);
    [self presentViewController:vc animated:YES completion:nil];
}

@end
