#import "YTMUAccountPage.h"
#import "YTMULibraryInsights.h"

NSString *YTMUAccountTabName(YTMUAccountTab tab) {
    switch (tab) {
        case YTMUAccountTabListening: return @"Listening";
        case YTMUAccountTabAI: return @"AI";
        case YTMUAccountTabLibrary: return @"Library";
        case YTMUAccountTabSettings: return @"Settings";
        default: return @"";
    }
}

NSArray<NSNumber *> *YTMUAccountSections(YTMUAccountTab tab, YTMUAccountHas has) {
    NSMutableArray<NSNumber *> *out = [NSMutableArray array];
    switch (tab) {
        case YTMUAccountTabListening:
            [out addObject:@(YTMUAccountSectionHours)]; // says so while there's nothing
            if (has & YTMUAccountHasArtists) [out addObject:@(YTMUAccountSectionArtists)];
            if (has & YTMUAccountHasRepeat) [out addObject:@(YTMUAccountSectionRepeat)];
            if (has & YTMUAccountHasStarts) [out addObject:@(YTMUAccountSectionStarts)];
            [out addObject:@(YTMUAccountSectionLearns)];
            break;
        case YTMUAccountTabAI:
            [out addObject:@(YTMUAccountSectionAI)];
            break;
        case YTMUAccountTabLibrary:
            [out addObject:@(YTMUAccountSectionLibrary)];
            break;
        case YTMUAccountTabSettings:
            [out addObjectsFromArray:@[@(YTMUAccountSectionPlaying), @(YTMUAccountSectionNewPlaylists), @(YTMUAccountSectionTalking),
                                       @(YTMUAccountSectionLook), @(YTMUAccountSectionData), @(YTMUAccountSectionHelp)]];
            break;
        default:
            break;
    }
    return out;
}

static NSString *Number(NSUInteger n) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    return [f stringFromNumber:@(n)] ?: [NSString stringWithFormat:@"%lu", (unsigned long)n];
}

NSString *YTMUCounted(NSUInteger n, NSString *one, NSString *many) {
    return [NSString stringWithFormat:@"%@ %@", Number(n), n == 1 ? one : many];
}

NSString *YTMUAccountSummary(NSUInteger realListens, NSUInteger analyzed, NSUInteger total) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (realListens) [parts addObject:YTMUCounted(realListens, @"real listen", @"real listens")];
    if (total && analyzed) [parts addObject:YTMUCounted(MIN(analyzed, total), @"song known", @"songs known")];
    return parts.count ? [parts componentsJoinedByString:@" · "] : @"Playlists from how you really listen";
}

NSString *YTMUAINote(NSString *provider, BOOL hasKey, NSString *problem, NSString *standIn, NSUInteger today) {
    if ([provider isEqualToString:@"device"]) return @"No account needed";
    if (!hasKey) return @"Needs a key";
    if (standIn.length) return [standIn stringByAppendingString:@" answers for it right now"];
    if (problem.length) return @"Not answering, your phone does it";
    return today ? [@"Working · " stringByAppendingString:[YTMUCounted(today, @"request", @"requests") stringByAppendingString:@" today"]] : @"Working";
}

NSString *YTMUPrivateNote(NSTimeInterval until, NSTimeInterval now) {
    if (until <= now) return @"For a party, or a friend on your phone";
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone defaultTimeZone];
    NSCalendarUnit parts = NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute;
    NSDateComponents *end = [calendar components:parts fromDate:[NSDate dateWithTimeIntervalSince1970:until]];
    NSDateComponents *today = [calendar components:parts fromDate:[NSDate dateWithTimeIntervalSince1970:now]];
    if (end.hour == 6 && !end.minute && end.day != today.day) return @"On until tomorrow morning";
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterNoStyle;
    f.timeStyle = NSDateFormatterShortStyle;
    return [@"On until " stringByAppendingString:[f stringFromDate:[NSDate dateWithTimeIntervalSince1970:until]]];
}

NSString *YTMUCountsNote(NSUInteger realListens, NSUInteger leftOut) {
    if (!realListens && !leftOut) return @"Nothing yet";
    NSString *real = YTMUCounted(realListens, @"real listen", @"real listens");
    return leftOut ? [NSString stringWithFormat:@"%@, %@ left out", real, Number(leftOut)] : real;
}

NSString *YTMUPlayedNote(NSUInteger times) {
    return times == 1 ? @"played once" : [NSString stringWithFormat:@"played %@ times", Number(times)];
}

NSString *YTMULearnNote(NSUInteger accounts) {
    return accounts > 1 ? @"Stays on this phone, per account" : @"Stays on this phone";
}

