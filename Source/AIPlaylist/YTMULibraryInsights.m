#import "YTMULibraryInsights.h"

@implementation YTMUInsightRow
@end

// In this order everywhere: high energy first, then the happier side.
static NSString *const kMoodNames[4] = {@"Happy & upbeat", @"Dark & intense", @"Chill & warm", @"Moody & mellow"};

static NSUInteger MoodIndex(YTMUSongFeatures *f) {
    BOOL high = f.energy >= 0.55, happy = f.valence >= 0.5;
    return high ? (happy ? 0 : 1) : (happy ? 2 : 3);
}

// "en" -> "English"; codes Apple doesn't name stay as they are, in capitals.
static NSString *LanguageName(NSString *code) {
    if (!code.length) return nil;
    static NSLocale *english; static dispatch_once_t once;
    dispatch_once(&once, ^{ english = [NSLocale localeWithLocaleIdentifier:@"en_US"]; });
    NSString *name = [english displayNameForKey:NSLocaleLanguageCode value:code];
    return name.length ? name : code.uppercaseString;
}

static void Count(NSMutableDictionary<NSString *, NSNumber *> *counts, NSString *key) {
    counts[key] = @(counts[key].unsignedIntegerValue + 1);
}

// Rows for counts, as shares of total: by count (most first) or by name, at most limit.
static NSArray<YTMUInsightRow *> *Rows(NSDictionary<NSString *, NSNumber *> *counts, NSUInteger total, NSUInteger limit, BOOL byName,
                                       NSDictionary<NSString *, NSString *> *displayNames) {
    NSArray<NSString *> *keys = [counts.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (!byName) {
            NSComparisonResult c = [counts[b] compare:counts[a]];
            if (c != NSOrderedSame) return c;
        }
        return [a compare:b];
    }];
    NSMutableArray<YTMUInsightRow *> *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        if (rows.count >= limit) break;
        YTMUInsightRow *row = [YTMUInsightRow new];
        row.name = displayNames[key] ?: key;
        row.count = counts[key].unsignedIntegerValue;
        row.share = total ? (double)row.count / total : 0;
        [rows addObject:row];
    }
    return rows;
}

@implementation YTMULibraryInsights

+ (BOOL)isAnalyzed:(YTMUSongFeatures *)f {
    return f.metadataDone && f.detailsDone && f.lyricsDone;
}

+ (NSString *)genreName:(NSString *)genre {
    static NSDictionary<NSString *, NSString *> *names; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        NSDictionary<NSString *, NSArray<NSString *> *> *groups = @{
            @"Hip-Hop/Rap": @[@"rap/hip hop", @"hip hop", @"hip-hop", @"hiphop", @"rap", @"trap", @"drill"],
            @"Dance/Electronic": @[@"dance", @"electro", @"edm", @"electronic", @"house", @"techno"],
            @"Alternative/Indie": @[@"alternative", @"indie", @"alt"],
            @"R&B": @[@"r&b", @"rnb"],
            @"Soul & Funk": @[@"soul & funk", @"soul", @"funk"],
            @"Film & Game Music": @[@"films/games", @"soundtrack", @"film score"],
            @"Latin": @[@"latin music", @"latin", @"reggaeton"],
            @"K-Pop": @[@"k-pop", @"kpop"],
            @"Indian/Bollywood": @[@"indian music", @"bollywood"]};
        for (NSString *name in groups) for (NSString *key in groups[name]) m[key] = name;
        names = m;
    });
    NSString *key = [[genre ?: @"" lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!key.length) return nil;
    return names[key] ?: key.capitalizedString;
}

+ (NSString *)styleName:(NSString *)style {
    return [style componentsSeparatedByString:@"---"].lastObject;
}

// What the music model heard: each song once, whether or not the rest is looked up.
- (void)addSoundOf:(NSArray<YTMUSongFeatures *> *)songs {
    NSDictionary<NSString *, NSString *> *moodNames = @{@"danceable": @"Danceable", @"relaxed": @"Relaxed", @"happy": @"Happy",
                                                        @"sad": @"Sad", @"party": @"Party", @"aggressive": @"Intense"};
    NSMutableDictionary<NSString *, NSNumber *> *styles = [NSMutableDictionary dictionary], *moods = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSUInteger heard = 0, unheard = 0, withStyle = 0, singers = 0, women = 0, electronicKnown = 0, electronic = 0;
    NSMutableSet<NSString *> *unheardSeen = [NSMutableSet set];
    for (YTMUSongFeatures *f in songs) {
        YTMUSoundLabels *s = f.sound;
        if (!s) {
            // Tried, but nothing to listen to (no preview found).
            if (f.soundDone && !(f.videoId.length && [unheardSeen containsObject:f.videoId])) {
                unheard++;
                if (f.videoId.length) [unheardSeen addObject:f.videoId];
            }
            continue;
        }
        if (f.videoId.length) {
            if ([seen containsObject:f.videoId]) continue;
            [seen addObject:f.videoId];
        }
        heard++;
        NSString *style = s.styles.count ? [YTMULibraryInsights styleName:s.styles.firstObject] : nil;
        if (style.length) { withStyle++; Count(styles, style); }
        for (NSString *key in moodNames) if ([s mood:key] >= 0.5) Count(moods, moodNames[key]);
        NSString *singer = [s singer];
        if (singer) { singers++; if ([singer isEqualToString:@"female"]) women++; }
        double e = [s mood:@"electronic"];
        if (e >= 0) { electronicKnown++; if (e >= 0.5) electronic++; }
    }
    _listenedCount = heard;
    _unheardCount = unheard;
    _styles = Rows(styles, withStyle, 5, NO, nil);
    _soundMoods = Rows(moods, heard, 4, NO, nil);
    _femaleShare = singers ? (double)women / singers : -1;
    _electronicShare = electronicKnown ? (double)electronic / electronicKnown : -1;
}

