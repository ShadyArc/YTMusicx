#import "MXMaking.h"
#import "MXDreamUI.h"
#import "MXListViews.h"
#import "MXPage.h"

static const NSUInteger kMostShown = 40, kRows = 8;

@interface MXMadeSong ()
@property (nonatomic, copy) NSString *videoId, *title, *note;
@property (nonatomic) BOOL isNew;
@end

@implementation MXMadeSong
+ (NSArray<MXMadeSong *> *)of:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) {
        if (out.count >= kMostShown) break;
        MXMadeSong *s = [self new];
        s.videoId = it.track.videoId ?: @"";
        s.title = it.track.title;
        s.note = MXSongNote(it);
        s.isNew = it.discovery;
        [out addObject:s];
    }
    return out;
}
@end

// Where a song will come.
@interface MXBlankCell : UITableViewCell
@end
@implementation MXBlankCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.isAccessibilityElement = NO;
        CGRect parts[] = {{{16, 6}, {48, 48}}, {{77, 14}, {168, 12}}, {{77, 34}, {92, 10}}};
        for (int i = 0; i < 3; i++) {
            UIView *v = [[UIView alloc] initWithFrame:parts[i]];
            v.backgroundColor = [UIColor colorWithWhite:1 alpha:i ? 0.13 : 0.1];
            v.layer.cornerRadius = i ? 3 : 6;
            [self.contentView addSubview:v];
        }
    }
    return self;
}
@end

@interface MXMakingView () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation MXMakingView {
    UITableView *_table;
    UIView *_head;
    MXOrbView *_orb;
    UILabel *_status, *_hint;
    MXProgressBar *_bar;
    NSMutableArray<MXMadeSong *> *_rows;
    NSArray<MXMadeSong *> *_want;
    NSTimer *_timer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _rows = [NSMutableArray array];
        _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _table.backgroundColor = [UIColor clearColor];
        _table.separatorStyle = UITableViewCellSeparatorStyleNone;
        _table.showsVerticalScrollIndicator = NO;
        _table.allowsSelection = NO;
        _table.rowHeight = 60;
        _table.dataSource = self;
        _table.delegate = self;
        _table.contentInset = UIEdgeInsetsMake(60, 0, 96, 0); // under the buttons at the top, over the one below
        [_table registerClass:[MXListCell class] forCellReuseIdentifier:@"song"];
        [_table registerClass:[MXBlankCell class] forCellReuseIdentifier:@"blank"];
        MXFill(_table, self, 0, 0, 0);

