#import "YTMUSongLanguage.h"
#import "YTMUSongFixes.h"

static BOOL HasAny(NSString *text, NSString *letters) {
    return [text.lowercaseString rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:letters]].location != NSNotFound;
}

NSString *YTMUScriptLanguage(NSString *text) {
    static const struct { unichar lo, hi; const char *code; } ranges[] = {
        {0x0D80, 0x0DFF, "si"}, {0x0B80, 0x0BFF, "ta"}, {0x0D00, 0x0D7F, "ml"}, {0x0C00, 0x0C7F, "te"},
        {0x0C80, 0x0CFF, "kn"}, {0x0980, 0x09FF, "bn"}, {0x0A00, 0x0A7F, "pa"}, {0x0A80, 0x0AFF, "gu"},
        {0x0900, 0x097F, "hi"}, {0x0E00, 0x0E7F, "th"}, {0x0E80, 0x0EFF, "lo"}, {0x1000, 0x109F, "my"},
        {0x1780, 0x17FF, "km"}, {0xAC00, 0xD7AF, "ko"}, {0x1100, 0x11FF, "ko"}, {0x3040, 0x30FF, "ja"},
        {0x4E00, 0x9FFF, "zh"}, {0x0600, 0x06FF, "ar"}, {0x0590, 0x05FF, "he"}, {0x0370, 0x03FF, "el"},
        {0x0400, 0x04FF, "ru"},
    };
    const NSUInteger n = sizeof(ranges) / sizeof(ranges[0]);
    NSUInteger counts[sizeof(ranges) / sizeof(ranges[0])] = {0};
    NSUInteger len = MIN(text.length, (NSUInteger)200);
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 0x0370) continue;
        for (NSUInteger r = 0; r < n; r++) if (c >= ranges[r].lo && c <= ranges[r].hi) { counts[r]++; break; }
    }
    NSUInteger best = NSNotFound, most = 1;
    for (NSUInteger r = 0; r < n; r++) if (counts[r] > most) { most = counts[r]; best = r; }
    if (best == NSNotFound) return nil;
    NSString *code = @(ranges[best].code);
    // Languages that share an alphabet have letters of their own in it.
    if ([code isEqualToString:@"ar"]) return HasAny(text, @"ٹڈڑںےہھ") ? @"ur" : HasAny(text, @"پچژگیک") ? @"fa" : code;
    if ([code isEqualToString:@"ru"]) return HasAny(text, @"іїєґ") ? @"uk" : code;
    // Japanese titles mix kana with kanji: any kana means Japanese.
    if ([code isEqualToString:@"zh"]) for (NSUInteger r = 0; r < n; r++) if (counts[r] && !strcmp(ranges[r].code, "ja")) return @"ja";
    return code;
}

// Close enough for a song in one to be taken for the other.
BOOL YTMULanguagesAlike(NSString *a, NSString *b) {
    for (NSString *alike in @[@"sv no da nb nn", @"es pt gl ca", @"id ms", @"cs sk", @"hr sr bs sl", @"de nl af"]) {
        NSArray *codes = [alike componentsSeparatedByString:@" "];
        if ([codes containsObject:a ?: @""] && [codes containsObject:b ?: @""]) return YES;
    }
    return NO;
}

BOOL YTMUWrittenInLatin(NSString *code) {
    static NSSet *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[@"en", @"es", @"fr", @"de", @"it", @"pt", @"nl", @"sv", @"no", @"nb", @"da", @"fi", @"is",
                                  @"pl", @"cs", @"sk", @"sl", @"hr", @"bs", @"ro", @"hu", @"tr", @"id", @"ms", @"tl", @"sw",
                                  @"vi", @"ca", @"eu", @"gl", @"ga", @"cy", @"af", @"et", @"lv", @"lt", @"sq", @"mt", @"so",
                                  @"yo", @"ig", @"ha", @"zu", @"xh", @"mi", @"haw"]];
    });
    return [s containsObject:code];
}

// Apple tells Chinese and Norwegian apart further than anyone asks for them.
static NSString *Usual(NSString *code) {
    if (!code.length) return nil;
    if ([code hasPrefix:@"zh"]) return @"zh";
    return [code isEqualToString:@"nb"] || [code isEqualToString:@"nn"] ? @"no" : code;
}

static BOOL SameLetters(NSString *a, NSString *b) {
    if ([a isEqualToString:b]) return YES;
    static NSArray<NSSet *> *families; static dispatch_once_t once;
    dispatch_once(&once, ^{
        families = @[[NSSet setWithObjects:@"hi", @"mr", @"ne", nil], [NSSet setWithObjects:@"ar", @"ur", @"fa", nil],
                     [NSSet setWithObjects:@"ru", @"uk", @"bg", @"sr", @"mk", @"kk", @"mn", nil]];
    });
    for (NSSet *f in families) if ([f containsObject:a] && [f containsObject:b]) return YES;
    return NO;
}

