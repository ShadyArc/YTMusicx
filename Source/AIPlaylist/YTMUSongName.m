#import "YTMUSongName.h"
#import "YTMUSongCopies.h"
#import "YTMUSongLanguage.h"

static NSRegularExpression *Regex(NSString *pattern) {
    return [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
}

static NSString *Without(NSString *text, NSRegularExpression *re, NSString *instead) {
    return [re stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:instead];
}

static BOOL Has(NSString *text, NSRegularExpression *re) { return [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil; }

static NSString *Trimmed(NSString *text) { return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }

NSString *YTMUFoldedName(NSString *s) {
    NSString *folded = [[s ?: @"" lowercaseString] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSMutableString *out = [NSMutableString string];
    [folded enumerateSubstringsInRange:NSMakeRange(0, folded.length) options:NSStringEnumerationByComposedCharacterSequences
                            usingBlock:^(NSString *c, NSRange r, NSRange er, BOOL *stop) {
        if ([c rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].location != NSNotFound) [out appendString:c];
    }];
    return out;
}

// The words in text that mean another recording of a song, in a fixed order:
// "live", "remix", "live acoustic"… "" when there are none. "Remastered", "radio
// edit", "feat." and the like are the same recording, or close enough.
NSString *YTMUVersionWords(NSString *text) {
    static NSArray<NSArray *> *words; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *w = [NSMutableArray array];
        for (NSArray *pair in @[@[@"live", @"\\blive\\b"], @[@"remix", @"\\bremix|\\bmash[ -]?up\\b|\\bbootleg\\b|\\bdj\\s+mix\\b"], @[@"acoustic", @"\\bacoustic\\b"],
                                @[@"sped up", @"\\bspee?d[ -]?up\\b"], @[@"slowed", @"\\bslowed\\b"], @[@"nightcore", @"\\bnightcore\\b"],
                                @[@"instrumental", @"\\binstrumental\\b"], @[@"karaoke", @"\\bkaraoke\\b"], @[@"cover", @"\\bcover\\b"],
                                @[@"unplugged", @"\\bunplugged\\b"], @[@"demo", @"\\bdemo\\b"], @[@"reprise", @"\\breprise\\b"],
                                @[@"orchestral", @"\\borchestra"], @[@"piano", @"\\bpiano\\b"], @[@"lofi", @"\\blo[ -]?fi\\b"],
                                @[@"8d", @"\\b8d\\b"], @[@"a cappella", @"\\ba ?capp?ella\\b"]]) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pair[1] options:NSRegularExpressionCaseInsensitive error:nil];
            if (re) [w addObject:@[pair[0], re]];
        }
        words = w;
    });
    if (!text.length) return @"";
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    for (NSArray *w in words)
        if ([(NSRegularExpression *)w[1] firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) [found addObject:w[0]];
    return [found componentsJoinedByString:@" "];
}

BOOL YTMULengthsDiffer(double theirs, double mine) { return mine > 0 && theirs > 0 && fabs(theirs - mine) > MAX(10.0, 0.08 * mine); }

#pragma mark - Titles

// A title without its brackets and its last " - " when that only says which recording it is, or where it's
// from; those go to *said. "Film - Song" keeps both: that isn't the song "Film".
static NSString *BaseOf(NSString *title, NSString **said) {
    static NSRegularExpression *groups, *from; static dispatch_once_t once;
    dispatch_once(&once, ^{ groups = Regex(@"[\\(\\[]([^\\)\\]]*)[\\)\\]]"); from = Regex(@"^\\s*(from|bonus|original|theme|main|title)\\b"); });
    NSString *t = title ?: @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSTextCheckingResult *m in [groups matchesInString:t options:0 range:NSMakeRange(0, t.length)]) [parts addObject:[t substringWithRange:[m rangeAtIndex:1]]];
    NSString *base = Without(t, groups, @" ");
    NSRange dash = [base rangeOfString:@" - " options:NSBackwardsSearch];
    if (dash.location != NSNotFound && dash.location > 0) {
        NSString *last = [base substringFromIndex:NSMaxRange(dash)];
        if (YTMUVersionWords(last).length || [YTMUSongCopies isPackaging:last] || Has(last, from) || YTMULanguageNamed([NSString stringWithFormat:@"(%@)", last])) {
            [parts addObject:last];
            base = [base substringToIndex:dash.location];
        }
    }
    if (said) *said = [parts componentsJoinedByString:@" / "];
    return base;
}

