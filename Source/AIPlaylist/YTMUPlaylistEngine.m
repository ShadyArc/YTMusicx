#import "YTMUPlaylistEngine.h"
#import "YTMUTasteMemory.h"
#import "YTMUAIClient.h"

static const double kRejected = -1000;

@implementation YTMUPlaylistItem
- (NSString *)label {
    NSString *artist = self.features.artist.length ? self.features.artist : self.track.artist;
    return artist.length ? [NSString stringWithFormat:@"%@ — %@", self.track.title, artist] : self.track.title;
}
@end

static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

static BOOL SameArtist(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
    if (!a || !b) return NO;
    return a.features.artist.length && [a.features.artist caseInsensitiveCompare:b.features.artist] == NSOrderedSame;
}

@interface YTMUPlaylistEngine ()
@property (nonatomic, strong) NSArray<YTMUTrack *> *library;
@property (nonatomic, strong, readwrite) YTMUVibeQuery *query;
@property (nonatomic, strong) NSData *queryVector;
@property (nonatomic, strong) NSMutableArray<YTMUPlaylistItem *> *candidates; // library + discovery, scored
@property (nonatomic, strong) NSMutableSet<NSString *> *discoveryFetchedFor;
@end

@implementation YTMUPlaylistEngine

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library {
    if ((self = [super init])) {
        _library = library;
        _candidates = [NSMutableArray array];
        _discoveryFetchedFor = [NSMutableSet set];
    }
    return self;
}

#pragma mark - Scoring

static BOOL GenreMatches(NSArray<NSString *> *songGenres, NSString *genre) {
    for (NSString *syn in [YTMUVibeInterpreter genreSynonyms:genre])
        for (NSString *g in songGenres) if ([g containsString:syn]) return YES;
    return NO;
}

// Hard filters: things the user ruled out. Unknown values pass (and get a
// small penalty in the soft score instead), since much metadata is missing.
- (BOOL)passes:(YTMUPlaylistItem *)it {
    YTMUVibeQuery *q = self.query;
    YTMUSongFeatures *f = it.features;
    NSString *text = [f searchableText];
    NSString *artist = f.artist.lowercaseString ?: @"";

    for (NSString *a in q.excludeArtists) if (a.length && [artist containsString:a]) return NO;
    for (NSString *t in q.excludeTerms) if (t.length && [text containsString:t]) return NO;
    for (NSString *g in q.excludeGenres) if (GenreMatches(f.genres, g)) return NO;
    if (!q.allowExplicit && f.explicitFlag == 1) return NO;
    if (f.year > 0 && ((q.yearFrom && f.year < q.yearFrom) || (q.yearTo && f.year > q.yearTo))) return NO;
    if (f.language && q.languages.count && ![q.languages containsObject:f.language]) return NO;
    if (f.language && [q.excludeLanguages containsObject:f.language]) return NO;
    if ([q.vocals isEqualToString:@"instrumental"] && f.instrumental == 0) return NO;
    if (([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]) && f.vocalGender &&
        ![f.vocalGender isEqualToString:@"group"] && ![f.vocalGender isEqualToString:q.vocals]) return NO;
    if (q.minValence >= 0 && f.valence < q.minValence - 0.15) return NO;
    if (q.maxEnergy >= 0 && f.energy > q.maxEnergy + 0.15) return NO;
    if (f.bpm > 0 && ((q.minTempo > 0 && f.bpm < q.minTempo - 10) || (q.maxTempo > 0 && f.bpm > q.maxTempo + 10))) return NO;
    if ([[YTMUTasteMemory shared] affinityForTrack:it.track.videoId] <= -0.85) return NO; // removed many times
    return YES;
}

