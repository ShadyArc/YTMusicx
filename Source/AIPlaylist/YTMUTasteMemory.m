#import "YTMUTasteMemory.h"
#import "YTMUVibeQuery.h"
#import "YTMUSongFeatures.h"

static const NSUInteger kMaxSessions = 30;
static const NSUInteger kSessionsInPrompt = 8;
static const NSUInteger kSongsPerListInPrompt = 12;

@interface YTMUTasteMemory ()
@property (nonatomic, copy, readwrite) NSString *profile;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *mutableSessions;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *artists, *genres, *tracks;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray *> *rules;
@end

@implementation YTMUTasteMemory

+ (instancetype)shared {
    static YTMUTasteMemory *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [YTMUTasteMemory new]; [shared load]; });
    return shared;
}

- (NSString *)path {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"YTMUAIPlaylist"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"memory.json"];
}

- (void)load {
    NSData *data = [NSData dataWithContentsOfFile:[self path]];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    _profile = [json[@"profile"] isKindOfClass:[NSString class]] ? json[@"profile"] : @"";
    _mutableSessions = [json[@"sessions"] isKindOfClass:[NSArray class]] ? json[@"sessions"] : [NSMutableArray array];
    _artists = [json[@"artists"] isKindOfClass:[NSDictionary class]] ? json[@"artists"] : [NSMutableDictionary dictionary];
    _genres = [json[@"genres"] isKindOfClass:[NSDictionary class]] ? json[@"genres"] : [NSMutableDictionary dictionary];
    _tracks = [json[@"tracks"] isKindOfClass:[NSDictionary class]] ? json[@"tracks"] : [NSMutableDictionary dictionary];
    _rules = [json[@"rules"] isKindOfClass:[NSDictionary class]] ? json[@"rules"] : [NSMutableDictionary dictionary];
}

- (void)save {
    NSDictionary *json = @{@"profile": self.profile ?: @"", @"sessions": self.mutableSessions,
                           @"artists": self.artists, @"genres": self.genres, @"tracks": self.tracks, @"rules": self.rules};
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToFile:[self path] options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

- (NSArray<NSDictionary *> *)sessions {
    @synchronized (self) { return [self.mutableSessions copy]; }
}

- (NSString *)recordSessionWithPrompt:(NSString *)prompt playlistName:(NSString *)name
                                 kept:(NSArray<NSString *> *)kept removed:(NSArray<NSString *> *)removed {
    NSString *sessionId = [NSUUID UUID].UUIDString;
    @synchronized (self) {
        [self.mutableSessions addObject:[@{
            @"id": sessionId,
            @"date": @([[NSDate date] timeIntervalSince1970]),
            @"prompt": prompt ?: @"",
            @"name": name ?: @"",
            @"kept": kept ?: @[],
            @"removed": removed ?: @[],
            @"rating": @0,
            @"note": @""
        } mutableCopy]];
        while (self.mutableSessions.count > kMaxSessions) [self.mutableSessions removeObjectAtIndex:0];
        [self save];
    }
    return sessionId;
}

- (NSMutableDictionary *)mutableSessionWithId:(NSString *)sessionId {
    for (NSMutableDictionary *s in self.mutableSessions) if ([s[@"id"] isEqualToString:sessionId]) return s;
    return nil;
}

- (NSDictionary *)sessionWithId:(NSString *)sessionId {
    @synchronized (self) { return [[self mutableSessionWithId:sessionId] copy]; }
}

- (void)setRating:(NSInteger)rating note:(NSString *)note forSession:(NSString *)sessionId {
    @synchronized (self) {
        NSMutableDictionary *s = [self mutableSessionWithId:sessionId];
        if (!s) return;
        s[@"rating"] = @(rating);
        s[@"note"] = note ?: @"";
        [self save];
    }
}

- (void)setProfile:(NSString *)profile {
    @synchronized (self) {
        _profile = [profile copy] ?: @"";
        [self save];
    }
}

static NSString *YTMUJoinSongs(NSArray *songs) {
    if (![songs isKindOfClass:[NSArray class]] || !songs.count) return @"none";
    NSArray *slice = songs.count > kSongsPerListInPrompt ? [songs subarrayWithRange:NSMakeRange(0, kSongsPerListInPrompt)] : songs;
    NSString *joined = [slice componentsJoinedByString:@"; "];
    return songs.count > slice.count ? [joined stringByAppendingFormat:@" (+%lu more)", (unsigned long)(songs.count - slice.count)] : joined;
}

- (NSString *)promptContext {
    @synchronized (self) {
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"<taste_profile>\n%@\n</taste_profile>\n",
            self.profile.length ? self.profile : @"(nothing learned yet)"];

        NSUInteger count = self.mutableSessions.count;
        NSUInteger start = count > kSessionsInPrompt ? count - kSessionsInPrompt : 0;
        if (start < count) [out appendString:@"<recent_requests>\n"];
        for (NSUInteger i = start; i < count; i++) {
            NSDictionary *s = self.mutableSessions[i];
            NSInteger rating = [s[@"rating"] integerValue];
            [out appendFormat:@"- Asked: \"%@\" | rating: %@%@\n  removed by user: %@\n",
                s[@"prompt"],
                rating > 0 ? @"liked it" : rating < 0 ? @"disliked it" : @"not rated",
                [s[@"note"] length] ? [NSString stringWithFormat:@" | note: \"%@\"", s[@"note"]] : @"",
                YTMUJoinSongs(s[@"removed"])];
        }
        if (start < count) [out appendString:@"</recent_requests>\n"];
        return out;
    }
}

