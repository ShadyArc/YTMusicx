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
// language's music scene ("baila", "bollywood", "kpop") or its country.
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
              @"kpop": @"ko", @"k-pop": @"ko", @"jpop": @"ja", @"j-pop": @"ja", @"cpop": @"zh", @"opm": @"tl",
              @"sri lankan": @"si", @"lankan": @"si", @"sri lanka": @"si", @"brazilian": @"pt", @"mexican": @"es",
              @"nepalese": @"ne", @"pakistani": @"ur", @"bangladeshi": @"bn", @"taiwanese": @"zh"};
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

#pragma mark - Text helpers

static NSRegularExpression *Regex(NSString *pattern) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSRegularExpression *re = [cache objectForKey:pattern];
    if (!re) {
        re = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
        if (re) [cache setObject:re forKey:pattern];
    }
    return re;
}

static NSArray<NSTextCheckingResult *> *AllMatches(NSString *pattern, NSString *text) {
    if (!text.length) return @[];
    return [Regex(pattern) matchesInString:text options:0 range:NSMakeRange(0, text.length)] ?: @[];
}

static NSTextCheckingResult *FirstMatch(NSString *pattern, NSString *text) {
    if (!text.length) return nil;
    return [Regex(pattern) firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
}

static BOOL Matches(NSString *text, NSString *pattern) {
    return FirstMatch(pattern, text) != nil;
}

// "My top songs", "my favs", "fav songs", "most played", "on repeat", "songs I play the most":
// their own favourites. ("Top 10 hits of 2012" and "best rap songs" aren't: they aren't theirs.)
static BOOL MeansFavorites(NSString *t) {
    return Matches(t, @"\\bmy (all[- ]time )?(top|fav|fave|favs|faves|favorite|favourite|favorites|favourites|most[- ]played|most listened|best|go[- ]to|bangers|jams)\\b"
                      @"|\\b(fav|fave|favs|faves|favorite|favourite|favorites|favourites) (songs|tracks|music)\\b"
                      @"|\\bmost[- ](played|listened)\\b|\\bon repeat\\b"
                      @"|\\bi (play|listen to|love|replay)( the)? most\\b|\\btop (songs|tracks) of mine\\b");
}

static NSString *Group(NSTextCheckingResult *m, NSUInteger i, NSString *text) {
    if (!m || i >= m.numberOfRanges) return nil;
    NSRange r = [m rangeAtIndex:i];
    return r.location == NSNotFound ? nil : [text substringWithRange:r];
}

static NSInteger FirstInt(NSString *text, NSString *pattern, NSUInteger group) {
    return [Group(FirstMatch(pattern, text), group, text) integerValue];
}

static NSString *Trim(NSString *s) {
    return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *Squash(NSString *s) {
    if (!s.length) return @"";
    return Trim([s stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, s.length)]);
}

// Blanks a range with spaces, keeping the text's length (and later ranges) intact.
static void Blank(NSMutableString *s, NSRange r) {
    [s replaceCharactersInRange:r withString:[@"" stringByPaddingToLength:r.length withString:@" " startingAtIndex:0]];
}

static void ReplaceAll(NSMutableString *s, NSString *pattern, NSString *(^value)(NSTextCheckingResult *m, NSString *src)) {
    NSString *src = [s copy];
    for (NSTextCheckingResult *m in AllMatches(pattern, src).reverseObjectEnumerator) {
        NSString *v = value(m, src);
        if (v) [s replaceCharactersInRange:m.range withString:v];
    }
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
    if (!v.length || [arr containsObject:v]) return arr ?: @[];
    return [(arr ?: @[]) arrayByAddingObject:v];
}
static NSArray *Remove(NSArray *arr, NSString *v) {
    NSMutableArray *m = [arr ?: @[] mutableCopy]; if (v) [m removeObject:v]; return m;
}
static NSArray *Union(NSArray *a, NSArray *b) {
    NSArray *out = a ?: @[];
    for (NSString *x in b) out = Add(out, x);
    return out;
}
static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

static NSInteger ThisYear(void) {
    return [[NSCalendar currentCalendar] component:NSCalendarUnitYear fromDate:[NSDate date]];
}

#pragma mark - Names

static NSString *NormName(NSString *s) {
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

static BOOL OccursIn(NSString *name, NSString *text) {
    if (!name.length || !text.length) return NO;
    if ([[NSString stringWithFormat:@" %@ ", text] containsString:[NSString stringWithFormat:@" %@ ", name]]) return YES;
    // "juicewrld" for "Juice WRLD" and the other way round, lined up with whole words.
    NSString *compact = [name stringByReplacingOccurrencesOfString:@" " withString:@""];
    if (compact.length < 5) return NO;
    NSArray<NSString *> *words = [text componentsSeparatedByString:@" "];
    for (NSUInteger i = 0; i < words.count; i++) {
        NSMutableString *acc = [NSMutableString string];
        for (NSUInteger j = i; j < words.count && acc.length < compact.length; j++) [acc appendString:words[j]];
        if ([acc isEqualToString:compact]) return YES;
    }
    return NO;
}

// Words that describe music rather than name an artist ("sad songs",
// "english songs", "christmas songs").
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
            "summer winter spring autumn fall night day morning evening weekend "
            "live remix remixes cover covers acoustic instrumental instrumentals karaoke slowed reverb sped nightcore mashup "
            "female male girl girls boy boys woman women man men band bands singer singers artist artists vocal vocals voice "
            "era decade decades century throwback throwbacks retro vintage nostalgic underground mainstream "
            "slow fast soft hard loud quiet short long clean explicit sad happy chill calm english" componentsSeparatedByString:@" "]];
        [m addObjectsFromArray:Moods().allKeys];
        for (NSString *k in Languages()) [m addObject:NormName(k)];
        for (NSString *g in Genres()) { [m addObject:NormName(g)]; for (NSString *syn in Genres()[g]) [m addObject:NormName(syn)]; }
        [m removeObject:@""];
        s = m;
    });
    return s;
}

// YES for a normalized phrase that can't be an artist: every word is a plain
// word or a number, or the whole phrase names a genre, language or mood.
static BOOL IsPlainPhrase(NSString *norm) {
    if (!norm.length) return YES;
    if ([PlainWords() containsObject:norm]) return YES;
    for (NSString *w in [norm componentsSeparatedByString:@" "]) {
        if (!w.length || [PlainWords() containsObject:w]) continue;
        if ([w rangeOfString:@"^\\d+(s|st|nd|rd|th)?$" options:NSRegularExpressionSearch].location != NSNotFound) continue;
        return NO;
    }
    return YES;
}

// "Juice WRLD & Marshmello", "Drake feat. Future": the whole line and each name in it.
static NSArray<NSString *> *ArtistParts(NSString *line) {
    NSString *primary = Trim(line);
    if (!primary.length) return @[];
    NSMutableOrderedSet *parts = [NSMutableOrderedSet orderedSetWithObject:primary];
    NSString *s = [primary stringByReplacingOccurrencesOfString:@"\\s*(?:,|&|\\+|\\s+x\\s+|\\bfeat\\.?|\\bft\\.?|\\bfeaturing\\b|\\bvs\\.?|\\band\\b)\\s*"
                                                     withString:@"\x01" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch
                                                          range:NSMakeRange(0, primary.length)];
    for (NSString *p in [s componentsSeparatedByString:@"\x01"]) { NSString *x = Trim(p); if (x.length >= 2) [parts addObject:x]; }
    return parts.array;
}

static NSDictionary<NSString *, NSArray *> *gArtists;          // normalized -> @[display name, @songs]
static NSDictionary<NSString *, NSString *> *gArtistsCompact;  // without spaces -> normalized

static NSArray *KnownEntry(NSString *norm) {
    NSDictionary *artists, *compact;
    @synchronized([YTMUVibeInterpreter class]) { artists = gArtists; compact = gArtistsCompact; }
    if (!norm.length || !artists.count) return nil;
    NSArray *e = artists[norm];
    if (!e && ![norm hasPrefix:@"the "]) e = artists[[@"the " stringByAppendingString:norm]];
    if (!e && [norm hasPrefix:@"the "]) e = artists[[norm substringFromIndex:4]];
    if (!e) {
        NSString *c = [norm stringByReplacingOccurrencesOfString:@" " withString:@""];
        if (c.length >= 5 && compact[c]) e = artists[compact[c]];
    }
    return e;
}

// The artist a phrase names: one in the playlist being changed, or one in the
// user's music with at least `minSongs` songs. Nil for plain words.
static NSString *ArtistNamed(NSString *phrase, NSDictionary<NSString *, NSString *> *playlist, NSInteger minSongs) {
    NSString *n = NormName(phrase);
    if (n.length < 2 || IsPlainPhrase(n)) return nil;
    if (playlist.count) {
        NSString *hit = playlist[n] ?: playlist[[@"the " stringByAppendingString:n]];
        if (hit) return hit;
        // "swift" for Taylor Swift
        if (n.length >= 4) for (NSString *key in playlist) if (OccursIn(n, key)) return playlist[key];
    }
    NSArray *e = KnownEntry(n);
    return e && [e[1] integerValue] >= minSongs ? e[0] : nil;
}

static NSDictionary<NSString *, NSString *> *ArtistsFromTitles(NSArray<NSString *> *titles) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *title in titles) {
        NSRange r = [title rangeOfString:@" — " options:NSBackwardsSearch];
        if (r.location == NSNotFound) continue;
        NSString *primary = [[[title substringFromIndex:NSMaxRange(r)] componentsSeparatedByString:@" · "] firstObject];
        for (NSString *p in ArtistParts(primary)) {
            NSString *n = NormName(p);
            if (n.length >= 2 && !out[n]) out[n] = p;
        }
    }
    return out;
}

static NSString *SongTitleOf(NSString *label) {
    NSRange r = [label rangeOfString:@" — " options:NSBackwardsSearch];
    return r.location == NSNotFound ? label : [label substringToIndex:r.location];
}

// The playlist position of a song named in a phrase ("remove lucid dreams"), -1 if none.
static NSInteger TitleIndex(NSString *phrase, NSArray<NSString *> *titles, BOOL exact) {
    NSString *n = NormName(phrase);
    if (n.length < (exact ? 2 : 4) || IsPlainPhrase(n)) return -1;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *title = SongTitleOf(titles[i]);
        NSString *bare = [title stringByReplacingOccurrencesOfString:@"\\s*[\\(\\[][^\\)\\]]*[\\)\\]]" withString:@""
                                                             options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)];
        NSString *tn = NormName(bare.length ? bare : title);
        if ([tn isEqualToString:n] || (!exact && OccursIn(n, tn))) return (NSInteger)i;
    }
    return -1;
}

static NSArray *AddName(NSArray *arr, NSString *name) {
    NSString *n = NormName(name);
    if (!n.length) return arr ?: @[];
    for (NSString *a in arr) if ([NormName(a) isEqualToString:n]) return arr;
    return [(arr ?: @[]) arrayByAddingObject:Trim(name)];
}

static NSArray *RemoveName(NSArray *arr, NSString *name) {
    NSString *n = NormName(name);
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *a in arr) {
        NSString *an = NormName(a);
        if (![an isEqualToString:n] && !(n.length >= 4 && OccursIn(n, an))) [out addObject:a];
    }
    return out;
}

static NSArray *UnionNames(NSArray *a, NSArray *b) {
    NSArray *out = a ?: @[];
    for (NSString *x in b) out = AddName(out, x);
    return out;
}

static BOOL IsExcluded(YTMUVibeQuery *q, NSString *artist) {
    NSString *n = NormName(artist);
    for (NSString *a in q.excludeArtists) { NSString *an = NormName(a); if ([an isEqualToString:n] || OccursIn(an, n)) return YES; }
    for (NSString *t in q.excludeTerms) if (OccursIn(NormName(t), n)) return YES;
    return NO;
}

