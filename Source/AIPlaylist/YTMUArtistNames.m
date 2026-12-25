#import "YTMUArtistNames.h"
#import "YTMUInnerTube.h"
#import "YTMUTextMatching.h"
#import "YTMUVocabulary.h"

static NSString *Norm(NSString *s) { return [YTMUArtistNames normalized:s]; }

static NSString *Compact(NSString *norm) { return [norm stringByReplacingOccurrencesOfString:@" " withString:@""]; }

#pragma mark - Plain words

// Words that describe music rather than name an artist ("sad songs", "christmas songs").
static NSSet<NSString *> *PlainWords(void) {
    static NSSet *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableSet *m = [NSMutableSet setWithArray:[@"song songs track tracks music tune tunes hit hits banger bangers jam jams bop bops "
            "playlist playlists mix mixes album albums single singles record records anthem anthems classic classics oldies "
            "my me i you it we us the a an some any all few more most other others different similar random same and or of in on for to "
            "best top good great greatest favorite favourite favorites favourites fav fave faves popular famous known unknown underrated "
            "new newer newest old older oldest latest recent fresh trending viral tiktok radio chart charts only just "
            "liked saved played history library everything anything something stuff ones vibe vibes mood moods "
            "love christmas xmas holiday holidays halloween easter valentine valentines wedding birthday diwali eid ramadan vesak avurudu "
            "summer winter spring autumn fall night day morning evening weekend weekends friday saturday sunday monday "
            "live remix remixes cover covers acoustic instrumental instrumentals karaoke slowed reverb sped nightcore mashup "
            "female male girl girls boy boys woman women man men band bands singer singers artist artists vocal vocals voice "
            "era decade decades century throwback throwbacks retro vintage nostalgic underground mainstream "
            "slow fast soft hard loud quiet short long clean explicit sad happy chill calm english really very super kinda pretty bit little "
            "half mostly mainly rest please play put give want need make create build one two three four five six seven eight nine ten "
            "car home house beach gym party road trip school office shower kitchen dinner lunch breakfast friends family kids parents mom dad "
            "upbeat calmer happier sadder faster slower harder softer weird cool nice perfect beautiful lyrics beat beats bass piano guitar" componentsSeparatedByString:@" "]];
        [m unionSet:YTMUVocabulary.feelingWords];
        for (NSString *k in YTMUVocabulary.languages) [m addObject:Norm(k)];
        for (NSString *g in YTMUVocabulary.genres) { [m addObject:Norm(g)]; for (NSString *syn in YTMUVocabulary.genres[g]) [m addObject:Norm(syn)]; }
        [m removeObject:@""];
        s = m;
    });
    return s;
}

// A phrase that is a genre, a language or a feeling from start to end.
static BOOL DescribesMusic(NSString *norm) {
    NSString *rest = nil;
    if ([YTMUVocabulary stylesAskedIn:norm rest:&rest].count && !Trim(rest).length) return YES;
    if ([YTMUVocabulary genresAskedIn:norm rest:&rest].count && !Trim(rest).length) return YES;
    if (YTMUVocabulary.languages[norm]) return YES;
    NSMutableString *left = [norm mutableCopy];
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) if (BlankAll(left, f.pattern) && !Trim(left).length) return YES;
    return NO;
}

#pragma mark - Known names

static NSDictionary<NSString *, NSArray *> *gArtists;          // normalized -> @[display name, @songs]
static NSDictionary<NSString *, NSString *> *gArtistsCompact;  // without spaces -> normalized
static NSDictionary<NSString *, NSString *> *gFirstNames;      // first or last name of only one artist -> normalized

static NSArray *InLibrary(NSString *norm) {
    NSDictionary *artists, *compact;
    @synchronized([YTMUArtistNames class]) { artists = gArtists; compact = gArtistsCompact; }
    if (!norm.length || !artists.count) return nil;
    NSArray *e = artists[norm];
    if (!e && ![norm hasPrefix:@"the "]) e = artists[[@"the " stringByAppendingString:norm]];
    if (!e && [norm hasPrefix:@"the "]) e = artists[[norm substringFromIndex:4]];
    if (!e) {
        NSString *c = Compact(norm);
        if (c.length >= 5 && compact[c]) e = artists[compact[c]];
    }
    return e;
}

