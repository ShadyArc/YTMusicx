#import "MXStudioPrivate.h"
#import "MXStartPages.h"
#import "MXAddSongs.h"
#import "MXChips.h"
#import "MXListEdit.h"
#import "MXPlayer.h"
#import "MXPrefs.h"
#import "MXSmoothChanges.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMURules.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUUsual.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

// The playlist: its cover, its flow, its songs, and every way to change it. Each change is made on the
// engine's own queue, one after another, and can be undone.

static NSString *const kHint = @"Ask for any change…";

static NSString *Upper(NSString *s) { return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s; }
static NSString *Trimmed(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }
static UIColor *White(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

static UIStackView *Column(NSArray<UIView *> *views, CGFloat spacing) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = spacing;
    return s;
}

static UILabel *Centred(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *l = MXLabel(text, size, weight, color);
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

#pragma mark - What they asked for

// A finished playlist's request as chips; what's changed on them is made at once.
@interface MXAskedSheet : MXSheet
+ (instancetype)sheetFor:(YTMUVibeQuery *)query words:(NSString *)words by:(NSString *)by change:(void (^)(NSDictionary *settings))change;
@end

@implementation MXAskedSheet {
    YTMUVibeQuery *_query;
    NSMutableDictionary *_new;
    UIStackView *_chips;
    UIControl *_go;
}

+ (instancetype)sheetFor:(YTMUVibeQuery *)query words:(NSString *)words by:(NSString *)by change:(void (^)(NSDictionary *))change {
    MXAskedSheet *sheet = [[self alloc] initWithTitle:@"What you asked for" text:nil];
    sheet->_query = query;
    sheet->_new = [NSMutableDictionary dictionary];
    if (words.length) [sheet addView:MXInset(MXLabel([NSString stringWithFormat:@"“%@”", words], 15.5, UIFontWeightRegular, MXDream.text), 2, 20, 6)];
    [sheet addView:MXInset(MXLabel(by, 13.5, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 12)];
    sheet->_chips = Column(@[], 0);
    [sheet addView:MXInset(sheet->_chips, 0, 16, 16)];
    __weak MXAskedSheet *weakSheet = sheet;
    sheet->_go = MXButton(@"Change the playlist", nil, YES, 50, ^{
        MXAskedSheet *s = weakSheet;
        NSDictionary *settings = s ? [s->_new copy] : nil;
        [s closeThen:^{ if (settings.count) change(settings); }];
    });
    sheet->_go.hidden = YES;
    UIStackView *box = Column(@[sheet->_go], 0);
    [sheet addView:MXInset(box, 0, 16, 8)];
    [sheet fill];
    return sheet;
}

- (YTMUVibeQuery *)now { return _new.count ? [_query with:_new] : _query; }

- (YTMUChip *)chipOf:(NSString *)kind text:(NSString *)text {
    NSUInteger usual = [YTMUUsual shared].songs ?: 25;
    YTMUChip *same = nil;
    for (YTMUChip *c in [YTMUChips in:[self now] usual:usual]) {
        if (![c.kind isEqualToString:kind]) continue;
        if (!text || [c.text isEqualToString:text]) return c;
        same = same ?: c;
    }
    if (same) return same;
    for (YTMUChip *c in [YTMUChips toAddTo:[self now] usual:usual]) if ([c.kind isEqualToString:kind]) return c;
    return nil;
}

- (void)fill {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (YTMUChip *c in [YTMUChips in:[self now] usual:[YTMUUsual shared].songs ?: 25]) {
        NSString *kind = c.kind, *text = c.text;
        [views addObject:MXChip(text, MXChipSymbol(kind), YES, ^{ [weakSelf open:[weakSelf chipOf:kind text:text]]; })];
    }
    [views addObject:MXChip(@"Add", @"plus", NO, ^{ [weakSelf addChip]; })];
    for (UIView *v in [_chips.arrangedSubviews copy]) [v removeFromSuperview];
    [_chips addArrangedSubview:[[MXFlow alloc] initWithViews:views]];
    BOOL same = !_new.count || ![YTMUChips whatChanged:_query to:[self now]];
    if (_go.hidden != same) _go.hidden = same;
}

- (void)addChip {
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    [[MXChipSheet adding:[YTMUChips toAddTo:[self now] usual:[YTMUUsual shared].songs ?: 25] then:^(YTMUChip *chip) { [weakSelf open:chip]; }] showFrom:self];
}

- (void)open:(YTMUChip *)chip {
    if (!chip) return;
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    [[MXChipSheet sheetFor:chip pick:^YTMUChip *(NSDictionary *settings) {
        MXAskedSheet *s = weakSelf;
        if (!s) return nil;
        [s->_new addEntriesFromDictionary:settings];
        [s fill];
        return [s chipOf:chip.kind text:nil];
    } typed:^NSDictionary *(NSString *text, YTMUChip *now) {
        YTMUVibeQuery *q = [weakSelf now];
        return q ? [YTMUChips typed:text for:now in:q] : nil;
    }] showFrom:self];
}

@end

#pragma mark -

@implementation MXShownList
+ (instancetype)of:(NSArray<YTMUPlaylistItem *> *)items in:(YTMUPlaylistEngine *)engine {
    MXShownList *l = [self new];
    l->_items = [items copy];
    l->_sections = [[engine sectionsOf:items] copy];
    l->_versions = [[engine versions:items] copy];
    l->_query = [engine.query copy];
    l->_shortfall = [engine.shortfallNote copy];
    l->_seconds = [engine secondsOfAll:items];
    l->_mixes = [YTMUPlaylistEngine mixesIn:items];
    l->_canUndo = engine.canUndo;
    l->_canRedo = engine.canRedo;
    return l;
}
@end

#pragma mark -

@implementation MXStudioViewController (List)

- (BOOL)saved { return self.savedPlaylistId.length && self.items.count && [self.savedIds isEqualToArray:[self ids]]; }

- (NSArray<NSString *> *)ids {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.items) if (it.track.videoId.length) [ids addObject:it.track.videoId];
    return ids;
}

- (NSUInteger)placeOf:(YTMUPlaylistItem *)item { return item ? [self.items indexOfObjectIdenticalTo:item] : NSNotFound; }

#pragma mark - Building

- (void)buildResult {
    MXTableView *t = [[MXTableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    t.backgroundColor = [UIColor clearColor];
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.showsVerticalScrollIndicator = NO;
    t.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 60;
    t.dataSource = self;
    t.delegate = self;
    [t registerClass:[MXListCell class] forCellReuseIdentifier:@"song"];
    self.tableView = t;
    [self fill:t];

    __weak typeof(self) weakSelf = self;
    self.changeBar = [UIView new];
    MXShade *shade = [MXShade new];
    MXScrollView *quick = [MXScrollView new];
    quick.showsHorizontalScrollIndicator = NO;
    quick.alwaysBounceHorizontal = YES;
    quick.contentInset = UIEdgeInsetsMake(0, 16, 0, 16);
    self.quickRow = [UIStackView new];
    self.quickRow.spacing = 8;
    [quick addSubview:self.quickRow];
    self.changeField = [MXChangeField new];
    self.changeField.hint = kHint;
    self.changeField.onSend = ^(NSString *text) { [weakSelf refineWith:text]; };
    if ([MXTalk allowedInThisBuild]) self.changeField.onTalk = ^{ [weakSelf talkForChange]; };
    for (UIView *v in @[shade, quick, self.changeField]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.changeBar addSubview:v]; }
    self.quickRow.translatesAutoresizingMaskIntoConstraints = self.changeBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.changeBar];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.changeBottom = [self.changeBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8];
    NSLayoutConstraint *wide = [self.changeField.widthAnchor constraintEqualToAnchor:self.changeBar.widthAnchor constant:-24];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        self.changeBottom, wide,
        [self.changeBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.changeBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [shade.topAnchor constraintEqualToAnchor:self.changeBar.topAnchor constant:-36],
        [shade.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [shade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [shade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [quick.topAnchor constraintEqualToAnchor:self.changeBar.topAnchor],
        [quick.leadingAnchor constraintEqualToAnchor:self.changeBar.leadingAnchor],
        [quick.trailingAnchor constraintEqualToAnchor:self.changeBar.trailingAnchor],
        [quick.heightAnchor constraintEqualToConstant:40],
        [self.quickRow.leadingAnchor constraintEqualToAnchor:quick.contentLayoutGuide.leadingAnchor],
        [self.quickRow.trailingAnchor constraintEqualToAnchor:quick.contentLayoutGuide.trailingAnchor],
        [self.quickRow.topAnchor constraintEqualToAnchor:quick.contentLayoutGuide.topAnchor],
        [self.quickRow.bottomAnchor constraintEqualToAnchor:quick.contentLayoutGuide.bottomAnchor],
        [self.quickRow.heightAnchor constraintEqualToAnchor:quick.frameLayoutGuide.heightAnchor],
        [self.changeField.topAnchor constraintEqualToAnchor:quick.bottomAnchor constant:10],
        [self.changeField.bottomAnchor constraintEqualToAnchor:self.changeBar.bottomAnchor],
        [self.changeField.centerXAnchor constraintEqualToAnchor:self.changeBar.centerXAnchor],
        [self.changeField.widthAnchor constraintLessThanOrEqualToConstant:616],
    ]];
}

- (void)updateTableInsets {
    CGFloat bottom = self.state == MXStudioStateResult ? self.changeBar.frame.size.height + 24 + self.keyboardLift : 20;
    UIEdgeInsets inset = UIEdgeInsetsMake(56, 0, bottom, 0);
    if (UIEdgeInsetsEqualToEdgeInsets(self.tableView.contentInset, inset)) return;
    self.tableView.contentInset = inset;
    self.tableView.verticalScrollIndicatorInsets = inset;
}

// Undo and Redo at the top, and whether it's saved.
- (void)updateListButtons {
    BOOL here = self.state == MXStudioStateResult;
    NSArray *each = @[@[self.undoButton, @(self.shown.canUndo)], @[self.redoButton, @(self.shown.canRedo)]];
    for (NSArray *b in each) {
        BOOL can = [b[1] boolValue];
        ((UIView *)b[0]).alpha = !here ? 0 : can ? 1 : 0.35;
        ((UIControl *)b[0]).enabled = here && can;
    }
    if (self.saveAct) { BOOL saved = [self saved]; MXSetAct(self.saveAct, saved ? @"checkmark" : @"bookmark", saved ? @"Saved" : @"Save"); }
}

- (void)rebuildQuick {
    for (UIView *v in [self.quickRow.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    void (^add)(NSString *, NSString *, void (^)(void)) = ^(NSString *text, NSString *symbol, void (^tapped)(void)) {
        MXTap *chip = MXChip(text, symbol, NO, tapped);
        chip.backgroundColor = [UIColor colorWithRed:0.17 green:0.155 blue:0.18 alpha:1]; // songs go by behind it
        [weakSelf.quickRow addArrangedSubview:chip];
    };
    NSUInteger kept = 0;
    for (YTMUPlaylistItem *it in self.items) if (it.held) kept++;
    if (kept && kept < self.items.count) add([NSString stringWithFormat:@"Keep %lu, remake the rest", (unsigned long)kept], @"lock", ^{ [weakSelf remake]; });
    for (NSArray<NSString *> *c in [YTMUChips quickChangesFor:self.shown.query songs:self.items.count seconds:self.shown.seconds]) add(c[0], nil, ^{ [weakSelf refineWith:c[1] known:YES]; });
}

#pragma mark - The top of it

- (UIView *)flowCard {
    if (self.items.count < 3) return nil;
    UILabel *name = MXLabel(@"Flow", 16, UIFontWeightBold, MXDream.text);
    UILabel *shape = MXLabel(self.shown.query.stages.count ? @"In parts" : MXShapeName(self.shown.query.arc), 14.5, UIFontWeightMedium, MXDream.secondaryText);
    shape.numberOfLines = 1;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:MXSymbol(@"chevron.down", 12, UIImageSymbolWeightSemibold)];
    arrow.tintColor = MXDream.secondaryText;
    for (UIView *v in @[shape, arrow]) [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[name, shape, arrow]];
    top.spacing = 6;
    top.alignment = UIStackViewAlignmentCenter;
    MXFlowLine *line = [MXFlowLine new];
    [line show:self.items];
    UIStackView *in = Column(@[top, line], 10);
    NSUInteger changes = self.items.count - 1;
    NSString *mixing = nil;
    if (self.shown.mixes && [MXSmoothChanges isEnabled] && !MXPrefBool(MXNeverMixKey)) {
        mixing = self.shown.mixes >= changes ? [NSString stringWithFormat:@"All %lu song changes can mix beat to beat", (unsigned long)changes]
                                       : [NSString stringWithFormat:@"%lu of %lu song changes can mix beat to beat", (unsigned long)self.shown.mixes, (unsigned long)changes];
        UIImageView *wave = [[UIImageView alloc] initWithImage:MXSymbol(@"waveform", 14, UIImageSymbolWeightMedium)];
        wave.tintColor = MXDream.accent;
        [wave setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *mix = [[UIStackView alloc] initWithArrangedSubviews:@[wave, MXLabel(mixing, 14, UIFontWeightRegular, MXDream.secondaryText)]];
        mix.spacing = 8;
        mix.alignment = UIStackViewAlignmentCenter;
        [in addArrangedSubview:mix];
    }
    MXTap *card = [MXTap new];
    card.backgroundColor = White(0.09);
    card.layer.cornerRadius = 12;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [card hold:in top:15 side:16 bottom:14];
    __weak typeof(self) weakSelf = self;
    card.onTap = ^{ [weakSelf openFlow]; };
    card.accessibilityLabel = [NSString stringWithFormat:@"Flow: %@. %@", shape.text, mixing ?: @""];
    card.accessibilityHint = @"Double tap to change how it moves";
    return card;
}

- (void)rebuildHero {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : self.view.bounds.size.width;
    CGFloat inside = MIN(560, width - 32), side = MIN(222, width * 0.56);
    UIView *hero = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 600)];
    __weak typeof(self) weakSelf = self;

    UIImageView *cover = [[UIImageView alloc] initWithImage:self.cover];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 8;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    UIView *under = [UIView new];
    under.layer.shadowOpacity = 0.5;
    under.layer.shadowRadius = 26;
    under.layer.shadowOffset = CGSizeMake(0, 14);
    under.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:8].CGPath;
    MXFill(cover, under, 0, 0, 0);
    UIStackView *middle = Column(@[under], 0);
    middle.alignment = UIStackViewAlignmentCenter;
    [NSLayoutConstraint activateConstraints:@[[under.widthAnchor constraintEqualToConstant:side], [under.heightAnchor constraintEqualToConstant:side]]];

    UILabel *title = Centred(self.playlistTitle ?: @"Your Mix", 26, UIFontWeightBold, MXDream.text);
    title.numberOfLines = 3;
    MXTap *name = [MXTap new];
    [name hold:title top:4 side:8 bottom:2];
    name.accessibilityLabel = title.text;
    name.accessibilityTraits = UIAccessibilityTraitHeader | UIAccessibilityTraitButton;
    name.accessibilityHint = @"Double tap to rename it";
    name.onTap = ^{ [weakSelf rename]; };

    NSString *line = [YTMUChips lineFor:self.shown.query songs:self.items.count seconds:self.shown.seconds];
    UILabel *about = Centred(self.madeFrom ? [NSString stringWithFormat:@"%@ · %@", line, self.madeFrom] : line, 14.5, UIFontWeightRegular, MXDream.secondaryText);
    about.numberOfLines = 3;
    MXTap *asked = [MXTap new];
    [asked hold:about top:2 side:8 bottom:4];
    asked.accessibilityLabel = about.text;
    asked.accessibilityHint = @"Double tap to change what you asked for";
    asked.onTap = ^{ [weakSelf openAsked]; };

    // The buttons, their circles in line with the larger one to play.
    BOOL saved = [self saved];
    self.saveAct = MXAct(saved ? @"checkmark" : @"bookmark", saved ? @"Saved" : @"Save", NO, ^{ [weakSelf save]; });
    MXTap *play = MXAct(@"play.fill", saved ? @"Play" : @"Play without saving", YES, ^{ [weakSelf playAll]; });
    NSString *list = [UIImage systemImageNamed:@"checklist"] ? @"checklist" : @"list.bullet";
    UIStackView *acts = [[UIStackView alloc] initWithArrangedSubviews:@[
        MXInset(self.saveAct, 8, 0, 0),
        MXInset(MXAct(@"plus", @"Add", NO, ^{ [weakSelf openAdd]; }), 8, 0, 0),
        play,
        MXInset(MXAct(list, @"Edit", NO, ^{ [weakSelf openEdit]; }), 8, 0, 0),
        MXInset(MXAct(@"ellipsis", @"More", NO, ^{ [weakSelf openMore]; }), 8, 0, 0),
    ]];
    acts.alignment = UIStackViewAlignmentTop;
    acts.distribution = UIStackViewDistributionEqualSpacing;

    NSMutableArray<UIView *> *all = [@[middle, name, asked] mutableCopy];
    // When fewer songs fit than were asked for: how many, and what to do about it.
    if (self.shown.shortfall.length) [all addObject:Centred(self.shown.shortfall, 14, UIFontWeightMedium, MXDream.text)];
    UIView *row = MXInset(acts, 0, 10, 0);
    [all addObject:row];
    // How the songs tried from here went. Trying a song out doesn't teach the taste.
    NSString *score = [YTMUListenLog scorecardFor:[[YTMUListenLog shared] tryingOutFor:[self ids]] of:self.items.count];
    if (score) [all addObject:Centred(score, 13.5, UIFontWeightMedium, MXDream.accent)];
    UIView *flow = [self flowCard];
    if (flow) [all addObject:flow];
    UIStackView *stack = Column(all, 14);
    [stack setCustomSpacing:18 afterView:middle];
    [stack setCustomSpacing:0 afterView:name];
    [stack setCustomSpacing:22 afterView:score ? all[all.count - (flow ? 2 : 1)] : row];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [hero addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:hero.topAnchor constant:8],
        [stack.bottomAnchor constraintEqualToAnchor:hero.bottomAnchor constant:-4],
        [stack.centerXAnchor constraintEqualToAnchor:hero.centerXAnchor],
        [stack.widthAnchor constraintEqualToConstant:inside],
    ]];
    self.tableView.tableHeaderView = hero;
    [self sizeHero];
}

