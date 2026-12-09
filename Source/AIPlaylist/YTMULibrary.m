#import <UIKit/UIKit.h>
#import "YTMULibrary.h"
#import "YTMUSongFeatures.h"
#import "YTMUListenLog.h"

NSString *const YTMULibraryProgressNotification = @"YTMULibraryProgressNotification";

static const NSUInteger kMaxLibraryTracks = 2500;
static const NSTimeInterval kLibraryMaxAge = 30 * 60;           // refreshed in the background after this
static const NSTimeInterval kSavedCopyMaxAge = 3 * 24 * 60 * 60; // older than this: wait for a fresh copy

@interface YTMULibrary ()
@property (atomic, strong) NSArray<YTMUTrack *> *cached; // from YouTube Music, or the saved copy
@property (atomic, strong) NSDate *loadedAt;
@property (atomic, copy) NSString *fetchText;
@property (atomic) BOOL analyzing, stopRequested, interrupted, refreshing, triedSavedCopy;
@property (atomic) NSUInteger analyzed, total, foreground;
@property (atomic) NSTimeInterval lastPost;
@property (nonatomic, strong) NSObject *loadLock;
@end

@implementation YTMULibrary

+ (instancetype)shared {
    static YTMULibrary *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [YTMULibrary new];
        s.loadLock = [NSObject new];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil
            queue:nil usingBlock:^(NSNotification *n) { s.stopRequested = YES; }];
    });
    return s;
}

- (NSArray<YTMUTrack *> *)tracks { return self.cached; }
- (BOOL)isAnalyzing { return self.analyzing; }
- (NSUInteger)analyzedCount { return self.analyzed; }
- (NSUInteger)totalCount { return self.total; }
- (NSString *)loadingText { return self.fetchText; }

- (void)postProgress {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMULibraryProgressNotification object:self];
    });
}

#pragma mark - Saved copy

- (NSString *)savePath {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"YTMUAIPlaylist"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"library.plist"];
}

- (BOOL)hasSavedCopy {
    return self.cached != nil || [[NSFileManager defaultManager] fileExistsAtPath:[self savePath]];
}

- (void)readSavedCopy {
    self.triedSavedCopy = YES;
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:[self savePath]];
    NSArray *list = root[@"tracks"];
    NSNumber *at = root[@"at"];
    if (![list isKindOfClass:[NSArray class]] || ![at isKindOfClass:[NSNumber class]]) return;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray arrayWithCapacity:list.count];
    for (NSDictionary *d in list)
        if ([d isKindOfClass:[NSDictionary class]] && [d[@"videoId"] isKindOfClass:[NSString class]] && [d[@"videoId"] length])
            [tracks addObject:[YTMUTrack trackWithDictionary:d]];
    if (!tracks.count) return;
    self.cached = tracks;
    self.loadedAt = [NSDate dateWithTimeIntervalSince1970:at.doubleValue];
}

- (void)writeSavedCopy:(NSArray<YTMUTrack *> *)tracks at:(NSDate *)date {
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:tracks.count];
    for (YTMUTrack *t in tracks) [list addObject:[t dictionaryValue]];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{@"at": @(date.timeIntervalSince1970), @"tracks": list}
                                                              format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    [data writeToFile:[self savePath] atomically:YES];
}

#pragma mark - Loading

static NSString *ReadingText(NSUInteger liked, NSUInteger history) {
    if (!liked && !history) return @"Reading your liked songs and history…";
    return [NSString stringWithFormat:@"Reading your music… %lu liked, %lu played", (unsigned long)liked, (unsigned long)history];
}

