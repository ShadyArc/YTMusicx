#import <UIKit/UIKit.h>
#import "YTMULibrary.h"
#import "YTMUSongFeatures.h"
#import "YTMUListenLog.h"
#import "YTMUSoundModel.h"
#import "YTMUTasteMemory.h"
#import "YTMUListenGate.h"
#import "YTMULibraryInsights.h"
#import "../Musicx/MXProbe.h"

NSString *const YTMULibraryProgressNotification = @"YTMULibraryProgressNotification";

static const NSUInteger kMaxLibraryTracks = 2500;
static NSString *const kUnlikedKey = @"MXUnlikedSongs";  // video id -> when it was seen no longer liked
static NSString *const kLikeDatesKey = @"MXLikeDates";   // video id -> when the like was first seen
static const NSTimeInterval kLibraryMaxAge = 30 * 60;           // refreshed in the background after this
static const NSTimeInterval kSavedCopyMaxAge = 3 * 24 * 60 * 60; // older than this: wait for a fresh copy
static NSString *const kStartedKey = @"YTMUAIPlaylistAnalysisStarted";
static NSString *const kPausedKey = @"MXLibraryPaused"; // by them
static NSString *const kAutoAnalyzeKey = @"YTMUAIPlaylistAutoAnalyze";
static const NSUInteger kRecentCount = 5;

@interface YTMULibrary ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (atomic, strong) NSArray<YTMUTrack *> *cached; // from YouTube Music, or the saved copy
@property (nonatomic, strong) NSArray<YTMUTrack *> *idsOf; // the songs `ids` was made from
@property (nonatomic, strong) NSSet<NSString *> *ids;
@property (atomic, strong) NSDate *loadedAt;
@property (atomic, copy) NSString *fetchText;
@property (atomic) BOOL analyzing, stopRequested, interrupted, refreshing, triedSavedCopy, listening, measuring;
@property (atomic) NSUInteger analyzed, total, foreground, listened, heard, measured; // heard: listening done (heard, nothing to hear, or given up)
@property (atomic) NSTimeInterval lastPost;
@property (nonatomic, strong) NSObject *loadLock;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *labels; // their playlists
@property (nonatomic) BOOL readingLabels;
@property (atomic, copy) NSString *lastProblem;
@property (atomic) NSTimeInterval runStart;            // when this run started looking songs up
@property (atomic) NSUInteger doneThisRun, heardThisRun;
@property (atomic) NSUInteger measuredThisRun;
@property (atomic) NSTimeInterval measureStart;
@property (atomic) NSTimeInterval listenStart;           // when this run started listening
@property (nonatomic, strong) NSMutableArray<YTMUSongFeatures *> *recent; // guarded by @synchronized (self)
// Off screen the analysis carries on while music plays (YouTube Music is awake for it).
@property (atomic) BOOL stoppedOffScreen;      // stopped off screen for want of music
@property (atomic) NSTimeInterval lastMusicAt, lastResumeTry;
@property (nonatomic) UIBackgroundTaskIdentifier backgroundTask; // main thread only
@end

@implementation YTMULibrary

static BOOL sOffScreen; // the app is

+ (instancetype)shared {
    [self followTheApp];
    return [[YTMUAccount shared].place personal:self];
}

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        _loadLock = [NSObject new];
        _recent = [NSMutableArray array];
    }
    return self;
}

// Its account is the one signed in: only then does it read or analyze.
- (BOOL)isCurrent { return [YTMUAccount shared].place == self.place; }

#pragma mark - Off screen

+ (void)followTheApp {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        // Off screen: it carries on while music plays, listening to one song at a time, and
        // stops once the music does (-shouldStopNow). The extra time iOS gives an app leaving
        // the screen (about 30 s) lets the songs under way finish.
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            sOffScreen = YES;
            [YTMUListenGate shared].quiet = YES;
            YTMULibrary *s = [YTMULibrary shared];
            if (s.analyzing) {
                [s beginBackgroundTime];
                MXProbeNote([NSString stringWithFormat:@"Library: off screen while analyzing, music %@",
                             YTMUAnalysisMayGoOn(NO, [NSDate timeIntervalSinceReferenceDate] - s.lastMusicAt) ? @"playing: carries on" : @"not playing: stops"]);
            }
        }];
        // Back before the run noticed (it was still reading the library, say while
        // they fetched a key in Safari): it carries on instead of stopping later.
        [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            sOffScreen = NO;
            [YTMUListenGate shared].quiet = NO;
            YTMULibrary *s = [YTMULibrary shared];
            s.stoppedOffScreen = NO;
            s.stopRequested = NO;
            [s endBackgroundTime];
        }];
        // An analysis stopped by a switch carries on when its account is back.
        [nc addObserverForName:YTMUAccountDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            [[YTMULibrary shared] resumeIfWanted];
        }];
    });
}