- (void)sizeHero {
    UIView *hero = self.tableView.tableHeaderView;
    CGFloat w = self.tableView.bounds.size.width;
    if (!hero || w <= 0) return;
    CGSize size = [hero systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                      withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(hero.frame.size.height - size.height) < 0.5 && fabs(hero.frame.size.width - w) < 0.5) return;
    hero.frame = CGRectMake(0, 0, w, size.height);
    self.tableView.tableHeaderView = hero;
}

- (void)show:(MXShownList *)list {
    self.shown = list;
    [self.background setMoodEnergy:self.shown.query.energy valence:self.shown.query.valence animated:YES];
    [self rebuildHero];
    [self rebuildQuick];
    [self updateListButtons];
    [self.tableView reloadData];
}

#pragma mark - The songs

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)self.shown.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.shown.sections[section].range.length; }

- (YTMUPlaylistItem *)itemAt:(NSIndexPath *)path {
    if (path.section >= (NSInteger)self.shown.sections.count) return nil;
    NSUInteger i = self.shown.sections[path.section].range.location + (NSUInteger)path.row;
    return i < self.items.count ? self.items[i] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    MXListCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:path];
    YTMUPlaylistItem *item = [self itemAt:path];
    __weak typeof(self) weakSelf = self;
    __weak YTMUPlaylistItem *weakItem = item;
    [cell show:item more:^{ [weakSelf openSong:weakItem]; }];
    cell.fresh = item.track.videoId && [self.fresh containsObject:item.track.videoId];
    return cell;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    YTMUListSection *s = self.shown.sections[section];
    UILabel *name = MXLabel(s.title, 17, UIFontWeightBold, MXDream.text);
    name.accessibilityTraits = UIAccessibilityTraitHeader;
    UILabel *count = MXLabel(s.range.length == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)s.range.length], 14, UIFontWeightRegular, MXDream.secondaryText);
    [count setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[name, count]];
    line.alignment = UIStackViewAlignmentCenter;
    return MXInset(line, section ? 16 : 20, 16, 6);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return UITableViewAutomaticDimension; }
- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForHeaderInSection:(NSInteger)section { return 44; }
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section { return nil; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return CGFLOAT_MIN; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    NSUInteger i = [self placeOf:[self itemAt:path]];
    if (i == NSNotFound || self.busy) return;
    [MXDream tap];
    [self playFrom:i];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    YTMUPlaylistItem *item = [self itemAt:path];
    if (self.busy || !item) return nil;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        done(NO); // the list is shown anew once it's out
        [self do:YTMUEditRemove to:item];
    }];
    remove.backgroundColor = [UIColor colorWithRed:0.78 green:0.16 blue:0.24 alpha:1];
    remove.image = [UIImage systemImageNamed:@"trash"];
    UIContextualAction *swap = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Swap" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        done(YES);
        [self do:YTMUEditSwap to:item];
    }];
    swap.backgroundColor = MXDream.control;
    swap.image = [UIImage systemImageNamed:@"arrow.2.circlepath"];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove, swap]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    YTMUPlaylistItem *item = [self itemAt:path];
    if (self.busy || !item) return nil;
    BOOL held = item.held;
    UIContextualAction *keep = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:held ? @"Let go" : @"Keep" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        done(YES);
        [self do:held ? YTMUEditUnlock : YTMUEditLock to:item];
    }];
    keep.backgroundColor = MXDream.control;
    keep.image = [UIImage systemImageNamed:held ? @"lock.open.fill" : @"lock.fill"];
    UIContextualAction *more = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"More like this" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        done(YES);
        [self moreLike:item];
    }];
    more.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1];
    more.image = [UIImage systemImageNamed:@"sparkles"];
    return [UISwipeActionsConfiguration configurationWithActions:@[keep, more]];
}

