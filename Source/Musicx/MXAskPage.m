#import "MXAskPage.h"
#import "MXAskHands.h"
#import "MXBackups.h"
#import "MXDreamUI.h"
#import "MXLibraryTab.h"
#import "MXListeningTab.h"
#import "MXSettingsController.h"
#import "MXSettingsTab.h"
#import "MXStudioViewController.h"
#import "MXTalk.h"
#import "MXTalkOver.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUListenLog.h"

static const CGFloat kBox = 52, kMic = 40;
static const NSUInteger kShown = 5; // songs of an answer before "Show all"

static UIColor *BoxColor(void) { return [UIColor colorWithRed:0.17 green:0.155 blue:0.18 alpha:1]; }

// The page goes to black under the box.
@interface MXFade : UIView
@end
@implementation MXFade
+ (Class)layerClass { return [CAGradientLayer class]; }
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        CAGradientLayer *g = (CAGradientLayer *)self.layer;
        g.colors = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0.92].CGColor, (id)MXDream.night.CGColor];
        g.locations = @[@0, @0.42, @1];
        self.userInteractionEnabled = NO;
    }
    return self;
}
@end

static MXTap *RoundButton(NSString *symbol, NSString *what, void (^tapped)(void)) {
    MXTap *t = [MXTap new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(symbol, 17, UIImageSymbolWeightSemibold)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = MXDream.night;
    [t hold:icon top:0 side:0 bottom:0];
    t.backgroundColor = [UIColor whiteColor];
    t.layer.cornerRadius = kMic / 2;
    [t.widthAnchor constraintEqualToConstant:kMic].active = YES;
    [t.heightAnchor constraintEqualToConstant:kMic].active = YES;
    t.accessibilityLabel = what;
    t.onTap = tapped;
    return t;
}

#pragma mark - The box on a page

@implementation MXAskBar

+ (void)addTo:(MXPage *)page {
    MXAskBar *bar = [MXAskBar new];
    __weak MXPage *weakPage = page;
    MXTap *box = [MXTap new];
    UILabel *hint = MXLabel(@"Ask or change anything", 17, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.62]);
    hint.font = [MXDream fixedRounded:17 weight:UIFontWeightRegular];
    [box hold:hint top:0 side:20 bottom:0];
    box.backgroundColor = BoxColor();
    box.layer.cornerRadius = kBox / 2;
    box.accessibilityLabel = hint.text;
    box.onTap = ^{ [MXAskPage openFrom:weakPage talking:NO]; };
    MXFill(box, bar, 0, 0, 0);
    if ([MXTalk allowedInThisBuild]) {
        MXTap *mic = RoundButton(@"mic.fill", @"Say it", ^{ [MXAskPage openFrom:weakPage talking:YES]; });
        mic.translatesAutoresizingMaskIntoConstraints = NO;
        [bar addSubview:mic];
        [NSLayoutConstraint activateConstraints:@[
            [mic.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-6],
            [mic.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        ]];
    }
    MXFade *fade = [MXFade new];
    for (UIView *v in @[fade, bar]) { v.translatesAutoresizingMaskIntoConstraints = NO; [page.view addSubview:v]; }
    NSLayoutConstraint *wide = [bar.widthAnchor constraintEqualToAnchor:page.view.safeAreaLayoutGuide.widthAnchor constant:-24];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [bar.widthAnchor constraintLessThanOrEqualToConstant:616],
        [bar.centerXAnchor constraintEqualToAnchor:page.view.centerXAnchor],
        [bar.heightAnchor constraintEqualToConstant:kBox],
        [bar.bottomAnchor constraintEqualToAnchor:page.view.safeAreaLayoutGuide.bottomAnchor constant:-8],
        [fade.topAnchor constraintEqualToAnchor:bar.topAnchor constant:-40],
        [fade.bottomAnchor constraintEqualToAnchor:page.view.bottomAnchor],
        [fade.leadingAnchor constraintEqualToAnchor:page.view.leadingAnchor],
        [fade.trailingAnchor constraintEqualToAnchor:page.view.trailingAnchor],
    ]];
    UIEdgeInsets room = UIEdgeInsetsMake(0, 0, kBox + 8, 0);
    page.scroll.contentInset = room;
    page.scroll.scrollIndicatorInsets = room;
}

