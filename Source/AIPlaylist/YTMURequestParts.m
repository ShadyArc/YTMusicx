#import "YTMURequestParts.h"
#import "YTMUTextMatching.h"

@implementation YTMURequestPart
@end

static YTMURequestPart *Part(NSString *text, double share) {
    YTMURequestPart *p = [YTMURequestPart new];
    p.text = text; p.share = share; p.energy = -1;
    return p;
}

// Where a phrase inside a request ends.
static NSString *const kStop = @"(?=\\s*(?:,|;|:|\\.(?:\\s|$)|!|\\?|\\bbut\\b|\\bno\\b|\\bnot\\b|\\bnothing\\b|\\bwithout\\b|\\bfor\\b|\\bfrom\\s+(?:my|the)\\b|\\bstart|\\bplease\\b|\\bexcept\\b|$))";

#pragma mark - Length

// "45 min", "2 hours", "an hour and a half", "3 and a half hours", "1h 30m", "a couple of hours".
static NSInteger MinutesIn(NSString *t, NSMutableArray<NSValue *> *ranges) {
    NSInteger total = 0;
    NSMutableString *left = [t mutableCopy];
    NSString *notLength = @"(?<!last )(?<!past )(?<!previous )(?<!under )(?<!over )(?<!than )(?<!every )(?<!first )(?<!in )";
    NSArray *patterns = @[
        @[@"\\b(\\d{1,2})\\s+and\\s+an?\\s+(half|quarter)\\s*-?\\s*(?:hours?|hrs?)\\b", @0],
        @[@"\\b(\\d{1,2}(?:\\.\\d+)?|an?)\\s*(?:hours?|hrs?|h)\\s+and\\s+(?:a\\s+)?(half|quarter)\\b", @0],
        @[@"\\b(\\d{1,2})\\s*(?:hours?|hrs?|h)\\s*(?:and\\s+)?(\\d{1,2})\\s*(?:minutes?|mins?|m)?\\b(?!\\s*(?:songs?|tracks?|bpm|to\\b|-))", @1],
        @[@"\\b(half)\\s+(?:an?\\s+)?hour\\b", @2],
        @[@"\\b(\\d{1,2}(?:\\.\\d+)?|an?|a\\s+couple(?:\\s+of)?|a\\s+few|few)\\s*-?\\s*(?:hours?|hrs?|h)(?:\\s+(?:long|worth))?\\b", @3],
        @[@"\\b(\\d{1,3})\\s*-?\\s*(?:minutes?|mins?)(?:\\s+(?:long|worth))?\\b(?!\\s+(?:songs?|tracks?)\\b)", @4]];
    for (NSArray *p in patterns) {
        for (NSTextCheckingResult *m in AllMatches([notLength stringByAppendingString:p[0]], [left copy])) {
            NSString *a = Group(m, 1, left).lowercaseString;
            double n = [a hasPrefix:@"a couple"] ? 2 : [a hasSuffix:@"few"] ? 3 : [a hasPrefix:@"a"] ? 1 : a.doubleValue, minutes = 0;
            switch ([p[1] integerValue]) {
                case 0: minutes = n * 60 + ([Group(m, 2, left) isEqualToString:@"half"] ? 30 : 15); break;
                case 1: minutes = n * 60 + Group(m, 2, left).integerValue; break;
                case 2: minutes = 30; break;
                case 3: minutes = n * 60; break;
                default: minutes = n; break;
            }
            if (minutes < 1) continue;
            total += (NSInteger)lround(minutes);
            [ranges addObject:[NSValue valueWithRange:m.range]];
            Blank(left, m.range);
        }
    }
    return MIN(total, 24 * 60);
}

// How long each song may be: "no songs over 6 minutes", "tracks under 3:30", "max 4 min each".
// "A playlist under 40 minutes" is about all of it.
static double SecondsOf(NSTextCheckingResult *m, NSUInteger i, NSString *t) {
    double minutes = Group(m, i, t).doubleValue, seconds = Group(m, i + 1, t).doubleValue;
    if (Group(m, i + 2, t)) minutes += 0.5;
    return minutes * 60 + seconds;
}

