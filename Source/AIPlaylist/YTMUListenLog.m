#import "YTMUListenLog.h"
#import <UIKit/UIKit.h>
#import "../Musicx/MXPrefs.h"

// Tunables.
static const double kSkipSeconds = 30;            // shorter than this and moved on = skip
static const double kFullFraction = 0.7;          // this much of the song = full listen
static const double kEndSlack = 8;                // within this many seconds of the end = finished
static const NSTimeInterval kAwayAfter = 30 * 60; // no interaction this long + autoplay chain = away
static const NSTimeInterval kNightAwayAfter = 20 * 60;
static const NSUInteger kAutoChain = 3;           // songs that ended on their own in a row
static const NSUInteger kMaxPlays = 4000;

@implementation YTMUListenStats
- (NSUInteger)attended { return self.full + self.partial; }
@end

@interface YTMUListenLog ()
// The song playing now.
@property (nonatomic, copy) NSString *curId;
@property (nonatomic) double curDuration, curLastPos, curListened;
@property (nonatomic) NSUInteger curSeeks;
@property (nonatomic) NSTimeInterval curStartedAt, curLastTick;
@property (nonatomic) BOOL curStartedByUser;   // previous song was cut short, so this one was chosen/skipped to
// Presence.
@property (nonatomic) NSTimeInterval lastInteraction;
@property (nonatomic) NSUInteger autoChain;     // songs that ended on their own since the last interaction
@property (nonatomic) BOOL deviceLocked;
// Song details from the player: videoId -> @[title, artist].
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *details;
@property (nonatomic, copy) NSString *detailsTriedId;
@property (nonatomic) NSUInteger detailsTries;
// Storage.
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *plays;
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUListenStats *> *stats;
@property (nonatomic) NSUInteger unsaved;
@end

@implementation YTMUListenLog

static int sEnabled = -1; // -1 = not read yet

+ (BOOL)isEnabled {
    // Asked on every player tick, so read the setting once.
    if (sEnabled < 0) sEnabled = MXPrefBool(MXListenLogOffKey) ? 0 : 1;
    return sEnabled == 1;
}

+ (void)setEnabled:(BOOL)enabled {
    MXSetPrefBool(MXListenLogOffKey, !enabled);
    sEnabled = enabled ? 1 : 0;
}

+ (instancetype)shared {
    static YTMUListenLog *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [YTMUListenLog new]; [s load]; [s observe]; });
    return s;
}

- (NSString *)path {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"YTMUAIPlaylist"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"listens.json"];
}

- (void)load {
    NSData *data = [NSData dataWithContentsOfFile:[self path]];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    // Older builds saved just the list of plays.
    id plays = [json isKindOfClass:[NSDictionary class]] ? json[@"plays"] : json;
    id details = [json isKindOfClass:[NSDictionary class]] ? json[@"details"] : nil;
    self.plays = [plays isKindOfClass:[NSMutableArray class]] ? plays : [NSMutableArray array];
    self.details = [details isKindOfClass:[NSMutableDictionary class]] ? details : [NSMutableDictionary dictionary];
    self.lastInteraction = [[NSDate date] timeIntervalSince1970];
    [self rebuildStats];
}

- (void)save {
    NSDictionary *root;
    @synchronized (self) {
        // Keep details only for songs still in the log.
        if (self.details.count > kMaxPlays) {
            NSMutableSet *keep = [NSMutableSet set];
            for (NSDictionary *p in self.plays) if ([p[@"v"] isKindOfClass:[NSString class]]) [keep addObject:p[@"v"]];
            for (NSString *vid in self.details.allKeys) if (![keep containsObject:vid]) [self.details removeObjectForKey:vid];
        }
        root = @{@"plays": [[NSArray alloc] initWithArray:self.plays copyItems:YES], @"details": [self.details copy]};
        self.unsaved = 0;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
    [data writeToFile:[self path] options:NSDataWritingAtomic error:nil];
}

- (void)observe {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationProtectedDataWillBecomeUnavailable object:nil queue:nil usingBlock:^(NSNotification *n) { self.deviceLocked = YES; }];
    [nc addObserverForName:UIApplicationProtectedDataDidBecomeAvailable object:nil queue:nil usingBlock:^(NSNotification *n) { self.deviceLocked = NO; [self userInteracted]; }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { [self save]; }];
}

