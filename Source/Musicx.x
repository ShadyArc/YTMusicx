#import <UIKit/UIKit.h>
#import "Musicx/MXPrefs.h"
#import "Musicx/MXDreamUI.h"
#import "Musicx/MXSettingsController.h"
#import "Musicx/MXStudioViewController.h"

// Musicx's two ways in, kept apart from YTMusicUltimate:
//  - "Musicx Settings" in the account menu (tap your profile picture)
//  - a ✨ button in the top bar that opens Musicx AI
// Neither follows YTMusicUltimate's master switch.

@interface YTMAccountButton : UIButton
- (id)initWithTitle:(id)title identifier:(id)identifier icon:(id)icon actionBlock:(void (^)(BOOL finished))block;
@end

@interface YTMAvatarAccountView : UIView
@end

@interface QTMButton : UIButton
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

// The bar is the app's own, so the button goes next to the app's buttons
// (cast, search) instead of at a fixed spot: inside their stack view if
// they're in one, otherwise just to the left of the leftmost one. If the
// layout isn't recognised there's no button; Musicx AI is still in
// Musicx Settings.

static const NSInteger kMXTopButtonTag = 0x4D584149; // "MXAI"

static void MXCollectButtons(UIView *view, NSMutableArray<UIView *> *out) {
    for (UIView *v in view.subviews) {
        if (v.tag == kMXTopButtonTag) continue;
        if ([v isKindOfClass:%c(QTMButton)]) { [out addObject:v]; continue; }
        MXCollectButtons(v, out);
    }
}

@interface MXTopButton : UIButton
@end

@implementation MXTopButton
- (void)open {
    MXOpenStudio(self);
}
@end

static UIButton *MXMakeTopButton(CGSize size) {
    MXTopButton *b = [MXTopButton buttonWithType:UIButtonTypeCustom];
    b.tag = kMXTopButtonTag;
    [b setImage:[MXDream sparklesWithPointSize:19 canvas:CGSizeMake(28, 28)] forState:UIControlStateNormal];
    b.adjustsImageWhenHighlighted = YES;
    b.accessibilityLabel = @"Musicx AI";
    b.accessibilityHint = @"Make a playlist from a vibe";
    b.frame = CGRectMake(0, 0, size.width, size.height);
    [b addTarget:b action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

%hook YTMNavigationBarView
- (void)layoutSubviews {
    %orig;
    UIView *existing = [self viewWithTag:kMXTopButtonTag];
    if (MXPrefBool(MXHideTopButtonKey)) { [existing removeFromSuperview]; return; }

    // The app's visible buttons on the right half of the bar.
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    MXCollectButtons(self, buttons);
    UIView *anchor = nil;
    CGFloat anchorX = CGFLOAT_MAX;
    for (UIView *b in buttons) {
        if (b.hidden || b.alpha < 0.01 || CGRectIsEmpty(b.bounds)) continue;
        CGRect f = [b convertRect:b.bounds toView:self];
        if (CGRectGetMidX(f) < self.bounds.size.width / 2) continue;
        if (f.origin.x < anchorX) { anchorX = f.origin.x; anchor = b; }
    }
    if (!anchor) return;
    UIView *container = anchor.superview;

    if ([container isKindOfClass:[UIStackView class]]) {
        UIStackView *stack = (UIStackView *)container;
        if (existing && existing.superview != stack) { [existing removeFromSuperview]; existing = nil; }
        if (!existing) {
            UIButton *b = MXMakeTopButton(anchor.bounds.size);
            [b.widthAnchor constraintEqualToConstant:anchor.bounds.size.width].active = YES;
            NSUInteger i = [stack.arrangedSubviews indexOfObject:anchor];
            [stack insertArrangedSubview:b atIndex:i == NSNotFound ? 0 : i];
        }
        return;
    }

    if (existing && existing.superview != container) { [existing removeFromSuperview]; existing = nil; }
    UIView *b = existing ?: MXMakeTopButton(anchor.bounds.size);
    if (!existing) [container addSubview:b];
    // Same gap as between the app's own buttons, if there are two side by side.
    CGFloat gap = 0, best = CGFLOAT_MAX;
    for (UIView *o in buttons) {
        if (o == anchor || o.superview != container || o.hidden) continue;
        CGFloat d = CGRectGetMinX(o.frame) - CGRectGetMaxX(anchor.frame);
        if (d >= 0 && d < best) { best = d; gap = d; }
    }
    CGSize size = anchor.frame.size;
    b.frame = CGRectMake(CGRectGetMinX(anchor.frame) - gap - size.width, CGRectGetMinY(anchor.frame), size.width, size.height);
    b.hidden = CGRectGetMinX(b.frame) < 0;
}
%end

// Show or hide the button right away when the switch in Musicx Settings changes.
static void MXRelayoutBars(UIView *view) {
    if ([view isKindOfClass:%c(YTMNavigationBarView)]) { [view setNeedsLayout]; return; }
    for (UIView *sub in view.subviews) MXRelayoutBars(sub);
}

%ctor {
    %init;
    [[NSNotificationCenter defaultCenter] addObserverForName:MXPrefsChangedNotification object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        for (UIWindow *window in [UIApplication sharedApplication].windows) MXRelayoutBars(window);
    }];
}
