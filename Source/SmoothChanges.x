#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/message.h>
#import "Headers/YTPlayerViewController.h"
#import "Musicx/MXSmoothChanges.h"
#import "Musicx/MXPlayer.h"
#import "Musicx/MXNextSong.h"

// Smooth song changes (Musicx/MXSmoothChanges.m): what YouTube Music's player
// does with its audio, and which song plays. Part of Musicx, so it doesn't follow
// YTMusicUltimate's master switch; turned off in Your Musicx (Settings).

%hook AVSampleBufferAudioRenderer
- (void)enqueueSampleBuffer:(CMSampleBufferRef)buffer {
    [MXSmoothChanges renderer:self willEnqueue:buffer];
    %orig;
}
- (BOOL)isReadyForMoreMediaData {
    return %orig || [MXSmoothChanges rendererWantsMore:self];
}
- (void)flush {
    [MXSmoothChanges rendererWillFlush:self];
    %orig;
}
- (void)flushFromSourceTime:(CMTime)time completionHandler:(void (^)(BOOL))handler {
    [MXSmoothChanges rendererWillFlush:self];
    %orig;
}
- (void)setVolume:(float)volume {
    %orig([MXSmoothChanges volumeFor:self wanted:volume]);
}
%end

%hook AVSampleBufferRenderSynchronizer
- (void)addRenderer:(id)renderer {
    %orig;
    [MXSmoothChanges synchronizer:self added:renderer];
}
- (void)setRate:(float)rate time:(CMTime)time {
    [MXSmoothChanges synchronizerWillChange:self time:time];
    if (![MXSmoothChanges synchronizer:self starts:rate time:time by:@"rate and time"]) %orig;
}
- (void)setRate:(float)rate {
    [MXSmoothChanges synchronizerWillChange:self time:kCMTimeInvalid];
    if (![MXSmoothChanges synchronizer:self starts:rate time:kCMTimeInvalid by:@"rate"]) %orig;
}
%end

// iOS 14.5 and later.
%group HostTime
%hook AVSampleBufferRenderSynchronizer
- (void)setRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime {
    [MXSmoothChanges synchronizerWillChange:self time:time];
    if (![MXSmoothChanges synchronizer:self starts:rate time:time by:@"rate, time and host time"]) %orig;
}
%end
%end

// Videos are left as they are, like Apple Music does.
%hook AVSampleBufferDisplayLayer
- (void)enqueueSampleBuffer:(CMSampleBufferRef)buffer {
    %orig;
    [MXSmoothChanges videoFrameShown];
}
%end

%hook YTPlayerViewController
- (void)singleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    @try { [MXSmoothChanges playerTick:self]; } @catch (__unused NSException *e) {}
    @try { [MXPlayer playerTick:self]; } @catch (__unused NSException *e) {}
}
- (void)potentiallyMutatedSingleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    @try { [MXSmoothChanges playerTick:self]; } @catch (__unused NSException *e) {}
    @try { [MXPlayer playerTick:self]; } @catch (__unused NSException *e) {}
}
%end

// The app's queue, to know which song comes next before it's there (Musicx/MXNextSong.m).
// Newer versions of the app call some of these classes ...Impl.
%hook YTQueueController
+ (id)allocWithZone:(struct _NSZone *)zone {
    id controller = %orig;
    [MXNextSong queueMade:controller];
    return controller;
}
- (BOOL)isAutoplaySupported {
    [MXNextSong queueMade:self];
    return %orig;
}
%end

%hook YTQueueControllerImpl
+ (id)allocWithZone:(struct _NSZone *)zone {
    id controller = %orig;
    [MXNextSong queueMade:controller];
    return controller;
}
%end

static id Get(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *Text(id value) {
    return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

// A play command: which playlist it plays from, so albums played in order are left alone.
static void NotePlayCommand(id command) {
    @try {
        id watch = Get(command, @"watchEndpoint");
        NSString *video = Text(Get(watch, @"videoId")), *playlist = Text(Get(watch, @"playlistId"));
        NSString *list = Text(Get(Get(command, @"watchPlaylistEndpoint"), @"playlistId"));
        if (video || playlist) [MXSmoothChanges playbackStartedFromPlaylist:playlist];
        else if (list) [MXSmoothChanges playbackStartedFromPlaylist:list];
    } @catch (__unused NSException *e) {}
}

%hook UIViewController
- (void)handleCommand:(id)command sender:(id)sender {
    NotePlayCommand(command);
    %orig;
}
- (void)handleCommand:(id)command {
    NotePlayCommand(command);
    %orig;
}
%end

%ctor {
    %init;
    if ([AVSampleBufferRenderSynchronizer instancesRespondToSelector:@selector(setRate:time:atHostTime:)]) %init(HostTime);
}