- (void)score:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUVibeQuery *q = self.query;
    YTMUTasteMemory *memory = [YTMUTasteMemory shared];

    // Vector similarity, rescaled within this pool so it's comparable to the other terms.
    NSUInteger n = items.count;
    double *sims = calloc(n ? n : 1, sizeof(double));
    double lo = 1, hi = -1;
    for (NSUInteger i = 0; i < n; i++) {
        sims[i] = [YTMUFeatureStore cosine:self.queryVector with:items[i].features.embedding];
        lo = MIN(lo, sims[i]); hi = MAX(hi, sims[i]);
    }

    for (NSUInteger i = 0; i < n; i++) {
        YTMUPlaylistItem *it = items[i];
        if (![self passes:it]) { it.score = kRejected; continue; }
        YTMUSongFeatures *f = it.features;
        double sim = hi > lo ? (sims[i] - lo) / (hi - lo) : 0.5;

        double fit = 0, fw = 0;
        if (q.energy >= 0) { fit += 1.0 * (1 - MIN(1, fabs(f.energy - q.energy) * 1.6)); fw += 1.0; }
        if (q.valence >= 0) { fit += 0.6 * (1 - MIN(1, fabs(f.valence - q.valence) * 1.6)); fw += 0.6; }
        double fitScore = fw > 0 ? fit / fw : 0.5;

        double extra = 0;
        if ((q.minTempo > 0 || q.maxTempo > 0) && f.bpm > 0) extra += 0.1;
        if (q.genres.count) {
            BOOL hit = NO;
            for (NSString *g in q.genres) if (GenreMatches(f.genres, g)) { hit = YES; break; }
            if (!hit) for (NSString *g in q.genres) for (NSString *s in [YTMUVibeInterpreter genreSynonyms:g])
                if (s.length > 2 && [[f searchableText] containsString:s]) { hit = YES; break; }
            extra += hit ? 0.35 : (f.genres.count ? -0.2 : -0.05);
        }
        if (q.languages.count && !f.language) extra -= 0.08;
        if (([q.vocals isEqualToString:@"female"] || [q.vocals isEqualToString:@"male"]))
            extra += !f.vocalGender ? -0.1 : [f.vocalGender isEqualToString:@"group"] ? -0.15 : 0.1;
        if ([q.vocals isEqualToString:@"instrumental"]) extra += f.instrumental == 1 ? 0.15 : -0.2;
        if (q.minValence >= 0 && f.valence < q.minValence) extra -= 0.2;
        if (q.maxEnergy >= 0 && f.energy > q.maxEnergy) extra -= 0.2;

        // Personal: what this listener likes, so the same words give different people different lists.
        double personal = 0;
        if ([it.track.source isEqualToString:@"liked"]) personal += 0.12;
        if (it.track.playCount) personal += 0.04 * log2(1 + it.track.playCount);
        personal += 0.35 * [memory affinityForTrack:it.track.videoId];
        personal += 0.20 * [memory affinityForArtist:f.artist];
        double ga = 0; for (NSString *g in f.genres) ga += [memory affinityForGenre:g];
        if (f.genres.count) personal += 0.10 * ga / f.genres.count;

        it.score = 0.40 * sim + 0.30 * fitScore + extra + personal;
    }
    free(sims);
}

- (NSArray<YTMUPlaylistItem *> *)ranked {
    return [[self.candidates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"score > %f", kRejected + 1]]
            sortedArrayUsingComparator:^NSComparisonResult(YTMUPlaylistItem *a, YTMUPlaylistItem *b) {
        return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : NSOrderedSame;
    }];
}

#pragma mark - Building

- (BOOL)inSources:(YTMUTrack *)t {
    NSUInteger s = self.query.sources;
    return ((s & YTMULibrarySourceLiked) && [t.source isEqualToString:@"liked"]) ||
           ((s & YTMULibrarySourceHistory) && ([t.source isEqualToString:@"history"] || t.playCount > 0));
}

- (void)setQueryAndVector:(YTMUVibeQuery *)query {
    [[YTMUTasteMemory shared] applyStandingRulesTo:query];
    BOOL newText = ![query.vibeText isEqualToString:self.query.vibeText] || !self.queryVector;
    self.query = query;
    if (newText) self.queryVector = [YTMUFeatureStore embed:query.vibeText.length ? query.vibeText : query.prompt];
}

- (void)enrichTop:(NSUInteger)k status:(void (^)(NSString *))status label:(NSString *)label seconds:(NSTimeInterval)seconds {
    NSArray *top = [self ranked];
    if (top.count > k) top = [top subarrayWithRange:NSMakeRange(0, k)];
    NSMutableArray *tracks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in top) [tracks addObject:it.track];
    BOOL gender = [self.query.vocals isEqualToString:@"female"] || [self.query.vocals isEqualToString:@"male"];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [[YTMUFeatureStore shared] enrich:tracks gender:gender progress:^(NSUInteger done, NSUInteger total) {
        if (status && total) status([NSString stringWithFormat:@"%@ (%lu/%lu)…", label, (unsigned long)done, (unsigned long)total]);
    } shouldStop:^BOOL { return [deadline timeIntervalSinceNow] < 0; }];
}