static void ExcludeArtist(YTMUVibeQuery *q, NSString *artist) {
    NSString *n = NormName(artist);
    q.excludeArtists = AddName(q.excludeArtists, artist.lowercaseString);
    q.artists = RemoveName(q.artists, artist);
    q.similarArtists = RemoveName(q.similarArtists, artist);
    NSMutableArray *seeds = [NSMutableArray array];
    for (NSString *s in q.seeds) if (!OccursIn(n, NormName(s))) [seeds addObject:s];
    q.seeds = seeds;
}

// The text with the given names taken out ("twenty one pilots" isn't a song count).
static NSString *TextWithout(NSString *text, NSArray<NSString *> *names) {
    NSString *out = text ?: @"";
    for (NSString *name in names) {
        if (!name.length || !out.length) continue;
        NSString *p = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", [NSRegularExpression escapedPatternForString:Trim(name)]];
        out = [out stringByReplacingOccurrencesOfString:p withString:@" " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, out.length)];
    }
    return out;
}

// "juice wrld, drake and adele" -> its parts.
static NSArray<NSString *> *SplitList(NSString *phrase) {
    if (!phrase.length) return @[];
    NSString *s = [phrase stringByReplacingOccurrencesOfString:@"\\s*(?:,|\\band\\b|\\bor\\b|\\bnor\\b|\\bplus\\b)\\s*" withString:@"\x01"
                                                       options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, phrase.length)];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByString:@"\x01"]) { NSString *x = Trim(p); if (x.length) [out addObject:x]; }
    return out.count > 6 ? [out subarrayWithRange:NSMakeRange(0, 6)] : out;
}

// Names in a list, keeping a known name whole ("Florence and the Machine").
static NSArray<NSString *> *NamesIn(NSString *phrase, NSDictionary *playlist) {
    NSString *p = Trim(phrase);
    if (!p.length) return @[];
    if (ArtistNamed(p, playlist, 1)) return @[p];
    return SplitList(p);
}

#pragma mark - Numbers and eras

// "twenty five songs" -> "25 songs", "a dozen" -> "12".
static NSString *DigitizeNumbers(NSString *text) {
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
    ReplaceAll(s, @"\\bone\\s+(song|track)\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        return [@"1 " stringByAppendingString:Group(m, 1, src)];
    });
    return s;
}

// Songs asked for; 0 when the request gives no number or length.
// "10 songs", "ten classical english tracks", "a playlist of 10", "top 20", "2 hours".
static NSInteger CountIn(NSString *text) {
    NSString *t = DigitizeNumbers(text);
    NSArray<NSString *> *patterns = @[
        @"\\b(\\d{1,3})\\s*-\\s*(?:songs?|tracks?)\\b",
        @"\\b(\\d{1,3})\\s+(?:(?!(?:hours?|hrs?|minutes?|mins?|seconds?|secs?|bpm|years?|percent|times?)\\b)[\\p{L}\\p{M}\\p{N}&'’\\-]+\\s+){0,5}?(?:songs?|tracks?|tunes|bangers|hits|jams|pieces|numbers|records|bops|anthems|classics|ones)\\b",
        @"\\b(\\d{1,3})(?:songs?|tracks?)\\b",
        @"\\b(?:playlist|mix|list|set|selection|compilation|queue)\\s+(?:of|with)\\s+(?:about\\s+|around\\s+|like\\s+|exactly\\s+|only\\s+|just\\s+|maybe\\s+|roughly\\s+|some\\s+|approximately\\s+)?(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|hours?|hrs?|minutes?|mins?|years?|artists?|albums?|genres?))",
        @"\\b(?:top|best|greatest)\\s+(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|years?|hours?|minutes?|artists?|albums?|genres?|singers?|bands?))"];
    for (NSString *p in patterns) {
        for (NSTextCheckingResult *m in AllMatches(p, t)) {
            NSInteger n = [Group(m, 1, t) integerValue];
            if (n >= 1) return MIN(100, n);
        }
    }
    // Length in time, at about 16 songs an hour.
    if (Matches(t, @"\\b(?:an?|1)\\s+hours?\\s+and\\s+a\\s+half\\b|\\b1\\.5\\s*(?:hours?|hrs?)\\b")) return 24;
    NSTextCheckingResult *h = FirstMatch(@"\\b(\\d{1,2}(?:\\.\\d+)?)\\s*(?:hours?|hrs?|h)\\b", t);
    if (h) return MAX(1, MIN(100, (NSInteger)lround([Group(h, 1, t) doubleValue] * 16)));
    if (Matches(t, @"\\bhalf\\s+(?:an\\s+)?hour\\b")) return 8;
    if (Matches(t, @"\\b(?:an|one)\\s+hour\\b")) return 16;
    NSTextCheckingResult *mins = FirstMatch(@"\\b(\\d{1,3})\\s*(?:minutes?|mins?)\\b", t);
    if (mins) return MAX(1, MIN(100, (NSInteger)lround([Group(mins, 1, t) doubleValue] / 3.5)));
    return 0;
}

// "make it 10", "cut it to 15": a count while changing a playlist.
static NSInteger RefineCountIn(NSString *text) {
    NSString *t = DigitizeNumbers(text);
    return MIN(100, FirstInt(t, @"\\b(?:make\\s+(?:it|that|this)|only|just|cut\\s+(?:it\\s+)?(?:down\\s+)?to|trim\\s+(?:it\\s+)?(?:down\\s+)?to|limit\\s+(?:it\\s+)?to|down\\s+to|up\\s+to|reduce\\s+(?:it\\s+)?to|shorten\\s+(?:it\\s+)?to|extend\\s+(?:it\\s+)?to|expand\\s+(?:it\\s+)?to|bring\\s+it\\s+(?:up|down)\\s+to|increase\\s+(?:it\\s+)?to|i\\s+want|give\\s+me)\\s+(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|st\\b|nd\\b|rd\\b|th\\b|years?|hours?|hrs?|minutes?|mins?))", 1));
}

static BOOL HasCountCue(NSString *t) {
    return Matches(DigitizeNumbers(t), @"\\b\\d{1,3}\\b|\\b(?:hours?|minutes?|mins?|hrs?|short|long|quick|brief|few|couple|handful|lots|marathon)\\b");
}

static NSInteger DecadeStart(NSString *d) {
    NSInteger v = d.integerValue;
    if (d.length >= 4) return v;
    return v <= 20 ? 2000 + v : 1900 + v;   // "00s" 2000, "10s" 2010, "20s" 2020, "90s" 1990
}

static void DecadeSpan(NSInteger start, NSString *part, NSInteger *from, NSInteger *to) {
    NSString *p = part.lowercaseString;
    if ([p isEqualToString:@"early"]) { *from = start; *to = start + 3; }
    else if ([p hasPrefix:@"mid"]) { *from = start + 3; *to = start + 6; }
    else if ([p isEqualToString:@"late"]) { *from = start + 6; *to = start + 9; }
    else { *from = start; *to = start + 9; }
}