#pragma mark - Affinities

static NSString *Key(NSString *s) { return [[s ?: @"" lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }

- (double)affinityForArtist:(NSString *)artist { @synchronized (self) { return [self.artists[Key(artist)] doubleValue]; } }
- (double)affinityForGenre:(NSString *)genre  { @synchronized (self) { return [self.genres[Key(genre)] doubleValue]; } }
- (double)affinityForTrack:(NSString *)videoId { @synchronized (self) { return videoId ? [self.tracks[videoId] doubleValue] : 0; } }

static void Nudge(NSMutableDictionary *d, NSString *key, double delta) {
    if (!key.length) return;
    double v = [d[key] doubleValue] + delta;
    d[key] = @(MAX(-1, MIN(1, v)));
}

- (void)learnFromKept:(NSArray<YTMUSongFeatures *> *)kept removed:(NSArray<YTMUSongFeatures *> *)removed rating:(NSInteger)rating {
    // A liked playlist confirms its songs more strongly; a disliked one weakens them.
    double keepWeight = rating > 0 ? 1.5 : rating < 0 ? 0.3 : 1.0;
    @synchronized (self) {
        for (YTMUSongFeatures *f in kept) {
            Nudge(self.tracks, f.videoId, 0.10 * keepWeight);
            Nudge(self.artists, Key(f.artist), 0.06 * keepWeight);
            for (NSString *g in f.genres) Nudge(self.genres, Key(g), 0.03 * keepWeight);
        }
        for (YTMUSongFeatures *f in removed) {
            Nudge(self.tracks, f.videoId, -0.45);
            Nudge(self.artists, Key(f.artist), -0.15);
            for (NSString *g in f.genres) Nudge(self.genres, Key(g), -0.06);
        }
        if (rating < 0) for (YTMUSongFeatures *f in kept) Nudge(self.tracks, f.videoId, -0.08);
        [self save];
    }
}

- (void)addStandingRulesFrom:(YTMUVibeQuery *)q {
    @synchronized (self) {
        NSDictionary *src = @{@"exclude_genres": q.excludeGenres ?: @[], @"exclude_languages": q.excludeLanguages ?: @[],
                              @"exclude_artists": q.excludeArtists ?: @[], @"exclude_terms": q.excludeTerms ?: @[]};
        for (NSString *k in src) {
            NSMutableOrderedSet *set = [NSMutableOrderedSet orderedSetWithArray:self.rules[k] ?: @[]];
            [set addObjectsFromArray:src[k]];
            self.rules[k] = set.array;
        }
        if (!q.allowExplicit) self.rules[@"clean"] = @[@YES];
        [self save];
    }
}

static NSArray *Merge(NSArray *a, NSArray *b) {
    NSMutableOrderedSet *s = [NSMutableOrderedSet orderedSetWithArray:a ?: @[]];
    [s addObjectsFromArray:b ?: @[]];
    return s.array;
}

- (void)applyStandingRulesTo:(YTMUVibeQuery *)q {
    @synchronized (self) {
        // A rule gives way when the request itself asks for the opposite.
        NSMutableArray *genres = [Merge(q.excludeGenres, self.rules[@"exclude_genres"]) mutableCopy];
        [genres removeObjectsInArray:q.genres];
        NSMutableArray *langs = [Merge(q.excludeLanguages, self.rules[@"exclude_languages"]) mutableCopy];
        [langs removeObjectsInArray:q.languages];
        q.excludeGenres = genres;
        q.excludeLanguages = langs;
        q.excludeArtists = Merge(q.excludeArtists, self.rules[@"exclude_artists"]);
        q.excludeTerms = Merge(q.excludeTerms, self.rules[@"exclude_terms"]);
        if ([self.rules[@"clean"] count]) q.allowExplicit = NO;
    }
}

- (NSString *)standingRulesSummary {
    @synchronized (self) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *g in self.rules[@"exclude_genres"]) [parts addObject:[@"no " stringByAppendingString:g]];
        for (NSString *l in self.rules[@"exclude_languages"]) [parts addObject:[@"no language: " stringByAppendingString:l]];
        for (NSString *a in self.rules[@"exclude_artists"]) [parts addObject:[@"no " stringByAppendingString:a]];
        for (NSString *t in self.rules[@"exclude_terms"]) [parts addObject:[@"avoid " stringByAppendingString:t]];
        if ([self.rules[@"clean"] count]) [parts addObject:@"clean only"];
        return [parts componentsJoinedByString:@", "];
    }
}

