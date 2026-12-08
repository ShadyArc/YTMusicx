#import "YTMUVibeInterpreter.h"
#import "YTMUAIClient.h"
#import "YTMUSongFeatures.h"
#import "YTMUInnerTube.h"

@implementation YTMURefinement
@end

#pragma mark - Vocabulary

// Canonical genre -> words that identify it in a prompt or in song metadata.
static NSDictionary<NSString *, NSArray<NSString *> *> *Genres(void) {
    static NSDictionary *g; static dispatch_once_t once;
    dispatch_once(&once, ^{
        g = @{@"indie": @[@"indie", @"alternative", @"alt"],
              @"edm": @[@"edm", @"dance", @"electro", @"electronic", @"house", @"techno", @"trance", @"dubstep"],
              @"electronic": @[@"electronic", @"electro", @"synth"],
              @"house": @[@"house"], @"techno": @[@"techno"],
              @"rap": @[@"rap", @"hip hop", @"hip-hop", @"hiphop", @"trap", @"drill"],
              @"hip hop": @[@"hip hop", @"hip-hop", @"hiphop", @"rap"],
              @"rock": @[@"rock"], @"metal": @[@"metal"], @"punk": @[@"punk"],
              @"pop": @[@"pop"], @"k-pop": @[@"k-pop", @"kpop", @"korean", @"asian music"],
              @"r&b": @[@"r&b", @"rnb", @"soul"], @"soul": @[@"soul", @"funk"], @"funk": @[@"funk"],
              @"jazz": @[@"jazz"], @"blues": @[@"blues"], @"classical": @[@"classical", @"orchestral", @"piano"],
              @"country": @[@"country"], @"folk": @[@"folk", @"singer-songwriter"], @"acoustic": @[@"acoustic"],
              @"lofi": @[@"lofi", @"lo-fi", @"chillhop"], @"ambient": @[@"ambient", @"chillout"],
              @"reggae": @[@"reggae", @"dancehall"], @"latin": @[@"latin", @"reggaeton", @"salsa"],
              @"reggaeton": @[@"reggaeton"], @"afrobeats": @[@"afro", @"afrobeat", @"amapiano"],
              @"bollywood": @[@"bollywood", @"indian music", @"films", @"filmi"],
              @"punjabi": @[@"punjabi", @"bhangra"], @"disco": @[@"disco"], @"gospel": @[@"gospel", @"christian"],
              @"soundtrack": @[@"soundtrack", @"film score", @"films/games", @"ost"]};
    });
    return g;
}

// Language names people type -> ISO 639-1 code. Also words that mean a
// language's music scene ("baila", "bollywood", "kpop").
static NSDictionary<NSString *, NSString *> *Languages(void) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"english": @"en", @"hindi": @"hi", @"spanish": @"es", @"french": @"fr", @"korean": @"ko",
              @"japanese": @"ja", @"punjabi": @"pa", @"tamil": @"ta", @"telugu": @"te", @"urdu": @"ur",
              @"arabic": @"ar", @"portuguese": @"pt", @"german": @"de", @"italian": @"it", @"turkish": @"tr",
              @"russian": @"ru", @"chinese": @"zh", @"mandarin": @"zh", @"cantonese": @"zh", @"bengali": @"bn", @"bangla": @"bn",
              @"marathi": @"mr", @"indonesian": @"id", @"sinhala": @"si", @"sinhalese": @"si", @"malayalam": @"ml",
              @"kannada": @"kn", @"gujarati": @"gu", @"nepali": @"ne", @"thai": @"th", @"vietnamese": @"vi",
              @"filipino": @"tl", @"tagalog": @"tl", @"malay": @"ms", @"persian": @"fa", @"farsi": @"fa",
              @"hebrew": @"he", @"greek": @"el", @"polish": @"pl", @"dutch": @"nl", @"swedish": @"sv",
              @"norwegian": @"no", @"danish": @"da", @"finnish": @"fi", @"ukrainian": @"uk", @"romanian": @"ro",
              @"hungarian": @"hu", @"czech": @"cs", @"swahili": @"sw", @"burmese": @"my", @"khmer": @"km",
              @"baila": @"si", @"bollywood": @"hi", @"kollywood": @"ta", @"tollywood": @"te", @"mollywood": @"ml",
              @"kpop": @"ko", @"jpop": @"ja", @"cpop": @"zh", @"opm": @"tl"};
    });
    return m;
}

static NSDictionary<NSString *, NSString *> *LanguageNames(void) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"en": @"english", @"hi": @"hindi", @"es": @"spanish", @"fr": @"french", @"ko": @"korean", @"ja": @"japanese",
              @"pa": @"punjabi", @"ta": @"tamil", @"te": @"telugu", @"ur": @"urdu", @"ar": @"arabic", @"pt": @"portuguese",
              @"de": @"german", @"it": @"italian", @"tr": @"turkish", @"ru": @"russian", @"zh": @"chinese", @"bn": @"bengali",
              @"mr": @"marathi", @"id": @"indonesian", @"si": @"sinhala", @"ml": @"malayalam", @"kn": @"kannada",
              @"gu": @"gujarati", @"ne": @"nepali", @"th": @"thai", @"vi": @"vietnamese", @"tl": @"filipino", @"ms": @"malay",
              @"fa": @"persian", @"he": @"hebrew", @"el": @"greek", @"pl": @"polish", @"nl": @"dutch", @"sv": @"swedish",
              @"no": @"norwegian", @"da": @"danish", @"fi": @"finnish", @"uk": @"ukrainian", @"ro": @"romanian",
              @"hu": @"hungarian", @"cs": @"czech", @"sw": @"swahili", @"my": @"burmese", @"km": @"khmer"};
    });
    return m;
}

