#import "YTMUVibeQuery.h"
#import "YTMUVocabulary.h"
#import "YTMUInnerTube.h"

@implementation YTMUPoint {
    @package
    NSString *_text;
    NSDictionary *_without;
}
@synthesize text = _text, without = _without;
+ (instancetype)kind:(NSString *)kind text:(NSString *)text {
    YTMUPoint *p = [self new];
    p->_kind = [kind copy]; p->_text = [text copy];
    return p;
}
@end

const NSUInteger YTMUMostSongs = 300;

@implementation YTMUVibeQuery

+ (instancetype)defaultQuery {
    YTMUVibeQuery *q = [YTMUVibeQuery new];
    q.prompt = @""; q.vibeText = @""; q.moods = @[];
    q.energy = -1; q.valence = -1; q.minValence = -1; q.maxEnergy = -1;
    q.minTempo = 0; q.maxTempo = 0;
    q.genres = @[]; q.styles = @[]; q.excludeGenres = @[]; q.excludeTerms = @[]; q.excludeArtists = @[]; q.artists = @[];
    q.languages = @[]; q.excludeLanguages = @[];
    q.vocals = @"any"; q.yearFrom = 0; q.yearTo = 0; q.allowExplicit = YES;
    q.seeds = @[]; q.similarArtists = @[];
    q.count = 25; q.arc = @"steady"; q.discovery = 0;
    q.sources = YTMULibrarySourceBoth;
    q.shares = @[]; q.stages = @[]; q.popularity = @""; q.themes = @[];
    return q;
}

- (id)copyWithZone:(NSZone *)zone {
    return [YTMUVibeQuery queryWithDictionary:[self dictionaryValue]];
}

- (NSDictionary *)dictionaryValue {
    NSDictionary *d = @{@"prompt": self.prompt ?: @"", @"vibe_text": self.vibeText ?: @"", @"moods": self.moods ?: @[],
             @"energy": @(self.energy), @"valence": @(self.valence),
             @"min_valence": @(self.minValence), @"max_energy": @(self.maxEnergy),
             @"min_tempo": @(self.minTempo), @"max_tempo": @(self.maxTempo),
             @"genres": self.genres ?: @[], @"styles": self.styles ?: @[], @"exclude_genres": self.excludeGenres ?: @[],
             @"exclude_terms": self.excludeTerms ?: @[], @"exclude_artists": self.excludeArtists ?: @[], @"artists": self.artists ?: @[],
             @"languages": self.languages ?: @[], @"exclude_languages": self.excludeLanguages ?: @[],
             @"vocals": self.vocals ?: @"any", @"year_from": @(self.yearFrom), @"year_to": @(self.yearTo),
             @"seeds": self.seeds ?: @[], @"similar_artists": self.similarArtists ?: @[],
             @"allow_explicit": @(self.allowExplicit), @"only_that": @(self.onlyThat), @"count": @(self.count), @"arc": self.arc ?: @"steady",
             @"discovery": @(self.discovery), @"sources": @(self.sources), @"favorites": @(self.favorites),
             @"minutes": @(self.minutes), @"shares": self.shares ?: @[], @"stages": self.stages ?: @[], @"per_artist": @(self.perArtist),
             @"max_seconds": @(self.maxSeconds), @"min_seconds": @(self.minSeconds), @"start_known": @(self.startKnown), @"typed": self.typed ?: @"",
             @"popularity": self.popularity ?: @"", @"themes": self.themes ?: @[], @"forgotten": @(self.forgotten), @"versions": self.versions ?: @[], @"new_asked": @(self.newAsked),
             @"count_said": @(self.countSaid), @"everything": @(self.everything), @"any_version": @(self.anyVersion), @"plain_order": @(self.plainOrder)};
    if (!self.settled.count && !self.leftOut.count) return d;
    NSMutableDictionary *more = [d mutableCopy];
    if (self.settled.count) more[@"settled"] = self.settled;
    if (self.leftOut.count) more[@"left_out"] = self.leftOut;
    return more;
}

