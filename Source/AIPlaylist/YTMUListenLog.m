#import "YTMUListenLog.h"
#import "YTMUListening.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "../Musicx/MXPrefs.h"

// Tunables.
static const double kSkipSeconds = 30;            // shorter than this and moved on = skip
static const double kFullFraction = 0.7;          // this much of the song = full listen
static const double kEndSlack = 8;                // within this many seconds of the end = finished
static const NSTimeInterval kAwayAfter = 30 * 60; // no interaction this long + autoplay chain = away
static const NSTimeInterval kNightAwayAfter = 20 * 60;
static const NSUInteger kAutoChain = 3;           // songs that ended on their own in a row
static const NSUInteger kMaxPlays = 12000;        // about half a year of a lot of music; older ones are kept as sums
static const NSUInteger kMaxLeftOut = 6000;
static const NSTimeInterval kTryingOutFor = 6 * 3600;   // a song started from the studio is being tried out this long

NSString *const YTMUListenLogDidRecordNotification = @"YTMUListenLogDidRecordNotification";

@implementation YTMUListenStats
- (NSUInteger)attended { return self.full + self.partial; }
@end

@interface YTMUListenLog ()
// The song playing now.
@property (nonatomic, copy) NSString *curId;
@property (nonatomic) double curDuration, curLastPos, curListened;
@property (nonatomic) NSUInteger curSeeks;
@property (nonatomic) BOOL curEnding;          // a smooth change is leaving it: moves near its end aren't yours
@property (nonatomic) NSTimeInterval curStartedAt, curLastTick;
@property (nonatomic) BOOL curStartedByUser;   // previous song was cut short, so this one was chosen/skipped to
@property (nonatomic) BOOL curUnsure;          // it started before the sign-in in use was checked
@property (nonatomic, copy) NSString *passing; // a song still playing that isn't to count: the last account's, or a private one
@property (nonatomic, strong) YTMUAccountPlace *place;
// Presence: about the phone, so the same for every account.
@property (nonatomic) NSTimeInterval lastInteraction;
@property (nonatomic) NSUInteger autoChain;     // songs that ended on their own since the last interaction
@property (nonatomic) BOOL deviceLocked;
// Song details from the player: videoId -> @[title, artist].
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *details;
// Storage.
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *plays;
@property (nonatomic, strong) NSMutableDictionary<NSString *, YTMUListenStats *> *stats;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *tryingOut; // videoId -> when it was started from the studio
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *older;   // "2026-07" -> seconds of plays that made room
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *leftOut; // scrambled video id -> since when it's not taken from the history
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

static NSTimeInterval sPrivateUntil = -1; // -1 = not read yet

+ (NSTimeInterval)privateUntil {
    if (sPrivateUntil < 0) sPrivateUntil = MXPrefInteger(MXPrivateUntilKey, 0);
    return sPrivateUntil > [[NSDate date] timeIntervalSince1970] ? sPrivateUntil : 0;
}

+ (void)listenPrivatelyUntil:(NSTimeInterval)time {
    sPrivateUntil = MAX(0, time);
    MXSetPrefInteger(MXPrivateUntilKey, (NSInteger)sPrivateUntil);
}

+ (BOOL)isRecording { return [self isEnabled] && ![self privateUntil]; }

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        [self load];
        [self observe];
    }
    return self;
}

static NSTimeInterval sLastInteraction;
static NSUInteger sAutoChain;
static BOOL sDeviceLocked;
- (NSTimeInterval)lastInteraction { return sLastInteraction; }
- (void)setLastInteraction:(NSTimeInterval)t { sLastInteraction = t; }
- (NSUInteger)autoChain { return sAutoChain; }
- (void)setAutoChain:(NSUInteger)n { sAutoChain = n; }
- (BOOL)deviceLocked { return sDeviceLocked; }
- (void)setDeviceLocked:(BOOL)locked { sDeviceLocked = locked; }

- (NSString *)path { return [self.place pathFor:@"listens.json"]; }

#pragma mark - Accounts