@end

#pragma mark - The page

// One thing said, and what came of it.
@interface MXAskTurn : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) YTMUAskAnswer *answer; // nil while it's worked out
@property (nonatomic) BOOL all, cancelled;           // every song shown; the question answered with no
@end
@implementation MXAskTurn
@end

@interface MXAskPage () <UITextViewDelegate>
@property (nonatomic, copy) void (^closed)(void);
@end

@implementation MXAskPage {
    YTMUAccountPlace *_place;
    YTMUAsk *_ask;                      // once their library is there
    dispatch_queue_t _queue;            // where it reads and changes things
    void (^_waiting)(void);
    NSMutableArray<MXAskTurn *> *_turns;
    BOOL _working;
    NSUInteger _goTo;                   // the turn to show, NSNotFound for none
    NSArray<UIView *> *_bubbles;
    // The box
    UIView *_foot, *_box;
    UIStackView *_ideas;
    UIScrollView *_ideasScroll;
    UITextView *_field;
    UILabel *_hint;
    MXTap *_mic, *_send;
    NSLayoutConstraint *_high, *_bottom;
    MXTalkOver *_talk;
}

+ (void)openFrom:(UIViewController *)page talking:(BOOL)talking {
    if (!page || page.presentedViewController) return;
    UINavigationController *in = page.navigationController;
    MXAskPage *open = (MXAskPage *)in.viewControllers.firstObject;
    if ([open isKindOfClass:[MXAskPage class]]) { // opened from there: it goes on
        [in popToRootViewControllerAnimated:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [open begin:talking]; });
        return;
    }
    MXAskPage *ask = [MXAskPage new];
    __weak UIViewController *weakPage = page;
    ask.closed = ^{ if ([weakPage isKindOfClass:[MXPage class]]) [(MXPage *)weakPage rebuild]; }; // it may show what was changed
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ask];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [page presentViewController:nav animated:YES completion:^{ [ask begin:talking]; }];
}

- (NSString *)title { return @"Ask or change"; }
- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; } // it is where one asks

- (void)viewDidLoad {
    _place = [YTMUAccount shared].place;
    _queue = dispatch_queue_create("musicx.ask", DISPATCH_QUEUE_SERIAL);
    _turns = [NSMutableArray array];
    _goTo = NSNotFound;
    [super viewDidLoad];
    UIBarButtonItem *x = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"] style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    x.accessibilityLabel = @"Close";
    x.tintColor = MXDream.text;
    self.navigationItem.leftBarButtonItem = x;
    [self buildFoot];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(shelfChanged) name:MXShelfDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(accountChanged) name:YTMUAccountDidChangeNotification object:nil];
    __weak typeof(self) weakSelf = self;
    [self ready:^{ [weakSelf showIdeas]; }];
    MXShelfRefresh(); // what they played since
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (_turns.count) [self rebuild]; // changed on a page opened from here
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_talk cancel];
    _talk = nil;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if ((self.isBeingDismissed || self.navigationController.isBeingDismissed) && self.closed) { self.closed(); self.closed = nil; }
}

- (void)close {
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:nil];
}