#pragma mark - Making a change

- (void)run:(MXListWork)work at:(NSString *)doing then:(void (^)(BOOL, NSString *))then {
    if (!self.engine || !self.items.count) return;
    if (self.busy) { if (then) then(NO, @"One moment: the last change isn't done yet"); return; }
    self.busy = YES;
    NSArray<YTMUPlaylistItem *> *before = self.items;
    YTMUPlaylistEngine *engine = self.engine;
    NSUInteger token = self.generation;
    __block BOOL over = NO;
    __weak typeof(self) weakSelf = self;
    void (^shows)(void) = ^{
        MXStudioViewController *s = weakSelf;
        if (over || !s || s.generation != token) return;
        s.changeField.working = YES;
        s.changeField.hint = doing ?: @"One moment…";
        [s.changeField.progress setProgress:0.03];
    };
    // Most are done at once: only one that takes a while shows that it's being made.
    if (doing) shows(); else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), shows);
    YTMUProgress report = ^(NSString *text, double fraction) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (over || !s || s.generation != token || !s.changeField.working) return;
            if (text.length) s.changeField.hint = text;
            [s.changeField.progress setProgress:MAX(0.03, MIN(1, fraction))];
        });
    };
    dispatch_async(self.engineQueue, ^{
        NSString *said = nil;
        NSArray<YTMUPlaylistItem *> *now = work(engine, before, &said, report);
        BOOL changed = now.count > 0;
        MXShownList *list = changed ? [MXShownList of:now in:engine] : nil;
        NSMutableSet<NSString *> *fresh = [NSMutableSet set];
        if (changed) {
            if (!said.length) said = list.versions.firstObject.text;
            NSArray *old = [before valueForKeyPath:@"track.videoId"], *ids = [now valueForKeyPath:@"track.videoId"];
            [fresh addObjectsFromArray:ids];
            [fresh minusSet:[NSSet setWithArray:old]];
            if (!fresh.count && ids.count == old.count && ![ids isEqualToArray:old]) // moved
                [[engine lastIn:now] enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (i < ids.count) [fresh addObject:ids[i]]; }];
            if (fresh.count >= now.count) [fresh removeAllObjects];
        }
        NSString *what = Upper(said);
        dispatch_async(dispatch_get_main_queue(), ^{
            over = YES;
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return; // started over meanwhile
            s.busy = NO;
            s.changeField.working = NO;
            s.changeField.hint = kHint;
            if (changed) {
                s.fresh = fresh;
                [UIView transitionWithView:s.tableView duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                                animations:^{ [s show:list]; } completion:nil];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf settle:fresh]; });
            }
            if (then) then(changed, what);
        });
    });
}

