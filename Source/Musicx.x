#import <UIKit/UIKit.h>
#import "Musicx/MXPrefs.h"
#import "Musicx/MXDreamUI.h"
#import "Musicx/MXSettingsController.h"
#import "Musicx/MXStudioViewController.h"
#import "Musicx/MXWelcomeController.h"
#import "AIPlaylist/YTMULibrary.h"
#import "AIPlaylist/YTMUInnerTube.h"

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
    MXStudioViewController *studio = [MXStudioViewController new];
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
}
%end

// Show or hide the button right away when the switch in Musicx Settings changes.
static void MXRelayoutBars(UIView *view) {
    if ([view isKindOfClass:%c(YTMNavigationBarView)]) { [view setNeedsLayout]; return; }
    for (UIView *sub in view.subviews) MXRelayoutBars(sub);
}

#pragma mark - App start

static BOOL gWelcomeTrying;
static NSInteger gWelcomeTries;

// The key window's root controller, when YouTube Music's own screen is up with nothing presented over it.
static UIViewController *MXUncoveredRoot(void) {
    UIWindow *key = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { key = w; break; }
    UIViewController *root = key.rootViewController;
    if (!root.view.window || root.presentedViewController || root.isBeingPresented) return nil;
    return root;
}

// The welcome with the two setup steps, once: when they're signed in and nothing
// else is showing, so it never covers YouTube Music's own screens. Gives up for
// this launch after 10 tries, 3 seconds apart.
static void MXTryWelcome(void) {
    if (MXPrefBool(MXWelcomeShownKey) || [UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        gWelcomeTrying = NO; // tries again next time the app is active
        return;
    }
    UIViewController *root = [YTMUInnerTube hasAuthorization] ? MXUncoveredRoot() : nil;
    if (!root) {
        if (++gWelcomeTries >= 10) { gWelcomeTrying = NO; return; }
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
    if (MXPrefBool(MXWelcomeShownKey) || gWelcomeTrying || gWelcomeTries >= 10) return;
    gWelcomeTrying = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MXTryWelcome(); });
}

%ctor {
    %init;
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) { MXAppBecameActive(); }];
    [[NSNotificationCenter defaultCenter] addObserverForName:MXPrefsChangedNotification object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        for (UIWindow *window in [UIApplication sharedApplication].windows) MXRelayoutBars(window);
    }];
}
