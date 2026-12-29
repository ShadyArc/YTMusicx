#import "MXPlayer.h"
#import "MXDreamUI.h"
#import "MXProbe.h"
#import "../AIPlaylist/YTMUPlayLinks.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

// YouTube's own command objects, made by name (they live in the app).
@protocol MXWatchEndpoint <NSObject>
- (void)setVideoId:(NSString *)videoId;
- (void)setPlaylistId:(NSString *)playlistId;
- (void)setIndex:(unsigned int)index;
@end

@protocol MXCommand <NSObject>
- (void)setWatchEndpoint:(id)endpoint;
@end

@protocol MXPlayerScreen <NSObject>
- (NSString *)currentVideoID;
@end

@protocol MXCommandHandler <NSObject>
- (void)handleCommand:(id)command sender:(id)sender;
- (void)handleCommand:(id)command;
@end

typedef NS_ENUM(NSInteger, MXRoute) { MXRouteCommand, MXRouteLink, MXRouteSongAlone, MXRouteNone };

static const NSTimeInterval kWaitPerTry = 5;      // for the player to be on the song
static const NSTimeInterval kListTimeout = 4;     // for YouTube's temporary list

// The one play under way, if any.
static NSString *sWanted;                          // the song the player should be on
static NSString *sNow;   // the song the player is on
static BOOL sStarted;
static BOOL sOffline;    // there's no connection: only a downloaded song can start
static NSUInteger sPlayToken;
static __weak id sPlayer;       // the app's player
static CFTimeInterval sTickAt;  // when it last moved on

#pragma mark - Screens

static UIWindow *KeyWindow(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) return w;
    return [UIApplication sharedApplication].windows.firstObject;
}

static BOOL IsMusicx(UIViewController *vc) {
    UIViewController *shown = vc;
    if ([vc isKindOfClass:[UINavigationController class]]) shown = ((UINavigationController *)vc).viewControllers.firstObject;
    return [NSStringFromClass([shown class]) hasPrefix:@"MX"];
}

// YouTube Music's own top screen: the last one in the chain before any of Musicx's.
static UIViewController *AppScreen(void) {
    UIViewController *vc = KeyWindow().rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed && !IsMusicx(vc.presentedViewController))
        vc = vc.presentedViewController;
    return vc;
}

#pragma mark - Ways to start a song

static BOOL SendCommand(NSString *videoId, NSString *listId, NSUInteger index) {
    Class endpointClass = NSClassFromString(@"YTIWatchEndpoint"), commandClass = NSClassFromString(@"YTICommand");
    if (!endpointClass || !commandClass) return NO;
    id<MXWatchEndpoint> endpoint = [endpointClass new];
    id<MXCommand> command = [commandClass new];
    if (![endpoint respondsToSelector:@selector(setVideoId:)] || ![command respondsToSelector:@selector(setWatchEndpoint:)]) return NO;
    [endpoint setVideoId:videoId];
    if (listId.length && [endpoint respondsToSelector:@selector(setPlaylistId:)]) {
        [endpoint setPlaylistId:listId];
        if ([endpoint respondsToSelector:@selector(setIndex:)]) [endpoint setIndex:(unsigned int)index];
    }
    [command setWatchEndpoint:endpoint];
    id<MXCommandHandler> screen = (id<MXCommandHandler>)AppScreen();
    if ([screen respondsToSelector:@selector(handleCommand:sender:)]) { [screen handleCommand:command sender:nil]; return YES; }
    if ([screen respondsToSelector:@selector(handleCommand:)]) { [screen handleCommand:command]; return YES; }
    return NO;
}

// The song's link, handed to YouTube Music the way an opened music.youtube.com link arrives.
static BOOL OpenLink(NSURL *link) {
    if (!link) return NO;
    UIApplication *app = [UIApplication sharedApplication];
    NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
    activity.webpageURL = link;
    for (UIScene *scene in app.connectedScenes) {
        id<UISceneDelegate> delegate = scene.delegate;
        if (scene.activationState == UISceneActivationStateForegroundActive && [delegate respondsToSelector:@selector(scene:continueUserActivity:)]) {
            [delegate scene:scene continueUserActivity:activity];
            return YES;
        }
    }
    id<UIApplicationDelegate> delegate = app.delegate;
    if ([delegate respondsToSelector:@selector(application:continueUserActivity:restorationHandler:)])
        return [delegate application:app continueUserActivity:activity restorationHandler:^(NSArray *objects) {}];
    if ([delegate respondsToSelector:@selector(application:openURL:options:)])
        return [delegate application:app openURL:link options:@{}];
    return NO;
}