static NSString *Kind(NSDictionary *p) { return [p[@"k"] isKindOfClass:[NSString class]] ? p[@"k"] : @""; }

- (void)rebuildStats {
    NSMutableDictionary *stats = [NSMutableDictionary dictionary];
    for (NSDictionary *p in self.plays) {
        NSString *vid = p[@"v"];
        if (![vid isKindOfClass:[NSString class]]) continue;
        YTMUListenStats *s = stats[vid] ?: (stats[vid] = [YTMUListenStats new]);
        NSString *k = Kind(p);
        if ([k isEqualToString:@"full"]) { s.full++; s.lastFull = MAX(s.lastFull, [p[@"t"] doubleValue]); }
        else if ([k isEqualToString:@"partial"]) s.partial++;
        else if ([k isEqualToString:@"skip"]) s.skips++;
        else if ([k isEqualToString:@"sampled"]) s.sampled++;
        else if ([k isEqualToString:@"unattended"]) s.unattended++;
    }
    self.stats = stats;
}

#pragma mark - Presence

- (void)userInteracted {
    @synchronized (self) {
        self.lastInteraction = [[NSDate date] timeIntervalSince1970];
        self.autoChain = 0;
    }
}

- (void)appWillResignActive {
    [self save];
}

- (BOOL)isNight {
    NSInteger h = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    return h >= 23 || h < 7;
}

// Is anyone listening? Long autoplay chains with no sign of a person mean no.
- (BOOL)awayNow {
    NSTimeInterval idle = [[NSDate date] timeIntervalSince1970] - self.lastInteraction;
    if (self.autoChain >= kAutoChain && idle > kAwayAfter) return YES;
    if (self.deviceLocked && [self isNight] && self.autoChain >= kAutoChain - 1 && idle > kNightAwayAfter) return YES;
    return NO;
}

#pragma mark - Player

- (void)playerAt:(double)position duration:(double)duration videoId:(NSString *)videoId {
    if (![YTMUListenLog isEnabled] || videoId.length != 11 || !isfinite(position)) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized (self) {
        if (![videoId isEqualToString:self.curId]) {
            BOOL previousCutShort = self.curId && !(self.curDuration > 0 && self.curLastPos >= self.curDuration - kEndSlack);
            [self finishCurrentAt:now];
            self.curId = videoId;
            self.curDuration = duration;
            self.curLastPos = position;
            self.curListened = 0;
            self.curSeeks = 0;
            self.curStartedAt = now;
            self.curLastTick = now;
            self.curStartedByUser = previousCutShort;
            return;
        }
        if (duration > 0) self.curDuration = duration;

        double delta = position - self.curLastPos;
        NSTimeInterval wall = now - self.curLastTick;
        if (delta > 0 && delta <= MAX(2.5, wall * 2.2 + 0.5)) {
            self.curListened += delta;                    // normal playback
        } else if (fabs(delta) > 3) {
            self.curSeeks++;                              // scrubbing = a person is there
            self.lastInteraction = now; self.autoChain = 0;
        }
        // A long gap in ticks while the position barely moved = paused and resumed by someone.
        if (wall > 5 && fabs(delta) < 1) { self.lastInteraction = now; self.autoChain = 0; }
        self.curLastPos = position;
        self.curLastTick = now;
    }
}

- (void)finishCurrentAt:(NSTimeInterval)now {
    if (!self.curId) return;
    double duration = self.curDuration, listened = self.curListened;
    BOOL finished = duration > 0 && self.curLastPos >= duration - kEndSlack;

    if (finished) self.autoChain++;
    else { self.lastInteraction = now; self.autoChain = 0; } // cut short: someone skipped or picked a song

    NSString *kind;
    if (finished && [self awayNow]) kind = @"unattended";
    else if (!finished && listened < kSkipSeconds) kind = @"skip";
    else if (self.curSeeks >= 2 && (duration <= 0 || listened < duration * 0.6)) kind = @"sampled";
    else if (finished || (duration > 0 && listened >= duration * kFullFraction)) kind = @"full";
    else kind = @"partial";

    NSMutableDictionary *play = [@{@"v": self.curId, @"t": @(self.curStartedAt), @"k": kind,
                                   @"l": @((int)listened), @"d": @((int)duration), @"u": @(self.curStartedByUser)} mutableCopy];
    [self.plays addObject:play];

    // Falling asleep isn't noticed until a few songs in: mark the earlier
    // songs of this hands-off stretch as unattended too.
    if ([kind isEqualToString:@"unattended"]) {
        NSTimeInterval awaySince = self.lastInteraction + 10 * 60;
        for (NSMutableDictionary *p in self.plays.reverseObjectEnumerator) {
            if ([p[@"t"] doubleValue] < awaySince) break;
            if ([Kind(p) isEqualToString:@"full"] && ![p[@"u"] boolValue]) p[@"k"] = @"unattended";
        }
    }
    if (self.plays.count > kMaxPlays) [self.plays removeObjectsInRange:NSMakeRange(0, self.plays.count - kMaxPlays)];
    [self rebuildStats];
    self.curId = nil;
    if (++self.unsaved >= 5) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self save]; });
}

