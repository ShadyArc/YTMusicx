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

NSString *YTMULanguageNamed(NSString *title) {
    static NSDictionary<NSString *, NSString *> *codes; static NSArray<NSRegularExpression *> *ways; static dispatch_once_t once;
    dispatch_once(&once, ^{
        codes = @{@"english": @"en", @"hindi": @"hi", @"spanish": @"es", @"french": @"fr", @"korean": @"ko", @"japanese": @"ja", @"punjabi": @"pa",
                  @"tamil": @"ta", @"telugu": @"te", @"urdu": @"ur", @"arabic": @"ar", @"portuguese": @"pt", @"german": @"de", @"italian": @"it",
                  @"turkish": @"tr", @"russian": @"ru", @"chinese": @"zh", @"mandarin": @"zh", @"bengali": @"bn", @"marathi": @"mr",
                  @"indonesian": @"id", @"sinhala": @"si", @"sinhalese": @"si", @"malayalam": @"ml", @"kannada": @"kn", @"gujarati": @"gu"};
        NSString *any = [codes.allKeys componentsJoinedByString:@"|"], *one = @"(version|ver\\.?|songs?|audio|video|cover|dubbed|original)";
        NSMutableArray *all = [NSMutableArray array];
        for (NSString *way in @[[NSString stringWithFormat:@"[\\(\\[|]\\s*(?:official\\s+|in\\s+)?(%@)(?:\\s+%@)*\\s*[\\)\\]|]", any, one],
                                [NSString stringWithFormat:@"\\b(%@)\\s+(?:(?:video|film|movie|album|love|folk|pop|rap)\\s+)?(?:version|ver\\.|songs?)(?![\\p{L}])", any]]) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:way options:NSRegularExpressionCaseInsensitive error:nil];
            if (re) [all addObject:re];
        }
        ways = all;
    });
    for (NSRegularExpression *re in title.length ? ways : @[]) {
        NSTextCheckingResult *m = [re firstMatchInString:title options:0 range:NSMakeRange(0, title.length)];
        if (m) return codes[[title substringWithRange:[m rangeAtIndex:1]].lowercaseString];
    }
    return nil;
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

// Languages the phone's reader doesn't know in English letters, or mixes up: Tamil comes out as Indonesian, Sinhala
// as Finnish. Theirs are looked for once it isn't one of the six above.
static NSDictionary<NSString *, NSArray *> *SpokenWords(void) {
    static NSDictionary *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        void (^add)(NSString *, NSString *) = ^(NSString *code, NSString *words) {
            d[code] = @[@12, [NSSet setWithArray:[words componentsSeparatedByString:@" "]]];
        };
        add(@"ta", @"naan nan nee ni en un enna yenna unnai unna ennai enai unai oru illai illa ille intha indha antha andha vaa vaada vaadi poda podi po da di naal nenjil nenju manasu manasula kanne kannu kadhal kaadhal kaathal uyir uyire unakku enakku unnoda ennoda pola than thaan dhan dhaan ada ean yen ellam ellaam yaaru yaar indru endru endral ondru vaazhkai kanavu penne anbe azhage illaamal vandhu vanthu vandhen pogum");
        add(@"si", @"mage oyage mama oya oyata mata numba numbe obe oba obata api ape hitha hithe hitata mage adare adarei adaren adareyi nathi nathuwa nathuwama na ne naha neda nam wage vage thiyena tiyena eka ekak eken dan den mokada kiyala kiyanna wela wenna wenne yanna enna inna ahasa gaane ma mata me duka sitha sina pem premaya jeewithe jiwithe sanda kiyapan balanna langa langata ayeth hamadama nuba nube oyai mamai");
        add(@"hi", @"hai hain mein main mai tu tum tera tere teri mera mere meri ki ka ke ko se ho hum dil pyar pyaar ishq yeh ye kya nahi nahin nai hoon hun tujhe mujhe tujhko mujhko jo bhi hi aur ek jaan sanam bina saath kabhi koi raat zindagi apna aaj kuch ab toh to na jab tak");
        add(@"pa", @"tera teri mera meri ve ni nu da di de tu main mainu tainu tenu menu ae hai naal nal kudi munda jatt sohniye yaar kinna kinni nahi oye ho gaya rehnda ohdi ohde mere tere vich vi");
        add(@"te", @"nuvvu nenu naa nee ninnu nannu neeku naaku neelo naalo leda ledu kaani undi idi adi emo prema cheli oka okka ika inka manasu manase pranam choodu chudu raa po kada ani antha anthe");
        add(@"ml", @"njan njaan nee ente ninte enne ninne enikku ninakku oru alle ille illa pole ithu athu ennum mazha manassil kannil pranayam oro aarum");
        add(@"id", @"yang aku kamu kau di dan tak ku mu ini itu dengan untuk cinta ada akan tidak hati kita dari dalam saat bila jangan hanya selalu bisa kan lagi sudah telah pergi ingin");
        add(@"tl", @"ang ng sa na ako ikaw ko mo ka hindi kung mga at lang ay pa ba ng nang aking iyong sayo sa'yo mahal puso wala may kita siya ito");
        add(@"nl", @"de het een ik je en van niet dat is mijn met wat voor jij maar zo als ze we naar nog wil jou kan zijn weet");
        add(@"sw", @"na ya wa ni kwa mimi wewe wangu yangu nakupenda mapenzi moyo sana leo kama hata lakini mpenzi wako yako naona nataka baby");
        all = d;
    });
    return all;
}