// Release years a request names. "2000s", "early 90s", "eighties", "from 2005"
// (that year), "2000-2010", "since 2015", "before 2000", "90s and 2000s".
static BOOL EraIn(NSString *text, NSInteger *outFrom, NSInteger *outTo) {
    NSMutableString *t = [text.lowercaseString ?: @"" mutableCopy];
    NSInteger now = ThisYear();
    NSInteger hullFrom = NSIntegerMax, hullTo = 0, openFrom = 0, openTo = NSIntegerMax;
    NSString *part = @"(?:(early|mid|late)[\\s-]+(?:the\\s+)?)?";
    NSString *decade = @"((?:19|20)\\d0|\\d0)'?s\\b";
    NSString *year = @"((?:19|20)\\d{2})\\b(?!s|'s)";

    // "since the 90s", "before the 2000s", "from the 80s onwards"
    NSString *openDecade = [NSString stringWithFormat:@"\\b(since|after|from|post|starting(?:\\s+from)?|before|pre|until|till|up\\s+to|through)\\s+(?:the\\s+)?%@\\b%@(\\s+(?:onwards?|on|and\\s+(?:later|after|up|newer|beyond)|forward))?", part, decade];
    for (NSTextCheckingResult *m in AllMatches(openDecade, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger f, e; DecadeSpan(DecadeStart(Group(m, 3, t)), Group(m, 2, t), &f, &e);
        BOOL onward = Group(m, 4, t) != nil;
        if ([word hasPrefix:@"since"] || [word hasPrefix:@"starting"] || ([word isEqualToString:@"from"] && onward)) openFrom = MAX(openFrom, f);
        else if ([word isEqualToString:@"after"] || [word isEqualToString:@"post"]) openFrom = MAX(openFrom, e + 1);
        else if ([word isEqualToString:@"before"] || [word isEqualToString:@"pre"]) openTo = MIN(openTo, f - 1);
        else if ([word isEqualToString:@"from"]) { hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e); }
        else openTo = MIN(openTo, e);
        Blank(t, m.range);
    }
    // "2010 to now"
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s*(?:-|–|—|to|till|until|through)\\s*(?:now|today|present|date|the\\s+present)\\b", t).reverseObjectEnumerator) {
        openFrom = MAX(openFrom, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    // "2000-2010", "between 1995 and 2005", "1999 to 2004"
    for (NSTextCheckingResult *m in AllMatches(@"\\b(?:from\\s+|between\\s+)?((?:19|20)\\d{2})\\s*(?:-|–|—|to|and|through|thru|till|until)\\s*((?:19|20)\\d{2}|\\d{2})\\b(?!s|'s)", t).reverseObjectEnumerator) {
        NSInteger a = [Group(m, 1, t) integerValue];
        NSString *bs = Group(m, 2, t);
        NSInteger b = bs.length == 2 ? (a / 100) * 100 + bs.integerValue : bs.integerValue;
        if (bs.length == 2 && b < a) b += 100;
        hullFrom = MIN(hullFrom, MIN(a, b)); hullTo = MAX(hullTo, MAX(a, b));
        Blank(t, m.range);
    }
    // "since 2015", "after 2010", "from 2005 onwards"; "from 2005" alone is that year.
    NSString *openYear = [NSString stringWithFormat:@"\\b(since|after|post|from|starting(?:\\s+from)?|newer\\s+than|later\\s+than|released\\s+after)\\s+%@(\\s*(?:\\+|onwards?\\b|and\\s+(?:later|after|up|newer|beyond)\\b|on\\b|forward\\b))?", year];
    for (NSTextCheckingResult *m in AllMatches(openYear, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger y = [Group(m, 2, t) integerValue];
        if ([word hasPrefix:@"since"] || [word hasPrefix:@"starting"]) openFrom = MAX(openFrom, y);
        else if ([word isEqualToString:@"from"]) {
            if (Group(m, 3, t)) openFrom = MAX(openFrom, y);
            else { hullFrom = MIN(hullFrom, y); hullTo = MAX(hullTo, y); }
        } else openFrom = MAX(openFrom, y + 1);
        Blank(t, m.range);
    }
    NSString *closeYear = [NSString stringWithFormat:@"\\b(before|pre|until|till|up\\s+to|through|older\\s+than|earlier\\s+than|released\\s+before)\\s+%@", year];
    for (NSTextCheckingResult *m in AllMatches(closeYear, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger y = [Group(m, 2, t) integerValue];
        BOOL exclusive = [word isEqualToString:@"before"] || [word isEqualToString:@"pre"] || [word hasPrefix:@"older"] || [word hasPrefix:@"earlier"] || [word hasPrefix:@"released"];
        openTo = MIN(openTo, exclusive ? y - 1 : y);
        Blank(t, m.range);
    }
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s*(?:\\+|onwards?\\b|and\\s+(?:later|after|up|newer|beyond)\\b)", t).reverseObjectEnumerator) {
        openFrom = MAX(openFrom, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s+(?:and\\s+)?(?:before|earlier|older)\\b", t).reverseObjectEnumerator) {
        openTo = MIN(openTo, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    // Decades: "2000s", "the 90s", "early 2010s", "mid-80s".
    for (NSTextCheckingResult *m in AllMatches([NSString stringWithFormat:@"\\b%@%@", part, decade], t).reverseObjectEnumerator) {
        NSInteger f, e; DecadeSpan(DecadeStart(Group(m, 2, t)), Group(m, 1, t), &f, &e);
        hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e);
        Blank(t, m.range);
    }
    NSDictionary *words = @{@"fifties": @1950, @"sixties": @1960, @"seventies": @1970, @"eighties": @1980, @"nineties": @1990,
                            @"noughties": @2000, @"aughts": @2000, @"two thousands": @2000, @"twenty tens": @2010};
    for (NSTextCheckingResult *m in AllMatches([NSString stringWithFormat:@"\\b%@(fifties|sixties|seventies|eighties|nineties|noughties|aughts|two\\s+thousands|twenty\\s+tens)\\b", part], t).reverseObjectEnumerator) {
        NSString *w = Squash(Group(m, 2, t).lowercaseString);
        NSInteger f, e; DecadeSpan([words[w] integerValue], Group(m, 1, t), &f, &e);
        if (f) { hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e); }
        Blank(t, m.range);
    }
    if (Matches(t, @"\\by2k\\b")) { hullFrom = MIN(hullFrom, 1998); hullTo = MAX(hullTo, 2003); }
    // A year on its own: "hits of 2005", "2012 songs".
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\b(?!s\\b|'s|\\s*(?:bpm|%|songs?|tracks?)\\b)", t)) {
        NSInteger y = [Group(m, 1, t) integerValue];
        if (y < 1900 || y > now + 1) continue;
        hullFrom = MIN(hullFrom, y); hullTo = MAX(hullTo, y);
    }

    BOOL hull = hullFrom != NSIntegerMax;
    if (!hull && !openFrom && openTo == NSIntegerMax) return NO;
    NSInteger from = hull ? hullFrom : 0, to = hull ? hullTo : 0;
    if (openFrom) from = MAX(from, openFrom);
    if (openTo != NSIntegerMax) to = to ? MIN(to, openTo) : openTo;
    if (from && to && from > to) {
        if (hull) { from = hullFrom; to = hullTo; }
        else { NSInteger x = from; from = to; to = x; }
    }
    if (from && from > now + 1) from = now;
    *outFrom = MAX(0, from); *outTo = MAX(0, to);
    return *outFrom || *outTo;
}

// Years from an era, or from "latest" / "throwback" words. YES if any applied.
static BOOL ApplyEra(YTMUVibeQuery *q, NSString *t) {
    NSInteger from = 0, to = 0, now = ThisYear();
    if (EraIn(t, &from, &to)) { q.yearFrom = from; q.yearTo = to; return YES; }
    if (Matches(t, @"\\bthis\\s+year\\b")) { q.yearFrom = now; q.yearTo = 0; return YES; }
    if (Matches(t, @"\\blast\\s+year\\b")) { q.yearFrom = now - 1; q.yearTo = now - 1; return YES; }
    if (Matches(t, @"\\b(?:latest|newest|new\\s+releases?|recent\\s+(?:hits|releases?)|recently\\s+released|brand\\s+new|current\\s+hits)\\b")) {
        q.yearFrom = now - 2; q.yearTo = 0; return YES;
    }
    if (Matches(t, @"\\b(?:oldies|old\\s+school|throwbacks?|retro|vintage|golden\\s+(?:era|oldies|age))\\b")) { q.yearFrom = 0; q.yearTo = now - 15; return YES; }
    return NO;
}

static BOOL HasEraCue(NSString *t) {
    return Matches(t, @"\\b(?:\\d0'?s|(?:19|20)\\d{2}|fifties|sixties|seventies|eighties|nineties|noughties|aughts|y2k|era|decade|century|old|older|oldies|retro|vintage|throwbacks?|classics?|latest|newest|recent|new\\s+releases?|this\\s+year|last\\s+year|childhood|nostalgi\\w*|golden)\\b");
}

static BOOL HasLanguageCue(NSString *t) {
    return LanguageIn(t) != nil || Matches(t, @"\\b(?:languages?|lyrics\\s+in|sung\\s+in|desi|latin[oa]?|j-?pop|c-?pop|anime|afro\\w*|arab\\w*|regional|local|native|mother\\s+tongue|foreign|indian|international)\\b");
}

#pragma mark - Vocals, tempo and the rest

static BOOL ApplyVocals(YTMUVibeQuery *q, NSString *t) {
    if (Matches(t, @"\\binstrumentals?\\b|\\bno\\s+(?:vocals|lyrics|singing|words)\\b|\\bwithout\\s+(?:vocals|lyrics|singing|words)\\b|\\bwordless\\b")) { q.vocals = @"instrumental"; return YES; }
    if (Matches(t, @"\\b(?:female|women'?s?|woman|girls?|lady|ladies)\\s+(?:vocals?|vocalists?|singers?|voices?|artists?|rappers?|singing|led|fronted|bands?|groups?)\\b|\\bsung\\s+by\\s+(?:women|a\\s+woman|girls|females?)\\b|\\bdivas?\\b")) { q.vocals = @"female"; return YES; }
    if (Matches(t, @"\\b(?:male|men'?s?|man|guys?|boys?)\\s+(?:vocals?|vocalists?|singers?|voices?|artists?|rappers?|singing|bands?|groups?)\\b|\\bsung\\s+by\\s+(?:men|a\\s+man|guys|males?)\\b")) { q.vocals = @"male"; return YES; }
    return NO;
}

static BOOL HasVocalCue(NSString *t) {
    return Matches(t, @"\\b(?:female|male|wom[ae]n|m[ae]n|girls?|guys?|boys?|lady|ladies|vocals?|vocalists?|singers?|voices?|singing|sung|instrumentals?|lyrics|wordless|divas?|rappers?)\\b");
}

static BOOL ApplyTempo(YTMUVibeQuery *q, NSString *t) {
    BOOL found = NO;
    NSTextCheckingResult *range = FirstMatch(@"(\\d{2,3})\\s*(?:-|–|to)\\s*(\\d{2,3})\\s*bpm", t);
    if (range) {
        NSInteger lo = [Group(range, 1, t) integerValue], hi = [Group(range, 2, t) integerValue];
        q.minTempo = MIN(lo, hi); q.maxTempo = MAX(lo, hi); found = YES;
    } else {
        NSInteger b = FirstInt(t, @"(\\d{2,3})\\s*bpm", 1);
        if (b) { q.minTempo = b - 8; q.maxTempo = b + 8; found = YES; }
    }
    if (HasWord(t, @"fast") || HasWord(t, @"faster") || HasWord(t, @"uptempo") || HasWord(t, @"up-tempo")) { q.minTempo = MAX(q.minTempo, 115); found = YES; }
    if (HasWord(t, @"slow") || HasWord(t, @"slower") || HasWord(t, @"downtempo")) { q.maxTempo = q.maxTempo > 0 ? MIN(q.maxTempo, 100) : 100; found = YES; }
    return found;
}

static BOOL ApplyClean(YTMUVibeQuery *q, NSString *t) {
    if (!Matches(t, @"\\b(?:clean|family[\\s-]friendly|family|for\\s+kids|kids?|kid[\\s-]friendly|child[\\s-]friendly|non[\\s-]explicit|no\\s+explicit|no\\s+swearing|no\\s+cursing|no\\s+bad\\s+words|radio\\s+edits?)\\b")) return NO;
    q.allowExplicit = NO;
    return YES;
}

static BOOL ApplyArc(YTMUVibeQuery *q, NSString *t) {
    if (Matches(t, @"build(?:s|ing)?\\s+up|warm(?:ing)?\\s+up|crescendo|get(?:ting)?\\s+hyped|ramp\\s+up")) q.arc = @"build";
    else if (Matches(t, @"wind(?:s|ing)?\\s+down|cool(?:s|ing)?\\s+down|unwind|fall\\s+asleep|come\\s+down")) q.arc = @"winddown";
    else if (Matches(t, @"slow\\s+start|\\bpeak\\b|journey|\\barc\\b|rise\\s+and\\s+fall")) q.arc = @"peak";
    else return NO;
    return YES;
}

#pragma mark - Where songs come from

static BOOL WantsNewMusic(NSString *t) {
    return Matches(t, @"\\b(?:new\\s+(?:music|songs|stuff|artists|finds|tracks|bands|singers)|fresh\\s+(?:finds|music|songs|picks|stuff)|discover\\w*|surprise\\s+me|unheard|outside\\s+(?:of\\s+)?my|not\\s+in\\s+my\\s+(?:library|history|likes|liked)|from\\s+(?:everywhere|anywhere)|explore|exploring|(?:songs?|music|stuff|tracks?|artists?|ones)\\s+(?:that\\s+)?i\\s+(?:haven'?t|have\\s+not|havent|never|don'?t|dont|do\\s+not)\\s+(?:heard|know|listened))\\b");
}

static BOOL OnlyMine(NSString *t) {
    return Matches(t, @"\\b(?:only|just)\\s+(?:from\\s+)?(?:my\\s+(?:own\\s+)?(?:songs|music|library|stuff|tracks)|songs\\s+i\\s+know|music\\s+i\\s+know|what\\s+i\\s+(?:like|know|listen))\\b|\\bnothing\\s+new\\b|\\bno\\s+new\\s+(?:songs|music|stuff|artists)\\b|\\bfrom\\s+my\\s+(?:library|music|songs|playlists?)\\b|\\bmy\\s+own\\s+(?:songs|music)\\b|\\bsongs\\s+i\\s+(?:already\\s+)?know\\b|\\bfamiliar\\b");
}

static NSString *const kLikedWords = @"\\b(?:liked|likes|favou?rites|favou?rite\\s+songs|faves|saved\\s+songs|thumbs?\\s+up|hearted)\\b";
static NSString *const kHistoryWords = @"\\b(?:history|recently\\s+played|recent(?:ly)?\\s+(?:listen\\w*|play\\w*)|been\\s+listening|played\\s+lately|listen(?:ed)?\\s+to\\s+(?:lately|recently|a\\s+lot)|what\\s+i\\s+(?:play|listen)|my\\s+plays|most\\s+played|on\\s+repeat|i\\s+play(?:ed)?\\s+(?:a\\s+lot|most))\\b";

// Picker choice plus wording. Liked, History and Both pick only from the
// user's music; Everywhere also brings songs from YouTube Music.
static void ResolveSources(YTMUVibeQuery *q, NSUInteger picked, NSString *t) {
    NSUInteger lib = picked & YTMULibrarySourceBoth;
    if (!lib) lib = YTMULibrarySourceBoth;
    BOOL everywhere = (picked & YTMULibrarySourceEverywhere) != 0;
    BOOL liked = Matches(t, kLikedWords), history = Matches(t, kHistoryWords);
    if (liked && !history) lib = YTMULibrarySourceLiked;
    else if (history && !liked) lib = YTMULibrarySourceHistory;
    else if (liked && history) lib = YTMULibrarySourceBoth;
    BOOL wantsNew = WantsNewMusic(t);
    if (OnlyMine(t)) everywhere = NO;
    else if (wantsNew) everywhere = YES;
    else if ((liked || history) && Matches(t, @"\\b(?:from|in|of|out\\s+of|using|off)\\s+(?:my\\s+)?(?:liked|likes|favou?rites|faves|saved|history|recently\\s+played|library)")) everywhere = NO;
    q.sources = lib | (everywhere ? YTMULibrarySourceEverywhere : 0);
    q.discovery = !everywhere ? 0 : wantsNew ? 0.75 : (q.seeds.count || q.artists.count) ? 0.5 : 0.4;
}

// While changing a playlist: "more new songs", "only my songs", "only from liked".
static void RefineSources(YTMUVibeQuery *q, NSString *t, NSMutableArray<NSString *> *said) {
    NSUInteger lib = q.sources & YTMULibrarySourceBoth;
    if (!lib) lib = YTMULibrarySourceBoth;
    BOOL everywhere = (q.sources & YTMULibrarySourceEverywhere) != 0;
    double discovery = q.discovery;
    if (Matches(t, @"\\b(?:only|just|from|use)\\s+(?:my\\s+)?(?:liked|likes|favou?rites|saved)")) { lib = YTMULibrarySourceLiked; [said addObject:@"from your liked songs"]; }
    else if (Matches(t, @"\\b(?:only|just|from|use)\\s+(?:my\\s+)?(?:history|recently\\s+played|recent\\s+plays)")) { lib = YTMULibrarySourceHistory; [said addObject:@"from your history"]; }
    else if (Matches(t, @"\\b(?:both|liked\\s+and\\s+history|history\\s+and\\s+liked|all\\s+my\\s+(?:songs|music))\\b")) { lib = YTMULibrarySourceBoth; [said addObject:@"from all your music"]; }
    if (OnlyMine(t) || Matches(t, @"\\b(?:less|fewer)\\s+(?:new|discover\\w*|unknown|unfamiliar)|\\bno\\s+(?:more\\s+)?new\\b")) {
        if (everywhere || discovery > 0) [said addObject:@"only your songs"];
        everywhere = NO; discovery = 0;
    } else if (WantsNewMusic(t) || Matches(t, @"\\bmore\\s+(?:new|discover\\w*|fresh|unknown|unfamiliar)\\b|\\b(?:everywhere|anywhere|whole\\s+of\\s+youtube)\\b")) {
        discovery = everywhere ? MIN(1, MAX(discovery + 0.25, 0.6)) : 0.5;
        everywhere = YES;
        [said addObject:@"more new finds"];
    }
    q.sources = lib | (everywhere ? YTMULibrarySourceEverywhere : 0);
    q.discovery = everywhere ? discovery : 0;
}

#pragma mark - What to leave out

static NSString *CleanPhrase(NSString *phrase) {
    NSString *p = Squash(phrase.lowercaseString);
    NSString *lead = @"^(?:in\\s+the\\s+mood\\s+for|a\\s+fan\\s+of|really\\s+into|into|feeling|too\\s+much|so\\s+much|much|many|any|all(?:\\s+of)?|every|each|the|those|these|that|this|of|some|songs?\\s+(?:by|from)|tracks?\\s+(?:by|from)|music\\s+(?:by|from)|stuff\\s+(?:by|from)|anything\\s+(?:by|from)|by|more)\\s+";
    NSString *trail = @"\\s+(?:songs?|tracks?|music|stuff|ones|please|at\\s+all|anymore|any\\s+more|again|in\\s+(?:it|there|here|this|the\\s+(?:playlist|list|mix))|from\\s+(?:it|here|there|the\\s+(?:playlist|list|mix)|this(?:\\s+(?:playlist|list|mix))?|my\\s+(?:playlist|list|mix)))$";
    for (int i = 0; i < 5; i++) {
        NSString *was = p;
        p = [p stringByReplacingOccurrencesOfString:lead withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)];
        p = [p stringByReplacingOccurrencesOfString:trail withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)];
        p = Trim(p);
        if ([p isEqualToString:was]) break;
    }
    return p;
}

static BOOL IsStopPhrase(NSString *p) {
    return !p.length || Matches(p, @"^(?:matter|problem|worries|idea|clue|sure|way|need|doubt|offen[cs]e|cap|than|longer|shorter|long|short|later|less|more|one|ones|it|that|this|them|those|these|me|i|you|thanks?|thank\\s+you|bad)\\b");
}

// Things the user wants gone: "no rap", "nothing too sad", "remove all Juice
// WRLD songs", "without hindi". *rest gets the text with them blanked out.
static NSArray<NSString *> *Exclusions(NSString *t, NSString **rest) {
    NSMutableString *r = [t ?: @"" mutableCopy];
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    NSArray *patterns = @[
        @"\\b(?:remove|delete|drop|cut|take\\s+out|get\\s+rid\\s+of|exclude|ban|block|kick\\s+out|ditch|no\\s+more|stop\\s+(?:playing|adding|including)|(?:i\\s+)?(?:don'?t|do\\s+not|dont)\\s+(?:add|include|want|play|put|need|like)|(?:i\\s+)?hate)\\s+(?:any\\s+more\\s+|anymore\\s+)?(.+?)(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bbut\\b|\\bplease\\b|\\bthen\\b|\\bthanks?\\b|\\bthank\\s+you\\b|$))",
        @"\\b(?:no|not|without|nothing|avoid|except|skip|less|fewer|minus|never|zero|excluding)\\s+(?:too\\s+|any\\s+|more\\s+|so\\s+|very\\s+|of\\s+the\\s+)?(.+?)(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\band\\b|\\bbut\\b|\\bplease\\b|\\bthen\\b|\\bor\\s+(?:anything|something)\\b|$))"];
    for (NSString *p in patterns) {
        NSString *src = [r copy];
        for (NSTextCheckingResult *m in AllMatches(p, src).reverseObjectEnumerator) {
            NSString *phrase = Trim(Group(m, 1, src));
            if (phrase.length) [out insertObject:phrase atIndex:0];
            Blank(r, m.range);
        }
    }
    if (rest) *rest = r;
    return out.array;
}

// "no remixes" -> "remix". Nil for words that aren't worth filtering on.
static NSString *TermFor(NSString *phrase) {
    NSDictionary *kinds = @{@"remix": @"\\bremix(?:es)?\\b", @"live": @"\\blive\\b", @"cover": @"\\bcovers?\\b", @"sped up": @"\\bsped\\s*up\\b",
                            @"slowed": @"\\bslowed\\b", @"nightcore": @"\\bnightcore\\b", @"karaoke": @"\\bkaraoke\\b", @"mashup": @"\\bmash\\s*ups?\\b",
                            @"8d": @"\\b8d\\b", @"reverb": @"\\breverb\\b", @"lyric video": @"\\blyric\\s+videos?\\b"};
    for (NSString *k in kinds) if (Matches(phrase, kinds[k])) return k;
    if (Matches(phrase, @"\\b(?:make|it|add|keep|give|play|change|swap|turn|put|let|want|need|should|could|would|can|be|is|are)\\b")) return nil;
    NSString *n = NormName(phrase);
    if (n.length < 3 || n.length > 40 || IsPlainPhrase(n) || [n componentsSeparatedByString:@" "].count > 4) return nil;
    return n;
}

// A phrase naming a mood, genre, language or kind of song. Returns how to
// describe it ("" when there's nothing to say), nil when it names none of those.
static NSString *ApplyKnownNegation(YTMUVibeQuery *q, NSString *phrase) {
    NSInteger y;
    if ((y = FirstInt(phrase, @"\\bolder\\s+than\\s+((?:19|20)\\d{2})", 1))) { q.yearFrom = y; return [NSString stringWithFormat:@"from %ld on", (long)y]; }
    if ((y = FirstInt(phrase, @"\\b(?:newer|later)\\s+than\\s+((?:19|20)\\d{2})", 1))) { q.yearTo = y; return [NSString stringWithFormat:@"up to %ld", (long)y]; }
    NSString *n = NormName(phrase);
    NSString *exactLang = Languages()[n] ?: Languages()[phrase];
    NSString *exactGenre = nil;
    for (NSString *g in Genres()) {
        if ([NormName(g) isEqualToString:n]) { exactGenre = g; break; }
        for (NSString *syn in Genres()[g]) if ([NormName(syn) isEqualToString:n]) { exactGenre = g; break; }
        if (exactGenre) break;
    }
    NSString *lang = exactLang, *genre = exactGenre;
    if (!lang && !genre) {
        if (Matches(phrase, @"\\b(?:sad|depress\\w*|dark|gloomy|crying|cry|heartbreak\\w*|melanchol\\w*|downers?)\\b")) {
            q.minValence = 0.4; if (q.valence >= 0 && q.valence < 0.45) q.valence = 0.5; return @"nothing sad";
        }
        if (Matches(phrase, @"\\b(?:intense|heavy|loud|aggressive|hype|hard|screaming|screamo|bass\\s*boosted)\\b")) { q.maxEnergy = 0.65; return @"nothing too intense"; }
        if (Matches(phrase, @"\\b(?:slow|boring|sleepy|dull)\\b")) { q.energy = MAX(q.energy, 0.55); return @"nothing slow"; }
        if (Matches(phrase, @"\\b(?:explicit|swear\\w*|cuss\\w*|curs\\w*|bad\\s+words|profan\\w*|dirty)\\b")) { q.allowExplicit = NO; return @"clean"; }
        if (Matches(phrase, @"\\b(?:vocals?|lyrics|singing|words|voices?)\\b")) { q.vocals = @"instrumental"; return @"instrumental"; }
        if (Matches(phrase, @"\\b(?:new\\s+(?:songs?|music|stuff|artists?)|discover\\w*|unknown|unfamiliar|strangers?)\\b")) return @"";
        lang = LanguageIn(phrase); genre = GenreIn(phrase);
    }
    if (lang) {
        q.excludeLanguages = Add(q.excludeLanguages, lang); q.languages = Remove(q.languages, lang);
        return [@"no " stringByAppendingString:([LanguageNames()[lang] capitalizedString] ?: lang)];
    }
    if (genre) {
        q.excludeGenres = Add(q.excludeGenres, genre); q.genres = Remove(q.genres, genre);
        return [@"no " stringByAppendingString:genre];
    }
    return nil;
}

// One thing the user wants gone: an artist, a song in the playlist, a mood,
// genre or language, or a word. Returns how to describe it, nil if nothing applied.
static NSString *ApplyExclusion(YTMUVibeQuery *q, NSString *raw, NSDictionary<NSString *, NSString *> *playlist,
                                NSArray<NSString *> *titles, NSMutableOrderedSet<NSNumber *> *removes) {
    NSString *phrase = CleanPhrase(raw);
    if (IsStopPhrase(phrase)) return nil;
    NSString *whole = ArtistNamed(phrase, playlist, 1);
    NSInteger wholeTitle = whole || !removes ? -1 : TitleIndex(phrase, titles, YES);
    NSArray *parts = whole || wholeTitle >= 0 ? @[phrase] : SplitList(phrase);
    NSMutableArray *done = [NSMutableArray array];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = CleanPhrase(parts[i]);
        if (IsStopPhrase(part)) continue;
        NSString *artist = whole ?: ArtistNamed(part, playlist, 1);
        if (artist) { ExcludeArtist(q, artist); [done addObject:[@"no " stringByAppendingString:artist]]; continue; }
        NSInteger idx = removes ? TitleIndex(part, titles, YES) : -1;
        if (idx >= 0) { [removes addObject:@(idx)]; [done addObject:[@"removed " stringByAppendingString:SongTitleOf(titles[idx])]]; continue; }
        NSString *d = ApplyKnownNegation(q, part);
        if (d) { if (d.length) [done addObject:d]; continue; }
        idx = removes ? TitleIndex(part, titles, NO) : -1;
        if (idx >= 0) { [removes addObject:@(idx)]; [done addObject:[@"removed " stringByAppendingString:SongTitleOf(titles[idx])]]; continue; }
        // Anything else is kept out of titles and artist names: an artist
        // that isn't in your music yet, "remix", "live".
        NSString *term = TermFor(part);
        if (term && ![Moods() objectForKey:term]) { q.excludeTerms = Add(q.excludeTerms, term); [done addObject:[@"no " stringByAppendingString:term]]; }
    }
    return done.count ? [done componentsJoinedByString:@", "] : nil;
}

