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

NSString *YTMUListeningNote(BOOL listeningOn, NSUInteger accounts) {
    if (!listeningOn) return @"Off: no plays are recorded. History songs are still used, with less weight.";
    NSString *note = @"Only real listens count as liking a song. Skips (under 30 seconds), quick previews and songs that kept playing while you were away or asleep are not counted.";
    return accounts > 1 ? [note stringByAppendingString:@" Each account on this phone has its own."] : note;
}

NSString *YTMUClearTitle(BOOL recents, NSUInteger accounts) {
    return [NSString stringWithFormat:@"Clear %@%@?", recents ? @"recent requests" : @"listening log", accounts > 1 ? @" for this account" : @""];
}

NSString *YTMUSwitchedText(BOOL signedOut, BOOL wasSignedOut) {
    if (signedOut) return @"Sign in to YouTube Music to use your own music.";
    return wasSignedOut ? nil : @"You switched accounts, so this now follows this account's music.";
}

BOOL YTMUPictureOnScreenIsTheirs(BOOL settled, NSTimeInterval sinceSwitch, BOOL hasLink) {
    if (!settled) return NO;
    return sinceSwitch < 0 || (sinceSwitch >= 5 && !hasLink); // just after a switch the old one can still show
}