static NSArray *StrArr(id v) {
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id s in v) if ([s isKindOfClass:[NSString class]] && [s length]) [out addObject:[s lowercaseString]];
    return out;
}
// Names keep the user's spelling (they're searched for and shown).
static NSArray *Names(id v) {
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id s in v) {
        NSString *t = [s isKindOfClass:[NSString class]] ? [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : nil;
        if (t.length && ![[out valueForKey:@"lowercaseString"] containsObject:t.lowercaseString]) [out addObject:t];
    }
    return out;
}
static double Num(id v, double def) { return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : def; }
static NSString *Str(id v, NSString *def) { return [v isKindOfClass:[NSString class]] && [v length] ? v : def; }

+ (NSArray<NSString *> *)partKeys {
    return @[@"energy", @"valence", @"min_valence", @"max_energy", @"min_tempo", @"max_tempo", @"moods", @"genres", @"styles", @"exclude_genres", @"exclude_terms",
             @"artists", @"exclude_artists", @"languages", @"exclude_languages", @"vocals", @"year_from", @"year_to", @"popularity", @"versions"];
}

- (YTMUVibeQuery *)queryForPart:(NSDictionary *)part {
    NSMutableDictionary *d = [[self dictionaryValue] mutableCopy];
    for (NSString *k in YTMUVibeQuery.partKeys) if (part[k]) d[k] = part[k];
    [d removeObjectsForKeys:@[@"shares", @"stages"]];
    return [YTMUVibeQuery queryWithDictionary:d];
}

- (NSDictionary *)own:(NSDictionary *)part among:(NSArray<NSDictionary *> *)parts {
    if (parts.count < 2) return part;
    NSDictionary *whole = [self dictionaryValue], *none = [[YTMUVibeQuery defaultQuery] dictionaryValue];
    NSMutableDictionary *own = [part mutableCopy];
    for (NSString *k in YTMUVibeQuery.partKeys) {
        id v = whole[k];
        if (part[k] || !v || [v isEqual:none[k]]) continue;
        NSMutableArray *others = [NSMutableArray array];
        for (NSDictionary *p in parts) if (p[k]) { if ([p[k] isKindOfClass:[NSArray class]]) [others addObjectsFromArray:p[k]]; else [others addObject:p[k]]; }
        BOOL theirs = others.count > 0;
        for (id x in [v isKindOfClass:[NSArray class]] ? v : @[v]) theirs = theirs && [others containsObject:x];
        if (theirs) own[k] = none[k];
    }
    return own;
}