#pragma mark - Artists asked for

// Capitalized words just before "songs" ("10 Drake songs"), for names the
// user's music doesn't have yet.
static NSString *CapitalizedName(NSArray<NSString *> *words, BOOL atStart) {
    NSMutableArray *run = [NSMutableArray array];
    for (NSInteger i = (NSInteger)words.count - 1; i >= 0; i--) {
        NSString *w = words[i];
        if (!w.length || ![[NSCharacterSet uppercaseLetterCharacterSet] characterIsMember:[w characterAtIndex:0]]) break;
        [run insertObject:w atIndex:0];
    }
    // The first word of a sentence is capitalized anyway.
    if (atStart && run.count == words.count && run.count) [run removeObjectAtIndex:0];
    NSSet *qualifiers = [NSSet setWithArray:@[@"old", @"new", @"best", @"top", @"some", @"my", @"good", @"great", @"latest", @"early", @"popular",
                                              @"famous", @"favorite", @"favourite", @"classic", @"more", @"all", @"only", @"just", @"play",
                                              @"give", @"make", @"create", @"me", @"any", @"few", @"underrated", @"greatest"]];
    while (run.count && [qualifiers containsObject:[run.firstObject lowercaseString]]) [run removeObjectAtIndex:0];
    if (!run.count || run.count > 4) return nil;
    NSString *name = [run componentsJoinedByString:@" "];
    NSString *n = NormName(name);
    if (n.length < 2 || IsPlainPhrase(n)) return nil;
    for (NSString *w in [n componentsSeparatedByString:@" "]) if (![w isEqualToString:@"the"] && [PlainWords() containsObject:w]) return nil;
    return name;
}

