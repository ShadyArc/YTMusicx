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

// Read a moment after its first header, and after it's signed when that comes later: by then the
// token and the channel's page id are both there, in whichever order the app sets them.
static void YTMUAINoteHeader(NSMutableURLRequest *request, BOOL signing) {
    static char noted, signedToo;
    const void *key = signing ? &signedToo : &noted;
    if ((request.URL && !YTMUAIIsYouTubeHost(request.URL)) || objc_getAssociatedObject(request, key)) return;
    objc_setAssociatedObject(request, key, @YES, OBJC_ASSOCIATION_RETAIN);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (YTMUAIIsYouTubeHost(request.URL)) [YTMUInnerTube noteRequest:request]; // the address may be set after the headers
    });
}

static BOOL YTMUAIIsSigning(NSString *field) {
    return [field isKindOfClass:[NSString class]] && [field caseInsensitiveCompare:@"Authorization"] == NSOrderedSame;
}

%hook NSMutableURLRequest
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self, YTMUAIIsSigning(field));
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    %orig;
    YTMUAINoteHeader(self, YTMUAIIsSigning(field));
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)fields {
    %orig;
    YTMUAINoteHeader(self, [self valueForHTTPHeaderField:@"Authorization"] != nil);
}
%end

// Part of Musicx, so it doesn't follow YTMusicUltimate's master switch.
%ctor {
    %init;
}