static NSArray<NSString *> *WordsOf(NSString *lyrics) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *w in [[lyrics.lowercaseString stringByReplacingOccurrencesOfString:@"’" withString:@"'"] componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \n\r\t,.!?;:()\"-¿¡"]])
        if (w.length) [words addObject:w];
    return words;
}

// How many in a hundred of the words are that language's small ones, and how many different ones there are.
static double ShareOf(NSSet *small, NSArray<NSString *> *words, NSUInteger *different) {
    NSUInteger own = 0;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *w in words) if ([small containsObject:w]) { own++; [seen addObject:w]; }
    *different = seen.count;
    return words.count ? 100.0 * own / words.count : 0;
}

static NSString *BestOf(NSDictionary<NSString *, NSArray *> *all, NSArray<NSString *> *words, NSUInteger wanted) {
    NSString *best = nil;
    double most = 0;
    for (NSString *code in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSUInteger different = 0;
        double share = ShareOf(all[code][1], words, &different);
        if (share >= [all[code][0] doubleValue] && different >= ([code isEqualToString:@"en"] ? 4 : wanted) && share > most) { most = share; best = code; }
    }
    return best;
}

static NSString *Kept(NSCache<NSString *, NSString *> *answers, NSString *key, NSString *(^find)(void)) {
    NSString *answer = [answers objectForKey:key];
    if (!answer) [answers setObject:answer = find() ?: @"" forKey:key];
    return answer.length ? answer : nil;
}

// The language its words really are in, by the small ones, whatever they were taken for; nil when that can't
// be told: Hindi or Tamil in English letters can pass for English or Spanish, but has hardly any of these
// words, or always the same few. Asked many times for every song while a playlist is made, so the answer is kept.
static NSString *ReallyIn(NSString *lyrics) {
    static NSCache<NSString *, NSString *> *answers; static dispatch_once_t once;
    if (!lyrics.length) return nil;
    dispatch_once(&once, ^{ answers = [NSCache new]; answers.countLimit = 6000; });
    return Kept(answers, lyrics, ^NSString *{
        NSArray *words = WordsOf(lyrics);
        return (words.count < 20 ? nil : BestOf(SmallWords(), words, 7)) ?: words.count < 12 ? nil : BestOf(SpokenWords(), words, 4);
    });
}