// Artists the request wants songs by: "10 Juice WRLD songs", "songs by Adele",
// "only Drake". `text` keeps the user's capitals. With allowUnknown, names the
// user's music doesn't have are taken when they're clearly names.
static NSArray<NSString *> *WantedArtists(NSString *text, NSDictionary<NSString *, NSString *> *playlist, BOOL allowUnknown) {
    NSArray *out = @[];
    if (!text.length) return out;
    NSString *stop = @"(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bfrom\\b|\\bin\\s+(?:the|my|a)\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bbut\\b|\\bplease\\b|\\bthat\\b|\\bwhich\\b|\\bonly\\b|\\bno\\b|\\bnot\\b|\\bexcept\\b|\\blike\\b|$))";

    // "songs by X"
    NSString *by = [@"\\b(?:songs?|tracks?|music|hits|stuff|anything|something|everything|bangers|tunes|playlist|mix|ones|classics)\\s+(?:made\\s+|sung\\s+|performed\\s+|done\\s+|written\\s+)?by\\s+(?:the\\s+artist\\s+)?(.+?)" stringByAppendingString:stop];
    for (NSTextCheckingResult *m in AllMatches(by, text)) {
        for (NSString *name in NamesIn(Group(m, 1, text), playlist)) {
            NSString *a = ArtistNamed(name, playlist, 1);
            if (!a && allowUnknown) {
                NSString *n = NormName(name);
                if (n.length >= 2 && !IsPlainPhrase(n) && [n componentsSeparatedByString:@" "].count <= 5) a = Trim(name);
            }
            if (a) out = AddName(out, a);
        }
    }
    // "only X", "just X songs" (X must be an artist the user has)
    NSString *only = [@"\\b(?:only|just|exclusively|purely|nothing\\s+but)\\s+(?:songs?\\s+by\\s+|tracks?\\s+by\\s+|music\\s+by\\s+|by\\s+)?(.+?)(?:\\s+(?:songs?|tracks?|music|stuff))?" stringByAppendingString:stop];
    for (NSTextCheckingResult *m in AllMatches(only, text)) {
        for (NSString *name in NamesIn(Group(m, 1, text), playlist)) {
            NSString *a = ArtistNamed(name, playlist, 1);
            if (a) out = AddName(out, a);
        }
    }
    // "X songs"
    NSArray *words = [Squash(text) componentsSeparatedByString:@" "];
    NSUInteger capitals = 0;
    for (NSString *w in words) if (w.length && [[NSCharacterSet uppercaseLetterCharacterSet] characterIsMember:[w characterAtIndex:0]]) capitals++;
    BOOL caseMeansNames = words.count && capitals * 10 <= words.count * 6;   // not Title Case or ALL CAPS
    NSString *negative = @"\\b(?:like|than|to|no|not|without|except|minus|remove|delete|drop|exclude|ban|skip|avoid|hate|more|similar|nothing)\\s*$";
    for (NSTextCheckingResult *m in AllMatches(@"((?:[^\\s,;:!?()]+\\s+){0,4}[^\\s,;:!?()]+)\\s+(?:songs?|tracks?|hits|music|bangers|tunes|jams|classics|essentials|discography)\\b", text)) {
        NSString *span = Group(m, 1, text);
        NSArray *w = [Squash(span) componentsSeparatedByString:@" "];
        NSString *found = nil;
        for (NSInteger k = MIN(5, (NSInteger)w.count); k >= 1 && !found; k--) {
            NSString *cand = [[w subarrayWithRange:NSMakeRange(w.count - k, k)] componentsJoinedByString:@" "];
            NSString *a = ArtistNamed(cand, playlist, 2);
            if (!a) continue;
            NSString *before = k < (NSInteger)w.count ? [[w subarrayWithRange:NSMakeRange(0, w.count - k)] componentsJoinedByString:@" "]
                                                       : [text substringToIndex:[m rangeAtIndex:1].location];
            if (!Matches(before, negative)) found = a;
            break;
        }
        if (!found && allowUnknown && caseMeansNames) {
            NSString *a = CapitalizedName(w, [m rangeAtIndex:1].location == 0 || Matches([text substringToIndex:[m rangeAtIndex:1].location], @"[.!?]\\s*$"));
            NSUInteger len = a ? [NormName(a) componentsSeparatedByString:@" "].count : 0;
            NSString *before = len && len < w.count ? [[w subarrayWithRange:NSMakeRange(0, w.count - len)] componentsJoinedByString:@" "]
                                                     : [text substringToIndex:[m rangeAtIndex:1].location];
            if (a && !Matches(before, negative)) found = a;
        }
        if (found) out = AddName(out, found);
    }
    return out;
}

#pragma mark - Seeds and "classic"

