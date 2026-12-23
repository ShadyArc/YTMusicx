#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AIPlaylist/YTMUInnerTube.h"

// Captures the app's own sign-in token, so Musicx AI can read the library and
// save playlists as the signed-in user. The token is only ever sent back to
// YouTube Music.

static BOOL YTMUAIIsYouTubeHost(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    return [host hasSuffix:@"youtube.com"] || [host hasSuffix:@"youtubei.googleapis.com"];
}

// Read once, a moment after its first header: by then the token and the channel's page id are
// both there, in whichever order the app sets them.
static void YTMUAINoteHeader(NSMutableURLRequest *request) {
    static char noted;
    if (!YTMUAIIsYouTubeHost(request.URL) || objc_getAssociatedObject(request, &noted)) return;
    objc_setAssociatedObject(request, &noted, @YES, OBJC_ASSOCIATION_RETAIN);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [YTMUInnerTube noteRequest:request];
    });
}

%hook NSMutableURLRequest
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self);
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self);
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)fields {
    %orig;
    YTMUAINoteHeader(self);
}
%end

// Part of Musicx, so it doesn't follow YTMusicUltimate's master switch.
%ctor {
    %init;
}