- (void)addDiscovery:(void (^)(NSString *))status {
    if (self.query.discovery <= 0) return;
    NSMutableSet *known = [NSMutableSet set];
    for (YTMUPlaylistItem *it in self.candidates) [known addObject:it.track.videoId];

    // Seeds: the best library matches, one per artist.
    NSMutableArray<YTMUPlaylistItem *> *seeds = [NSMutableArray array];
    for (YTMUPlaylistItem *it in [self ranked]) {
        if (it.discovery || [self.discoveryFetchedFor containsObject:it.track.videoId]) continue;
        BOOL dup = NO; for (YTMUPlaylistItem *s in seeds) if (SameArtist(s, it)) dup = YES;
        if (!dup) [seeds addObject:it];
        if (seeds.count >= 3) break;
    }
    if (status) status(@"Finding new songs that match…");
    NSMutableArray<YTMUTrack *> *fresh = [NSMutableArray array];
    for (YTMUPlaylistItem *seed in seeds) {
        [self.discoveryFetchedFor addObject:seed.track.videoId];
        for (YTMUTrack *t in [YTMUInnerTube radioForVideoId:seed.track.videoId limit:25 error:nil] ?: @[]) {
            if ([known containsObject:t.videoId]) continue;
            [known addObject:t.videoId];
            [fresh addObject:t];
        }
    }
    if (!fresh.count) return;
    NSArray *features = [[YTMUFeatureStore shared] baseFeaturesFor:fresh];
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger i = 0; i < fresh.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = fresh[i]; it.features = features[i]; it.discovery = YES;
        [items addObject:it];
    }
    [self.candidates addObjectsFromArray:items];
    [self score:self.candidates];

    // Look up the most promising new ones properly.
    NSArray *best = [[items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"score > %f", kRejected + 1]]
        sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"score" ascending:NO]]];
    if (best.count > 30) best = [best subarrayWithRange:NSMakeRange(0, 30)];
    NSMutableArray *tracks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in best) [tracks addObject:it.track];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
    BOOL gender = [self.query.vocals isEqualToString:@"female"] || [self.query.vocals isEqualToString:@"male"];
    [[YTMUFeatureStore shared] enrich:tracks gender:gender progress:^(NSUInteger done, NSUInteger total) {
        if (status && total) status([NSString stringWithFormat:@"Checking new finds (%lu/%lu)…", (unsigned long)done, (unsigned long)total]);
    } shouldStop:^BOOL { return [deadline timeIntervalSinceNow] < 0; }];
}

- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query status:(void (^)(NSString *))status {
    [self setQueryAndVector:query];

    NSMutableArray *pool = [NSMutableArray array];
    for (YTMUTrack *t in self.library) if ([self inSources:t]) [pool addObject:t];
    if (status) status([NSString stringWithFormat:@"Analyzing %lu songs on your phone…", (unsigned long)pool.count]);
    NSArray *features = [[YTMUFeatureStore shared] baseFeaturesFor:pool];

    [self.candidates removeAllObjects];
    for (NSUInteger i = 0; i < pool.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = pool[i]; it.features = features[i];
        [self.candidates addObject:it];
    }
    [self score:self.candidates];

    // Real metadata (BPM, year, genre, lyrics…) for the most likely songs.
    [self enrichTop:MAX(120, query.count * 5) status:status label:@"Looking up song details" seconds:60];
    [self score:self.candidates];

    [self addDiscovery:status];
    if (status) status(@"Ordering the playlist…");
    return [self sequence:[self select:query.count excluding:nil]];
}

// Best songs for the request, with a cap per artist and the discovery share.
- (NSArray<YTMUPlaylistItem *> *)select:(NSUInteger)count excluding:(NSSet<NSString *> *)excluded {
    NSUInteger perArtist = MAX(2, count / 8);
    NSUInteger wantDiscovery = (NSUInteger)llround(count * self.query.discovery);
    NSMutableArray *chosen = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *artistCount = [NSMutableDictionary dictionary];
    NSUInteger discoveryTaken = 0;
    NSArray *ranked = [self ranked];

    for (int pass = 0; pass < 2 && chosen.count < count; pass++) {
        for (YTMUPlaylistItem *it in ranked) {
            if (chosen.count >= count) break;
            if ([chosen containsObject:it] || [excluded containsObject:it.track.videoId]) continue;
            // First pass keeps the library/discovery mix; second pass fills any gap.
            if (pass == 0) {
                if (it.discovery && discoveryTaken >= wantDiscovery) continue;
                if (!it.discovery && chosen.count - discoveryTaken >= count - wantDiscovery) continue;
            }
            NSString *a = it.features.artist.lowercaseString ?: @"";
            if (a.length && [artistCount[a] unsignedIntegerValue] >= perArtist) continue;
            [chosen addObject:it];
            if (a.length) artistCount[a] = @([artistCount[a] unsignedIntegerValue] + 1);
            if (it.discovery) discoveryTaken++;
        }
    }
    return chosen;
}

