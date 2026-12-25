#import "YTMUListening.h"

@implementation YTMUListenBar
@end

@interface YTMUListening ()
@property (nonatomic, copy) NSArray<NSDictionary *> *plays; // only sound ones
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *names;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *artists; // video id -> the artist it goes under
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *older;
@property (nonatomic) NSTimeInterval now;
@end

static NSArray<NSString *> *MonthNames(void) {
    return @[@"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December"];
}
static NSArray<NSString *> *DayNames(void) {
    return @[@"Sunday", @"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday", @"Saturday"];
}

static NSCalendar *Calendar(void) {
    NSCalendar *c = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian]; // the names here are its months
    c.timeZone = [NSTimeZone defaultTimeZone];
    return c;
}
static NSDateComponents *Parts(NSTimeInterval t) {
    return [Calendar() components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitWeekday | NSCalendarUnitHour
                         fromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}
// Midnight of a day, by the calendar: not every day has 24 hours. Days and months out of range roll over.
static NSTimeInterval DayStart(NSInteger year, NSInteger month, NSInteger day) {
    NSDateComponents *c = [NSDateComponents new];
    c.year = year; c.month = month; c.day = 1;
    NSCalendar *calendar = Calendar();
    NSDateComponents *more = [NSDateComponents new];
    more.day = day - 1;
    return [[calendar dateByAddingComponents:more toDate:[calendar dateFromComponents:c] options:0] timeIntervalSince1970];
}
static NSTimeInterval MonthStart(NSInteger year, NSInteger month) {
    while (month < 1) { month += 12; year--; }
    while (month > 12) { month -= 12; year++; }
    return DayStart(year, month, 1);
}
static NSTimeInterval DaysFrom(NSTimeInterval t, NSInteger days) {
    NSDateComponents *c = Parts(t);
    return DayStart(c.year, c.month, c.day + days);
}

static NSString *Kind(NSDictionary *p) { return p[@"k"]; }
static BOOL Heard(NSDictionary *p) { return ![Kind(p) isEqualToString:@"unattended"]; }
// A real listen: it counts as liking the song.
static BOOL Real(NSDictionary *p) {
    return ([Kind(p) isEqualToString:@"full"] || [Kind(p) isEqualToString:@"partial"]) && ![p[@"y"] boolValue];
}
static NSTimeInterval When(NSDictionary *p) { return [p[@"t"] doubleValue]; }

@implementation YTMUListening

- (instancetype)initWithPlays:(NSArray<NSDictionary *> *)plays names:(NSDictionary<NSString *, NSArray<NSString *> *> *)names
                        older:(NSDictionary<NSString *, NSNumber *> *)older now:(NSTimeInterval)now {
    if ((self = [super init])) {
        _now = now;
        NSMutableArray *good = [NSMutableArray arrayWithCapacity:plays.count];
        for (NSDictionary *p in plays) {
            if (![p isKindOfClass:[NSDictionary class]] || ![p[@"v"] isKindOfClass:[NSString class]] || ![p[@"k"] isKindOfClass:[NSString class]]
                || ![p[@"t"] isKindOfClass:[NSNumber class]] || ![p[@"l"] isKindOfClass:[NSNumber class]]) continue;
            [good addObject:p];
        }
        _plays = good;
        NSMutableDictionary *named = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *known = [NSMutableSet set];
        for (NSString *vid in names) {
            NSArray *n = names[vid];
            if (![n isKindOfClass:[NSArray class]] || n.count < 2 || ![n[0] length]) continue;
            named[vid] = n;
            [known addObject:[n[1] lowercaseString]];
        }
        _names = named;
        NSMutableDictionary *artists = [NSMutableDictionary dictionary];
        for (NSString *vid in named) if ([named[vid][1] length]) artists[vid] = [YTMUListening artistOf:named[vid][1] among:known];
        _artists = artists;
        NSMutableDictionary *months = [NSMutableDictionary dictionary];
        for (NSString *m in older)
            if (m.length == 7 && m.integerValue > 2000 && [older[m] isKindOfClass:[NSNumber class]]) months[m] = older[m];
        _older = months;
        _first = good.count ? When(good[0]) : 0;
        NSString *earliest = [months.allKeys sortedArrayUsingSelector:@selector(compare:)].firstObject;
        if (earliest) {
            NSTimeInterval t = MonthStart(earliest.integerValue, [earliest substringFromIndex:5].integerValue);
            if (!_first || t < _first) _first = t;
        }
    }
    return self;
}

#pragma mark - Time

+ (NSString *)timeOf:(double)seconds {
    if (seconds <= 0) return @"Nothing";
    if (seconds < 60) return @"Under a minute";
    long minutes = (long)(seconds / 60);
    if (minutes < 60) return [NSString stringWithFormat:@"%ld min", minutes];
    return minutes % 60 ? [NSString stringWithFormat:@"%ld h %ld min", minutes / 60, minutes % 60] : [NSString stringWithFormat:@"%ld h", minutes / 60];
}

+ (NSTimeInterval)morningAfter:(NSTimeInterval)time {
    NSTimeInterval morning = time;
    for (NSInteger days = 0; days < 3; days++) {
        // Six by the clock, also on a day the clocks change.
        NSDateComponents *c = Parts(DaysFrom(time, days));
        c.hour = 6;
        NSDateComponents *at = [NSDateComponents new];
        at.year = c.year; at.month = c.month; at.day = c.day; at.hour = 6;
        morning = [[Calendar() dateFromComponents:at] timeIntervalSince1970];
        if (morning - time >= 3 * 3600) break;
    }
    return morning;
}

- (NSTimeInterval)startOf:(YTMUPeriod)period {
    return period == YTMUPeriodWeek ? DaysFrom(self.now, -6) : period == YTMUPeriodMonth ? DaysFrom(self.now, -27) : 0;
}

- (double)heardFrom:(NSTimeInterval)from to:(NSTimeInterval)to {
    double sum = 0;
    for (NSDictionary *p in self.plays) if (Heard(p) && When(p) >= from && When(p) < to) sum += MAX(0, [p[@"l"] doubleValue]);
    return sum;
}

static NSString *DayAndMonth(NSDateComponents *c) { return [NSString stringWithFormat:@"%ld %@", (long)c.day, MonthNames()[(NSUInteger)c.month - 1]]; }

- (NSArray<YTMUListenBar *> *)barsFor:(YTMUPeriod)period {
    NSMutableArray<YTMUListenBar *> *bars = [NSMutableArray array];
    void (^add)(NSTimeInterval, NSTimeInterval, NSString *, NSString *, double) = ^(NSTimeInterval from, NSTimeInterval to, NSString *label, NSString *name, double more) {
        YTMUListenBar *bar = [YTMUListenBar new];
        bar.from = from; bar.to = to; bar.label = label; bar.name = name;
        bar.seconds = [self heardFrom:from to:to] + more;
        [bars addObject:bar];
    };
    if (period == YTMUPeriodWeek) {
        for (NSInteger ago = 6; ago >= 0; ago--) {
            NSTimeInterval from = DaysFrom(self.now, -ago);
            NSString *day = DayNames()[(NSUInteger)Parts(from).weekday - 1];
            add(from, DaysFrom(self.now, 1 - ago), [day substringToIndex:3], ago ? day : @"Today", 0);
        }
    } else if (period == YTMUPeriodMonth) {
        for (NSInteger week = 3; week >= 0; week--) {
            NSTimeInterval from = DaysFrom(self.now, -7 * week - 6), to = DaysFrom(self.now, 1 - 7 * week);
            NSDateComponents *a = Parts(from), *b = Parts(DaysFrom(to, -1));
            NSString *name = a.month == b.month ? [NSString stringWithFormat:@"%ld to %@", (long)a.day, DayAndMonth(b)]
                                                : [NSString stringWithFormat:@"%@ to %@", DayAndMonth(a), DayAndMonth(b)];
            add(from, to, [NSString stringWithFormat:@"%ld %@", (long)a.day, [MonthNames()[(NSUInteger)a.month - 1] substringToIndex:3]], name, 0);
        }
    } else {
        NSDateComponents *n = Parts(self.now), *f = Parts(self.first ? MIN(self.first, self.now) : self.now);
        NSInteger back = MIN((NSInteger)11, (n.year - f.year) * 12 + n.month - f.month);
        for (NSInteger ago = back; ago >= 0; ago--) {
            NSTimeInterval from = MonthStart(n.year, n.month - ago), to = MonthStart(n.year, n.month - ago + 1);
            NSDateComponents *m = Parts(from);
            NSString *name = MonthNames()[(NSUInteger)m.month - 1];
            add(from, to, [name substringToIndex:3], m.year == n.year ? name : [NSString stringWithFormat:@"%@ %ld", name, (long)m.year],
                [self.older[[NSString stringWithFormat:@"%04ld-%02ld", (long)m.year, (long)m.month]] doubleValue]);
        }
    }
    return bars;
}

- (double)secondsIn:(YTMUPeriod)period {
    double sum = [self heardFrom:[self startOf:period] to:DBL_MAX];
    if (period == YTMUPeriodAll) for (NSNumber *n in self.older.allValues) sum += n.doubleValue;
    return sum;
}

- (NSString *)noteFor:(YTMUPeriod)period {
    if (period == YTMUPeriodWeek) {
        // Only against a week it was there for from the first day.
        if (!self.first || self.first >= DaysFrom(self.now, -12)) return @"In the last 7 days";
        NSTimeInterval gone = self.now - DaysFrom(self.now, 0);
        double before = [self heardFrom:DaysFrom(self.now, -13) to:DaysFrom(self.now, -7) + gone], now = [self secondsIn:period], more = now - before;
        if (fabs(more) < MAX(5 * 60, before * 0.05)) return @"About the same as the week before";
        return [NSString stringWithFormat:@"%@ %@ than the week before", [YTMUListening timeOf:fabs(more)], more > 0 ? @"more" : @"less"];
    }
    if (period == YTMUPeriodMonth) {
        NSTimeInterval from = MAX([self startOf:period], self.first ? DaysFrom(self.first, 0) : 0);
        double days = MAX(1, round((DaysFrom(self.now, 1) - from) / 86400)), seconds = [self secondsIn:period];
        if (!self.first || seconds < 60 * days) return @"In the last 4 weeks";
        return [NSString stringWithFormat:@"About %@ a day", [YTMUListening timeOf:seconds / days]];
    }
    if (!self.first) return @"Nothing yet";
    NSDateComponents *f = Parts(self.first), *n = Parts(self.now);
    NSString *month = MonthNames()[(NSUInteger)f.month - 1];
    return f.year == n.year ? [@"Since " stringByAppendingString:month] : [NSString stringWithFormat:@"Since %@ %ld", month, (long)f.year];
}

+ (NSUInteger)startingBar:(NSArray<YTMUListenBar *> *)bars {
    for (NSUInteger i = bars.count; i > 0; i--) if (bars[i - 1].seconds >= 60) return i - 1;
    return bars.count ? bars.count - 1 : 0;
}

- (NSString *)sentenceFor:(YTMUListenBar *)bar {
    if (bar.seconds <= 0) return [bar.name stringByAppendingString:@": nothing played"];
    if (bar.seconds < 60) return [bar.name stringByAppendingString:@": under a minute"];
    NSMutableDictionary<NSString *, NSNumber *> *byArtist = [NSMutableDictionary dictionary];
    double parts[4] = {0, 0, 0, 0}, sum = 0;
    for (NSDictionary *p in self.plays) {
        if (!Heard(p) || When(p) < bar.from || When(p) >= bar.to) continue;
        double l = MAX(0, [p[@"l"] doubleValue]);
        sum += l;
        parts[YTMUDayPartAt(When(p))] += l;
        NSString *artist = self.artists[p[@"v"]];
        if (artist) byArtist[artist] = @([byArtist[artist] doubleValue] + l);
    }
    NSMutableString *said = [NSMutableString stringWithFormat:@"%@: %@", bar.name, [YTMUListening timeOf:bar.seconds]];
    if (sum < bar.seconds * 0.9) return said; // most of it is only known as a sum
    NSString *top = [byArtist keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }].firstObject;
    double share = [byArtist[top ?: @""] doubleValue] / sum;
    if (share >= 0.99) [said appendFormat:@", all %@", top];
    else if (share >= 0.5) [said appendFormat:@", mostly %@", top];
    else if (share >= 0.2) [said appendFormat:@", %@ the most", top];
    int most = 0;
    for (int i = 1; i < 4; i++) if (parts[i] > parts[most]) most = i;
    NSString *part = @[@"at night", @"in the morning", @"in the afternoon", @"in the evening"][(NSUInteger)most];
    if (parts[most] >= sum * 0.8) [said appendFormat:@", %@", part];
    else if (parts[most] >= sum * 0.5) [said appendFormat:@", mainly %@", part];
    return said;
}