// All of it is about the account that was there.
- (void)accountChanged {
    if ([YTMUAccount shared].place == _place) return;
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (void)begin:(BOOL)talking {
    if (talking) [self talk]; else [_field becomeFirstResponder];
}

#pragma mark - Asking

// Once their library is there to look through.
- (void)ready:(void (^)(void))then {
    if (_ask) { then(); return; }
    YTMUShelf *shelf = MXShelf();
    if (shelf) { [self startWith:shelf]; then(); return; }
    void (^before)(void) = _waiting;
    _waiting = ^{ if (before) before(); then(); };
}

- (void)startWith:(YTMUShelf *)shelf {
    _ask = [[YTMUAsk alloc] initWithPlace:_place log:[_place personal:[YTMUListenLog class]] shelf:shelf hands:[MXAskHands new]];
}

- (void)shelfChanged {
    if (_ask) { if (MXShelf()) _ask.shelf = MXShelf(); return; }
    [self startWith:MXShelf()];
    void (^then)(void) = _waiting;
    _waiting = nil;
    if (then) then();
}

- (void)ask:(NSString *)text {
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length || _working) return;
    _working = YES;
    MXAskTurn *turn = [MXAskTurn new];
    turn.text = text;
    [_turns addObject:turn];
    _goTo = _turns.count - 1;
    _field.text = @"";
    [self typed];
    [self rebuild];
    [self showTurn];
    __weak typeof(self) weakSelf = self;
    [self ready:^{
        MXAskPage *me = weakSelf;
        if (!me) return;
        YTMUAsk *ask = me->_ask;
        dispatch_async(me->_queue, ^{
            YTMUAskAnswer *answer = [ask ask:text];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf answered:answer to:turn]; });
        });
    }];
}

- (void)answered:(YTMUAskAnswer *)answer to:(MXAskTurn *)turn {
    turn.answer = answer;
    _working = NO;
    if (answer.done.count) [MXDream success];
    [self rebuild];
    _goTo = _turns.count - 1;
    [self showTurn];
    [self showIdeas];
    NSMutableArray<NSString *> *said = [NSMutableArray arrayWithArray:[answer.done valueForKey:@"text"] ?: @[]];
    if (answer.sure.length) [said addObject:answer.sure];
    if (answer.text.length) [said addObject:answer.text];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [said componentsJoinedByString:@". "]);
}

// Something done to an answer: off the main thread like the asking, then shown.
- (void)act:(void (^)(YTMUAsk *))what {
    if (_working || !_ask) return;
    _working = YES;
    YTMUAsk *ask = _ask;
    __weak typeof(self) weakSelf = self;
    dispatch_async(_queue, ^{
        what(ask);
        dispatch_async(dispatch_get_main_queue(), ^{
            MXAskPage *me = weakSelf;
            if (!me) return;
            me->_working = NO;
            [MXDream success];
            [me rebuild];
            [me showIdeas];
        });
    });
}

- (void)talk {
    if (_talk || _working || ![MXTalk allowedInThisBuild]) return;
    __weak typeof(self) weakSelf = self;
    _talk = [MXTalkOver on:self typed:_field.text done:^(NSString *text) {
        MXAskPage *me = weakSelf;
        if (!me) return;
        me->_talk = nil;
        if (!text) return;
        me->_field.text = text;
        [me typed];
    }];
}

// A "yes" typed later isn't about this any more.
- (void)cancelled:(MXAskTurn *)turn {
    if (turn == _turns.lastObject) [self act:^(YTMUAsk *ask) { [ask ask:@"never mind"]; }]; else [self rebuild];
}

#pragma mark - What was said

- (void)fill {
    if (!_turns.count) {
        [self.stack addArrangedSubview:MXInset(MXLabel(@"Ask anything about your music, or say what to change. Several things at once is fine.", 16, UIFontWeightRegular, MXDream.secondaryText), 10, 20, 0)];
        return;
    }
    NSMutableArray<UIView *> *bubbles = [NSMutableArray array];
    for (MXAskTurn *turn in _turns) {
        UIView *bubble = [self bubble:turn.text];
        [bubbles addObject:bubble];
        [self.stack addArrangedSubview:bubble];
        [self.stack addArrangedSubview:turn.answer ? [self answerTo:turn] : [self waitingView]];
    }
    _bubbles = bubbles;
}

