#import <Foundation/Foundation.h>
#import "AIPlaylist/YTMUInnerTube.h"

// Captures the app's own sign-in token, so Musicx AI can read the library and
// save playlists as the signed-in user. The token is only ever sent back to
// YouTube Music.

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

// Part of Musicx, so it doesn't follow YTMusicUltimate's master switch.
%ctor {
    %init;
}
