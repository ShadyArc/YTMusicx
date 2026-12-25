#import "YTMUTaste.h"
#import "YTMULibraryInsights.h"
#import "YTMUGenreEvidence.h"
#import "YTMUSongChecks.h"
#import "YTMUSongFixes.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

@implementation YTMUTasteFact
@end

static const NSUInteger kFew = 30;      // real listens it takes to say something from them
static const double kMonth = 30.4 * 86400;

// What's counted of one kind of music, or one feel.
@interface YTMUTasteCount : NSObject {
@public
    NSUInteger real, full, skips;
    NSUInteger realIn[4], skipsIn[4]; // by YTMUDayPart
}
@property (nonatomic, strong) NSMutableArray<NSNumber *> *times; // of the real listens, oldest first
@end
@implementation YTMUTasteCount
- (instancetype)init { if ((self = [super init])) _times = [NSMutableArray array]; return self; }
@end

static BOOL Vague(NSString *name) { // says where a song was filed, not what it sounds like
    return [@[@"Indian/Bollywood", @"Film & Game Music", @"Asian Music", @"World", @"World Music", @"International", @"African Music"] containsObject:name];
}

static NSUInteger Before(NSArray<NSNumber *> *times, NSTimeInterval t) {
    NSUInteger n = 0;
    while (n < times.count && times[n].doubleValue < t) n++;
    return n;
}

static NSString *InPart(YTMUDayPart part) { return @[@"at night", @"in the morning", @"in the afternoon", @"in the evening"][(NSUInteger)part]; }

@implementation YTMUTasteFacts

+ (NSArray<NSString *> *)feels { return @[@"f:strong", @"f:happy", @"f:calm", @"f:sad"]; }

+ (NSArray<NSString *> *)kinds {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *g in @[@"Pop", @"Hip-Hop/Rap", @"R&B", @"Rock", @"Metal", @"Dance/Electronic", @"Alternative/Indie", @"Soul & Funk", @"Jazz", @"Blues", @"Classical",
                          @"Reggae", @"Country", @"Folk", @"Latin", @"K-Pop", @"Film & Game Music"]) [out addObject:[@"g:" stringByAppendingString:g]];
    NSDictionary<NSString *, NSString *> *languages = [YTMUVocabulary languageNames];
    for (NSString *code in [languages keysSortedByValueUsingSelector:@selector(compare:)]) if (![code isEqualToString:@"en"]) [out addObject:[@"l:" stringByAppendingString:code]];
    return out;
}

+ (NSString *)nameOf:(NSString *)key {
    NSDictionary *feels = @{@"f:strong": @"Songs with a strong beat", @"f:happy": @"Bright and happy", @"f:calm": @"Slow and calm", @"f:sad": @"Sad songs"};
    if (feels[key]) return feels[key];
    if (key.length < 3) return key;
    NSString *what = [key substringFromIndex:2];
    return [key hasPrefix:@"l:"] ? [YTMUVibeInterpreter languageName:what].capitalizedString ?: what : what;
}

+ (NSArray<NSString *> *)kindsOf:(YTMUSongFeatures *)f {
    NSString *filed = f.kinds.firstObject ?: f.aiGenres.firstObject ?: [[f.sound genreWords].firstObject componentsSeparatedByString:@" / "].firstObject;
    NSString *genre = [YTMULibraryInsights genreName:filed], *lang = f.fixed[YTMUFixLanguage] || f.language.length ? f.sungIn : f.aiLanguage;
    if ([lang isEqualToString:@"en"] || ![YTMUVibeInterpreter languageName:lang ?: @""]) lang = nil;
    if (!lang) return genre && !(Vague(genre) && ![genre isEqualToString:@"Film & Game Music"]) ? @[[@"g:" stringByAppendingString:genre]] : @[];
    NSString *said = [@"l:" stringByAppendingString:lang];
    if (!genre || Vague(genre)) return @[said];
    // K-pop is Korean as it is.
    NSString *kind = [@"g:" stringByAppendingString:genre];
    return [YTMUSceneLanguages(genre.lowercaseString) containsObject:lang] ? @[kind] : @[said, kind];
}