// quiet: a refresh nobody waits for, so it doesn't report progress.
- (NSArray<YTMUTrack *> *)fetchQuietly:(BOOL)quiet error:(NSError **)error progress:(void (^)(NSString *))progress {
    if (!quiet) {
        self.fetchText = ReadingText(0, 0);
        if (progress) progress(self.fetchText);
        [self postProgress];
    }
    NSArray *fresh = [YTMUInnerTube fetchLibrary:YTMULibrarySourceBoth maxTracks:kMaxLibraryTracks
                                        progress:^(NSUInteger liked, NSUInteger history) {
        if (quiet) return;
        NSString *text = ReadingText(liked, history);
        self.fetchText = text;
        if (progress) progress(text);
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.lastPost > 0.5) { self.lastPost = now; [self postProgress]; }
    } error:error];
    if (!quiet) { self.fetchText = nil; [self postProgress]; }
    if (fresh.count) {
        NSDate *now = [NSDate date];
        self.cached = fresh;
        self.loadedAt = now;
        [self writeSavedCopy:fresh at:now];
    }
    return fresh;
}

- (void)refreshInBackground {
    @synchronized (self) {
        if (self.refreshing) return;
        self.refreshing = YES;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [self fetchQuietly:YES error:nil progress:nil];
        self.refreshing = NO;
    });
}

// Adds songs this tweak saw them really listen to that YouTube Music's lists left out.
- (NSArray<YTMUTrack *> *)withListens:(NSArray<YTMUTrack *> *)base {
    NSArray<YTMUTrack *> *listened = [[YTMUListenLog shared] listenedTracks];
    if (!listened.count) return base;
    NSMutableSet *have = [NSMutableSet setWithCapacity:base.count];
    for (YTMUTrack *t in base) if (t.videoId) [have addObject:t.videoId];
    NSMutableArray *all = [base mutableCopy];
    for (YTMUTrack *t in listened) if (![have containsObject:t.videoId]) [all addObject:t];
    return all;
}

- (NSArray<YTMUTrack *> *)load:(NSError **)error {
    return [self load:error progress:nil];
}

- (NSArray<YTMUTrack *> *)load:(NSError **)error progress:(void (^)(NSString *))progress {
    NSArray<YTMUTrack *> *base;
    @synchronized (self.loadLock) { // one fetch at a time; others wait and get its result
        if (!self.cached && !self.triedSavedCopy) [self readSavedCopy];
        NSTimeInterval age = self.cached ? -[self.loadedAt timeIntervalSinceNow] : DBL_MAX;
        if (self.cached && age < kSavedCopyMaxAge) {
            if (age > kLibraryMaxAge) [self refreshInBackground];
            base = self.cached;
        } else {
            base = [self fetchQuietly:NO error:error progress:progress] ?: self.cached; // a failed refresh keeps the old copy
        }
    }
    return base ? [self withListens:base] : nil;
}

#pragma mark - Background analysis

- (void)analyzeInBackground {
    @synchronized (self) {
        if (self.analyzing) return;
        if (self.foreground) { self.interrupted = YES; return; } // starts after the playlist being made
        self.analyzing = YES;
        self.stopRequested = NO;
    }
    [self postProgress];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray *tracks = [self load:nil];
        if (tracks.count) {
            YTMUFeatureStore *store = [YTMUFeatureStore shared];
            self.total = tracks.count;
            self.analyzed = [store enrichedCountFor:tracks];
            [self postProgress];
            [store enrich:tracks lookups:YTMULookupAll progress:^(NSUInteger done, NSUInteger todo) {
                // done of the todo songs that still needed a lookup
                self.analyzed = self.total - todo + done;
                if (done % 10 == 0 || done == todo) [self postProgress];
            } shouldStop:^BOOL {
                if (self.foreground) { self.interrupted = YES; return YES; }
                return self.stopRequested;
            }];
        }
        BOOL again;
        @synchronized (self) {
            self.analyzing = NO;
            again = self.interrupted && !self.foreground && !self.stopRequested;
            if (again) self.interrupted = NO;
        }
        [self postProgress];
        if (again) [self analyzeInBackground];
    });
}

- (void)beginForegroundWork {
    @synchronized (self) { self.foreground++; }
}

- (void)endForegroundWork {
    BOOL resume;
    @synchronized (self) {
        if (self.foreground) self.foreground--;
        resume = !self.foreground && self.interrupted && !self.analyzing;
        if (resume) self.interrupted = NO;
    }
    if (resume) [self analyzeInBackground];
}

@end