static NSString *WellKnown(NSString *norm) {
    static NSDictionary *compact; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (NSString *k in YTMUVocabulary.knownArtists) { NSString *c = Compact(k); if (c.length >= 6 && !m[c]) m[c] = YTMUVocabulary.knownArtists[k]; }
        compact = m;
    });
    NSDictionary *known = YTMUVocabulary.knownArtists;
    NSString *hit = known[norm];
    if (!hit && [norm hasPrefix:@"the "]) hit = known[[norm substringFromIndex:4]];
    if (!hit) hit = known[[@"the " stringByAppendingString:norm]];
    if (!hit) { NSString *c = Compact(norm); if (c.length >= 6) hit = compact[c]; }
    return hit;
}

// As their own music writes it, when it has them.
static NSString *AsWritten(NSString *name) {
    NSArray *e = InLibrary(Norm(name));
    return e ? e[0] : name;
}

static NSString *Misspelled(NSString *norm) {
    NSString *c = Compact(norm);
    if (c.length < 5) return nil;
    NSUInteger most = c.length >= 9 ? 2 : 1, best = most + 1;
    NSString *found = nil;
    NSDictionary *library;
    @synchronized([YTMUArtistNames class]) { library = gArtists; }
    for (int pass = 0; pass < 2; pass++) {
        NSDictionary *names = pass ? YTMUVocabulary.knownArtists : library;
        for (NSString *key in names) {
            if ([key characterAtIndex:0] != [norm characterAtIndex:0] || (pass && [YTMUVocabulary.everydayNames containsObject:key])) continue;
            NSString *k = Compact(key);
            if (k.length < 5 || (k.length < 9 && most > 1)) continue;
            if ([PlainWords() containsObject:key]) continue;
            NSUInteger d = Apart(c, k, best - 1);
            if (d < best) { best = d; found = pass ? names[key] : names[key][0]; }
        }
    }
    return found;
}

#pragma mark - Where an artist is meant

static NSString *const kStop = @"(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bfrom\\b|\\bin\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bbut\\b|\\bplease\\b|\\bthat\\b|\\bwhich\\b|\\bonly\\b|\\bno\\b|\\bnot\\b|\\bnothing\\b|\\bexcept\\b|\\blike\\b|\\bhalf\\b|\\bthen\\b|\\d+\\s*(?:%|percent)|$))";
static NSString *const kSongWord = @"(?:songs?|tracks?|hits|music|bangers|tunes|jams|classics|essentials|discography|playlist|mix|radio|stuff|vibes?|deep\\s+cuts|b\\s?-?sides|(?:biggest|greatest|best|top|popular|famous)\\s+(?:hits|songs|tracks))";

// "queens biggest hits", "drakes songs": the apostrophe left out.
static NSString *WithoutS(NSString *phrase) {
    return phrase.length > 4 && [phrase.lowercaseString hasSuffix:@"s"] && ![phrase.lowercaseString hasSuffix:@"ss"] ? [phrase substringToIndex:phrase.length - 1] : nil;
}

static NSArray<NSValue *> *ListRanges(NSString *text, NSRange r) {
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger from = r.location;
    NSArray *cuts = [Regex(@"\\s*(?:,|&|\\+|/|\\band\\b|\\bor\\b|\\bnor\\b|\\bplus\\b|\\bno\\b)\\s*") matchesInString:text options:0 range:r];
    for (NSUInteger i = 0; i <= cuts.count; i++) {
        NSUInteger to = i < cuts.count ? [cuts[i] range].location : NSMaxRange(r);
        NSRange x = NSMakeRange(from, to - from);
        while (x.length && [text characterAtIndex:x.location] == ' ') { x.location++; x.length--; }
        while (x.length && [text characterAtIndex:NSMaxRange(x) - 1] == ' ') x.length--;
        if (x.length) [out addObject:[NSValue valueWithRange:x]];
        if (i < cuts.count) from = NSMaxRange([cuts[i] range]);
    }
    return out;
}