// Word -> @[energy, valence, label]. -1 means "no opinion".
static NSDictionary<NSString *, NSArray *> *Moods(void) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"study": @[@0.3, @-1, @"focused"], @"studying": @[@0.3, @-1, @"focused"], @"focus": @[@0.3, @-1, @"focused"],
              @"work": @[@0.4, @-1, @"focused"], @"reading": @[@0.25, @-1, @"focused"], @"coding": @[@0.4, @-1, @"focused"],
              @"sleep": @[@0.08, @-1, @"sleepy"], @"bedtime": @[@0.1, @-1, @"sleepy"], @"night": @[@0.35, @-1, @"late night"],
              @"chill": @[@0.3, @0.55, @"chill"], @"relax": @[@0.25, @0.55, @"relaxed"], @"relaxing": @[@0.25, @0.55, @"relaxed"],
              @"mellow": @[@0.3, @-1, @"mellow"], @"calm": @[@0.2, @-1, @"calm"], @"cozy": @[@0.3, @0.6, @"cozy"],
              @"lazy": @[@0.25, @-1, @"lazy"], @"gym": @[@0.9, @-1, @"pumped"], @"workout": @[@0.9, @-1, @"pumped"],
              @"run": @[@0.85, @-1, @"running"], @"running": @[@0.85, @-1, @"running"], @"cardio": @[@0.9, @-1, @"pumped"],
              @"hype": @[@0.9, @0.65, @"hype"], @"party": @[@0.85, @0.75, @"party"], @"dance": @[@0.8, @0.7, @"dance"],
              @"club": @[@0.85, @-1, @"club"], @"drive": @[@0.6, @0.6, @"driving"], @"driving": @[@0.6, @0.6, @"driving"],
              @"roadtrip": @[@0.65, @0.7, @"road trip"], @"rainy": @[@0.3, @0.35, @"rainy"], @"rain": @[@0.3, @0.35, @"rainy"],
              @"autumn": @[@0.35, @0.4, @"autumn"], @"melancholy": @[@0.3, @0.25, @"melancholic"], @"moody": @[@0.35, @0.3, @"moody"],
              @"sunny": @[@0.65, @0.8, @"sunny"], @"summer": @[@0.7, @0.8, @"summer"], @"beach": @[@0.6, @0.8, @"beach"],
              @"happy": @[@0.65, @0.85, @"happy"], @"feel-good": @[@0.65, @0.85, @"feel-good"], @"uplifting": @[@0.65, @0.85, @"uplifting"],
              @"sad": @[@0.3, @0.15, @"sad"], @"heartbreak": @[@0.3, @0.15, @"heartbroken"], @"breakup": @[@0.35, @0.2, @"heartbroken"],
              @"romantic": @[@0.4, @0.6, @"romantic"], @"love": @[@0.45, @0.6, @"romantic"], @"date": @[@0.45, @0.6, @"romantic"],
              @"morning": @[@0.4, @0.6, @"morning"], @"sunday": @[@0.35, @0.6, @"lazy Sunday"], @"angry": @[@0.9, @0.2, @"angry"],
              @"rage": @[@0.95, @0.2, @"angry"], @"dinner": @[@0.3, @0.6, @"dinner"], @"coffee": @[@0.35, @0.6, @"café"],
              @"meditation": @[@0.05, @-1, @"meditative"], @"yoga": @[@0.15, @-1, @"meditative"], @"epic": @[@0.75, @-1, @"epic"],
              @"upbeat": @[@0.8, @0.7, @"upbeat"], @"energetic": @[@0.85, @-1, @"energetic"], @"slow": @[@0.25, @-1, @"slow"],
              @"nostalgic": @[@-1, @0.45, @"nostalgic"], @"dreamy": @[@0.3, @0.55, @"dreamy"], @"dark": @[@0.5, @0.2, @"dark"]};
    });
    return m;
}