// Parts as they come from a saved request or the AI: only known settings, only values that say
// something, shares that add up to 1.
static NSArray<NSDictionary *> *Parts(id v) {
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSMutableDictionary *> *out = [NSMutableArray array];
    double sum = 0;
    for (NSDictionary *p in v) {
        if (![p isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSString *k in YTMUVibeQuery.partKeys) {
            id x = p[k];
            BOOL years = [k hasPrefix:@"year_"], tempo = [k hasSuffix:@"_tempo"];
            if ([x isKindOfClass:[NSNumber class]] && ([x doubleValue] > 0 || (!years && !tempo && [x doubleValue] == 0))) d[k] = x;
            else if ([x isKindOfClass:[NSArray class]]) { NSArray *a = [k isEqualToString:@"artists"] ? Names(x) : StrArr(x); if (a.count) d[k] = a; }
            else if ([x isKindOfClass:[NSString class]] && [x length] && ![x isEqualToString:@"any"]) d[k] = [x lowercaseString];
        }
        if (Num(p[@"new"], 0) > 0) d[@"new"] = @YES;
        if (Num(p[@"known"], 0) > 0) d[@"known"] = @YES;
        if (Num(p[@"minutes"], 0) > 0) d[@"minutes"] = @((NSInteger)Num(p[@"minutes"], 0));
        d[@"text"] = Str(p[@"text"], @"");
        if (Str(p[@"name"], nil)) d[@"name"] = p[@"name"];
        double share = MAX(0, Num(p[@"share"], 0));
        d[@"share"] = @(share);
        sum += share;
        [out addObject:d];
    }
    if (out.count < 2 || out.count > 8) return @[];
    for (NSMutableDictionary *d in out) d[@"share"] = @(sum > 0 ? [d[@"share"] doubleValue] / sum : 1.0 / out.count);
    return out;
}

+ (instancetype)queryWithDictionary:(NSDictionary *)d {
    YTMUVibeQuery *q = [self defaultQuery];
    if (![d isKindOfClass:[NSDictionary class]]) return q;
    q.prompt = Str(d[@"prompt"], @"");
    q.vibeText = Str(d[@"vibe_text"], q.prompt);
    q.moods = StrArr(d[@"moods"]);
    q.energy = Num(d[@"energy"], -1);
    q.valence = Num(d[@"valence"], -1);
    q.minValence = Num(d[@"min_valence"], -1);
    q.maxEnergy = Num(d[@"max_energy"], -1);
    q.minTempo = Num(d[@"min_tempo"], 0);
    q.maxTempo = Num(d[@"max_tempo"], 0);
    q.genres = StrArr(d[@"genres"]);
    q.styles = StrArr(d[@"styles"]);
    q.excludeGenres = StrArr(d[@"exclude_genres"]);
    q.excludeTerms = StrArr(d[@"exclude_terms"]);
    q.excludeArtists = Names(d[@"exclude_artists"]);
    q.artists = Names(d[@"artists"]);
    q.languages = StrArr(d[@"languages"]);
    q.excludeLanguages = StrArr(d[@"exclude_languages"]);
    q.vocals = Str(d[@"vocals"], @"any").lowercaseString;
    // Keep the user's spelling for seeds (they are searched for).
    NSMutableArray *seeds = [NSMutableArray array];
    for (id s in ([d[@"seeds"] isKindOfClass:[NSArray class]] ? d[@"seeds"] : @[])) if ([s isKindOfClass:[NSString class]] && [s length]) [seeds addObject:s];
    q.seeds = seeds;
    q.similarArtists = StrArr(d[@"similar_artists"]);
    q.yearFrom = (NSInteger)Num(d[@"year_from"], 0);
    q.yearTo = (NSInteger)Num(d[@"year_to"], 0);
    q.allowExplicit = [d[@"allow_explicit"] isKindOfClass:[NSNumber class]] ? [d[@"allow_explicit"] boolValue] : YES;
    q.onlyThat = Num(d[@"only_that"], 0) > 0;
    q.count = (NSUInteger)MAX(1, MIN(5000, Num(d[@"count"], 25))); // as many as a playlist can have; a new one gets fewer (YTMUMostSongs)
    q.arc = Str(d[@"arc"], @"steady").lowercaseString;
    q.discovery = MAX(0, MIN(1, Num(d[@"discovery"], 0)));
    q.favorites = [d[@"favorites"] isKindOfClass:[NSNumber class]] && [d[@"favorites"] boolValue];
    q.minutes = (NSInteger)MAX(0, MIN(24 * 60, Num(d[@"minutes"], 0)));
    q.shares = Parts(d[@"shares"]);
    q.stages = Parts(d[@"stages"]);
    q.perArtist = (NSInteger)MAX(0, MIN(100, Num(d[@"per_artist"], 0)));
    q.maxSeconds = (NSInteger)MAX(0, MIN(3600, Num(d[@"max_seconds"], 0)));
    q.minSeconds = (NSInteger)MAX(0, MIN(3600, Num(d[@"min_seconds"], 0)));
    q.startKnown = Num(d[@"start_known"], 0) > 0;
    q.typed = Str(d[@"typed"], nil);
    q.popularity = [@[@"hits", @"hidden"] containsObject:Str(d[@"popularity"], @"")] ? d[@"popularity"] : @"";
    q.themes = StrArr(d[@"themes"]);
    q.forgotten = Num(d[@"forgotten"], 0) > 0;
    q.versions = StrArr(d[@"versions"]);
    q.newAsked = Num(d[@"new_asked"], 0) > 0;
    q.countSaid = Num(d[@"count_said"], 0) > 0;
    q.everything = Num(d[@"everything"], 0) > 0;
    q.anyVersion = Num(d[@"any_version"], 0) > 0;
    q.plainOrder = Num(d[@"plain_order"], 0) > 0;
    q.settled = StrArr(d[@"settled"]);
    NSMutableArray<NSString *> *out = [NSMutableArray array]; // ids: capitals matter
    if ([d[@"left_out"] isKindOfClass:[NSArray class]]) for (id v in d[@"left_out"]) if ([v isKindOfClass:[NSString class]] && [v length]) [out addObject:v];
    q.leftOut = out;
    NSUInteger sources = (NSUInteger)Num(d[@"sources"], YTMULibrarySourceBoth);
    if (!(sources & YTMULibrarySourceBoth)) sources |= YTMULibrarySourceBoth; // there's always some library to start from
    q.sources = sources;
    return q;
}

static NSString *Level(double v, NSArray<NSString *> *words) {
    if (v < 0) return nil;
    NSUInteger i = MIN(words.count - 1, (NSUInteger)(v * words.count));
    return words[i];
}

static NSString *Each(NSInteger seconds) {
    return seconds % 60 ? [NSString stringWithFormat:@"%ld:%02ld", (long)seconds / 60, (long)seconds % 60] : [NSString stringWithFormat:@"%ld min", (long)seconds / 60];
}

static NSString *Many(NSInteger minutes) {
    if (minutes < 60 || minutes % 30) return [NSString stringWithFormat:@"%ld min", (long)minutes];
    return minutes == 60 ? @"1 hour" : [NSString stringWithFormat:@"%g hours", minutes / 60.0];
}

- (NSString *)eachText {
    if (self.maxSeconds > 0 && self.minSeconds > 0) return [NSString stringWithFormat:@"%@ to %@ each", Each(self.minSeconds), Each(self.maxSeconds)];
    if (self.maxSeconds > 0) return [NSString stringWithFormat:@"up to %@ each", Each(self.maxSeconds)];
    return self.minSeconds > 0 ? [NSString stringWithFormat:@"%@ or longer", Each(self.minSeconds)] : nil;
}

- (NSString *)said { return self.typed.length ? self.typed : self.prompt; }

static NSString *Years(NSInteger from, NSInteger to) {
    if (!from) return [NSString stringWithFormat:@"up to %ld", (long)to];
    if (!to) return [NSString stringWithFormat:@"since %ld", (long)from];
    if (from == to) return [NSString stringWithFormat:@"%ld", (long)from];
    return from % 10 == 0 && to == from + 9 ? [NSString stringWithFormat:@"%lds", (long)from] : [NSString stringWithFormat:@"%ld–%ld", (long)from, (long)to];
}

- (NSArray<YTMUPoint *> *)pointsAll:(BOOL)all {
    NSMutableArray<YTMUPoint *> *points = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSDictionary *) = ^(NSString *kind, NSString *text, NSDictionary *without) {
        YTMUPoint *p = [YTMUPoint kind:kind text:text];
        p->_without = [without copy];
        [points addObject:p];
    };
    if (all && self.everything && !self.minutes) add(@"count", @"all that fit", @{@"everything": @NO, @"count": @25, @"count_said": @NO});
    else if (all && !self.minutes && self.count != 25) add(@"count", self.count == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)self.count], @{@"count": @25, @"count_said": @NO});
    BOOL (^inParts)(NSString *) = ^BOOL(NSString *key) { for (NSDictionary *p in self.shares) if (p[key]) return YES; return NO; };
    if (self.minutes > 0) add(@"length", Many(self.minutes), @{@"minutes": @0, @"count": @25, @"count_said": @NO});
    if (self.artists.count && !inParts(@"artists")) add(@"artist", [@"by " stringByAppendingString:[self.artists componentsJoinedByString:@", "]], @{@"artists": @[]});
    if (self.seeds.count) add(@"like", [@"like " stringByAppendingString:[self.seeds componentsJoinedByString:@", "]], @{@"seeds": @[], @"similar_artists": @[]});
    if (self.shares.count) {
        NSMutableArray *shares = [NSMutableArray array];
        for (NSDictionary *p in self.shares) {
            double share = [p[@"share"] doubleValue];
            NSString *much = self.shares.count == 2 && fabs(share - 0.5) < 0.01 ? @"half" : [NSString stringWithFormat:@"%.0f%%", share * 100];
            NSString *what = p[@"new"] ? @"new" : p[@"known"] ? @"yours" : [p[@"text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            [shares addObject:[NSString stringWithFormat:@"%@ %@", much, what]];
        }
        // What each part is, the whole list has among others: that goes with them.
        NSMutableDictionary *without = [NSMutableDictionary dictionaryWithObject:@[] forKey:@"shares"];
        NSDictionary *none = [[YTMUVibeQuery defaultQuery] dictionaryValue];
        for (NSDictionary *p in self.shares) for (NSString *k in YTMUVibeQuery.partKeys) if (p[k]) without[k] = none[k];
        add(@"parts", [shares componentsJoinedByString:@", "], without);
    }
    if (self.stages.count) {
        NSMutableArray *stages = [NSMutableArray array];
        for (NSDictionary *p in self.stages) [stages addObject:[p[@"text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        add(@"parts", [stages componentsJoinedByString:@" → "], @{@"stages": @[]});
    }
    if (self.moods.count) add(@"feel", [[self.moods subarrayWithRange:NSMakeRange(0, MIN(3, self.moods.count))] componentsJoinedByString:@", "], @{@"moods": @[], @"valence": @-1});
    NSString *e = Level(self.energy, @[@"very calm", @"low energy", @"medium energy", @"upbeat", @"high energy"]);
    if (e && !self.stages.count) add(@"energy", e, @{@"energy": @-1});
    if (self.onlyThat) add(@"limit", @"nothing else", @{@"only_that": @NO});
    if (self.minTempo > 0 || self.maxTempo > 0)
        add(@"speed", [NSString stringWithFormat:@"%@–%@ BPM", self.minTempo > 0 ? @((int)self.minTempo) : @"", self.maxTempo > 0 ? @((int)self.maxTempo) : @""], @{@"min_tempo": @0, @"max_tempo": @0});
    NSArray *kinds = self.styles.count ? self.styles : self.genres;
    if (kinds.count && !inParts(@"genres")) add(@"music", [kinds componentsJoinedByString:@"/"], @{@"genres": @[], @"styles": @[]});
    if (self.themes.count) add(@"about", [@"about " stringByAppendingString:[self.themes componentsJoinedByString:@", "]], @{@"themes": @[]});
    if (self.versions.count) {
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *v in self.versions) [names addObject:[v isEqualToString:@"remix"] ? @"remixes" : [v isEqualToString:@"cover"] ? @"covers" : [v isEqualToString:@"demo"] ? @"demos" : [v stringByAppendingString:@" versions"]];
        add(@"version", [@"only " stringByAppendingString:[names componentsJoinedByString:@", "]], @{@"versions": @[]});
    }
    if (![self.vocals isEqualToString:@"any"]) add(@"voice", [self.vocals isEqualToString:@"instrumental"] ? @"instrumental" : [self.vocals stringByAppendingString:@" vocals"], @{@"vocals": @"any"});
    if (self.yearFrom || self.yearTo) add(@"years", all ? Years(self.yearFrom, self.yearTo) : [NSString stringWithFormat:@"%@–%@", self.yearFrom ? @(self.yearFrom) : @"", self.yearTo ? @(self.yearTo) : @""], @{@"year_from": @0, @"year_to": @0});
    NSString *(^language)(NSString *) = ^(NSString *code) { return [YTMUVocabulary.languageNames[code] capitalizedString] ?: code.uppercaseString; };
    NSMutableArray *spoken = [NSMutableArray array];
    for (NSString *l in self.languages) [spoken addObject:language(l)];
    if (spoken.count && !inParts(@"languages")) add(@"language", [spoken componentsJoinedByString:@"/"], @{@"languages": @[]});
    if ([self.popularity isEqualToString:@"hits"]) add(@"known", @"well known", @{@"popularity": @""});
    if ([self.popularity isEqualToString:@"hidden"]) add(@"known", @"little known", @{@"popularity": @""});
    if (all && self.favorites) add(@"theirs", @"your favourites", @{@"favorites": @NO});
    if (all && self.newAsked) add(@"new", @"new to you", @{@"new_asked": @NO, @"discovery": @0.4});
    if (self.forgotten) add(@"theirs", @"not played for a while", @{@"forgotten": @NO});
    if (self.perArtist > 0) add(@"limit", self.perArtist == 1 ? @"one per artist" : [NSString stringWithFormat:@"%ld per artist", (long)self.perArtist], @{@"per_artist": @0});
    if (self.eachText) add(@"length", self.eachText, @{@"max_seconds": @0, @"min_seconds": @0});
    if (self.startKnown) add(@"known", @"starts with one you know", @{@"start_known": @NO});
    if (self.minValence >= 0) add(@"no", @"not sad", @{@"min_valence": @-1});
    if (self.maxEnergy >= 0) add(@"no", @"not too intense", @{@"max_energy": @-1});
    NSArray *(^but)(NSArray *, NSString *) = ^NSArray *(NSArray *all, NSString *one) { NSMutableArray *rest = [all mutableCopy]; [rest removeObject:one]; return rest; };
    for (NSString *g in self.excludeGenres) add(@"no", [@"no " stringByAppendingString:g], @{@"exclude_genres": but(self.excludeGenres, g)});
    for (NSString *a in self.excludeArtists) add(@"no", [@"no " stringByAppendingString:a.capitalizedString], @{@"exclude_artists": but(self.excludeArtists, a)});
    for (NSString *l in self.excludeLanguages) add(@"no", [@"no " stringByAppendingString:language(l)], @{@"exclude_languages": but(self.excludeLanguages, l)});
    for (NSString *w in self.excludeTerms)
        add(@"no", [w hasPrefix:@"about:"] ? [@"not about " stringByAppendingString:[w substringFromIndex:6]] : [@"no " stringByAppendingString:w], @{@"exclude_terms": but(self.excludeTerms, w)});
    if (!self.allowExplicit) add(@"no", @"clean", @{@"allow_explicit": @YES});
    if (![self.arc isEqualToString:@"steady"] && !self.stages.count) add(@"shape", [self.arc isEqualToString:@"build"] ? @"builds up" : [self.arc isEqualToString:@"peak"] ? @"rises and cools down" : [self.arc isEqualToString:@"waves"] ? @"in waves" : @"winds down", @{@"arc": @"steady"});
    return points;
}

- (NSString *)summary { return [[[self pointsAll:NO] valueForKey:@"text"] componentsJoinedByString:@" · "]; }

- (NSArray<YTMUPoint *> *)points {
    NSMutableArray<YTMUPoint *> *out = [NSMutableArray array];
    for (YTMUPoint *p in [self pointsAll:YES])
        if (p.text.length) { p->_text = [[p.text substringToIndex:1].uppercaseString stringByAppendingString:[p.text substringFromIndex:1]]; [out addObject:p]; }
    return out;
}

@end