#pragma mark - Sequencing

- (double)targetEnergyAt:(NSUInteger)i of:(NSUInteger)n base:(double)base {
    double x = n > 1 ? (double)i / (n - 1) : 0;
    NSString *arc = self.query.arc;
    if ([arc isEqualToString:@"build"]) return Clamp01(base - 0.2 + 0.4 * x);
    if ([arc isEqualToString:@"peak"]) return Clamp01(base - 0.2 + 0.4 * sin(M_PI * x));
    if ([arc isEqualToString:@"winddown"]) return Clamp01(base + 0.15 - 0.4 * x);
    return base;
}

// Orders songs so energy and tempo move smoothly along the chosen arc and the
// same artist never plays twice in a row.
- (NSArray<YTMUPlaylistItem *> *)sequence:(NSArray<YTMUPlaylistItem *> *)items {
    if (items.count < 3) return items;
    double base = 0;
    for (YTMUPlaylistItem *it in items) base += it.features.energy;
    base /= items.count;
    if (self.query.energy >= 0) base = (base + self.query.energy) / 2;

    double lo = DBL_MAX, hi = -DBL_MAX;
    for (YTMUPlaylistItem *it in items) { lo = MIN(lo, it.score); hi = MAX(hi, it.score); }

    NSMutableArray *left = [items mutableCopy];
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger n = items.count;
    while (left.count) {
        NSUInteger i = out.count;
        YTMUPlaylistItem *prev = out.lastObject, *prev2 = out.count >= 2 ? out[out.count - 2] : nil;
        double target = [self targetEnergyAt:i of:n base:base];
        YTMUPlaylistItem *best = nil; double bestCost = DBL_MAX;
        for (YTMUPlaylistItem *c in left) {
            double cost = 2.0 * fabs(c.features.energy - target);
            if (prev) {
                cost += 1.0 * fabs(c.features.energy - prev.features.energy);
                if (prev.features.bpm > 0 && c.features.bpm > 0) cost += 0.6 * MIN(1, fabs(c.features.bpm - prev.features.bpm) / 40.0);
                if (fabs(c.features.valence - prev.features.valence) > 0.4) cost += 0.3;
            }
            if (SameArtist(prev, c)) cost += 5;
            if (SameArtist(prev2, c)) cost += 1;
            // Open with a strong match.
            double norm = hi > lo ? (c.score - lo) / (hi - lo) : 0.5;
            cost -= (i < 2 ? 0.8 : 0.3) * norm;
            if (cost < bestCost) { bestCost = cost; best = c; }
        }
        [out addObject:best];
        [left removeObject:best];
    }
    return out;
}

#pragma mark - Refining

- (YTMUPlaylistItem *)replacementFor:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    NSMutableSet *used = [NSMutableSet set];
    for (YTMUPlaylistItem *it in items) [used addObject:it.track.videoId];
    YTMUPlaylistItem *old = items[index];
    YTMUPlaylistItem *prev = index > 0 ? items[index - 1] : nil, *next = index + 1 < items.count ? items[index + 1] : nil;
    YTMUPlaylistItem *best = nil; double bestCost = DBL_MAX;
    NSArray *ranked = [self ranked];
    NSUInteger looked = 0;
    for (YTMUPlaylistItem *c in ranked) {
        if ([used containsObject:c.track.videoId]) continue;
        if (SameArtist(c, prev) || SameArtist(c, next) || SameArtist(c, old)) continue;
        double cost = -c.score + 0.8 * fabs(c.features.energy - old.features.energy);
        if (cost < bestCost) { bestCost = cost; best = c; }
        if (++looked >= 40) break; // only the strong matches
    }
    return best;
}