@implementation YTMUArtistNames

+ (NSString *)normalized:(NSString *)s {
    if (!s.length) return @"";
    static NSCharacterSet *keep; static dispatch_once_t once;
    dispatch_once(&once, ^{ keep = [NSCharacterSet alphanumericCharacterSet]; });
    NSString *f = [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    NSUInteger n = f.length;
    unichar *in = malloc(sizeof(unichar) * n), *out = malloc(sizeof(unichar) * (n + 1));
    if (!in || !out) { free(in); free(out); return @""; }
    [f getCharacters:in range:NSMakeRange(0, n)];
    NSUInteger k = 0; BOOL space = NO;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = in[i];
        BOOL before = i > 0 && [keep characterIsMember:in[i - 1]], after = i + 1 < n && [keep characterIsMember:in[i + 1]];
        if (c == '$' && (before || after)) c = 's';            // A$AP, Ke$ha, Ty Dolla $ign
        else if (c == '!' && before && after) c = 'i';         // P!nk
        if ([keep characterIsMember:c]) {
            if (space && k) out[k++] = ' ';
            space = NO;
            out[k++] = c;
        } else if (c == '\'' || c == 0x2019 || c == '.') {
            continue;                                         // "don't", "B.o.B", "Mr. Brightside"
        } else {
            space = YES;
        }
    }
    NSString *r = [[NSString alloc] initWithCharacters:out length:k];
    free(in); free(out);
    return r;
}

+ (BOOL)name:(NSString *)name occursIn:(NSString *)text {
    if (!name.length || !text.length) return NO;
    if ([[NSString stringWithFormat:@" %@ ", text] containsString:[NSString stringWithFormat:@" %@ ", name]]) return YES;
    // "juicewrld" for "Juice WRLD" and the other way round, lined up with whole words.
    NSString *compact = Compact(name);
    if (compact.length < 5) return NO;
    NSArray<NSString *> *words = [text componentsSeparatedByString:@" "];
    for (NSUInteger i = 0; i < words.count; i++) {
        NSMutableString *acc = [NSMutableString string];
        for (NSUInteger j = i; j < words.count && acc.length < compact.length; j++) [acc appendString:words[j]];
        if ([acc isEqualToString:compact]) return YES;
    }
    return NO;
}

+ (BOOL)isPlain:(NSString *)norm {
    if (!norm.length) return YES;
    if ([PlainWords() containsObject:norm]) return YES;
    for (NSString *w in [norm componentsSeparatedByString:@" "]) {
        if (!w.length || [PlainWords() containsObject:w]) continue;
        if ([w rangeOfString:@"^\\d+(s|st|nd|rd|th)?$" options:NSRegularExpressionSearch].location != NSNotFound) continue;
        return NO;
    }
    return YES;
}

+ (NSArray<NSString *> *)partsOf:(NSString *)line {
    NSString *primary = Trim(line);
    if (!primary.length) return @[];
    NSMutableOrderedSet *parts = [NSMutableOrderedSet orderedSetWithObject:primary];
    NSString *s = [primary stringByReplacingOccurrencesOfString:@"\\s*(?:,|&|\\+|\\s+x\\s+|\\bfeat\\.?|\\bft\\.?|\\bfeaturing\\b|\\bvs\\.?|\\band\\b)\\s*"
                                                     withString:@"\x01" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch
                                                          range:NSMakeRange(0, primary.length)];
    for (NSString *p in [s componentsSeparatedByString:@"\x01"]) { NSString *x = Trim(p); if (x.length >= 2) [parts addObject:x]; }
    return parts.array;
}

+ (NSArray<YTMUTrack *> *)songs:(NSArray<YTMUTrack *> *)tracks by:(NSString *)artist {
    NSString *want = Norm(artist ?: @"");
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray array];
    if (!want.length) return out;
    for (YTMUTrack *t in tracks)
        for (NSString *p in [self partsOf:[[t.artist ?: @"" componentsSeparatedByString:@" · "] firstObject]])
            if ([Norm(p) isEqualToString:want]) { [out addObject:t]; break; }
    return out;
}