static BOOL EachIn(NSMutableString *t, NSInteger *most, NSInteger *least) {
    NSString *n = @"(1[0-5]|[1-9](?:\\.\\d+)?)(?::([0-5]\\d)\\b)?(\\s+and\\s+a\\s+half)?(?:\\s*-?\\s*(?:minutes?|mins?|m\\b)|(?<=:\\d\\d))(?:\\s+(?:long|in\\s+length))?";
    NSString *each = @"(?:\\s+(?:each|per\\s+(?:song|track)|(?:for\\s+)?(?:every|each|a|any|one)\\s+(?:song|track)))";
    NSString *over = @"(?:over|above|longer\\s+than|more\\s+than|beyond|past|exceeding)", *under = @"(?:under|below|shorter\\s+than|less\\s+than)";
    NSString *atMost = [NSString stringWithFormat:@"(?:%@|at\\s+most|up\\s+to|max(?:imum)?(?:\\s+of)?|(?:no|not)\\s+(?:longer|more)\\s+than|(?:no|not)\\s+(?:over|above))", under];
    NSString *songs = @"(?:songs?|tracks?|ones?|tunes?)\\s+(?:(?:that|which)\\s+)?(?:(?:are|is|'?s|should\\s+be|must\\s+be|to\\s+be)\\s+)?";
    NSString *no = @"\\b(?:no|nothing|none|never|not|without|avoid|skip|remove|exclude|don'?t\\s+(?:want|play|add|include)|do\\s+not\\s+(?:want|play|add|include))\\s+(?:(?:play|add|any|anything|songs?|tracks?|ones?|that|that'?s|which|are|is)\\s+)*";
    NSString *please = @"(?:\\s+please)?";
    NSArray *ways = @[ // what's ruled out first: "no songs over" holds "songs over"
        @[[NSString stringWithFormat:@"%@%@\\s+%@%@?%@", no, over, n, each, please], @YES],
        @[[NSString stringWithFormat:@"%@%@\\s+%@%@?%@", no, under, n, each, please], @NO],
        @[[NSString stringWithFormat:@"\\b(?:(?:only|keep|each|every|all)\\s+)*(?:the\\s+)?%@(?:%@)\\s+%@%@?%@", songs, atMost, n, each, please], @YES],
        @[[NSString stringWithFormat:@"\\b(?:(?:only|each|every|all)\\s+)*(?:the\\s+)?%@(?:%@|at\\s+least)\\s+%@%@?%@", songs, over, n, each, please], @NO],
        @[[NSString stringWithFormat:@"\\b(?:%@)\\s+%@%@%@", atMost, n, each, please], @YES],
        @[[NSString stringWithFormat:@"\\b(?:%@|at\\s+least)\\s+%@%@%@", over, n, each, please], @NO]];
    BOOL any = NO;
    for (NSArray *w in ways) {
        NSTextCheckingResult *m = FirstMatch(w[0], t);
        if (!m) continue;
        NSInteger seconds = (NSInteger)lround(SecondsOf(m, 1, t));
        if ([w[1] boolValue]) *most = seconds; else *least = seconds;
        // "5 songs over 6 minutes" is still five songs; "no songs over" leaves nothing.
        NSRange gone = m.range;
        NSTextCheckingResult *noun = [w[0] hasPrefix:@"\\b(?:(?:"] ? FirstMatch(@"^(?:.*?\\s)?(?:songs?|tracks?|tunes?)\\b", [t substringWithRange:gone]) : nil;
        if (noun) gone = NSMakeRange(gone.location + noun.range.length, gone.length - noun.range.length);
        Blank(t, gone);
        any = YES;
    }
    return any;
}

#pragma mark - Shares

static const NSUInteger kMostShares = 8; // read from one request

// "tamil songs", "of it tamil", "should be english" -> "tamil", "english".
static NSString *Side(NSString *s) {
    NSString *p = Squash(s);
    NSString *lead = @"^(?:of|it|them|the|other|with|and|in|a|by|is|are|be|being|should|songs?|music|tracks?|some|few|couple|bit|little|then|just|more|playlist)\\s+";
    NSString *trail = @"\\s+(?:songs?|tracks?|music|stuff|please|too|as\\s+well|thrown\\s+in|mixed\\s+in|in\\s+(?:it|there|between)|here\\s+and\\s+there|playlist|mix)$";
    for (int i = 0; i < 6; i++) {
        NSString *was = p;
        p = Trim([p stringByReplacingOccurrencesOfString:lead withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)]);
        // "songs i know" and "new songs" mean something with the word in them.
        if (!Matches(p, @"\\b(?:new|old|my|sad|happy|slow|fast|love)\\s+(?:songs?|music|stuff|tracks?)$"))
            p = Trim([p stringByReplacingOccurrencesOfString:trail withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)]);
        if ([p isEqualToString:was]) break;
    }
    return p;
}

