#import "YTMUSongCard.h"
#import "YTMUShelf.h"
#import "YTMUSongChecks.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"
#import "YTMUSongLanguage.h"

static NSString *const kNotKnown = @"Not known";
static const double kSlowest = 40, kFastest = 240;

@interface YTMUSongFact ()
@property (nonatomic, copy, readwrite) NSString *what, *name, *value;
@property (nonatomic, readwrite) BOOL known, fixed;
@end
@implementation YTMUSongFact
@end

@interface YTMUSongChoice ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, strong, readwrite) id value;
@property (nonatomic, readwrite) BOOL chosen;
@end
@implementation YTMUSongChoice
@end

static NSString *LanguageName(NSString *code) { return [YTMUVibeInterpreter languageName:code].capitalizedString; }
static NSString *BPM(double speed) { return [NSString stringWithFormat:@"%ld BPM", lround(speed)]; }

static NSString *Speed(YTMUSongFeatures *f) {
    double tempo = f.tempo;
    if (tempo <= 0) return f.speedDone ? @"No steady beat" : nil;
    if (f.fixed[YTMUFixSpeed] || !f.speedDone || f.speed <= 0) return BPM(tempo);
    return f.speedSteady >= 0.85 ? [BPM(tempo) stringByAppendingString:@", steady"] : [@"About " stringByAppendingString:BPM(tempo)];
}

static NSString *Singer(NSString *who) { return who ? @{@"female": @"A woman", @"male": @"A man", @"group": @"A group", @"none": @"Nobody"}[who] : nil; }
static NSString *WhoSings(YTMUSongFeatures *f) { return YTMUInstrumental(f) == 1 ? @"none" : YTMUSinger(f); }

NSArray<YTMUSongFact *> *YTMUSongFacts(YTMUSongFeatures *f) {
    NSMutableArray<YTMUSongFact *> *out = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSString *) = ^(NSString *what, NSString *name, NSString *value) {
        YTMUSongFact *x = [YTMUSongFact new];
        x.what = what; x.name = name; x.value = value ?: kNotKnown; x.known = value != nil; x.fixed = f.fixed[what] != nil;
        [out addObject:x];
    };
    NSString *words = YTMUWordsOf(f);
    add(YTMUFixSpeed, @"Speed", Speed(f));
    add(YTMUFixKind, @"Kind", YTMUKindName(f));
    add(YTMUFixLanguage, @"Language", [words isEqualToString:@"none"] ? @"No words" : LanguageName(words));
    add(YTMUFixFeel, @"Feel", YTMUFeltFor(f) ? YTMUCornerName(YTMUCornerOf(YTMUEnergyOf(f), YTMUValenceOf(f))) : nil);
    add(YTMUFixYear, @"Came out", f.cameOut > 0 ? [NSString stringWithFormat:@"%ld", (long)f.cameOut] : nil);
    add(YTMUFixSinger, @"Sung by", Singer(WhoSings(f)));
    return out;
}

// Under the names the stores use, so what they pick is found like what was looked up.
static NSArray<NSString *> *EveryKind(void) {
    return @[@"pop", @"rap/hip hop", @"r&b", @"rock", @"dance", @"films/games", @"alternative", @"indie", @"metal", @"punk", @"soul", @"funk", @"disco",
             @"electronic", @"house", @"techno", @"trance", @"dubstep", @"drum and bass", @"synthwave", @"trap", @"drill", @"phonk", @"lofi", @"ambient",
             @"jazz", @"blues", @"classical", @"acoustic", @"folk", @"country", @"gospel", @"reggae", @"dancehall", @"latin", @"reggaeton", @"afrobeats",
             @"amapiano", @"k-pop", @"j-pop", @"bollywood", @"sufi", @"carnatic"];
}

// What the song would be called with this kind.
static NSString *KindNamed(NSString *kind, YTMUSongFeatures *f) {
    YTMUSongFeatures *as = [YTMUSongFeatures new];
    NSMutableDictionary *fixed = [f.fixed ?: @{} mutableCopy];
    fixed[YTMUFixKind] = @[kind];
    as.fixed = fixed;
    as.language = YTMULanguageHeard(f); as.instrumental = YTMUInstrumental(f);
    return YTMUKindName(as);
}