+ (void)learnFrom:(NSArray<YTMUTrack *> *)tracks {
    NSMutableDictionary<NSString *, NSArray *> *names = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in tracks) {
        NSString *primary = [[t.artist ?: @"" componentsSeparatedByString:@" · "] firstObject];
        for (NSString *p in [self partsOf:primary]) {
            NSString *n = Norm(p);
            if (n.length < 2) continue;
            NSArray *e = names[n];
            names[n] = @[e ? e[0] : p, @((e ? [e[1] integerValue] : 0) + 1)];
        }
    }
    NSMutableDictionary *compact = [NSMutableDictionary dictionary], *first = [NSMutableDictionary dictionary];
    NSMutableSet *shared = [NSMutableSet set];
    for (NSString *n in names) {
        NSString *c = Compact(n);
        if (c.length >= 5 && !compact[c]) compact[c] = n;
        NSArray<NSString *> *words = [n componentsSeparatedByString:@" "];
        if (words.count < 2 || words.count > 3 || [names[n][1] integerValue] < 2) continue;
        for (NSString *w in [NSSet setWithObjects:words.firstObject, words.lastObject, nil]) {
            if (w.length < 4 || [PlainWords() containsObject:w]) continue;
            if (first[w]) [shared addObject:w];
            first[w] = n;
        }
    }
    [first removeObjectsForKeys:shared.allObjects];
    @synchronized(self) { gArtists = names; gArtistsCompact = compact; gFirstNames = first; }
}

+ (NSInteger)songsBy:(NSString *)artist {
    return [InLibrary(Norm(artist))[1] integerValue];
}

+ (NSString *)artistNamed:(NSString *)phrase loosely:(BOOL)loosely {
    NSString *n = Norm(phrase);
    if (n.length < 2) return nil;
    NSString *known = WellKnown(n);
    // The singer H.E.R., not "stuff like her".
    if ([n isEqualToString:@"her"] && ![phrase containsString:@"."] && ![phrase isEqualToString:@"HER"]) return nil;
    if ([self isPlain:n] || DescribesMusic(n)) {
        // "the weekend", "queen": only where nothing else can be meant.
        return known && loosely && [YTMUVocabulary.everydayNames containsObject:n] ? AsWritten(known) : nil;
    }
    NSArray *e = InLibrary(n);
    if (e) return e[0];
    if (known) return AsWritten(known);
    if (!loosely) return nil;
    NSDictionary *first, *library;
    @synchronized(self) { first = gFirstNames; library = gArtists; }
    if (first[n]) return library[first[n]][0];
    NSString *close = Misspelled(n);
    return close ? AsWritten(close) : nil;
}

#pragma mark - Stand-ins

// An artist's name that means nothing else, wherever it stands.
static NSString *AnywhereName(NSString *norm, NSUInteger words) {
    if ([YTMUVocabulary.everydayNames containsObject:norm]) return nil;
    NSString *known = YTMUVocabulary.knownArtists[norm];
    if (!known && [YTMUArtistNames isPlain:norm]) return nil;
    if (!known && words > 1) known = WellKnown(norm);
    if (known && (words > 1 || norm.length >= 4 || [@[@"sza", @"bts", @"arr", @"gvp", @"spb", @"dsp", @"mgk", @"abba", @"exo"] containsObject:norm])) return AsWritten(known);
    NSArray *e = words > 1 ? InLibrary(norm) : nil;
    return e && [e[1] integerValue] >= 2 && !DescribesMusic(norm) ? e[0] : nil;
}