// "songs like Coldplay", "similar to Blinding Lights by The Weeknd",
// "in the style of Lana Del Rey and Mazzy Star". Returns the references
// (original spelling) and the prompt with them taken out.
static NSArray<NSString *> *ExtractSeeds(NSString *prompt, NSString **remaining) {
    NSRegularExpression *re = Regex(
        @"(?:\\b(?:songs?|music|tracks?|stuff|something|anything|playlist|vibes?|artists?|bangers|hits)\\s+(?:that\\s+(?:sounds?|feels?)\\s+)?like|\\bsimilar\\s+to|\\bin\\s+the\\s+style\\s+of|\\bsounds?\\s+like|\\binspired\\s+by|\\bthe\\s+vibe\\s+of|\\bvibes?\\s+like|^\\s*like)\\s+(.+?)(?=,|;|\\.(?:\\s|$)|\\bbut\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bfrom\\s+(?:my|the)\\b|\\bnothing\\b|\\bno\\b|$)");
    NSMutableArray *seeds = [NSMutableArray array];
    NSMutableString *rest = [prompt ?: @"" mutableCopy];
    NSArray *matches = prompt.length ? [re matchesInString:prompt options:0 range:NSMakeRange(0, prompt.length)] : @[];
    for (NSTextCheckingResult *m in matches.reverseObjectEnumerator) {
        NSString *ref = [prompt substringWithRange:[m rangeAtIndex:1]];
        for (NSString *part in [ref componentsSeparatedByString:@","]) {
            for (NSString *p in [part componentsSeparatedByString:@" and "]) {
                for (NSString *q in [p componentsSeparatedByString:@" or "]) {
                    NSString *s = Trim(q);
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

// "classical english songs from the 2000s" means classic, well-known songs,
// not orchestral music.
static BOOL MeansClassic(YTMUVibeQuery *q, NSString *t) {
    if (!HasWord(t, @"classical")) return NO;
    if (Matches(t, @"\\b(?:orchestras?|orchestral|symphon\\w*|concertos?|sonatas?|operas?|baroque|mozart|beethoven|bach|chopin|vivaldi|debussy|tchaikovsky|composers?|piano|violin|cello|carnatic|hindustani|ragas?|instrumentals?)\\b")) return NO;
    if (q.yearFrom >= 1950 || q.yearTo >= 1960) return YES;
    return [q.languages containsObject:@"en"] && Matches(t, @"\\bclassical\\s+(?:[\\p{L}'’-]+\\s+){0,2}(?:songs?|hits|bangers|anthems|tracks)\\b");
}

static NSString *ClassicVibe(NSString *vibe) {
    if (!vibe.length) return @"classic";
    NSString *v = [vibe stringByReplacingOccurrencesOfString:@"\\bclassical\\b" withString:@"classic" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, vibe.length)];
    return [v rangeOfString:@"classic" options:NSCaseInsensitiveSearch].location == NSNotFound ? [@"classic " stringByAppendingString:v] : v;
}

static NSString *EraText(YTMUVibeQuery *q) {
    if (q.yearFrom && q.yearTo) return q.yearFrom == q.yearTo ? [NSString stringWithFormat:@"%ld", (long)q.yearFrom] : [NSString stringWithFormat:@"%ld–%ld", (long)q.yearFrom, (long)q.yearTo];
    if (q.yearFrom) return [NSString stringWithFormat:@"%ld on", (long)q.yearFrom];
    if (q.yearTo) return [NSString stringWithFormat:@"up to %ld", (long)q.yearTo];
    return @"any era";
}

@implementation YTMUVibeInterpreter

+ (NSString *)languageName:(NSString *)code {
    return code.length ? LanguageNames()[code.lowercaseString] : nil;
}

+ (NSInteger)dayPartIn:(NSString *)prompt {
    NSString *p = prompt.lowercaseString ?: @"";
    // A clock time: "3am", "7 am", "10pm".
    NSRegularExpression *clock = [NSRegularExpression regularExpressionWithPattern:@"\\b(\\d{1,2})\\s?(am|pm)\\b" options:0 error:nil];
    NSTextCheckingResult *m = [clock firstMatchInString:p options:0 range:NSMakeRange(0, p.length)];
    if (m) {
        NSInteger h = [[p substringWithRange:[m rangeAtIndex:1]] integerValue] % 12;
        if ([[p substringWithRange:[m rangeAtIndex:2]] isEqualToString:@"pm"]) h += 12;
        return h >= 5 && h <= 11 ? 1 : h >= 12 && h <= 16 ? 2 : h >= 17 && h <= 20 ? 3 : 0;
    }
    NSArray<NSArray *> *words = @[@[@1, @"\\b(morning|mornings|sunrise|breakfast|wake up|waking up)\\b"],
                                  @[@2, @"\\b(afternoon|afternoons|lunch|midday)\\b"],
                                  @[@3, @"\\b(evening|evenings|sunset|dusk|dinner|after work)\\b"],
                                  @[@0, @"\\b(night|nights|late night|midnight|bedtime|tonight|after dark)\\b"]];
    for (NSArray *w in words)
        if ([p rangeOfString:w[1] options:NSRegularExpressionSearch].location != NSNotFound) return [w[0] integerValue];
    return -1;
}

static NSArray<NSString *> *NameWords(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableString *cur = [NSMutableString string];
    NSString *lower = text.lowercaseString ?: @"";
    NSCharacterSet *letters = [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i <= lower.length; i++) {
        unichar c = i < lower.length ? [lower characterAtIndex:i] : ' ';
        if ([letters characterIsMember:c]) { [cur appendFormat:@"%C", c]; continue; }
        if (cur.length) { [out addObject:[cur copy]]; [cur setString:@""]; }
    }
    return out;
}

+ (NSArray<NSString *> *)playlistNames:(NSArray<NSString *> *)names matching:(NSString *)prompt {
    static NSSet *filler; static dispatch_once_t once;
    dispatch_once(&once, ^{
        filler = [NSSet setWithArray:@[@"my", @"playlist", @"playlists", @"song", @"songs", @"music", @"mix", @"the", @"a", @"an",
                                       @"of", @"for", @"and", @"to", @"in", @"on", @"new", @"untitled"]];
    });
    NSSet *asked = [NSSet setWithArray:NameWords(prompt)];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in names) {
        NSMutableArray *meaning = [NSMutableArray array];
        for (NSString *w in NameWords(name)) {
            if ([filler containsObject:w]) continue;
            if ([w rangeOfString:@"^\\d+$" options:NSRegularExpressionSearch].location != NSNotFound) continue;
            [meaning addObject:w];
        }
        if (!meaning.count) continue;
        BOOL all = YES;
        for (NSString *w in meaning) if (![asked containsObject:w]) { all = NO; break; }
        if (all && ![out containsObject:name]) [out addObject:name];
    }
    return out;
}

+ (NSArray<NSString *> *)genreSynonyms:(NSString *)genre {
    return Genres()[genre] ?: @[genre];
}

+ (NSString *)normalizedName:(NSString *)name {
    return NormName(name);
}

+ (BOOL)normalizedName:(NSString *)name occursIn:(NSString *)text {
    return OccursIn(name, text);
}

#pragma mark - Artists in the library

+ (void)learnArtistsFrom:(NSArray<YTMUTrack *> *)tracks {
    NSMutableDictionary<NSString *, NSArray *> *names = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in tracks) {
        NSString *primary = [[t.artist ?: @"" componentsSeparatedByString:@" · "] firstObject];
        for (NSString *p in ArtistParts(primary)) {
            NSString *n = NormName(p);
            if (n.length < 2) continue;
            NSArray *e = names[n];
            names[n] = @[e ? e[0] : p, @((e ? [e[1] integerValue] : 0) + 1)];
        }
    }
    NSMutableDictionary *compact = [NSMutableDictionary dictionary];
    for (NSString *n in names) {
        NSString *c = [n stringByReplacingOccurrencesOfString:@" " withString:@""];
        if (c.length >= 5 && !compact[c]) compact[c] = n;
    }
    @synchronized(self) { gArtists = names; gArtistsCompact = compact; }
}

+ (BOOL)applyKnownArtistsTo:(YTMUVibeQuery *)q {
    if (!q.prompt.length) return NO;
    NSDictionary *before = [q dictionaryValue];
    NSString *withoutSeeds = q.prompt;
    ExtractSeeds(q.prompt, &withoutSeeds);
    NSString *t = [NSString stringWithFormat:@" %@ ", withoutSeeds.lowercaseString];
    for (NSString *raw in Exclusions(t, NULL)) {
        NSString *p = CleanPhrase(raw);
        NSString *a = ArtistNamed(p, nil, 1);
        if (a) { ExcludeArtist(q, a); continue; }
        for (NSString *part in SplitList(p)) { a = ArtistNamed(CleanPhrase(part), nil, 1); if (a) ExcludeArtist(q, a); }
    }
    NSArray *added = @[];
    for (NSString *a in WantedArtists(withoutSeeds, nil, NO)) {
        if (IsExcluded(q, a)) continue;
        NSUInteger was = q.artists.count;
        q.artists = AddName(q.artists, a);
        if (q.artists.count != was) added = [added arrayByAddingObject:a];
    }
    // A name read as a number ("twenty one pilots songs") isn't a song count.
    if (added.count) {
        NSInteger was = CountIn(t), now = CountIn(TextWithout(t, q.artists));
        if (was != now && q.count == (NSUInteger)(was ?: 25)) q.count = now ?: 25;
        q.vibeText = Squash(TextWithout(q.vibeText, added));
        if ((q.sources & YTMULibrarySourceEverywhere) && q.discovery < 0.5 && q.discovery > 0) q.discovery = 0.5;
    }
    return ![before isEqualToDictionary:[q dictionaryValue]];
}

#pragma mark - On-device interpretation

+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.prompt = prompt ?: @"";
    NSString *withoutSeeds = q.prompt;
    q.seeds = ExtractSeeds(q.prompt, &withoutSeeds);
    NSString *t = [NSString stringWithFormat:@" %@ ", withoutSeeds.lowercaseString];
    q.favorites = MeansFavorites(t);

    NSString *positive = t;
    NSArray *excluded = Exclusions(t, &positive);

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

    // Genres and languages that are wanted (not ruled out).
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
    for (NSString *name in Languages()) if (HasWord(positive, name) && ![langs containsObject:Languages()[name]]) [langs addObject:Languages()[name]];
    q.languages = langs;

    ApplyVocals(q, positive);
    ApplyTempo(q, positive);
    ApplyEra(q, positive);
    ApplyClean(q, t);
    ApplyArc(q, positive);
    for (NSString *p in excluded) ApplyExclusion(q, p, nil, nil, nil);

    // Songs by particular artists.
    for (NSString *a in WantedArtists(withoutSeeds, nil, YES)) if (!IsExcluded(q, a)) q.artists = AddName(q.artists, a);

    NSInteger n = CountIn(TextWithout(t, q.artists));
    if (n) q.count = n;

    BOOL classic = MeansClassic(q, t);
    if (classic) q.genres = Remove(q.genres, @"classical");

    ResolveSources(q, sources, [NSString stringWithFormat:@" %@ ", q.prompt.lowercaseString]);

    // Text for the vector search: the request minus what the user ruled out,
    // so "nothing too sad" doesn't pull toward sad songs.
    NSString *vibe = TextWithout(positive, q.artists);
    vibe = [vibe stringByReplacingOccurrencesOfString:@"\\b(?:from|my|liked|likes|songs?|tracks?|music|history|playlist|make|me|a|an|the|of|for|with|some|please|vocals?|give|create|build|want|need|i|can|you|could|would|era|\\d+)\\b"
                                           withString:@" " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, vibe.length)];
    vibe = Squash(vibe);
    if (!vibe.length) vibe = q.seeds.count || q.artists.count || moods.count ? @"" : Squash(TextWithout(q.prompt, q.artists));
    NSMutableArray *missing = [NSMutableArray array];
    for (NSString *mood in moods) if (!HasWord(vibe.lowercaseString, mood.lowercaseString)) [missing addObject:mood];
    if (missing.count) vibe = Squash([NSString stringWithFormat:@"%@ %@", [missing componentsJoinedByString:@" "], vibe]);
    if (classic) vibe = ClassicVibe(vibe);
    q.vibeText = vibe;
    return q;
}

#pragma mark - On-device refinement

static NSArray<NSNumber *> *Positions(NSString *t, NSUInteger count) {
    NSDictionary *words = @{@"first": @1, @"second": @2, @"third": @3, @"fourth": @4, @"fifth": @5, @"sixth": @6,
                            @"seventh": @7, @"eighth": @8, @"ninth": @9, @"tenth": @10, @"last": @(count)};
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    for (NSTextCheckingResult *m in AllMatches(@"\\b(\\d{1,3})(?:st|nd|rd|th)?\\b|\\b(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last)\\b", t)) {
        NSInteger n = [m rangeAtIndex:1].location != NSNotFound ? [Group(m, 1, t) integerValue] : [words[Group(m, 2, t).lowercaseString] integerValue];
        if (n >= 1 && n <= (NSInteger)count) [out addObject:@(n - 1)];
    }
    return out.array;
}