// Seen by now: they look like the rest again.
- (void)settle:(NSSet<NSString *> *)fresh {
    if (![self.fresh isEqualToSet:fresh]) return; // another change came
    self.fresh = nil;
    [UIView animateWithDuration:0.8 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UITableViewCell *cell in self.tableView.visibleCells) if ([cell isKindOfClass:[MXListCell class]]) ((MXListCell *)cell).fresh = NO;
    } completion:nil];
}

- (void)change:(MXListWork)work { [self change:work at:nil]; }

- (void)change:(MXListWork)work at:(NSString *)doing {
    __weak typeof(self) weakSelf = self;
    [self run:work at:doing then:^(BOOL changed, NSString *said) { [weakSelf tell:said changed:changed]; }];
}

- (void)tell:(NSString *)said changed:(BOOL)changed {
    if (changed) [MXDream success]; else [MXDream warning];
    __weak typeof(self) weakSelf = self;
    [MXUndoToast show:said.length ? said : changed ? @"Done" : @"Nothing else fits there" in:self.view above:self.changeBar undo:changed && self.shown.canUndo ? ^{ [weakSelf undo]; } : nil];
}

- (void)lookUp:(id (^)(YTMUPlaylistEngine *, NSArray<YTMUPlaylistItem *> *))work then:(void (^)(id))then {
    YTMUPlaylistEngine *engine = self.engine;
    NSArray<YTMUPlaylistItem *> *items = self.items;
    NSUInteger token = self.generation;
    if (!engine || !self.engineQueue) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.engineQueue, ^{
        id found = work(engine, items);
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) then(found); });
    });
}

- (void)do:(YTMUEditAct)act to:(YTMUPlaylistItem *)item {
    [MXDream tap];
    if (act == YTMUEditRemove && self.items.count < 2) { [self tell:@"It's the only song left" changed:NO]; return; }
    [self change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSUInteger i = [items indexOfObjectIdenticalTo:item];
        if (i == NSNotFound) return nil;
        NSArray *now = [e do:act with:[NSIndexSet indexSetWithIndex:i] in:items summary:said progress:progress];
        return e.changed ? now : nil;
    }];
}

- (void)moreLike:(YTMUPlaylistItem *)item {
    [self change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSArray *now = [e moreLike:item in:items summary:said progress:progress];
        return e.changed ? now : nil;
    }];
}

- (void)remake {
    [self change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSArray *now = [e remake:items summary:said progress:progress];
        return e.changed ? now : nil;
    } at:@"Picking new songs around them…"];
}

- (void)undo { [self goBack:YES]; }
- (void)redo { [self goBack:NO]; }