#pragma mark - YouTube's temporary list

@interface MXNoRedirects : NSObject <NSURLSessionTaskDelegate>
@end

@implementation MXNoRedirects
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil); // the answer itself says where the list is
}
@end

// YouTube answers a set of songs with a temporary list that isn't saved anywhere (background
// thread). The list's id, or nil.
static NSString *TemporaryList(NSArray<NSString *> *ids, NSString **why, BOOL *offline) {
    NSURL *url = YTMUTemporaryListURL(ids);
    if (!url) { *why = @"no songs"; return nil; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = kListTimeout;
    [request setValue:@"SOCS=CAI" forHTTPHeaderField:@"Cookie"]; // no cookie-consent page in its place
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = kListTimeout;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:[MXNoRedirects new] delegateQueue:nil];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    __block NSString *location = nil;
    __block NSInteger status = 0;
    __block NSError *failure = nil;
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        status = http.statusCode;
        location = http.allHeaderFields[@"Location"] ?: http.allHeaderFields[@"location"];
        failure = error;
        dispatch_semaphore_signal(finished);
    }] resume];
    dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kListTimeout + 1) * NSEC_PER_SEC)));
    [session finishTasksAndInvalidate];
    NSString *listId = YTMUTemporaryListId(location);
    *offline = [failure.domain isEqualToString:NSURLErrorDomain] && (failure.code == NSURLErrorNotConnectedToInternet || failure.code == NSURLErrorDataNotAllowed);
    if (!listId) *why = failure ? @"no answer" : [NSString stringWithFormat:@"answer %ld without a list", (long)status];
    return listId;
}

#pragma mark - Playing

@implementation MXPlayer

+ (void)closeMusicxScreens:(void (^)(void))done {
    UIViewController *vc = KeyWindow().rootViewController;
    while (vc.presentedViewController && !IsMusicx(vc.presentedViewController)) vc = vc.presentedViewController;
    if (!vc.presentedViewController) { if (done) done(); return; }
    [vc dismissViewControllerAnimated:YES completion:done];
}

+ (UIViewController *)topScreen {
    UIViewController *vc = KeyWindow().rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

+ (void)playerTick:(id)player {
    if (![player respondsToSelector:@selector(currentVideoID)]) return;
    id now = [(id<MXPlayerScreen>)player currentVideoID];
    if (![now isKindOfClass:[NSString class]] || ![now length]) return;
    sPlayer = player;
    sTickAt = CACurrentMediaTime();
    if (![now isEqualToString:sNow]) { sNow = [now copy]; [MXDream followSong]; [[NSNotificationCenter defaultCenter] postNotificationName:MXPlayingChangedNotification object:nil]; }
    if (sWanted && !sStarted && [now isEqualToString:sWanted]) sStarted = YES;
}

+ (NSString *)playingId { return sNow; }

#pragma mark - Holding the music

// The player's own way to pause and go on, when it has both.
static NSArray<NSString *> *HoldCalls(void) {
    for (NSArray *pair in @[@[@"pause", @"play"], @[@"pauseVideo", @"playVideo"]])
        if ([sPlayer respondsToSelector:NSSelectorFromString(pair[0])] && [sPlayer respondsToSelector:NSSelectorFromString(pair[1])]) return pair;
    return nil;
}

static void PlayerCall(NSString *name) {
    SEL selector = NSSelectorFromString(name);
    ((void (*)(id, SEL))[sPlayer methodForSelector:selector])(sPlayer, selector);
}

// Else what iOS tells every app that plays when a phone call begins and ends.
static void Interrupt(BOOL begins) {
    NSDictionary *info = begins ? @{AVAudioSessionInterruptionTypeKey: @(AVAudioSessionInterruptionTypeBegan)}
                                : @{AVAudioSessionInterruptionTypeKey: @(AVAudioSessionInterruptionTypeEnded), AVAudioSessionInterruptionOptionKey: @(AVAudioSessionInterruptionOptionShouldResume)};
    [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:info];
}

+ (BOOL)hold {
    // It ticks several times a second while it plays; the lock screen says when it's paused.
    id rate = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate];
    if (!sPlayer || CACurrentMediaTime() - sTickAt > 1.5) return NO;
    if ([rate isKindOfClass:[NSNumber class]] && [rate doubleValue] <= 0) return NO;
    NSArray *calls = HoldCalls();
    @try { calls ? PlayerCall(calls[0]) : Interrupt(YES); } @catch (__unused NSException *e) { return NO; }
    MXProbeNote([NSString stringWithFormat:@"Talking: the music was paused (%@)", calls ? calls[0] : @"as for a phone call"]);
    return YES;
}

