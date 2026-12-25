#import "MXAddSongs.h"
#import "MXStudioPrivate.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUPlayLinks.h"

// A song that can be added.
@interface MXOffer : NSObject
@property (nonatomic, strong) YTMUTrack *track;
@property (nonatomic, copy) NSString *note;
@property (nonatomic) BOOL isNew;
@end
@implementation MXOffer
@end

@interface MXAddSongs () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end

@implementation MXAddSongs {
    __weak MXStudioViewController *_studio;
    void (^_then)(NSUInteger, NSUInteger);
    NSArray<MXOffer *> *_fitting, *_found;  // nil: still being looked for
    NSMutableSet<NSString *> *_in, *_added; // in the playlist; put there here
    NSMutableArray<YTMUTrack *> *_queue;    // tapped, one after another
    NSUInteger _changes, _search;
    BOOL _working, _closed;
    NSString *_typed, *_trouble;
    UITableView *_table;
    UITextField *_field;
    NSLayoutConstraint *_low;
}

+ (instancetype)pageFor:(MXStudioViewController *)studio done:(void (^)(NSUInteger, NSUInteger))done {
    MXAddSongs *page = [self new];
    page->_studio = studio;
    page->_then = [done copy];
    page->_in = [NSMutableSet setWithArray:[studio ids]];
    page->_added = [NSMutableSet set];
    page->_queue = [NSMutableArray array];
    page.modalPresentationStyle = UIModalPresentationFullScreen;
    return page;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    MXFill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    __weak typeof(self) weakSelf = self;
    MXGlassButton *close = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    close.accessibilityLabel = @"Close";
    [close addTarget:self action:@selector(end) forControlEvents:UIControlEventTouchUpInside];
    UILabel *head = MXLabel(@"Add songs", 17, UIFontWeightSemibold, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    MXTap *done = [MXTap new];
    [done hold:MXLabel(@"Done", 16.5, UIFontWeightSemibold, MXDream.text) top:12 side:4 bottom:12];
    done.accessibilityLabel = @"Done";
    done.onTap = ^{ [weakSelf end]; };
    _field = MXSearchField(@"Search songs or paste a link");
    _field.returnKeyType = UIReturnKeySearch;
    _field.delegate = self;
    [_field addTarget:self action:@selector(typedMore) forControlEvents:UIControlEventEditingChanged];

    _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 60;
    _table.dataSource = self;
    _table.delegate = self;
    [_table registerClass:[MXListCell class] forCellReuseIdentifier:@"song"];
    for (UIView *v in @[_table, close, head, done, _field]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    _low = [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [close.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [close.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [head.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [head.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
        [done.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
        [done.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [_field.topAnchor constraintEqualToAnchor:close.bottomAnchor constant:12],
        [_field.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_field.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_table.topAnchor constraintEqualToAnchor:_field.bottomAnchor constant:6],
        [_table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        _low,
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];

    [_studio lookUp:^id(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items) { return [e fitting:12 for:items progress:nil] ?: @[]; }
               then:^(NSArray<YTMUPlaylistItem *> *found) {
        MXAddSongs *s = weakSelf;
        if (!s) return;
        NSMutableArray *offers = [NSMutableArray array];
        for (YTMUPlaylistItem *it in found) {
            MXOffer *o = [MXOffer new];
            o.track = it.track;
            o.note = MXSongNote(it);
            o.isNew = it.discovery;
            [offers addObject:o];
        }
        s->_fitting = offers;
        [s->_table reloadData];
    }];
}

- (void)keyboard:(NSNotification *)n {
    CGRect frame = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    _low.constant = -MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(frame));
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{ [self.view layoutIfNeeded]; }];
}

#pragma mark - Search

- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }

- (void)typedMore {
    NSString *text = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([text isEqualToString:_typed ?: @""]) return;
    _typed = text;
    _trouble = nil;
    NSUInteger mine = ++_search;
    if (!text.length) { _found = nil; [_table reloadData]; return; }
    if (!_found.count) { _found = nil; [_table reloadData]; } // the last results stay until the next are in
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MXAddSongs *s = weakSelf;
        if (s && s->_search == mine) [s find:text as:mine];
    });
}

- (void)find:(NSString *)text as:(NSUInteger)mine {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *link = YTMUSongInLink(text);
        NSArray<YTMUTrack *> *songs = nil;
        if (link) {
            YTMUTrack *first = [YTMUInnerTube upNextFor:link error:&error].firstObject;
            songs = [first.videoId isEqualToString:link] ? @[first] : @[];
        } else songs = [YTMUInnerTube searchSongs:text limit:20 error:&error];
        NSMutableArray *offers = [NSMutableArray array];
        for (YTMUTrack *t in songs) {
            if (!t.videoId.length) continue;
            MXOffer *o = [MXOffer new];
            o.track = t;
            o.note = t.artist;
            [offers addObject:o];
        }
        NSString *trouble = offers.count ? nil : error ? @"Couldn't reach YouTube Music. Check your connection and try again." : link ? @"Couldn't find the song that link is to." : [NSString stringWithFormat:@"No songs found for “%@”.", text];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXAddSongs *s = weakSelf;
            if (!s || s->_search != mine) return;
            s->_found = offers;
            s->_trouble = trouble;
            [s->_table reloadData];
            [s->_table setContentOffset:CGPointZero animated:NO];
        });
    });
}

