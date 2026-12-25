#import "MXStartPages.h"
#import "MXDreamUI.h"
#import "MXSettingsController.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUArtistNames.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMURules.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

@implementation MXStartNav

+ (void)open:(UIViewController *)page from:(UIViewController *)studio {
    if (studio.presentedViewController) return; // tapped twice
    MXStartNav *nav = [[self alloc] initWithRootViewController:page];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIBarButtonItem *back = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.left"] style:UIBarButtonItemStylePlain target:nav action:@selector(leave)];
    back.accessibilityLabel = @"Back to Musicx AI";
    back.tintColor = MXDream.text;
    page.navigationItem.leftBarButtonItem = back;
    [nav addPictureTo:page];
    [studio presentViewController:nav animated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)leave { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)addPictureTo:(UIViewController *)page {
    MXAccountButton *me = [[MXAccountButton alloc] initWithSide:32];
    __weak typeof(self) weakSelf = self;
    me.onTap = ^{ [weakSelf presentViewController:[MXSettingsController screenOn:-1 fromStudio:YES onClose:nil] animated:YES completion:nil]; };
    page.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:me];
}

- (void)pushViewController:(UIViewController *)page animated:(BOOL)animated {
    if (self.viewControllers.count) [self addPictureTo:page];
    [super pushViewController:page animated:animated];
}

@end

@implementation MXMakePage {
    NSLayoutConstraint *_low;
}

- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; }
- (NSString *)goTitle { return @"Create"; }
- (void)make {}

- (void)viewDidLoad {
    [super viewDidLoad];
    __weak typeof(self) weakSelf = self;
    MXShade *shade = [MXShade new];
    shade.userInteractionEnabled = NO;
    _go = MXButton(self.goTitle, [self.goTitle isEqualToString:@"Create"] ? @"sparkles" : nil, YES, 54, ^{ [weakSelf make]; });
    for (UIView *v in @[shade, _go]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    _low = [_go.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
    NSLayoutConstraint *wide = [_go.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-32];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        _low, wide,
        [_go.widthAnchor constraintLessThanOrEqualToConstant:560],
        [_go.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [shade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [shade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [shade.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [shade.topAnchor constraintEqualToAnchor:_go.topAnchor constant:-28],
    ]];
    [self leaveRoom:0];
    // Hidden comes as a change of its frame too.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)leaveRoom:(CGFloat)keyboard {
    UIEdgeInsets inset = self.scroll.contentInset;
    inset.bottom = 84 + keyboard;
    self.scroll.contentInset = self.scroll.scrollIndicatorInsets = inset;
}

static UIView *FirstResponder(UIView *in) {
    if (in.isFirstResponder) return in;
    for (UIView *v in in.subviews) { UIView *found = FirstResponder(v); if (found) return found; }
    return nil;
}

- (void)keyboardMoves:(NSNotification *)n {
    if (self.presentedViewController) return; // a sheet's
    CGRect board = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat over = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(board) - self.view.safeAreaInsets.bottom);
    _low.constant = -12 - over;
    [self leaveRoom:over];
    UIView *field = over > 0 ? FirstResponder(self.stack) : nil;
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] ?: 0.25 delay:0
                        options:[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16 animations:^{
        [self.view layoutIfNeeded];
        if (field) [self.scroll scrollRectToVisible:CGRectInset([self.scroll convertRect:field.bounds fromView:field], 0, -16) animated:NO];
    } completion:nil];
}

@end

YTMUVibeQuery *MXReadWords(NSString *words, NSUInteger sources, BOOL *usedAI) {
    words = [words ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!words.length) return [YTMUVibeInterpreter localInterpret:@"" sources:sources];
    [YTMUVibeInterpreter learnPlaylists:[[YTMULibrary shared] playlistLabels].allKeys];
    YTMUVibeQuery *q = [YTMUVibeInterpreter interpret:[[YTMURules shared] meant:words] ?: words sources:sources usedAI:usedAI];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    return q;
}

NSArray<MXPick *> *MXArtistsToPick(YTMUListening *listening, NSArray<YTMUTrack *> *library, NSArray<NSString *> *without) {
    NSMutableArray<MXPick *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *w in without) [seen addObject:[YTMUVibeInterpreter normalizedName:w]];
    void (^add)(NSString *, NSString *) = ^(NSString *artist, NSString *note) {
        NSString *n = [YTMUVibeInterpreter normalizedName:artist ?: @""];
        if (!n.length || [seen containsObject:n]) return;
        [seen addObject:n];
        [out addObject:[MXPick artist:artist note:note song:nil]];
    };
    for (NSArray *a in [listening artistsSince:0 limit:500]) add(a[0], YTMUCounted([a[1] unsignedIntegerValue], @"listen", @"listens"));
    for (YTMUTrack *t in library) if (out.count < 1500) add([YTMUArtistNames partsOf:t.artist].lastObject ? t.artist : nil, nil);
    return out;
}
