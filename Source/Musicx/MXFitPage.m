#import "MXFitPage.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"
#import "MXListViews.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"

static const NSUInteger kClosest = 200; // “songs like …”: every song is, more or less

@interface MXFitPage () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end

@implementation MXFitPage {
    MXPicking *_work;
    NSArray<YTMUTrack *> *_sure, *_unheard, *_sureShown, *_unheardShown; // with those left out in their places
    BOOL _counted;
    MXTableView *_table;
    MXPickBar *_bar;
    MXTap *_play;
    UIControl *_back;
    UILabel *_title, *_text;
    UITextField *_field;
    UIView *_head;
}

- (instancetype)initWithPicking:(MXPicking *)work {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _work = work;
        self.title = @"Songs in it";
    }
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    MXFill([MXDreamBackgroundView new], self.view, 0, 0, 0);
    _table = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 64;
    _table.cellLayoutMarginsFollowReadableWidth = NO;
    _table.dataSource = self;
    _table.delegate = self;
    [_table registerClass:[MXListCell class] forCellReuseIdentifier:@"song"];
    MXFill(_table, self.view, 0, 0, 0);

    _title = MXLabel(@"Looking through your songs…", 19, UIFontWeightBold, MXDream.text);
    _title.accessibilityTraits = UIAccessibilityTraitHeader;
    _text = MXLabel(nil, 15, UIFontWeightRegular, MXDream.secondaryText);
    _field = MXSearchField(@"Find a song or an artist");
    _field.delegate = self;
    _field.hidden = YES;
    [_field addTarget:self action:@selector(filter) forControlEvents:UIControlEventEditingChanged];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _text, _field]];
    head.axis = UILayoutConstraintAxisVertical;
    head.spacing = 3;
    [head setCustomSpacing:14 afterView:_text];
    _head = MXInset(head, 8, 20, 10);
    _table.tableHeaderView = _head;

    __weak typeof(self) weakSelf = self;
    _back = MXButton(@"All back", nil, NO, 54, ^{ [weakSelf allBack]; });
    _play = MXPlayDisc(54, @"these now", ^{ if (weakSelf.onPlay) weakSelf.onPlay(); });
    UIControl *make = MXButton(@"Make it", MXNarrow() ? nil : @"sparkles", YES, 54, ^{ if (weakSelf.onMake) weakSelf.onMake(); });
    _bar = [[MXPickBar alloc] initWithButtons:@[_back, _play, make]];
    _bar.quiet = YES;
    _bar.onWay = ^(YTMUPickWay *w) { [weakSelf take:w]; };
    [_bar addTo:self scroll:_table];
    MXStyleBar(self);
    [self showButtons];
    [self look];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak typeof(self) weakSelf = self;
    _work.onCount = ^{ [weakSelf counted]; };
    [self counted];
    MXTurn(_play, _turning);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat wide = _table.bounds.size.width, high = MXHeightOf(_head, wide);
    if (fabs(_head.frame.size.height - high) < 0.5 && fabs(_head.frame.size.width - wide) < 0.5) return;
    _head.frame = CGRectMake(0, 0, wide, high);
    _table.tableHeaderView = _head;
}

- (void)setTurning:(BOOL)turning {
    _turning = turning;
    MXTurn(_play, turning);
}

- (void)counted {
    [_bar show:_work];
    YTMUFitting *f = _work.fitting;
    if (!f || !_sure) return;
    _title.text = [_work.picker titleFor:f];
    _title.alpha = _work.counting ? 0.55 : 1;
    [self.view setNeedsLayout];
}

- (void)showButtons {
    _back.enabled = _work.picker.query.leftOut.count > 0;
    _back.alpha = _back.enabled ? 1 : 0.4;
}

// All that fit when none is left out, so that one tapped away stays where it was.
- (void)look {
    YTMUVibeQuery *q = [_work.picker.query copy];
    q.leftOut = @[];
    __weak typeof(self) weakSelf = self;
    [[MXDeck shared] count:q among:_work.picker.songs still:^BOOL { return weakSelf != nil; } then:^(YTMUFitting *f) { [weakSelf show:f]; }];
}