- (void)goBack:(BOOL)back {
    if (self.busy) return;
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    [self run:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSString *last = [e versions:items].firstObject.text;
        NSArray *now = back ? [e undo:items] : [e redo:items];
        if (!back) last = now ? [e versions:now].firstObject.text : nil;
        *said = !now ? (back ? @"Nothing to undo" : @"Nothing to redo") : [NSString stringWithFormat:back ? @"Undone: %@" : @"Done again: %@", last ?: @"the last change"];
        return now;
    } at:nil then:^(BOOL changed, NSString *said) {
        MXStudioViewController *s = weakSelf;
        [MXUndoToast show:said in:s.view above:s.changeBar undo:nil];
    }];
}

// A change in their own words.
- (void)refineWith:(NSString *)text { [self refineWith:text known:NO]; }

// known: words the phone understands for sure, so no AI is asked.
- (void)refineWith:(NSString *)text known:(BOOL)known {
    text = Trimmed(text);
    if (self.busy || !self.engine || !text.length) return;
    [MXDream tap];
    [self.view endEditing:YES];
    [MXUndoToast hideIn:self.view];
    NSString *typed = known ? nil : self.changeField.text, *playing = [MXPlayer playingId];
    if (!known) self.changeField.text = nil;
    __block NSString *model = nil;
    __weak typeof(self) weakSelf = self;
    [self run:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        NSInteger here = -1; // "this one"
        for (YTMUPlaylistItem *it in items) {
            if (playing.length && [it.track.videoId isEqualToString:playing]) here = (NSInteger)titles.count;
            [titles addObject:[it label]];
        }
        if (!known && [YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking]) progress([NSString stringWithFormat:@"%@ is reading your change…", [YTMUAIClient modelName]], 0.05);
        BOOL usedAI = NO;
        YTMURefinement *r = known ? [YTMUVibeInterpreter localRefine:e.query with:text currentTitles:titles here:here last:[e lastIn:items]]
            : [YTMUVibeInterpreter refine:e.query with:[[YTMURules shared] changed:text] ?: text currentTitles:titles facts:[e factsOf:items] here:here last:[e lastIn:items] usedAI:&usedAI];
        model = usedAI ? [YTMUAIClient modelName] : nil; // named now: another can take over later
        if (!r.understood || !r.query) {
            *said = r.explanation.length ? r.explanation : @"I didn't get that. Try “calmer”, “swap the slow ones” or “put this one first”.";
            return nil;
        }
        NSArray *now = [e apply:r to:items summary:said progress:^(NSString *t, double fraction) { progress(t, 0.1 + 0.88 * MAX(0, MIN(1, fraction))); }];
        if (now.count && e.changed) return now;
        if (!(*said).length) *said = @"Couldn't find songs for that change";
        return nil;
    } at:known ? nil : @"Reading your change…" then:^(BOOL changed, NSString *said) {
        MXStudioViewController *s = weakSelf;
        if (changed && model) s.understoodBy = model;
        if (!changed && typed.length && !s.changeField.text.length) s.changeField.text = typed; // so it can be fixed
        [s tell:said changed:changed];
    }];
}

#pragma mark - One song

- (UIView *)box:(NSString *)name symbol:(NSString *)symbol then:(void (^)(void))then {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 19, UIImageSymbolWeightMedium)];
    icon.tintColor = MXDream.text;
    icon.contentMode = UIViewContentModeCenter;
    [icon.heightAnchor constraintEqualToConstant:24].active = YES;
    MXTap *box = [MXTap new];
    [box hold:Column(@[icon, Centred(name, 14, UIFontWeightSemibold, MXDream.text)], 5) top:12 side:6 bottom:12];
    box.backgroundColor = White(0.1);
    box.layer.cornerRadius = 10;
    box.accessibilityLabel = name;
    box.onTap = then;
    return box;
}

- (void)openSong:(YTMUPlaylistItem *)item {
    if (self.busy || [self placeOf:item] == NSNotFound) return;
    [MXDream tap];
    [self.view endEditing:YES];
    __weak typeof(self) weakSelf = self;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:nil text:nil];
    __weak MXSheet *weakSheet = sheet;
    [sheet addView:MXSongHead(item)];
    BOOL held = item.held;
    UIStackView *boxes = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self box:held ? @"Kept" : @"Keep" symbol:held ? @"lock.fill" : @"lock" then:^{ [weakSheet closeThen:^{ [weakSelf do:held ? YTMUEditUnlock : YTMUEditLock to:item]; }]; }],
        [self box:@"Swap" symbol:@"arrow.2.circlepath" then:^{ [weakSheet closeThen:^{ [weakSelf openSwap:item]; }]; }],
        [self box:@"Remove" symbol:@"trash" then:^{ [weakSheet closeThen:^{ [weakSelf do:YTMUEditRemove to:item]; }]; }],
    ]];
    boxes.spacing = 8;
    boxes.distribution = UIStackViewDistributionFillEqually;
    [sheet addView:MXInset(boxes, 2, 16, 10)];
    if (item.why.length) {
        UIView *why = [UIView new];
        why.backgroundColor = White(0.07);
        why.layer.cornerRadius = 10;
        MXFill(MXLabel([@"Why it's here: " stringByAppendingString:item.why], 14.5, UIFontWeightRegular, MXDream.secondaryText), why, 12, 14, 12);
        [sheet addView:MXInset(why, 2, 16, 8)];
    }
    [sheet add:@"Play from here" note:nil symbol:@"play" then:^{
        NSUInteger i = [weakSelf placeOf:item];
        if (i != NSNotFound) [weakSelf playFrom:i];
    }];
    [sheet add:@"More like this" note:nil symbol:@"sparkles" then:^{ [weakSelf moreLike:item]; }];
    [sheet add:@"Less like this" note:nil symbol:@"hand.thumbsdown" then:^{
        [weakSelf change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
            NSArray *now = [e lessLike:item in:items summary:said progress:progress];
            return e.changed ? now : nil;
        }];
    }];
    [sheet add:@"Start with this song" note:nil symbol:@"arrow.up.to.line" then:^{ [weakSelf pin:item first:YES]; }];
    [sheet add:@"End with this song" note:nil symbol:@"arrow.down.to.line" then:^{ [weakSelf pin:item first:NO]; }];
    NSString *artist = item.features.artist.length ? item.features.artist : item.track.artist;
    if (artist.length) [sheet add:[NSString stringWithFormat:@"No %@ in this playlist", artist] note:nil symbol:@"person.crop.circle.badge.xmark" then:^{
        [weakSelf change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
            NSArray *now = [e without:item in:items summary:said progress:progress];
            return e.changed ? now : nil;
        }];
    }];
    [sheet showFrom:self];
}