static BOOL HasWord(NSString *text, NSString *word) {
    NSString *pattern = [NSString stringWithFormat:@"(^|[^a-z0-9])%@([^a-z0-9]|$)", [NSRegularExpression escapedPatternForString:word]];
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSString *GenreIn(NSString *phrase) {
    for (NSString *g in Genres()) if (HasWord(phrase, g)) return g;
    for (NSString *g in Genres()) for (NSString *s in Genres()[g]) if (HasWord(phrase, s)) return g;
    return nil;
}

static NSString *LanguageIn(NSString *phrase) {
    for (NSString *name in Languages()) if (HasWord(phrase, name)) return Languages()[name];
    return nil;
}

static NSArray *Add(NSArray *arr, NSString *v) {
    if (!v.length || [arr containsObject:v]) return arr;
    return [arr arrayByAddingObject:v];
}
static NSArray *Remove(NSArray *arr, NSString *v) {
    NSMutableArray *m = [arr mutableCopy]; [m removeObject:v]; return m;
}
static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

// Phrases after "no / not / without / nothing too / avoid / less" in a text.
static NSArray<NSString *> *NegatedPhrases(NSString *text) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"\\b(?:no|not|without|nothing|avoid|except|skip|less|fewer|minus|never|zero)\\s+(?:too\\s+|any\\s+|more\\s+|so\\s+|very\\s+)?([a-z0-9&'\\- ]+?)(?=,|\\.|;|!|\\?|\\band\\b|\\bbut\\b|\\bplease\\b|$)"
        options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *p = [[text substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (p.length) [out addObject:p];
    }
    return out;
}

static NSString *RemovePhrases(NSString *text, NSArray<NSString *> *phrases) {
    NSString *t = text;
    for (NSString *p in phrases) t = [t stringByReplacingOccurrencesOfString:p withString:@" "];
    for (NSString *w in @[@"nothing too", @"not too", @"without", @"nothing", @" no "])
        t = [t stringByReplacingOccurrencesOfString:w withString:@" "];
    return t;
}

// Applies one negated phrase ("too sad", "rap", "drake", "hindi") to the query.
static void ApplyNegation(YTMUVibeQuery *q, NSString *phrase) {
    NSString *genre = GenreIn(phrase), *lang = LanguageIn(phrase);
    if ([phrase containsString:@"sad"] || [phrase containsString:@"depress"] || [phrase containsString:@"dark"] || [phrase containsString:@"gloomy"]) {
        q.minValence = 0.4; if (q.valence >= 0 && q.valence < 0.45) q.valence = 0.5;
    } else if ([phrase containsString:@"intense"] || [phrase containsString:@"heavy"] || [phrase containsString:@"loud"] ||
               [phrase containsString:@"aggressive"] || [phrase containsString:@"hype"]) {
        q.maxEnergy = 0.65;
    } else if ([phrase containsString:@"slow"] || [phrase containsString:@"boring"]) {
        q.energy = MAX(q.energy, 0.55);
    } else if ([phrase containsString:@"explicit"] || [phrase containsString:@"swear"] || [phrase containsString:@"cuss"]) {
        q.allowExplicit = NO;
    } else if ([phrase containsString:@"vocal"] || [phrase containsString:@"lyrics"] || [phrase containsString:@"singing"]) {
        q.vocals = @"instrumental";
    } else if ([phrase containsString:@"new song"] || [phrase containsString:@"new music"] || [phrase containsString:@"discover"]) {
        q.discovery = 0;
    } else if (lang) {
        q.excludeLanguages = Add(q.excludeLanguages, lang); q.languages = Remove(q.languages, lang);
    } else if (genre) {
        q.excludeGenres = Add(q.excludeGenres, genre); q.genres = Remove(q.genres, genre);
    } else if (phrase.length >= 3 && phrase.length <= 40 && ![@[@"more", @"much", @"song", @"songs", @"music", @"repeat", @"repeats"] containsObject:phrase]) {
        q.excludeTerms = Add(q.excludeTerms, phrase);
    }
}

static NSInteger FirstInt(NSString *text, NSString *pattern, NSUInteger group) {
    NSTextCheckingResult *m = [[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil]
                               firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    return m && [m rangeAtIndex:group].location != NSNotFound ? [[text substringWithRange:[m rangeAtIndex:group]] integerValue] : 0;
}

static void ApplyCommonPhrases(YTMUVibeQuery *q, NSString *t) {
    // Vocals
    if ([t rangeOfString:@"female (vocal|singer|voice|artist)|wom[ae]n (vocal|singer|artist)|girl (vocal|singer)s?" options:NSRegularExpressionSearch].location != NSNotFound) q.vocals = @"female";
    else if ([t rangeOfString:@"\\bmale (vocal|singer|voice|artist)|\\bm[ae]n (vocal|singer)" options:NSRegularExpressionSearch].location != NSNotFound) q.vocals = @"male";
    if ([t rangeOfString:@"instrumental|no vocals|no lyrics|without (vocals|lyrics)|wordless" options:NSRegularExpressionSearch].location != NSNotFound) q.vocals = @"instrumental";

    // Tempo
    NSInteger lo = FirstInt(t, @"(\\d{2,3})\\s*(?:-|–|to)\\s*(\\d{2,3})\\s*bpm", 1), hi = FirstInt(t, @"(\\d{2,3})\\s*(?:-|–|to)\\s*(\\d{2,3})\\s*bpm", 2);
    if (lo && hi) { q.minTempo = MIN(lo, hi); q.maxTempo = MAX(lo, hi); }
    else { NSInteger b = FirstInt(t, @"(\\d{2,3})\\s*bpm", 1); if (b) { q.minTempo = b - 8; q.maxTempo = b + 8; } }
    if (HasWord(t, @"fast") || HasWord(t, @"faster")) q.minTempo = MAX(q.minTempo, 115);
    if (HasWord(t, @"slow") || HasWord(t, @"slower")) q.maxTempo = q.maxTempo > 0 ? MIN(q.maxTempo, 100) : 100;

    // Era
    NSTextCheckingResult *dec = [[NSRegularExpression regularExpressionWithPattern:@"\\b(?:19|20)?(\\d)0'?s\\b" options:0 error:nil]
                                 firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (dec) {
        NSString *full = [t substringWithRange:dec.range];
        NSInteger d = [[t substringWithRange:[dec rangeAtIndex:1]] integerValue];
        NSInteger start = [full hasPrefix:@"20"] || (![full hasPrefix:@"19"] && d <= 2) ? 2000 + d * 10 : 1900 + d * 10;
        q.yearFrom = start; q.yearTo = start + 9;
    }
    NSInteger after = FirstInt(t, @"(?:after|since|from)\\s+((?:19|20)\\d{2})", 1), before = FirstInt(t, @"(?:before|until|till)\\s+((?:19|20)\\d{2})", 1);
    if (after) q.yearFrom = after;
    if (before) q.yearTo = before;
    NSInteger thisYear = [[NSCalendar currentCalendar] component:NSCalendarUnitYear fromDate:[NSDate date]];
    if ([t rangeOfString:@"\\b(latest|recent|newest|this year|new releases)\\b" options:NSRegularExpressionSearch].location != NSNotFound) q.yearFrom = thisYear - 2;
    if ([t rangeOfString:@"\\b(oldies|old school|throwback|retro)\\b" options:NSRegularExpressionSearch].location != NSNotFound && !q.yearTo) q.yearTo = thisYear - 12;

    // Length
    NSInteger n = FirstInt(t, @"(\\d{1,3})\\s*(?:songs|tracks|song|track)", 1);
    if (n) q.count = MAX(5, MIN(100, n));
    NSInteger hours = FirstInt(t, @"(\\d)\\s*(?:hours?|hrs?)\\b", 1);
    if (hours) q.count = MIN(100, hours * 16);
    if ([t containsString:@"half an hour"] || [t containsString:@"30 min"]) q.count = 8;

    // Clean
    if ([t rangeOfString:@"\\b(clean|family|kids|kid-friendly|no explicit|non-explicit)\\b" options:NSRegularExpressionSearch].location != NSNotFound) q.allowExplicit = NO;

    // Arc
    if ([t rangeOfString:@"build(s|ing)? up|warm(ing)? up|crescendo|get(ting)? hyped|ramp up" options:NSRegularExpressionSearch].location != NSNotFound) q.arc = @"build";
    else if ([t rangeOfString:@"wind(s|ing)? down|cool(s|ing)? down|unwind|fall asleep|come down" options:NSRegularExpressionSearch].location != NSNotFound) q.arc = @"winddown";
    else if ([t rangeOfString:@"slow start|peak|journey|\\barc\\b|rise and fall" options:NSRegularExpressionSearch].location != NSNotFound) q.arc = @"peak";

    // Discovery
    if ([t rangeOfString:@"new music|discover|new songs|songs i (don't|dont|haven't|havent) (know|heard)|fresh finds|surprise me|new artists" options:NSRegularExpressionSearch].location != NSNotFound) q.discovery = 0.4;
    if ([t rangeOfString:@"only (my|songs i know|from my)|nothing new|no new (songs|music)" options:NSRegularExpressionSearch].location != NSNotFound) q.discovery = 0;
}

// "songs like Coldplay", "similar to Blinding Lights by The Weeknd",
// "in the style of Lana Del Rey and Mazzy Star". Returns the references
// (original spelling) and the prompt with them taken out.
static NSArray<NSString *> *ExtractSeeds(NSString *prompt, NSString **remaining) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"(?:\\b(?:songs?|music|tracks?|stuff|something|anything|playlist|vibes?|artists?|bangers|hits)\\s+(?:that\\s+(?:sounds?|feels?)\\s+)?like|\\bsimilar\\s+to|\\bin\\s+the\\s+style\\s+of|\\bsounds?\\s+like|\\binspired\\s+by|\\bthe\\s+vibe\\s+of|\\bvibes?\\s+like|^\\s*like)\\s+(.+?)(?=,|;|\\.(?:\\s|$)|\\bbut\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bfrom\\s+(?:my|the)\\b|\\bnothing\\b|\\bno\\b|$)"
        options:NSRegularExpressionCaseInsensitive error:nil];
    NSMutableArray *seeds = [NSMutableArray array];
    NSMutableString *rest = [prompt mutableCopy];
    NSArray *matches = [re matchesInString:prompt options:0 range:NSMakeRange(0, prompt.length)];
    for (NSTextCheckingResult *m in matches.reverseObjectEnumerator) {
        NSString *ref = [prompt substringWithRange:[m rangeAtIndex:1]];
        for (NSString *part in [ref componentsSeparatedByString:@","]) {
            for (NSString *p in [part componentsSeparatedByString:@" and "]) {
                for (NSString *q in [p componentsSeparatedByString:@" or "]) {
                    NSString *s = [q stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    s = [s stringByReplacingOccurrencesOfString:@"^(the song|the artist|songs by|music by)\\s+" withString:@""
                                                        options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
                    if (s.length >= 2 && s.length <= 80) [seeds insertObject:s atIndex:0];
                }
            }
        }
        [rest replaceCharactersInRange:m.range withString:@" "];
    }
    if (remaining) *remaining = rest;
    return seeds.count > 3 ? [seeds subarrayWithRange:NSMakeRange(0, 3)] : seeds;
}

@implementation YTMUVibeInterpreter

+ (NSString *)languageName:(NSString *)code {
    return code.length ? LanguageNames()[code.lowercaseString] : nil;
}

+ (NSArray<NSString *> *)genreSynonyms:(NSString *)genre {
    return Genres()[genre] ?: @[genre];
}

#pragma mark - On-device interpretation

+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.prompt = prompt;
    q.sources = sources ?: 3;
    NSString *withoutSeeds = prompt;
    q.seeds = ExtractSeeds(prompt, &withoutSeeds);
    if (q.seeds.count) q.discovery = 0.4; // "like X" wants music beyond what you already have
    NSString *t = [NSString stringWithFormat:@" %@ ", withoutSeeds.lowercaseString];

    NSArray *negated = NegatedPhrases(t);
    NSString *positive = RemovePhrases(t, negated);

    // Moods and activities -> energy and happiness targets.
    double esum = 0, vsum = 0; int en = 0, vn = 0;
    NSMutableArray *moods = [NSMutableArray array];
    NSDictionary *lex = Moods();
    for (NSString *w in lex) {
        if (!HasWord(positive, w)) continue;
        NSArray *v = lex[w];
        if ([v[0] doubleValue] >= 0) { esum += [v[0] doubleValue]; en++; }
        if ([v[1] doubleValue] >= 0) { vsum += [v[1] doubleValue]; vn++; }
        if (![moods containsObject:v[2]]) [moods addObject:v[2]];
    }
    if ([positive containsString:@"feel good"] || [positive containsString:@"good vibes"]) { esum += 0.65; en++; vsum += 0.85; vn++; [moods addObject:@"feel-good"]; }
    if ([positive containsString:@"road trip"]) { esum += 0.65; en++; vsum += 0.7; vn++; [moods addObject:@"road trip"]; }
    q.moods = moods;
    if (en) q.energy = esum / en;
    if (vn) q.valence = vsum / vn;
    if ([moods containsObject:@"focused"] && q.maxEnergy < 0) q.maxEnergy = 0.6;
    if ([moods containsObject:@"sleepy"]) { q.maxEnergy = 0.35; if (!q.maxTempo) q.maxTempo = 95; }
    if ([moods containsObject:@"pumped"] || [moods containsObject:@"running"]) { if (!q.minTempo) q.minTempo = 115; }

    // Anything the word list missed ("rainy Sunday morning", "main character
    // energy") still gets a reading from the sentence embedding.
    NSDictionary *anchors = @{@"high": @"energetic loud intense fast dance party workout hype", @"low": @"calm quiet soft slow gentle relaxing peaceful sleepy",
                              @"happy": @"happy joyful sunny uplifting cheerful fun", @"sad": @"sad lonely heartbreak tears melancholy"};
    NSData *pv = [YTMUFeatureStore embed:positive];
    if (pv) {
        double de = [YTMUFeatureStore cosine:pv with:[YTMUFeatureStore embed:anchors[@"high"]]] - [YTMUFeatureStore cosine:pv with:[YTMUFeatureStore embed:anchors[@"low"]]];
        double dv = [YTMUFeatureStore cosine:pv with:[YTMUFeatureStore embed:anchors[@"happy"]]] - [YTMUFeatureStore cosine:pv with:[YTMUFeatureStore embed:anchors[@"sad"]]];
        if (q.energy < 0 && fabs(de) > 0.03) q.energy = Clamp01(0.5 + de * 3);
        if (q.valence < 0 && fabs(dv) > 0.03) q.valence = Clamp01(0.5 + dv * 3);
    }

    // Genres and languages that are wanted (not negated).
    NSMutableArray *genres = [NSMutableArray array];
    for (NSString *g in Genres()) {
        if (HasWord(positive, g)) { [genres addObject:g]; continue; }
        for (NSString *s in Genres()[g]) if (s.length > 3 && HasWord(positive, s) && ![genres containsObject:g]) { [genres addObject:g]; break; }
    }
    // "hip hop" and "rap" are the same request; keep one.
    if ([genres containsObject:@"rap"] && [genres containsObject:@"hip hop"]) [genres removeObject:@"hip hop"];
    if ([genres containsObject:@"edm"]) { [genres removeObject:@"electronic"]; [genres removeObject:@"house"]; [genres removeObject:@"techno"]; }
    q.genres = genres;
    NSMutableArray *langs = [NSMutableArray array];
    for (NSString *name in Languages()) if (HasWord(positive, name)) [langs addObject:Languages()[name]];
    q.languages = langs;

    // Where to pick from.
    BOOL liked = [t rangeOfString:@"liked|likes|favou?rites|my faves|saved songs" options:NSRegularExpressionSearch].location != NSNotFound;
    BOOL history = [t rangeOfString:@"history|recently played|recent(ly)? listen|been listening|played lately" options:NSRegularExpressionSearch].location != NSNotFound;
    if (liked && !history) q.sources = YTMULibrarySourceLiked;
    else if (history && !liked) q.sources = YTMULibrarySourceHistory;

    ApplyCommonPhrases(q, positive);
    for (NSString *p in negated) ApplyNegation(q, p);

    // Text for the vector search: the request minus what the user ruled out,
    // so "nothing too sad" doesn't pull toward sad songs.
    NSString *vibe = [positive stringByReplacingOccurrencesOfString:@"\\b(from|my|liked|songs?|history|playlist|make|me|a|for|with|some|please|vocals?)\\b"
                                                         withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, positive.length)];
    vibe = [[vibe componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]].count
        ? [[[vibe componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "]
        : (q.seeds.count ? @"" : prompt);
    if (moods.count) vibe = [NSString stringWithFormat:@"%@ %@", [moods componentsJoinedByString:@" "], vibe];
    q.vibeText = vibe;
    return q;
}

#pragma mark - On-device refinement

static NSArray<NSNumber *> *Positions(NSString *t, NSUInteger count) {
    NSDictionary *words = @{@"first": @1, @"second": @2, @"third": @3, @"fourth": @4, @"fifth": @5, @"sixth": @6,
                            @"seventh": @7, @"eighth": @8, @"ninth": @9, @"tenth": @10, @"last": @(count)};
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\\b(\\d{1,3})(?:st|nd|rd|th)?\\b|\\b(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last)\\b" options:0 error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        NSInteger n = [m rangeAtIndex:1].location != NSNotFound ? [[t substringWithRange:[m rangeAtIndex:1]] integerValue]
                                                              : [words[[t substringWithRange:[m rangeAtIndex:2]]] integerValue];
        if (n >= 1 && n <= (NSInteger)count) [out addObject:@(n - 1)];
    }
    return out.array;
}

+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles {
    YTMURefinement *r = [YTMURefinement new];
    YTMUVibeQuery *q = [query copy];
    NSString *t = [NSString stringWithFormat:@" %@ ", text.lowercaseString];
    NSMutableArray *said = [NSMutableArray array];
    NSDictionary *before = [query dictionaryValue];

    // Positional edits: "swap the 3rd song", "remove 2 and 5".
    BOOL positional = [t rangeOfString:@"\\b(song|track|number|no\\.?|#)\\s*\\d|\\b\\d{1,3}(st|nd|rd|th)\\b|\\b(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last) (one|song|track)|\\b(swap|replace|change|switch|remove|drop|delete|cut)\\s+(the\\s+)?((songs?|tracks?|numbers?)\\s+)?\\d" options:NSRegularExpressionSearch].location != NSNotFound;
    if (positional && [t rangeOfString:@"\\b(swap|replace|change|switch)\\b" options:NSRegularExpressionSearch].location != NSNotFound) {
        r.swapPositions = Positions(t, titles.count);
        if (r.swapPositions.count) [said addObject:[NSString stringWithFormat:@"swapped %lu song%@", (unsigned long)r.swapPositions.count, r.swapPositions.count == 1 ? @"" : @"s"]];
    } else if (positional && [t rangeOfString:@"\\b(remove|drop|delete|cut|lose|take out|get rid of)\\b" options:NSRegularExpressionSearch].location != NSNotFound) {
        r.removePositions = Positions(t, titles.count);
        if (r.removePositions.count) [said addObject:[NSString stringWithFormat:@"removed %lu song%@", (unsigned long)r.removePositions.count, r.removePositions.count == 1 ? @"" : @"s"]];
    }

    // Energy and mood nudges.
    double e = q.energy < 0 ? 0.5 : q.energy;
    if ([t rangeOfString:@"more (upbeat|energy|energetic|intense|hype)|faster|livelier|pick it up|pump it|more danceable|less (chill|slow|calm|mellow)" options:NSRegularExpressionSearch].location != NSNotFound) {
        q.energy = Clamp01(e + 0.2); if (q.maxEnergy >= 0) q.maxEnergy = Clamp01(q.maxEnergy + 0.2);
        q.maxTempo = 0; [said addObject:@"more upbeat"];
    } else if ([t rangeOfString:@"calmer|slower|chill(er)?|softer|more relaxed|less (energetic|intense|upbeat|hype|loud)|mellower|tone it down|quieter" options:NSRegularExpressionSearch].location != NSNotFound) {
        q.energy = Clamp01(e - 0.2); q.minTempo = 0; [said addObject:@"calmer"];
    }
    if ([t rangeOfString:@"happier|more positive|less sad|more cheerful|brighter|less depressing" options:NSRegularExpressionSearch].location != NSNotFound) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) + 0.2); q.minValence = 0.4; [said addObject:@"happier"];
    } else if ([t rangeOfString:@"sadder|more emotional|moodier|darker|more melancholic|more heartbreak" options:NSRegularExpressionSearch].location != NSNotFound) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) - 0.2); q.minValence = -1; [said addObject:@"moodier"];
    }

    // "less rap", "no Drake", "without hindi"
    for (NSString *phrase in NegatedPhrases(t)) {
        NSString *matchedArtist = nil;
        for (NSString *title in titles) {
            NSString *artist = [[title componentsSeparatedByString:@" — "] lastObject].lowercaseString;
            if (phrase.length >= 3 && [artist containsString:phrase]) { matchedArtist = phrase; break; }
        }
        if (matchedArtist) { q.excludeArtists = Add(q.excludeArtists, matchedArtist); [said addObject:[@"no " stringByAppendingString:matchedArtist]]; continue; }
        NSDictionary *was = [q dictionaryValue];
        ApplyNegation(q, phrase);
        if (![was isEqualToDictionary:[q dictionaryValue]]) [said addObject:[NSString stringWithFormat:@"less %@", phrase]];
    }

    // "more rap", "more hindi songs"
    NSRegularExpression *more = [NSRegularExpression regularExpressionWithPattern:@"\\b(?:more|add(?: some)?|extra)\\s+([a-z&\\- ]+?)(?=,|\\.|$|\\band\\b|\\bsongs?\\b|\\bmusic\\b)" options:0 error:nil];
    for (NSTextCheckingResult *m in [more matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        NSString *phrase = [t substringWithRange:[m rangeAtIndex:1]];
        NSString *g = GenreIn(phrase), *lang = LanguageIn(phrase);
        if (g) { q.genres = Add(q.genres, g); q.excludeGenres = Remove(q.excludeGenres, g); [said addObject:[@"more " stringByAppendingString:g]]; }
        else if (lang) { q.languages = Add(q.languages, lang); q.excludeLanguages = Remove(q.excludeLanguages, lang); [said addObject:@"language changed"]; }
    }

    // "more like the 3rd song", "more like Daft Punk"
    NSTextCheckingResult *like = [[NSRegularExpression regularExpressionWithPattern:@"\\bmore (?:songs? |stuff |music )?like (.+?)(?=,|\\.|$|\\bbut\\b)" options:NSRegularExpressionCaseInsensitive error:nil]
                                  firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (like) {
        NSString *ref = [[text substringWithRange:[like rangeAtIndex:1]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSArray *pos = Positions(ref.lowercaseString, titles.count);
        if (pos.count) ref = titles[[pos.firstObject unsignedIntegerValue]];
        else if ([ref.lowercaseString rangeOfString:@"^(this|that|it)( one| song)?$" options:NSRegularExpressionSearch].location != NSNotFound) ref = nil;
        if (ref.length) {
            q.seeds = [@[ref] arrayByAddingObjectsFromArray:q.seeds.count >= 3 ? [q.seeds subarrayWithRange:NSMakeRange(0, 2)] : q.seeds];
            q.discovery = MAX(q.discovery, 0.3);
            [said addObject:[NSString stringWithFormat:@"more like %@", ref]];
            positional = NO; r.swapPositions = @[]; r.removePositions = @[];
        }
    }

    // Length.
    if ([t rangeOfString:@"longer|more songs|add more|extend" options:NSRegularExpressionSearch].location != NSNotFound) { q.count = MIN(100, q.count + 10); [said addObject:@"longer"]; }
    if ([t rangeOfString:@"shorter|fewer songs|less songs|trim it" options:NSRegularExpressionSearch].location != NSNotFound) { q.count = MAX(5, (NSInteger)q.count - 10); [said addObject:@"shorter"]; }

    // Discovery.
    if ([t rangeOfString:@"more (new|discovery|fresh|unknown)|new stuff|songs i (haven't|havent|don't|dont) know|surprise me" options:NSRegularExpressionSearch].location != NSNotFound) { q.discovery = 0.35; [said addObject:@"more new finds"]; }
    else if ([t rangeOfString:@"only (my|songs i know)|less (new|discovery)|no new" options:NSRegularExpressionSearch].location != NSNotFound) { q.discovery = 0; [said addObject:@"only your songs"]; }

    YTMUVibeQuery *common = [q copy];
    NSUInteger keepCount = common.count;
    ApplyCommonPhrases(common, t);
    // ApplyCommonPhrases reads a bare number as a song count; positional edits aren't counts.
    if (positional) common.count = keepCount;
    if (![[common dictionaryValue] isEqualToDictionary:[q dictionaryValue]]) { q = common; if (!said.count) [said addObject:@"adjusted"]; }

    // Anything else ("more like the weeknd", "rainier"): lean the vector search toward it.
    if (!said.count) {
        q.vibeText = [NSString stringWithFormat:@"%@ %@", q.vibeText ?: @"", text];
        [said addObject:[NSString stringWithFormat:@"leaning toward \"%@\"", text]];
    }

    r.query = q;
    r.queryChanged = ![[q dictionaryValue] isEqualToDictionary:before];
    r.explanation = [said componentsJoinedByString:@", "];
    r.swapPositions = r.swapPositions ?: @[];
    r.removePositions = r.removePositions ?: @[];
    return r;
}

#pragma mark - AI (optional: Gemini or Claude)

static NSDictionary *QuerySchema(void) {
    NSDictionary *str = @{@"type": @"string"}, *num = @{@"type": @"number"}, *intg = @{@"type": @"integer"};
    NSDictionary *strs = @{@"type": @"array", @"items": str};
    NSDictionary *props = @{@"vibe_text": str, @"moods": strs, @"energy": num, @"valence": num, @"min_valence": num, @"max_energy": num,
                            @"min_tempo": num, @"max_tempo": num, @"genres": strs, @"exclude_genres": strs, @"exclude_terms": strs,
                            @"exclude_artists": strs, @"languages": strs, @"exclude_languages": strs,
                            @"vocals": @{@"type": @"string", @"enum": @[@"any", @"female", @"male", @"instrumental"]},
                            @"year_from": intg, @"year_to": intg, @"allow_explicit": @{@"type": @"boolean"}, @"count": intg,
                            @"arc": @{@"type": @"string", @"enum": @[@"steady", @"build", @"peak", @"winddown"]},
                            @"seeds": strs, @"similar_artists": strs,
                            @"discovery": num, @"sources": @{@"type": @"string", @"enum": @[@"liked", @"history", @"both"]}};
    return @{@"type": @"object", @"properties": props, @"required": props.allKeys, @"additionalProperties": @NO};
}

static NSString *const kInterpretPrompt =
    @"You turn a music request into search parameters for a playlist engine. You never name songs: the engine picks real "
    @"tracks from the user's library with your parameters. Fill every field:\n"
    @"- vibe_text: a short description of the sound and feeling to match against songs (leave out anything the user ruled out).\n"
    @"- moods: 1-4 mood words.\n"
    @"- energy, valence (happiness): 0 to 1, or -1 if the request says nothing about it. min_valence / max_energy: floors and ceilings "
    @"from phrases like \"nothing too sad\" (min_valence 0.4) or \"nothing too intense\" (max_energy 0.65); -1 if none.\n"
    @"- min_tempo, max_tempo: BPM, 0 if not implied.\n"
    @"- genres (wanted), exclude_genres: lowercase common genre names such as indie, pop, rap, rock, edm, r&b, jazz, lofi, classical, bollywood, k-pop.\n"
    @"- exclude_terms, exclude_artists: other things to avoid.\n"
    @"- languages, exclude_languages: ISO 639-1 codes.\n"
    @"- vocals: any, female, male or instrumental. year_from, year_to: 0 if not implied. allow_explicit: false only if asked for clean music.\n"
    @"- count: number of songs (default 25; about 16 per hour). arc: steady, build, peak (slow start, peak, cool down) or winddown.\n"
    @"- discovery: share of songs from outside the user's library, 0 to 0.5 (default 0.15; higher if they ask for new music, 0 if only their songs).\n"
    @"- sources: liked, history or both, from what the request says (default both).\n"
    @"- seeds: songs or artists the user names as references (\"songs like X\", \"similar to Y by Z\"), written as \"Title by Artist\" "
    @"or just the artist; empty if none. When there are seeds, raise discovery to about 0.4 unless they want only their own songs.\n"
    @"- similar_artists: if there are seeds, up to 15 real artists that sound like them (not the seed artists themselves); otherwise empty.\n"
    @"Use the taste profile only to fill gaps the request leaves open.";

static NSUInteger SourcesFrom(NSString *s, NSUInteger def) {
    if ([s isEqualToString:@"liked"]) return YTMULibrarySourceLiked;
    if ([s isEqualToString:@"history"]) return YTMULibrarySourceHistory;
    if ([s isEqualToString:@"both"]) return YTMULibrarySourceLiked | YTMULibrarySourceHistory;
    return def;
}

+ (YTMUVibeQuery *)interpret:(NSString *)prompt sources:(NSUInteger)sources tasteProfile:(NSString *)profile usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    if ([YTMUAIClient isConfigured]) {
        NSString *user = [NSString stringWithFormat:@"<taste_profile>%@</taste_profile>\n<request>%@</request>", profile.length ? profile : @"(none)", prompt];
        NSDictionary *out = [YTMUAIClient jsonWithSystem:kInterpretPrompt user:user schema:QuerySchema() effort:@"low" error:nil];
        if (out) {
            NSMutableDictionary *d = [out mutableCopy];
            d[@"prompt"] = prompt;
            // The picker in the app wins when it narrows the request.
            NSUInteger s = SourcesFrom(out[@"sources"], 3);
            d[@"sources"] = @(sources == 3 ? s : sources);
            if (usedAI) *usedAI = YES;
            return [YTMUVibeQuery queryWithDictionary:d];
        }
    }
    return [self localInterpret:prompt sources:sources];
}

+ (YTMURefinement *)refine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    if ([YTMUAIClient isConfigured]) {
        NSMutableString *list = [NSMutableString string];
        [titles enumerateObjectsUsingBlock:^(NSString *t, NSUInteger i, BOOL *stop) { [list appendFormat:@"%lu. %@\n", (unsigned long)i + 1, t]; }];
        NSMutableDictionary *current = [[query dictionaryValue] mutableCopy];
        current[@"sources"] = query.sources == 1 ? @"liked" : query.sources == 2 ? @"history" : @"both";
        [current removeObjectForKey:@"prompt"];
        NSString *user = [NSString stringWithFormat:@"<current_parameters>%@</current_parameters>\n<current_playlist>\n%@</current_playlist>\n<refinement>%@</refinement>",
                          [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:current options:0 error:nil] encoding:NSUTF8StringEncoding], list, text];
        NSDictionary *schema = @{@"type": @"object",
                                 @"properties": @{@"parameters": QuerySchema(),
                                                  @"swap_positions": @{@"type": @"array", @"items": @{@"type": @"integer"}},
                                                  @"remove_positions": @{@"type": @"array", @"items": @{@"type": @"integer"}},
                                                  @"explanation": @{@"type": @"string"}},
                                 @"required": @[@"parameters", @"swap_positions", @"remove_positions", @"explanation"],
                                 @"additionalProperties": @NO};
        NSString *system = [kInterpretPrompt stringByAppendingString:
            @"\n\nNow the user is refining an existing playlist. Return the full updated parameters, changing only what the refinement asks for. "
            @"If they point at specific songs (\"swap the 3rd song\", \"remove 2 and 5\"), put their 1-based positions in swap_positions or "
            @"remove_positions instead of changing parameters. explanation: a few words on what changed."];
        NSDictionary *out = [YTMUAIClient jsonWithSystem:system user:user schema:schema effort:@"low" error:nil];
        if ([out[@"parameters"] isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *d = [out[@"parameters"] mutableCopy];
            d[@"prompt"] = query.prompt;
            d[@"sources"] = @(SourcesFrom(out[@"parameters"][@"sources"], query.sources));
            YTMURefinement *r = [YTMURefinement new];
            r.query = [YTMUVibeQuery queryWithDictionary:d];
            NSMutableArray *swap = [NSMutableArray array], *remove = [NSMutableArray array];
            for (NSNumber *n in out[@"swap_positions"]) if ([n integerValue] >= 1 && [n integerValue] <= (NSInteger)titles.count) [swap addObject:@([n integerValue] - 1)];
            for (NSNumber *n in out[@"remove_positions"]) if ([n integerValue] >= 1 && [n integerValue] <= (NSInteger)titles.count) [remove addObject:@([n integerValue] - 1)];
            r.swapPositions = swap; r.removePositions = remove;
            NSMutableDictionary *was = [[query dictionaryValue] mutableCopy];
            r.queryChanged = ![[r.query dictionaryValue] isEqualToDictionary:was];
            r.explanation = [out[@"explanation"] isKindOfClass:[NSString class]] ? out[@"explanation"] : @"updated";
            if (usedAI) *usedAI = YES;
            return r;
        }
    }
    return [self localRefine:query with:text currentTitles:titles];
}

@end
