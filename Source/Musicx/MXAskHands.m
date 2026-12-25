#import "MXAskHands.h"
#import <MediaPlayer/MediaPlayer.h>
#import "MXLibraryTab.h"
#import "MXPlayer.h"
#import "MXPrefs.h"
#import "MXSmoothChanges.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUSongFeatures.h"

@implementation MXAskHands

// It's asked in the background.
static void OnMain(void (^block)(void)) {
    if ([NSThread isMainThread]) block(); else dispatch_sync(dispatch_get_main_queue(), block);
}

- (BOOL)isOn:(NSString *)what {
    __block BOOL on = NO;
    OnMain(^{
        if ([what isEqualToString:YTMUAskSongChanges]) on = [MXSmoothChanges isEnabled];
        else if ([what isEqualToString:YTMUAskTopButton]) on = !MXPrefBool(MXHideTopButtonKey);
        else if ([what isEqualToString:YTMUAskAnalysis]) on = ![[YTMULibrary shared] isPaused];
        else if ([what isEqualToString:YTMUAskAutoAnalyze]) on = [YTMULibrary autoAnalyze];
    });
    return on;
}

- (void)set:(NSString *)what on:(BOOL)on {
    OnMain(^{
        if ([what isEqualToString:YTMUAskSongChanges]) [MXSmoothChanges setEnabled:on];
        else if ([what isEqualToString:YTMUAskTopButton]) MXSetPrefBool(MXHideTopButtonKey, !on);
        else if ([what isEqualToString:YTMUAskAnalysis]) { if (on) [[YTMULibrary shared] carryOn]; else [[YTMULibrary shared] pause]; }
        else if ([what isEqualToString:YTMUAskAutoAnalyze]) [YTMULibrary setAutoAnalyze:on];
    });
}

- (void)fix:(NSString *)what of:(YTMUTrack *)song to:(id)value {
    [[YTMUFeatureStore shared] fix:what of:song to:value];
    dispatch_async(dispatch_get_main_queue(), ^{ MXShelfRefresh(); });
}

- (YTMUTrack *)playing {
    __block YTMUTrack *song = nil;
    OnMain(^{
        NSString *now = [MXPlayer playingId];
        if (!now.length) return;
        for (NSArray<YTMUTrack *> *from in @[[YTMULibrary shared].tracks ?: @[], [[YTMUListenLog shared] playedTracks] ?: @[]])
            for (YTMUTrack *t in from) if ([t.videoId isEqualToString:now]) { song = t; return; }
        // One they never played before: what the lock screen says of it.
        NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
        id title = info[MPMediaItemPropertyTitle], artist = info[MPMediaItemPropertyArtist];
        if (![title isKindOfClass:[NSString class]] || ![title length]) return;
        song = [YTMUTrack new];
        song.videoId = now;
        song.title = title;
        song.artist = [artist isKindOfClass:[NSString class]] ? artist : nil;
    });
    return song;
}

- (NSString *)analysisNote {
    __block NSString *note = nil;
    OnMain(^{
        YTMULibrary *l = [YTMULibrary shared];
        note = YTMULibraryHeadline(l.totalCount, l.analyzedCount, l.heardCount, [YTMUFeatureStore canListen], l.isAnalyzing);
    });
    return note;
}

@end
