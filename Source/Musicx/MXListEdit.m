#import "MXListEdit.h"
#import "MXStudioPrivate.h"

@interface MXListEdit () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation MXListEdit {
    __weak MXStudioViewController *_studio;
    NSMutableArray<YTMUPlaylistItem *> *_items; // as shown
    NSMutableSet<NSString *> *_picked;          // their ids
    NSUInteger _changes;                        // made here
    BOOL _working, _leaving;
    UITableView *_table;
    UIView *_bar;
    UILabel *_head;
    MXTap *_cancel, *_done;
    NSArray<MXTap *> *_acts;
}

+ (instancetype)pageFor:(MXStudioViewController *)studio {
    MXListEdit *page = [self new];
    page->_studio = studio;
    page->_items = [studio.items mutableCopy];
    page->_picked = [NSMutableSet set];
    page.modalPresentationStyle = UIModalPresentationFullScreen;
    return page;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (MXTap *)words:(NSString *)text then:(void (^)(void))then {
    MXTap *tap = [MXTap new];
    UILabel *label = MXLabel(text, 16.5, UIFontWeightSemibold, MXDream.text);
    label.numberOfLines = 1;
    [tap hold:label top:12 side:4 bottom:12];
    tap.accessibilityLabel = text;
    tap.onTap = then;
    [tap setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return tap;
}

- (MXTap *)act:(NSString *)name symbol:(NSString *)symbol then:(void (^)(void))then {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 20, UIImageSymbolWeightMedium)];
    icon.tintColor = MXDream.text;
    icon.contentMode = UIViewContentModeCenter;
    [icon.heightAnchor constraintEqualToConstant:26].active = YES;
    UILabel *label = MXLabel(name, 13.5, UIFontWeightSemibold, MXDream.text);
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 1;
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[icon, label]];
    in.axis = UILayoutConstraintAxisVertical;
    in.spacing = 4;
    MXTap *tap = [MXTap new];
    [tap hold:in top:10 side:2 bottom:8];
    tap.accessibilityLabel = name;
    tap.onTap = then;
    return tap;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    MXFill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    __weak typeof(self) weakSelf = self;
    _cancel = [self words:@"Cancel" then:^{ [weakSelf cancel]; }];
    _done = [self words:@"Done" then:^{ [weakSelf end]; }];
    _head = MXLabel(@"Edit", 17, UIFontWeightSemibold, MXDream.text);
    _head.accessibilityTraits = UIAccessibilityTraitHeader;
    _head.numberOfLines = 1;

    _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 60;
    _table.dataSource = self;
    _table.delegate = self;
    _table.allowsSelectionDuringEditing = YES;
    _table.editing = YES; // for the handles to drag
    [_table registerClass:[MXListCell class] forCellReuseIdentifier:@"song"];

    _acts = @[
        [self act:@"Keep" symbol:@"lock" then:^{ [weakSelf keep]; }],
        [self act:@"Swap" symbol:@"arrow.2.circlepath" then:^{ [weakSelf do:YTMUEditSwap]; }],
        [self act:@"To top" symbol:@"arrow.up.to.line" then:^{ [weakSelf do:YTMUEditMove]; }],
        [self act:@"Remove" symbol:@"trash" then:^{ [weakSelf do:YTMUEditRemove]; }],
    ];
    UIStackView *acts = [[UIStackView alloc] initWithArrangedSubviews:_acts];
    acts.distribution = UIStackViewDistributionFillEqually;
    _bar = [UIView new];
    _bar.backgroundColor = [UIColor colorWithRed:0.13 green:0.115 blue:0.14 alpha:1];
    acts.translatesAutoresizingMaskIntoConstraints = NO;
    [_bar addSubview:acts];
    for (UIView *v in @[_table, _bar, _cancel, _head, _done]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_cancel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
        [_cancel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [_done.topAnchor constraintEqualToAnchor:_cancel.topAnchor],
        [_done.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [_head.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_head.centerYAnchor constraintEqualToAnchor:_cancel.centerYAnchor],
        [_table.topAnchor constraintEqualToAnchor:_cancel.bottomAnchor constant:4],
        [_table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:_bar.topAnchor],
        [_bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_bar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [acts.topAnchor constraintEqualToAnchor:_bar.topAnchor constant:2],
        [acts.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-2],
        [acts.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
        [acts.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
    ]];
    [self update];
}

- (void)update {
    NSUInteger n = _picked.count;
    _head.text = _leaving ? @"One moment…" : _working ? @"Changing…" : n ? [NSString stringWithFormat:@"%lu selected", (unsigned long)n] : @"Edit";
    BOOL can = n && !_working;
    for (MXTap *t in _acts) { t.enabled = can; t.alpha = can ? 1 : 0.35; }
    _cancel.enabled = _done.enabled = !_leaving;
}

- (NSIndexSet *)places {
    NSMutableIndexSet *places = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < _items.count; i++) if (_items[i].track.videoId && [_picked containsObject:_items[i].track.videoId]) [places addIndex:i];
    return places;
}

#pragma mark - The songs

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)_items.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    MXListCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:path];
    YTMUPlaylistItem *item = _items[path.row];
    [cell show:item picked:item.track.videoId && [_picked containsObject:item.track.videoId]];
    cell.showsReorderControl = YES;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    NSString *videoId = _items[path.row].track.videoId;
    if (!videoId) return;
    [MXDream tap];
    if ([_picked containsObject:videoId]) [_picked removeObject:videoId]; else [_picked addObject:videoId];
    [(MXListCell *)[tableView cellForRowAtIndexPath:path] show:_items[path.row] picked:[_picked containsObject:videoId]];
    [self update];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)path { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path { return NO; }
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)path { return YES; }

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return _working ? from : to; // the list is about to be another one
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (from.row == to.row) return;
    YTMUPlaylistItem *item = _items[from.row];
    [_items removeObjectAtIndex:from.row];
    [_items insertObject:item atIndex:to.row];
    NSUInteger a = from.row, b = to.row;
    [self make:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        return a < items.count && b < items.count ? [e move:a to:b in:items] : nil;
    } quiet:YES];
}