- (NSArray<YTMUPlaylistItem *> *)swapItemAt:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items {
    if (index >= items.count) return items;
    YTMUPlaylistItem *r = [self replacementFor:index in:items];
    if (!r) return items;
    NSMutableArray *m = [items mutableCopy];
    m[index] = r;
    return m;
}

- (NSArray<YTMUPlaylistItem *> *)apply:(YTMURefinement *)r to:(NSArray<YTMUPlaylistItem *> *)items
                               summary:(NSString **)summary status:(void (^)(NSString *))status {
    NSMutableArray<YTMUPlaylistItem *> *list = [items mutableCopy];
    NSUInteger replaced = 0, added = 0, removedCount = 0;

    // Positions refer to the list as the user sees it, so apply them first.
    for (NSNumber *n in r.swapPositions)
        if (n.unsignedIntegerValue < list.count) { list = [[self swapItemAt:n.unsignedIntegerValue in:list] mutableCopy]; replaced++; }
    NSArray *removals = [r.removePositions sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *n in removals.reverseObjectEnumerator)
        if (n.unsignedIntegerValue < list.count) { [list removeObjectAtIndex:n.unsignedIntegerValue]; removedCount++; }
    // A removal shortens the playlist instead of refilling it.
    if (removedCount && r.queryChanged) r.query.count = MIN(r.query.count, list.count);

    if (r.queryChanged) {
        NSUInteger oldSources = self.query.sources;
        NSString *oldVocals = self.query.vocals;
        [self setQueryAndVector:r.query];
        if (oldSources != r.query.sources) {
            // Different pool: rebuild, but this is rare.
            return [self buildFor:r.query status:status];
        }
        [self score:self.candidates];
        if (![oldVocals isEqualToString:r.query.vocals]) {
            [self enrichTop:80 status:status label:@"Checking vocals" seconds:45];
            [self score:self.candidates];
        }
        if (r.query.discovery > 0 && ![self.candidates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"discovery == YES"]].count)
            [self addDiscovery:status];

        // Keep songs that still fit; replace only the ones that don't.
        NSArray *ranked = [self ranked];
        double threshold = ranked.count ? [ranked[MIN(ranked.count - 1, r.query.count * 2)] score] : 0;
        NSMutableArray *keep = [NSMutableArray array];
        for (YTMUPlaylistItem *it in list) {
            if (it.score > kRejected + 1 && it.score >= threshold) [keep addObject:it];
            else replaced++;
        }
        if (keep.count > r.query.count) {
            [keep sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"score" ascending:NO]]];
            removedCount = keep.count - r.query.count;
            [keep removeObjectsInRange:NSMakeRange(r.query.count, keep.count - r.query.count)];
        }
        NSMutableSet *have = [NSMutableSet set];
        for (YTMUPlaylistItem *it in keep) [have addObject:it.track.videoId];
        NSUInteger need = r.query.count > keep.count ? r.query.count - keep.count : 0;
        NSArray *fill = [self select:need + keep.count excluding:have];
        for (YTMUPlaylistItem *it in fill) {
            if (keep.count >= r.query.count) break;
            if (![keep containsObject:it]) { [keep addObject:it]; added++; }
        }
        list = [[self sequence:keep] mutableCopy];
    }

    if (summary) {
        NSMutableArray *parts = [NSMutableArray arrayWithObject:r.explanation.length ? r.explanation : @"updated"];
        if (replaced) [parts addObject:[NSString stringWithFormat:@"%lu replaced", (unsigned long)replaced]];
        if (added > replaced) [parts addObject:[NSString stringWithFormat:@"%lu added", (unsigned long)(added - replaced)]];
        if (removedCount) [parts addObject:[NSString stringWithFormat:@"%lu removed", (unsigned long)removedCount]];
        *summary = [parts componentsJoinedByString:@" · "];
    }
    return list;
}

#pragma mark - Name and cover