// Whether what the reader took words in English letters for can be so. What it doesn't know it takes for
// something else, and is sure of it.
static BOOL CanBe(NSString *said, NSString *lyrics) {
    if (!lyrics.length) return YES; // not from its words: the AI said it
    if (!YTMUWrittenInLatin(said)) return NO; // in letters it isn't written in
    static NSCache<NSString *, NSString *> *answers; static dispatch_once_t once;
    dispatch_once(&once, ^{ answers = [NSCache new]; answers.countLimit = 6000; });
    return Kept(answers, [said stringByAppendingString:lyrics], ^NSString *{
        NSArray *words = WordsOf(lyrics), *small = SmallWords()[said] ?: SpokenWords()[[said isEqualToString:@"ms"] ? @"id" : said];
        if (small) { // it has hardly any of that language's words
            NSUInteger different = 0;
            double share = ShareOf(small[1], words, &different);
            return share >= [small[0] doubleValue] / 2 && different >= (words.count < 20 ? 2 : 4) ? @"yes" : nil;
        }
        // The others all have letters of their own: ş, ł, ä. Tamil and Sinhala in English letters have none.
        NSUInteger own = 0;
        for (NSUInteger i = 0; i < lyrics.length; i++) {
            unichar c = [lyrics characterAtIndex:i];
            if ((c >= 0xC0 && c <= 0x24F) || (c >= 0x1E00 && c <= 0x1EFF)) own++;
        }
        return own >= 3 ? @"yes" : nil;
    }) != nil;
}

NSString *YTMUWordsLanguage(YTMUSongFeatures *f) {
    if (f.fixed[YTMUFixLanguage]) return Usual([f sungIn]);
    NSString *said = Usual(f.language), *letters = YTMUScriptLanguage(f.lyrics);
    if (letters) return said && SameLetters(said, letters) ? said : letters;
    return ReallyIn(f.lyrics) ?: (said && CanBe(said, f.lyrics) ? said : nil);
}

NSString *YTMUSongLanguageBy(YTMUSongFeatures *f, NSString *text, NSString *searched, NSString *byArtist, YTMULanguageSign *by) {
    YTMULanguageSign unused, *sign = by ?: &unused;
    *sign = YTMULanguageSure;
    if (f.fixed[YTMUFixLanguage]) return Usual([f sungIn]); // they said so
    NSString *named = YTMULanguageNamed(text);
    if (named) return named;
    NSString *letters = YTMUScriptLanguage(text), *said = YTMUWordsLanguage(f), *known = f.aiKnown ? Usual(f.aiLanguage) : nil;
    BOOL inItsLetters = !f.lyrics.length || YTMUScriptLanguage(f.lyrics);
    // Letters of one language only settle it; for shared ones, whatever tells those languages apart does.
    if (known && (!letters || SameLetters(known, letters))) return known;
    if (said && inItsLetters && !YTMUWrittenInLatin(said) && (!letters || SameLetters(said, letters))) return said;
    if (letters) {
        BOOL shared = [@[@"hi", @"ar", @"ru"] containsObject:letters];
        if (!shared) return letters;
        if (searched && SameLetters(searched, letters)) return searched;
        *sign = YTMULanguageByLetters;
        NSString *artist = byArtist.length ? byArtist : f.artistSings;
        return artist && SameLetters(artist, letters) ? artist : letters;
    }
    NSString *really = ReallyIn(f.lyrics);
    if (really) return really;
    if (searched.length) { *sign = YTMULanguageBySearch; return searched; }
    // Before its words: in English letters those often fool the reader.
    NSString *artist = byArtist.length ? byArtist : f.artistSings;
    if (artist.length) { *sign = YTMULanguageByArtist; return artist; }
    *sign = said ? YTMULanguageByWords : YTMULanguageUnknown;
    return said;
}

NSString *YTMULanguageHeard(YTMUSongFeatures *f) {
    if (f.fixed[YTMUFixLanguage]) return Usual([f sungIn]); // "none", too
    return YTMUSongLanguage(f, [NSString stringWithFormat:@"%@ %@", f.title ?: @"", f.artist ?: @""], nil, nil) ?: Usual(f.aiLanguage);
}

NSDictionary<NSString *, NSString *> *YTMUArtistLanguages(NSDictionary<NSString *, NSCountedSet *> *votes) {
    NSMutableDictionary *langs = [NSMutableDictionary dictionary];
    for (NSString *artist in votes) {
        NSCountedSet *set = votes[artist];
        NSString *top = nil; NSUInteger most = 0, total = 0;
        for (NSString *l in set) { NSUInteger c = [set countForObject:l]; total += c; if (c > most) { most = c; top = l; } }
        if (top && most * 2 > total) langs[artist] = top;
    }
    return langs;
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
