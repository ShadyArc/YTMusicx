#import "YTMUPlaylistEngine.h"
#import "YTMUTasteMemory.h"
#import "YTMUAIClient.h"
#import "YTMUListenLog.h"
#import "../Musicx/MXDreamUI.h"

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
// "Songs like X": the resolved seed songs, their artists and what YouTube Music plays after them.
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *seedItems;
@property (nonatomic, strong) NSSet<NSString *> *seedIds, *seedArtists;
@property (nonatomic, strong) NSMutableSet<NSString *> *radioArtists;
@property (nonatomic, copy) NSArray<NSString *> *preparedSeeds;
@end

@implementation YTMUPlaylistEngine

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library {
    if ((self = [super init])) {
        _library = library;
        _candidates = [NSMutableArray array];
        _discoveryFetchedFor = [NSMutableSet set];
        _radioArtists = [NSMutableSet set];
        _seedItems = @[]; _seedIds = [NSSet set]; _seedArtists = [NSSet set];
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
    if ([self.seedIds containsObject:it.track.videoId]) return NO; // "like X" means other songs than X
    // Skipped again and again and never listened through: not a song they like.
    YTMUListenStats *ls = [[YTMUListenLog shared] statsFor:it.track.videoId];
    if (ls && ls.skips >= 3 && ls.full == 0 && ![it.track.source isEqualToString:@"liked"]) return NO;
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
        // Listening: only real listens count. Skips count against, previews and
        // plays while nobody was there (asleep, autoplay running on) count for nothing.
        YTMUListenStats *ls = [[YTMUListenLog shared] statsFor:it.track.videoId];
        if (ls) {
            personal += 0.07 * log2(1 + ls.full) + 0.02 * MIN(3, ls.partial);
            if (ls.skips > ls.full) personal -= 0.1 * MIN(3, ls.skips - ls.full);
        } else if (it.track.playCount) {
            // Only YouTube's history (no way to tell skips from listens): a weaker signal.
            personal += 0.02 * log2(1 + it.track.playCount);
        }
        personal += 0.35 * [memory affinityForTrack:it.track.videoId];
        personal += 0.20 * [memory affinityForArtist:f.artist];
        double ga = 0; for (NSString *g in f.genres) ga += [memory affinityForGenre:g];
        if (f.genres.count) personal += 0.10 * ga / f.genres.count;

        // "Songs like X": artists the AI named as similar, and the ones YouTube Music plays after X.
        NSString *artistKey = f.artist.lowercaseString ?: @"";
        if (artistKey.length) {
            for (NSString *a in q.similarArtists) if (a.length && [artistKey containsString:a.lowercaseString]) { extra += 0.25; break; }
            if ([self.radioArtists containsObject:artistKey]) extra += 0.1;
        }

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
    if ((s & YTMULibrarySourceLiked) && [t.source isEqualToString:@"liked"]) return YES;
    if (!(s & YTMULibrarySourceHistory) || !([t.source isEqualToString:@"history"] || t.playCount > 0)) return NO;
    // History counts only if it was really listened to. Songs this tweak never saw
    // play (before it was installed) are kept, since there's nothing to judge them by.
    YTMUListenStats *ls = [[YTMUListenLog shared] statsFor:t.videoId];
    return !ls || ls.attended > 0;
}

- (void)setQueryAndVector:(YTMUVibeQuery *)query {
    [[YTMUTasteMemory shared] applyStandingRulesTo:query];
    BOOL newText = ![query.vibeText isEqualToString:self.query.vibeText] || !self.queryVector;
    self.query = query;
    if (newText) self.queryVector = [YTMUFeatureStore embed:query.vibeText.length ? query.vibeText : query.prompt];
    if (self.seedItems.count && [self.preparedSeeds isEqualToArray:query.seeds ?: @[]]) [self blendSeedsIntoQuery];
}

#pragma mark - Songs like X

static NSString *Norm(NSString *s) {
    NSString *l = [s.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSMutableString *out = [NSMutableString string];
    for (NSString *w in [l componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]])
        if (w.length) { if (out.length) [out appendString:@" "]; [out appendString:w]; }
    return out;
}

// Finds a seed ("Blinding Lights", "blinding lights by the weeknd",
// "Blinding Lights — The Weeknd" as songs are listed in the app, "Daft Punk")
// in the library first, then on YouTube Music.
- (YTMUTrack *)resolveSeed:(NSString *)seed {
    NSString *whole = Norm(seed);
    if (!whole.length) return nil;
    // Ways to read it: all of it is the title, or title then artist.
    NSMutableArray<NSArray<NSString *> *> *readings = [NSMutableArray arrayWithObject:@[whole, @""]];
    NSRange dash = [seed rangeOfString:@" — "];
    if (dash.location != NSNotFound)
        [readings addObject:@[Norm([seed substringToIndex:dash.location]), Norm([seed substringFromIndex:NSMaxRange(dash)])]];
    NSRange by = [whole rangeOfString:@" by " options:NSBackwardsSearch];
    if (by.location != NSNotFound)
        [readings addObject:@[[whole substringToIndex:by.location], [whole substringFromIndex:NSMaxRange(by)]]];

    YTMUTrack *best = nil; NSInteger bestScore = 0;
    for (YTMUTrack *t in self.library) {
        NSString *title = Norm(t.title), *artist = Norm(t.artist);
        for (NSArray<NSString *> *reading in readings) {
            NSString *titlePart = reading[0], *artistPart = reading[1];
            if (!titlePart.length) continue;
            NSInteger score = 0;
            if ([title isEqualToString:titlePart]) score = 3;
            else if (titlePart.length >= 4 && [title hasPrefix:titlePart]) score = 2;
            if (score && artistPart.length) score += [artist containsString:artistPart] ? 2 : -2;
            if (score > bestScore) { bestScore = score; best = t; }
        }
    }
    if (best && bestScore >= 2) return best;
    NSString *search = [seed stringByReplacingOccurrencesOfString:@" — " withString:@" "];
    YTMUTrack *found = [YTMUInnerTube searchSongs:search limit:1 error:nil].firstObject;
    if (found && !found.source) found.source = @"discovery";
    return found;
}

// Resolves the seeds, looks them up and makes the request vector point at them.
- (void)prepareSeeds:(void (^)(NSString *))status {
    NSArray *seeds = self.query.seeds ?: @[];
    if ([self.preparedSeeds isEqualToArray:seeds]) return;
    self.preparedSeeds = seeds;
    self.seedItems = @[]; self.seedIds = [NSSet set]; self.seedArtists = [NSSet set];
    [self.radioArtists removeAllObjects];
    if (!seeds.count) { self.queryVector = [YTMUFeatureStore embed:self.query.vibeText.length ? self.query.vibeText : self.query.prompt]; return; }

    if (status) status(@"Looking up the songs you mentioned…");
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    for (NSString *s in seeds) {
        YTMUTrack *t = [self resolveSeed:s];
        if (t.videoId.length && ![[tracks valueForKey:@"videoId"] containsObject:t.videoId]) [tracks addObject:t];
        if (tracks.count >= 5) break;
    }
    if (!tracks.count) return;
    [[YTMUFeatureStore shared] enrich:tracks gender:NO progress:nil shouldStop:^BOOL { return NO; }];
    if ([YTMUAIClient isConfigured]) [[YTMUFeatureStore shared] labelWithAI:tracks shouldStop:^BOOL { return NO; }];

    NSArray *features = [[YTMUFeatureStore shared] baseFeaturesFor:tracks];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set], *artists = [NSMutableSet set];
    for (NSUInteger i = 0; i < tracks.count; i++) {
        YTMUPlaylistItem *it = [YTMUPlaylistItem new];
        it.track = tracks[i]; it.features = features[i];
        [items addObject:it];
        [ids addObject:tracks[i].videoId];
        if ([features[i] artist].length) [artists addObject:[features[i] artist].lowercaseString];
    }
    self.seedItems = items; self.seedIds = ids; self.seedArtists = artists;

    // What YouTube Music plays after the seeds tells us which artists sit near them.
    for (YTMUPlaylistItem *it in items)
        for (YTMUTrack *t in [YTMUInnerTube radioForVideoId:it.track.videoId limit:25 error:nil] ?: @[]) {
            NSString *a = [[t.artist componentsSeparatedByString:@" · "].firstObject lowercaseString];
            if (a.length) [self.radioArtists addObject:a];
        }
    [self blendSeedsIntoQuery];
}