+ (NSString *)moodOf:(YTMUSongFeatures *)f {
    return kMoodNames[MoodIndex(f)];
}

+ (NSInteger)yearOf:(YTMUSongFeatures *)f {
    if (f.aiYear > 0) return f.aiYear;
    return f.year > 0 ? f.year : 0;
}

+ (NSArray<NSString *> *)factsFor:(YTMUSongFeatures *)f {
    NSMutableArray<NSString *> *facts = [NSMutableArray array];
    if (f.tempo > 0) [facts addObject:[NSString stringWithFormat:@"%ld BPM", lround(f.tempo)]];
    NSString *genre = f.genres.count ? [self genreName:f.genres.firstObject] : nil;
    if (genre) [facts addObject:genre];
    NSInteger year = [self yearOf:f];
    if (year > 0) [facts addObject:[NSString stringWithFormat:@"%ld", (long)year]];
    NSString *language = LanguageName(f.language);
    if (language) [facts addObject:language];
    [facts addObject:[self moodOf:f]];
    return facts;
}

+ (instancetype)insightsFor:(NSArray<YTMUSongFeatures *> *)songs {
    YTMULibraryInsights *in = [YTMULibraryInsights new];
    NSMutableDictionary<NSString *, NSNumber *> *genres = [NSMutableDictionary dictionary], *decades = [NSMutableDictionary dictionary],
                                                *languages = [NSMutableDictionary dictionary], *artists = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *artistNames = [NSMutableDictionary dictionary]; // first spelling seen
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSUInteger moods[4] = {0, 0, 0, 0};
    NSUInteger analyzed = 0, withGenre = 0, withYear = 0, withLanguage = 0, withBPM = 0, withArtist = 0, explicitKnown = 0, explicitYes = 0;
    double bpmSum = 0;
    for (YTMUSongFeatures *f in songs) {
        if (![self isAnalyzed:f]) continue;
        if (f.videoId.length) {
            if ([seen containsObject:f.videoId]) continue;
            [seen addObject:f.videoId];
        }
        analyzed++;
        moods[MoodIndex(f)]++;
        NSString *genre = f.genres.count ? [self genreName:f.genres.firstObject] : nil;
        if (genre) { withGenre++; Count(genres, genre); }
        NSInteger year = [self yearOf:f];
        if (year > 0) {
            withYear++;
            Count(decades, [NSString stringWithFormat:@"%lds", (long)(year / 10 * 10)]);
            if (!in->_oldest || year < [self yearOf:in->_oldest]) in->_oldest = f;
            if (!in->_newest || year > [self yearOf:in->_newest]) in->_newest = f;
        }
        NSString *language = LanguageName(f.language);
        if (language) { withLanguage++; Count(languages, language); }
        if (f.tempo > 0) {
            withBPM++;
            bpmSum += f.tempo;
            if (!in->_fastest || f.tempo > in->_fastest.tempo) in->_fastest = f;
            if (!in->_slowest || f.tempo < in->_slowest.tempo) in->_slowest = f;
        }
        if (f.explicitFlag >= 0) { explicitKnown++; if (f.explicitFlag == 1) explicitYes++; }
        if (f.instrumental == 1) in->_instrumentalCount++;
        NSString *artist = [f.artist stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (artist.length) {
            NSString *key = artist.lowercaseString;
            withArtist++;
            Count(artists, key);
            if (!artistNames[key]) artistNames[key] = artist;
        }
    }
    in->_analyzedCount = analyzed;
    in->_genres = Rows(genres, withGenre, 5, NO, nil);
    in->_decades = Rows(decades, withYear, NSUIntegerMax, YES, nil);
    in->_languages = Rows(languages, withLanguage, 4, NO, nil);
    in->_artists = Rows(artists, withArtist, 3, NO, artistNames);
    in->_artistCount = artists.count;
    in->_averageBPM = withBPM ? bpmSum / withBPM : 0;
    in->_explicitShare = explicitKnown ? (double)explicitYes / explicitKnown : -1;
    NSMutableArray<YTMUInsightRow *> *moodRows = [NSMutableArray array];
    for (NSUInteger i = 0; i < 4; i++) {
        YTMUInsightRow *row = [YTMUInsightRow new];
        row.name = kMoodNames[i];
        row.count = moods[i];
        row.share = analyzed ? (double)moods[i] / analyzed : 0;
        [moodRows addObject:row];
    }
    in->_moods = moodRows;
    [in addSoundOf:songs];
    return in;
}

@end

NSTimeInterval YTMUSecondsLeft(NSUInteger doneThisRun, NSTimeInterval elapsed, NSUInteger remaining) {
    if (doneThisRun < 10 || elapsed < 10) return -1;
    return remaining / (doneThisRun / elapsed);
}

NSString *YTMUTimeLeftText(NSTimeInterval seconds) {
    if (seconds < 0) return nil;
    if (seconds < 60) return @"Less than a minute left";
    long minutes = lround(seconds / 60.0);
    if (minutes < 60) return [NSString stringWithFormat:@"About %ld min left", minutes];
    long hours = minutes / 60, rest = minutes % 60;
    return rest ? [NSString stringWithFormat:@"About %ld h %ld min left", hours, rest]
                : [NSString stringWithFormat:@"About %ld h left", hours];
}

NSArray<YTMUTrack *> *YTMUMostPlayedFirst(NSArray<YTMUTrack *> *tracks, NSDictionary<NSString *, NSNumber *> *listens) {
    // The original position breaks ties, so the order never depends on the sort.
    NSMutableArray<NSArray *> *keyed = [NSMutableArray arrayWithCapacity:tracks.count];
    // What they play lately comes first: YouTube Music's Replay Mix (in its order), then real
    // listens, then the songs played most recently in the history, then plays, then likes.
    // Places are turned into "more first" keys: 0 (not there) sorts last.
    [tracks enumerateObjectsUsingBlock:^(YTMUTrack *t, NSUInteger i, BOOL *stop) {
        NSUInteger heard = [listens[t.videoId ?: @""] unsignedIntegerValue];
        long long replay = t.replayRank ? -(long long)t.replayRank : LLONG_MIN, recent = t.recentRank ? -(long long)t.recentRank : LLONG_MIN;
        [keyed addObject:@[t, @(replay), @(heard), @(recent), @(t.playCount), @([t.source isEqualToString:@"liked"]), @(i)]];
    }];
    [keyed sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) {
        for (NSUInteger k = 1; k <= 5; k++) {
            NSComparisonResult r = [y[k] compare:x[k]]; // more first
            if (r != NSOrderedSame) return r;
        }
        return [x[6] compare:y[6]];
    }];
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray arrayWithCapacity:keyed.count];
    for (NSArray *k in keyed) [out addObject:k[0]];
    return out;
}

