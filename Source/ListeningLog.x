#import <UIKit/UIKit.h>
#import "Headers/YTPlayerViewController.h"
#import "AIPlaylist/YTMUListenLog.h"
#import "AIPlaylist/YTMULibrary.h"

// Feeds YTMUListenLog: playback position of the current song, and signs that
// a person is using the phone. Used by Musicx AI to tell real listens from
// skips, quick previews and music left playing while asleep.

// Title and artist of the song now playing, once per song.
static void YTMUNoteDetails(YTPlayerViewController *player, NSString *videoId) {
    YTIVideoDetails *details = nil;
    @try {
        YTPlayerResponse *response = [player respondsToSelector:@selector(playerResponse)] ? player.playerResponse : nil;
        YTIPlayerResponse *data = [response respondsToSelector:@selector(playerData)] ? response.playerData : nil;
        details = [data respondsToSelector:@selector(videoDetails)] ? data.videoDetails : nil;
    } @catch (__unused NSException *e) {
        details = nil;
    }
    if (![details respondsToSelector:@selector(videoId)] || ![details respondsToSelector:@selector(title)]) return;
    if (![details.videoId isEqualToString:videoId]) return; // still the previous song's
    NSString *author = [details respondsToSelector:@selector(author)] ? details.author : nil;
    [[YTMUListenLog shared] noteTitle:details.title author:author forVideoId:videoId];
}

static void YTMUNoteTime(YTPlayerViewController *player) {
    [[YTMULibrary shared] notePlaying]; // off screen, the library analysis goes on while music plays
    NSString *videoId = [player currentVideoID];
    if (!videoId.length) return;
    YTMUListenLog *log = [YTMUListenLog shared];
    if ([log needsDetailsFor:videoId]) YTMUNoteDetails(player, videoId);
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
