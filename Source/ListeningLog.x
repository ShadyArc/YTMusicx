#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import "Headers/YTPlayerViewController.h"
#import "AIPlaylist/YTMUListenLog.h"
#import "AIPlaylist/YTMULibrary.h"
#import "Musicx/MXProbe.h"

// Feeds YTMUListenLog: playback position of the current song, and signs that
// a person is using the phone. Used by Musicx AI to tell real listens from
// skips, quick previews and music left playing while asleep. While listening privately,
// nothing is noted but which songs not to take from the history.

// Title and artist from the player itself, when it says.
static NSArray<NSString *> *YTMUPlayerDetails(YTPlayerViewController *player, NSString *videoId) {
    @try {
        YTPlayerResponse *response = [player respondsToSelector:@selector(playerResponse)] ? player.playerResponse : nil;
        YTIPlayerResponse *data = [response respondsToSelector:@selector(playerData)] ? response.playerData : nil;
        YTIVideoDetails *details = [data respondsToSelector:@selector(videoDetails)] ? data.videoDetails : nil;
        if (![details respondsToSelector:@selector(videoId)] || ![details respondsToSelector:@selector(title)]) return nil;
        if (![details.videoId isEqualToString:videoId] || !details.title.length) return nil; // still the previous song's
        return @[details.title, ([details respondsToSelector:@selector(author)] ? details.author : nil) ?: @""];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

// What the lock screen shows, whichever way YouTube Music sets it.
static NSDictionary *sLockScreen;
static NSDictionary *LockScreen(void) {
    @synchronized ([MPNowPlayingInfoCenter class]) { if (sLockScreen) return sLockScreen; }
    return [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
}

// Finds out what the song playing now is called, once each time it changes: from the songs Musicx
// knows, by id, from the player (which doesn't say in every version of the app), or else from the
// lock screen. For the listen log and, a line each, the test log.
static void YTMUNameSong(YTPlayerViewController *player, NSString *videoId) {
    static NSString *current = nil, *before = nil;
    static CFTimeInterval since = 0;
    static BOOL named = NO, known = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ // read from disk: not on the main thread
            [YTMUFeatureStore shared];
            dispatch_async(dispatch_get_main_queue(), ^{ known = YES; });
        });
    });
    NSDictionary *shown = LockScreen();
    NSString *title = shown[MPMediaItemPropertyTitle], *artist = shown[MPMediaItemPropertyArtist];
    if (![videoId isEqualToString:current]) {
        current = [videoId copy];
        before = title;
        since = CACurrentMediaTime();
        named = NO;
    }
    if (named) return;
    double length = player.currentVideoTotalMediaTime, waited = CACurrentMediaTime() - since;
    double duration = [shown[MPMediaItemPropertyPlaybackDuration] doubleValue];
    YTMUSongFeatures *song = known ? [[YTMUFeatureStore shared] featuresFor:videoId] : nil;
    NSArray<NSString *> *said = song.title.length ? nil : YTMUPlayerDetails(player, videoId);
    NSString *from = nil;
    if (song.title.length) {
        title = song.title; artist = song.artist;
        from = @"your library";
    } else if (said) {
        title = said[0]; artist = said[1];
        from = @"the player";
    } else if (known && MXProbeShowsSong(title, duration, before, length, waited)) {
        from = @"the lock screen";
    }
    if (!from && waited < 15) return; // it may still come
    named = YES;
    if (from) {
        MXProbeKeepName(videoId, title, artist);
        YTMUListenLog *log = [YTMUListenLog shared];
        if (![log hasNameFor:videoId]) [log noteTitle:title author:artist forVideoId:videoId];
    }
    NSString *name = from ? MXProbeNameOf(videoId) : nil, *seconds = length > 0 ? [NSString stringWithFormat:@"%.1f s long", length] : @"length unknown";
    if (name) MXProbeNote([NSString stringWithFormat:@"Now playing: %@ (%@; name from %@)", name, seconds, from]);
    else MXProbeNote([NSString stringWithFormat:@"Now playing: a song whose name wasn't found (%@; not in your library; lock screen: %@, %@)", seconds,
                      title.length ? @"a title" : (shown ? @"no title" : @"nothing"), duration > 0 ? [NSString stringWithFormat:@"%.1f s long", duration] : @"no length"]);
}

static void YTMUNoteTime(YTPlayerViewController *player) {
    static NSString *playedPrivately = nil;
    [[YTMULibrary shared] notePlaying]; // off screen, the library analysis goes on while music plays
    NSString *videoId = [player currentVideoID];
    if (!videoId.length) return;
    YTMUListenLog *log = [YTMUListenLog shared];
    if ([YTMUListenLog privateUntil] && [YTMUListenLog isEnabled]) {
        if ([videoId isEqualToString:playedPrivately]) return;
        playedPrivately = [videoId copy];
        [log playedPrivately:videoId theirs:[[YTMULibrary shared] knows:videoId]];
        return;
    }
    playedPrivately = nil;
    if (![YTMUListenLog isRecording]) return;
    YTMUNameSong(player, videoId);
    [log playerAt:[player currentVideoMediaTime]
         duration:player.currentVideoTotalMediaTime
          videoId:videoId];
}

%hook YTPlayerViewController
- (void)singleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    YTMUNoteTime(self);
}
- (void)potentiallyMutatedSingleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    YTMUNoteTime(self);
}
%end

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    %orig;
    @synchronized ([MPNowPlayingInfoCenter class]) { sLockScreen = [info copy]; }
}
%end

%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    %orig;
    if (event.type != UIEventTypeTouches) return;
    static NSTimeInterval last = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - last < 2) return; // cheap: at most once every 2 seconds
    for (UITouch *t in event.allTouches) {
        if (t.phase == UITouchPhaseBegan) { last = now; [[YTMUListenLog shared] userInteracted]; break; }
    }
}
%end

// Part of Musicx, so it doesn't follow YTMusicUltimate's master switch.
// Turned off in Musicx Settings (YTMUListenLog then records nothing).
%ctor {
    [YTMUAccount alwaysTell:[YTMUListenLog class]]; // what it kept before a sign-in was checked goes to whose it was
    %init;
}