- (UIView *)bubble:(NSString *)text {
    UIView *line = [UIView new], *bubble = [UIView new];
    bubble.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    bubble.layer.cornerRadius = 20;
    bubble.layer.cornerCurve = kCACornerCurveContinuous;
    bubble.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner;
    MXFill(MXLabel(text, 16, UIFontWeightRegular, MXDream.text), bubble, 11, 15, 11);
    bubble.translatesAutoresizingMaskIntoConstraints = NO;
    [line addSubview:bubble];
    [NSLayoutConstraint activateConstraints:@[
        [bubble.topAnchor constraintEqualToAnchor:line.topAnchor constant:16],
        [bubble.bottomAnchor constraintEqualToAnchor:line.bottomAnchor constant:-12],
        [bubble.trailingAnchor constraintEqualToAnchor:line.trailingAnchor constant:-16],
        [bubble.leadingAnchor constraintGreaterThanOrEqualToAnchor:line.leadingAnchor constant:64],
    ]];
    return line;
}

- (UIView *)waitingView {
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = MXDream.secondaryText;
    [spinner startAnimating];
    [spinner setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, MXLabel(@"Having a look…", 15, UIFontWeightRegular, MXDream.secondaryText)]];
    line.spacing = 10;
    line.alignment = UIStackViewAlignmentCenter;
    return MXInset(line, 6, 20, 8);
}

- (UIView *)answerTo:(MXAskTurn *)turn {
    YTMUAskAnswer *a = turn.answer;
    __weak typeof(self) weakSelf = self;
    UIStackView *in = [UIStackView new];
    in.axis = UILayoutConstraintAxisVertical;
    void (^words)(NSString *) = ^(NSString *text) { [in addArrangedSubview:MXInset(MXLabel(text, 16, UIFontWeightRegular, MXDream.text), 7, 16, 7)]; };

    BOOL back = NO;
    for (YTMUAskDone *d in a.done) {
        back = back || d.canUndo;
        UIImageView *mark = [[UIImageView alloc] initWithImage:MXSymbol(d.undone ? @"arrow.uturn.backward" : @"checkmark", 15, UIImageSymbolWeightSemibold)];
        mark.contentMode = UIViewContentModeCenter;
        mark.tintColor = d.undone ? MXDream.tertiaryText : [UIColor colorWithRed:0.53 green:0.86 blue:0.6 alpha:1];
        [mark.widthAnchor constraintEqualToConstant:24].active = YES;
        MXRow *row = [[MXRow alloc] initWithPicture:mark title:d.text note:d.undone ? @"Undone" : nil];
        row.titleLabel.numberOfLines = 0;
        if (d.undone) row.titleLabel.textColor = MXDream.secondaryText;
        [row showArrow];
        row.onTap = ^{ [weakSelf open:d.page]; };
        [in addArrangedSubview:row];
    }
    if (a.sure.length && !turn.cancelled) words(a.sure);
    if (a.text.length) words(a.text);
    if (turn.cancelled) words(@"Okay, nothing was forgotten.");

    NSArray<YTMUTrack *> *songs = a.songs;
    NSUInteger n = turn.all ? songs.count : MIN(songs.count, kShown);
    for (NSUInteger i = 0; i < n; i++) [in addArrangedSubview:MXSongRow(self, songs, i, i < a.notes.count ? a.notes[i] : songs[i].artist, nil)];
    if (n < songs.count) {
        MXRow *more = [[MXRow alloc] initWithPicture:nil title:[NSString stringWithFormat:@"Show all %@", YTMUCounted(songs.count, @"song", @"songs")] note:nil];
        more.titleLabel.textColor = MXDream.secondaryText;
        more.onTap = ^{ turn.all = YES; [weakSelf rebuild]; };
        [in addArrangedSubview:more];
    }
    if (a.artists.count) {
        NSMutableArray<UIView *> *chips = [NSMutableArray array];
        for (NSString *name in [a.artists subarrayWithRange:NSMakeRange(0, MIN(a.artists.count, 5))]) {
            MXGlassButton *chip = (MXGlassButton *)MXButton(name, @"person", NO, 36, ^{
                [weakSelf.navigationController pushViewController:[[MXArtistPage alloc] initWithArtist:name] animated:YES];
            });
            [chips addObject:chip];
        }
        [in addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:chips], 6, 16, 6)];
    }

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    if (a.sure.length && !turn.cancelled) {
        [buttons addObject:MXButton(a.sureButton ?: @"Yes", nil, YES, 40, ^{ [weakSelf act:^(YTMUAsk *ask) { [a goAhead]; }]; })];
        [buttons addObject:MXButton(@"Cancel", nil, NO, 40, ^{
            turn.cancelled = YES;
            [weakSelf cancelled:turn];
        })];
    }
    if (back) [buttons addObject:MXButton(a.done.count > 1 ? @"Undo all" : @"Undo", @"arrow.uturn.backward", NO, 40, ^{ [weakSelf act:^(YTMUAsk *ask) { [a undoAll]; }]; })];
    if (a.open.length) [buttons addObject:[self buttonFor:a.open]];
    if (a.make.length) {
        [buttons addObject:MXButton(@"Make the playlist", @"music.note.list", YES, 40, ^{ [MXStudioViewController makeFor:a.make from:weakSelf]; })];
    } else if (songs.count > 1) {
        [buttons addObject:MXButton(@"Make it a playlist", @"music.note.list", YES, 40, ^{
            [MXStudioViewController make:[YTMUStart these:songs title:a.title ?: turn.text] from:weakSelf];
        })];
    }
    if (songs.count) [buttons addObject:MXButton(@"Play", @"play.fill", NO, 40, ^{ [MXStudioViewController play:songs at:0 from:weakSelf]; })];
    if (buttons.count) [in addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:buttons], 10, 16, 8)];

    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    card.layer.cornerRadius = 16;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    MXFill(in, card, 6, 0, 6);
    return MXInset(card, 0, 16, 4);
}