+ (NSArray<NSString *> *)feelsOf:(YTMUSongFeatures *)f {
    double e = YTMUEnergyOf(f), v = YTMUValenceOf(f);
    NSMutableArray *out = [NSMutableArray array];
    if (e >= 0.66) [out addObject:@"f:strong"];
    if (v >= 0.66) [out addObject:@"f:happy"];
    if (e >= 0 && e <= 0.34) [out addObject:@"f:calm"];
    if (v >= 0 && v <= 0.34 && e < 0.66) [out addObject:@"f:sad"];
    return out;
}

// Since when there's much more of it than before: the first day of that month, 0 when there's no such month.
static NSTimeInterval MoreSince(NSArray<NSNumber *> *mine, NSArray<NSNumber *> *all, NSTimeInterval now) {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone defaultTimeZone];
    NSDateComponents *c = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:[NSDate dateWithTimeIntervalSince1970:now]];
    NSTimeInterval best = 0;
    double most = 0;
    for (int back = 0; back < 11; back++) {
        NSTimeInterval from = [[calendar dateFromComponents:c] timeIntervalSince1970];
        if (--c.month < 1) { c.month = 12; c.year--; }
        NSUInteger allBefore = Before(all, from), before = Before(mine, from), allAfter = all.count - allBefore, after = mine.count - before;
        if (allBefore < kFew) break;
        if (allAfter < 10 || after < 8) continue;
        double was = (double)before / allBefore, is = (double)after / allAfter;
        if (is < 1.6 * was || is - was < 0.05) continue;
        // The month it's clearest in, by how surely the two differ.
        double sure = (is - was) * sqrt((double)allBefore * allAfter / all.count);
        if (sure > most) { most = sure; best = from; }
    }
    return best;
}