static NSArray<YTMURequestPart *> *SharesIn(NSMutableString *t, YTMUPhraseSays (^means)(NSString *), NSInteger *count) {
    NSString *some = @"(?:a\\s+few|some|a\\s+couple(?:\\s+of)?|a\\s+bit\\s+of|a\\s+little(?:\\s+bit\\s+of)?|a\\s+touch\\s+of|a\\s+sprinkle\\s+of|occasional)";
    NSString *part = @"((?<!first )(?<!second )(?<!last )half|\\d{1,3}\\s*(?:%|percent)|(?:a|1|one)\\s+(?:third|quarter|half)|(?:2|two)\\s+thirds|(?:3|three)\\s+quarters)";
    NSString *next = @"\\s*(?:,|;|\\band\\b|&|/|\\bthen\\b|\\bwith\\b)*\\s*(?:the\\s+other\\s+)?";
    double (^amount)(NSString *) = ^double(NSString *s) {
        s = s.lowercaseString;
        if (Matches(s, @"%|percent")) return MIN(100, s.integerValue) / 100.0;
        if (Matches(s, @"(?:2|two)\\s+thirds")) return 2 / 3.0;
        if (Matches(s, @"third")) return 1 / 3.0;
        if (Matches(s, @"(?:3|three)\\s+quarters")) return 0.75;
        return Matches(s, @"quarter") ? 0.25 : 0.5;
    };
    NSArray<YTMURequestPart *> *(^checked)(NSTextCheckingResult *, NSArray *) = ^NSArray *(NSTextCheckingResult *m, NSArray<YTMURequestPart *> *parts) {
        double sum = 0;
        for (YTMURequestPart *p in parts) {
            if (!p.text.length || p.share <= 0 || !means(p.text)) return nil;
            sum += p.share;
        }
        if (parts.count < 2 || sum < 0.5 || sum > 1.35) return nil;
        for (YTMURequestPart *p in parts) p.share /= sum;
        Blank(t, m.range);
        return parts;
    };
    NSTextCheckingResult *m;
    NSArray *found;

    // "half X half Y", "70% X 30% Y", "a quarter W, a quarter X, a quarter Y, a quarter Z", "80% X and the rest Y"
    NSString *rest = [NSString stringWithFormat:@"(?:%@|(?:the\\s+)?rest)", part];
    for (NSUInteger n = MIN(kMostShares, AllMatches([@"\\b" stringByAppendingString:rest], t).count); n >= 2; n--) {
        NSMutableString *all = [NSMutableString stringWithString:@"\\b"];
        for (NSUInteger i = 0; i < n; i++) {
            if (i) [all appendFormat:@"%@\\b", next];
            [all appendFormat:@"%@\\s+(.+?)", i + 1 < n ? part : rest];
        }
        if (!(m = FirstMatch([all stringByAppendingString:kStop], t))) continue;
        NSMutableArray<YTMURequestPart *> *parts = [NSMutableArray array];
        double left = 1;
        for (NSUInteger i = 0; i < n; i++) {
            NSString *said = Group(m, 2 * i + 1, t);
            double share = said ? amount(said) : left;
            left -= share;
            [parts addObject:Part(Side(Group(m, 2 * i + 2, t)), share)];
        }
        if ((found = checked(m, parts))) return found;
    }
    // "60/40 X and Y"
    m = FirstMatch([NSString stringWithFormat:@"\\b(\\d{2})\\s*[/:-]\\s*(\\d{2})\\s+(?:split\\s+|mix\\s+)?(?:of\\s+|between\\s+)?(.+?)\\s*(?:\\band\\b|&|/|,)\\s*(.+?)%@", kStop], t);
    if (m && Group(m, 1, t).integerValue + Group(m, 2, t).integerValue == 100
        && (found = checked(m, @[Part(Side(Group(m, 3, t)), Group(m, 1, t).integerValue / 100.0), Part(Side(Group(m, 4, t)), Group(m, 2, t).integerValue / 100.0)]))) return found;
    // "50/50 X and Y", "X and Y 50/50", "an even mix of X and Y"
    NSString *even = @"(?:50\\s*[/-]\\s*50|(?:an?\\s+)?(?:even|equal)\\s+(?:mix|split|amounts?|parts?)(?:\\s+of)?|equally)";
    m = FirstMatch([NSString stringWithFormat:@"\\b%@\\s+(?:of\\s+|between\\s+)?(.+?)\\s*(?:\\band\\b|&|/|,)\\s*(.+?)%@", even, kStop], t);
    if (m && (found = checked(m, @[Part(Side(Group(m, 1, t)), 0.5), Part(Side(Group(m, 2, t)), 0.5)]))) return found;
    m = FirstMatch([NSString stringWithFormat:@"(\\S+(?:\\s+\\S+)?)\\s*(?:\\band\\b|&|/)\\s*(\\S+(?:\\s+\\S+)?)\\s*,?\\s*%@", even], t);
    if (m && (found = checked(m, @[Part(Side(Group(m, 1, t)), 0.5), Part(Side(Group(m, 2, t)), 0.5)]))) return found;
    // "mostly X with a few Y", "mainly X, some Y"
    m = FirstMatch([NSString stringWithFormat:@"\\b(?:mostly|mainly|primarily|largely|majority)\\s+(.+?)\\s*(?:\\bwith\\b|\\band\\b|,|\\bplus\\b|\\bbut\\b)*\\s*\\b%@\\s+(.+?)%@", some, kStop], t);
    if (m && (found = checked(m, @[Part(Side(Group(m, 1, t)), 0.75), Part(Side(Group(m, 2, t)), 0.25)]))) return found;
    // "10 X songs and 5 Y songs"
    NSString *numbered = @"\\b(\\d{1,2})\\s+((?:(?!\\d)[^\\s,;]+\\s+){0,4}?)(?:songs?|tracks?|ones|bangers|hits)?(?=\\s*(?:,|;|\\band\\b|&|\\bplus\\b|$|\\bthen\\b|\\d{1,2}\\s+\\p{L}))";
    NSArray<NSTextCheckingResult *> *all = AllMatches(numbered, t);
    if (all.count >= 2) {
        NSMutableArray *parts = [NSMutableArray array];
        NSInteger sum = 0;
        for (NSTextCheckingResult *n in all) { YTMURequestPart *p = Part(Side(Group(n, 2, t)), Group(n, 1, t).integerValue); sum += (NSInteger)p.share; [parts addObject:p]; }
        // "30 songs, 10 english 10 tamil 10 hindi": the first is all of them.
        YTMURequestPart *first = parts.firstObject;
        if (!first.text.length && (NSInteger)first.share == sum - (NSInteger)first.share && parts.count > 2) { sum -= (NSInteger)first.share; [parts removeObjectAtIndex:0]; }
        BOOL ok = sum > 0 && sum <= 100;
        for (YTMURequestPart *p in parts) { p.share /= MAX(1, sum); if (!p.text.length || !means(p.text)) ok = NO; }
        if (ok) {
            for (NSTextCheckingResult *n in all) Blank(t, n.range);
            *count = sum;
            return parts;
        }
    }
    // "tamil songs with a few hindi ones"
    m = FirstMatch([NSString stringWithFormat:@"(\\S+(?:\\s+(?:songs?|music|stuff))?)\\s*(?:,\\s*)?\\bwith\\s+%@\\s+(.+?)(?:\\s+ones)?%@", some, kStop], t);
    // "Cleaning with some old r&b" is r&b for cleaning, not a mix of the two.
    if (m && means(Side(Group(m, 1, t))) == means(Side(Group(m, 2, t)))
        && (found = checked(m, @[Part(Side(Group(m, 1, t)), 0.75), Part(Side(Group(m, 2, t)), 0.25)]))) return found;
    return @[];
}

#pragma mark - Stages

