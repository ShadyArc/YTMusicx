#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "Headers/YTPlayerViewController.h"
#import "Musicx/MXProbe.h"
#import "Musicx/MXSmoothChanges.h"
#import "AIPlaylist/YTMUListenLog.h"
#import "AIPlaylist/YTMUSongFeatures.h"

// Temporary test build. While songs play, writes down how YouTube Music gets
// their audio: whether its player has plain audio links, and which audio
// player it uses. Also how long the music model takes per song, and whether
// the library analysis carries on off screen. Says which songs played (title and artist), so its
// lines can be matched to them, unless "Learn from how I listen" is off. Holds no account
// details, song ids or full links: only kinds, counts and the last part of a host name
// (e.g. googlevideo.com).

static const NSUInteger kMaxSongs = 20;
static const unsigned long long kMaxBytes = 300 * 1024;

NSString *MXProbeLogPath(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"Musicx test log.txt"];
}

static dispatch_queue_t ProbeQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("musicx.probe", DISPATCH_QUEUE_SERIAL); });
    return q;
}

// The newest lines of a log, at most `most` bytes, from the start of a line.
static NSData *NewestLines(NSData *log, NSUInteger most) {
    if (log.length <= most) return log;
    NSUInteger from = log.length - most;
    NSRange end = [log rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(from - 1, most + 1)];
    return end.location == NSNotFound ? [NSData data] : [log subdataWithRange:NSMakeRange(end.location + 1, log.length - end.location - 1)];
}

static void ProbeLog(NSString *line) {
    if (!line.length) return;
    NSString *stamp = [NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle];
    NSData *data = [[NSString stringWithFormat:@"%@  %@\n", stamp, line] dataUsingEncoding:NSUTF8StringEncoding];
    dispatch_async(ProbeQueue(), ^{
        NSString *path = MXProbeLogPath();
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
        if ([[fm attributesOfItemAtPath:path error:nil] fileSize] > kMaxBytes)
            [NewestLines([NSData dataWithContentsOfFile:path], kMaxBytes / 2) writeToFile:path atomically:YES];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!h) return;
        @try { [h seekToEndOfFile]; [h writeData:data]; } @catch (__unused NSException *e) {}
        [h closeFile];
    });
}

void MXProbeNote(NSString *line) { ProbeLog(line); }

// The app's own classes about accounts, and what they can be asked: names only.
void MXProbeAccountClasses(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *app = [NSBundle mainBundle].bundlePath;
            unsigned int images = 0;
            const char **paths = objc_copyImageNames(&images);
            NSMutableArray<NSString *> *found = [NSMutableArray array];
            for (unsigned int i = 0; i < images; i++) {
                if (![@(paths[i]) containsString:app.lastPathComponent]) continue;
                unsigned int n = 0;
                const char **names = objc_copyClassNamesForImage(paths[i], &n);
                for (unsigned int k = 0; k < n; k++) {
                    const char *c = names[k];
                    if (strncmp(c, "YT", 2) && strncmp(c, "GOO", 3) && strncmp(c, "SSO", 3) && strncmp(c, "GIP", 3)) continue;
                    if (strstr(c, "Identity") || strstr(c, "AccountManager") || strstr(c, "AccountController") || strstr(c, "AccountScoped") ||
                        strstr(c, "AccountSwitch") || strstr(c, "SignInController") || strstr(c, "AuthenticationController")) [found addObject:@(c)];
                }
                free(names);
            }
            free(paths);
            [found sortUsingSelector:@selector(compare:)];
            ProbeLog([NSString stringWithFormat:@"The app's classes about accounts (%lu): %@", (unsigned long)found.count,
                      [[found subarrayWithRange:NSMakeRange(0, MIN(found.count, 150u))] componentsJoinedByString:@", "]]);
            NSUInteger told = 0;
            for (NSString *name in found) {
                if (!([name hasSuffix:@"Controller"] || [name hasSuffix:@"Manager"] || [name hasSuffix:@"Factory"] || [name hasSuffix:@"Provider"] || [name hasSuffix:@"Store"] ||
                      [name hasSuffix:@"Identity"]) || [name hasSuffix:@"ViewController"] || told++ >= 16) continue;
                unsigned int n = 0;
                Method *methods = class_copyMethodList(NSClassFromString(name), &n);
                NSMutableArray<NSString *> *can = [NSMutableArray array];
                for (unsigned int k = 0; k < n && can.count < 40; k++) [can addObject:NSStringFromSelector(method_getName(methods[k]))];
                free(methods);
                ProbeLog([NSString stringWithFormat:@"   %@: %@", name, [can componentsJoinedByString:@", "]]);
            }
        });
    });
}