// Plays kept while it wasn't known who was signed in ("w") were theirs, or go to whose they were.
- (void)accountConfirmed:(YTMUAccountPlace *)place {
    if (!self.place.name) return; // signed out: nothing was kept
    BOOL same = place == self.place;
    NSMutableArray<NSMutableDictionary *> *moved = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSArray *> *names = [NSMutableDictionary dictionary];
    NSDictionary *current = nil;
    NSString *passing = nil;
    @synchronized (self) {
        for (NSMutableDictionary *p in self.plays) if (p[@"w"]) { [p removeObjectForKey:@"w"]; [moved addObject:p]; }
        if (same) {
            self.curUnsure = NO;
        } else {
            [self.plays removeObjectsInArray:moved]; // equal plays are the same play
            if (self.curId && self.curUnsure) {
                current = [self dictionaryWithValuesForKeys:CurrentKeys()];
                self.curId = nil;
            } else passing = self.curId;
            for (NSString *vid in [[moved valueForKey:@"v"] arrayByAddingObjectsFromArray:current ? @[current[@"curId"]] : @[]])
                if (self.details[vid]) names[vid] = self.details[vid];
            if (moved.count) [self rebuildStats];
        }
        if (moved.count) self.unsaved++;
    }
    if (!same) [(YTMUListenLog *)[place personal:[self class]] take:moved names:names current:current passing:passing];
    if (moved.count) [self save];
}

static NSArray<NSString *> *CurrentKeys(void) {
    return @[@"curId", @"curDuration", @"curLastPos", @"curListened", @"curSeeks", @"curEnding", @"curStartedAt", @"curLastTick", @"curStartedByUser"];
}

- (void)take:(NSArray<NSMutableDictionary *> *)plays names:(NSDictionary<NSString *, NSArray *> *)names current:(NSDictionary *)current passing:(NSString *)passing {
    @synchronized (self) {
        [self.plays addObjectsFromArray:plays];
        [self.details addEntriesFromDictionary:names];
        if (current) [self setValuesForKeysWithDictionary:current];
        self.curUnsure = NO;
        self.passing = passing;
        if (plays.count) [self rebuildStats];
    }
    if (plays.count) [self save];
}

- (void)accountLeft {
    @synchronized (self) { [self finishCurrentAt:[[NSDate date] timeIntervalSince1970] leaving:YES]; }
    [self save];
}

- (void)load {
    NSData *data = [NSData dataWithContentsOfFile:[self path]];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    // Older builds saved just the list of plays.
    id plays = [json isKindOfClass:[NSDictionary class]] ? json[@"plays"] : json;
    id details = [json isKindOfClass:[NSDictionary class]] ? json[@"details"] : nil;
    self.plays = [plays isKindOfClass:[NSMutableArray class]] ? plays : [NSMutableArray array];
    self.details = [details isKindOfClass:[NSMutableDictionary class]] ? details : [NSMutableDictionary dictionary];
    id trying = [json isKindOfClass:[NSDictionary class]] ? json[@"trying"] : nil;
    self.tryingOut = [trying isKindOfClass:[NSMutableDictionary class]] ? trying : [NSMutableDictionary dictionary];
    id older = [json isKindOfClass:[NSDictionary class]] ? json[@"older"] : nil, leftOut = [json isKindOfClass:[NSDictionary class]] ? json[@"leftOut"] : nil;
    self.older = [older isKindOfClass:[NSMutableDictionary class]] ? older : [NSMutableDictionary dictionary];
    self.leftOut = [leftOut isKindOfClass:[NSMutableDictionary class]] ? leftOut : [NSMutableDictionary dictionary];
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
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        for (NSString *vid in self.tryingOut.allKeys)
            if (now - self.tryingOut[vid].doubleValue > kTryingOutFor) [self.tryingOut removeObjectForKey:vid];
        root = @{@"plays": [[NSArray alloc] initWithArray:self.plays copyItems:YES], @"details": [self.details copy], @"trying": [self.tryingOut copy],
                 @"older": [self.older copy], @"leftOut": [self.leftOut copy]};
        self.unsaved = 0;
    }
    NSString *path = [self path];
    if (!path) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
    [data writeToFile:path options:NSDataWritingAtomic error:nil];
}

- (void)observe {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationProtectedDataWillBecomeUnavailable object:nil queue:nil usingBlock:^(NSNotification *n) { self.deviceLocked = YES; }];
    [nc addObserverForName:UIApplicationProtectedDataDidBecomeAvailable object:nil queue:nil usingBlock:^(NSNotification *n) { self.deviceLocked = NO; [self userInteracted]; }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { [self save]; }];
}

