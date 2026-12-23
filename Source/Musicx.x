#import <UIKit/UIKit.h>
#import "Musicx/MXPrefs.h"
#import "Musicx/MXDreamUI.h"
#import "Musicx/MXSettingsController.h"
#import "Musicx/MXStudioViewController.h"
#import "Musicx/MXWelcomeController.h"
#import "AIPlaylist/YTMUScreenCheck.h"
#import "AIPlaylist/YTMULibrary.h"
#import "AIPlaylist/YTMUInnerTube.h"
#import "AIPlaylist/YTMUAccount.h"
#import "AIPlaylist/YTMUVibeInterpreter.h"

// Musicx's two ways in, kept apart from YTMusicUltimate:
//  - "Musicx Settings" in the account menu (tap your profile picture)
//  - a ✨ button in the top bar that opens Musicx AI
// Neither follows YTMusicUltimate's master switch.

@interface YTMAccountButton : UIButton
- (id)initWithTitle:(id)title identifier:(id)identifier icon:(id)icon actionBlock:(void (^)(BOOL finished))block;
@end

@interface YTMAvatarAccountView : UIView
@end

@interface YTMNavigationBarView : UIView
@end

@interface UIView (MusicxPrivate)
- (id)_viewControllerForAncestor;
@end

// The controller to present from: the view's own, or whatever it's showing.
static UIViewController *MXHostFor(UIView *view) {
    UIViewController *host = [view _viewControllerForAncestor];
    while (host.presentedViewController && !host.presentedViewController.isBeingDismissed) host = host.presentedViewController;
    return host;
}

static void MXOpenSettings(UIView *from) {
    UIViewController *host = MXHostFor(from);
    if (!host) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MXSettingsController new]];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [host presentViewController:nav animated:YES completion:nil];
}