- (void)notePlaying {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    self.lastMusicAt = now;
    // Stopped off screen when the music did; music again, so it carries on.
    if (!sOffScreen || !self.stoppedOffScreen || self.analyzing || now - self.lastResumeTry < 30) return;
    self.lastResumeTry = now;
    if (![self wasStarted] || ![YTMULibrary autoAnalyze]) return;
    self.stoppedOffScreen = NO;
    MXProbeNote(@"Library: music again off screen, carries on");
    [self analyzeInBackground];
    [self beginBackgroundTime];
}

// Whether the run should stop before its next song.
- (BOOL)shouldStopNow {
    if ([self isPaused]) return YES;
    if (self.foreground) { self.interrupted = YES; return YES; } // starts again after the playlist being made
    if (![self isCurrent]) { self.interrupted = YES; return YES; } // carries on when its account is back
    if (self.stopRequested) return YES;
    if (sOffScreen && !YTMUAnalysisMayGoOn(NO, [NSDate timeIntervalSinceReferenceDate] - self.lastMusicAt)) {
        self.stopRequested = YES;
        self.stoppedOffScreen = YES;
        MXProbeNote(@"Library: off screen and the music stopped, so it stops");
        return YES;
    }
    return NO;
}

- (void)beginBackgroundTime {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.backgroundTask != UIBackgroundTaskInvalid) return;
        self.backgroundTask = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"Musicx library" expirationHandler:^{
            // The extra time is up. With music playing YouTube Music stays awake anyway.
            if (!YTMUAnalysisMayGoOn(NO, [NSDate timeIntervalSinceReferenceDate] - self.lastMusicAt)) {
                self.stopRequested = YES;
                self.stoppedOffScreen = YES;
            }
            [self endBackgroundTime];
        }];
    });
}

- (void)endBackgroundTime {
    void (^end)(void) = ^{
        if (self.backgroundTask == UIBackgroundTaskInvalid) return;
        [[UIApplication sharedApplication] endBackgroundTask:self.backgroundTask];
        self.backgroundTask = UIBackgroundTaskInvalid;
    };
    if ([NSThread isMainThread]) end(); else dispatch_async(dispatch_get_main_queue(), end);
}

- (NSArray<YTMUTrack *> *)tracks { return self.cached ? [[self listens] withoutForgotten:self.cached] : nil; }
- (BOOL)isAnalyzing { return self.analyzing; }
- (NSUInteger)analyzedCount { return self.analyzed; }
- (NSUInteger)totalCount { return self.total; }
- (BOOL)isListening { return self.listening; }
- (NSUInteger)listenedCount { return self.listened; }
- (NSUInteger)heardCount { return self.heard; }
- (BOOL)isMeasuring { return self.measuring; }
- (NSUInteger)measuredCount { return self.measured; }
- (YTMULibraryStage)stage { return YTMULibraryStageFor(self.total, self.analyzed, self.heard, [YTMUFeatureStore canListen]); }
- (NSString *)loadingText { return self.fetchText; }
- (NSString *)problem { return self.lastProblem; }
- (BOOL)isComplete { return [self stage] == YTMULibraryStageDone; }
- (BOOL)wasStarted { return [[self.place settingFor:kStartedKey] boolValue]; }

+ (BOOL)autoAnalyze {
    id on = [[NSUserDefaults standardUserDefaults] objectForKey:kAutoAnalyzeKey];
    return on ? [on boolValue] : YES;
}

+ (void)setAutoAnalyze:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kAutoAnalyzeKey];
}

- (void)resumeIfWanted {
    if (![self wasStarted] || ![YTMULibrary autoAnalyze] || self.analyzing) return;
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    [self analyzeInBackground];
}

- (NSArray<YTMUSongFeatures *> *)recentlyAnalyzed {
    @synchronized (self) { return [self.recent copy]; }
}

- (NSTimeInterval)secondsLeft {
    if (!self.analyzing || !self.runStart) return -1;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSUInteger total = self.total;
    if (self.listening) {
        NSUInteger heard = self.heard;
        return self.listenStart ? YTMUSecondsLeft(self.heardThisRun, now - self.listenStart, total > heard ? total - heard : 0) : -1;
    }
    if (self.measuring) {
        NSUInteger measured = self.measured;
        return YTMUSecondsLeft(self.measuredThisRun, now - self.measureStart, total > measured ? total - measured : 0);
    }
    NSUInteger done = self.analyzed;
    return YTMUSecondsLeft(self.doneThisRun, now - self.runStart, total > done ? total - done : 0);
}

