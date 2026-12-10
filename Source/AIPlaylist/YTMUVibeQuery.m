#import "YTMUVibeQuery.h"
#import "YTMUInnerTube.h"

@implementation YTMUVibeQuery

+ (instancetype)defaultQuery {
    YTMUVibeQuery *q = [YTMUVibeQuery new];
    q.prompt = @""; q.vibeText = @""; q.moods = @[];
    q.energy = -1; q.valence = -1; q.minValence = -1; q.maxEnergy = -1;
    q.minTempo = 0; q.maxTempo = 0;
    q.genres = @[]; q.excludeGenres = @[]; q.excludeTerms = @[]; q.excludeArtists = @[]; q.artists = @[];
    q.languages = @[]; q.excludeLanguages = @[];
    q.vocals = @"any"; q.yearFrom = 0; q.yearTo = 0; q.allowExplicit = YES;
    q.seeds = @[]; q.similarArtists = @[];
    q.count = 25; q.arc = @"steady"; q.discovery = 0;
    q.sources = YTMULibrarySourceBoth;
    return q;
}

- (id)copyWithZone:(NSZone *)zone {
    return [YTMUVibeQuery queryWithDictionary:[self dictionaryValue]];
}

- (NSDictionary *)dictionaryValue {
    return @{@"prompt": self.prompt ?: @"", @"vibe_text": self.vibeText ?: @"", @"moods": self.moods ?: @[],
             @"energy": @(self.energy), @"valence": @(self.valence),
             @"min_valence": @(self.minValence), @"max_energy": @(self.maxEnergy),
             @"min_tempo": @(self.minTempo), @"max_tempo": @(self.maxTempo),
             @"genres": self.genres ?: @[], @"exclude_genres": self.excludeGenres ?: @[],
             @"exclude_terms": self.excludeTerms ?: @[], @"exclude_artists": self.excludeArtists ?: @[], @"artists": self.artists ?: @[],
             @"languages": self.languages ?: @[], @"exclude_languages": self.excludeLanguages ?: @[],
             @"vocals": self.vocals ?: @"any", @"year_from": @(self.yearFrom), @"year_to": @(self.yearTo),
             @"seeds": self.seeds ?: @[], @"similar_artists": self.similarArtists ?: @[],
             @"allow_explicit": @(self.allowExplicit), @"count": @(self.count), @"arc": self.arc ?: @"steady",
             @"discovery": @(self.discovery), @"sources": @(self.sources), @"favorites": @(self.favorites)};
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
    q.excludeGenres = StrArr(d[@"exclude_genres"]);
    q.excludeTerms = StrArr(d[@"exclude_terms"]);
    q.excludeArtists = StrArr(d[@"exclude_artists"]);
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
    q.count = (NSUInteger)MAX(1, MIN(100, Num(d[@"count"], 25)));
    q.arc = Str(d[@"arc"], @"steady").lowercaseString;
    q.discovery = MAX(0, MIN(1, Num(d[@"discovery"], 0)));
    q.favorites = [d[@"favorites"] isKindOfClass:[NSNumber class]] && [d[@"favorites"] boolValue];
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

- (NSString *)summary {
    NSMutableArray *parts = [NSMutableArray array];
    if (self.artists.count) [parts addObject:[@"by " stringByAppendingString:[self.artists componentsJoinedByString:@", "]]];
    if (self.seeds.count) [parts addObject:[@"like " stringByAppendingString:[self.seeds componentsJoinedByString:@", "]]];
    if (self.moods.count) [parts addObject:[[self.moods subarrayWithRange:NSMakeRange(0, MIN(3, self.moods.count))] componentsJoinedByString:@", "]];
    NSString *e = Level(self.energy, @[@"very calm", @"low energy", @"medium energy", @"upbeat", @"high energy"]);
    if (e) [parts addObject:e];
    if (self.minTempo > 0 || self.maxTempo > 0)
        [parts addObject:[NSString stringWithFormat:@"%@–%@ BPM", self.minTempo > 0 ? @((int)self.minTempo) : @"", self.maxTempo > 0 ? @((int)self.maxTempo) : @""]];
    if (self.genres.count) [parts addObject:[self.genres componentsJoinedByString:@"/"]];
    if (![self.vocals isEqualToString:@"any"]) [parts addObject:[self.vocals isEqualToString:@"instrumental"] ? @"instrumental" : [self.vocals stringByAppendingString:@" vocals"]];
    if (self.yearFrom || self.yearTo) [parts addObject:[NSString stringWithFormat:@"%@–%@", self.yearFrom ? @(self.yearFrom) : @"", self.yearTo ? @(self.yearTo) : @""]];
    if (self.languages.count) [parts addObject:[self.languages componentsJoinedByString:@"/"].uppercaseString];
    if (self.minValence >= 0) [parts addObject:@"not sad"];
    for (NSString *g in self.excludeGenres) [parts addObject:[@"no " stringByAppendingString:g]];
    for (NSString *a in self.excludeArtists) [parts addObject:[@"no " stringByAppendingString:a.capitalizedString]];
    if (!self.allowExplicit) [parts addObject:@"clean"];
    if (![self.arc isEqualToString:@"steady"]) [parts addObject:[self.arc isEqualToString:@"build"] ? @"builds up" : [self.arc isEqualToString:@"peak"] ? @"rises and cools down" : @"winds down"];
    return [parts componentsJoinedByString:@" · "];
}

@end
