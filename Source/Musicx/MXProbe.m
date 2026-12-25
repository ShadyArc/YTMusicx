#import "MXProbe.h"

static NSMutableDictionary<NSString *, NSArray<NSString *> *> *Names(void) { // id -> name, title, artist
    static NSMutableDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ names = [NSMutableDictionary dictionary]; });
    return names;
}

// On one line, whatever is in it.
static NSString *Line(NSString *text) {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    if (![text isKindOfClass:[NSString class]]) return @"";
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *word in [text componentsSeparatedByCharactersInSet:spaces]) if (word.length) [words addObject:word];
    return [words componentsJoinedByString:@" "];
}

void MXProbeKeepName(NSString *videoId, NSString *title, NSString *artist) {
    title = Line(title);
    artist = Line(artist);
    if (!videoId.length || !title.length) return;
    if ([artist hasSuffix:@" - Topic"]) artist = [artist substringToIndex:artist.length - 8]; // YouTube's own artist channels
    NSString *name = [NSString stringWithFormat:@"\u201c%@\u201d", title];
    if (artist.length) name = [name stringByAppendingFormat:@" by %@", artist];
    @synchronized (Names()) { Names()[videoId] = @[name, title, artist ?: @""]; }
}

NSString *MXProbeNameOf(NSString *videoId) {
    if (!videoId.length) return nil;
    @synchronized (Names()) { return Names()[videoId][0]; }
}

NSString *MXProbeArtistOf(NSString *videoId) {
    if (!videoId.length) return nil;
    @synchronized (Names()) { return Names()[videoId][2]; }
}

NSString *MXProbeTitleOf(NSString *videoId) {
    if (!videoId.length) return nil;
    @synchronized (Names()) { return Names()[videoId][1]; }
}

BOOL MXProbeShowsSong(NSString *title, double duration, NSString *before, double length, double waited) {
    if (![title isKindOfClass:[NSString class]] || !title.length) return NO;
    if (duration > 0 && length > 0 && fabs(duration - length) > 2) return NO;
    return ![title isEqualToString:before] || waited >= 5;
}