static NSString *Bare(NSString *base) {
    static NSRegularExpression *featuring, *put, *spaces; static dispatch_once_t once;
    dispatch_once(&once, ^{
        featuring = Regex(@"\\s(feat\\.?|ft\\.?|featuring)\\s.*$");
        put = Regex(@"(\\s+((official|full|music|lyrics?|lyrical|hd|4k)\\s+)*(video|audio|lyrics?|lyrical|hd|hq|4k|8k|mv|m/v|visuali[sz]er)(\\s+song)?)+\\s*$");
        spaces = Regex(@"\\s+");
    });
    NSString *t = Trimmed(Without(Without(base, featuring, @""), spaces, @" ")), *left = Trimmed(Without(t, put, @""));
    return YTMUFoldedName(left).length ? left : t;
}

NSString *YTMUBareTitle(NSString *title) {
    NSString *bare = Bare(BaseOf(title, NULL));
    return YTMUFoldedName(bare).length ? bare : Trimmed(title ?: @"");
}

// Letters and digits, with what's written two ways written one way.
static NSString *Key(NSString *title) {
    static NSRegularExpression *part, *also; static dispatch_once_t once;
    dispatch_once(&once, ^{ part = Regex(@"\\b(part|pt)\\b\\.?"); also = Regex(@"\\s[&+]\\s"); });
    return YTMUFoldedName(Without(Without(title, part, @"pt"), also, @" and "));
}

// Tamil, Hindi and Sinhala in English letters are spelled as each uploader likes: "Kaadhal", "Kadhal", "Kaathal".
static NSString *Spelling(NSString *key) {
    NSMutableString *out = [NSMutableString string];
    unichar last = 0;
    for (NSUInteger i = 0; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        if (c == 'h' && last && strchr("tdkgbpjcsz", last < 128 ? last : ' ')) continue;
        if (c == 'd') c = 't';
        if (c == 'w') c = 'v';
        if (c == last && !(c >= '0' && c <= '9')) continue;
        [out appendFormat:@"%C", c];
        last = c;
    }
    return out;
}

static NSString *Digits(NSString *key) {
    static NSRegularExpression *others; static dispatch_once_t once;
    dispatch_once(&once, ^{ others = Regex(@"[^0-9]+"); });
    return Trimmed(Without(key, others, @" "));
}

// Letters to change, add or take out to get from one to the other, counted up to `most` + 1.
static NSUInteger LettersApart(NSString *a, NSString *b, NSUInteger most) {
    NSUInteger n = a.length, m = b.length;
    if ((n > m ? n - m : m - n) > most || m > 200) return most + 1;
    NSUInteger row[201];
    for (NSUInteger j = 0; j <= m; j++) row[j] = j;
    for (NSUInteger i = 1; i <= n; i++) {
        NSUInteger before = row[0];
        row[0] = i;
        for (NSUInteger j = 1; j <= m; j++) {
            NSUInteger changed = before + ([a characterAtIndex:i - 1] != [b characterAtIndex:j - 1]);
            before = row[j];
            row[j] = MIN(changed, MIN(row[j], row[j - 1]) + 1);
        }
    }
    return row[m];
}

// Whose remix it is: "Dex Ray Remix" -> "dexray"; "" when it doesn't say.
static NSString *Remixer(NSString *said) {
    static NSRegularExpression *words; static dispatch_once_t once;
    dispatch_once(&once, ^{ words = Regex(@"\\b(official|extended|original|club|radio|edit|mix|remix(ed)?|by|version|video|audio|the)\\b"); });
    for (NSString *part in [said componentsSeparatedByString:@" / "])
        if ([part rangeOfString:@"remix" options:NSCaseInsensitiveSearch].location != NSNotFound) return YTMUFoldedName(Without(part, words, @""));
    return @"";
}