// Something that goes on elsewhere: a file to save or pick, a list to look at.
- (UIControl *)buttonFor:(NSString *)what {
    __weak typeof(self) weakSelf = self;
    BOOL space = [what isEqualToString:YTMUAskSpace], back = [what isEqualToString:YTMUAskBringBack];
    return MXButton(space ? @"See what it's for" : back ? @"Pick the backup" : @"Back up or bring back", space ? nil : @"archivebox", YES, 40, ^{
        MXAskPage *me = weakSelf;
        if (!me) return;
        [me.view endEditing:YES];
        if (space) [MXSettingsTab spaceSheetFrom:me changed:nil];
        else if (back) [MXBackups bringBackFrom:me];
        else [MXSettingsTab backupSheetFrom:me changed:nil];
    });
}

// Where it can be seen; back leads here again.
- (void)open:(NSString *)page {
    NSDictionary<NSString *, NSNumber *> *tabs = @{YTMUAskListening: @(YTMUAccountTabListening), YTMUAskLibrary: @(YTMUAccountTabLibrary),
                                                   YTMUAskAI: @(YTMUAccountTabAI), YTMUAskSettings: @(YTMUAccountTabSettings)};
    [self.view endEditing:YES];
    UIViewController *to = [page isEqualToString:YTMUAskTaste] ? [MXTastePage new] : tabs[page ?: @""] ? [MXSettingsController pageOn:tabs[page].integerValue] : nil;
    if (to) [self.navigationController pushViewController:to animated:YES];
}

// The last thing said at the top, or as far down as there is.
- (void)showTurn {
    if (_goTo >= _bubbles.count) return;
    [self.view layoutIfNeeded];
    UIView *bubble = _bubbles[_goTo];
    _goTo = NSNotFound;
    UIScrollView *s = self.scroll;
    CGFloat top = -s.adjustedContentInset.top, y = CGRectGetMinY([bubble convertRect:bubble.bounds toView:s]) + top;
    CGFloat last = s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.size.height;
    [s setContentOffset:CGPointMake(0, MAX(top, MIN(y, last))) animated:![MXDream reduceMotion]];
}