// The app's own announcements about accounts: their names, as they happen.
static void ProbeAccountNews(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *n) {
        static NSMutableSet<NSString *> *others; // names that aren't about accounts: looked at once
        static NSUInteger told;
        static NSObject *lock;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ others = [NSMutableSet set]; lock = [NSObject new]; });
        NSString *name = n.name;
        if (!name) return;
        @synchronized (lock) {
            if (told >= 40 || [others containsObject:name]) return;
            BOOL about = [name containsString:@"Identity"] || [name containsString:@"Account"] || [name containsString:@"SignIn"] || [name containsString:@"SignedIn"] || [name containsString:@"SignOut"];
            if (!about || [name hasPrefix:@"YTMUAccount"]) { if (others.count < 2000) [others addObject:name]; return; }
            told++;
        }
        // Never an account's number or address, should the app put one in a name.
        NSRegularExpression *who = [NSRegularExpression regularExpressionWithPattern:@"\\S*@\\S*|[0-9A-Fa-f]*[0-9]{4,}[0-9A-Fa-f]*" options:0 error:nil];
        name = [who stringByReplacingMatchesInString:name options:0 range:NSMakeRange(0, name.length) withTemplate:@"…"];
        ProbeLog([NSString stringWithFormat:@"The app says: %@", name]);
    }];
}

// How long each song took to listen to: the first 80 songs.
static void ProbeTiming(NSString *line) {
    static NSInteger n = 0;
    BOOL write;
    @synchronized ([YTMUFeatureStore class]) { write = ++n <= 80; }
    if (write) ProbeLog(line);
}

// True the first time a key is seen.
static BOOL ProbeFirst(NSString *key) {
    static NSMutableSet *seen;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ seen = [NSMutableSet set]; });
    @synchronized (seen) {
        if ([seen containsObject:key]) return NO;
        [seen addObject:key];
        return YES;
    }
}

// Last two labels of a host: "rr3---sn-abc.googlevideo.com" -> "googlevideo.com".
static NSString *HostTail(NSString *host) {
    NSArray *parts = [host componentsSeparatedByString:@"."];
    if (parts.count <= 2) return host ?: @"-";
    return [[parts subarrayWithRange:NSMakeRange(parts.count - 2, 2)] componentsJoinedByString:@"."];
}

static NSString *URLKind(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || !s.length) return @"none";
    NSURL *u = [NSURL URLWithString:s];
    if (!u) return [NSString stringWithFormat:@"unreadable(%lu chars)", (unsigned long)s.length];
    NSString *query = u.query ?: @"";
    NSMutableArray *flags = [NSMutableArray array];
    for (NSString *k in @[@"sabr", @"n=", @"sig=", @"lsig=", @"ump", @"mime="]) // which parts the link carries, not their values
        if ([query rangeOfString:k].location != NSNotFound) [flags addObject:[k stringByReplacingOccurrencesOfString:@"=" withString:@""]];
    return [NSString stringWithFormat:@"%@://%@ [%@]", u.scheme ?: @"?", HostTail(u.host), [flags componentsJoinedByString:@","]];
}

static NSArray<NSString *> *PropertyNames(Class cls) {
    NSMutableArray *names = [NSMutableArray array];
    for (Class c = cls; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        NSString *cn = NSStringFromClass(c);
        if ([cn isEqualToString:@"GPBMessage"]) break;
        unsigned int n = 0;
        objc_property_t *props = class_copyPropertyList(c, &n);
        for (unsigned int i = 0; i < n; i++) [names addObject:@(property_getName(props[i]))];
        free(props);
    }
    return names;
}

static id Value(id obj, NSString *name) {
    if (!obj || ![obj respondsToSelector:NSSelectorFromString(name)]) return nil;
    @try { return [obj valueForKey:name]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *Describe(id v) {
    if (!v) return @"-";
    if ([v isKindOfClass:[NSString class]]) return [v length] ? [NSString stringWithFormat:@"yes(%lu chars)", (unsigned long)[v length]] : @"empty";
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v respondsToSelector:@selector(count)]) return [NSString stringWithFormat:@"%lu items", (unsigned long)[v count]];
    return NSStringFromClass([v class]);
}

