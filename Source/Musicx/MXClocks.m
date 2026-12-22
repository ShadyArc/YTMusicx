#import "MXClocks.h"
#import <objc/message.h>

static const double kStartAhead = 0.12; // a start is set this far ahead, so both players get there

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }

double MXClockNow(AVSampleBufferRenderSynchronizer *player) {
    if (!player) return NAN;
    if (player.rate > 0 && player.timebase) {
        CMClockRef host = CMClockGetHostTimeClock();
        double now = Seconds(CMSyncConvertTime(CMClockGetTime(host), host, player.timebase));
        if (isfinite(now)) return now;
    }
    return Seconds(player.currentTime);
}

double MXClocksApart(AVSampleBufferRenderSynchronizer *ours, AVSampleBufferRenderSynchronizer *theirs) {
    CMTimebaseRef a = ours.timebase, b = theirs.timebase;
    if (!a || !b) return NAN;
    CMClockRef host = CMClockGetHostTimeClock();
    CMTime now = CMClockGetTime(host);
    return Seconds(CMSyncConvertTime(now, host, a)) - Seconds(CMSyncConvertTime(now, host, b));
}

BOOL MXFollowClock(AVSampleBufferRenderSynchronizer *ours, AVSampleBufferRenderSynchronizer *theirs, double apart, CMTime first) {
    CMTimebaseRef timebase = theirs.timebase;
    SEL start = @selector(setRate:time:atHostTime:);
    if (!timebase || !(theirs.rate > 0) || !isfinite(apart) || ![ours respondsToSelector:start]) return NO;
    CMClockRef host = CMClockGetHostTimeClock();
    CMTime ahead = CMTimeMakeWithSeconds(apart, 1000000000);
    CMTime at = CMTimeAdd(CMClockGetTime(host), CMTimeMakeWithSeconds(kStartAhead, 1000000000));
    CMTime time = CMTimeAdd(CMSyncConvertTime(at, host, timebase), ahead);
    if (!CMTIME_IS_NUMERIC(time)) return NO;
    if (CMTIME_IS_NUMERIC(first) && CMTimeCompare(time, first) < 0) {
        time = first;
        at = CMSyncConvertTime(CMTimeSubtract(first, ahead), timebase, host);
        if (!CMTIME_IS_NUMERIC(at)) return NO;
    }
    ((void (*)(id, SEL, float, CMTime, CMTime))objc_msgSend)(ours, start, 1.0f, time, at);
    return YES;
}