#pragma mark - The box

- (void)buildFoot {
    _foot = [UIView new];
    MXFade *fade = [MXFade new];
    _box = [UIView new];
    _box.backgroundColor = BoxColor();
    _box.layer.cornerRadius = kBox / 2;
    _field = [UITextView new];
    _field.backgroundColor = [UIColor clearColor];
    _field.font = [MXDream fixedRounded:17 weight:UIFontWeightRegular];
    _field.textColor = MXDream.text;
    _field.tintColor = MXDream.accent;
    _field.keyboardAppearance = UIKeyboardAppearanceDark;
    _field.returnKeyType = UIReturnKeySend;
    _field.textContainerInset = UIEdgeInsetsMake(8, 0, 8, 0);
    _field.textContainer.lineFragmentPadding = 0;
    _field.delegate = self;
    _field.accessibilityLabel = @"Ask or change anything";
    _hint = MXLabel(@"Ask or change anything", 17, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.62]);
    _hint.font = _field.font;
    _hint.userInteractionEnabled = NO;
    _hint.isAccessibilityElement = NO;
    __weak typeof(self) weakSelf = self;
    _mic = RoundButton(@"mic.fill", @"Say it", ^{ [weakSelf talk]; });
    _send = RoundButton(@"arrow.up", @"Send", ^{ [weakSelf sendIt]; });
    _ideas = [UIStackView new];
    _ideas.spacing = 8;
    _ideasScroll = [MXScrollView new];
    _ideasScroll.showsHorizontalScrollIndicator = NO;
    _ideasScroll.contentInset = UIEdgeInsetsMake(0, 16, 0, 16);
    _ideas.translatesAutoresizingMaskIntoConstraints = NO;
    [_ideasScroll addSubview:_ideas];
    for (UIView *v in @[fade, _ideasScroll, _box]) { v.translatesAutoresizingMaskIntoConstraints = NO; [_foot addSubview:v]; }
    for (UIView *v in @[_field, _hint, _mic, _send]) { v.translatesAutoresizingMaskIntoConstraints = NO; [_box addSubview:v]; }
    _foot.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_foot];

    _high = [_field.heightAnchor constraintEqualToConstant:kBox - 14];
    _bottom = [_box.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8];
    NSLayoutConstraint *wide = [_box.widthAnchor constraintEqualToAnchor:_foot.widthAnchor constant:-24];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        _high, _bottom, wide,
        [_foot.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_foot.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_foot.bottomAnchor constraintEqualToAnchor:_box.bottomAnchor],
        [fade.topAnchor constraintEqualToAnchor:_foot.topAnchor constant:-30],
        [fade.leadingAnchor constraintEqualToAnchor:_foot.leadingAnchor],
        [fade.trailingAnchor constraintEqualToAnchor:_foot.trailingAnchor],
        [fade.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_ideasScroll.topAnchor constraintEqualToAnchor:_foot.topAnchor],
        [_ideasScroll.leadingAnchor constraintEqualToAnchor:_foot.leadingAnchor],
        [_ideasScroll.trailingAnchor constraintEqualToAnchor:_foot.trailingAnchor],
        [_ideasScroll.heightAnchor constraintEqualToConstant:38],
        [_ideas.topAnchor constraintEqualToAnchor:_ideasScroll.contentLayoutGuide.topAnchor],
        [_ideas.bottomAnchor constraintEqualToAnchor:_ideasScroll.contentLayoutGuide.bottomAnchor],
        [_ideas.leadingAnchor constraintEqualToAnchor:_ideasScroll.contentLayoutGuide.leadingAnchor],
        [_ideas.trailingAnchor constraintEqualToAnchor:_ideasScroll.contentLayoutGuide.trailingAnchor],
        [_ideas.heightAnchor constraintEqualToAnchor:_ideasScroll.frameLayoutGuide.heightAnchor],
        [_box.topAnchor constraintEqualToAnchor:_ideasScroll.bottomAnchor constant:12],
        [_box.centerXAnchor constraintEqualToAnchor:_foot.centerXAnchor],
        [_box.widthAnchor constraintLessThanOrEqualToConstant:616],
        [_field.topAnchor constraintEqualToAnchor:_box.topAnchor constant:7],
        [_field.bottomAnchor constraintEqualToAnchor:_box.bottomAnchor constant:-7],
        [_field.leadingAnchor constraintEqualToAnchor:_box.leadingAnchor constant:20],
        [_field.trailingAnchor constraintEqualToAnchor:_box.trailingAnchor constant:-(kMic + 16)],
        [_hint.leadingAnchor constraintEqualToAnchor:_field.leadingAnchor],
        [_hint.trailingAnchor constraintLessThanOrEqualToAnchor:_field.trailingAnchor],
        [_hint.centerYAnchor constraintEqualToAnchor:_box.centerYAnchor],
        [_mic.trailingAnchor constraintEqualToAnchor:_box.trailingAnchor constant:-6],
        [_mic.bottomAnchor constraintEqualToAnchor:_box.bottomAnchor constant:-6],
        [_send.trailingAnchor constraintEqualToAnchor:_mic.trailingAnchor],
        [_send.bottomAnchor constraintEqualToAnchor:_mic.bottomAnchor],
    ]];
    [self typed];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // What's said ends above the box, wherever the keyboard puts it.
    CGFloat room = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(_foot.frame) - self.view.safeAreaInsets.bottom);
    if (fabs(self.scroll.contentInset.bottom - room) < 0.5) return;
    self.scroll.contentInset = self.scroll.scrollIndicatorInsets = UIEdgeInsetsMake(0, 0, room, 0);
}

