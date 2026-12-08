#import <UIKit/UIKit.h>
#import "AIPlaylist/YTMUInnerTube.h"
#import "AIPlaylist/YTMUAIPlaylistViewController.h"

// AI Playlist: entry point in the account menu, and capture of the app's own
// sign-in token so the feature can read the library and create playlists.

@interface YTMAccountButton : UIButton
- (id)initWithTitle:(id)arg1 identifier:(id)arg2 icon:(id)arg3 actionBlock:(void (^)(BOOL finished))arg4;
@end

@interface YTMAvatarAccountView : UIView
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

%hook YTMAvatarAccountView
- (void)setAccountMenuUpperButtons:(id)upper lowerButtons:(id)lower {
    UIImage *icon = [[UIImage systemImageNamed:@"sparkles"] imageWithTintColor:[UIColor systemRedColor]
                                                                 renderingMode:UIImageRenderingModeAlwaysOriginal];
    __weak UIView *weakSelf = self;
    YTMAccountButton *button = [[%c(YTMAccountButton) alloc] initWithTitle:@"AI Playlist" identifier:@"ytmu.aiplaylist" icon:icon actionBlock:^(BOOL finished) {
        UIViewController *host = weakSelf._viewControllerForAncestor;
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[YTMUAIPlaylistViewController new]];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [host presentViewController:nav animated:YES completion:nil];
    }];
    button.tintColor = [UIColor systemRedColor];

    NSMutableArray *newLower = [NSMutableArray arrayWithArray:lower ?: @[]];
    if (button) [newLower addObject:button];
    %orig(upper, newLower);
}
%end

%ctor {
    NSDictionary *prefs = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    // Same master switch as the rest of the tweak (on by default).
    if (prefs[@"YTMUltimateIsEnabled"] && ![prefs[@"YTMUltimateIsEnabled"] boolValue]) return;
    %init;
}
