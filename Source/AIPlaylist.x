#import <UIKit/UIKit.h>
#import "AIPlaylist/YTMUInnerTube.h"
#import "AIPlaylist/YTMUAIPlaylistViewController.h"
#import "AIPlaylist/YTMUAIFeaturesController.h"

// AI Features: the top-bar button that opens it, and capture of the app's own
// sign-in token so AI Playlist can read the library and create playlists.

@interface QTMButton : UIButton
@end

@interface YTMNavigationBarView : UIView
@end

@interface UIView (YTMUAIPrivate)
- (id)_viewControllerForAncestor;
@end

static BOOL YTMUAIIsYouTubeHost(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    return [host hasSuffix:@"youtube.com"] || [host hasSuffix:@"youtubei.googleapis.com"];
}

static void YTMUAINoteHeader(NSMutableURLRequest *request, NSString *value, NSString *field) {
    if (![field isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]]) return;
    if ([field caseInsensitiveCompare:@"Authorization"] != NSOrderedSame) return;
    if (![value hasPrefix:@"Bearer "] || !YTMUAIIsYouTubeHost(request.URL)) return;
    [YTMUInnerTube noteAuthorizationHeader:value];
}

%hook NSMutableURLRequest
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self, value, field);
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self, value, field);
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)fields {
    %orig;
    for (NSString *field in fields) YTMUAINoteHeader(self, fields[field], field);
}
%end

// A ✨ button in the top bar (next to cast and search) that opens AI Features.
// The bar is the app's own, so the button goes next to the app's buttons
// instead of at a fixed spot: inside their stack view if they're in one,
// otherwise just to the left of the leftmost one.

static const NSInteger kYTMUAIButtonTag = 0x41494254; // "AIBT"

static BOOL YTMUAITopButtonHidden(void) {
    NSDictionary *prefs = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [prefs[YTMUAIHideTopButtonKey] boolValue];
}

static void YTMUAICollectButtons(UIView *view, NSMutableArray<UIView *> *out) {
    for (UIView *v in view.subviews) {
        if (v.tag == kYTMUAIButtonTag) continue;
        if ([v isKindOfClass:%c(QTMButton)]) { [out addObject:v]; continue; }
        YTMUAICollectButtons(v, out);
    }
}

@interface YTMUAITopButton : UIButton
@end

@implementation YTMUAITopButton
- (void)openAI {
    UIViewController *host = self._viewControllerForAncestor;
    while (host.presentedViewController) host = host.presentedViewController;
    if (!host) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[YTMUAIFeaturesController new]];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [host presentViewController:nav animated:YES completion:nil];
}
@end

static UIButton *YTMUAIMakeButton(CGSize size, UIColor *tint) {
    YTMUAITopButton *b = [YTMUAITopButton buttonWithType:UIButtonTypeSystem];
    b.tag = kYTMUAIButtonTag;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    [b setImage:[UIImage systemImageNamed:@"sparkles" withConfiguration:cfg] forState:UIControlStateNormal];
    b.tintColor = tint ?: [UIColor whiteColor];
    b.accessibilityLabel = @"AI Features";
    b.frame = CGRectMake(0, 0, size.width, size.height);
    [b addTarget:b action:@selector(openAI) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

%hook YTMNavigationBarView
- (void)layoutSubviews {
    %orig;
    UIView *existing = [self viewWithTag:kYTMUAIButtonTag];
    if (YTMUAITopButtonHidden()) { [existing removeFromSuperview]; return; }

    // The app's buttons on the right half of the bar, visible.
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    YTMUAICollectButtons(self, buttons);
    UIView *anchor = nil; CGFloat anchorX = CGFLOAT_MAX;
    for (UIView *b in buttons) {
        if (b.hidden || b.alpha < 0.01 || CGRectIsEmpty(b.bounds)) continue;
        CGRect f = [b convertRect:b.bounds toView:self];
        if (CGRectGetMidX(f) < self.bounds.size.width / 2) continue;
        if (f.origin.x < anchorX) { anchorX = f.origin.x; anchor = b; }
    }
    if (!anchor) return; // unknown layout: don't guess, AI Features is still in settings
    UIView *container = anchor.superview;

    if ([container isKindOfClass:[UIStackView class]]) {
        UIStackView *stack = (UIStackView *)container;
        if (existing && existing.superview != stack) { [existing removeFromSuperview]; existing = nil; }
        if (!existing) {
            UIButton *b = YTMUAIMakeButton(anchor.bounds.size, anchor.tintColor);
            [b.widthAnchor constraintEqualToConstant:anchor.bounds.size.width].active = YES;
            NSUInteger i = [stack.arrangedSubviews indexOfObject:anchor];
            [stack insertArrangedSubview:b atIndex:i == NSNotFound ? 0 : i];
        }
        return;
    }

    if (existing && existing.superview != container) { [existing removeFromSuperview]; existing = nil; }
    UIView *b = existing ?: YTMUAIMakeButton(anchor.bounds.size, anchor.tintColor);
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

%ctor {
    NSDictionary *prefs = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    // Same master switch as the rest of the tweak (on by default).
    if (prefs[@"YTMUltimateIsEnabled"] && ![prefs[@"YTMUltimateIsEnabled"] boolValue]) return;
    %init;
}