typedef NS_ENUM(NSInteger, Place) { PlaceNone, PlaceStart, PlaceWarm, PlaceMiddle, PlacePeak, PlaceBuild, PlaceEnd, PlaceCool };

// Where in the playlist a clause belongs. *what gets the rest of it.
static Place PlaceOf(NSString *clause, NSString **what) {
    NSString *amount = @"(?:\\s+(?:the\\s+)?(?:first\\s+|last\\s+)?\\d{1,3}\\s*(?:minutes?|mins?|hours?|songs?|tracks?))?";
    NSString *glue = @"(?:\\s+(?:off|out|it|me|up|us|things|the\\s+(?:playlist|mix)|very|really|with|at|on|by|in|as|being|some))*";
    NSArray *kinds = @[
        @[@(PlaceWarm), @"\\bwarm(?:s|ing)?[\\s-]?up\\b(?:\\s+(?:with|to))?"],
        @[@(PlaceCool), @"\\b(?:cool(?:s|ing)?(?:\\s+(?:it|me|us|things))?[\\s-]?(?:down|off)|wind(?:s|ing)?(?:\\s+(?:it|me|us|things))?[\\s-]?down|com(?:es?|ing)\\s+(?:back\\s+)?down|(slower|calmer|softer|quieter|gentler)\\s+and\\s+\\1|(?:slow|calm|chill|mellow)(?:s|ing)?(?:\\s+(?:it|things))?\\s+(?:back\\s+)?down|bring(?:s|ing)?\\s+(?:it|me|us|things)\\s+(?:back\\s+)?down)\\b"],
        @[@(PlaceStart), [NSString stringWithFormat:@"^\\s*(?:it\\s+|i\\s+want\\s+(?:it\\s+)?(?:to\\s+)?)?(?:start(?:s|ing)?|begin(?:s|ning)?|open(?:s|ing)?|kick(?:s|ing)?\\s+off)%@%@\\b|\\b(?:at\\s+the\\s+(?:start|beginning)|in\\s+the\\s+beginning|to\\s+(?:start|begin)(?:\\s+with)?|at\\s+first)\\b|^\\s*first\\b(?:\\s+(?:half|part)|\\s+\\d{1,3}\\s*\\w+)?(?:\\s+(?:is|should\\s+be))?", glue, amount]],
        @[@(PlacePeak), @"\\bpeak(?:s|ing)?(?:\\s+(?:with|at))?\\b|\\bclimax\\b|\\bmain\\s+(?:set|part|workout|event|bit|section)\\b"],
        @[@(PlaceMiddle), @"\\b(?:in|by|around|towards?|for)\\s+the\\s+middle(?:\\s+part)?\\b|\\bhalf\\s?way(?:\\s+through)?\\b|\\bmid(?:dle)?\\s?way\\b"],
        @[@(PlaceEnd), [NSString stringWithFormat:@"^\\s*(?:it\\s+)?(?:end(?:s|ing)?|finish(?:es|ing)?|clos(?:es?|ing)|wrap(?:s|ping)?\\s+up|finally)%@%@\\b|\\b(?:at|towards?|near|by|for|in)\\s+the\\s+(?:very\\s+)?end\\b|\\bto\\s+(?:finish|end)(?:\\s+(?:off|with))?\\b|^\\s*(?:the\\s+)?(?:last|second|other|final)\\s+(?:half|part|\\d{1,3}\\s*\\w+)(?:\\s+(?:is|should\\s+be))?", glue, amount]],
        @[@(PlaceBuild), @"\\b(?:slowly\\s+|gradually\\s+|progressively\\s+|steadily\\s+)?(?:build(?:s|ing)?(?:\\s+up)?|ramp(?:s|ing)?(?:\\s+(?:it\\s+)?up)?|work(?:s|ing)?\\s+(?:its\\s+way\\s+|my\\s+way\\s+)?up|(?:gets?|getting|grow(?:s|ing)?|becom(?:es?|ing)|turn(?:s|ing)?|go(?:es|ing)?)(?=\\s+(?:slowly|gradually|progressively|more|faster|harder|louder|into|crazier|hyper)))(?:\\s+(?:in)?to(?:wards)?|\\s+into)?\\b|\\b(faster|louder|harder|crazier|wilder|hyper|bigger|heavier)\\s+and\\s+\\1\\b|\\bmore\\s+and\\s+more\\s+(?:intense|energetic|hyped?|upbeat)\\b"]];
    for (NSArray *k in kinds) {
        NSMutableString *s = [clause mutableCopy];
        if (!BlankAll(s, k[1])) continue;
        // "go crazy in the middle, at the end": only one place counts, the words of the others go too.
        for (NSArray *o in kinds) if (o != k && ([o[0] integerValue] == PlaceEnd || [o[0] integerValue] == PlaceMiddle || [o[0] integerValue] == PlaceStart)) BlankAll(s, o[1]);
        if (what) *what = Squash(s);
        return [k[0] integerValue];
    }
    if (what) *what = Squash(clause);
    return PlaceNone;
}

