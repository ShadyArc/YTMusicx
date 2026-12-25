#import "MXLibraryTab.h"
#import "MXDreamUI.h"
#import "MXListeningTab.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccountPage.h"

@interface MXSongCell : UITableViewCell
- (void)show:(YTMUTrack *)song note:(NSString *)note more:(void (^)(void))more;
@end
@implementation MXSongCell {
    MXPicture *_cover;
    UILabel *_title, *_note;
    MXTap *_dots;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.selectedBackgroundView = [UIView new];
        self.selectedBackgroundView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        _cover = [[MXPicture alloc] initWithSide:48 round:NO];
        _title = MXLabel(nil, 16, UIFontWeightMedium, MXDream.text);
        _note = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _title.numberOfLines = 2;
        _note.numberOfLines = 1;
        _note.lineBreakMode = NSLineBreakByTruncatingMiddle; // what's after a long artist's name still shows
        _dots = MXDots(nil, nil);
        UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _note]];
        texts.axis = UILayoutConstraintAxisVertical;
        texts.spacing = 1;
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[_cover, texts, _dots]];
        line.alignment = UIStackViewAlignmentCenter;
        line.spacing = 13;
        MXFill(line, self.contentView, 7, 16, 7);
        [_dots setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:62].active = YES;
    }
    return self;
}

- (void)show:(YTMUTrack *)song note:(NSString *)note more:(void (^)(void))more {
    [_cover showSong:song.videoId];
    _title.text = song.title;
    _note.text = note;
    _note.hidden = !note.length;
    _dots.onTap = more;
    _dots.accessibilityLabel = [@"More for " stringByAppendingString:song.title ?: @""];
}

@end

@interface MXSongsPage () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end
@implementation MXSongsPage {
    NSArray<NSString *> *_keys;             // what the page was opened for
    NSMutableArray<NSString *> *_picked;    // and narrowed down to
    YTMUShelfOrder _order;
    NSArray<YTMUShelfSong *> *_songs;
    NSString *_shown;
    MXTableView *_table;
    UIView *_head, *_foot;
    UILabel *_title, *_countText, *_none;
    MXTap *_count;
    UIStackView *_chips;
    MXScrollView *_chipScroll;
    UITextField *_field;
    UIView *_fieldBox;
    CAGradientLayer *_fade;
    NSLayoutConstraint *_low;
}

- (instancetype)initWithKeys:(NSArray<NSString *> *)keys {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _keys = [keys copy];
        _picked = [NSMutableArray array];
        self.title = [YTMUShelf titleOf:keys];
    }
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (NSArray<NSString *> *)all { return [_keys arrayByAddingObjectsFromArray:_picked]; }
- (BOOL)missing { return [_keys containsObject:@"m:missing"]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    MXFill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 62;
    _table.dataSource = self;
    _table.delegate = self;
    [_table registerClass:[MXSongCell class] forCellReuseIdentifier:@"song"];
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_table];
    _low = [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [_table.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        _low,
    ]];
    [self buildHead];
    [self buildFoot];
    MXStyleBar(self);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:MXSymbol(@"magnifyingglass", 17, UIImageSymbolWeightMedium) style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(searchTapped)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Search these songs";
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(show) name:MXShelfDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(colourChanged) name:MXThemeDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self show];
    if (!MXShelf()) MXShelfRefresh();
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)colourChanged {
    MXStyleBar(self);
    _field.tintColor = MXDream.accent;
}

#pragma mark - Above and below the songs