static void MXOpenStudio(UIView *from) {
    UIViewController *host = MXHostFor(from);
    if (!host) return;
    [MXDream tap];
    MXStudioViewController *studio = [MXStudioViewController studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    studio.modalTransitionStyle = UIModalTransitionStyleCrossDissolve; // fade into the night sky
    [host presentViewController:studio animated:YES completion:nil];
}

#pragma mark - Account menu

%hook YTMAvatarAccountView
- (void)setAccountMenuUpperButtons:(id)upper lowerButtons:(id)lower {
    UIImage *icon = [MXDream sparklesWithPointSize:17 canvas:CGSizeMake(24, 24)];
    __weak UIView *weakSelf = self;
    YTMAccountButton *button = [[%c(YTMAccountButton) alloc] initWithTitle:@"Musicx Settings" identifier:@"musicx.settings" icon:icon
                                                               actionBlock:^(BOOL finished) {
        UIView *view = weakSelf;
        if (view) MXOpenSettings(view);
    }];
    if (!button || ![lower isKindOfClass:[NSArray class]]) { %orig; return; }
    button.tintColor = MXDream.pink; // in case the menu tints its icons
    %orig(upper, [(NSArray *)lower arrayByAddingObject:button]);
}

// The menu shows your picture big at its top: Musicx takes it, and its colour, from there.
- (void)didMoveToWindow {
    %orig;
    if (self.window) [MXDream noteAccountMenu:self];
}
%end

#pragma mark - Top bar button

// The bar belongs to the app, and its right side changes between versions and
// screens (notifications, cast, search, your picture). So the ✨ button looks at
// everything tappable on the right half of the bar and sits to the left of all
// of it, with the same spacing the app uses between its own buttons. It is
// never put inside the app's own button groups. If there's no room, it hides;
// Musicx AI is still in Musicx Settings.

static const NSInteger kMXTopButtonTag = 0x4D584149; // "MXAI"

static BOOL MXIsShown(UIView *v, UIView *root) {
    for (UIView *x = v; x && x != root; x = x.superview)
        if (x.hidden || x.alpha < 0.01) return NO;
    return YES;
}

// Tappable things: controls (buttons of any class) and small views with tap gestures.
static void MXCollectTappables(UIView *view, NSMutableArray<UIView *> *out) {
    for (UIView *v in view.subviews) {
        if (v.tag == kMXTopButtonTag || v.hidden || v.alpha < 0.01) continue;
        CGSize s = v.bounds.size;
        BOOL small = s.width > 4 && s.height > 4 && s.width <= 90 && s.height <= 90;
        if ([v isKindOfClass:[UIControl class]] && small) { [out addObject:v]; continue; }
        if (small && v.gestureRecognizers.count && v.userInteractionEnabled) { [out addObject:v]; continue; }
        MXCollectTappables(v, out);
    }
}

@interface MXTopButton : UIButton
@end

@implementation MXTopButton
- (void)open {
    MXOpenStudio(self);
}
@end

static UIButton *MXMakeTopButton(void) {
    MXTopButton *b = [MXTopButton buttonWithType:UIButtonTypeCustom];
    b.tag = kMXTopButtonTag;
    // Just the shape, in white, like the app's own buttons beside it.
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular];
    UIImage *icon = [[UIImage systemImageNamed:@"sparkles" withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [b setImage:icon forState:UIControlStateNormal];
    b.tintColor = [UIColor whiteColor];
    b.adjustsImageWhenHighlighted = YES;
    b.accessibilityLabel = @"Musicx AI";
    b.accessibilityHint = @"Make a playlist from a vibe";
    [b addTarget:b action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static void MXPlaceTopButton(UIView *bar) {
    UIView *existing = [bar viewWithTag:kMXTopButtonTag];
    if (MXPrefBool(MXHideTopButtonKey)) { [existing removeFromSuperview]; return; }

    // Everything tappable on the right half of the bar, in the bar's coordinates.
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    MXCollectTappables(bar, found);
    CGFloat half = bar.bounds.size.width / 2;
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    for (UIView *v in found) {
        if (!MXIsShown(v, bar)) continue;
        CGRect f = [v convertRect:v.bounds toView:bar];
        if (CGRectGetMidX(f) < half || CGRectGetMaxY(f) < 0 || CGRectGetMinY(f) > bar.bounds.size.height) continue;
        [frames addObject:[NSValue valueWithCGRect:f]];
    }
    if (!frames.count) { [existing removeFromSuperview]; return; }
    [frames sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        return [@(CGRectGetMinX(a.CGRectValue)) compare:@(CGRectGetMinX(b.CGRectValue))];
    }];
    CGRect leftmost = frames.firstObject.CGRectValue;

    // The app's own spacing between neighbours, if it has two side by side.
    CGFloat gap = CGFLOAT_MAX;
    for (NSUInteger i = 1; i < frames.count; i++) {
        CGFloat d = CGRectGetMinX(frames[i].CGRectValue) - CGRectGetMaxX(frames[i - 1].CGRectValue);
        if (d >= 0 && d < gap) gap = d;
    }
    if (gap == CGFLOAT_MAX) gap = 8;
    gap = MAX(gap, 4);

    CGFloat side = MIN(MAX(leftmost.size.height, 36), 48);
    CGRect frame = CGRectMake(CGRectGetMinX(leftmost) - gap - side, CGRectGetMidY(leftmost) - side / 2, side, side);

    UIButton *b = (UIButton *)existing;
    if (b && b.superview != bar) { [b removeFromSuperview]; b = nil; }
    if (!b) { b = MXMakeTopButton(); [bar addSubview:b]; }
    b.frame = frame;
    [bar bringSubviewToFront:b];
    // No room (a long title or a crowded bar): don't cover anything.
    b.hidden = CGRectGetMinX(frame) < half * 0.5;
}

// Your picture is the bar's rightmost button: Musicx reads it (and its colour) there.
static void MXReadBarPicture(UIView *bar) {
    if (!bar.window || ![MXDream wantsAccountPicture]) return;
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    MXCollectTappables(bar, found);
    UIView *rightmost = nil;
    CGFloat furthest = -1;
    for (UIView *v in found) {
        if (!MXIsShown(v, bar)) continue;
        CGRect f = [v convertRect:v.bounds toView:bar];
        if (CGRectGetMidX(f) < bar.bounds.size.width / 2 || CGRectGetMaxX(f) <= furthest) continue;
        furthest = CGRectGetMaxX(f);
        rightmost = v;
    }
    [MXDream noteTopBarButton:rightmost];
}

%hook YTMNavigationBarView
- (void)layoutSubviews {
    %orig;
    MXPlaceTopButton(self);
}
- (void)didMoveToWindow {
    %orig;
    // Some of the app's buttons (like notifications) show up a moment later.
    __weak UIView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.window) MXPlaceTopButton(weakSelf);
    });
    // The picture loads after the bar: read it a moment later, and again in case it was slow.
    for (NSNumber *delay in @[@2, @6]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.window) MXReadBarPicture(weakSelf);
        });
    }
}
%end