- (void)textViewDidChange:(UITextView *)field { [self typed]; }

- (void)typed {
    BOOL any = _field.text.length > 0;
    _hint.hidden = any;
    BOOL talks = [MXTalk allowedInThisBuild];
    _mic.hidden = any || !talks;
    _send.hidden = !_mic.hidden;
    _send.enabled = any;
    CGFloat width = _field.bounds.size.width, high = kBox - 14;
    if (any && width > 0) high = MIN(MAX(high, ceil([_field sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height)), 118); // five lines, then it scrolls
    _field.scrollEnabled = high >= 118;
    if (fabs(_high.constant - high) < 0.5) return;
    _high.constant = high;
    [UIView animateWithDuration:0.15 animations:^{ [self.view layoutIfNeeded]; }];
}

- (BOOL)textView:(UITextView *)field shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (![text isEqualToString:@"\n"]) return YES;
    [self sendIt];
    return NO;
}

- (void)sendIt { [self ask:_field.text]; }

- (void)showIdeas {
    YTMUAsk *ask = _ask;
    if (!ask) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(_queue, ^{
        NSArray<NSString *> *ideas = [ask ideas];
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf show:ideas]; });
    });
}

- (void)show:(NSArray<NSString *> *)ideas {
    NSMutableSet<NSString *> *said = [NSMutableSet setWithArray:[_turns valueForKey:@"text"]];
    for (UIView *v in [_ideas.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    for (NSString *idea in ideas) {
        if ([said containsObject:idea]) continue;
        [_ideas addArrangedSubview:MXButton(idea, nil, NO, 38, ^{ [weakSelf ask:idea]; })];
    }
    _ideasScroll.contentOffset = CGPointMake(-_ideasScroll.contentInset.left, 0);
}

- (void)keyboardMoves:(NSNotification *)n {
    CGRect board = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat over = MAX(0, CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom - CGRectGetMinY(board));
    _bottom.constant = -8 - over;
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] ?: 0.25 delay:0
                        options:[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16 animations:^{ [self.view layoutIfNeeded]; } completion:nil];
}

@end