- (void)buildHead {
    _title = MXLabel(nil, 28, UIFontWeightHeavy, MXDream.text);
    _title.accessibilityTraits = UIAccessibilityTraitHeader;
    // "178 songs, most played first", tapped for another order.
    MXTap *count = [MXTap new];
    UILabel *text = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    UIImageView *down = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.down", 11, UIImageSymbolWeightSemibold)];
    down.tintColor = MXDream.secondaryText;
    [down setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[text, down]];
    line.spacing = 5;
    line.alignment = UIStackViewAlignmentCenter;
    [count hold:line top:7 side:0 bottom:7];
    count.accessibilityHint = @"Changes the order";
    __weak typeof(self) weakSelf = self;
    count.onTap = ^{ [weakSelf askOrder]; };
    _countText = text;
    _count = count;
    UIView *left = [UIView new]; // only as wide as its words
    count.translatesAutoresizingMaskIntoConstraints = NO;
    [left addSubview:count];

    _field = MXSearchField(@"Title or artist");
    _field.delegate = self;
    [_field addTarget:self action:@selector(show) forControlEvents:UIControlEventEditingChanged];
    _fieldBox = MXInset(_field, 6, 16, 4);
    _fieldBox.hidden = YES;

    _chips = [UIStackView new];
    _chips.spacing = 8;
    _chips.translatesAutoresizingMaskIntoConstraints = NO;
    _chipScroll = [MXScrollView new];
    _chipScroll.showsHorizontalScrollIndicator = NO;
    [_chipScroll addSubview:_chips];
    _none = MXLabel(nil, 15, UIFontWeightRegular, MXDream.secondaryText);

    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[MXInset(_title, 0, 20, 0), MXInset(left, 0, 20, 0), _fieldBox, MXInset(_chipScroll, 4, 0, 8)]];
    head.axis = UILayoutConstraintAxisVertical;
    UILayoutGuide *content = _chipScroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [count.topAnchor constraintEqualToAnchor:left.topAnchor],
        [count.bottomAnchor constraintEqualToAnchor:left.bottomAnchor],
        [count.leadingAnchor constraintEqualToAnchor:left.leadingAnchor],
        [count.trailingAnchor constraintLessThanOrEqualToAnchor:left.trailingAnchor],
        [_chips.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_chips.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [_chips.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [_chips.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [_chipScroll.heightAnchor constraintEqualToConstant:36],
    ]];
    _head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 160)]; // sized once it's known how wide it is
    MXFill(head, _head, 0, 0, 0);
    _table.tableHeaderView = _head;
    // Not in the head: that keeps its height while they type, so the keyboard stays.
    UIView *under = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 375, 72)];
    MXFill(_none, under, 8, 20, 8);
    _table.tableFooterView = under;
}