// Show or hide the button right away when the switch in Musicx Settings changes.
static void MXRelayoutBars(UIView *view) {
    if ([view isKindOfClass:%c(YTMNavigationBarView)]) { [view setNeedsLayout]; return; }
    for (UIView *sub in view.subviews) MXRelayoutBars(sub);
}

#pragma mark - App start

static BOOL gWelcomeTrying;
static NSInteger gWelcomeTries, gWelcomeCalm;
static const NSInteger kWelcomeMaxTries = 100; // 3 s apart: five minutes, time enough to sign in

// Whether a controller, or one inside it, is a sign-in screen or a pop-up.
static BOOL MXControllerBlocks(UIViewController *vc, int depth) {
    if (!vc || depth > 6) return NO;
    if (YTMUBlocksWelcome(NSStringFromClass([vc class]))) return YES;
    for (UIViewController *child in vc.childViewControllers) if (MXControllerBlocks(child, depth + 1)) return YES;
    return MXControllerBlocks(vc.presentedViewController, depth + 1);
}

// Whether a view on top of a window (an alert, a dialog) is showing.
static BOOL MXOverlayBlocks(UIView *view, int depth) {
    if (!view || view.hidden || view.alpha < 0.01 || depth > 2) return NO;
    if (YTMUBlocksWelcome(NSStringFromClass([view class]))) return YES;
    for (UIView *sub in view.subviews) if (MXOverlayBlocks(sub, depth + 1)) return YES;
    return NO;
}

// YouTube Music is signing them in, or showing an alert ("Workaround activated…").
static BOOL MXSomethingShowing(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden || w.alpha < 0.01) continue;
        if (MXControllerBlocks(w.rootViewController, 0)) return YES;
        if (MXOverlayBlocks(w, 0)) return YES;
    }
    return NO;
}

// The key window's root controller, when YouTube Music's own screen is up with nothing presented over it.
static UIViewController *MXUncoveredRoot(void) {
    UIWindow *key = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { key = w; break; }
    UIViewController *root = key.rootViewController;
    if (!root.view.window || root.presentedViewController || root.isBeingPresented) return nil;
    return root;
}

// The welcome with the two setup steps, once: when they're signed in and nothing
// else is showing (no sign-in screen, no alert), so it never covers YouTube Music's
// own screens. Gives up for this launch after five minutes.
static void MXTryWelcome(void) {
    if (MXPrefBool(MXWelcomeShownKey) || [UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        gWelcomeTrying = NO; // tries again next time the app is active
        return;
    }
    UIViewController *root = [YTMUInnerTube hasAuthorization] && !MXSomethingShowing() ? MXUncoveredRoot() : nil;
    gWelcomeCalm = root ? gWelcomeCalm + 1 : 0;
    // Shown after two calm checks in a row: not in the moment between sign-in and its alert.
    if (gWelcomeCalm < 2) {
        if (++gWelcomeTries >= kWelcomeMaxTries) { gWelcomeTrying = NO; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MXTryWelcome(); });
        return;
    }
    gWelcomeTrying = NO;
    MXWelcomeController *welcome = [MXWelcomeController new];
    welcome.modalPresentationStyle = UIModalPresentationFullScreen;
    welcome.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [root presentViewController:welcome animated:YES completion:nil];
    MXSetPrefBool(MXWelcomeShownKey, YES);
}

static void MXAppBecameActive(void) {
    // Carries on analyzing the library if it was started and the switch for it is on.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[YTMULibrary shared] resumeIfWanted];
    });
    // A good moment to read the account picture off YouTube Music's top bar.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!MXSomethingShowing() && MXUncoveredRoot()) [MXDream refreshAccountColor];
    });
    if (MXPrefBool(MXWelcomeShownKey) || gWelcomeTrying || gWelcomeTries >= kWelcomeMaxTries) return;
    gWelcomeTrying = YES;
    gWelcomeCalm = 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MXTryWelcome(); });
}

%ctor {
    %init;
    // Another account: its picture and colour, and the last one's artists are forgotten.
    [[NSNotificationCenter defaultCenter] addObserverForName:YTMUAccountDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        [YTMUVibeInterpreter learnArtistsFrom:@[]];
        [MXDream accountChanged];
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) { MXAppBecameActive(); }];
    [[NSNotificationCenter defaultCenter] addObserverForName:MXPrefsChangedNotification object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        for (UIWindow *window in [UIApplication sharedApplication].windows) MXRelayoutBars(window);
    }];
}