+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles {
    YTMURefinement *r = [YTMURefinement new];
    YTMUVibeQuery *q = [query copy];
    NSString *t = [NSString stringWithFormat:@" %@ ", (text ?: @"").lowercaseString];
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    NSDictionary *before = [query dictionaryValue];
    NSDictionary *playlist = ArtistsFromTitles(titles);
    NSMutableOrderedSet<NSNumber *> *removes = [NSMutableOrderedSet orderedSet];
    NSArray<NSNumber *> *swaps = @[];

    // Positional edits: "swap the 3rd song", "remove 2 and 5".
    BOOL positional = Matches(t, @"\\b(?:song|track|number|no\\.?|#)\\s*\\d|\\b\\d{1,3}(?:st|nd|rd|th)\\b|\\b(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last)\\s+(?:one|song|track)|\\b(?:swap|replace|change|switch|remove|drop|delete|cut)\\s+(?:the\\s+)?(?:(?:songs?|tracks?|numbers?)\\s+)?\\d");
    if (positional && Matches(t, @"\\b(?:swap|replace|change|switch)\\b")) {
        swaps = Positions(t, titles.count);
        if (swaps.count) [said addObject:[NSString stringWithFormat:@"swapped %lu song%@", (unsigned long)swaps.count, swaps.count == 1 ? @"" : @"s"]];
    } else if (positional && Matches(t, @"\\b(?:remove|drop|delete|cut|lose|take\\s+out|get\\s+rid\\s+of)\\b")) {
        NSArray *pos = Positions(t, titles.count);
        [removes addObjectsFromArray:pos];
        if (pos.count) [said addObject:[NSString stringWithFormat:@"removed %lu song%@", (unsigned long)pos.count, pos.count == 1 ? @"" : @"s"]];
    }

    // Energy and mood nudges.
    double e = q.energy < 0 ? 0.5 : q.energy;
    if (Matches(t, @"more\\s+(?:upbeat|energy|energetic|intense|hype)|faster|livelier|pick\\s+it\\s+up|pump\\s+it|more\\s+danceable|less\\s+(?:chill|slow|calm|mellow)")) {
        q.energy = Clamp01(e + 0.2); if (q.maxEnergy >= 0) q.maxEnergy = Clamp01(q.maxEnergy + 0.2);
        q.maxTempo = 0; [said addObject:@"more upbeat"];
    } else if (Matches(t, @"calmer|slower|chill(?:er)?\\b|softer|more\\s+relaxed|less\\s+(?:energetic|intense|upbeat|hype|loud)|mellower|tone\\s+it\\s+down|quieter")) {
        q.energy = Clamp01(e - 0.2); q.minTempo = 0; [said addObject:@"calmer"];
    }
    if (Matches(t, @"happier|more\\s+positive|less\\s+sad|more\\s+cheerful|brighter|less\\s+depressing")) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) + 0.2); q.minValence = 0.4; [said addObject:@"happier"];
    } else if (Matches(t, @"sadder|more\\s+emotional|moodier|darker|more\\s+melancholic|more\\s+heartbreak")) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) - 0.2); q.minValence = -1; [said addObject:@"moodier"];
    }

    // Things to take out: "remove all Juice WRLD songs", "no rap", "without hindi".
    NSString *rest = t;
    for (NSString *phrase in Exclusions(t, &rest)) {
        if (positional && Matches(phrase, @"^(?:\\s|\\d|,|&|#|and|the|songs?|tracks?|numbers?|st|nd|rd|th|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last|one|ones)*$")) continue;
        // Mood words after "less" are handled by the nudges above.
        if (Matches(phrase, @"^(?:chill|slow|calm|mellow|energetic|intense|upbeat|hype|loud|sad|depressing)$") && Matches(t, @"\\bless\\s")) continue;
        NSString *d = ApplyExclusion(q, phrase, playlist, titles, removes);
        if (d.length) [said addObject:d];
    }

    // Only some artists: "only Juice WRLD", "just Drake songs".
    NSArray *only = @[];
    NSString *onlyPattern = @"\\b(?:only|just|exclusively|nothing\\s+but)\\s+(?:songs?\\s+by\\s+|tracks?\\s+by\\s+|music\\s+by\\s+|by\\s+)?(.+?)(?:\\s+(?:songs?|tracks?|music|stuff))?(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bfrom\\b|\\bplease\\b|\\bbut\\b|\\bfor\\b|\\bin\\b|$))";
    for (NSTextCheckingResult *m in AllMatches(onlyPattern, text)) {
        for (NSString *name in NamesIn(Group(m, 1, text), playlist)) {
            NSString *a = ArtistNamed(name, playlist, 1);
            if (a) only = AddName(only, a);
        }
    }
    if (only.count) {
        q.artists = only;
        for (NSString *a in only) q.excludeArtists = RemoveName(q.excludeArtists, a);
        [said addObject:[@"only " stringByAppendingString:[only componentsJoinedByString:@", "]]];
    }

    // "more rap", "more hindi songs", "add some juice wrld"
    NSString *morePattern = @"\\b(?:more|add(?:\\s+(?:some|a\\s+few|a\\s+couple(?:\\s+of)?))?(?:\\s+more)?|extra|throw\\s+in(?:\\s+some)?|include(?:\\s+some)?|mix\\s+in(?:\\s+some)?)\\s+(?!like\\b)(?:songs?\\s+by\\s+|music\\s+by\\s+|tracks?\\s+by\\s+|stuff\\s+by\\s+)?(.+?)(?:\\s+(?:songs?|tracks?|music|stuff|ones|vibes?))?(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\band\\b|\\bbut\\b|\\bplease\\b|\\bto\\s+(?:it|the)\\b|\\bin\\s+(?:it|there)\\b|$))";
    for (NSTextCheckingResult *m in AllMatches(morePattern, rest)) {
        NSString *phrase = CleanPhrase(Group(m, 1, rest));
        if (!phrase.length) continue;
        NSString *lang = LanguageIn(phrase), *g = GenreIn(phrase), *artist = nil;
        if (lang) {
            q.languages = Add(q.languages, lang); q.excludeLanguages = Remove(q.excludeLanguages, lang);
            [said addObject:[@"more " stringByAppendingString:([LanguageNames()[lang] capitalizedString] ?: lang)]];
        } else if (g) {
            q.genres = Add(q.genres, g); q.excludeGenres = Remove(q.excludeGenres, g);
            [said addObject:[@"more " stringByAppendingString:g]];
        } else if ((artist = ArtistNamed(phrase, playlist, 1))) {
            q.similarArtists = AddName(q.similarArtists, artist.lowercaseString);
            q.excludeArtists = RemoveName(q.excludeArtists, artist);
            [said addObject:[@"more " stringByAppendingString:artist]];
        }
    }

    // "more like the 3rd song", "more like Daft Punk"
    NSTextCheckingResult *like = FirstMatch(@"\\bmore\\s+(?:songs?\\s+|stuff\\s+|music\\s+)?like\\s+(.+?)(?=,|\\.|$|\\bbut\\b)", text);
    if (like) {
        NSString *ref = Trim(Group(like, 1, text));
        NSArray *pos = Positions(ref.lowercaseString, titles.count);
        if (pos.count) ref = titles[[pos.firstObject unsignedIntegerValue]];
        else if (Matches(ref, @"^(?:this|that|it)(?:\\s+one|\\s+song)?$")) ref = nil;
        if (ref.length) {
            q.seeds = [@[ref] arrayByAddingObjectsFromArray:q.seeds.count >= 3 ? [q.seeds subarrayWithRange:NSMakeRange(0, 2)] : q.seeds];
            [said addObject:[NSString stringWithFormat:@"more like %@", ref]];
            positional = NO; swaps = @[]; [removes removeAllObjects];
        }
    }

    // Language: "english only", "only hindi", "any language".
    if (Matches(t, @"\\b(?:any|all|every|mixed?|multiple|different|other)\\s+languages?\\b")) {
        if (q.languages.count) [said addObject:@"any language"];
        q.languages = @[];
    } else {
        for (NSTextCheckingResult *m in AllMatches(@"\\b(?:only|all|just|purely|everything\\s+in|keep\\s+it|make\\s+it|switch\\s+to|change\\s+(?:it\\s+)?to)\\s+(?:in\\s+)?([\\p{L}-]+)(?:\\s+(?:songs?|music|tracks?|only))?\\b|\\b([\\p{L}-]+)\\s+only\\b", t)) {
            NSString *lang = Languages()[(Group(m, 1, t) ?: Group(m, 2, t)).lowercaseString];
            if (!lang) continue;
            q.languages = @[lang]; q.excludeLanguages = Remove(q.excludeLanguages, lang);
            [said addObject:[@"only " stringByAppendingString:([LanguageNames()[lang] capitalizedString] ?: lang)]];
            break;
        }
    }

    // Era: "make it 2000s", "only 90s", "any era".
    if (Matches(t, @"\\b(?:any|all|every|no\\s+particular)\\s+(?:era|eras|years?|decades?|time)\\b|\\bdon'?t\\s+care\\s+(?:about\\s+)?(?:the\\s+)?(?:era|year|decade)")) {
        if (q.yearFrom || q.yearTo) [said addObject:@"any era"];
        q.yearFrom = 0; q.yearTo = 0;
    } else if (!positional) {
        YTMUVibeQuery *era = [YTMUVibeQuery defaultQuery];
        if (ApplyEra(era, rest) && (era.yearFrom != q.yearFrom || era.yearTo != q.yearTo)) {
            q.yearFrom = era.yearFrom; q.yearTo = era.yearTo;
            [said addObject:EraText(q)];
        }
    }

    // Length.
    if (!positional) {
        NSInteger n = CountIn(TextWithout(t, UnionNames(q.artists, q.excludeArtists)));
        if (!n) n = RefineCountIn(t);
        if (n && n != (NSInteger)q.count) { q.count = n; [said addObject:[NSString stringWithFormat:@"%ld songs", (long)n]]; }
        else if (!n && Matches(t, @"longer|more\\s+songs|add\\s+more|extend")) { q.count = MIN(100, q.count + 10); [said addObject:@"longer"]; }
        else if (!n && Matches(t, @"shorter|fewer\\s+songs|less\\s+songs|trim\\s+it")) { q.count = MAX(5, (NSInteger)q.count - 10); [said addObject:@"shorter"]; }
    }

    // Vocals, tempo, clean, arc.
    NSString *was = q.vocals;
    if (ApplyVocals(q, rest) && ![was isEqualToString:q.vocals]) [said addObject:[q.vocals isEqualToString:@"instrumental"] ? @"instrumental" : [q.vocals stringByAppendingString:@" vocals"]];
    if (Matches(rest, @"\\d{2,3}\\s*bpm") && ApplyTempo(q, rest)) [said addObject:@"tempo"];
    if (q.allowExplicit && ApplyClean(q, t)) [said addObject:@"clean"];
    if (!q.allowExplicit && Matches(t, @"explicit\\s+(?:is\\s+)?(?:fine|ok|okay|allowed)|allow\\s+explicit|with\\s+swearing")) { q.allowExplicit = YES; [said addObject:@"explicit allowed"]; }
    NSString *arc = q.arc;
    if (ApplyArc(q, rest) && ![arc isEqualToString:q.arc]) [said addObject:@"new flow"];

    RefineSources(q, t, said);

    r.understood = said.count > 0 || swaps.count > 0 || removes.count > 0;
    // Anything else ("more like the weeknd", "rainier"): lean the vector
    // search toward it. Never toward something the user asked to take out.
    if (!r.understood && !Matches(t, @"\\b(?:remove|delete|drop|cut|take\\s+out|get\\s+rid|exclude|ban|block|no|not|without|nothing|avoid|except|skip|less|fewer|minus|never|hate|don'?t|dont|stop)\\b")) {
        q.vibeText = Squash([NSString stringWithFormat:@"%@ %@", q.vibeText ?: @"", text]);
        [said addObject:[NSString stringWithFormat:@"leaning toward \"%@\"", Trim(text)]];
        r.understood = YES;
    }

    r.query = q;
    r.queryChanged = ![[q dictionaryValue] isEqualToDictionary:before];
    r.explanation = r.understood ? [said componentsJoinedByString:@", "] : @"I couldn't tell what to change. Try “no rap” or “remove Juice WRLD”.";
    r.swapPositions = swaps ?: @[];
    r.removePositions = removes.array ?: @[];
    return r;
}

#pragma mark - AI (optional: Gemini or Claude)

static NSDictionary *QuerySchema(void) {
    NSDictionary *str = @{@"type": @"string"}, *num = @{@"type": @"number"}, *intg = @{@"type": @"integer"};
    NSDictionary *strs = @{@"type": @"array", @"items": str};
    NSDictionary *props = @{@"vibe_text": str, @"moods": strs, @"energy": num, @"valence": num, @"min_valence": num, @"max_energy": num,
                            @"min_tempo": num, @"max_tempo": num, @"genres": strs, @"exclude_genres": strs, @"exclude_terms": strs,
                            @"artists": strs, @"exclude_artists": strs, @"languages": strs, @"exclude_languages": strs,
                            @"vocals": @{@"type": @"string", @"enum": @[@"any", @"female", @"male", @"instrumental"]},
                            @"year_from": intg, @"year_to": intg, @"allow_explicit": @{@"type": @"boolean"}, @"count": intg,
                            @"arc": @{@"type": @"string", @"enum": @[@"steady", @"build", @"peak", @"winddown"]},
                            @"seeds": strs, @"similar_artists": strs, @"favorites": @{@"type": @"boolean"}};
    return @{@"type": @"object", @"properties": props, @"required": props.allKeys, @"additionalProperties": @NO};
}

static NSString *const kInterpretPrompt =
    @"You turn a music request into search parameters for a playlist engine. You never name songs: the engine picks real "
    @"tracks with your parameters. Follow the request literally and don't add wishes the user didn't express. Fill every field:\n"
    @"- count: exactly the number of songs asked for (\"10 songs\" is 10, \"a dozen\" is 12, about 16 per hour of music). 25 only when no number or length is given.\n"
    @"- artists: only when the user wants songs by particular artists (\"10 Juice WRLD songs\", \"only Drake\", \"songs by Adele\"), their names; "
    @"otherwise empty. Never list artists the user wants left out or only names as a reference for the sound.\n"
    @"- exclude_artists: artists to leave out (\"no Juice WRLD\", \"remove all Drake songs\").\n"
    @"- seeds: songs or artists named as a reference for the sound (\"songs like X\", \"similar to Y by Z\"), written \"Title by Artist\" or just the artist; otherwise empty.\n"
    @"- similar_artists: if there are seeds, up to 15 real artists that sound like them (not the seed artists themselves); otherwise empty.\n"
    @"- vibe_text: a short description of the sound and feeling to match (leave out anything ruled out).\n"
    @"- moods: 1-4 mood words.\n"
    @"- energy, valence (happiness): 0 to 1, or -1 if the request says nothing about it. min_valence / max_energy: floors and ceilings "
    @"from phrases like \"nothing too sad\" (min_valence 0.4) or \"nothing too intense\" (max_energy 0.65); -1 if none.\n"
    @"- min_tempo, max_tempo: BPM, 0 unless asked for.\n"
    @"- genres (wanted), exclude_genres: lowercase common genre names such as indie, pop, rap, rock, edm, r&b, jazz, lofi, classical, bollywood, k-pop. "
    @"\"Classical\" next to a decade or a language (\"classical english songs from the 2000s\") means classic, well-known songs, not the classical "
    @"genre: use classical only for orchestral, piano or composer music.\n"
    @"- exclude_terms: other words to keep out of titles (remix, live, cover).\n"
    @"- languages, exclude_languages: ISO 639-1 codes of the lyrics' language when the request names one (\"english songs\" is [\"en\"]); otherwise empty.\n"
    @"- year_from, year_to: release years when the request names an era (\"2000s\" is 2000 to 2009, \"from 2005\" is 2005 to 2005, "
    @"\"90s and 2000s\" is 1990 to 2009, \"since 2015\" is 2015 to 0); 0 when it names none.\n"
    @"- vocals: female, male or instrumental only when the request says so; otherwise any.\n"
    @"- allow_explicit: false only if asked for clean music.\n"
    @"- arc: steady, build, peak (slow start, peak, cool down) or winddown.\n"
    @"- favorites: true when the user wants their own favourite or most played songs, however they say it (\"my top songs\", "
    @"\"my favs\", \"what I play most\", \"my bangers\", \"stuff I keep coming back to\"); the app ranks those by how much they listen. "
    @"False for the best or top songs of a genre, an era or the charts (\"top 10 hits of 2012\").\n"
    @"Never guess a language, era, artist or vocal type the request doesn't mention.";