static NSString *Top(NSDictionary<NSString *, NSNumber *> *d, BOOL positive, NSUInteger n) {
    NSArray *keys = [d keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return positive ? [b compare:a] : [a compare:b];
    }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *k in keys) {
        double v = [d[k] doubleValue];
        if ((positive && v < 0.1) || (!positive && v > -0.1) || out.count >= n) break;
        [out addObject:k];
    }
    return [out componentsJoinedByString:@", "];
}

- (NSString *)topAffinitiesSummary {
    @synchronized (self) {
        NSMutableArray *lines = [NSMutableArray array];
        NSString *a = Top(self.artists, YES, 6), *g = Top(self.genres, YES, 4), *na = Top(self.artists, NO, 4), *ng = Top(self.genres, NO, 3);
        if (a.length) [lines addObject:[@"Artists you keep: " stringByAppendingString:a]];
        if (g.length) [lines addObject:[@"Genres you keep: " stringByAppendingString:g]];
        if (na.length) [lines addObject:[@"Artists you remove: " stringByAppendingString:na]];
        if (ng.length) [lines addObject:[@"Genres you remove: " stringByAppendingString:ng]];
        return [lines componentsJoinedByString:@"\n"];
    }
}

- (void)reset {
    @synchronized (self) {
        _profile = @"";
        [self.mutableSessions removeAllObjects];
        [self.artists removeAllObjects]; [self.genres removeAllObjects];
        [self.tracks removeAllObjects]; [self.rules removeAllObjects];
        [self save];
    }
}

@end