#pragma mark - Song details

// "Artist - Topic" and "ArtistVEVO" are channel names; the artist is the part before.
static NSString *CleanAuthor(NSString *author) {
    NSString *a = [author stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if ([a hasSuffix:@" - Topic"]) a = [a substringToIndex:a.length - 8];
    if (a.length > 4 && [a hasSuffix:@"VEVO"]) a = [a substringToIndex:a.length - 4];
    return a;
}

- (BOOL)needsDetailsFor:(NSString *)videoId {
    if (![YTMUListenLog isEnabled] || videoId.length != 11) return NO;
    @synchronized (self) {
        if (self.details[videoId]) return NO;
        // The player may still describe the previous song for a moment: try a few times per song.
        if (![videoId isEqualToString:self.detailsTriedId]) { self.detailsTriedId = videoId; self.detailsTries = 0; }
        return ++self.detailsTries <= 20;
    }
}

- (void)noteTitle:(NSString *)title author:(NSString *)author forVideoId:(NSString *)videoId {
    NSString *t = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (videoId.length != 11 || !t.length) return;
    @synchronized (self) { self.details[videoId] = @[t, CleanAuthor(author)]; }
}

#pragma mark - Reading

- (YTMUListenStats *)statsFor:(NSString *)videoId {
    @synchronized (self) { return videoId ? self.stats[videoId] : nil; }
}

- (NSArray<YTMUTrack *> *)listenedTracks {
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
    @synchronized (self) {
        for (NSString *vid in self.stats) {
            YTMUListenStats *s = self.stats[vid];
            NSArray *d = self.details[vid];
            if (!s.attended || d.count < 2) continue;
            YTMUTrack *t = [YTMUTrack new];
            t.videoId = vid; t.title = d[0]; t.artist = d[1];
            t.source = @"history"; t.playCount = s.attended;
            [out addObject:t];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) {
        return a.playCount > b.playCount ? NSOrderedAscending : a.playCount < b.playCount ? NSOrderedDescending : NSOrderedSame;
    }];
    return out;
}

- (NSArray<NSArray *> *)topArtists:(NSUInteger)limit {
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    @synchronized (self) {
        for (NSString *vid in self.stats) {
            NSUInteger n = self.stats[vid].attended;
            NSString *artist = self.details[vid].count >= 2 ? self.details[vid][1] : nil;
            if (!n || !artist.length) continue;
            NSString *key = artist.lowercaseString;
            counts[key] = @([counts[key] unsignedIntegerValue] + n);
            if (!names[key]) names[key] = artist;
        }
    }
    NSArray *keys = [counts keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *k in keys) {
        if (out.count >= limit) break;
        [out addObject:@[names[k], counts[k]]];
    }
    return out;
}

- (BOOL)hasData {
    @synchronized (self) { return self.plays.count >= 10; }
}

- (NSDictionary<NSString *, NSNumber *> *)totals {
    NSMutableDictionary *t = [@{@"full": @0, @"partial": @0, @"skip": @0, @"sampled": @0, @"unattended": @0} mutableCopy];
    @synchronized (self) {
        for (NSDictionary *p in self.plays) { NSString *k = Kind(p); if (t[k]) t[k] = @([t[k] integerValue] + 1); }
    }
    return t;
}

- (void)reset {
    @synchronized (self) { [self.plays removeAllObjects]; [self.details removeAllObjects]; [self rebuildStats]; }
    [self save];
}

@end