#pragma mark - The songs

- (NSArray<MXOffer *> *)shown { return _typed.length ? _found : _fitting; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)[self shown].count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    MXListCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:path];
    [self fill:cell with:[self shown][path.row]];
    return cell;
}

- (void)fill:(MXListCell *)cell with:(MXOffer *)o {
    NSString *videoId = o.track.videoId;
    BOOL waiting = [[_queue valueForKey:@"videoId"] containsObject:videoId], in = [_in containsObject:videoId];
    [cell showSong:videoId title:o.track.title note:o.note isNew:o.isNew mark:waiting ? @"ellipsis" : in ? @"checkmark" : @"plus"
            saying:waiting ? @"One moment" : !in ? @"Double tap to add it" : [_added containsObject:videoId] ? @"Added. Double tap to take it out again" : @"In the playlist"];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSArray *shown = [self shown];
    UILabel *head = MXLabel(_typed.length ? @"Songs" : @"Fit this playlist", 17, UIFontWeightBold, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    if (shown.count) return MXInset(head, 14, 16, 6);
    if (!shown) {
        UIActivityIndicatorView *wait = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        wait.color = MXDream.text;
        [wait startAnimating];
        UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[head, wait]];
        all.axis = UILayoutConstraintAxisVertical;
        all.spacing = 34;
        return MXInset(all, 14, 16, 20);
    }
    NSString *text = _typed.length ? _trouble ?: @"No songs found." : @"Nothing else in reach fits as well as what's in it. Search for any song you want in it.";
    return MXInset(MXLabel(text, 15, UIFontWeightRegular, MXDream.secondaryText), 18, 20, 10);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return UITableViewAutomaticDimension; }
- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForHeaderInSection:(NSInteger)section { return 44; }

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (![self shown].count) return nil;
    return MXInset(MXLabel(@"New ones slide into the spot where they mix best.", 14, UIFontWeightRegular, MXDream.secondaryText), 14, 20, 30);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return [self shown].count ? UITableViewAutomaticDimension : CGFLOAT_MIN; }
- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForFooterInSection:(NSInteger)section { return [self shown].count ? 62 : CGFLOAT_MIN; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    YTMUTrack *song = [self shown][path.row].track;
    if ([[_queue valueForKey:@"videoId"] containsObject:song.videoId]) return;
    [MXDream tap];
    if ([_in containsObject:song.videoId] && ![_added containsObject:song.videoId]) {
        [MXUndoToast show:@"It's in the playlist already" in:self.view above:nil undo:nil];
        return;
    }
    [_queue addObject:song];
    [self redraw];
    [self next];
}

- (void)redraw {
    NSArray<MXOffer *> *shown = [self shown];
    for (NSIndexPath *path in _table.indexPathsForVisibleRows)
        if (path.row < (NSInteger)shown.count) [self fill:(MXListCell *)[_table cellForRowAtIndexPath:path] with:shown[path.row]];
}

// The next one tapped goes in, or out again when it was added here.
- (void)next {
    MXStudioViewController *studio = _studio;
    if (_working || !studio) return;
    YTMUTrack *song = _queue.firstObject;
    if (!song) { if (_closed) [self tell]; return; }
    NSString *videoId = song.videoId;
    BOOL out = [_added containsObject:videoId];
    _working = YES;
    [studio run:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        if (!out) return [e add:@[song] to:items at:-1 progress:progress];
        NSUInteger i = 0;
        while (i < items.count && ![items[i].track.videoId isEqualToString:videoId]) i++;
        if (i == items.count || items.count < 2) return nil;
        NSArray *now = [e do:YTMUEditRemove with:[NSIndexSet indexSetWithIndex:i] in:items summary:said progress:progress];
        return e.changed ? now : nil;
    } at:nil then:^(BOOL changed, NSString *said) { // keeps this page until all of them are in
        self->_working = NO;
        [self->_queue removeObjectAtIndex:0];
        if (changed) {
            self->_changes++;
            if (out) { [self->_added removeObject:videoId]; [self->_in removeObject:videoId]; }
            else { [self->_added addObject:videoId]; [self->_in addObject:videoId]; }
            if (!self->_closed) [MXDream success];
        } else if (!self->_closed) {
            [MXDream warning];
            [MXUndoToast show:said.length ? said : @"Couldn't add that song" in:self.view above:nil undo:nil];
        }
        [self redraw];
        [self next];
    }];
}

- (void)tell {
    if (_then && _added.count) _then(_added.count, _changes);
    _then = nil;
}

- (void)end {
    if (_closed) return;
    _closed = YES;
    [MXDream tap];
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:^{ if (!self->_working) [self next]; }];
}

@end