NSInteger YTMUTitlesMatch(NSString *a, NSString *b, BOOL sameLength) {
    NSString *saidA = nil, *saidB = nil, *baseA = Bare(BaseOf(a, &saidA)), *baseB = Bare(BaseOf(b, &saidB));
    NSString *langA = YTMULanguageNamed(a), *langB = YTMULanguageNamed(b);
    if ((langA || langB) && ![langA isEqualToString:langB]) return 0; // sung in another language
    NSString *whoA = Remixer(saidA), *whoB = Remixer(saidB);
    if (whoA.length && whoB.length && ![whoA containsString:whoB] && ![whoB containsString:whoA]) return 0;
    if (YTMUFoldedName(a).length && [YTMUFoldedName(a) isEqualToString:YTMUFoldedName(b)]) return 3;
    NSString *keyA = Key(baseA), *keyB = Key(baseB);
    if (!keyA.length || !keyB.length) return 0; // all of it in brackets
    if ([keyA isEqualToString:keyB]) return 2;
    if (!sameLength || ![Digits(keyA) isEqualToString:Digits(keyB)]) return 0;
    NSString *spellA = Spelling(keyA), *spellB = Spelling(keyB);
    NSUInteger most = MIN(spellA.length, spellB.length) / 7;
    return MIN(keyA.length, keyB.length) >= 5 && LettersApart(spellA, spellB, most) <= most ? 1 : 0;
}

#pragma mark - Artists

static NSArray<NSString *> *WordsIn(NSString *name) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *w in [name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -_/&+,()"]]) {
        NSString *word = YTMUFoldedName(w);
        if (word.length && ![word isEqualToString:@"the"]) [out addObject:word];
    }
    return out;
}

// Whether the shorter name is whole words of the longer one, in a row: "Sol" is in "Mira Sol", not in "Solomon Dee".
static BOOL WordsWithin(NSArray<NSString *> *few, NSArray<NSString *> *many) {
    for (NSUInteger i = 0; few.count && i + few.count <= many.count; i++)
        if ([[many subarrayWithRange:NSMakeRange(i, few.count)] isEqualToArray:few]) return YES;
    return NO;
}

// A name's words, read once: the same few are compared again and again.
@interface YTMUNameWords : NSObject
@property (nonatomic, copy) NSArray<NSString *> *words;
@property (nonatomic, copy) NSString *all, *own, *spelled, *digits; // joined; without "VEVO", "Official"…; spelled one way
@end
@implementation YTMUNameWords
@end

static YTMUNameWords *Words(NSString *name) {
    static NSMutableDictionary<NSString *, YTMUNameWords *> *known; static NSRegularExpression *channel; static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSMutableDictionary dictionary]; channel = Regex(@"(vevo|official|music|topic|channel|tv)+$"); });
    NSString *key = name ?: @"";
    @synchronized (known) {
        YTMUNameWords *w = known[key];
        if (w) return w;
        w = [YTMUNameWords new];
        w.words = WordsIn(key);
        w.all = [w.words componentsJoinedByString:@""];
        w.own = Without(w.all, channel, @"");
        w.spelled = Spelling(YTMUFoldedName(key));
        w.digits = Digits(key);
        if (known.count > 8000) [known removeAllObjects];
        known[key] = w;
        return w;
    }
}

static BOOL SameArtist(NSString *a, NSString *b) {
    YTMUNameWords *x = Words(a), *y = Words(b);
    if (!x.all.length || !y.all.length) return NO;
    if ([x.all isEqualToString:y.all] || WordsWithin(x.words, y.words) || WordsWithin(y.words, x.words)) return YES;
    if ([x.own isEqualToString:y.own]) return YES; // "MiraSolVEVO"
    return MIN(x.all.length, y.all.length) >= 6 && ([x.all containsString:y.all] || [y.all containsString:x.all]); // "SidMahan" in "Sid Mahan & Band"
}

BOOL YTMUSameArtist(NSString *a, NSString *b) {
    YTMUNameWords *x = Words(a), *y = Words(b);
    if (x.digits.length && y.digits.length && ![x.digits isEqualToString:y.digits]) return NO;
    if (SameArtist(a, b)) return YES;
    NSUInteger most = MIN(x.spelled.length, y.spelled.length) / 6;
    return most && LettersApart(x.spelled, y.spelled, most) <= most;
}

NSString *YTMUSpelledTitle(NSString *title) {
    NSString *key = Key(title);
    return key.length < 5 ? key : Spelling(key); // "Bad" isn't "Bat"
}