static NSString *Kind(NSDictionary *p) { return [p[@"k"] isKindOfClass:[NSString class]] ? p[@"k"] : @""; }

- (void)rebuildStats {
    self.stats = [[[self class] statsFromPlays:self.plays now:[[NSDate date] timeIntervalSince1970]] mutableCopy];
}

static const double kSkipHalfLifeDays = 60, kFirstHearingSkip = 0.4;

YTMUDayPart YTMUDayPartAt(NSTimeInterval time) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:time];
    double local = time + [[NSTimeZone localTimeZone] secondsFromGMTForDate:date];
    NSInteger hour = (NSInteger)floor(fmod(fmod(local, 86400) + 86400, 86400) / 3600);
    if (hour >= 5 && hour <= 11) return YTMUDayPartMorning;
    if (hour >= 12 && hour <= 16) return YTMUDayPartAfternoon;
    if (hour >= 17 && hour <= 20) return YTMUDayPartEvening;
    return YTMUDayPartNight;
}

+ (NSDictionary<NSString *, YTMUListenStats *> *)statsFromPlays:(NSArray<NSDictionary *> *)plays now:(NSTimeInterval)now {
    NSMutableDictionary<NSString *, YTMUListenStats *> *stats = [NSMutableDictionary dictionary];
    // Per song, the skip days since its last full listen: day -> weight (the most a skip that day counts).
    NSMutableDictionary<NSString *, NSMutableDictionary<NSNumber *, NSNumber *> *> *skipDays = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *heard = [NSMutableSet set];
    double tz = [[NSTimeZone localTimeZone] secondsFromGMTForDate:[NSDate date]];
    for (NSDictionary *p in plays) {
        NSString *vid = p[@"v"];
        if (![vid isKindOfClass:[NSString class]]) continue;
        YTMUListenStats *s = stats[vid] ?: (stats[vid] = [YTMUListenStats new]);
        BOOL firstHearing = ![heard containsObject:vid];
        [heard addObject:vid];
        if ([p[@"y"] boolValue]) { s.tried++; continue; } // trying it out: neither a skip nor taste
        NSString *k = Kind(p);
        NSTimeInterval t = [p[@"t"] doubleValue];
        if ([k isEqualToString:@"full"] || [k isEqualToString:@"partial"]) {
            NSMutableArray *parts = [(s.dayParts ?: @[@0, @0, @0, @0]) mutableCopy];
            YTMUDayPart part = YTMUDayPartAt(t);
            parts[part] = @([parts[part] unsignedIntegerValue] + 1);
            s.dayParts = parts;
        }
        if ([k isEqualToString:@"full"]) {
            s.full++; s.lastFull = MAX(s.lastFull, t);
            [skipDays removeObjectForKey:vid]; // listened through: earlier skips no longer count
            s.lastSkip = 0;
        }
        else if ([k isEqualToString:@"partial"]) s.partial++;
        else if ([k isEqualToString:@"skip"]) {
            s.skips++;
            NSNumber *day = @(floor((t + tz) / 86400));
            NSMutableDictionary *days = skipDays[vid] ?: (skipDays[vid] = [NSMutableDictionary dictionary]);
            double w = firstHearing ? kFirstHearingSkip : 1.0;
            days[day] = @(MAX([days[day] doubleValue], w));
            s.lastSkip = MAX(s.lastSkip, t);
        }
        else if ([k isEqualToString:@"sampled"]) s.sampled++;
        else if ([k isEqualToString:@"unattended"]) s.unattended++;
    }
    [skipDays enumerateKeysAndObjectsUsingBlock:^(NSString *vid, NSMutableDictionary<NSNumber *, NSNumber *> *days, BOOL *stop) {
        double total = 0;
        for (NSNumber *day in days) {
            double ago = MAX(0.0, (now + tz) / 86400 - (day.doubleValue + 0.5));
            total += days[day].doubleValue * pow(0.5, ago / kSkipHalfLifeDays);
        }
        stats[vid].skipWeight = total;
    }];
    return stats;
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
    if (![YTMUListenLog isRecording] || !self.place.name || videoId.length != 11 || !isfinite(position)) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized (self) {
        if (self.passing) {
            if ([videoId isEqualToString:self.passing] && position > 10) return; // unless it plays again from the start
            self.passing = nil;
        }
        if (![videoId isEqualToString:self.curId]) {
            BOOL previousCutShort = self.curId && !(self.curDuration > 0 && self.curLastPos >= self.curDuration - kEndSlack);
            [self finishCurrentAt:now leaving:NO];
            self.curId = videoId;
            self.curDuration = duration;
            self.curLastPos = position;
            self.curListened = 0;
            self.curSeeks = 0;
            self.curEnding = NO;
            self.curStartedAt = now;
            self.curLastTick = now;
            self.curStartedByUser = previousCutShort;
            self.curUnsure = ![YTMUAccount shared].confirmed;
            return;
        }
        if (duration > 0) self.curDuration = duration;
        if (self.curEnding) {
            self.curLastTick = now;
            if (position < self.curDuration / 2) { // it plays again from the start
                self.curEnding = NO;
                self.curLastPos = position;
            }
            return;
        }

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

- (void)playedPrivately:(NSString *)videoId theirs:(BOOL)theirs {
    if (!self.place.name || videoId.length != 11) return;
    @synchronized (self) {
        [self finishCurrentAt:[[NSDate date] timeIntervalSince1970] leaving:YES]; // what was heard before it began
        self.passing = videoId;
        if (!theirs && !self.stats[videoId].attended) [self leaveOutOne:videoId];
    }
}

- (void)songEndingByItself:(NSString *)videoId {
    @synchronized (self) {
        if (!self.curId || ![videoId isEqualToString:self.curId] || !(self.curDuration > 0)) return;
        self.curLastPos = self.curDuration;
        self.curEnding = YES;
    }
}

// leaving: another account is signed in now. Cut short by that, the song wasn't skipped.
- (void)finishCurrentAt:(NSTimeInterval)now leaving:(BOOL)leaving {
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
    if (leaving && [kind isEqualToString:@"skip"]) { self.curId = nil; return; }

    NSMutableDictionary *play = [@{@"v": self.curId, @"t": @(self.curStartedAt), @"k": kind,
                                   @"l": @((int)listened), @"d": @((int)duration), @"u": @(self.curStartedByUser)} mutableCopy];
    NSNumber *marked = self.tryingOut[self.curId];
    if (marked && now - marked.doubleValue <= kTryingOutFor) play[@"y"] = @YES;
    if (self.curUnsure) play[@"w"] = @YES;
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
    [self makeRoom];
    [self rebuildStats];
    self.curId = nil;
    if (++self.unsaved >= 5) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self save]; });
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUListenLogDidRecordNotification object:self];
    });
}