// Request vector = mostly the seeds, a little of the words. Unset mood targets
// default to the seeds' own.
- (void)blendSeedsIntoQuery {
    NSArray<YTMUPlaylistItem *> *seeds = self.seedItems;
    if (!seeds.count) return;
    NSData *text = [YTMUFeatureStore embed:self.query.vibeText.length ? self.query.vibeText : self.query.prompt];
    NSUInteger dim = 0;
    for (YTMUPlaylistItem *it in seeds) if (it.features.embedding.length) { dim = it.features.embedding.length / sizeof(float); break; }
    if (dim) {
        float *v = calloc(dim, sizeof(float));
        NSUInteger used = 0;
        for (YTMUPlaylistItem *it in seeds) {
            if (it.features.embedding.length != dim * sizeof(float)) continue;
            const float *e = it.features.embedding.bytes;
            for (NSUInteger k = 0; k < dim; k++) v[k] += e[k];
            used++;
        }
        double textWeight = text.length == dim * sizeof(float) ? 0.3 : 0;
        const float *t = text.bytes;
        double norm = 0;
        for (NSUInteger k = 0; k < dim; k++) {
            v[k] = (float)((1 - textWeight) * v[k] / MAX(1, used) + (textWeight ? textWeight * t[k] : 0));
            norm += v[k] * v[k];
        }
        norm = sqrt(norm);
        if (norm > 0) for (NSUInteger k = 0; k < dim; k++) v[k] /= norm;
        self.queryVector = [NSData dataWithBytes:v length:dim * sizeof(float)];
        free(v);
    }
    YTMUVibeQuery *q = self.query;
    double e = 0, va = 0;
    NSMutableOrderedSet *genres = [NSMutableOrderedSet orderedSet];
    for (YTMUPlaylistItem *it in seeds) {
        e += it.features.energy; va += it.features.valence;
        for (NSString *g in it.features.genres) if (genres.count < 4) [genres addObject:g];
    }
    if (q.energy < 0) q.energy = e / seeds.count;
    if (q.valence < 0) q.valence = va / seeds.count;
    if (!q.genres.count && genres.count) q.genres = genres.array;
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
    for (YTMUPlaylistItem *it in self.seedItems)
        if (seeds.count < 3 && ![self.discoveryFetchedFor containsObject:it.track.videoId]) [seeds addObject:it];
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
    if ([YTMUAIClient isConfigured]) {
        if (status) status(@"Asking the AI about the new finds…");
        [[YTMUFeatureStore shared] labelWithAI:tracks shouldStop:^BOOL { return [deadline timeIntervalSinceNow] < 0; }];
    }
    BOOL gender = [self.query.vocals isEqualToString:@"female"] || [self.query.vocals isEqualToString:@"male"];
    [[YTMUFeatureStore shared] enrich:tracks gender:gender progress:^(NSUInteger done, NSUInteger total) {
        if (status && total) status([NSString stringWithFormat:@"Checking new finds (%lu/%lu)…", (unsigned long)done, (unsigned long)total]);
    } shouldStop:^BOOL { return [deadline timeIntervalSinceNow] < 0; }];
    [self score:self.candidates];
}