#pragma mark - Changes

- (void)make:(MXListWork)work quiet:(BOOL)quiet {
    MXStudioViewController *studio = _studio;
    if (!studio) return;
    _working = YES;
    [self update];
    [studio run:work at:nil then:^(BOOL changed, NSString *said) { // keeps this page until it's done
        self->_working = NO;
        if (changed) self->_changes++;
        if (!self.presentingViewController || self.isBeingDismissed) { // closed meanwhile: said on the playlist
            [MXUndoToast show:said in:studio.view above:studio.changeBar undo:nil];
            return;
        }
        if (self->_leaving) { [self takeBack]; return; }
        [self showNow];
        if (changed && !quiet) [MXDream success]; else if (!changed) [MXDream warning];
        if (!quiet || !changed) [MXUndoToast show:said.length ? said : changed ? @"Done" : @"Nothing changed" in:self.view above:self->_bar undo:nil];
    }];
}

// The list as it is now. Not drawn again when it's shown that way already: a finger may be on it.
- (void)showNow {
    NSArray<YTMUPlaylistItem *> *now = _studio.items ?: @[];
    BOOL same = [now isEqualToArray:_items];
    _items = [now mutableCopy];
    NSMutableSet *here = [NSMutableSet set];
    for (YTMUPlaylistItem *it in now) if (it.track.videoId) [here addObject:it.track.videoId];
    [_picked intersectSet:here];
    [self update];
    if (!same) [_table reloadData];
}

- (void)keep {
    NSIndexSet *places = [self places];
    __block BOOL all = YES;
    [places enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (!self->_items[i].held) all = NO; }];
    [self do:all ? YTMUEditUnlock : YTMUEditLock];
}

- (void)do:(YTMUEditAct)act {
    if (_working) return;
    NSIndexSet *places = [self places];
    if (!places.count) return;
    [MXDream tap];
    if (act == YTMUEditRemove && places.count >= _items.count) {
        [MXUndoToast show:@"That's every song. Leave at least one in" in:self.view above:_bar undo:nil];
        return;
    }
    [_picked removeAllObjects];
    [_table reloadData];
    [self make:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSArray *now = [e do:act with:places in:items summary:said progress:progress];
        return e.changed ? now : nil;
    } quiet:NO];
}

#pragma mark - The end

- (void)end {
    [MXDream tap];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)cancel {
    [MXDream tap];
    if (_working) { _leaving = YES; [self update]; return; } // once that change is in, all go
    [self takeBack];
}

- (void)takeBack {
    MXStudioViewController *studio = _studio;
    NSUInteger changes = _changes;
    if (!changes || !studio) { [self dismissViewControllerAnimated:YES completion:nil]; return; }
    _leaving = YES;
    [self update];
    [studio run:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSUInteger kept = [e versions:items].count; // with the one of now
        return kept > 1 ? [e back:MIN(changes, kept - 1) from:items] : nil;
    } at:nil then:^(BOOL changed, NSString *said) { [self dismissViewControllerAnimated:YES completion:nil]; }];
}

@end