#pragma mark - Artists and songs

+ (NSString *)artistOf:(NSString *)line among:(NSSet<NSString *> *)known {
    NSString *best = line;
    for (NSString *between in @[@", ", @" & ", @" x ", @" X ", @" and ", @" feat. ", @" ft. ", @" feat ", @" ft "]) {
        NSRange r = [line rangeOfString:between];
        if (!r.length || !r.location) continue;
        NSString *first = [line substringToIndex:r.location];
        if (first.length < best.length && [known containsObject:first.lowercaseString]) best = first;
    }
    return best;
}

// Real listens in [from, to) per key, most first; as many: the one listened to last first.
- (NSArray<NSArray *> *)countFrom:(NSTimeInterval)from to:(NSTimeInterval)to key:(NSString *(^)(NSDictionary *play))key {
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary], *last = [NSMutableDictionary dictionary];
    for (NSDictionary *p in self.plays) {
        if (!Real(p) || When(p) < from || When(p) >= to) continue;
        NSString *k = key(p);
        if (!k) continue;
        counts[k] = @([counts[k] unsignedIntegerValue] + 1);
        last[k] = @(MAX([last[k] doubleValue], When(p)));
    }
    NSArray *keys = [counts.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult c = [counts[b] compare:counts[a]];
        if (c == NSOrderedSame) c = [last[b] compare:last[a]];
        return c == NSOrderedSame ? [a compare:b] : c;
    }];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:keys.count];
    for (NSString *k in keys) [out addObject:@[k, counts[k]]];
    return out;
}