// Its small words, and the least share of a text they make up when it really is in that language.
static NSDictionary<NSString *, NSArray *> *SmallWords(void) {
    static NSDictionary *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        void (^add)(NSString *, NSUInteger, NSString *) = ^(NSString *code, NSUInteger share, NSString *words) {
            d[code] = @[@(share), [NSSet setWithArray:[words componentsSeparatedByString:@" "]]];
        };
        add(@"en", 18, @"the you and my of that with your for was this are what but just know when have we it's i'm don't can't like love got");
        add(@"es", 25, @"que de no la el los las y en mi tu te me yo lo un una por con se si es para como pero más ya sin ti eres soy está estoy porque cuando todo del al su");
        add(@"pt", 25, @"que de não eu o a e você me meu minha um uma com por pra se no na do da é mas tudo sem mais quando vai tá os as em");
        add(@"fr", 25, @"je de le la les et tu que pas un une est dans mon ma mes moi toi c'est j'ai des en pour qui sur on ne plus au du ce il elle sans");
        add(@"it", 25, @"che di non e la il un una mi ti per con sono ma come io te è più nel della se lo le ho hai sei senza quando gli");
        add(@"de", 25, @"ich und die der das du nicht ist ein eine mit wir mich mir es in den auf zu dich dir wie so mein von für bin bist nur");
        all = d;
    });
    return all;
}

// The language its words really are in, by the small ones, whatever they were taken for; nil when that can't
// be told: Hindi or Tamil in English letters can pass for English or Spanish, but has hardly any of these
// words, or always the same few. Asked many times for every song while a playlist is made, so the answer is kept.
static NSString *ReallyIn(NSString *lyrics) {
    static NSCache<NSString *, NSString *> *answers; static dispatch_once_t once;
    if (!lyrics.length) return nil;
    dispatch_once(&once, ^{ answers = [NSCache new]; answers.countLimit = 6000; });
    NSString *before = [answers objectForKey:lyrics];
    if (before) return before.length ? before : nil;
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *w in [[lyrics.lowercaseString stringByReplacingOccurrencesOfString:@"’" withString:@"'"] componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \n\r\t,.!?;:()\"-¿¡"]])
        if (w.length) [words addObject:w];
    NSString *best = nil;
    double most = 0;
    if (words.count >= 20) for (NSString *code in SmallWords()) {
        NSArray *small = SmallWords()[code];
        NSUInteger own = 0;
        NSMutableSet *different = [NSMutableSet set];
        for (NSString *w in words) if ([small[1] containsObject:w]) { own++; [different addObject:w]; }
        double share = 100.0 * own / words.count;
        if (share >= [small[0] doubleValue] && different.count >= ([code isEqualToString:@"en"] ? 4 : 7) && share > most) { most = share; best = code; }
    }
    [answers setObject:best ?: @"" forKey:lyrics];
    return best;
}

NSString *YTMUSongLanguageBy(YTMUSongFeatures *f, NSString *text, NSString *searched, NSString *byArtist, YTMULanguageSign *by) {
    YTMULanguageSign unused, *sign = by ?: &unused;
    *sign = YTMULanguageSure;
    if (f.fixed[YTMUFixLanguage]) return Usual([f sungIn]); // they said so
    NSString *letters = YTMUScriptLanguage(text), *said = Usual(f.language), *known = f.aiKnown ? Usual(f.aiLanguage) : nil;
    // Letters of one language only settle it; for shared ones, whatever tells those languages apart does.
    if (known && (!letters || SameLetters(known, letters))) return known;
    if (said && !YTMUWrittenInLatin(said) && (!letters || SameLetters(said, letters))) return said;
    if (letters) {
        BOOL shared = [@[@"hi", @"ar", @"ru"] containsObject:letters];
        if (!shared) return letters;
        if (searched && SameLetters(searched, letters)) return searched;
        *sign = YTMULanguageByLetters;
        return byArtist && SameLetters(byArtist, letters) ? byArtist : letters;
    }
    NSString *really = ReallyIn(f.lyrics);
    if (really) return really;
    if (searched.length) { *sign = YTMULanguageBySearch; return searched; }
    // Before its words: in English letters those often fool the reader.
    if (byArtist.length) { *sign = YTMULanguageByArtist; return byArtist; }
    *sign = said ? YTMULanguageByWords : YTMULanguageUnknown;
    return said;
}

NSString *YTMUSongLanguage(YTMUSongFeatures *f, NSString *text, NSString *searched, NSString *byArtist) {
    return YTMUSongLanguageBy(f, text, searched, byArtist, NULL);
}

NSInteger YTMULanguageMatch(NSString *language, BOOL onlyLetters, NSArray<NSString *> *wanted) {
    NSString *l = Usual(language);
    if (!l) return 0;
    if ([wanted containsObject:l]) return 1;
    if (onlyLetters) for (NSString *w in wanted) if (SameLetters(l, w)) return 0;
    return -1;
}