+ (NSArray<YTMUTasteFact *> *)factsIn:(NSArray<NSDictionary *> *)plays songs:(YTMUSongFeatures *(^)(NSString *))songs
                               theirs:(NSArray<NSString *> *)theirs now:(NSTimeInterval)now {
    NSMutableDictionary<NSString *, YTMUTasteCount *> *counts = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *keysOf = [NSMutableDictionary dictionary];
    NSArray<NSString *> *(^keys)(NSString *) = ^NSArray<NSString *> *(NSString *vid) {
        NSArray *k = keysOf[vid];
        if (k) return k;
        YTMUSongFeatures *f = songs(vid);
        k = f ? [[self kindsOf:f] arrayByAddingObjectsFromArray:[self feelsOf:f]] : @[];
        keysOf[vid] = k;
        return k;
    };
    YTMUTasteCount *all = [YTMUTasteCount new];
    NSUInteger known = 0; // real listens to songs something is known of
    for (NSDictionary *p in plays) {
        if (![p isKindOfClass:[NSDictionary class]]) continue;
        NSString *vid = p[@"v"], *kind = p[@"k"];
        NSNumber *at = p[@"t"];
        if (![vid isKindOfClass:[NSString class]] || ![kind isKindOfClass:[NSString class]] || ![at isKindOfClass:[NSNumber class]]) continue;
        if ([p[@"y"] isKindOfClass:[NSNumber class]] && [p[@"y"] boolValue]) continue; // trying it out
        BOOL full = [kind isEqualToString:@"full"], real = full || [kind isEqualToString:@"partial"], skip = [kind isEqualToString:@"skip"];
        if (!real && !skip) continue;
        YTMUDayPart part = YTMUDayPartAt(at.doubleValue);
        NSArray<NSString *> *mine = keys(vid);
        if (!mine.count) continue;
        if (real) known++;
        for (NSUInteger i = 0; i <= mine.count; i++) {
            YTMUTasteCount *c = all;
            if (i < mine.count && !(c = counts[mine[i]])) { c = [YTMUTasteCount new]; counts[mine[i]] = c; }
            if (real) { c->real++; c->realIn[part]++; [c.times addObject:at]; if (full) c->full++; }
            else { c->skips++; c->skipsIn[part]++; }
        }
    }
    // Their library says it until there's enough listening.
    NSCountedSet<NSString *> *have = [NSCountedSet set];
    NSUInteger songsKnown = 0;
    BOOL few = known < kFew;
    if (few) for (NSString *vid in theirs) {
        NSArray<NSString *> *mine = keys(vid);
        if (!mine.count) continue;
        songsKnown++;
        for (NSString *k in mine) [have addObject:k];
    }
    NSMutableSet<NSString *> *every = [NSMutableSet setWithArray:counts.allKeys];
    [every unionSet:have];
    NSMutableArray<YTMUTasteFact *> *facts = [NSMutableArray array];
    for (NSString *key in every) {
        YTMUTasteCount *c = counts[key] ?: [YTMUTasteCount new];
        BOOL feel = [key hasPrefix:@"f:"];
        YTMUTasteFact *f = [YTMUTasteFact new];
        f.key = key; f.name = [self nameOf:key]; f.plays = c->real; f.goodPart = YTMUDayPartNone;
        double n = c->real + c->skips, skipped = n ? c->skips / n : 0;
        if (few && have.count) {
            f.share = songsKnown ? (double)[have countForObject:key] / songsKnown : 0;
            if (!f.share) continue;
            f.note = f.share < 0.01 ? @"A few of your songs" : [NSString stringWithFormat:@"%.0f%% of your songs", 100 * f.share];
        } else {
            f.share = known ? (double)c->real / known : 0;
            f.note = f.share < 0.01 ? @"Now and then" : [NSString stringWithFormat:@"%.0f%% of what you play", 100 * f.share];
        }
        NSUInteger enough = 8;
        // Skipped, but not at one time of the day.
        for (int part = 0; part < 4 && n >= enough; part++) {
            double here = c->realIn[part] + c->skipsIn[part], rest = n - here;
            if (here >= 5 && rest >= 5 && c->skipsIn[part] <= 0.25 * here && c->skips - c->skipsIn[part] >= 0.5 * rest) f.goodPart = (YTMUDayPart)part;
        }
        double inPart = 0;
        int favourite = 0;
        for (int part = 0; part < 4; part++) if (c->realIn[part] > inPart) { inPart = c->realIn[part]; favourite = part; }
        double usual = all->real ? (double)all->realIn[favourite] / all->real : 1;
        NSTimeInterval since;
        if (f.goodPart != YTMUDayPartNone) {
            f.lean = -0.1;
            f.note = [NSString stringWithFormat:@"You skip %@, but not %@", feel ? @"these" : @"it", InPart(f.goodPart)];
        } else if (n >= enough && skipped >= 0.6) {
            f.lean = -0.12;
            f.note = [NSString stringWithFormat:@"You skip %@ most times", feel ? @"these" : @"it"];
        } else {
            f.lean = n < enough ? 0 : skipped >= 0.4 ? -0.05 : few ? 0 : MIN(0.05, 0.15 * f.share);
            if (!few && c->real >= enough && c->full >= 0.8 * n && feel) f.note = @"You finish these";
            else if (!few && c->real >= enough && inPart >= 0.5 * c->real && inPart >= 1.5 * usual * c->real) f.note = [@"Mostly " stringByAppendingString:InPart((YTMUDayPart)favourite)];
            else if (!few && !feel && (since = MoreSince(c.times, all.times, now)) > 0) {
                NSDateFormatter *month = [NSDateFormatter new];
                month.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
                month.timeZone = [NSTimeZone defaultTimeZone];
                month.dateFormat = @"MMMM";
                f.note = now - since < kMonth ? @"More of it this month" : [@"More since " stringByAppendingString:[month stringFromDate:[NSDate dateWithTimeIntervalSince1970:since]]];
            }
        }
        [facts addObject:f];
    }
    [facts sortUsingComparator:^NSComparisonResult(YTMUTasteFact *a, YTMUTasteFact *b) {
        BOOL x = [a.key hasPrefix:@"f:"], y = [b.key hasPrefix:@"f:"];
        if (x != y) return x ? NSOrderedDescending : NSOrderedAscending;
        if (a.share != b.share) return a.share > b.share ? NSOrderedAscending : NSOrderedDescending;
        return [a.key compare:b.key];
    }];
    return facts;
}

@end