static NSString *JSONText(id obj) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj ?: @{} options:0 error:nil];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
}

// The AI reads loose wording; what the user spelled out comes from the rules.
static YTMUVibeQuery *MergeInterpretation(YTMUVibeQuery *ai, YTMUVibeQuery *local, NSString *t, NSUInteger picked) {
    YTMUVibeQuery *q = [ai copy];
    q.prompt = local.prompt;
    q.excludeArtists = UnionNames(ai.excludeArtists, local.excludeArtists);
    q.excludeTerms = Union(ai.excludeTerms, local.excludeTerms);
    q.excludeGenres = Union(ai.excludeGenres, local.excludeGenres);
    q.excludeLanguages = Union(local.excludeLanguages, HasLanguageCue(t) ? ai.excludeLanguages : @[]);
    q.seeds = ai.seeds.count ? ai.seeds : local.seeds;
    q.favorites = ai.favorites || local.favorites;
    // Seeds are references for the sound, not artists the songs must be by.
    NSArray *artists = @[];
    for (NSString *a in UnionNames(local.artists, ai.artists)) {
        if (IsExcluded(q, a)) continue;
        BOOL seedOnly = NO;
        for (NSString *s in q.seeds) if ([NormName(s) isEqualToString:NormName(a)]) seedOnly = YES;
        if (!seedOnly || [local.artists containsObject:a]) artists = AddName(artists, a);
    }
    q.artists = artists;

    NSInteger n = CountIn(TextWithout(t, UnionNames(q.artists, q.excludeArtists)));
    q.count = n ? n : HasCountCue(t) ? ai.count : 25;
    if (local.yearFrom || local.yearTo) { q.yearFrom = local.yearFrom; q.yearTo = local.yearTo; }
    else if (!HasEraCue(t)) { q.yearFrom = 0; q.yearTo = 0; }
    if (local.languages.count) q.languages = local.languages;
    else if (!HasLanguageCue(t)) q.languages = @[];
    if (![local.vocals isEqualToString:@"any"]) q.vocals = local.vocals;
    else if (!HasVocalCue(t)) q.vocals = @"any";
    if (local.minTempo > 0 || local.maxTempo > 0) { q.minTempo = local.minTempo; q.maxTempo = local.maxTempo; }
    if (local.minValence >= 0 && q.minValence < 0) q.minValence = local.minValence;
    if (local.maxEnergy >= 0 && q.maxEnergy < 0) q.maxEnergy = local.maxEnergy;
    q.allowExplicit = ai.allowExplicit && local.allowExplicit;
    if (![local.arc isEqualToString:@"steady"]) q.arc = local.arc;
    q.genres = Union(ai.genres, local.genres);
    if (MeansClassic(q, t)) {
        q.genres = Remove(q.genres, @"classical");
        q.energy = local.energy; q.valence = local.valence; q.maxEnergy = local.maxEnergy;
        q.minTempo = local.minTempo; q.maxTempo = local.maxTempo;
        q.vibeText = ClassicVibe(q.vibeText);
        if (![q.moods containsObject:@"classic"]) q.moods = [@[@"classic"] arrayByAddingObjectsFromArray:q.moods ?: @[]];
    }
    for (NSString *g in q.excludeGenres) q.genres = Remove(q.genres, g);
    for (NSString *l in q.excludeLanguages) q.languages = Remove(q.languages, l);
    if (!q.vibeText.length) q.vibeText = local.vibeText;
    ResolveSources(q, picked, [NSString stringWithFormat:@" %@ ", local.prompt.lowercaseString]);
    return q;
}

// The AI's answer, or nil when it doesn't come in time. The rules' reading is
// used then, so a slow connection never holds a playlist up for long.
static NSDictionary *AskAI(NSString *system, NSString *user, NSDictionary *schema, double seconds) {
    __block NSDictionary *out = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        out = [YTMUAIClient jsonWithSystem:system user:user schema:schema effort:@"low" error:nil];
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) != 0) return nil;
    return out;
}

+ (YTMUVibeQuery *)interpret:(NSString *)prompt sources:(NSUInteger)sources usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    YTMUVibeQuery *local = [self localInterpret:prompt sources:sources];
    if (![YTMUAIClient isConfigured]) return local;
    NSString *user = [NSString stringWithFormat:@"<request>%@</request>", prompt ?: @""];
    NSDictionary *out = AskAI(kInterpretPrompt, user, QuerySchema(), 15);
    if (![out isKindOfClass:[NSDictionary class]]) return local;
    NSMutableDictionary *d = [out mutableCopy];
    d[@"prompt"] = prompt ?: @"";
    [d removeObjectForKey:@"sources"];
    [d removeObjectForKey:@"discovery"];
    if (usedAI) *usedAI = YES;
    NSString *withoutSeeds = prompt ?: @"";
    ExtractSeeds(prompt, &withoutSeeds);
    NSString *t = [NSString stringWithFormat:@" %@ ", withoutSeeds.lowercaseString];
    return MergeInterpretation([YTMUVibeQuery queryWithDictionary:d], local, t, sources);
}

+ (YTMURefinement *)refine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    YTMURefinement *local = [self localRefine:query with:text currentTitles:titles];
    if (![YTMUAIClient isConfigured]) return local;

    NSMutableString *list = [NSMutableString string];
    [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) { [list appendFormat:@"%lu. %@\n", (unsigned long)i + 1, title]; }];
    NSMutableDictionary *current = [[query dictionaryValue] mutableCopy];
    [current removeObjectsForKeys:@[@"prompt", @"sources", @"discovery"]];
    NSString *user = [NSString stringWithFormat:@"<current_parameters>%@</current_parameters>\n<current_playlist>\n%@</current_playlist>\n<change>%@</change>",
                      JSONText(current), list, text ?: @""];
    NSDictionary *schema = @{@"type": @"object",
                             @"properties": @{@"parameters": QuerySchema(),
                                              @"swap_positions": @{@"type": @"array", @"items": @{@"type": @"integer"}},
                                              @"remove_positions": @{@"type": @"array", @"items": @{@"type": @"integer"}},
                                              @"explanation": @{@"type": @"string"}},
                             @"required": @[@"parameters", @"swap_positions", @"remove_positions", @"explanation"],
                             @"additionalProperties": @NO};
    NSString *system = [kInterpretPrompt stringByAppendingString:
        @"\n\nNow the user is changing an existing playlist. Return the full parameters with only what the change asks for changed: "
        @"keep everything else exactly as in current_parameters, the count included unless they ask for more, fewer or a number. "
        @"\"Remove all X songs\", \"no more X\" or \"no X\" puts X in exclude_artists and takes X out of artists and seeds. "
        @"If they point at songs by position (\"swap the 3rd song\", \"remove 2 and 5\") or by name, put their 1-based positions in "
        @"swap_positions or remove_positions instead of changing parameters. explanation: a few words on what changed."];
    NSDictionary *out = AskAI(system, user, schema, 15);
    if (![out isKindOfClass:[NSDictionary class]] || ![out[@"parameters"] isKindOfClass:[NSDictionary class]]) return local;

    NSMutableDictionary *d = [out[@"parameters"] mutableCopy];
    d[@"prompt"] = query.prompt ?: @"";
    YTMUVibeQuery *ai = [YTMUVibeQuery queryWithDictionary:d], *lq = local.query, *q = [ai copy];
    NSString *t = [NSString stringWithFormat:@" %@ ", (text ?: @"").lowercaseString];
    q.prompt = query.prompt;
    // Count, sources and anything the rules caught come from the rules.
    q.count = lq.count;
    q.sources = lq.sources; q.discovery = lq.discovery;
    q.favorites = ai.favorites || lq.favorites;
    q.excludeArtists = UnionNames(ai.excludeArtists, lq.excludeArtists);
    q.excludeTerms = Union(ai.excludeTerms, lq.excludeTerms);
    q.excludeGenres = Union(ai.excludeGenres, lq.excludeGenres);
    q.excludeLanguages = Union(lq.excludeLanguages, HasLanguageCue(t) ? ai.excludeLanguages : @[]);
    q.similarArtists = UnionNames(ai.similarArtists, lq.similarArtists);
    BOOL rulesChangedArtists = ![[lq.artists valueForKey:@"lowercaseString"] isEqualToArray:[query.artists valueForKey:@"lowercaseString"]];
    NSArray *artists = @[];
    for (NSString *a in rulesChangedArtists ? lq.artists : ai.artists) if (!IsExcluded(q, a)) artists = AddName(artists, a);
    q.artists = artists;
    for (NSString *a in q.excludeArtists) q.seeds = RemoveName(q.seeds, a);
    if (![lq.languages isEqualToArray:query.languages] || !HasLanguageCue(t)) q.languages = lq.languages;
    if (lq.yearFrom != query.yearFrom || lq.yearTo != query.yearTo || !HasEraCue(t)) { q.yearFrom = lq.yearFrom; q.yearTo = lq.yearTo; }
    if (![lq.vocals isEqualToString:query.vocals] || !HasVocalCue(t)) q.vocals = lq.vocals;
    if (lq.allowExplicit != query.allowExplicit || !Matches(t, @"explicit|clean|swear|curs|kids|family")) q.allowExplicit = lq.allowExplicit;
    for (NSString *g in q.excludeGenres) q.genres = Remove(q.genres, g);
    for (NSString *l in q.excludeLanguages) q.languages = Remove(q.languages, l);

    YTMURefinement *r = [YTMURefinement new];
    r.query = q;
    NSMutableArray *swap = [NSMutableArray array], *remove = [NSMutableArray array];
    for (id n in [out[@"swap_positions"] isKindOfClass:[NSArray class]] ? out[@"swap_positions"] : @[])
        if ([n isKindOfClass:[NSNumber class]] && [n integerValue] >= 1 && [n integerValue] <= (NSInteger)titles.count) [swap addObject:@([n integerValue] - 1)];
    for (id n in [out[@"remove_positions"] isKindOfClass:[NSArray class]] ? out[@"remove_positions"] : @[])
        if ([n isKindOfClass:[NSNumber class]] && [n integerValue] >= 1 && [n integerValue] <= (NSInteger)titles.count) [remove addObject:@([n integerValue] - 1)];
    r.swapPositions = swap.count ? swap : local.swapPositions;
    NSMutableOrderedSet *removes = [NSMutableOrderedSet orderedSetWithArray:remove];
    [removes addObjectsFromArray:local.removePositions];
    r.removePositions = removes.array;
    r.queryChanged = ![[q dictionaryValue] isEqualToDictionary:[query dictionaryValue]];
    NSString *why = [out[@"explanation"] isKindOfClass:[NSString class]] ? Trim(out[@"explanation"]) : @"";
    r.explanation = why.length ? why : local.understood ? local.explanation : @"updated";
    r.understood = YES;
    if (usedAI) *usedAI = YES;
    return r;
}

@end