- (NSArray<NSArray *> *)artistsSince:(NSTimeInterval)from limit:(NSUInteger)limit {
    NSMutableDictionary<NSString *, NSString *> *spelled = [NSMutableDictionary dictionary]; // as last seen
    NSArray *counted = [self countFrom:from to:DBL_MAX key:^NSString *(NSDictionary *p) {
        NSString *artist = self.artists[p[@"v"]];
        if (artist) spelled[artist.lowercaseString] = artist;
        return artist.lowercaseString;
    }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *c in counted) {
        if (out.count >= limit) break;
        [out addObject:@[spelled[c[0]], c[1]]];
    }
    return out;
}

- (NSUInteger)listensTo:(NSString *)artist since:(NSTimeInterval)from {
    NSString *want = artist.lowercaseString;
    NSUInteger n = 0;
    for (NSDictionary *p in self.plays)
        if (Real(p) && When(p) >= from && [self.artists[p[@"v"]].lowercaseString isEqualToString:want]) n++;
    return n;
}

- (YTMUTrack *)track:(NSString *)vid listens:(NSUInteger)listens {
    NSArray<NSString *> *n = self.names[vid];
    if (!n) return nil;
    YTMUTrack *t = [YTMUTrack new];
    t.videoId = vid; t.title = n[0]; t.artist = n[1];
    t.source = @"history"; t.playCount = listens;
    return t;
}