// The oldest plays beyond the most kept: their time stays, added up by month.
- (void)makeRoom {
    if (self.plays.count <= kMaxPlays) return;
    NSRange first = NSMakeRange(0, self.plays.count - kMaxPlays);
    NSDateFormatter *month = [NSDateFormatter new];
    month.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    month.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    month.dateFormat = @"yyyy-MM";
    for (NSDictionary *p in [self.plays subarrayWithRange:first]) {
        if ([Kind(p) isEqualToString:@"unattended"]) continue;
        NSString *m = [month stringFromDate:[NSDate dateWithTimeIntervalSince1970:[p[@"t"] doubleValue]]];
        self.older[m] = @([self.older[m] doubleValue] + [p[@"l"] doubleValue]);
    }
    [self.plays removeObjectsInRange:first];
}

+ (NSString *)scorecardFor:(NSDictionary<NSString *, NSNumber *> *)tried of:(NSUInteger)total {
    NSUInteger played = [tried[@"played"] unsignedIntegerValue], through = [tried[@"through"] unsignedIntegerValue],
               skipped = [tried[@"skipped"] unsignedIntegerValue];
    if (!played) return nil;
    NSString *head = [NSString stringWithFormat:@"You tried %lu of %lu", (unsigned long)played, (unsigned long)total];
    if (through == played && played > 1) return [head stringByAppendingFormat:@": all %lu played through.", (unsigned long)played];
    NSMutableArray *parts = [NSMutableArray array];
    if (through) [parts addObject:[NSString stringWithFormat:@"%lu played through", (unsigned long)through]];
    if (skipped) [parts addObject:[NSString stringWithFormat:@"%lu skipped", (unsigned long)skipped]];
    return parts.count ? [NSString stringWithFormat:@"%@: %@.", head, [parts componentsJoinedByString:@", "]] : [head stringByAppendingString:@"."];
}