static void ProbeFormat(id f, NSUInteger i) {
    NSString *mime = Value(f, @"mimeType");
    NSString *url = Value(f, @"URL") ?: Value(f, @"url");
    NSMutableString *line = [NSMutableString stringWithFormat:@"   format %lu: itag=%@ mime=%@ link=%@",
                             (unsigned long)i, Describe(Value(f, @"itag")), [mime isKindOfClass:[NSString class]] ? mime : @"-", URLKind(url)];
    for (NSString *k in @[@"signatureCipher", @"cipher", @"bitrate", @"contentLength", @"approxDurationMs", @"audioQuality", @"drmFamiliesArray"]) {
        id v = Value(f, k);
        if (v) [line appendFormat:@" %@=%@", k, [k isEqualToString:@"bitrate"] || [k isEqualToString:@"contentLength"] || [k isEqualToString:@"approxDurationMs"] ? Describe(v) : ([v isKindOfClass:[NSString class]] && [v length] < 40 ? v : Describe(v))];
    }
    ProbeLog(line);
}

// What the lock screen shows, whichever way YouTube Music sets it.
static NSDictionary *sLockScreen;
static NSDictionary *LockScreen(void) {
    @synchronized ([MPNowPlayingInfoCenter class]) { if (sLockScreen) return sLockScreen; }
    return [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
}

// Which song plays now, a line each time it changes. Its name comes from the songs Musicx
// knows, by id, or else from the lock screen (the player itself doesn't say, see "response=-").
static void ProbeName(YTPlayerViewController *player) {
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
    NSString *videoId = [player currentVideoID];
    if (!videoId.length || ![YTMUListenLog isEnabled]) return;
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
    NSString *from = nil;
    if (song.title.length) {
        MXProbeKeepName(videoId, song.title, song.artist);
        from = @"your library";
    } else if (known && MXProbeShowsSong(title, duration, before, length, waited)) {
        MXProbeKeepName(videoId, title, artist);
        from = @"the lock screen";
    }
    NSString *name = from ? MXProbeNameOf(videoId) : nil;
    if (!name && waited < 15) return; // it may still come
    named = YES;
    NSString *seconds = length > 0 ? [NSString stringWithFormat:@"%.1f s long", length] : @"length unknown";
    if (name) ProbeLog([NSString stringWithFormat:@"Now playing: %@ (%@; name from %@)", name, seconds, from]);
    else ProbeLog([NSString stringWithFormat:@"Now playing: a song whose name wasn't found (%@; not in your library; lock screen: %@, %@)", seconds,
                   title.length ? @"a title" : (shown ? @"no title" : @"nothing"), duration > 0 ? [NSString stringWithFormat:@"%.1f s long", duration] : @"no length"]);
}

static void ProbeSong(YTPlayerViewController *player) {
    static NSUInteger songs = 0;
    if ([UIApplication sharedApplication].applicationState == UIApplicationStateBackground && ProbeFirst(@"offscreen-tick"))
        ProbeLog(@"The player reports its time with the app off screen (needed to carry on analyzing there)");
    NSString *videoId = [player currentVideoID];
    if (!videoId.length || songs >= kMaxSongs) return;
    id response = nil, data = nil, streaming = nil;
    @try {
        response = [player respondsToSelector:@selector(playerResponse)] ? player.playerResponse : nil;
        data = Value(response, @"playerData");
        streaming = Value(data, @"streamingData");
    } @catch (__unused NSException *e) {}
    NSString *shownId = Value(Value(data, @"videoDetails"), @"videoId");
    if ([shownId isKindOfClass:[NSString class]] && ![shownId isEqualToString:videoId]) return; // still the previous song's
    if (!ProbeFirst([@"song:" stringByAppendingString:videoId])) return;
    songs++;
    ProbeLog([NSString stringWithFormat:@"Song %lu: response=%@ data=%@ streamingData=%@",
              (unsigned long)songs, response ? NSStringFromClass([response class]) : @"-",
              data ? NSStringFromClass([data class]) : @"-", streaming ? NSStringFromClass([streaming class]) : @"-"]);
    if (!streaming) return;
    if (ProbeFirst(@"fields:streaming"))
        ProbeLog([@"  streamingData fields: " stringByAppendingString:[PropertyNames([streaming class]) componentsJoinedByString:@", "]]);
    for (NSString *k in @[@"hlsManifestURL", @"dashManifestURL", @"serverAbrStreamingURL", @"serverAbrStreamingUrl", @"expiresInSeconds"]) {
        id v = Value(streaming, k);
        if (v) ProbeLog([NSString stringWithFormat:@"  %@ = %@", k, [v isKindOfClass:[NSString class]] ? URLKind(v) : Describe(v)]);
    }
    NSArray *adaptive = Value(streaming, @"adaptiveFormatsArray");
    NSArray *muxed = Value(streaming, @"formatsArray");
    ProbeLog([NSString stringWithFormat:@"  adaptive formats: %@, muxed formats: %@", Describe(adaptive), Describe(muxed)]);
    if ([adaptive isKindOfClass:[NSArray class]]) {
        if (adaptive.count && ProbeFirst(@"fields:format"))
            ProbeLog([@"  format fields: " stringByAppendingString:[PropertyNames([adaptive.firstObject class]) componentsJoinedByString:@", "]]);
        NSUInteger i = 0;
        for (id f in adaptive) {
            NSString *mime = Value(f, @"mimeType");
            if (songs <= 3 || ([mime isKindOfClass:[NSString class]] && [mime hasPrefix:@"audio"])) ProbeFormat(f, i); // all formats for the first songs, then audio only
            i++;
        }
    }
}

%hook YTPlayerViewController
- (void)singleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    @try { ProbeName(self); ProbeSong(self); } @catch (__unused NSException *e) {}
}
- (void)potentiallyMutatedSingleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    @try { ProbeName(self); ProbeSong(self); } @catch (__unused NSException *e) {}
}
%end

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    %orig;
    @synchronized ([MPNowPlayingInfoCenter class]) { sLockScreen = [info copy]; }
}
%end