+ (void)goOn {
    NSArray *calls = HoldCalls();
    @try { calls ? PlayerCall(calls[1]) : Interrupt(NO); } @catch (__unused NSException *e) {}
    CFTimeInterval asked = CACurrentMediaTime();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MXProbeNote([NSString stringWithFormat:@"Talking: the music %@ (%@)", sTickAt > asked + 0.3 ? @"plays on" : @"did not start again", calls ? calls[1] : @"as after a phone call"]);
    });
}

// The Musicx preview playlist older versions made in the library: removed once.
+ (void)removeOldPreview {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [YTMUInnerTube removeOldPreviewPlaylist]; });
    });
}

+ (void)playIds:(NSArray<NSString *> *)ids from:(NSUInteger)start savedPlaylist:(NSString *)savedPlaylist
           done:(void (^)(BOOL started))done {
    NSArray<NSString *> *order = YTMUPlayOrder(ids, start, 50);
    if (!order.count) { if (done) done(NO); return; }
    [self removeOldPreview];
    NSUInteger token = ++sPlayToken;
    sWanted = order.firstObject;
    sStarted = sOffline = NO;
    if (savedPlaylist.length) {
        [self tryRoute:MXRouteCommand song:order.firstObject list:savedPlaylist index:start queue:@"the saved playlist" token:token done:done];
        return;
    }
    if (order.count == 1) {
        [self tryRoute:MXRouteCommand song:order.firstObject list:nil index:0 queue:@"one song" token:token done:done];
        return;
    }
    [MXToast show:@"Starting your playlist…" in:KeyWindow()];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *why = nil;
        BOOL offline = NO;
        NSString *listId = TemporaryList(order, &why, &offline);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != sPlayToken) return;
            sOffline = offline;
            NSString *queue = listId ? [NSString stringWithFormat:@"a temporary list of %lu songs", (unsigned long)order.count]
                                     : [NSString stringWithFormat:@"the song alone (no temporary list: %@)", why];
            [self tryRoute:MXRouteCommand song:order.firstObject list:listId index:0 queue:queue token:token done:done];
        });
    });
}

+ (NSString *)nameOf:(MXRoute)route {
    return route == MXRouteCommand ? @"the play command" : route == MXRouteLink ? @"the song's link" : @"the play command, song alone";
}

// One way to start the song, then a wait for the player to be on it; the next way if not.
+ (void)tryRoute:(MXRoute)route song:(NSString *)song list:(NSString *)list index:(NSUInteger)index
           queue:(NSString *)queue token:(NSUInteger)token done:(void (^)(BOOL started))done {
    if (token != sPlayToken) return;
    if (route == MXRouteNone) {
        sWanted = nil;
        MXProbeNote([NSString stringWithFormat:@"Studio play: didn't start (tried the command, the link%@; queue was %@)",
                     list.length ? @" and the song alone" : @"", queue]);
        [MXToast show:sOffline ? @"You're offline. Music needs a connection." : @"Couldn't start playing. Try again in a moment." in:KeyWindow()];
        if (done) done(NO);
        return;
    }
    BOOL sent = route == MXRouteCommand ? SendCommand(song, list, index)
              : route == MXRouteLink ? OpenLink(YTMUWatchLink(song, list))
              : SendCommand(song, nil, 0);
    MXRoute next = sOffline ? MXRouteNone : route == MXRouteCommand ? MXRouteLink : route == MXRouteLink && list.length ? MXRouteSongAlone : MXRouteNone;
    if (!sent) { [self tryRoute:next song:song list:list index:index queue:queue token:token done:done]; return; }
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:kWaitPerTry];
    [self waitUntil:until check:^{
        if (token != sPlayToken) return;
        if (sStarted) {
            sWanted = nil;
            MXProbeNote([NSString stringWithFormat:@"Studio play: started by %@; queue: %@",
                         [self nameOf:route], route == MXRouteSongAlone ? @"the song alone" : queue]);
            if (done) done(YES);
            return;
        }
        [self tryRoute:next song:song list:list index:index queue:queue token:token done:done];
    }];
}

+ (void)waitUntil:(NSDate *)until check:(void (^)(void))check {
    if (sStarted || [until timeIntervalSinceNow] <= 0) { check(); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitUntil:until check:check];
    });
}

@end