NSString *YTMUArtistNote(NSUInteger listens, NSString *since, NSUInteger songs) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (listens) {
        NSString *from = since.length ? [NSString stringWithFormat:@" %@%@", [since substringToIndex:1].lowercaseString, [since substringFromIndex:1]] : @"";
        [parts addObject:[YTMUCounted(listens, @"listen", @"listens") stringByAppendingString:from]];
    }
    if (songs) [parts addObject:[NSString stringWithFormat:@"%@ of their songs in your library", Number(songs)]];
    return [parts componentsJoinedByString:@" · "];
}

NSString *YTMULeaningNote(NSInteger leaning) {
    return leaning <= -2 ? @"Not in any playlist, unless you ask for them by name." : leaning < 0 ? @"Now and then."
         : leaning > 0 ? @"A bit more than you play them." : @"As often as you play them.";
}

// "Mira Sól" and "MIRA SOL" are one.
static NSString *Plain(NSString *name) {
    NSString *folded = [name stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
    return [[folded componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
}

NSString *YTMUArtistPicture(id reply, NSString *name) {
    NSArray *found = [reply isKindOfClass:[NSDictionary class]] ? reply[@"data"] : nil;
    NSString *wanted = Plain(name ?: @""), *best = nil;
    if (![found isKindOfClass:[NSArray class]] || !wanted.length) return nil;
    double fans = -1;
    for (NSDictionary *a in found) {
        if (![a isKindOfClass:[NSDictionary class]] || ![a[@"name"] isKindOfClass:[NSString class]] || ![Plain(a[@"name"]) isEqualToString:wanted]) continue;
        NSString *link = [a[@"picture_big"] isKindOfClass:[NSString class]] ? a[@"picture_big"] : a[@"picture_medium"];
        NSURL *url = [link isKindOfClass:[NSString class]] ? [NSURL URLWithString:link] : nil;
        // Without a picture of their own, Deezer's grey one has no id in its address.
        if (![url.scheme isEqualToString:@"https"] || ![url.host hasSuffix:@".dzcdn.net"] || [link rangeOfString:@"/artist//"].location != NSNotFound) continue;
        double n = [a[@"nb_fan"] isKindOfClass:[NSNumber class]] ? [a[@"nb_fan"] doubleValue] : 0;
        if (n > fans) { fans = n; best = link; }
    }
    return best;
}

double YTMULibraryProgress(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen) {
    if (!total) return 0;
    double details = MIN(analyzed, total) / (double)total;
    if (!canListen) return details;
    double listened = MIN(heard, total) / (double)total;
    return (details + listened) / 2;
}

NSString *YTMULibraryHeadline(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing) {
    if (!total) return analyzing ? @"Reading your music…" : canListen ? @"Not listened to yet" : @"Not looked up yet";
    BOOL listening = canListen && analyzed >= total;
    NSUInteger done = MIN(listening ? heard : analyzed, total);
    NSString *what = listening ? @"heard" : @"looked up";
    if (done < total) return [NSString stringWithFormat:@"%@ of %@ songs %@", Number(done), Number(total), what];
    return total == 1 ? [@"1 song " stringByAppendingString:what] : [NSString stringWithFormat:@"All %@ songs %@", Number(total), what];
}

NSString *YTMULibraryNote(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing, BOOL paused, NSTimeInterval left) {
    if (total && analyzed >= total && (!canListen || heard >= total)) return @"New songs follow as you like and play them";
    if (paused) return @"Paused";
    if (!analyzing) return total ? @"Carries on when you tap play" : @"So playlists fit what your songs really sound like";
    NSString *now = canListen && total && analyzed >= total ? @"Listening, most played first"
        : canListen ? @"Looking up their details, then it listens" : @"Looking up their details, most played first";
    NSString *time = YTMUTimeLeftText(left);
    return time ? [NSString stringWithFormat:@"%@ · %@", now, time] : now;
}

NSString *YTMUForgetAllTitle(NSUInteger accounts) {
    return accounts > 1 ? @"Forget everything for this account?" : @"Forget everything?";
}

NSString *YTMUClearRecentsTitle(NSUInteger accounts) {
    return accounts > 1 ? @"Clear recent requests for this account?" : @"Clear recent requests?";
}

NSString *YTMUSwitchedText(BOOL signedOut, BOOL wasSignedOut) {
    if (signedOut) return @"Sign in to YouTube Music to use your own music.";
    return wasSignedOut ? nil : @"You switched accounts, so this now follows this account's music.";
}

BOOL YTMUPictureOnScreenIsTheirs(BOOL settled, NSTimeInterval sinceSwitch, BOOL hasLink) {
    if (!settled) return NO;
    return sinceSwitch < 0 || (sinceSwitch >= 5 && !hasLink); // just after a switch the old one can still show
}
