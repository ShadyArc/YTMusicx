#import "YTMULibraryInsights.h"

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
