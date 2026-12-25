#import "YTMUSpoken.h"
#import "YTMUArtistNames.h"
#import "YTMUTextMatching.h"

@implementation YTMUSpoken

+ (NSString *)written:(NSString *)heard {
    NSMutableString *s = [heard ?: @"" mutableCopy];
    static NSArray<NSArray<NSString *> *> *table; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *music = @"(?=\\s+(?:songs?|music|tracks?|playlist|bangers|hits|artists?|mix|beats|classics|stuff|from|for)\\b|\\s*$)";
        NSString *(^before)(NSString *) = ^NSString *(NSString *word) { return [NSString stringWithFormat:@"\\b%@%@", word, music]; };
        table = @[
            // Who is spoken to, and what's said while thinking.
            @[@"^\\W*(?:(?:hey|ok|okay)\\s+)?(?:siri|google|alexa|musicx|music\\s*x)\\b[\\s,.]*", @""],
            @[@"\\b(?:u+m+(?!\\s+k[aou]l)|u+h+(?:\\s*m+)?|e+r+m+|h+m+|m{2,})\\b[\\s,.…]*", @""], // not the singer Umm Kulthum
            @[@"(?<!\\b(?:do|if|did|that|songs|ones|music|what|when|how|who) )\\byou\\s+know(?!\\s+(?:the|what|how|who|that|when|where|why|by|from|me|it))\\b[\\s,]*", @""],
            @[@"\\b(with|and|but|want|need|maybe|so|just|have|get)\\s+like\\s+(?=(?:\\d|some\\b|an?\\b|only\\b|really\\b|super\\b|very\\b|maybe\\b|about\\b|(?:ten|fifteen|twenty|thirty|forty|fifty|sixty|half)\\b))", @"$1 "],
            @[@"\\b(a|an|the|i|some|and|for|to|with|me|of|like|in|my|it|is)(?:[\\s,]+\\1\\b)+", @"$1"],
            @[@"[\\s,.]*\\bthat'?s\\s+(?:it|all)\\W*$", @""],
            // Kinds of music that sound like something else.
            @[before(@"(?:wrap|rapp)"), @"rap"], @[@"(?<=\\b(?:some|no|not|less|more|only|tamil|hindi|english|gangsta|gangster|trap|old school) )wrap\\b(?!\\s+(?:it|this|things)\\b)", @"rap"],
            @[@"\\br\\s*(?:and|n|in|end|&)\\s*b\\b", @"R&B"], @[before(@"(?:arm|are|our|r)\\s*(?:(?:and|n|in|end)\\s+)?b"), @"R&B"],
            @[@"\\b(?:low|lo)[\\s-]*(?:five|5|fi|fly|phi|fire)\\b", @"lofi"],
            @[@"\\b(heavy|death|black|thrash|nu|new|power|doom)\\s+(?:medal|metals|mettle|petal)s?\\b", @"$1 metal"], @[before(@"(?:medal|mettle)"), @"metal"],
            @[@"\\breg+(?:ae|ay|a|ie|y)[\\s-]*(?:town|tone|ton|tong|tan)\\b", @"reggaeton"], @[before(@"(?:reggie|reggy|raggae)"), @"reggae"],
            @[@"\\bbase[\\s-]+boost(?:ed)?\\b", @"bass boosted"], @[@"\\b(heavy|deep|big|more|hard|loud)\\s+base\\b", @"$1 bass"], @[@"\\bdrum\\s+(?:and|in|n|&)\\s+base\\b", @"drum and bass"],
            @[before(@"sole"), @"soul"], @[@"\\b(neo|new)\\s+sole\\b", @"neo soul"],
            @[@"\\b(?:k|kay)[\\s-]+pop\\b|(?<=\\w )okay\\s+pop\\b", @"K-pop"], @[@"\\b(?:j|jay)[\\s-]+pop\\b", @"J-pop"],
            @[@"\\be[\\s.]+d[\\s.]+m\\b\\.?", @"EDM"],
            @[before(@"(?:tamal|tamale|tamils|thamil|tommel)"), @"Tamil"], @[before(@"(?:singhala|singala|sinhalese|singhalese)"), @"Sinhala"], @[before(@"hindy"), @"Hindi"],
            @[@"\\bbankers\\b", @"bangers"], @[@"\\b(for|to|at|in)\\s+(the|my)\\s+jim\\b", @"$1 $2 gym"], @[@"\\bjim\\s+(?=(?:playlist|mix|session|workout|songs|music)\\b)", @"gym "],
            @[@"\\bplay\\s+list\\b", @"playlist"]];
    });
    for (NSArray<NSString *> *row in table)
        [Regex(row[0]) replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:row[1]];

    // Years in words: "twenty fifteen", "nineteen ninety eight", "the early two thousands".
    NSString *tens = @"ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety";
    NSDictionary *values = @{@"ten": @10, @"eleven": @11, @"twelve": @12, @"thirteen": @13, @"fourteen": @14, @"fifteen": @15, @"sixteen": @16, @"seventeen": @17, @"eighteen": @18, @"nineteen": @19,
                             @"twenty": @20, @"thirty": @30, @"forty": @40, @"fifty": @50, @"sixty": @60, @"seventy": @70, @"eighty": @80, @"ninety": @90,
                             @"one": @1, @"two": @2, @"three": @3, @"four": @4, @"five": @5, @"six": @6, @"seven": @7, @"eight": @8, @"nine": @9};
    ReplaceAll(s, @"\\b(nineteen|twenty)[\\s-]+(tens|twenties|thirties|forties|fifties|sixties|seventies|eighties|nineties)\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *decade = Group(m, 2, src).lowercaseString;
        NSString *one = [decade isEqualToString:@"tens"] ? @"ten" : [[decade substringToIndex:decade.length - 3] stringByAppendingString:@"y"];
        return [NSString stringWithFormat:@"%@%@s", [Group(m, 1, src).lowercaseString isEqualToString:@"twenty"] ? @"20" : @"19", values[one]];
    });
    ReplaceAll(s, [NSString stringWithFormat:@"\\b(nineteen|twenty)[\\s-]+(%@)(?:[\\s-]+(one|two|three|four|five|six|seven|eight|nine))?\\b(?!\\s+(?:songs?|tracks?|minutes?|mins?|hours?)\\b)", tens], ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *unit = Group(m, 3, src).lowercaseString;
        NSInteger year = ([Group(m, 1, src).lowercaseString isEqualToString:@"twenty"] ? 2000 : 1900) + [values[Group(m, 2, src).lowercaseString] integerValue] + [values[unit ?: @""] integerValue];
        return [NSString stringWithFormat:@"%ld", (long)year];
    });
    ReplaceAll(s, @"\\btwo\\s+thousand(s)?(?:\\s+(?:and\\s+)?(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty))?\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        if (Group(m, 1, src).length) return @"2000s";
        return [NSString stringWithFormat:@"%ld", (long)(2000 + [values[Group(m, 2, src).lowercaseString ?: @""] integerValue])];
    });

    [Regex(@"\\s+(?=[,.!?])|^[\\s,.]+|\\s+$") replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@""];
    [Regex(@"\\s{2,}") replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@" "];
    if (s.length) [s replaceCharactersInRange:[s rangeOfComposedCharacterSequenceAtIndex:0] withString:[[s substringWithRange:[s rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString]];
    return s;
}

+ (NSString *)bestOf:(NSArray<NSString *> *)heard names:(NSUInteger (^)(NSString *))names {
    NSString *best = heard.firstObject;
    NSUInteger most = best && names ? names(best) : 0;
    if (names) for (NSUInteger i = 1; i < MIN(heard.count, (NSUInteger)5); i++) {
        NSUInteger n = names(heard[i]);
        if (n > most) { most = n; best = heard[i]; }
    }
    return best ?: @"";
}

+ (NSString *)adding:(NSString *)said to:(NSString *)typed {
    NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *before = [typed ?: @"" stringByTrimmingCharactersInSet:space], *more = [said ?: @"" stringByTrimmingCharactersInSet:space];
    if (!before.length || !more.length) return before.length ? before : more;
    BOOL ended = Matches(before, @"[.!?]$");
    NSString *first = [more componentsSeparatedByCharactersInSet:space].firstObject;
    BOOL goesOn = Matches(first, @"^(?:and|but|or|with|without|for|from|by|like|that|in|to|on|at|then|also|plus|except)$");
    // A capital only because it was said first.
    if (!ended && !Matches(first, @"^i(?:\\W|$)") && (goesOn || [YTMUArtistNames isPlain:[YTMUArtistNames normalized:first]]
                                                    || Matches(first, @"^(?:half|make|start|end|mostly|only|just|maybe|actually|wait|no|not|nothing|a|some|more|less|the|it|keep|put|add|give|play)$")))
        more = [[more substringToIndex:1].lowercaseString stringByAppendingString:[more substringFromIndex:1]];
    BOOL joined = ended || goesOn || Matches(before, @"(?:[,;:]|\\b(?:and|but|or|with|without|for|from|by|like|the|a|an|to|of|in|no|not|more|some|then|also|than|about|between))$");
    return [NSString stringWithFormat:joined ? @"%@ %@" : @"%@, %@", before, more];
}

+ (NSUInteger)standing:(NSString *)heard since:(NSString *)before {
    NSArray<NSString *> *now = [heard ?: @"" componentsSeparatedByString:@" "], *then = [before ?: @"" componentsSeparatedByString:@" "];
    NSUInteger to = 0, at = 0;
    for (NSUInteger i = 0; i < MIN(now.count, then.count); i++) {
        if (![now[i].lowercaseString isEqualToString:then[i].lowercaseString]) break;
        to = at + now[i].length;
        at = to + 1;
    }
    return to;
}

+ (NSArray<NSString *> *)hintsWithArtists:(NSArray<NSString *> *)artists {
    NSArray *words = @[@"lofi", @"R&B", @"rap", @"hip-hop", @"reggaeton", @"K-pop", @"EDM", @"phonk", @"drill", @"afrobeats", @"amapiano", @"heavy metal", @"soul", @"Tamil", @"Hindi", @"Sinhala",
                       @"Punjabi", @"Telugu", @"Malayalam", @"kuthu", @"bangers", @"bass boosted", @"throwbacks", @"gym", @"playlist"];
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    for (NSString *a in artists) {
        if (out.count >= 100 - words.count) break;
        if (a.length > 1 && a.length <= 40) [out addObject:a];
    }
    [out addObjectsFromArray:words];
    return out.array;
}

static NSString *LanguageOf(NSString *locale) { return [locale componentsSeparatedByString:@"-"].firstObject.lowercaseString ?: @""; }

+ (NSString *)localeFor:(NSString *)chosen of:(NSArray<NSString *> *)locales phone:(NSArray<NSString *> *)preferred region:(NSString *)region {
    // Where Apple has no accent of the place's own: the nearest one.
    NSDictionary *near = @{@"LK": @"IN", @"PK": @"IN", @"BD": @"IN", @"NP": @"IN", @"MV": @"IN", @"MY": @"SG"};
    NSDictionary *usual = @{@"en": @"en-US", @"es": @"es-ES", @"fr": @"fr-FR", @"de": @"de-DE", @"pt": @"pt-BR", @"zh": @"zh-CN", @"ar": @"ar-SA", @"it": @"it-IT", @"nl": @"nl-NL"};
    NSMutableArray<NSString *> *wanted = [NSMutableArray array];
    if (chosen.length) {
        for (NSString *p in preferred) if ([LanguageOf(p) isEqualToString:chosen]) [wanted addObject:p]; // as their phone has it
        [wanted addObject:chosen];
    }
    [wanted addObjectsFromArray:preferred ?: @[]];
    for (NSString *w in wanted) {
        NSString *language = LanguageOf(w);
        NSMutableArray *tries = [NSMutableArray arrayWithObjects:w, [NSString stringWithFormat:@"%@-%@", language, near[region ?: @""] ?: region], nil];
        if (usual[language]) [tries addObject:usual[language]];
        for (NSString *t in tries) if ([locales containsObject:t]) return t;
        for (NSString *l in [locales sortedArrayUsingSelector:@selector(compare:)]) if ([LanguageOf(l) isEqualToString:language]) return l;
    }
    return @"en-US";
}

+ (NSArray<NSString *> *)languagesOf:(NSArray<NSString *> *)locales {
    NSMutableSet<NSString *> *all = [NSMutableSet set];
    for (NSString *l in locales) [all addObject:LanguageOf(l)];
    return [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
@end

// How long a silence means they're done: longer in the middle of a sentence.
static const NSTimeInterval kDone = 1.8, kThinking = 3.5, kNothing = 7, kLongest = 55;

@implementation YTMUSpeechPause {
    NSTimeInterval _began, _last;
    NSString *_before, *_now; // said before a pause, and since
}

- (instancetype)initAt:(NSTimeInterval)now {
    if ((self = [super init])) { _began = _last = now; _before = _now = _text = @""; }
    return self;
}

static NSArray<NSString *> *WordsOf(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *w in [text.lowercaseString componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]]) if (w.length) [out addObject:w];
    return out;
}

- (void)heard:(NSString *)text at:(NSTimeInterval)now {
    if (!text.length || [text isEqualToString:_now]) return;
    // Some iOS versions start over after a pause, with only the new words.
    NSArray *old = WordsOf(_now), *new = WordsOf(text);
    if (old.count >= 3 && new.count * 2 <= old.count && ![old.firstObject isEqual:new.firstObject]) _before = _text;
    // Others give the whole of it again at the end.
    NSArray *before = WordsOf(_before);
    if (before.count && new.count >= before.count && [[new subarrayWithRange:NSMakeRange(0, before.count)] isEqual:before]) _before = @"";
    _now = [text copy];
    _text = _before.length ? [NSString stringWithFormat:@"%@ %@", _before, _now] : _now;
    _last = now;
}

- (BOOL)finishedAt:(NSTimeInterval)now {
    if (now - _began >= kLongest) return YES;
    if (!_text.length) return now - _began >= kNothing;
    BOOL middle = Matches(_text, @"\\b(?:and|or|but|with|for|by|like|some|the|a|an|from|to|of|in|no|not|more|maybe|then|also|um+|uh+|wait|actually|my|i|want|something|make|it's)\\W*$");
    return now - _last >= (middle ? kThinking : kDone);
}
@end