// The library's songs, from YouTube Music or the copy on the phone; nil when neither is there.
- (NSArray<YTMUTrack *> *)knownTracks {
    if (!self.cached && !self.triedSavedCopy) {
        @synchronized (self.loadLock) { if (!self.cached && !self.triedSavedCopy) [self readSavedCopy]; }
    }
    return self.cached ? [self withListens:self.cached] : nil;
}

+ (BOOL)allLikesIn:(NSArray<YTMUTrack *> *)tracks {
    NSUInteger liked = 0;
    for (YTMUTrack *t in tracks) liked += [t.source isEqualToString:@"liked"];
    return liked && liked < kMaxLibraryTracks;
}

- (BOOL)knows:(NSString *)videoId {
    NSArray<YTMUTrack *> *read = self.cached;
    if (!read || !videoId) return NO;
    @synchronized (self) {
        if (self.idsOf != read) {
            self.idsOf = read;
            self.ids = [NSSet setWithArray:[read valueForKey:@"videoId"]];
        }
        return [self.ids containsObject:videoId];
    }
}

- (void)refreshCounts {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<YTMUTrack *> *tracks = [self knownTracks];
        if (!tracks.count || self.analyzing) return; // a run keeps its own counts
        self.total = tracks.count;
        self.analyzed = [[YTMUFeatureStore shared] enrichedCountFor:tracks];
        self.listened = [[YTMUFeatureStore shared] listenedCountFor:tracks];
        self.heard = [[YTMUFeatureStore shared] heardOrSettledCountFor:tracks];
        [self postProgress];
    });
}

- (void)noteAnalyzed:(YTMUSongFeatures *)f {
    if (![YTMULibraryInsights isAnalyzed:f]) return;
    @synchronized (self) {
        [self.recent removeObject:f];
        [self.recent insertObject:f atIndex:0];
        while (self.recent.count > kRecentCount) [self.recent removeLastObject];
    }
}

- (void)postProgress {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMULibraryProgressNotification object:self];
    });
}

#pragma mark - Saved copy

- (NSString *)savePath { return [self.place pathFor:@"library.plist"]; }
- (NSString *)playlistsPath { return [self.place pathFor:@"playlists.plist"]; }

// Taken before and after reading what's this account's (see YTMUAccount): nil when it isn't
// known that this library's account is the one YouTube Music answers for.
- (NSString *)pass {
    NSString *pass = [YTMUInnerTube accountPass];
    return [self isCurrent] ? pass : nil;
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)playlistLabels {
    @synchronized (self) {
        if (!self.labels) {
            NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:[self playlistsPath]];
            self.labels = [saved isKindOfClass:[NSDictionary class]] ? saved : @{};
        }
        // Playlists Musicx saved before it kept their ids: known by the names in its Recent list.
        NSMutableDictionary *theirs = [self.labels mutableCopy];
        for (NSDictionary *session in [(YTMUTasteMemory *)[self.place personal:[YTMUTasteMemory class]] sessions])
            if ([session[@"name"] isKindOfClass:[NSString class]]) [theirs removeObjectForKey:session[@"name"]];
        return theirs.count ? theirs : nil;
    }
}

// Their playlists, read again after the library: a few dozen requests, so in the background.
- (void)refreshPlaylistLabels {
    @synchronized (self) { if (self.readingLabels) return; self.readingLabels = YES; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *pass = [self pass];
        NSDictionary *labels = pass ? [YTMUInnerTube fetchPlaylistLabels] : nil;
        if (labels && ![[self pass] isEqualToString:pass]) labels = nil; // another account came in meanwhile
        @synchronized (self) {
            self.readingLabels = NO;
            if (labels) self.labels = labels;
        }
        if (labels) [labels writeToFile:[self playlistsPath] atomically:YES];
    });
}

- (BOOL)hasSavedCopy {
    return self.cached != nil || (self.place.name && [[NSFileManager defaultManager] fileExistsAtPath:[self savePath]]);
}