static NSArray<YTMURequestPart *> *StagesIn(NSMutableString *t, YTMUPhraseSays (^means)(NSString *)) {
    // Clauses, and whether each one follows another in time ("then", "followed by").
    NSString *split = @"([,;:!?]|\\.(?=\\s|$))|\\b(?:and\\s+)?(then|after\\s+that|afterwards|followed\\s+by|before(?=\\s+(?:cooling|winding|slowing|calming|ending|finishing)))\\b"
                      @"|\\band\\s+(?=(?:slowly\\s+|gradually\\s+)?(?:end|finish|cool|wind|slow\\s+(?:it\\s+)?down|calm\\s+(?:it\\s+)?down|build|clos|ramp|peak|work\\w*\\s+up|get(?:s|ting)?\\s))"
                      @"|\\b(?:that|which)\\s+(?=(?:slowly\\s+|gradually\\s+|progressively\\s+)?(?:start|begin|build|end|wind|slow|cool|ramp|peak|get)s?\\b)"
                      @"|\\bwith\\s+an?\\s+(?=(?:cool|warm|slow\\s+start|big\\s+finish|calm\\s+end))|\\bto\\s+(?=(?:finish|end)\\b)";
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    NSMutableArray<NSNumber *> *follows = [NSMutableArray array];
    NSUInteger from = 0;
    BOOL after = NO;
    NSArray *cuts = AllMatches(split, t);
    for (NSUInteger i = 0; i <= cuts.count; i++) {
        NSRange cut = i < cuts.count ? [cuts[i] range] : NSMakeRange(t.length, 0);
        NSRange r = NSMakeRange(from, cut.location - from);
        if (Trim([t substringWithRange:r]).length) { [ranges addObject:[NSValue valueWithRange:r]]; [follows addObject:@(after)]; after = NO; }
        if (i < cuts.count && Group(cuts[i], 2, t)) after = YES;
        from = NSMaxRange(cut);
    }

    NSMutableArray<YTMURequestPart *> *stages = [NSMutableArray array];
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    NSMutableArray<NSValue *> *used = [NSMutableArray array];
    BOOL sawPlace = NO;
    NSUInteger timed = 0;
    for (NSValue *v in ranges) if (MinutesIn([t substringWithRange:v.rangeValue], [NSMutableArray array])) timed++;
    for (NSUInteger i = 0; i < ranges.count; i++) {
        NSRange r = [ranges[i] rangeValue];
        NSString *clause = [t substringWithRange:r], *what = nil;
        Place place = PlaceOf(clause, &what);
        BOOL then = [follows[i] boolValue], thenNext = i + 1 < ranges.count && [follows[i + 1] boolValue];
        // "10 min warm up, 20 min sprint, 10 min cooldown": every part says how long it is.
        BOOL inList = timed >= 3 && MinutesIn(clause, [NSMutableArray array]) > 0;
        // "Warm up, sprint, cool down": a few words between two parts are a part too.
        if (place == PlaceNone && !inList && i && i + 1 < ranges.count && [Squash(clause) componentsSeparatedByString:@" "].count <= 3 && !Matches(clause, @"\\b(?:songs?|music|only|no|not|all|playlist|mix)\\b")) {
            Place before = PlaceOf([t substringWithRange:[ranges[i - 1] rangeValue]], NULL), next = PlaceOf([t substringWithRange:[ranges[i + 1] rangeValue]], NULL);
            inList = (before == PlaceWarm || before == PlaceStart) && (next == PlaceCool || next == PlaceEnd);
        }
        if (place == PlaceNone && !then && !thenNext && !inList) continue;
        NSMutableArray *spans = [NSMutableArray array];
        NSInteger minutes = place != PlaceNone || then || inList ? MinutesIn(what, spans) : 0;
        if (minutes) {
            NSMutableString *w = [what mutableCopy];
            for (NSValue *v in spans) Blank(w, v.rangeValue);
            what = [Squash(w) stringByReplacingOccurrencesOfString:@"\\s+(?:for|of|the\\s+first|the\\s+last)$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, Squash(w).length)];
        }
        what = Squash([what stringByReplacingOccurrencesOfString:@"^(?:with|to|for|a|an|some|it|be|is|by|on|of|and)\\s+|\\s+(?:for|with|and|a)$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, what.length)]);
        YTMURequestPart *p = Part(what, 0);
        p.minutes = minutes;
        p.energy = place == PlaceWarm ? 0.4 : place == PlaceCool ? 0.22 : place == PlacePeak ? 0.92 : place == PlaceBuild ? 0.82 : -1;
        if (p.energy < 0 && !means(what)) continue;
        if (place != PlaceNone) sawPlace = YES;
        [stages addObject:p]; [places addObject:@(place)]; [used addObject:ranges[i]];
    }
    // "A party that winds down at the end": what comes before is the first part.
    if (stages.count == 1 && sawPlace && ([places[0] integerValue] == PlaceEnd || [places[0] integerValue] == PlaceCool || [places[0] integerValue] == PlaceBuild)) {
        for (NSValue *v in ranges) {
            if (v.rangeValue.location >= [used[0] rangeValue].location) break;
            NSString *what = Squash([t substringWithRange:v.rangeValue]);
            if (!means(what)) continue;
            [stages insertObject:Part(what, 0) atIndex:0]; [places insertObject:@(PlaceNone) atIndex:0]; // its words stay in the request
            break;
        }
    }
    if (stages.count < 2 || stages.count > 6 || (!sawPlace && stages.count < 2)) return @[];

    // How long each part is: as said, otherwise a peak and the main part get more.
    double sum = 0;
    for (NSUInteger i = 0; i < stages.count; i++) {
        Place place = [places[i] integerValue];
        double w = place == PlaceWarm || place == PlaceStart ? 1 : place == PlaceEnd || place == PlaceCool ? 1 : place == PlaceMiddle || place == PlacePeak ? 2 : 2;
        stages[i].share = w; sum += w;
    }
    for (YTMURequestPart *p in stages) p.share /= sum;
    for (NSValue *v in used) Blank(t, v.rangeValue);
    return stages;
}

#pragma mark - Everything

@implementation YTMURequestParts

+ (NSString *)digitized:(NSString *)text {
    NSMutableString *s = [text ?: @"" mutableCopy];
    NSDictionary *units = @{@"one": @1, @"two": @2, @"three": @3, @"four": @4, @"five": @5, @"six": @6, @"seven": @7, @"eight": @8, @"nine": @9};
    NSDictionary *tens = @{@"twenty": @20, @"thirty": @30, @"forty": @40, @"fifty": @50, @"sixty": @60, @"seventy": @70, @"eighty": @80, @"ninety": @90};
    NSDictionary *teens = @{@"ten": @10, @"eleven": @11, @"twelve": @12, @"thirteen": @13, @"fourteen": @14, @"fifteen": @15,
                            @"sixteen": @16, @"seventeen": @17, @"eighteen": @18, @"nineteen": @19};
    ReplaceAll(s, @"\\b(?:a|one)\\s+hundred\\b|\\bhundred\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) { return @"100"; });
    ReplaceAll(s, @"\\b(?:(a|one|two|three|four)\\s+)?dozens?\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *k = Group(m, 1, src).lowercaseString;
        NSInteger mul = !k.length || [k isEqualToString:@"a"] || [k isEqualToString:@"one"] ? 1 : [units[k] integerValue];
        return [@(12 * MAX(1, mul)) stringValue];
    });
    ReplaceAll(s, @"\\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[\\s-]+(one|two|three|four|five|six|seven|eight|nine))?\\b",
               ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *unit = Group(m, 2, src).lowercaseString ?: @"";
        return [@([tens[Group(m, 1, src).lowercaseString] integerValue] + [units[unit] integerValue]) stringValue];
    });
    ReplaceAll(s, @"\\b(ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        return [teens[Group(m, 1, src).lowercaseString] stringValue];
    });
    ReplaceAll(s, @"\\b(two|three|four|five|six|seven|eight|nine)\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        return [units[Group(m, 1, src).lowercaseString] stringValue];
    });
    ReplaceAll(s, @"\\bone\\s+(songs?|tracks?|hours?|and\\s+an?\\s+(?:half|quarter)\\s+hours?)\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        return [@"1 " stringByAppendingString:Group(m, 1, src)];
    });
    return s;
}