// The counted songs that have a name, as tracks.
- (NSArray<YTMUTrack *> *)tracksOf:(NSArray<NSArray *> *)counted limit:(NSUInteger)limit {
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
    for (NSArray *c in counted) {
        if (out.count >= limit) break;
        YTMUTrack *t = [self track:c[0] listens:[c[1] unsignedIntegerValue]];
        if (t) [out addObject:t];
    }
    return out;
}

- (NSArray<YTMUTrack *> *)songsSince:(NSTimeInterval)from by:(NSString *)artist limit:(NSUInteger)limit {
    NSString *want = artist.lowercaseString;
    return [self tracksOf:[self countFrom:from to:DBL_MAX key:^NSString *(NSDictionary *p) {
        return !want || [self.artists[p[@"v"]].lowercaseString isEqualToString:want] ? p[@"v"] : nil;
    }] limit:limit];
}

- (YTMUDayPart)favouritePart {
    NSUInteger counts[4] = {0, 0, 0, 0}, most = 0;
    for (NSDictionary *p in self.plays) if (Real(p)) counts[YTMUDayPartAt(When(p))]++;
    for (NSUInteger i = 1; i < 4; i++) if (counts[i] > counts[most]) most = i;
    return counts[most] ? (YTMUDayPart)most : YTMUDayPartNone;
}

