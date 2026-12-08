#import <UIKit/UIKit.h>
#import "YTMULibrary.h"
#import "YTMUSongFeatures.h"

NSString *const YTMULibraryProgressNotification = @"YTMULibraryProgressNotification";

static const NSUInteger kMaxLibraryTracks = 2500;
static const NSTimeInterval kLibraryMaxAge = 30 * 60;

@interface YTMULibrary ()
@property (atomic, strong) NSArray<YTMUTrack *> *cached;
@property (atomic, strong) NSDate *loadedAt;
@property (atomic) BOOL analyzing, stopRequested;
@property (atomic) NSUInteger analyzed, total;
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

- (NSArray<YTMUTrack *> *)load:(NSError **)error {
    @synchronized (self.loadLock) { // one fetch at a time; others wait and get its result
        if (self.cached && -[self.loadedAt timeIntervalSinceNow] < kLibraryMaxAge) return self.cached;
        NSArray *fresh = [YTMUInnerTube fetchLibrary:YTMULibrarySourceLiked | YTMULibrarySourceHistory
                                           maxTracks:kMaxLibraryTracks error:error];
        if (fresh) { self.cached = fresh; self.loadedAt = [NSDate date]; }
        return fresh ?: self.cached; // a failed refresh keeps the old copy
    }
}

- (void)postProgress {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMULibraryProgressNotification object:self];
    });
}

- (void)analyzeInBackground {
    @synchronized (self) {
        if (self.analyzing) return;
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
            [store enrich:tracks gender:NO progress:^(NSUInteger done, NSUInteger todo) {
                // done of the todo songs that still needed a lookup
                self.analyzed = self.total - todo + done;
                if (done % 10 == 0 || done == todo) [self postProgress];
            } shouldStop:^BOOL { return self.stopRequested; }];
        }
        self.analyzing = NO;
        [self postProgress];
    });
}

@end