+ (BOOL)eachIn:(NSMutableString *)text most:(NSInteger *)most least:(NSInteger *)least { return EachIn(text, most, least); }

+ (NSInteger)minutesIn:(NSString *)text {
    return MinutesIn([self digitized:text].lowercaseString, [NSMutableArray array]);
}

+ (instancetype)partsOf:(NSString *)text means:(YTMUPhraseSays (^)(NSString *))means {
    YTMURequestParts *p = [YTMURequestParts new];
    NSMutableString *t = [text ?: @"" mutableCopy];
    p.popularity = @""; p.themes = @[]; p.notThemes = @[]; p.shares = @[]; p.stages = @[];

    // How many by one artist: "no more than one per artist", "every song by a different artist".
    NSString *perArtist = @"(?:\\b(?:only|just|max(?:imum)?(?:\\s+of)?|at\\s+most|(?:no|not)\\s+more\\s+than|up\\s+to|limit(?:\\s+(?:of|to))?)\\s+)?\\b(\\d{1,2}|one|an?|a\\s+single)\\s*(?:songs?|tracks?)?\\s*(?:max\\s+)?(?:per|(?:for|from|by|of)\\s+(?:each|every)|/)\\s*(?:artist|singer|band)s?(?:\\s+(?:max|only|please))?\\b";
    NSTextCheckingResult *m = FirstMatch(perArtist, t);
    // "One song each from my favourite artists".
    if (!m) m = FirstMatch(@"\\b(?:(?:only|just)\\s+)?(\\d{1,2}|one|a\\s+single)\\s*(?:songs?|tracks?)?\\s+each\\b(?=.*\\b(?:artists?|singers?|bands?|rappers?|zq[a-z]{2}))", t);
    // "At most 2 songs by the same artist". "10 songs by one artist" is ten of them.
    if (!m) {
        NSString *who = @"(?:by|from|of|for)\\s+(?:(?:the|a|any)\\s+)?(?:same|one|1|single|any(?:\\s+one)?)\\s+(?:artist|singer|band|rapper|musician)s?\\b(?:\\s+please)?";
        m = FirstMatch([NSString stringWithFormat:@"\\b(?:only|just|max(?:imum)?(?:\\s+of)?|at\\s+most|(?:no|not|never)\\s+more\\s+than|up\\s+to|limit(?:\\s+(?:of|to))?)\\s+(\\d{1,2}|one)\\s*(?:songs?|tracks?)?\\s+%@", who], t)
         ?: FirstMatch([NSString stringWithFormat:@"\\b(\\d{1,2}|one)\\s*(?:songs?|tracks?)?\\s+(?:max(?:imum)?|at\\s+most|tops)\\s+%@", who], t);
    }
    if (m) { p.perArtist = MAX(1, Group(m, 1, t).integerValue); Blank(t, m.range); }
    else if (BlankAll(t, @"\\b(?:no|without|don'?t|do\\s+not|never|not|avoid)\\s+(?:any\\s+)?(?:repeat(?:ing|ed|s)?|double|duplicate|the\\s+same|same)\\s+(?:of\\s+)?(?:the\\s+same\\s+|same\\s+)?(?:artists?|singers?|bands?)(?:\\s+(?:twice|again|more\\s+than\\s+once))?\\b"
                         @"|\\b(?:all|each|every(?:\\s+(?:song|track|one))?)\\s+(?:songs?\\s+|one\\s+)?(?:is\\s+|are\\s+|should\\s+be\\s+)?(?:by\\s+|from\\s+)?(?:a\\s+)?different\\s+(?:artists?|singers?|bands?)\\b|\\bdifferent\\s+(?:artist|singer)\\s+(?:each|every)(?:\\s+(?:time|song))?\\b")) p.perArtist = 1;

    NSInteger longest = 0, shortest = 0;
    EachIn(t, &longest, &shortest);
    p.maxSeconds = longest; p.minSeconds = shortest;

    // "Start with a song I know": one song, not a part of the list.
    NSString *known = @"(?:(?:a|an|some|the|one|with)\\s+)*(?:(?:songs?|tracks?|one|something|music)\\s+(?:that\\s+|which\\s+)?i(?:'?ve)?\\s+(?:already\\s+|really\\s+|always\\s+)*(?:know|love|like|heard|play(?:ed)?)(?:\\s+(?:already|well|by\\s+heart|before|a\\s+lot|it))*|(?:(?:one|some)\\s+)?(?:of\\s+)?my\\s+(?:own\\s+)?(?:favou?rites?|faves?|favs?)(?:\\s+(?:songs?|tracks?))?|(?:familiar|well[- ]known)\\s+(?:song|track|one))";
    p.startKnown = BlankAll(t, [NSString stringWithFormat:@"\\b(?:(?:and|but|always|please|also|then|to)\\s+)*(?:start|begin|open|kick)(?:s|ing)?(?:\\s+(?:it|off|out|the\\s+(?:playlist|mix|list)))*\\s+with\\s+%@\\b(?!\\s+(?:then|and\\s+then|before|followed))", known])
                 | BlankAll(t, [NSString stringWithFormat:@"\\b(?:the\\s+)?(?:first|opening)\\s+(?:song|track|one)\\s+(?:(?:should|must|has\\s+to|needs\\s+to|to)\\s+)?(?:always\\s+)?(?:be|is|being)\\s+%@\\b", known]);

    // Songs they used to play.
    p.forgotten = BlankAll(t, @"\\b(?:that\\s+)?(?:i\\s+|i'?ve\\s+)?(?:have\\s*n[o']?t|haven'?t|didn'?t|not|never)\\s+(?:been\\s+)?(?:play(?:ed|ing)?|listen(?:ed|ing)?(?:\\s+to)?|heard|hear|touched)\\b[^,;]{0,20}?\\b(?:in\\s+(?:an?\\s+|a\\s+very\\s+|the\\s+last\\s+)?(?:ages?|while|long(?:\\s+(?:time|while))?|years?|months?|weeks?|minute|forever|\\d+\\s+\\w+)|for\\s+(?:an?\\s+)?(?:ages|while|long(?:\\s+time)?|years|months|weeks)|lately|recently|since\\s+\\w+)\\b"
                              @"|\\b(?:that\\s+)?(?:i\\s+|i'?ve\\s+)?(?:probably\\s+)?forg[eo]t(?:ten)?(?:\\s+(?:about|existed|i\\s+(?:liked?|loved?|had)))?\\b|\\b(?:that\\s+)?i\\s+used\\s+to\\s+(?:love|like|listen(?:\\s+to)?|play|blast|be\\s+(?:obsessed\\s+with|into))\\b|\\brediscover\\w*\\b|\\bold\\s+favou?rites\\b");

    // "10 hidden gems", "5 remixes": how many, before those words are taken as something else.
    NSInteger kinds = FirstInt([self digitized:t], @"\\b(\\d{1,3})\\s+(?:(?!(?:hours?|hrs?|minutes?|mins?|bpm|years?|percent|to|or|and|of|songs?|tracks?)\\b)[\\p{L}\\p{M}\\p{N}&'’\\-]+\\s+){0,4}?(?:gems|(?:deep\\s?-?)?cuts|b\\s?-?sides|(?:crowd\\s?-?)?pleasers|(?:chart\\s?-?)?toppers|remixes|covers|versions|favou?rites|faves|bangers|hits)\\b", 1);

    // Hits or hidden gems. "My top songs" are theirs, not hits.
    ReplaceAll(t, @"\\b(?:every(?:one|body)|we(?:\\s+all)?|all\\s+of\\s+us|people)\\s+(?:can|could|will|would)?\\s*sing(?:\\s+along)?(?:\\s+to)?\\b", ^NSString *(NSTextCheckingResult *a, NSString *src) { return @"iconic singalong"; });
    if (BlankAll(t, @"\\b(?:underrated|under\\s?-?the\\s?-?radar|hidden\\s+gems?|(?:that\\s+)?(?:nobody|no\\s*one|not\\s+many(?:\\s+people)?|few\\s+people|barely\\s+anyone)\\s+(?:really\\s+)?(?:knows?|heard|listens?|remembers?|talks?|plays?)(?:\\s+(?:of|about|to))?|deep\\s?-?cuts?|(?:lesser|less|little)\\s?-?\\s?(?:known|popular|famous)|obscure|b\\s?-?sides?|slept\\s?-?on|underground|(?:not|nothing|no|non)\\s?-?\\s?(?:too\\s+|so\\s+|the\\s+|that\\s+|very\\s+|overly\\s+)?(?:popular|mainstream|famous|well\\s?-?known|overplayed|basic)(?:\\s+(?:ones|songs|stuff|hits))?|niche|undiscovered)\\b"
                    @"|\\bunknown(?=\\s+(?:artists?|songs?|bands?|singers?|stuff|tracks?))")) p.popularity = @"hidden";
    else if (!Matches(t, @"\\bmy\\s+(?:all[- ]time\\s+)?(?:top|biggest|most)\\b")
             && BlankAll(t, @"\\b(?:the\\s+)?(?:biggest|greatest|smash|chart|number\\s+(?:one|1)|#1)\\s+(?:\\w+\\s+)?hits?\\b|\\b(?:super\\s+)?(?:popular|famous|well\\s?-?known|mainstream|iconic|viral|trending)\\b|\\b(?:that\\s+)?(?:every(?:one|body)(?:'?s)?|we\\s+all|all\\s+of\\s+us)\\s+(?:knows?|sings?|loves?|can\\s+sing(?:\\s+along(?:\\s+to)?)?|heard|will\\s+know)\\b|\\bcrowd\\s?-?pleasers?\\b|\\bchart\\s?-?toppers?\\b|\\bmost\\s+streamed\\b|\\bbillboard(?:\\s+hot\\s+100)?\\b|\\btop\\s+charts?\\b|\\bhits\\b(?!\\s+(?:different|hard|me))"))
        p.popularity = @"hits";
    else if (Matches(t, @"\\b(?:top|best|greatest)\\s+\\d{1,3}\\b|\\b(?:the\\s+)?(?:very\\s+)?best\\s+of\\s+(?!my\\b|both\\b|luck\\b)|(?<!my )\\b(?:top|best|greatest)\\s+(?:[^\\s,;]+\\s+){0,3}(?:songs?|tracks?|anthems?|tunes|music)\\b") && !Matches(t, @"\\bmy\\s+(?:top|best)\\b")) p.popularity = @"hits";

    NSInteger count = 0;
    p.shares = SharesIn(t, means, &count);
    p.count = count ?: MIN(100, kinds);
    p.stages = StagesIn(t, means);

    NSMutableArray<NSValue *> *spans = [NSMutableArray array];
    p.minutes = MinutesIn(t, spans);
    for (NSValue *v in spans) Blank(t, v.rangeValue);
    // Parts that say how long they are.
    double given = 0, weights = 0;
    for (YTMURequestPart *s in p.stages) { given += s.minutes; if (!s.minutes) weights += s.share; }
    if (given > 0 && !p.minutes && weights == 0) p.minutes = (NSInteger)given;
    if (given > 0 && p.minutes > given && weights > 0) for (YTMURequestPart *s in p.stages) s.share = s.minutes ? s.minutes / (double)p.minutes : (p.minutes - given) / p.minutes * s.share / weights;
    else if (given > 0 && weights == 0) for (YTMURequestPart *s in p.stages) s.share = s.minutes / given;

    // What the songs are about. The words stay: "about missing someone" says how it feels too.
    NSMutableArray *themes = [NSMutableArray array], *notThemes = [NSMutableArray array];
    NSMutableArray<NSValue *> *ruledOut = [NSMutableArray array];
    for (NSTextCheckingResult *a in AllMatches([@"\\b(?:songs?|music|tracks?|lyrics|something|anything|stuff|ones?|playlist|raps?|ballads?)\\s+(?:that\\s+(?:are|is|talks?|sings?)\\s+|talking\\s+|all\\s+|which\\s+are\\s+)*(?:about|(?:that\\s+|which\\s+)?(?:mention(?:s|ing)?|referenc(?:es?|ing)|name-?drop(?:s|ping)?))\\s+(?:my\\s+|the\\s+|being\\s+|how\\s+)?(.+?)" stringByAppendingString:kStop], t)) {
        NSArray *words = [Squash(Group(a, 1, t)) componentsSeparatedByString:@" "];
        NSString *theme = [[words subarrayWithRange:NSMakeRange(0, MIN(4u, words.count))] componentsJoinedByString:@" "];
        // "No songs about breakups" isn't about breakups, nor says it how the others should feel.
        NSString *before = [t substringToIndex:a.range.location];
        NSRange no = [before rangeOfString:@"\\b(?:no|not|without|avoid|skip|exclude|remove|never(?:\\s+(?:play|add|include))?|(?:don'?t|do\\s+not)\\s+(?:want|play|add|include|like))(?:\\s+(?:any|more|sad|those|these|the))*\\s*$" options:NSRegularExpressionSearch];
        if (theme.length && no.location != NSNotFound) {
            [notThemes addObject:theme];
            [ruledOut addObject:[NSValue valueWithRange:NSMakeRange(no.location, NSMaxRange(a.range) - no.location)]];
        } else if (theme.length && ![themes containsObject:theme]) [themes addObject:theme];
    }
    for (NSTextCheckingResult *a in AllMatches([@"\\b(?:nothing|none|not)\\s+(?:that'?s\\s+|too\\s+)?about\\s+(?:my\\s+|the\\s+|being\\s+)?(.+?)" stringByAppendingString:kStop], t)) {
        NSArray *words = [Squash(Group(a, 1, t)) componentsSeparatedByString:@" "];
        if (words.count > 4 || ![words[0] length]) continue;
        [notThemes addObject:[words componentsJoinedByString:@" "]];
        [ruledOut addObject:[NSValue valueWithRange:a.range]];
    }
    for (NSValue *v in ruledOut) Blank(t, v.rangeValue);
    for (NSTextCheckingResult *a in AllMatches(@"\\b(?:with|that\\s+(?:have|has|say|contain)|having|have|has|containing)\\s+(?:the\\s+(?:words?|name)\\s+)?[\"“']?([^\"”,;]{2,30}?)[\"”']?\\s+in\\s+(?:the|its|their)\\s+(?:song\\s+)?(?:titles?|names?)\\b", [t copy])) {
        [themes addObject:[@"title:" stringByAppendingString:Squash(Group(a, 1, t))]];
        Blank(t, a.range);
    }
    p.themes = themes; p.notThemes = notThemes;
    p.rest = t;
    return p;
}

@end