// With an AI key: have it label the likely songs (mood, energy, genre) where
// it knows them. The AI only describes songs; it never picks them.
- (void)labelTop:(NSUInteger)k status:(void (^)(NSString *))status {
    if (![YTMUAIClient isConfigured]) return;
    NSArray *top = [self ranked];
    if (top.count > k) top = [top subarrayWithRange:NSMakeRange(0, k)];
    NSMutableArray *tracks = [NSMutableArray array];
    for (YTMUPlaylistItem *it in top) if (!it.features.aiDone) [tracks addObject:it.track];
    if (!tracks.count) return;
    if (status) status([NSString stringWithFormat:@"Asking %@ about %lu songs…", [YTMUAIClient providerName], (unsigned long)tracks.count]);
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:45];
    [[YTMUFeatureStore shared] labelWithAI:tracks shouldStop:^BOOL { return [deadline timeIntervalSinceNow] < 0; }];
    [self score:self.candidates];
}

- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query status:(void (^)(NSString *))status {
    [self setQueryAndVector:query];
    [self prepareSeeds:status];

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
    [self labelTop:MAX(120, query.count * 4) status:status];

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
            NSUInteger cap = [self.seedArtists containsObject:a] ? MIN(2, perArtist) : perArtist;
            if (a.length && [artistCount[a] unsignedIntegerValue] >= cap) continue;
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
        BOOL seedsChanged = ![self.preparedSeeds isEqualToArray:r.query.seeds ?: @[]];
        if (oldSources != r.query.sources) {
            // Different pool: rebuild, but this is rare.
            return [self buildFor:r.query status:status];
        }
        if (seedsChanged) {
            [self prepareSeeds:status];
            [self score:self.candidates];
            [self addDiscovery:status]; // radio of the new seed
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
    if ([YTMUAIClient isConfigured]) {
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

// A four-pointed sparkle (✦) centred on c.
static UIBezierPath *SparklePath(CGPoint c, CGFloat r) {
    CGFloat k = r * 0.16;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(c.x, c.y - r)];
    [p addQuadCurveToPoint:CGPointMake(c.x + r, c.y) controlPoint:CGPointMake(c.x + k, c.y - k)];
    [p addQuadCurveToPoint:CGPointMake(c.x, c.y + r) controlPoint:CGPointMake(c.x + k, c.y + k)];
    [p addQuadCurveToPoint:CGPointMake(c.x - r, c.y) controlPoint:CGPointMake(c.x - k, c.y + k)];
    [p addQuadCurveToPoint:CGPointMake(c.x, c.y - r) controlPoint:CGPointMake(c.x - k, c.y - k)];
    [p closePath];
    return p;
}

// The Musicx look: a night sky lit by glows in the playlist's mood colours,
// a scatter of stars and sparkles placed from the title (so every playlist
// gets its own), and the name in big rounded letters.
+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query {
    const CGFloat size = 1000;
    title = title.length ? title : @"Your Mix";
    NSArray<UIColor *> *mood = [MXDream moodColorsForEnergy:query.energy valence:query.valence];
    __block uint64_t s = (uint64_t)title.hash | 1;
    CGFloat (^rnd)(void) = ^CGFloat {
        s = s * 6364136223846793005ULL + 1442695040888963407ULL;
        return (CGFloat)((s >> 11) & 0xFFFFF) / (CGFloat)0x100000;
    };

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();

        // Night sky.
        CGGradientRef sky = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)MXDream.night.CGColor, (id)MXDream.dusk.CGColor], NULL);
        CGContextDrawLinearGradient(cg, sky, CGPointMake(0, 0), CGPointMake(size * 0.3, size), 0);
        CGGradientRelease(sky);

        // Glows in the mood colours.
        for (NSUInteger i = 0; i < 5; i++) {
            UIColor *c = mood[i % mood.count];
            CGPoint center = CGPointMake(size * (0.1 + 0.8 * rnd()), size * (0.05 + 0.75 * rnd()));
            CGFloat radius = size * (0.38 + 0.3 * rnd());
            CGFloat strength = i == 4 ? 0.45 : 0.8;
            NSArray *colors = @[(id)[c colorWithAlphaComponent:strength].CGColor, (id)[c colorWithAlphaComponent:strength * 0.35].CGColor,
                                (id)[c colorWithAlphaComponent:0].CGColor];
            CGFloat stops[] = {0, 0.45, 1};
            CGGradientRef glow = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, stops);
            CGContextDrawRadialGradient(cg, glow, center, 0, center, radius, 0);
            CGGradientRelease(glow);
        }

        // Stars, fainter towards the bottom where the name goes.
        for (int i = 0; i < 90; i++) {
            CGFloat x = rnd() * size, y = rnd() * size, rad = 1.2 + 3.2 * rnd() * rnd();
            CGFloat alpha = (0.25 + 0.65 * rnd()) * (y > size * 0.55 ? 0.4 : 1);
            [[UIColor colorWithWhite:1 alpha:alpha] setFill];
            CGContextFillEllipseInRect(cg, CGRectMake(x - rad, y - rad, rad * 2, rad * 2));
        }

        // A few sparkles, softly glowing, in the upper part.
        CGContextSaveGState(cg);
        CGContextSetShadowWithColor(cg, CGSizeZero, 18, [UIColor colorWithWhite:1 alpha:0.85].CGColor);
        for (int i = 0; i < 4; i++) {
            CGFloat rad = i == 0 ? 34 + 18 * rnd() : 12 + 16 * rnd();
            CGPoint c = CGPointMake(size * (0.12 + 0.78 * rnd()), size * (0.16 + 0.36 * rnd()));
            [[UIColor colorWithWhite:1 alpha:i == 0 ? 0.95 : 0.6 + 0.3 * rnd()] setFill];
            [SparklePath(c, rad) fill];
        }
        CGContextRestoreGState(cg);

        // Darken the bottom a little so the name reads on any colours.
        NSArray *shade = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0.6].CGColor];
        CGGradientRef bottom = CGGradientCreateWithColors(space, (__bridge CFArrayRef)shade, NULL);
        CGContextDrawLinearGradient(cg, bottom, CGPointMake(0, size * 0.45), CGPointMake(0, size), 0);
        CGGradientRelease(bottom);

        // Name: as big as fits in three lines.
        CGFloat margin = 72, width = size - margin * 2;
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.lineBreakMode = NSLineBreakByWordWrapping;
        ps.lineHeightMultiple = 0.92;
        NSDictionary *attrs = nil;
        CGRect box = CGRectZero;
        for (CGFloat pt = 132; pt >= 56; pt -= 6) {
            attrs = @{NSFontAttributeName: [MXDream fixedRounded:pt weight:UIFontWeightHeavy],
                      NSForegroundColorAttributeName: [UIColor whiteColor], NSParagraphStyleAttributeName: ps};
            box = [title boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
            if (box.size.height <= pt * 3.1 && box.size.height <= size * 0.46) break;
        }
        CGFloat textTop = size - 96 - ceil(box.size.height);
        CGContextSaveGState(cg);
        CGContextSetShadowWithColor(cg, CGSizeMake(0, 8), 34, [MXDream.night colorWithAlphaComponent:0.7].CGColor);
        [title drawWithRect:CGRectMake(margin, textTop, width, ceil(box.size.height))
                    options:NSStringDrawingUsesLineFragmentOrigin attributes:attrs context:nil];
        CGContextRestoreGState(cg);

        // A short accent bar above the name, and the label at the top.
        CGRect bar = CGRectMake(margin + 2, textTop - 44, 96, 10);
        CGContextSaveGState(cg);
        [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:5] addClip];
        CGGradientRef accent = CGGradientCreateWithColors(space, (__bridge CFArrayRef)[MXDream accentCGColors], NULL);
        CGContextDrawLinearGradient(cg, accent, bar.origin, CGPointMake(CGRectGetMaxX(bar), bar.origin.y), 0);
        CGGradientRelease(accent);
        CGContextRestoreGState(cg);

        [@"✦  MUSICX AI" drawAtPoint:CGPointMake(margin + 2, 70) withAttributes:@{
            NSFontAttributeName: [MXDream fixedRounded:32 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.82], NSKernAttributeName: @6}];
        CGColorSpaceRelease(space);
    }];
}

@end