#pragma mark - Song details

// "Artist - Topic" and "ArtistVEVO" are channel names; the artist is the part before.
static NSString *CleanAuthor(NSString *author) {
    NSString *a = [author stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if ([a hasSuffix:@" - Topic"]) a = [a substringToIndex:a.length - 8];
    if (a.length > 4 && [a hasSuffix:@"VEVO"]) a = [a substringToIndex:a.length - 4];
    return a;
}

- (BOOL)hasNameFor:(NSString *)videoId {
    @synchronized (self) { return videoId && self.details[videoId]; }
}

- (void)noteTitle:(NSString *)title author:(NSString *)author forVideoId:(NSString *)videoId {
    NSString *t = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![YTMUListenLog isRecording] || !self.place.name || videoId.length != 11 || !t.length) return;
    @synchronized (self) { self.details[videoId] = @[t, CleanAuthor(author)]; }
}

// Songs played, each once, that have no name.
- (NSArray<NSString *> *)unnamed {
    NSMutableOrderedSet<NSString *> *out = [NSMutableOrderedSet orderedSet];
    @synchronized (self) {
        for (NSString *vid in self.stats) if (!self.details[vid]) [out addObject:vid];
    }
    return out.array;
}

- (void)nameFrom:(NSArray<YTMUTrack *> *)tracks {
    NSSet<NSString *> *wanted = [NSSet setWithArray:[self unnamed]];
    if (!wanted.count) return;
    @synchronized (self) { // also while nothing is recorded: these plays are
        for (YTMUTrack *t in tracks)
            if (t.title.length && [wanted containsObject:t.videoId ?: @""]) self.details[t.videoId] = @[t.title, CleanAuthor([t.artist componentsSeparatedByString:@" · "].firstObject)];
    }
}

#pragma mark - Forgetting

// What's left out is kept so it can be known again, not read.
static NSString *Scrambled(NSString *videoId) {
    NSData *d = [[@"left out:" stringByAppendingString:videoId] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, out);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < 8; i++) [hex appendFormat:@"%02x", out[i]];
    return hex;
}

- (void)leaveOutOne:(NSString *)videoId { // called locked
    self.leftOut[Scrambled(videoId)] = @(floor([[NSDate date] timeIntervalSince1970]));
    self.unsaved++;
    if (self.leftOut.count > kMaxLeftOut) {
        NSArray *oldest = [self.leftOut keysSortedByValueUsingSelector:@selector(compare:)];
        [self.leftOut removeObjectsForKeys:[oldest subarrayWithRange:NSMakeRange(0, self.leftOut.count - kMaxLeftOut)]];
    }
}

- (void)leaveOut:(NSArray<NSString *> *)videoIds {
    @synchronized (self) { for (NSString *vid in videoIds) if (vid.length) [self leaveOutOne:vid]; }
    [self save];
}

// Forgets the plays that are to go, and the names of songs with none left.
- (NSUInteger)forget:(BOOL (^)(NSDictionary *play))goes also:(NSArray<NSString *> *)videoIds {
    NSUInteger had;
    @synchronized (self) {
        had = self.plays.count;
        NSMutableArray *stay = [NSMutableArray arrayWithCapacity:had];
        NSMutableSet<NSString *> *gone = [NSMutableSet setWithArray:videoIds ?: @[]];
        for (NSMutableDictionary *p in self.plays) {
            if (!goes(p)) [stay addObject:p];
            else if ([p[@"v"] isKindOfClass:[NSString class]]) [gone addObject:p[@"v"]];
        }
        if (self.curId && goes(@{@"v": self.curId, @"t": @(self.curStartedAt)})) { // playing now: the rest of it too
            self.passing = self.curId;
            self.curId = nil;
        }
        self.plays = stay;
        [self rebuildStats];
        for (NSString *vid in gone) {
            if (self.stats[vid]) continue;
            [self.details removeObjectForKey:vid];
            [self.tryingOut removeObjectForKey:vid];
            [self leaveOutOne:vid];
        }
        had -= stay.count;
    }
    [self save];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUListenLogDidRecordNotification object:self];
    });
    return had;
}

- (NSUInteger)forgetFrom:(NSTimeInterval)from to:(NSTimeInterval)to {
    return [self forget:^BOOL(NSDictionary *p) { double t = [p[@"t"] doubleValue]; return t >= from && t < to; } also:nil];
}