        // In the cover's place until there is one.
        UIView *cover = [UIView new];
        cover.backgroundColor = [UIColor colorWithWhite:0 alpha:0.28];
        cover.layer.cornerRadius = 8;
        cover.layer.cornerCurve = kCACornerCurveContinuous;
        cover.clipsToBounds = YES;
        [cover.widthAnchor constraintEqualToConstant:196].active = YES;
        [cover.heightAnchor constraintEqualToConstant:196].active = YES;
        _orb = [MXOrbView new];
        _orb.isAccessibilityElement = NO;
        MXFill(_orb, cover, 8, 8, 8);
        _status = MXLabel(nil, 24, UIFontWeightBold, MXDream.text);
        _status.textAlignment = NSTextAlignmentCenter;
        _status.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
        _bar = [MXProgressBar new];
        _hint = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
        _hint.textAlignment = NSTextAlignmentCenter;
        _hint.hidden = YES;
        UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[cover, _status, _bar, _hint]];
        head.axis = UILayoutConstraintAxisVertical;
        head.alignment = UIStackViewAlignmentCenter;
        head.spacing = 16;
        NSLayoutConstraint *wide = [_bar.widthAnchor constraintEqualToAnchor:head.widthAnchor multiplier:0.86];
        wide.priority = 999;
        [NSLayoutConstraint activateConstraints:@[wide, [_bar.widthAnchor constraintLessThanOrEqualToConstant:360]]];
        _head = MXInset(head, 4, 28, 16);

        MXShade *shade = [MXShade new];
        shade.userInteractionEnabled = NO;
        __weak typeof(self) weakSelf = self;
        UIControl *stop = MXButton(@"Stop", nil, NO, 54, ^{ if (weakSelf.onStop) weakSelf.onStop(); });
        stop.accessibilityLabel = @"Stop making it";
        for (UIView *v in @[shade, stop]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
        UILayoutGuide *safe = self.safeAreaLayoutGuide;
        NSLayoutConstraint *across = [stop.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-32];
        across.priority = 999;
        [NSLayoutConstraint activateConstraints:@[
            across,
            [stop.widthAnchor constraintLessThanOrEqualToConstant:560],
            [stop.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [stop.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
            [shade.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [shade.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [shade.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [shade.topAnchor constraintEqualToAnchor:stop.topAnchor constant:-28],
        ]];
    }
    return self;
}

- (void)dealloc { [_timer invalidate]; }

- (UIView *)status { return _status; }

- (void)layoutSubviews {
    [super layoutSubviews];
    [self sizeHead];
}

// A table asks for the height of what's on top of it by hand.
- (void)sizeHead {
    CGFloat wide = _table.bounds.size.width;
    if (wide <= 0) return;
    CGFloat high = MXHeightOf(_head, wide);
    if (_table.tableHeaderView == _head && fabs(_head.frame.size.height - high) < 0.5 && fabs(_head.frame.size.width - wide) < 0.5) return;
    _head.frame = CGRectMake(0, 0, wide, high);
    _table.tableHeaderView = _head;
}

#pragma mark - What's going on

- (void)beginWith:(NSString *)text {
    [self end];
    [_rows removeAllObjects];
    _want = nil;
    [_table reloadData];
    _status.text = text;
    [_bar reset];
    [self sizeHead];
    _table.contentOffset = CGPointMake(0, -_table.adjustedContentInset.top);
    [_orb startAnimating];
}

- (void)end {
    [_timer invalidate];
    _timer = nil;
    [_orb stopAnimating];
}

- (void)setProgress:(double)progress { [_bar setProgress:progress]; }

- (void)setHint:(NSString *)hint {
    if (_hint.hidden == !hint.length && (!hint.length || [hint isEqualToString:_hint.text])) return;
    _hint.text = hint;
    _hint.hidden = !hint.length;
    [self sizeHead];
}

- (void)say:(NSString *)text {
    if (!text.length || [_status.text isEqualToString:text]) return;
    // Counting up ("12/120") just updates; a new step fades in.
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
    NSString *(^shape)(NSString *) = ^(NSString *s) { return [[s componentsSeparatedByCharactersInSet:digits] componentsJoinedByString:@""]; };
    if (_status.text && [shape(_status.text) isEqualToString:shape(text)]) _status.text = text;
    else [UIView transitionWithView:_status duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ self->_status.text = text; } completion:nil];
    [self sizeHead];
}

#pragma mark - Songs

- (void)show:(NSArray<MXMadeSong *> *)songs {
    _want = [songs copy];
    if (!self.window || [MXDream reduceMotion]) {
        [_timer invalidate];
        _timer = nil;
        [_rows setArray:_want];
        [_table reloadData];
        return;
    }
    if (_timer) return;
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        if (weakSelf) [weakSelf step]; else [timer invalidate];
    }];
}

static NSInteger Blanks(NSUInteger songs) { return MAX((NSInteger)2, (NSInteger)kRows - (NSInteger)songs); }

// One step towards the songs it should show: those that went go, another order is taken over, the next drops in.
- (void)step {
    NSMutableSet<NSString *> *wanted = [NSMutableSet set];
    for (MXMadeSong *s in _want) [wanted addObject:s.videoId];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < _rows.count; i++) if (![wanted containsObject:_rows[i].videoId] || i >= _want.count) [gone addIndex:i];
    NSUInteger before = _rows.count;
    if (gone.count) {
        [_rows removeObjectsAtIndexes:gone];
        [self change:gone in:NO before:before];
        return;
    }
    for (NSUInteger i = 0; i < _rows.count; i++) {
        if ([_rows[i].videoId isEqualToString:_want[i].videoId]) continue;
        [_rows setArray:[_want subarrayWithRange:NSMakeRange(0, _rows.count)]];
        [_table reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationFade];
        return;
    }
    if (before == _want.count) { [_timer invalidate]; _timer = nil; return; }
    [_rows addObject:_want[before]];
    [self change:[NSIndexSet indexSetWithIndex:before] in:YES before:before];
}

- (void)change:(NSIndexSet *)places in:(BOOL)in before:(NSUInteger)before {
    NSMutableArray<NSIndexPath *> *songs = [NSMutableArray array], *blanks = [NSMutableArray array];
    [places enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [songs addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]]; }];
    NSInteger was = Blanks(before), now = Blanks(_rows.count);
    for (NSInteger i = MIN(was, now); i < MAX(was, now); i++) [blanks addObject:[NSIndexPath indexPathForRow:i inSection:1]];
    [_table performBatchUpdates:^{
        if (in) [self->_table insertRowsAtIndexPaths:songs withRowAnimation:UITableViewRowAnimationTop];
        else [self->_table deleteRowsAtIndexPaths:songs withRowAnimation:UITableViewRowAnimationFade];
        if (now < was) [self->_table deleteRowsAtIndexPaths:blanks withRowAnimation:UITableViewRowAnimationFade];
        else if (now > was) [self->_table insertRowsAtIndexPaths:blanks withRowAnimation:UITableViewRowAnimationFade];
    } completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section ? Blanks(_rows.count) : (NSInteger)_rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"blank" forIndexPath:indexPath];
        cell.contentView.alpha = MAX(0.25, 1 - 0.14 * indexPath.row);
        return cell;
    }
    MXListCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:indexPath];
    MXMadeSong *s = _rows[indexPath.row];
    [cell showSong:s.videoId title:s.title note:s.note isNew:s.isNew mark:nil saying:nil];
    return cell;
}

@end