NSArray<YTMUSongChoice *> *YTMUSongChoices(NSString *what, YTMUSongFeatures *f, NSArray<NSString *> *languages, BOOL all) {
    NSMutableArray<YTMUSongChoice *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    void (^add)(NSString *, id, BOOL) = ^(NSString *name, id value, BOOL chosen) {
        if (!name.length || [names containsObject:name]) return;
        [names addObject:name];
        YTMUSongChoice *c = [YTMUSongChoice new];
        c.name = name; c.value = value; c.chosen = chosen;
        [out addObject:c];
    };
    if ([what isEqualToString:YTMUFixSpeed]) {
        double now = f.tempo;
        for (NSNumber *k in @[@0.5, @1, @2]) {
            double v = now * k.doubleValue;
            if (v >= kSlowest && v <= kFastest) add(BPM(v), @(v), k.doubleValue == 1);
        }
    } else if ([what isEqualToString:YTMUFixKind]) {
        NSString *now = YTMUKindName(f);
        NSMutableArray<NSString *> *kinds = [NSMutableArray array];
        if (!all) {
            [kinds addObjectsFromArray:f.kinds ?: @[]];
            [kinds addObjectsFromArray:f.aiGenres ?: @[]];
            for (NSString *heard in [f.sound genreWords]) [kinds addObject:[heard componentsSeparatedByString:@" / "].lastObject];
        }
        [kinds addObjectsFromArray:EveryKind()];
        if (now && !all) for (NSString *k in kinds) if ([KindNamed(k, f) isEqualToString:now]) { add(now, @[k], YES); break; }
        for (NSString *k in kinds) {
            if (!all && out.count >= 8) break;
            NSString *name = KindNamed(k, f);
            add(name, @[k], [name isEqualToString:now]);
        }
    } else if ([what isEqualToString:YTMUFixLanguage]) {
        NSString *now = YTMUWordsOf(f);
        if (all) {
            NSDictionary<NSString *, NSString *> *every = [YTMUVocabulary languageNames];
            for (NSString *code in [every keysSortedByValueUsingSelector:@selector(compare:)]) add(LanguageName(code), code, [code isEqualToString:now]);
            return out;
        }
        if (now && ![now isEqualToString:@"none"]) add(LanguageName(now), now, YES);
        for (NSString *code in [languages ?: @[] arrayByAddingObject:@"en"]) if (out.count < 6 && ![code isEqualToString:@"none"]) add(LanguageName(code), code, NO);
        add(@"No words", @"none", [now isEqualToString:@"none"]);
    } else if ([what isEqualToString:YTMUFixFeel]) {
        double e = YTMUEnergyOf(f), v = YTMUValenceOf(f);
        BOOL felt = YTMUFeltFor(f);
        NSArray<NSArray<NSNumber *> *> *middles = @[@[@0.8, @0.25], @[@0.8, @0.8], @[@0.25, @0.25], @[@0.3, @0.75]];
        for (NSInteger c = 0; c < 4; c++) {
            BOOL now = felt && YTMUCornerOf(e, v) == c;
            add(YTMUCornerName(c), now ? @[@(e), @(v)] : middles[(NSUInteger)c], now);
        }
    } else if ([what isEqualToString:YTMUFixYear]) {
        NSMutableOrderedSet<NSNumber *> *years = [NSMutableOrderedSet orderedSet];
        for (NSNumber *y in @[@(f.cameOut), @(f.year), @(f.albumYear), @(f.aiYear)]) if (y.integerValue > 0) [years addObject:y];
        for (NSNumber *y in [years.array sortedArrayUsingSelector:@selector(compare:)]) add(y.stringValue, y, y.integerValue == f.cameOut);
    } else if ([what isEqualToString:YTMUFixSinger]) {
        NSString *now = WhoSings(f);
        for (NSString *who in @[@"female", @"male", @"group", @"none"]) add(Singer(who), who, [who isEqualToString:now]);
    }
    return out;
}

NSNumber *YTMUTypedFix(NSString *what, NSString *typed, NSInteger thisYear) {
    NSString *text = [[typed ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] stringByReplacingOccurrencesOfString:@"," withString:@"."];
    double number = 0;
    NSScanner *scanner = [NSScanner scannerWithString:text];
    if (![scanner scanDouble:&number] || !scanner.isAtEnd) return nil;
    if ([what isEqualToString:YTMUFixSpeed]) return number >= kSlowest && number <= kFastest ? @(number) : nil;
    return number == floor(number) && number >= 1900 && number <= thisYear ? @((NSInteger)number) : nil;
}

static NSString *Times(NSUInteger n) { return n == 1 ? @"once" : n == 2 ? @"twice" : [NSString stringWithFormat:@"%lu times", (unsigned long)n]; }

// "since July", "since July 2024", "this month".
static NSString *Since(NSTimeInterval since, NSTimeInterval now) {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone defaultTimeZone];
    NSDateComponents *(^of)(NSTimeInterval) = ^(NSTimeInterval t) { return [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:[NSDate dateWithTimeIntervalSince1970:t]]; };
    NSDateComponents *a = of(since), *b = of(now);
    NSInteger ago = (b.year - a.year) * 12 + b.month - a.month;
    if (ago <= 0) return @"this month";
    NSString *month = @[@"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December"][(NSUInteger)a.month - 1];
    return ago < 11 ? [@"since " stringByAppendingString:month] : [NSString stringWithFormat:@"since %@ %ld", month, (long)a.year];
}

NSString *YTMUSongStory(YTMUTrack *track, YTMUListenStats *stats, NSTimeInterval since, NSInteger mixes, NSTimeInterval now) {
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    BOOL liked = [track.source isEqualToString:@"liked"];
    if (liked) [said addObject:@"Liked."];
    NSString *when = since > 0 ? [@" " stringByAppendingString:Since(since, now)] : @"";
    NSUInteger played = stats.attended;
    if (played) {
        [said addObject:[NSString stringWithFormat:@"Played %@%@%@.", Times(played), when, stats.skips ? [@", skipped " stringByAppendingString:Times(stats.skips)] : @""]];
    } else {
        if (track.playCount || track.recentRank || track.replayRank) [said addObject:@"In your YouTube Music history."];
        else if (!stats.skips) [said addObject:@"Not played yet, as far as Musicx has seen."];
        if (stats.skips) [said addObject:[NSString stringWithFormat:@"Skipped %@%@.", Times(stats.skips), when]];
    }
    if (mixes > 0) [said addObject:[NSString stringWithFormat:@"It mixes on the beat with %ld of your songs.", (long)mixes]];
    else if (mixes == 0) [said addObject:@"None of your other songs has a beat it can mix with."];
    return [said componentsJoinedByString:@" "];
}