- (NSUInteger)forgetSongs:(NSArray<NSString *> *)videoIds {
    NSSet *songs = [NSSet setWithArray:videoIds ?: @[]];
    return [self forget:^BOOL(NSDictionary *p) { return [songs containsObject:p[@"v"]]; } also:videoIds];
}

- (NSArray<YTMUTrack *> *)withoutForgotten:(NSArray<YTMUTrack *> *)tracks {
    @synchronized (self) {
        if (!self.leftOut.count) return tracks;
        NSMutableArray<YTMUTrack *> *out = [NSMutableArray arrayWithCapacity:tracks.count];
        for (YTMUTrack *t in tracks) {
            if (!t.videoId.length || self.stats[t.videoId].attended || !self.leftOut[Scrambled(t.videoId)]) { [out addObject:t]; continue; }
            if (![t.source isEqualToString:@"liked"]) continue;
            YTMUTrack *liked = [YTMUTrack trackWithDictionary:[t dictionaryValue]];
            liked.playCount = liked.recentRank = liked.replayRank = 0;
            [out addObject:liked];
        }
        return out;
    }
}

#pragma mark - Reading

- (NSArray<NSDictionary *> *)allPlays { @synchronized (self) { return [self.plays copy]; } }

- (YTMUListening *)listening {
    @synchronized (self) {
        return [[YTMUListening alloc] initWithPlays:[[NSArray alloc] initWithArray:self.plays copyItems:YES] names:[self.details copy]
                                              older:[self.older copy] now:[[NSDate date] timeIntervalSince1970]];
    }
}

- (void)markTryingOut:(NSArray<NSString *> *)videoIds {
    NSNumber *now = @([[NSDate date] timeIntervalSince1970]);
    @synchronized (self) { for (NSString *vid in videoIds) if (vid.length) self.tryingOut[vid] = now; }
}

- (NSDictionary<NSString *, NSNumber *> *)tryingOutFor:(NSArray<NSString *> *)videoIds {
    NSSet *wanted = [NSSet setWithArray:videoIds ?: @[]];
    NSMutableSet *played = [NSMutableSet set], *through = [NSMutableSet set], *early = [NSMutableSet set];
    @synchronized (self) {
        for (NSDictionary *p in self.plays) {
            NSString *vid = p[@"v"];
            if (![p[@"y"] boolValue] || ![vid isKindOfClass:[NSString class]] || ![wanted containsObject:vid]) continue;
            [played addObject:vid];
            NSString *k = Kind(p);
            if ([k isEqualToString:@"full"] || [k isEqualToString:@"partial"]) [through addObject:vid];
            else if ([k isEqualToString:@"skip"] || [k isEqualToString:@"sampled"]) [early addObject:vid];
        }
    }
    [early minusSet:through];
    return @{@"played": @(played.count), @"through": @(through.count), @"skipped": @(early.count)};
}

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

- (NSArray<YTMUTrack *> *)playedTracks {
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    @synchronized (self) {
        for (NSDictionary *p in self.plays.reverseObjectEnumerator) {
            NSString *vid = p[@"v"];
            if (![vid isKindOfClass:[NSString class]] || [seen containsObject:vid]) continue;
            [seen addObject:vid];
            NSArray *d = self.details[vid];
            if (d.count < 2) continue;
            YTMUTrack *t = [YTMUTrack new];
            t.videoId = vid; t.title = d[0]; t.artist = d[1];
            t.source = @"history";
            [out addObject:t];
        }
    }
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
    NSMutableDictionary *t = [@{@"full": @0, @"partial": @0, @"skip": @0, @"sampled": @0, @"unattended": @0, @"tried": @0} mutableCopy];
    @synchronized (self) {
        for (NSDictionary *p in self.plays) { NSString *k = [p[@"y"] boolValue] ? @"tried" : Kind(p); if (t[k]) t[k] = @([t[k] integerValue] + 1); }
    }
    return t;
}

- (void)reset {
    @synchronized (self) { if (self.curId) { self.passing = self.curId; self.curId = nil; } // nor the rest of the song playing
                           [self.plays removeAllObjects]; [self.details removeAllObjects]; [self.tryingOut removeAllObjects];
                           [self.older removeAllObjects]; [self.leftOut removeAllObjects]; [self rebuildStats]; }
    [self save];
}

@end