- (void)readSavedCopy {
    self.triedSavedCopy = YES;
    if (!self.place.name) return; // signed out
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

static NSString *const kSwitchedText = @"You switched accounts while your music was being read. Try again.";

static NSString *ReadingText(NSUInteger liked, NSUInteger history) {
    if (!liked && !history) return @"Reading your liked songs and history…";
    return [NSString stringWithFormat:@"Reading your music… %lu liked, %lu played", (unsigned long)liked, (unsigned long)history];
}

static NSError *AccountError(NSString *text) {
    return [NSError errorWithDomain:@"YTMULibrary" code:1 userInfo:@{NSLocalizedDescriptionKey: text}];
}

// quiet: a refresh nobody waits for, so it doesn't report progress.
- (NSArray<YTMUTrack *> *)fetchQuietly:(BOOL)quiet error:(NSError **)error progress:(void (^)(NSString *))progress {
    if (!quiet) {
        self.fetchText = ReadingText(0, 0);
        if (progress) progress(self.fetchText);
        [self postProgress];
    }
    NSString *pass = [self pass];
    if (!pass && (self.place.name == nil || [YTMUInnerTube hasAuthorization])) {
        if (error) *error = AccountError(self.place.name == nil ? @"Sign in to YouTube Music to use your own music."
            : ![self isCurrent] ? kSwitchedText : @"Couldn't check which account is signed in. Check your connection, then try again.");
        if (!quiet) { self.fetchText = nil; [self postProgress]; }
        return nil;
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
    if (fresh.count && ![[self pass] isEqualToString:pass]) { // some of it can be another account's
        if (error) *error = AccountError(kSwitchedText);
        return nil;
    }
    if (fresh.count) {
        NSDate *now = [NSDate date];
        // When each like was first seen, and songs no longer liked.
        NSMutableDictionary *dates = [([self.place settingFor:kLikeDatesKey] ?: @{}) mutableCopy];
        NSMutableDictionary *unliked = [([self.place settingFor:kUnlikedKey] ?: @{}) mutableCopy];
        [YTMUInnerTube carryLikesInto:fresh dates:dates unliked:unliked now:now.timeIntervalSince1970 cap:kMaxLibraryTracks];
        [self.place setSetting:dates for:kLikeDatesKey];
        [self.place setSetting:unliked for:kUnlikedKey];
        [self refreshPlaylistLabels];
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

- (YTMUListenLog *)listens { return [self.place personal:[YTMUListenLog class]]; }

// Adds songs this tweak saw them really listen to that YouTube Music's lists left out, and leaves
// out what they had it forget. The songs played get their names from here.
- (NSArray<YTMUTrack *> *)withListens:(NSArray<YTMUTrack *> *)base {
    YTMUListenLog *log = [self listens];
    [log nameFrom:base];
    base = [log withoutForgotten:base];
    NSArray<YTMUTrack *> *listened = [log listenedTracks];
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
            NSArray<YTMUTrack *> *fresh = [self fetchQuietly:NO error:error progress:progress];
            base = fresh.count ? fresh : self.cached ?: fresh; // a failed refresh keeps the old copy
        }
    }
    return base ? [self withListens:base] : nil;
}

#pragma mark - Background analysis

// How often this tweak saw each song really listened to (video id -> count).
- (NSDictionary<NSString *, NSNumber *> *)listenCounts:(NSArray<YTMUTrack *> *)tracks {
    NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    YTMUListenLog *log = [self listens];
    for (YTMUTrack *t in tracks) {
        NSUInteger n = t.videoId ? [log statsFor:t.videoId].attended : 0;
        if (n) counts[t.videoId] = @(n);
    }
    return counts;
}

- (BOOL)isPaused { return [[self.place settingFor:kPausedKey] boolValue]; }

- (void)pause {
    [self.place setSetting:@YES for:kPausedKey];
    [self postProgress];
}

- (void)carryOn {
    [self.place setSetting:nil for:kPausedKey];
    // A run that saw the pause may still be on its way out: it starts again after it.
    @synchronized (self) { if (self.analyzing) self.interrupted = YES; }
    [self postProgress];
    [self analyzeInBackground];
}

- (void)analyzeInBackground {
    @synchronized (self) {
        if (self.analyzing || ![self isCurrent] || [self isPaused]) return;
        if (self.foreground) { self.interrupted = YES; return; } // starts after the playlist being made
        self.analyzing = YES;
        self.stopRequested = NO;
        self.interrupted = NO;
    }
    [self.place setSetting:@YES for:kStartedKey];
    self.runStart = 0;
    self.listenStart = 0;
    self.doneThisRun = 0;
    self.heardThisRun = 0;
    [self postProgress];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        NSArray *tracks = [self load:&error];
        self.lastProblem = YTMULibraryProblemText(tracks != nil, tracks.count, [YTMUInnerTube hasAuthorization]);
        if (tracks.count) {
            YTMUFeatureStore *store = [YTMUFeatureStore shared];
            NSArray *library = YTMUMostPlayedFirst(tracks, [self listenCounts:tracks]);
            NSMutableSet<NSString *> *inLibrary = [NSMutableSet setWithCapacity:library.count];
            for (YTMUTrack *t in library) if (t.videoId) [inLibrary addObject:t.videoId];
            // Every song they play is listened to, newest first, skipped ones too: what they
            // skip is worth knowing. The counts shown are of the library only.
            tracks = YTMUPlayedFirst(library, [[self listens] playedTracks]);
            self.total = library.count;
            self.analyzed = [store enrichedCountFor:library];
            self.listened = [store listenedCountFor:library];
            self.heard = [store heardOrSettledCountFor:library];
            self.runStart = [NSDate timeIntervalSinceReferenceDate];
            [self postProgress];
            BOOL (^stop)(void) = ^BOOL { return [self shouldStopNow]; };
            void (^posted)(NSUInteger, NSUInteger) = ^(NSUInteger done, NSUInteger todo) {
                NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
                if (now - self.lastPost > 0.5 || done == todo) { self.lastPost = now; [self postProgress]; }
            };
            // Counted as each library song is really done: a song whose lookup got no answer
            // isn't, so the count never runs ahead and then drops back.
            [store enrichUntilSettled:tracks lookups:YTMULookupAll progress:posted shouldStop:stop each:^(YTMUSongFeatures *f) {
                if ([inLibrary containsObject:f.videoId]) @synchronized (self) { self.analyzed++; self.doneThisRun++; }
                [self noteAnalyzed:f];
            }];
            // Songs whose lookups got no answer (no network, a service down) are left for a later run.
            self.analyzed = [store enrichedCountFor:library];
            [self postProgress];
            // Then listening, in the same order, once the details are in: it takes
            // longer.
            if (![self shouldStopNow] && [YTMUFeatureStore canListen]) {
                self.listening = YES;
                self.listenStart = [NSDate timeIntervalSinceReferenceDate];
                [self postProgress];
                // New songs first: heard and their speed measured, from one download.
                NSMutableArray<YTMUTrack *> *unheard = [NSMutableArray array];
                for (YTMUTrack *t in tracks) if (![store featuresFor:t.videoId].soundDone) [unheard addObject:t];
                [store enrichUntilSettled:unheard lookups:YTMULookupSound | YTMULookupSpeed progress:posted shouldStop:stop each:^(YTMUSongFeatures *f) {
                    if (![inLibrary containsObject:f.videoId]) return;
                    @synchronized (self) {
                        if (f.sound) self.listened++;
                        if (f.soundDone) { self.heard++; self.heardThisRun++; }
                    }
                }];
                self.listening = NO;
                self.listened = [store listenedCountFor:library];
                self.heard = [store heardOrSettledCountFor:library];
                // Then what songs heard by an earlier build still miss: their speed (or their key).
                self.measured = library.count - [store countNeeding:YTMULookupSpeed in:library];
                NSMutableArray<YTMUTrack *> *older = [NSMutableArray array];
                for (YTMUTrack *t in tracks) if ([store featuresFor:t.videoId].soundDone) [older addObject:t];
                if (![self shouldStopNow] && [store countNeeding:YTMULookupSound | YTMULookupSpeed in:older]) {
                    self.measuring = YES;
                    self.measuredThisRun = 0;
                    self.measureStart = [NSDate timeIntervalSinceReferenceDate];
                    [self postProgress];
                    [store enrichUntilSettled:older lookups:YTMULookupSound | YTMULookupSpeed progress:posted shouldStop:stop each:^(YTMUSongFeatures *f) {
                        if (![inLibrary containsObject:f.videoId]) return;
                        @synchronized (self) { if (self.measured < self.total) self.measured++; self.measuredThisRun++; }
                    }];
                    self.measuring = NO;
                    self.measured = library.count - [store countNeeding:YTMULookupSpeed in:library];
                }
                [[YTMUSoundModel shared] unload]; // about 30 MB, loaded again when needed
            }
        }
        BOOL again;
        @synchronized (self) {
            self.analyzing = NO;
            again = self.interrupted && !self.foreground && !self.stopRequested && [self isCurrent];
            if (again) self.interrupted = NO;
        }
        [self postProgress];
        if (again) [self analyzeInBackground];
        else [self endBackgroundTime];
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
