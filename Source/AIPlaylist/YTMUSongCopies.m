#import "YTMUSongCopies.h"
#import "YTMUSongName.h"

// Lowercase, accents folded, letters and digits only (any script).
static NSString *Fold(NSString *s) {
    NSString *folded = [[s ?: @"" lowercaseString] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];
    NSMutableString *out = [NSMutableString stringWithCapacity:folded.length];
    for (NSUInteger i = 0; i < folded.length; i++) {
        unichar c = [folded characterAtIndex:i];
        if ([keep characterIsMember:c]) [out appendFormat:@"%C", c];
    }
    return out;
}

// "Artist · Album · 2021" or "Artist A, Artist B & C" -> "Artist A"
static NSString *FirstArtist(NSString *artistInfo) {
    NSString *first = [[artistInfo ?: @"" componentsSeparatedByString:@" · "] firstObject] ?: @"";
    for (NSString *sep in @[@", ", @" & ", @" feat. ", @" ft. ", @" x ", @" and "]) {
        NSRange r = [first rangeOfString:sep options:NSCaseInsensitiveSearch];
        if (r.location != NSNotFound && r.location > 0) first = [first substringToIndex:r.location];
    }
    return first;
}

static NSRegularExpression *Regex(NSString *pattern) {
    return [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
}

// Whether a decoration only says how the recording was put up, not which recording it is:
// "Official Music Video", "Lyrics", "Remastered 2011", "HD", "feat. X"…
static BOOL Packaging(NSString *part) {
    static NSRegularExpression *featuring, *words; static dispatch_once_t once;
    dispatch_once(&once, ^{
        featuring = Regex(@"^\\s*(feat\\.?|ft\\.?|featuring|with)(\\s|$)");
        words = Regex(@"\\b(official|music|video|audio|lyrics?|visuali[sz]er|remaster(ed)?|hd|hq|4k|mv|m/v|explicit|clean|album|single|"
                      @"version|radio|edit|original|digital(ly)?|mono|stereo|colou?r|coded|(19|20)\\d\\d)\\b");
    });
    if (!part.length) return YES;
    if ([featuring firstMatchInString:part options:0 range:NSMakeRange(0, part.length)]) return YES;
    NSString *rest = [words stringByReplacingMatchesInString:part options:0 range:NSMakeRange(0, part.length) withTemplate:@""];
    return Fold(rest).length == 0;
}

@implementation YTMUSongCopies

+ (BOOL)isPackaging:(NSString *)part { return Packaging(part); }

+ (NSString *)decorationsOf:(NSString *)title artist:(NSString *)artist base:(NSString **)base {
    static NSRegularExpression *groups; static dispatch_once_t once;
    dispatch_once(&once, ^{ groups = [NSRegularExpression regularExpressionWithPattern:@"[\\(\\[]([^\\)\\]]*)[\\)\\]]" options:0 error:nil]; });
    return [[self partsOf:title artist:artist base:base groups:groups] componentsJoinedByString:@" "];
}

+ (NSString *)versionOf:(NSString *)title artist:(NSString *)artist {
    static NSRegularExpression *remix; static dispatch_once_t once; // "Song DJ Remix", "Song Remix | Sinhala DJ"
    dispatch_once(&once, ^{ remix = [NSRegularExpression regularExpressionWithPattern:@"\\S\\s+(?:dj\\s+)?(?:remix|mash[ -]?up|bootleg)\\s*(?:$|[|/])" options:NSRegularExpressionCaseInsensitive error:nil]; });
    NSString *said = [self decorationsOf:title artist:artist base:NULL], *t = title ?: @"";
    if ([remix firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) said = [said stringByAppendingString:@" remix"];
    return YTMUVersionWords(said);
}

+ (NSArray<NSString *> *)partsOf:(NSString *)title artist:(NSString *)artist base:(NSString **)base groups:(NSRegularExpression *)groups {
    NSString *t = title ?: @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableString *plain = [NSMutableString string];
    NSUInteger at = 0;
    for (NSTextCheckingResult *m in [groups matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        [plain appendString:[t substringWithRange:NSMakeRange(at, m.range.location - at)]];
        [parts addObject:[t substringWithRange:[m rangeAtIndex:1]]];
        at = NSMaxRange(m.range);
    }
    [plain appendString:[t substringFromIndex:at]];
    NSString *rest = plain;
    NSRange first = [rest rangeOfString:@" - "];
    NSString *who = Fold(artist);
    if (first.location != NSNotFound && who.length && [Fold([rest substringToIndex:first.location]) containsString:who])
        rest = [rest substringFromIndex:NSMaxRange(first)];
    NSRange dash = [rest rangeOfString:@" - " options:NSBackwardsSearch];
    if (dash.location != NSNotFound && dash.location > 0) {
        [parts addObject:[rest substringFromIndex:NSMaxRange(dash)]];
        rest = [rest substringToIndex:dash.location];
    }
    if (base) *base = [rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return parts;
}

+ (NSString *)keyForTitle:(NSString *)title artist:(NSString *)artistInfo {
    static NSRegularExpression *groups, *featuring; static dispatch_once_t once;
    dispatch_once(&once, ^{
        groups = [NSRegularExpression regularExpressionWithPattern:@"[\\(\\[]([^\\)\\]]*)[\\)\\]]" options:0 error:nil];
        featuring = Regex(@"\\s+(feat\\.?|ft\\.?|featuring)\\s.*$");
    });
    if (!Fold(title).length) return @"";
    NSString *artist = FirstArtist(artistInfo), *base = nil;
    NSArray<NSString *> *parts = [self partsOf:title artist:artist base:&base groups:groups];
    base = [featuring stringByReplacingMatchesInString:base options:0 range:NSMakeRange(0, base.length) withTemplate:@""];
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *p in parts) if (!Packaging(p)) [kept addObject:Fold(p)];
    [kept sortUsingSelector:@selector(compare:)];
    NSString *name = Fold(base).length ? Fold(base) : Fold(title);
    return [NSString stringWithFormat:@"%@|%@|%@", Fold(artist), name, [kept componentsJoinedByString:@" "]];
}

static int KindRank(YTMUTrack *t) {
    return [t.kind isEqualToString:@"song"] ? 2 : t.kind ? 0 : 1;
}

+ (NSArray<YTMUTrack *> *)mergeCopies:(NSArray<YTMUTrack *> *)tracks plays:(NSUInteger (^)(YTMUTrack *))plays {
    NSMutableArray<NSMutableArray<YTMUTrack *> *> *groups = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<YTMUTrack *> *> *byKey = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in tracks ?: @[]) {
        NSString *k = [self keyForTitle:t.title artist:t.artist];
        NSMutableArray *g = k.length ? byKey[k] : nil;
        if (g) { [g addObject:t]; continue; }
        g = [NSMutableArray arrayWithObject:t];
        if (k.length) byKey[k] = g;
        [groups addObject:g];
    }
    NSMutableArray<YTMUTrack *> *out = [NSMutableArray arrayWithCapacity:groups.count];
    for (NSArray<YTMUTrack *> *g in groups) {
        if (g.count == 1) { [out addObject:g[0]]; continue; }
        YTMUTrack *best = g[0];
        NSUInteger bestPlays = plays ? plays(best) : best.playCount;
        for (YTMUTrack *t in g) {
            NSUInteger p = plays ? plays(t) : t.playCount;
            if (p > bestPlays || (p == bestPlays && KindRank(t) > KindRank(best))) { best = t; bestPlays = p; }
        }
        YTMUTrack *m = [YTMUTrack new];
        m.videoId = best.videoId; m.title = best.title; m.artist = best.artist; m.kind = best.kind; m.markedExplicit = best.markedExplicit;
        m.source = best.source; m.duration = best.duration;
        NSMutableArray<NSString *> *others = [NSMutableArray array];
        for (YTMUTrack *t in g) {
            m.playCount += t.playCount;
            if (t.recentRank && (!m.recentRank || t.recentRank < m.recentRank)) m.recentRank = t.recentRank;
            if (t.replayRank && (!m.replayRank || t.replayRank < m.replayRank)) m.replayRank = t.replayRank;
            if ([t.source isEqualToString:@"liked"]) {
                m.source = @"liked";
                if (t.likedRank && (!m.likedRank || t.likedRank < m.likedRank)) m.likedRank = t.likedRank;
                m.likedSince = MAX(m.likedSince, t.likedSince);
            }
            m.unlikedAt = MAX(m.unlikedAt, t.unlikedAt);
            if (!m.duration) m.duration = t.duration;
            if (t != best && t.videoId.length) [others addObject:t.videoId];
            for (NSString *o in t.otherCopies ?: @[]) [others addObject:o];
        }
        if ([m.source isEqualToString:@"liked"]) m.unlikedAt = 0; // still liked as another copy
        m.otherCopies = others;
        [out addObject:m];
    }
    return out;
}

@end