+ (NSString *)standIns:(NSString *)text names:(NSDictionary<NSString *, NSString *> **)out {
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    NSString *(^standIn)(NSString *) = ^NSString *(NSString *name) {
        for (NSString *k in names) if ([Norm(names[k]) isEqualToString:Norm(name)]) return k;
        NSString *k = [NSString stringWithFormat:@"zq%c%c", (char)('a' + (names.count / 26) % 26), (char)('a' + names.count % 26)];
        names[k] = name;
        return k;
    };
    NSMutableString *t = [text ?: @"" mutableCopy];

    // Names that can't mean anything else.
    NSArray<NSTextCheckingResult *> *words = AllMatches(@"[^\\s,;:?()\"“”/&+]+", t);
    NSMutableArray<NSArray *> *found = [NSMutableArray array];
    for (NSUInteger i = 0; i < words.count;) {
        NSUInteger step = 1;
        for (NSUInteger k = MIN(6u, words.count - i); k >= 1; k--) {
            NSRange r = NSUnionRange(words[i].range, words[i + k - 1].range);
            NSString *span = [t substringWithRange:r];
            if (k > 1 && [span rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@";:?()/"]].location != NSNotFound) continue;
            span = [span stringByReplacingOccurrencesOfString:@"['’]s$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, span.length)];
            NSString *n = Norm(span);
            if (!n.length) continue;
            NSString *name = AnywhereName(n, [n componentsSeparatedByString:@" "].count);
            if (!name) continue;
            // "Drake, The Weeknd" are two names even when a song credits both.
            if ([span containsString:@","] && !YTMUVocabulary.knownArtists[n]) continue;
            [found addObject:@[[NSValue valueWithRange:NSMakeRange(r.location, [span hasSuffix:@"."] ? r.length - 1 : r.length)], name]];
            step = k;
            break;
        }
        i += step;
    }
    for (NSArray *f in found.reverseObjectEnumerator) [t replaceCharactersInRange:[f[0] rangeValue] withString:standIn(f[1])];

    // Names where an artist is clearly meant.
    NSArray *places = @[
        @[[NSString stringWithFormat:@"\\b(?:best|hits|classics|essentials|rest|most|songs)\\s+of\\s+(?!the\\b|my\\b)(.+?)%@", kStop], @YES],
        @[@"(?:^|,)\\s*([^\\s,;]+(?:\\s+[^\\s,;]+){0,3}?)(?:['’]?s)?\\s+(?:biggest|greatest|best|top|most\\s+(?:popular|famous))\\s+(?:hits|songs|tracks|bangers)\\b", @YES],
        @[[NSString stringWithFormat:@"\\bby\\s+(?:the\\s+artists?\\s+)?(?!the\\s+(?:pool|beach|sea|fire|fireplace|lake|ocean|river|campfire|bonfire|end|time|window|way)\\b)(.+?)%@", kStop], @YES],
        @[[NSString stringWithFormat:@"\\b(?:only|just|exclusively|purely|nothing\\s+but)\\s+(?:%@\\s+(?:by|from)\\s+|by\\s+|from\\s+)?(.+?)(?:\\s+%@)?%@", kSongWord, kSongWord, kStop], @YES],
        @[[NSString stringWithFormat:@"\\b(?:no|not|without|except|skip|remove|delete|drop|exclude|ban|avoid|hate|no\\s+more|less)\\s+(?:any\\s+(?:more\\s+)?|more\\s+|all\\s+(?:the\\s+)?|%@\\s+(?:by|from)\\s+)?(.+?)(?:\\s+%@)?%@", kSongWord, kSongWord, kStop], @YES],
        @[[NSString stringWithFormat:@"(?:\\b%@\\s+(?:that\\s+(?:sounds?|feels?)\\s+)?like|\\bsimilar\\s+to|\\bin\\s+the\\s+style\\s+of|\\bsounds?\\s+like|\\binspired\\s+by|\\bvibes?\\s+of|(?:^|,)\\s*like)\\s+(.+?)%@", kSongWord, kStop], @YES],
        @[[NSString stringWithFormat:@"\\b(?:more|add(?:\\s+(?:some|a\\s+few))?|include|play|half|mostly|mainly|\\d+\\s*(?:%%|percent))\\s+(?:some\\s+|more\\s+)?(.+?)(?:\\s+%@)?%@", kSongWord, kStop], @NO]];
    for (NSArray *p in places) {
        for (NSTextCheckingResult *m in AllMatches(p[0], [t copy]).reverseObjectEnumerator) {
            for (NSValue *v in ListRanges(t, [m rangeAtIndex:1]).reverseObjectEnumerator) {
                NSString *phrase = [t substringWithRange:v.rangeValue];
                if (names[phrase] || [phrase componentsSeparatedByString:@" "].count > 6) continue;
                NSString *bare = [phrase stringByReplacingOccurrencesOfString:@"^(?:some|any|all|the\\s+artist)\\s+" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, phrase.length)];
                NSString *name = [self artistNamed:bare loosely:[p[1] boolValue]], *bareName = WithoutS(bare);
                if (!name && bareName && ![self isPlain:Norm(bare)]) name = [self artistNamed:bareName loosely:[p[1] boolValue] && [YTMUVocabulary.everydayNames containsObject:Norm(bareName)]];
                if (name) [t replaceCharactersInRange:v.rangeValue withString:standIn(name)];
            }
        }
    }
    // "X songs": the longest name just before.
    for (NSTextCheckingResult *m in AllMatches([NSString stringWithFormat:@"((?:[^\\s,;:!?()]+\\s+){0,4}[^\\s,;:!?()]+)\\s+%@\\b", kSongWord], [t copy]).reverseObjectEnumerator) {
        NSString *span = [t substringWithRange:[m rangeAtIndex:1]];
        NSArray<NSTextCheckingResult *> *w = AllMatches(@"\\S+", span);
        for (NSUInteger i = 0; i < w.count; i++) {
            NSRange r = NSMakeRange(w[i].range.location, span.length - w[i].range.location);
            NSString *phrase = [span substringWithRange:r];
            if (names[phrase]) break;
            NSString *n = Norm(phrase), *name = [self artistNamed:phrase loosely:NO], *bareName = WithoutS(phrase);
            if (!name && bareName && ![self isPlain:n] && (name = [self artistNamed:bareName loosely:NO])) n = Norm(bareName);
            if (!name && [YTMUVocabulary.everydayNames containsObject:n] && ![self isPlain:n]) name = AsWritten(WellKnown(n));
            // One song in their music isn't enough to read a word as a name.
            if (!name || (!WellKnown(n) && [self songsBy:name] < 2)) {
                if (n.length < 7 || [self isPlain:n] || DescribesMusic(n)) continue;
                name = Misspelled(n);
                if (!name) continue;
                name = AsWritten(name);
            }
            [t replaceCharactersInRange:NSMakeRange([m rangeAtIndex:1].location + r.location, r.length) withString:standIn(name)];
            break;
        }
    }
    // Nothing but names: "50 cent", "queen and abba".
    NSTextCheckingResult *all = FirstMatch(@"^\\s*(?:(?:can\\s+you\\s+|please\\s+|just\\s+|i\\s+want(?:\\s+to\\s+(?:hear|listen\\s+to))?\\s+|give\\s+me\\s+|play\\s+(?:me\\s+)?|put\\s+on\\s+|make\\s+(?:me\\s+)?(?:a\\s+)?|some\\s+|a\\s+)*)(.+?)(?:\\s+please)?\\s*[.!]?\\s*$", t);
    if (all) {
        NSArray<NSValue *> *list = ListRanges(t, [all rangeAtIndex:1]);
        NSMutableArray *hits = [NSMutableArray array];
        for (NSValue *v in list) {
            NSString *phrase = [t substringWithRange:v.rangeValue], *name = names[phrase] ?: [self artistNamed:phrase loosely:YES];
            if (!name) break;
            [hits addObject:name];
        }
        if (hits.count == list.count) for (NSUInteger i = list.count; i-- > 0;) [t replaceCharactersInRange:[list[i] rangeValue] withString:standIn(hits[i])];
    }
    if (out) *out = names;
    return t;
}

+ (NSString *)text:(NSString *)text withNames:(NSDictionary<NSString *, NSString *> *)names {
    NSString *t = text ?: @"";
    for (NSString *k in names) t = [t stringByReplacingOccurrencesOfString:k withString:names[k] options:NSCaseInsensitiveSearch range:NSMakeRange(0, t.length)];
    return t;
}
@end