- (void)pin:(YTMUPlaylistItem *)item first:(BOOL)first {
    [self change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        NSUInteger i = [items indexOfObjectIdenticalTo:item];
        return i == NSNotFound ? nil : [e pin:i first:first in:items];
    }];
}

// Others for its place, found while the sheet is open.
- (void)openSwap:(YTMUPlaylistItem *)item {
    NSUInteger place = [self placeOf:item];
    if (place == NSNotFound) return;
    __weak typeof(self) weakSelf = self;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:nil text:nil];
    [sheet addView:MXSongHead(item)];
    UILabel *head = MXLabel(@"Swap it for", 16, UIFontWeightBold, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    [sheet addView:MXInset(head, 6, 20, 4)];
    UIActivityIndicatorView *wait = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    wait.color = MXDream.text;
    [wait startAnimating];
    UIStackView *found = Column(@[MXInset(wait, 34, 0, 34)], 0);
    [sheet addView:found];
    [sheet showFrom:self];
    __weak MXSheet *weakSheet = sheet;
    [self lookUp:^id(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items) {
        NSUInteger i = [items indexOfObjectIdenticalTo:item];
        return i == NSNotFound ? @[] : [e othersFor:i in:items count:5 progress:nil];
    } then:^(NSArray<YTMUPlaylistItem *> *others) {
        if (!weakSheet) return; // closed meanwhile
        for (UIView *v in [found.arrangedSubviews copy]) [v removeFromSuperview];
        if (!others.count) [found addArrangedSubview:MXInset(MXLabel(@"Nothing else fits this place. Asking for less, or making playlists from everywhere, gives more to choose from.", 15, UIFontWeightRegular, MXDream.secondaryText), 6, 20, 16)];
        for (YTMUPlaylistItem *other in others) {
            MXPicture *art = [[MXPicture alloc] initWithSide:48 round:NO];
            [art showSong:other.track.videoId];
            MXRow *row = [[MXRow alloc] initWithPicture:art title:other.track.title note:MXSongNote(other)];
            row.noteLabel.attributedText = MXNoteOfNew(MXSongNote(other), other.discovery);
            UIImageView *swap = [[UIImageView alloc] initWithImage:MXSymbol(@"arrow.right.arrow.left", 16, UIImageSymbolWeightMedium)];
            swap.tintColor = MXDream.text;
            row.end = swap;
            row.onTap = ^{
                [weakSheet closeThen:^{
                    [weakSelf change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
                        NSUInteger i = [items indexOfObjectIdenticalTo:item];
                        if (i == NSNotFound) return nil;
                        NSArray *now = [e choose:other at:i in:items];
                        return [now isEqualToArray:items] ? nil : now;
                    }];
                }];
            };
            [found addArrangedSubview:row];
        }
    }];
}

#pragma mark - The whole list

- (void)openFlow {
    if (self.busy) return;
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    NSString *now = self.shown.query.stages.count ? nil : self.shown.query.arc.length ? self.shown.query.arc : @"steady";
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"How should it move?" text:@"The same songs, in another order."];
    __weak MXSheet *weakSheet = sheet;
    for (NSString *arc in @[@"peak", @"build", @"winddown", @"steady", @"waves"]) {
        MXRow *row = [[MXRow alloc] initWithPicture:MXShapeIcon(arc) title:MXShapeName(arc) note:nil];
        if ([arc isEqualToString:now]) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:MXSymbol(@"checkmark", 16, UIImageSymbolWeightSemibold)];
            tick.tintColor = MXDream.text;
            tick.isAccessibilityElement = YES;
            tick.accessibilityLabel = @"In use";
            row.end = tick;
        }
        row.onTap = ^{
            [weakSheet closeThen:^{
                [weakSelf change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) { return [e flow:arc in:items]; }];
            }];
        };
        [sheet addView:row];
    }
    [sheet showFrom:self];
}

- (void)openMore {
    if (self.busy) return;
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:self.playlistTitle ?: @"Your Mix" text:nil];
    [sheet add:@"What you asked for" note:nil symbol:@"slider.horizontal.3" then:^{ [weakSelf openAsked]; }];
    [sheet add:@"Rename" note:nil symbol:@"pencil" then:^{ [weakSelf rename]; }];
    [sheet add:@"Change the cover" note:nil symbol:@"photo" then:^{ [weakSelf newCover]; }];
    [sheet add:@"Share the cover" note:nil symbol:@"square.and.arrow.up" then:^{ [weakSelf shareCover]; }];
    UILabel *head = MXLabel(@"Changes", 16, UIFontWeightBold, MXDream.text);
    head.accessibilityTraits = UIAccessibilityTraitHeader;
    [sheet addView:MXInset(head, 14, 20, 4)];
    NSArray<YTMUListVersion *> *versions = self.shown.versions;
    NSDate *now = [NSDate date];
    for (NSUInteger i = 0; i < versions.count; i++) {
        YTMUListVersion *v = versions[i];
        NSString *songs = v.songs == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)v.songs];
        if (!i) { [sheet add:@"Now" note:versions.count > 1 && v.text.length ? [NSString stringWithFormat:@"%@ · %@", songs, v.text] : songs symbol:@"checkmark" then:nil]; continue; }
        [sheet add:v.text.length ? v.text : @"First version" note:[NSString stringWithFormat:@"%@ · %@", YTMUAgo(v.date, now), songs] symbol:@"clock.arrow.circlepath" then:^{ [weakSelf backTo:i]; }];
    }
    [sheet showFrom:self];
}

