#import "YTMUAccountPage.h"

NSString *YTMUAccountTabName(YTMUAccountTab tab) {
    switch (tab) {
        case YTMUAccountTabListening: return @"Listening";
        case YTMUAccountTabAI: return @"AI";
        case YTMUAccountTabLibrary: return @"Library";
        case YTMUAccountTabSettings: return @"Settings";
        default: return @"";
    }
}

NSArray<NSNumber *> *YTMUAccountSections(YTMUAccountTab tab, BOOL listeningOn, BOOL hasArtists, BOOL hasGeminiKey) {
    NSMutableArray<NSNumber *> *out = [NSMutableArray array];
    switch (tab) {
        case YTMUAccountTabListening:
            if (listeningOn) [out addObject:@(YTMUAccountSectionStats)];
            if (listeningOn && hasArtists) [out addObject:@(YTMUAccountSectionArtists)];
            [out addObject:@(YTMUAccountSectionListening)];
            [out addObject:@(YTMUAccountSectionClearListening)];
            break;
        case YTMUAccountTabAI:
            [out addObject:@(YTMUAccountSectionAI)];
            if (!hasGeminiKey) [out addObject:@(YTMUAccountSectionKeyHelp)];
            break;
        case YTMUAccountTabLibrary:
            [out addObject:@(YTMUAccountSectionLibrary)];
            break;
        case YTMUAccountTabSettings:
            [out addObjectsFromArray:@[@(YTMUAccountSectionPlayback), @(YTMUAccountSectionHome),
                                       @(YTMUAccountSectionRecents), @(YTMUAccountSectionTest)]];
            break;
        default:
            break;
    }
    return out;
}

static NSString *Counted(NSUInteger n, NSString *one, NSString *many) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    return [NSString stringWithFormat:@"%@ %@", [f stringFromNumber:@(n)], n == 1 ? one : many];
}

NSString *YTMUAccountSummary(NSUInteger realListens, BOOL listeningOn, NSUInteger analyzed, NSUInteger total) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (listeningOn && realListens) [parts addObject:Counted(realListens, @"real listen", @"real listens")];
    if (total && analyzed) [parts addObject:Counted(MIN(analyzed, total), @"song analyzed", @"songs analyzed")];
    return parts.count ? [parts componentsJoinedByString:@" · "] : @"Playlists from how you really listen";
}

double YTMULibraryProgress(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen) {
    if (!total) return 0;
    double details = MIN(analyzed, total) / (double)total;
    if (!canListen) return details;
    double listened = MIN(heard, total) / (double)total;
    return (details + listened) / 2;
}

static NSString *Number(NSUInteger n) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    return [f stringFromNumber:@(n)] ?: [NSString stringWithFormat:@"%lu", (unsigned long)n];
}

NSString *YTMULibraryHeadline(NSUInteger total, NSUInteger analyzed, BOOL analyzing) {
    if (!total) return analyzing ? @"Starting…" : @"Not analyzed yet";
    return [NSString stringWithFormat:@"%@ of %@ songs", Number(MIN(analyzed, total)), Number(total)];
}

NSString *YTMULibraryNote(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing) {
    if (!total) return @"Looks up the details of the songs you like and play";
    if (canListen) return [NSString stringWithFormat:@"The music model has heard %@ of them", Number(MIN(heard, total))];
    if (analyzed >= total) return @"Every song is analyzed";
    return analyzing ? @"Analyzing while YouTube Music is open" : @"Paused. Tap Your library to carry on";
}