- (void)buildFoot {
    _foot = [UIView new];
    _foot.translatesAutoresizingMaskIntoConstraints = NO;
    _fade = [CAGradientLayer layer];
    _fade.colors = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)MXDream.night.CGColor];
    _fade.locations = @[@0, @0.5];
    [_foot.layer addSublayer:_fade];
    MXGradientButton *play = [[MXGradientButton alloc] initWithTitle:nil symbol:@"play.fill" height:52],
                     *make = [[MXGradientButton alloc] initWithTitle:@"Make a playlist from these" symbol:nil height:52];
    play.accessibilityLabel = @"Play these";
    [play addTarget:self action:@selector(playTapped) forControlEvents:UIControlEventTouchUpInside];
    [make addTarget:self action:@selector(makeTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[play, make]];
    row.spacing = 10;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [_foot addSubview:row];
    [self.view addSubview:_foot];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_foot.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_foot.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_foot.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [row.topAnchor constraintEqualToAnchor:_foot.topAnchor constant:28],
        [row.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [row.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [row.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
    ]];
    _table.contentInset = UIEdgeInsetsMake(0, 0, 18, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fade.frame = _foot.bounds;
    [CATransaction commit];
    [self sizeHead];
}

// A table asks its header for its height only once.
- (void)sizeHead {
    CGFloat width = _table.bounds.size.width;
    if (width <= 0) return;
    CGFloat height = MXHeightOf(_head, width);
    if (fabs(_head.frame.size.height - height) < 0.5 && fabs(_head.frame.size.width - width) < 0.5) return;
    _head.frame = CGRectMake(0, 0, width, height);
    _table.tableHeaderView = _head;
}

#pragma mark - What's shown

- (void)show {
    YTMUShelf *shelf = MXShelf();
    NSArray<NSString *> *all = [self all];
    _songs = [shelf songsIn:all search:_field.text order:_order];
    // What they're looking for by name isn't what narrows the list down.
    NSArray<YTMUShelfSong *> *here = _field.text.length ? [shelf songsIn:all search:nil order:_order] : _songs;
    _title.text = self.title = [YTMUShelf titleOf:all];
    _countText.text = [NSString stringWithFormat:@"%@, %@", YTMUCounted(_songs.count, @"song", @"songs"), [YTMUShelf orderName:_order].lowercaseString];
    _count.accessibilityLabel = _countText.text;
    _none.hidden = _songs.count > 0;
    _none.text = !shelf ? @"Reading your songs…" : _field.text.length ? @"None of these songs is called that." : @"No songs here.";
    _foot.hidden = !_songs.count || _field.isFirstResponder;
    [self showChips:here];

    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    for (YTMUShelfSong *s in _songs) [notes addObject:[NSString stringWithFormat:@"%@ %@", s.track.videoId, [shelf noteFor:s in:_keys order:_order] ?: @""]];
    NSString *shown = [notes componentsJoinedByString:@"\n"];
    if (![shown isEqualToString:_shown]) {
        _shown = shown;
        [_table reloadData];
    }
    [self sizeHead];
}

- (void)showChips:(NSArray<YTMUShelfSong *> *)songs {
    NSMutableArray<NSString *> *keys = [_picked mutableCopy];
    for (NSString *key in [YTMUShelf keysNarrowing:songs]) if (![keys containsObject:key]) [keys addObject:key];
    _chipScroll.superview.hidden = !keys.count;
    NSMutableArray<NSString *> *now = [NSMutableArray array];
    for (MXGlassButton *chip in _chips.arrangedSubviews) [now addObject:[chip.payload stringByAppendingString:chip.selectedLook ? @"+" : @""]];
    NSMutableArray<NSString *> *want = [NSMutableArray array];
    for (NSString *key in keys) [want addObject:[key stringByAppendingString:[_picked containsObject:key] ? @"+" : @""]];
    if ([now isEqualToArray:want]) return; // a tap on one of them isn't lost
    for (UIView *v in [_chips.arrangedSubviews copy]) [v removeFromSuperview];
    for (NSString *key in keys) {
        BOOL on = [_picked containsObject:key];
        MXGlassButton *chip = [[MXGlassButton alloc] initWithTitle:[YTMUShelf nameOf:key] symbol:on ? @"xmark" : nil height:36];
        chip.payload = key;
        chip.selectedLook = on;
        chip.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
        [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_chips addArrangedSubview:chip];
    }
}

- (void)chipTapped:(MXGlassButton *)chip {
    [MXDream select];
    if ([_picked containsObject:chip.payload]) [_picked removeObject:chip.payload]; else [_picked addObject:chip.payload];
    [self show];
    [_chipScroll setContentOffset:CGPointZero animated:YES];
}

- (void)askOrder {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"In which order?" text:nil];
    __weak typeof(self) weakSelf = self;
    for (NSInteger o = 0; o < YTMUShelfOrderCount; o++)
        [sheet choose:[YTMUShelf orderName:(YTMUShelfOrder)o] note:nil symbol:nil chosen:o == _order then:^{ [weakSelf orderPicked:(YTMUShelfOrder)o]; }];
    [sheet showFrom:self];
}

- (void)orderPicked:(YTMUShelfOrder)order {
    _order = order;
    [self show];
}

#pragma mark - Searching

- (void)searchTapped {
    [MXDream tap];
    BOOL open = _fieldBox.hidden;
    _fieldBox.hidden = !open;
    if (!open) { _field.text = nil; [_field resignFirstResponder]; }
    [self show];
    if (!open) return;
    [_table setContentOffset:CGPointMake(0, -_table.adjustedContentInset.top) animated:NO];
    [_field becomeFirstResponder];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }
- (void)textFieldDidBeginEditing:(UITextField *)field { _foot.hidden = YES; }
- (void)textFieldDidEndEditing:(UITextField *)field { _foot.hidden = !_songs.count; }

- (void)keyboard:(NSNotification *)n {
    CGRect frame = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    _low.constant = -MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(frame));
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{ [self.view layoutIfNeeded]; }];
}

#pragma mark - The songs

- (NSArray<YTMUTrack *> *)tracks { return [_songs valueForKey:@"track"]; }

- (void)playTapped {
    [MXDream tap];
    [MXStudioViewController play:[self tracks] at:0 from:self];
}

- (void)makeTapped {
    [MXDream tap];
    MXMakeList(self, _songs, self.title, _order);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)_songs.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MXSongCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:indexPath];
    YTMUShelfSong *s = _songs[indexPath.row];
    __weak typeof(self) weakSelf = self;
    [cell show:s.track note:[MXShelf() noteFor:s in:_keys order:_order] more:^{
        MXSongsPage *me = weakSelf;
        NSUInteger at = me ? [me->_songs indexOfObject:s] : NSNotFound;
        if (at != NSNotFound) MXSongMore(me, [me tracks], at, ^{ MXShelfRefresh(); });
    }];
    return cell;
}

// Plays from there on; a song with something missing opens, to say what it is.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [MXDream tap];
    if ([self missing]) [self.navigationController pushViewController:[[MXSongPage alloc] initWithSong:_songs[indexPath.row].track] animated:YES];
    else [MXStudioViewController play:[self tracks] at:(NSUInteger)indexPath.row from:self];
}

@end