- (void)backTo:(NSUInteger)changes {
    __weak typeof(self) weakSelf = self;
    [self run:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
        *said = @"Back to that version. Redo brings the changes back";
        NSUInteger kept = [e versions:items].count; // with the one of now
        return kept > 1 ? [e back:MIN(changes, kept - 1) from:items] : nil;
    } at:nil then:^(BOOL changed, NSString *said) {
        MXStudioViewController *s = weakSelf;
        [MXDream success];
        [MXUndoToast show:said in:s.view above:s.changeBar undo:nil];
    }];
}

- (void)openAsked {
    if (self.busy) return;
    [MXDream tap];
    __weak typeof(self) weakSelf = self;
    NSString *by = self.madeFrom ? [self.madeFrom stringByAppendingString:@"."] : self.understoodBy ? [NSString stringWithFormat:@"Understood by %@. Tap anything to change it.", self.understoodBy] : @"Understood on your phone. Tap anything to change it.";
    [[MXAskedSheet sheetFor:self.shown.query words:self.shown.query.said by:by change:^(NSDictionary *settings) {
        [weakSelf change:^NSArray *(YTMUPlaylistEngine *e, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress) {
            YTMUVibeQuery *was = e.query, *asked = [YTMUChips change:was with:settings];
            NSArray *now = [e change:asked in:items as:[YTMUChips whatChanged:was to:asked] summary:said progress:progress];
            return e.changed ? now : nil;
        } at:@"Changing the playlist…"];
    }] showFrom:self];
}

- (void)openAdd {
    if (self.busy) return;
    [MXDream tap];
    [self.view endEditing:YES];
    __weak typeof(self) weakSelf = self;
    [self presentViewController:[MXAddSongs pageFor:self done:^(NSUInteger added, NSUInteger changes) {
        MXStudioViewController *s = weakSelf;
        NSString *said = added == 1 ? @"Added 1 song" : [NSString stringWithFormat:@"Added %lu songs", (unsigned long)added];
        [MXUndoToast show:said in:s.view above:s.changeBar undo:^{ [weakSelf backTo:changes]; }];
    }] animated:YES completion:nil];
}

- (void)openEdit {
    if (self.busy) return;
    [MXDream tap];
    [self.view endEditing:YES];
    [self presentViewController:[MXListEdit pageFor:self] animated:YES completion:nil];
}

- (void)closeListPages {
    UIViewController *open = self.presentedViewController;
    for (Class c in @[[MXSheet class], [MXListEdit class], [MXAddSongs class], [MXStartNav class], [UIAlertController class], [UIActivityViewController class]])
        if ([open isKindOfClass:c]) { [self dismissViewControllerAnimated:NO completion:nil]; return; }
}

#pragma mark - Name, cover, save

- (void)rename {
    if (self.busy) return;
    if ([self saved]) { [MXUndoToast show:@"Already saved. Rename it in your library." in:self.view above:self.changeBar undo:nil]; return; }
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
        if (!t.length) return;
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
    [MXUndoToast show:@"New cover. Not it? Change it again" in:self.view above:self.changeBar undo:^{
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

- (void)save {
    if (self.busy || !self.items.count) return;
    if ([self saved]) { [MXUndoToast show:@"It's in your library already" in:self.view above:self.changeBar undo:nil]; return; }
    [MXDream tap];
    self.busy = YES;
    MXSetAct(self.saveAct, @"ellipsis", @"Saving…");
    NSArray<YTMUPlaylistItem *> *items = self.items;
    NSArray<NSString *> *ids = [self ids];
    NSString *title = self.playlistTitle, *description = self.playlistDescription, *prompt = self.shown.query.said;
    BOOL before = self.savedPlaylistId.length > 0; // changed since
    NSUInteger token = self.generation;
    YTMUAccountPlace *place = [YTMUAccount shared].place; // whose playlist it is, also after a switch

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:description videoIds:ids
                                                               privacy:[(YTMUUsual *)[place personal:[YTMUUsual class]] privacy] error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            if (!playlistId) { if (current) { [self updateListButtons]; [self showError:error]; } return; }
            // Kept for the Recent list only: what you listen to is what shapes later playlists.
            NSMutableArray *kept = [NSMutableArray array];
            for (YTMUPlaylistItem *it in items) [kept addObject:[it label]];
            [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] recordSessionWithPrompt:prompt playlistName:title songs:kept];
            [YTMUInnerTube noteMadePlaylist:playlistId in:place]; // never read back as one of theirs
            [self reloadRecents];
            if (!current) return;
            self.savedPlaylistId = playlistId;
            self.savedIds = ids;
            [self updateListButtons];
            if (!self.view.window) return;
            [MXDream success];
            [MXUndoToast show:before ? @"Saved as a new playlist. The one from before is still in your library" : @"Saved to your library" in:self.view above:self.changeBar undo:nil];
        });
    });
}

@end