NSString *YTMULibraryProblemText(BOOL read, NSUInteger songs, BOOL signedIn) {
    if (!read) return signedIn ? @"Couldn't reach YouTube Music to read your library. Check your connection, then try again."
                               : @"Couldn't read your library. Make sure you're signed in to YouTube Music, then try again.";
    if (!songs) return @"There are no liked songs or history to analyze yet. Like or play some songs, then try again.";
    return nil;
}

NSArray<YTMUTrack *> *YTMUPlayedFirst(NSArray<YTMUTrack *> *tracks, NSArray<YTMUTrack *> *played) {
    NSMutableDictionary<NSString *, YTMUTrack *> *byId = [NSMutableDictionary dictionaryWithCapacity:tracks.count];
    for (YTMUTrack *t in tracks) if (t.videoId && !byId[t.videoId]) byId[t.videoId] = t;
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray arrayWithCapacity:tracks.count + played.count];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (YTMUTrack *t in played) {
        if (!t.videoId || [seen containsObject:t.videoId]) continue;
        [seen addObject:t.videoId];
        [out addObject:byId[t.videoId] ?: t];
    }
    for (YTMUTrack *t in tracks) if (!t.videoId || ![seen containsObject:t.videoId]) [out addObject:t];
    return out;
}

YTMULibraryStage YTMULibraryStageFor(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen) {
    if (!total || analyzed < total) return YTMULibraryStageDetails;
    return canListen && heard < total ? YTMULibraryStageListening : YTMULibraryStageDone;
}

BOOL YTMUAnalysisMayGoOn(BOOL onScreen, NSTimeInterval sinceMusic) {
    // The player moves about once a second while playing; 8 s allows for a slow moment.
    return onScreen || (sinceMusic >= 0 && sinceMusic < 8);
}
