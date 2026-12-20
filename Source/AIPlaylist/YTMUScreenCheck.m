#import "YTMUScreenCheck.h"

BOOL YTMUBlocksWelcome(NSString *className) {
    if (!className.length) return NO;
    NSString *name = className.lowercaseString;
    for (NSString *word in @[@"signin", @"login", @"authentication", @"workaround", @"onboarding", @"consent",
                             @"alert", @"dialog"])
        if ([name containsString:word]) return YES;
    return NO;
}

double YTMUAccountPictureScore(double x, double y, double w, double h, double windowWidth,
                               BOOL round, BOOL isTemplate, BOOL labelled) {
    if (isTemplate || (!round && !labelled)) return 0;
    if (w < 18 || w > 56 || h < 18 || h > 56 || fabs(w - h) > 3) return 0;
    if (y + h > 160) return 0;                       // the top bar, below the status bar
    double centre = x + w / 2;
    if (windowWidth <= 0 || centre < windowWidth * 0.55) return 0;
    return centre / windowWidth + (labelled ? 1 : 0);
}

double YTMUMenuPictureScore(double x, double y, double w, double h, double menuWidth, BOOL round, BOOL isTemplate) {
    if (isTemplate || !round) return 0;
    if (w < 28 || w > 120 || fabs(w - h) > 3) return 0; // bigger than a button's icon, smaller than a banner
    if (y < -20 || y > 240 || menuWidth <= 0 || x > menuWidth) return 0; // in the header at the top
    return w + (240 - y) / 240;
}