#pragma mark -

@implementation YTMUSongName

+ (instancetype)title:(NSString *)title artists:(NSArray<NSString *> *)artists split:(BOOL)split {
    YTMUSongName *n = [self new];
    n.title = title; n.artists = artists; n.split = split;
    return n;
}

static NSArray<NSString *> *Pieces(NSString *text, NSArray<NSString *> *between) {
    NSString *all = text ?: @"";
    for (NSString *sep in between) all = [all stringByReplacingOccurrencesOfString:sep withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, all.length)];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in [all componentsSeparatedByString:@"\n"]) if (Trimmed(p).length) [out addObject:Trimmed(p)];
    return out;
}

NSArray<NSString *> *YTMUSplit(NSString *text, NSRegularExpression *at) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSUInteger from = 0;
    for (NSTextCheckingResult *m in [at matchesInString:text ?: @"" options:0 range:NSMakeRange(0, text.length)]) {
        [out addObject:[text substringWithRange:NSMakeRange(from, m.range.location - from)]];
        from = NSMaxRange(m.range);
    }
    [out addObject:[text ?: @"" substringFromIndex:from]];
    return out;
}

NSArray<NSString *> *YTMUPeopleIn(NSString *text) {
    static NSRegularExpression *between; static dispatch_once_t once;
    dispatch_once(&once, ^{ between = Regex(@", | (?:[&x•/]|feat\\.?|ft\\.?|and|vs\\.?|with)(?= )"); });
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in YTMUSplit(text, between)) if (Trimmed(p).length) [out addObject:Trimmed(p)];
    return out;
}

+ (NSArray<YTMUSongName *> *)namesOfTitle:(NSString *)title artist:(NSString *)artist credited:(NSString *)credited {
    NSMutableOrderedSet<NSString *> *artists = [NSMutableOrderedSet orderedSet];
    if (artist.length) [artists addObject:artist];
    [artists addObjectsFromArray:YTMUPeopleIn([credited componentsSeparatedByString:@" · "].firstObject)];
    NSMutableArray<YTMUSongName *> *names = [NSMutableArray arrayWithObject:[self title:title ?: @"" artists:artists.array split:NO]];
    NSArray<NSString *> *parts = Pieces(title, @[@" - ", @" – ", @" — ", @" | ", @" || ", @" // "]);
    BOOL alone = parts.count < 2; // then a looser mark may stand between them
    if (alone) parts = Pieces(title, @[@": ", @"|", @"-", @"\" by ", @"” by "]);
    if (parts.count < 2) return names;
    BOOL dashed = Pieces([title componentsSeparatedByString:@" | "].firstObject, @[@" - ", @" – ", @" — "]).count > 1;
    // Any of the first three can be the song; everyone else named, there or on the channel, can be who sings it.
    NSArray<NSNumber *> *order = @[@1, @0, @2];
    for (NSNumber *n in order) {
        NSUInteger at = n.unsignedIntegerValue;
        if (at >= parts.count || !YTMUFoldedName(YTMUBareTitle(parts[at])).length) continue;
        NSMutableOrderedSet<NSString *> *who = [NSMutableOrderedSet orderedSet];
        for (NSUInteger i = 0; i < parts.count; i++) if (i != at) { [who addObject:parts[i]]; [who addObjectsFromArray:YTMUPeopleIn(parts[i])]; }
        // The channel's own artist, unless it's "Film - Song": then the film isn't their song.
        if (!alone && (at || !dashed)) [who addObjectsFromArray:artists.array];
        [names addObject:[self title:parts[at] artists:who.array split:YES]];
    }
    return names;
}

- (BOOL)isBy:(NSString *)artist {
    for (NSString *a in self.artists) if (SameArtist(a, artist)) return YES;
    return NO;
}

- (BOOL)isTitle:(NSString *)title by:(NSString *)artist seconds:(double)theirs mine:(double)mine {
    if (YTMULengthsDiffer(theirs, mine) || ![self isBy:artist]) return NO;
    BOOL same = theirs > 0 && mine > 0 && fabs(theirs - mine) <= 3;
    return YTMUTitlesMatch(self.title, title, same) >= (self.split ? 2 : 1);
}

@end
