#import <UIKit/UIKit.h>
#import "Headers/YTPlayerViewController.h"
#import "AIPlaylist/YTMUListenLog.h"

// Feeds YTMUListenLog: playback position of the current song, and signs that
// a person is using the phone. Used by AI Playlist to tell real listens from
// skips, quick previews and music left playing while asleep.

static void YTMUNoteTime(YTPlayerViewController *player) {
    NSString *videoId = [player currentVideoID];
    if (!videoId.length) return;
    [[YTMUListenLog shared] playerAt:[player currentVideoMediaTime]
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

%ctor {
    NSDictionary *prefs = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (prefs[@"YTMUltimateIsEnabled"] && ![prefs[@"YTMUltimateIsEnabled"] boolValue]) return;
    %init;
}