- (NSArray<YTMUTrack *> *)songsMostlyIn:(YTMUDayPart)part limit:(NSUInteger)limit {
    NSMutableDictionary<NSString *, NSNumber *> *all = [NSMutableDictionary dictionary];
    for (NSArray *c in [self countFrom:0 to:DBL_MAX key:^NSString *(NSDictionary *p) { return p[@"v"]; }]) all[c[0]] = c[1];
    NSMutableArray *mostly = [NSMutableArray array];
    for (NSArray *c in [self countFrom:0 to:DBL_MAX key:^NSString *(NSDictionary *p) { return YTMUDayPartAt(When(p)) == part ? p[@"v"] : nil; }]) {
        NSUInteger here = [c[1] unsignedIntegerValue];
        if (here >= 2 && here >= [all[c[0]] doubleValue] * 0.6) [mostly addObject:@[c[0], all[c[0]]]];
    }
    return [self tracksOf:mostly limit:limit];
}

- (NSArray<YTMUTrack *> *)newSongs:(NSUInteger)limit known:(NSSet<NSString *> *)known {
    static const NSInteger kNewDays = 30, kWatchedBefore = 14;
    if (!self.first || self.first > DaysFrom(self.now, -kNewDays - kWatchedBefore)) return @[];
    NSTimeInterval since = DaysFrom(self.now, -kNewDays);
    NSMutableSet<NSString *> *before = [NSMutableSet setWithSet:known ?: [NSSet set]];
    for (NSDictionary *p in self.plays) if (When(p) < since) [before addObject:p[@"v"]];
    return [self tracksOf:[self countFrom:since to:DBL_MAX key:^NSString *(NSDictionary *p) { return [before containsObject:p[@"v"]] ? nil : p[@"v"]; }] limit:limit];
}

- (NSArray<YTMUTrack *> *)songsOfMonth:(NSString **)name limit:(NSUInteger)limit {
    NSDateComponents *n = Parts(self.now);
    NSString *(^song)(NSDictionary *) = ^NSString *(NSDictionary *p) { return p[@"v"]; };
    NSArray<YTMUTrack *> *songs = nil;
    NSTimeInterval from = MonthStart(n.year, n.month);
    if (n.day < 8) {
        NSTimeInterval before = MonthStart(n.year, n.month - 1);
        songs = [self tracksOf:[self countFrom:before to:from key:song] limit:limit];
        if (songs.count) from = before;
    }
    if (!songs.count) songs = [self tracksOf:[self countFrom:from to:DBL_MAX key:song] limit:limit];
    if (name) *name = MonthNames()[(NSUInteger)Parts(from).month - 1];
    return songs;
}

- (NSUInteger)songsFrom:(NSTimeInterval)from to:(NSTimeInterval)to {
    NSMutableSet *songs = [NSMutableSet set];
    for (NSDictionary *p in self.plays) if (When(p) >= from && When(p) < to) [songs addObject:p[@"v"]];
    return songs.count;
}

- (NSArray<YTMUListenBar *> *)days:(NSUInteger)limit {
    NSMutableArray<YTMUListenBar *> *days = [NSMutableArray array];
    NSTimeInterval today = DaysFrom(self.now, 0), yesterday = DaysFrom(self.now, -1), week = DaysFrom(self.now, -6);
    NSInteger year = Parts(self.now).year;
    YTMUListenBar *day = nil;
    for (NSDictionary *p in self.plays.reverseObjectEnumerator) {
        NSTimeInterval t = When(p);
        if (!day || t < day.from || t >= day.to) {
            if (days.count >= limit) break;
            day = [YTMUListenBar new];
            day.from = DaysFrom(t, 0); day.to = DaysFrom(t, 1);
            NSDateComponents *c = Parts(t);
            NSString *weekday = DayNames()[(NSUInteger)c.weekday - 1];
            day.name = t >= today ? @"Today" : t >= yesterday ? @"Yesterday" : t >= week ? weekday
                     : c.year == year ? [NSString stringWithFormat:@"%@, %@", weekday, DayAndMonth(c)]
                                      : [NSString stringWithFormat:@"%@ %ld", DayAndMonth(c), (long)c.year];
            day.label = day.name;
            [days addObject:day];
        }
        if (Heard(p)) day.seconds += MAX(0, [p[@"l"] doubleValue]);
    }
    return days;
}

@end