- (NSDictionary *)nameFor:(NSArray<YTMUPlaylistItem *> *)items {
    YTMUVibeQuery *q = self.query;
    NSUInteger fromLibrary = [items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"discovery == NO"]].count;
    NSString *source = items.count - fromLibrary ? [NSString stringWithFormat:@"%lu of yours, %lu new finds", (unsigned long)fromLibrary, (unsigned long)(items.count - fromLibrary)]
                                                 : @"all from your library";
    if ([YTMUAIClient apiKey].length) {
        NSMutableArray *sample = [NSMutableArray array];
        for (YTMUPlaylistItem *it in items) { [sample addObject:[it label]]; if (sample.count >= 12) break; }
        NSDictionary *named = [YTMUAIClient nameForRequest:q.prompt summary:[q summary] tracks:sample error:nil];
        if ([named[@"title"] length])
            return @{@"title": named[@"title"], @"description": [NSString stringWithFormat:@"%@ (%@)", named[@"description"] ?: @"", source]};
    }

    // On the device: title from the strongest words of the request.
    NSSet *stop = [NSSet setWithArray:@[@"a", @"an", @"the", @"for", @"from", @"my", @"me", @"some", @"songs", @"song", @"music", @"playlist",
                                        @"make", @"with", @"and", @"to", @"of", @"in", @"on", @"liked", @"history", @"please", @"that", @"is",
                                        @"vocals", @"vocal", @"female", @"male", @"nothing", @"too", @"no", @"not", @"without", @"but", @"less", @"only"]];
    NSMutableArray *words = [NSMutableArray array];
    NSCharacterSet *split = [[NSCharacterSet letterCharacterSet] invertedSet];
    for (NSString *w in [q.prompt.lowercaseString componentsSeparatedByCharactersInSet:split]) {
        if (w.length < 3 || [stop containsObject:w]) continue;
        // Stop before the exclusions ("nothing too sad").
        [words addObject:w.capitalizedString];
        if (words.count >= 4) break;
    }
    for (NSString *p in @[@"nothing", @"without", @"no ", @"not "]) {
        NSRange r = [q.prompt.lowercaseString rangeOfString:p];
        if (r.location != NSNotFound) {
            NSString *before = [q.prompt.lowercaseString substringToIndex:r.location];
            words = [[words filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *w, NSDictionary *b) {
                return [before containsString:w.lowercaseString];
            }]] mutableCopy];
        }
    }
    NSString *title = words.count ? [words componentsJoinedByString:@" "] : (q.moods.firstObject.capitalizedString ?: @"Your Mix");
    NSString *summaryText = [q summary];
    NSString *desc = [NSString stringWithFormat:@"%lu songs%@%@ · %@", (unsigned long)items.count,
                      summaryText.length ? @" · " : @"", summaryText, source];
    return @{@"title": title, @"description": desc};
}

+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query {
    CGFloat size = 1000;
    double energy = query.energy >= 0 ? query.energy : 0.5, valence = query.valence >= 0 ? query.valence : 0.5;
    // Warm colours for happy, cool for sad; brighter and more saturated with energy.
    CGFloat hue1 = fmod(0.62 - 0.55 * valence + 1, 1), hue2 = fmod(hue1 + 0.12 + 0.1 * energy, 1);
    UIColor *c1 = [UIColor colorWithHue:hue1 saturation:0.45 + 0.4 * energy brightness:0.35 + 0.35 * energy alpha:1];
    UIColor *c2 = [UIColor colorWithHue:hue2 saturation:0.55 + 0.3 * energy brightness:0.55 + 0.4 * valence alpha:1];
    NSUInteger seed = title.hash;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)c1.CGColor, (id)c2.CGColor], NULL);
        CGContextDrawLinearGradient(cg, g, CGPointZero, CGPointMake(size, size), 0);
        CGGradientRelease(g);

        // Soft circles, placed from the title so each playlist gets its own cover.
        NSUInteger s = seed;
        for (int i = 0; i < 6; i++) {
            s = s * 1103515245 + 12345;
            CGFloat x = (s >> 8) % 1000, y = (s >> 18) % 1000, rad = 120 + (s >> 4) % 260;
            UIColor *c = [UIColor colorWithWhite:1 alpha:0.06 + 0.06 * (i % 3)];
            [c setFill];
            CGContextFillEllipseInRect(cg, CGRectMake(x - rad, y - rad, rad * 2, rad * 2));
        }
        CGColorSpaceRelease(space);

        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.lineBreakMode = NSLineBreakByWordWrapping;
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:110 weight:UIFontWeightHeavy],
                                NSForegroundColorAttributeName: [UIColor whiteColor], NSParagraphStyleAttributeName: ps};
        CGRect box = [title boundingRectWithSize:CGSizeMake(size - 140, size) options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
        [title drawWithRect:CGRectMake(70, size - 90 - box.size.height, size - 140, box.size.height)
                    options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
        [@"AI PLAYLIST" drawAtPoint:CGPointMake(72, 70) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:34 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.75], NSKernAttributeName: @6}];
    }];
}

@end