// Which audio players are in use.

static void ProbePlayer(AVPlayer *p, NSString *how) {
    AVAsset *asset = p.currentItem.asset;
    NSString *link = [asset isKindOfClass:[AVURLAsset class]] ? URLKind(((AVURLAsset *)asset).URL.absoluteString) : @"-";
    NSString *key = [NSString stringWithFormat:@"player:%@:%@:%@", NSStringFromClass([p class]), NSStringFromClass([asset class]), link];
    if (ProbeFirst(key)) ProbeLog([NSString stringWithFormat:@"%@ %@: item asset=%@ link=%@", NSStringFromClass([p class]), how, asset ? NSStringFromClass([asset class]) : @"none", link]);
}

%hook AVPlayer
- (void)play { %orig; ProbePlayer(self, @"play"); }
- (void)setRate:(float)rate { %orig; if (rate > 0) ProbePlayer(self, @"setRate"); }
%end

%hook AVURLAsset
- (instancetype)initWithURL:(NSURL *)URL options:(NSDictionary *)options {
    id me = %orig;
    NSString *kind = URLKind(URL.absoluteString);
    if (ProbeFirst([@"asset:" stringByAppendingString:kind]))
        ProbeLog([NSString stringWithFormat:@"AVURLAsset made: %@ (file type .%@)", kind, URL.pathExtension.length ? URL.pathExtension : @"-"]);
    return me;
}
%end

static NSString *FourCC(FourCharCode c) {
    char s[5] = { (char)(c >> 24), (char)(c >> 16), (char)(c >> 8), (char)c, 0 };
    return [NSString stringWithFormat:@"'%s'", s];
}

%hook AVSampleBufferAudioRenderer
- (void)enqueueSampleBuffer:(CMSampleBufferRef)buffer {
    %orig;
    if ([MXSmoothChanges isOurs:self]) return;
    CMFormatDescriptionRef desc = buffer ? CMSampleBufferGetFormatDescription(buffer) : NULL;
    NSString *codec = desc ? FourCC(CMFormatDescriptionGetMediaSubType(desc)) : @"?";
    if (ProbeFirst([@"renderer:" stringByAppendingString:codec])) {
        const AudioStreamBasicDescription *asbd = desc ? CMAudioFormatDescriptionGetStreamBasicDescription(desc) : NULL;
        ProbeLog([NSString stringWithFormat:@"AVSampleBufferAudioRenderer gets audio: codec %@, %.0f Hz, %u channels",
                  codec, asbd ? asbd->mSampleRate : 0, asbd ? (unsigned)asbd->mChannelsPerFrame : 0]);
    }
}
%end

%hook AVAudioEngine
- (BOOL)startAndReturnError:(NSError **)error {
    BOOL ok = %orig;
    if (ProbeFirst(@"engine")) ProbeLog([NSString stringWithFormat:@"AVAudioEngine started (%@)", ok ? @"ok" : @"failed"]);
    return ok;
}
%end

// Each new build starts a new log.
static void ProbeStartOver(void) {
    static NSString *const key = @"MusicxTestLogBuild";
    NSString *build = @__DATE__ " " __TIME__;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([build isEqualToString:[defaults stringForKey:key]]) return;
    [defaults setObject:build forKey:key];
    dispatch_async(ProbeQueue(), ^{ [[NSFileManager defaultManager] removeItemAtPath:MXProbeLogPath() error:nil]; });
}

%ctor {
    ProbeStartOver();
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    ProbeLog([NSString stringWithFormat:@"--- YouTube Music %@ (%@), iOS %@, Musicx built %s ---", info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"], [NSProcessInfo processInfo].operatingSystemVersionString, __DATE__ " " __TIME__]);
    [YTMUFeatureStore setTimingNote:ProbeTiming];
    %init;
    ProbeAccountNews();
}