- (void)show:(YTMUFitting *)f {
    _counted = f.counted;
    _sure = f.counted || f.sure.count <= kClosest ? f.sure : [f.sure subarrayWithRange:NSMakeRange(0, kClosest)];
    _unheard = f.counted ? f.unheard : @[];
    _text.text = !_sure.count && !_unheard.count ? @"None of your songs fit. What's new to you is found when the list is made."
        : _counted ? @"A list is picked from these. Tap one to leave it out." : @"The closest ones first. Tap one to leave it out.";
    _field.hidden = _sure.count + _unheard.count < 15;
    [self filter];
    [self counted];
    [self.view setNeedsLayout];
}

- (void)filter {
    NSString *typed = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<YTMUTrack *> *(^those)(NSArray<YTMUTrack *> *) = ^NSArray<YTMUTrack *> *(NSArray<YTMUTrack *> *songs) {
        if (!typed.length) return songs ?: @[];
        NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
        for (YTMUTrack *t in songs) {
            NSString *all = [NSString stringWithFormat:@"%@ %@", t.title ?: @"", t.artist ?: @""];
            if ([all rangeOfString:typed options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound) [out addObject:t];
        }
        return out;
    };
    _sureShown = those(_sure);
    _unheardShown = those(_unheard);
    [_table reloadData];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }

- (void)take:(YTMUPickWay *)way {
    [_work.picker take:way];
    [self changed];
    [self look]; // others fit now
}

- (void)allBack {
    [_work.picker allBack];
    [self changed];
    [_table reloadData];
}

- (void)changed {
    [_work changed];
    if (self.onChange) self.onChange();
    [self showButtons];
    [self counted];
}

#pragma mark - The list

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)(section ? _unheardShown : _sureShown).count; }

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    MXListCell *cell = [table dequeueReusableCellWithIdentifier:@"song" forIndexPath:path];
    [self show:path in:cell];
    return cell;
}

- (void)show:(NSIndexPath *)path in:(MXListCell *)cell {
    YTMUTrack *t = (path.section ? _unheardShown : _sureShown)[(NSUInteger)path.row];
    BOOL out = [_work.picker.query.leftOut containsObject:t.videoId ?: @""];
    [cell showSong:t.videoId title:t.title note:t.artist isNew:NO mark:out ? @"circle" : @"checkmark.circle.fill" saying:out ? @"Left out" : @"In it"];
    cell.contentView.alpha = out ? 0.45 : 1;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:NO];
    YTMUTrack *t = (path.section ? _unheardShown : _sureShown)[(NSUInteger)path.row];
    if (!t.videoId.length) return;
    [MXDream select];
    [_work.picker leaveOut:t.videoId];
    MXListCell *cell = (MXListCell *)[table cellForRowAtIndexPath:path];
    if (cell) [self show:path in:cell];
    [self changed];
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    if (!section || !_unheardShown.count) return nil;
    NSUInteger n = _unheard.count;
    UILabel *title = MXLabel([NSString stringWithFormat:@"%lu more might fit", (unsigned long)n], 16, UIFontWeightBold, MXDream.text);
    UILabel *text = MXLabel(n == 1 ? @"Musicx hasn't listened to it yet. It will, before it uses it." : @"Musicx hasn't listened to them yet. It will, before it uses them.", 14.5, UIFontWeightRegular, MXDream.secondaryText);
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[title, text]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 4;
    UIView *box = [UIView new];
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    box.layer.cornerRadius = 14;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    MXFill(words, box, 14, 16, 14);
    return MXInset(box, 18, 16, 8);
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section { return section && _unheardShown.count ? UITableViewAutomaticDimension : CGFLOAT_MIN; }
- (CGFloat)tableView:(UITableView *)table estimatedHeightForHeaderInSection:(NSInteger)section { return section && _unheardShown.count ? 100 : 1; }
- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section { return nil; }
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section { return CGFLOAT_MIN; }

@end
