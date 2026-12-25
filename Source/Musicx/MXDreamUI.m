#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUThemeColor.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUScreenCheck.h"
#import "MXPlayer.h"
#import "MXPrefs.h"
#import "MXProbe.h"

NSString *const MXThemeDidChangeNotification = @"MXThemeDidChangeNotification";

@interface UIView (MXDreamPrivate)
- (id)_viewControllerForAncestor;
@end

#pragma mark - Helpers

static UIColor *Hex(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0 green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:alpha];
}

static UIColor *White(CGFloat alpha) {
    return [UIColor colorWithRed:1 green:1 blue:1 alpha:alpha];
}

static UIColor *Mix(UIColor *a, UIColor *b, CGFloat t) {
    CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
    if (![a getRed:&r1 green:&g1 blue:&b1 alpha:&a1] || ![b getRed:&r2 green:&g2 blue:&b2 alpha:&a2]) return t < 0.5 ? a : b;
    return [UIColor colorWithRed:r1 + (r2 - r1) * t green:g1 + (g2 - g1) * t blue:b1 + (b2 - b1) * t alpha:a1 + (a2 - a1) * t];
}

static void NoActions(void (^block)(void)) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    block();
    [CATransaction commit];
}

static CAMediaTimingFunction *EaseInOut(void) {
    return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
}

static void Spring(void (^animations)(void)) {
    [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:animations completion:nil];
}

static void Pin(UIView *v, UIView *to) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [to addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:to.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:to.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:to.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:to.trailingAnchor],
    ]];
}

// An endless back-and-forth animation that survives the app going to the background.
static CABasicAnimation *Loop(NSString *keyPath, id from, id to, CFTimeInterval duration) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:keyPath];
    a.fromValue = from;
    a.toValue = to;
    a.duration = duration;
    a.autoreverses = YES;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = EaseInOut();
    a.removedOnCompletion = NO;
    return a;
}

#pragma mark - Palette

@implementation MXDream

// The account colour (from the profile picture), saved between launches, for each account.
static NSString *const kAccountColorKey = @"MXAccountColor"; // r, g, b, colorful, at
static YTMUTheme sTheme;
static BOOL sThemeLoaded;
static UIImage *sAccountPhoto;
// Started over when another account signs in.
static NSTimeInterval sSwitchedAt = -1;        // uptime of the last switch in this run
static BOOL sLinkFailed;                       // the picture's link was tried and gave none
static NSTimeInterval sLastTry;
static BOOL sBarDescribed, sMenuTaken, sMenuNoted;
static int sBarMisses;

static YTMUAccountPlace *Place(void) { return [YTMUAccount shared].place; }

// YouTube Music's own top bar and account menu can be read for this account.
static BOOL ScreenIsTheirs(void) {
    YTMUAccount *a = [YTMUAccount shared];
    BOOL settled = a.confirmed || (a.cannotTell && !a.known);
    NSTimeInterval since = sSwitchedAt < 0 ? -1 : [NSProcessInfo processInfo].systemUptime - sSwitchedAt;
    return YTMUPictureOnScreenIsTheirs(settled, since, !sLinkFailed && [YTMUInnerTube knownAccountPhotoURL].length > 0);
}

static NSDictionary *SavedLook(YTMUAccountPlace *place) {
    NSDictionary *d = [place settingFor:kAccountColorKey];
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    // Until 2026-12-23 a second channel could be given the main one's picture under this name.
    return place.name.length && [d[@"from"] isEqual:@"account menu"] ? nil : d;
}

// Where the colour comes from, as chosen in Your Musicx: the same for every account on this phone.
static NSString *Look(void) { return MXPrefString(MXLookKey) ?: @"picture"; }
static BOOL LookIsSong(void) { return [Look() isEqualToString:@"song"]; }

// The cover of the song playing, when the colour is its.
static NSString *sCoverOf;     // the song it was looked up for
static YTMURGB sCoverColor;
static BOOL sCoverKnown, sCoverColorful;
static NSInteger sBackgrounds; // Musicx pages there are: without one, no cover is fetched

static YTMUTheme CurrentTheme(void) {
    if (!sThemeLoaded) {
        sThemeLoaded = YES;
        if (LookIsSong() && sCoverKnown) return sTheme = YTMUThemeFrom(sCoverColor, sCoverColorful);
        for (NSDictionary *p in YTMUPickedColours())
            if ([p[@"name"] isEqualToString:Look()]) return sTheme = YTMUThemeFrom(YTMUColourFromHex([p[@"hex"] unsignedIntValue]), YES);
        NSDictionary *d = SavedLook(Place());
        YTMURGB c = {[d[@"r"] floatValue], [d[@"g"] floatValue], [d[@"b"] floatValue]};
        sTheme = YTMUThemeFrom(c, d && [d[@"colorful"] boolValue]);
    }
    return sTheme;
}

static UIColor *RGB(YTMURGB c) { return [UIColor colorWithRed:c.r green:c.g blue:c.b alpha:1]; }

// The first account's picture is where it always was; the others' are with their own things.
static NSString *AccountPhotoPath(YTMUAccountPlace *place) {
    if (place.name.length || !place.name) return [place pathFor:@"photo.jpg"];
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [caches stringByAppendingPathComponent:@"MusicxAccountPhoto.jpg"];
}

// The picture's main colour, from a 24 x 24 copy of it.
static BOOL PictureColor(UIImage *image, YTMURGB *out) {
    const int side = 24;
    uint8_t *px = calloc(side * side * 4, 1);
    if (!px) return NO;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, side, side, 8, side * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    BOOL colorful = NO;
    if (ctx && image.CGImage) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
        colorful = YTMUDominantColor(px, side * side, out);
    }
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    free(px);
    return colorful;
}

+ (UIColor *)night { return Hex(0x030303, 1); } // YouTube Music's black
+ (UIColor *)dusk { return RGB(CurrentTheme().middle); }
+ (UIColor *)washTop { return RGB(CurrentTheme().top); }
+ (UIColor *)accent { return RGB(CurrentTheme().accent); }
+ (UIColor *)control { return RGB(CurrentTheme().control); }
+ (UIColor *)pink { return self.accent; }
+ (UIColor *)lavender { return self.accent; }
+ (UIColor *)sky { return self.accent; }
+ (UIColor *)peach { return self.accent; }
+ (UIColor *)text { return White(1); }
+ (UIColor *)secondaryText { return White(0.7); }
+ (UIColor *)tertiaryText { return White(0.5); }

+ (NSArray *)accentCGColors {
    return @[(id)self.accent.CGColor, (id)self.accent.CGColor];
}

+ (NSArray *)pastelCGColors {
    return @[(id)White(1).CGColor, (id)White(1).CGColor];
}

+ (UIImage *)accountPhoto {
    BOOL first = !Place().name.length; // another account's picture only counts with how it was found
    NSString *path = sAccountPhoto || (!first && !SavedLook(Place())) ? nil : AccountPhotoPath(Place());
    if (path) sAccountPhoto = [UIImage imageWithContentsOfFile:path];
    return sAccountPhoto;
}

// The picture a layer shows: a UIImageView's image, or a picture in the layer itself. YouTube
// Music draws many pictures as bare layers with no view of their own, so layers are what's read.
static UIImage *LayerImage(CALayer *layer, BOOL *isTemplate) {
    *isTemplate = NO;
    id owner = layer.delegate;
    if ([owner isKindOfClass:[UIImageView class]] && ((UIImageView *)owner).image) {
        UIImage *image = ((UIImageView *)owner).image;
        *isTemplate = image.renderingMode == UIImageRenderingModeAlwaysTemplate || image.isSymbolImage;
        return image;
    }
    id contents = layer.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID())
        return [UIImage imageWithCGImage:(__bridge CGImageRef)contents];
    return nil;
}

// An 8 x 8 copy of a picture, premultiplied RGBA.
static BOOL SmallCopy(UIImage *image, uint8_t px[8 * 8 * 4]) {
    if (!image.CGImage) return NO;
    memset(px, 0, 8 * 8 * 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 8, 8, 8, 32, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 8, 8), image.CGImage);
    CGContextRelease(ctx);
    return YES;
}

// Clear corners and a solid middle: a picture cut round.
static BOOL HasClearCorners(UIImage *image) {
    uint8_t px[8 * 8 * 4];
    if (!SmallCopy(image, px)) return NO;
    return px[3] < 40 && px[(4 * 8 + 4) * 4 + 3] > 200;
}

// One colour on a clear background: an icon (cast, search), not a picture.
static BOOL IsOneColour(UIImage *image) {
    uint8_t px[8 * 8 * 4];
    if (!SmallCopy(image, px)) return NO;
    int seen = 0;
    double lo[3] = {1, 1, 1}, hi[3] = {0, 0, 0};
    for (int i = 0; i < 64; i++) {
        double a = px[i * 4 + 3] / 255.0;
        if (a < 0.5) continue;
        seen++;
        for (int c = 0; c < 3; c++) {
            double v = px[i * 4 + c] / 255.0 / a;
            lo[c] = MIN(lo[c], v);
            hi[c] = MAX(hi[c], v);
        }
    }
    if (seen < 4) return YES;
    return hi[0] - lo[0] < 0.08 && hi[1] - lo[1] < 0.08 && hi[2] - lo[2] < 0.08;
}

static BOOL LooksRound(CALayer *layer, CGFloat width, UIImage *image) {
    int depth = 0;
    for (CALayer *l = layer; l && depth < 6; l = l.superlayer, depth++) {
        if (l.bounds.size.width > width * 1.6) break;
        if (l.masksToBounds && l.cornerRadius >= width * 0.35) return YES;
        if (l.mask) return YES;
    }
    return HasClearCorners(image);
}

static BOOL LabelledAccount(CALayer *layer) {
    int depth = 0;
    for (CALayer *l = layer; l && depth < 10; l = l.superlayer, depth++) {
        if (![l.delegate isKindOfClass:[UIView class]]) continue;
        UIView *u = (UIView *)l.delegate;
        NSString *text = [NSString stringWithFormat:@"%@ %@", u.accessibilityLabel ?: @"", u.accessibilityIdentifier ?: @""].lowercaseString;
        if ([text containsString:@"account"] || [text containsString:@"avatar"] || [text containsString:@"profile"]) return YES;
    }
    return NO;
}

typedef NS_ENUM(NSInteger, MXPictureFrom) { MXPictureFromTopBar, MXPictureFromMenu };

// The best-scoring picture under a layer, for the top bar or the account menu. Points are in root's.
static void FindPicture(CALayer *layer, CALayer *root, CGFloat rootWidth, MXPictureFrom from, int depth,
                        NSInteger *budget, NSInteger *seen, UIImage **best, double *bestScore) {
    if (!layer || layer.hidden || layer.opacity < 0.01 || depth > 80 || --*budget < 0) return;
    CGSize size = layer.bounds.size;
    BOOL menu = from == MXPictureFromMenu;
    if (size.width >= (menu ? 28 : 18) && size.width <= (menu ? 120 : 56)) {
        BOOL isTemplate;
        UIImage *image = LayerImage(layer, &isTemplate);
        if (image) {
            (*seen)++;
            isTemplate = isTemplate || IsOneColour(image);
            CGRect r = [layer convertRect:layer.bounds toLayer:root];
            BOOL round = LooksRound(layer, size.width, image);
            double score = menu
                ? YTMUMenuPictureScore(r.origin.x, r.origin.y, r.size.width, r.size.height, rootWidth, round, isTemplate)
                : YTMUAccountPictureScore(r.origin.x, r.origin.y, r.size.width, r.size.height, rootWidth,
                                          round, isTemplate, LabelledAccount(layer));
            if (score > *bestScore) { *bestScore = score; *best = image; }
        }
    }
    for (CALayer *sub in [layer.sublayers copy]) FindPicture(sub, root, rootWidth, from, depth + 1, budget, seen, best, bestScore);
}

static UIImage *FindPictureIn(UIView *view, MXPictureFrom from, NSInteger *seen) {
    UIImage *best = nil;
    double score = 0;
    NSInteger budget = 8000;
    *seen = 0;
    if (view) FindPicture(view.layer, view.layer, view.bounds.size.width, from, 0, &budget, seen, &best, &score);
    return best;
}

// YouTube Music's own account picture, from its top bar (main thread), or nil. Only the
// app's own screen is looked at, not anything presented over it, such as Musicx's.
static UIImage *AccountPictureOnScreen(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (!w.isKeyWindow || !w.rootViewController.isViewLoaded) continue;
        NSInteger seen;
        UIImage *found = FindPictureIn(w.rootViewController.view, MXPictureFromTopBar, &seen);
        if (found) return found;
    }
    return nil;
}

static void UseAccountPicture(UIImage *image, YTMURGB c, BOOL colorful, NSTimeInterval now, NSString *from, YTMUAccountPlace *place) {
    NSString *path = AccountPhotoPath(place);
    if (!path) return; // signed out
    NSData *png = UIImagePNGRepresentation(image);
    if (png) [png writeToFile:path atomically:YES];
    MXProbeNote([NSString stringWithFormat:@"Account picture found (%@): %@ (%.2f %.2f %.2f)", from,
                 colorful ? @"colour" : @"mostly grey", c.r, c.g, c.b]);
    [place setSetting:@{@"r": @(c.r), @"g": @(c.g), @"b": @(c.b), @"colorful": @(colorful), @"at": @(now), @"from": from ?: @""}
                  for:kAccountColorKey];
    if (place != Place()) return; // another account is signed in by now: kept for when it's back
    sThemeLoaded = NO;
    sAccountPhoto = image;
    [[NSNotificationCenter defaultCenter] postNotificationName:MXThemeDidChangeNotification object:nil];
}

+ (NSString *)look { return Look(); }

+ (void)setLook:(NSString *)look {
    MXSetPrefString(MXLookKey, [look isEqualToString:@"picture"] ? nil : look);
    sThemeLoaded = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:MXThemeDidChangeNotification object:nil];
    [self followSong];
}

// The colour stays as it is until the new song's is there; one that can't be had is tried again with the next song.
+ (void)followSong {
    NSString *song = [MXPlayer playingId];
    if (!LookIsSong() || sBackgrounds <= 0 || !song.length || [song isEqualToString:sCoverOf]) return;
    sCoverOf = song;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/mqdefault.jpg", song]];
    if (!url) return;
    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        YTMURGB c = {0, 0, 0};
        BOOL colorful = image && PictureColor(image, &c);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![sCoverOf isEqualToString:song]) return; // on to another one
            if (!image) { sCoverOf = nil; return; }
            sCoverColor = c;
            sCoverColorful = colorful;
            sCoverKnown = YES;
            if (!LookIsSong()) return;
            sThemeLoaded = NO;
            [[NSNotificationCenter defaultCenter] postNotificationName:MXThemeDidChangeNotification object:nil];
        });
    }] resume];
}

+ (void)accountChanged {
    sSwitchedAt = [NSProcessInfo processInfo].systemUptime;
    sThemeLoaded = NO;
    sAccountPhoto = nil;
    sLinkFailed = sBarDescribed = sMenuTaken = sMenuNoted = NO;
    sBarMisses = 0;
    sLastTry = 0;
    [[NSNotificationCenter defaultCenter] postNotificationName:MXThemeDidChangeNotification object:nil];
    // Its link comes with the answer that told who it is.
    for (NSNumber *delay in @[@0, @6])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (![self accountPhoto]) [self refreshAccountColor];
        });
}

+ (void)refreshAccountColor {
    if (![NSThread isMainThread]) { dispatch_async(dispatch_get_main_queue(), ^{ [self refreshAccountColor]; }); return; }
    static BOOL busy;
    YTMUAccountPlace *place = Place();
    if (!place.name) return; // signed out
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSDictionary *saved = SavedLook(place);
    // A colour is kept half a day; a grey picture (perhaps a placeholder) only an hour.
    NSTimeInterval keep = [saved[@"colorful"] boolValue] ? 12 * 3600 : 3600;
    if (busy || now - sLastTry < 60 || (saved && now - [saved[@"at"] doubleValue] < keep)) return;

    // First the picture YouTube Music shows in its top bar: no network needed.
    UIImage *seen = ScreenIsTheirs() ? AccountPictureOnScreen() : nil;
    YTMURGB seenColor = {0, 0, 0};
    BOOL seenColorful = seen && PictureColor(seen, &seenColor);
    if (seenColorful) { sLastTry = now; UseAccountPicture(seen, seenColor, YES, now, @"top bar", place); return; }
    if (![YTMUInnerTube hasAuthorization]) {
        if (seen) { sLastTry = now; UseAccountPicture(seen, seenColor, NO, now, @"top bar", place); }
        return; // tried again when a screen opens: no waiting
    }
    busy = YES;
    sLastTry = now;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *why = nil;
        // Asked as this account from start to end, or not used.
        NSString *pass = [YTMUInnerTube accountPass];
        BOOL theirs = pass && Place() == place;
        NSString *link = theirs ? [YTMUInnerTube knownAccountPhotoURL] ?: [YTMUInnerTube fetchAccountPhotoURL:&why] : nil;
        if (theirs && link && ![pass isEqualToString:[YTMUInnerTube accountPass]]) { theirs = NO; link = nil; }
        NSURL *url = link ? [NSURL URLWithString:link] : nil;
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        YTMURGB c = {0, 0, 0};
        BOOL colorful = image && PictureColor(image, &c);
        dispatch_async(dispatch_get_main_queue(), ^{
            busy = NO;
            if (Place() == place && !image && theirs && !sLinkFailed) {
                sLinkFailed = YES; // the top bar, then
                sLastTry = 0;
            }
            if (image) UseAccountPicture(image, c, colorful, now, @"online", place);
            else if (seen) UseAccountPicture(seen, seenColor, NO, now, @"top bar", place);
            else MXProbeNote([NSString stringWithFormat:@"Account picture not found: not in the top bar; online %@",
                              link ? @"a link but no picture" : why ?: theirs ? @"nothing" : @"not asked: which account it is isn't known yet"]);
        });
    });
}

+ (BOOL)wantsAccountPicture {
    if (!Place().name) return NO; // signed out
    NSDictionary *saved = SavedLook(Place());
    return ![self accountPhoto] || [[NSDate date] timeIntervalSince1970] - [saved[@"at"] doubleValue] > 12 * 3600;
}

// The largest picture under a layer that isn't an icon (tinted, or one colour).
static void FindAnyPicture(CALayer *layer, int depth, UIImage **best, CGFloat *bestArea) {
    if (!layer || layer.hidden || layer.opacity < 0.01 || depth > 12) return;
    CGSize size = layer.bounds.size;
    BOOL isTemplate;
    UIImage *image = size.width >= 16 && size.height >= 16 ? LayerImage(layer, &isTemplate) : nil;
    if (image && !isTemplate && !IsOneColour(image) && size.width * size.height > *bestArea) {
        *bestArea = size.width * size.height;
        *best = image;
    }
    for (CALayer *sub in [layer.sublayers copy]) FindAnyPicture(sub, depth + 1, best, bestArea);
}

// What a layer and those inside it are, for the test log: kinds and sizes only, no text.
static void Describe(CALayer *layer, int depth, NSMutableArray<NSString *> *out) {
    if (!layer || depth > 4 || out.count >= 14) return;
    id owner = layer.delegate;
    NSString *kind = [owner isKindOfClass:[UIView class]] ? NSStringFromClass([owner class]) : NSStringFromClass([layer class]);
    BOOL isTemplate = NO;
    UIImage *image = LayerImage(layer, &isTemplate);
    NSString *shows = !image ? (layer.contents ? @"drawn" : @"") : isTemplate ? @" icon" : IsOneColour(image) ? @" one colour" : @" picture";
    NSString *round = layer.cornerRadius > 0 ? [NSString stringWithFormat:@" r%.0f%@", layer.cornerRadius, layer.masksToBounds ? @" clipped" : @""] : @"";
    [out addObject:[NSString stringWithFormat:@"%@%@ %.0fx%.0f%@%@%@", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0],
                    kind, layer.bounds.size.width, layer.bounds.size.height, shows, round, layer.hidden ? @" hidden" : @""]];
    for (CALayer *sub in [layer.sublayers copy]) Describe(sub, depth + 1, out);
}

// YouTube Music's top bar ends with your picture: the rightmost button. Read from it the
// picture it shows, or else what it draws; when neither works, how it's drawn goes to the test log.
+ (void)noteTopBarButton:(UIView *)button {
    if (![self wantsAccountPicture] || !ScreenIsTheirs()) return;
    NSString *from = @"top bar button";
    UIImage *found = nil;
    CGFloat area = 0;
    if (button) FindAnyPicture(button.layer, 0, &found, &area);
    YTMURGB c = {0, 0, 0};
    BOOL colorful = found && PictureColor(found, &c);
    if (!found && button.window && button.bounds.size.width >= 20 && button.bounds.size.width <= 56) {
        // Drawn some other way: what's on screen, if it's a coloured picture (an icon isn't).
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.opaque = NO;
        UIImage *shot = [[[UIGraphicsImageRenderer alloc] initWithSize:button.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [button drawViewHierarchyInRect:button.bounds afterScreenUpdates:NO];
        }];
        if (!IsOneColour(shot) && PictureColor(shot, &c)) { found = shot; colorful = YES; from = @"top bar button, as shown"; }
    }
    if (found) { UseAccountPicture(found, c, colorful, [[NSDate date] timeIntervalSince1970], from, Place()); return; }
    // The bar is read twice: told only when the later read misses too.
    if (sBarDescribed || ++sBarMisses < 2) return;
    sBarDescribed = YES;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (button) Describe(button.layer, 0, lines);
    MXProbeNote([NSString stringWithFormat:@"Account picture not in the top bar's last button. It is:\n%@",
                 lines.count ? [lines componentsJoinedByString:@"\n"] : @"(no button found)"]);
}

// YouTube Music's account menu (tap your picture) shows the picture big at its top: the
// surest place to find it. Read a moment after the menu opens, once it has loaded.
+ (void)noteAccountMenu:(UIView *)menu {
    __weak UIView *weakMenu = menu;
    for (NSNumber *delay in @[@0.8, @2.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *m = weakMenu;
            if (m.window) [self readAccountMenu:m last:delay.doubleValue > 1];
        });
    }
}

+ (void)readAccountMenu:(UIView *)menu last:(BOOL)last {
    if (sMenuTaken || !Place().name || !ScreenIsTheirs()) return; // once a launch for each account
    NSInteger seen = 0, seenToo = 0;
    UIImage *found = FindPictureIn(menu, MXPictureFromMenu, &seen);
    UIViewController *owner = [menu respondsToSelector:@selector(_viewControllerForAncestor)] ? [menu _viewControllerForAncestor] : nil;
    if (!found && [owner isKindOfClass:[UIViewController class]] && owner.isViewLoaded && owner.view != menu)
        found = FindPictureIn(owner.view, MXPictureFromMenu, &seenToo);
    if (!found) {
        if (last && !sMenuNoted) {
            sMenuNoted = YES;
            MXProbeNote([NSString stringWithFormat:@"Account picture not found in the account menu (%ld pictures looked at)", (long)(seen + seenToo)]);
        }
        return;
    }
    sMenuTaken = YES;
    YTMURGB c = {0, 0, 0};
    BOOL colorful = PictureColor(found, &c);
    UseAccountPicture(found, c, colorful, [[NSDate date] timeIntervalSince1970], @"account menu on screen", Place());
}

+ (NSArray<UIColor *> *)moodColorsForEnergy:(double)energy valence:(double)valence {
    NSArray<UIColor *> *dream = @[self.pink, self.lavender, self.sky, self.peach];
    NSArray<UIColor *> *cool = @[Hex(0x6C8CFF, 1), Hex(0x8B5CF6, 1), Hex(0x38BDF8, 1), Hex(0x5EEAD4, 1)];
    NSArray<UIColor *> *warm = @[Hex(0xFF7EB6, 1), Hex(0xFFB86B, 1), Hex(0xF472B6, 1), Hex(0xFDE68A, 1)];
    double e = energy < 0 ? 0.5 : MIN(1, energy);
    CGFloat alpha = 0.30 + 0.28 * e; // livelier music, brighter glow
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < 4; i++) {
        UIColor *c = dream[i];
        if (valence >= 0) {
            double v = MIN(1, valence);
            c = v < 0.5 ? Mix(cool[i], dream[i], v * 2) : Mix(dream[i], warm[i], (v - 0.5) * 2);
        }
        [out addObject:[c colorWithAlphaComponent:i == 3 ? alpha * 0.75 : alpha]];
    }
    return out;
}

+ (UIFont *)fixedRounded:(CGFloat)size weight:(UIFontWeight)weight {
    return [UIFont systemFontOfSize:size weight:weight]; // YouTube Music's plain type
}

+ (UIFont *)rounded:(CGFloat)size weight:(UIFontWeight)weight {
    return [[UIFontMetrics defaultMetrics] scaledFontForFont:[self fixedRounded:size weight:weight] maximumPointSize:size * 1.3];
}

+ (UIImage *)sparklesWithPointSize:(CGFloat)pointSize canvas:(CGSize)canvas {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
    UIImage *symbol = [[UIImage systemImageNamed:@"sparkles" withConfiguration:config]
                       imageWithTintColor:[UIColor blackColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!symbol) return nil;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGSize s = symbol.size;
        [symbol drawInRect:CGRectMake((canvas.width - s.width) / 2, (canvas.height - s.height) / 2, s.width, s.height)];
        // Then the gradient over the whole canvas, kept only where the symbol is,
        // so nothing around the shape is filled in.
        CGContextSetBlendMode(ctx.CGContext, kCGBlendModeSourceIn);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)[MXDream accentCGColors], NULL);
        CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(canvas.width, canvas.height),
                                    kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

+ (BOOL)reduceMotion { return UIAccessibilityIsReduceMotionEnabled(); }

+ (void)tap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft] impactOccurred];
}

+ (void)select {
    [[UISelectionFeedbackGenerator new] selectionChanged];
}

+ (void)success {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

+ (void)warning {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning];
}

@end

#pragma mark - Background

// YouTube Music's black, with the account colour filling the top and fading out
// further down, like its profile and playlist pages.
@implementation MXDreamBackgroundView {
    CAGradientLayer *_wash;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = MXDream.night;
        _wash = [CAGradientLayer layer];
        _wash.locations = @[@0, @0.42, @1];
        _wash.colors = [self washColors];
        [self.layer addSublayer:_wash];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged)
                                                     name:MXThemeDidChangeNotification object:nil];
        sBackgrounds++;
        [MXDream refreshAccountColor];
        [MXDream followSong];
    }
    return self;
}

- (void)dealloc {
    sBackgrounds--;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSArray *)washColors {
    return @[(id)MXDream.washTop.CGColor, (id)MXDream.dusk.CGColor, (id)MXDream.night.CGColor];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    NoActions(^{ self->_wash.frame = CGRectMake(0, 0, size.width, size.height * 0.75); });
}

- (void)themeChanged {
    NSArray *to = [self washColors];
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"colors"];
    a.fromValue = _wash.presentationLayer.colors ?: _wash.colors;
    a.toValue = to;
    a.duration = 0.8;
    a.timingFunction = EaseInOut();
    [_wash addAnimation:a forKey:@"theme"];
    NoActions(^{ self->_wash.colors = to; });
}

// The colour is the account's now, not the music's.
- (void)setMoodEnergy:(double)energy valence:(double)valence animated:(BOOL)animated {}

@end

#pragma mark - Glass

@implementation MXGlassView

- (instancetype)initWithCornerRadius:(CGFloat)radius {
    if ((self = [super initWithFrame:CGRectZero])) {
        UIView *tint = [UIView new]; // YouTube Music's flat cards: no blur, no border
        tint.userInteractionEnabled = NO;
        tint.backgroundColor = White(0.08);
        Pin(tint, self);
        _contentView = [UIView new];
        Pin(_contentView, self);

        self.layer.cornerRadius = MIN(radius, 12);
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
    }
    return self;
}

@end

#pragma mark - Gradient button

@implementation MXGradientButton {
    CAGradientLayer *_gradient;
    CAGradientLayer *_shine;
    UIImageView *_icon;
    UILabel *_label;
    UIStackView *_stack;
    UIActivityIndicatorView *_spinner;
    CGFloat _height;
    CGFloat _shineWidth;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height {
    if ((self = [super initWithFrame:CGRectZero])) {
        _height = height;

        _gradient = [CAGradientLayer layer];
        _gradient.colors = @[(id)White(1).CGColor, (id)White(1).CGColor]; // YouTube Music's white Play button
        _gradient.startPoint = CGPointMake(0, 0.5);
        _gradient.endPoint = CGPointMake(1, 0.5);
        _gradient.masksToBounds = YES;
        [self.layer addSublayer:_gradient];

        _shine = [CAGradientLayer layer];
        _shine.colors = @[(id)White(0).CGColor, (id)White(0.38).CGColor, (id)White(0).CGColor];
        _shine.startPoint = CGPointMake(0, 0.5);
        _shine.endPoint = CGPointMake(1, 0.5);
        [_gradient addSublayer:_shine];

        _shine.hidden = YES;

        _icon = [UIImageView new];
        _icon.tintColor = MXDream.night;
        _icon.contentMode = UIViewContentModeCenter;
        _label = [UILabel new];
        _label.font = [MXDream fixedRounded:height > 52 ? 18 : 16 weight:UIFontWeightBold];
        _label.textColor = MXDream.night;
        _stack = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, _label]];
        _stack.spacing = 8;
        _stack.alignment = UIStackViewAlignmentCenter;
        _stack.userInteractionEnabled = NO;
        _stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_stack];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.color = MXDream.night;
        _spinner.hidesWhenStopped = YES;
        _spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_spinner];

        NSMutableArray *constraints = [@[
            [_stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:height],
        ] mutableCopy];
        if (title.length) [constraints addObject:[self.widthAnchor constraintGreaterThanOrEqualToAnchor:_stack.widthAnchor constant:44]];
        else [constraints addObject:[self.widthAnchor constraintEqualToConstant:height]];
        [NSLayoutConstraint activateConstraints:constraints];

        self.title = title;
        self.symbol = symbol;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.text = title;
    _label.hidden = title.length == 0;
    self.accessibilityLabel = title;
}

- (void)setSymbol:(NSString *)symbol {
    _symbol = [symbol copy];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:_height > 52 ? 18 : 16 weight:UIImageSymbolWeightBold];
    _icon.image = symbol.length ? [UIImage systemImageNamed:symbol withConfiguration:config] : nil;
    _icon.hidden = _icon.image == nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    NoActions(^{
        self->_gradient.frame = b;
        self->_gradient.cornerRadius = b.size.height / 2;
        self->_shine.frame = CGRectMake(-b.size.width * 0.6, 0, b.size.width * 0.6, b.size.height);
    });
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    Spring(^{ self.transform = highlighted ? CGAffineTransformMakeScale(0.96, 0.96) : CGAffineTransformIdentity; });
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1 : 0.5;
}

- (void)setLoading:(BOOL)loading {
    _loading = loading;
    _stack.alpha = loading ? 0 : 1;
    if (loading) [_spinner startAnimating]; else [_spinner stopAnimating];
    self.userInteractionEnabled = !loading;
}

@end

#pragma mark - Glass button

@implementation MXGlassButton {
    UIView *_fill;
    UIImageView *_icon;
    UILabel *_label;
    CGFloat _height;
    CGFloat _baseFill;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height blurred:(BOOL)blurred {
    if ((self = [super initWithFrame:CGRectZero])) {
        _height = height;
        _baseFill = blurred ? 0.06 : 0.1;
        self.clipsToBounds = YES;
        // Chips have YouTube Music's square-ish corners; buttons and circles stay round.
        self.layer.cornerRadius = title.length && height < 40 ? 8 : height / 2;
        self.layer.cornerCurve = kCACornerCurveContinuous;

        if (blurred) {
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
            blur.userInteractionEnabled = NO;
            Pin(blur, self);
        }
        _fill = [UIView new];
        _fill.userInteractionEnabled = NO;
        _fill.backgroundColor = White(_baseFill);
        Pin(_fill, self);

        _icon = [UIImageView new];
        _icon.tintColor = MXDream.text;
        _icon.contentMode = UIViewContentModeCenter;
        _label = [UILabel new];
        _label.font = [MXDream fixedRounded:height >= 46 ? 16 : 15 weight:UIFontWeightSemibold];
        _label.textColor = MXDream.text;
        _label.text = title;
        _label.hidden = title.length == 0;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, _label]];
        stack.spacing = 7;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.userInteractionEnabled = NO;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:height],
            title.length ? [self.widthAnchor constraintGreaterThanOrEqualToAnchor:stack.widthAnchor constant:height >= 46 ? 40 : 30]
                         : [self.widthAnchor constraintEqualToConstant:height],
        ]];
        self.symbol = symbol;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.accessibilityLabel = title;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height {
    return [self initWithTitle:title symbol:symbol height:height blurred:NO];
}

+ (instancetype)circleWithSymbol:(NSString *)symbol size:(CGFloat)size {
    return [[self alloc] initWithTitle:nil symbol:symbol height:size blurred:YES];
}

- (NSString *)title { return _label.text; }
- (void)setTitle:(NSString *)title {
    if ([title isEqualToString:_label.text]) return;
    _label.text = title;
    self.accessibilityLabel = title;
}

- (void)setSymbol:(NSString *)symbol {
    _symbol = [symbol copy];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:_height >= 46 ? 17 : 15 weight:UIImageSymbolWeightSemibold];
    _icon.image = symbol.length ? [UIImage systemImageNamed:symbol withConfiguration:config] : nil;
    _icon.hidden = _icon.image == nil;
}

- (void)setSelectedLook:(BOOL)selectedLook {
    _selectedLook = selectedLook;
    _fill.backgroundColor = White(selectedLook ? 1 : _baseFill);
    _label.textColor = selectedLook ? MXDream.night : MXDream.text;
    _icon.tintColor = selectedLook ? MXDream.night : MXDream.text;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    Spring(^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity;
        CGFloat fill = self.selectedLook ? (highlighted ? 0.85 : 1) : (highlighted ? 0.2 : self->_baseFill);
        self->_fill.backgroundColor = White(fill);
    });
}

@end

#pragma mark - Gradient label

@implementation MXGradientLabel {
    CAGradientLayer *_gradient;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _gradient = [CAGradientLayer layer];
        _gradient.colors = [MXDream pastelCGColors];
        _gradient.startPoint = CGPointMake(0, 0.5);
        _gradient.endPoint = CGPointMake(1, 0.5);
        [self.layer addSublayer:_gradient];
        _label = [UILabel new];
        _label.textColor = [UIColor whiteColor]; // only its shape matters: it masks the gradient
        _label.adjustsFontSizeToFitWidth = YES;
        _label.minimumScaleFactor = 0.6;
        self.maskView = _label;
        [self setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitHeader;
    }
    return self;
}

- (void)setText:(NSString *)text {
    _label.text = text;
    self.accessibilityLabel = text;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (CGSize)intrinsicContentSize {
    return [_label intrinsicContentSize];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = self.bounds;
    // The gradient spans the text, not the empty space after it.
    CGFloat textWidth = MIN(self.bounds.size.width, [_label intrinsicContentSize].width);
    NoActions(^{ self->_gradient.frame = CGRectMake(0, 0, MAX(1, textWidth), self.bounds.size.height); });
}

@end

#pragma mark - Pill picker

@implementation MXPillPicker {
    NSArray<UILabel *> *_labels;
    UIView *_thumb;
    CAGradientLayer *_thumbGradient;
}

- (instancetype)initWithItems:(NSArray<NSString *> *)items {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = White(0.1);

        _thumb = [UIView new];
        _thumb.userInteractionEnabled = NO;
        _thumbGradient = [CAGradientLayer layer];
        _thumbGradient.colors = @[(id)White(1).CGColor, (id)White(1).CGColor];
        _thumbGradient.startPoint = CGPointMake(0, 0.5);
        _thumbGradient.endPoint = CGPointMake(1, 0.5);
        [_thumb.layer addSublayer:_thumbGradient];
        [self addSubview:_thumb];

        NSMutableArray *labels = [NSMutableArray array];
        UIStackView *stack = [UIStackView new];
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.userInteractionEnabled = NO;
        for (NSString *item in items) {
            UILabel *l = [UILabel new];
            l.text = item;
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [MXDream fixedRounded:15 weight:UIFontWeightSemibold];
            l.adjustsFontSizeToFitWidth = YES;
            l.minimumScaleFactor = 0.6;
            l.isAccessibilityElement = YES;
            [stack addArrangedSubview:l];
            [labels addObject:l];
        }
        _labels = labels;
        Pin(stack, self);
        [self.heightAnchor constraintEqualToConstant:48].active = YES;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
        self.accessibilityElements = labels;
        [self updateLabels];
    }
    return self;
}

- (CGRect)thumbFrame {
    CGFloat inset = 4, n = MAX(1, _labels.count);
    CGFloat w = (self.bounds.size.width - inset * 2) / n;
    return CGRectMake(inset + w * _selectedIndex, inset, w, MAX(0, self.bounds.size.height - inset * 2));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2;
    [self placeThumb];
}

- (void)placeThumb {
    _thumb.frame = [self thumbFrame];
    CGFloat r = _thumb.bounds.size.height / 2;
    NoActions(^{
        self->_thumbGradient.frame = self->_thumb.bounds;
        self->_thumbGradient.cornerRadius = r;
    });
}

- (void)updateLabels {
    for (NSUInteger i = 0; i < _labels.count; i++) {
        BOOL on = (NSInteger)i == _selectedIndex;
        _labels[i].textColor = on ? MXDream.night : White(0.7);
        _labels[i].accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _selectedIndex = MAX(0, MIN(selectedIndex, (NSInteger)_labels.count - 1));
    [self updateLabels];
    [self setNeedsLayout];
}

- (void)tapped:(UITapGestureRecognizer *)g {
    if (!_labels.count || self.bounds.size.width <= 0) return;
    NSInteger i = (NSInteger)([g locationInView:self].x / (self.bounds.size.width / _labels.count));
    i = MAX(0, MIN(i, (NSInteger)_labels.count - 1));
    if (i == _selectedIndex) return;
    _selectedIndex = i;
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.4 options:0
                     animations:^{ [self placeThumb]; } completion:nil];
    [UIView transitionWithView:self duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{ [self updateLabels]; } completion:nil];
    [MXDream select];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end

#pragma mark - Progress bar

@implementation MXProgressBar {
    UIView *_track;
    CAGradientLayer *_fill, *_shine;
    CALayer *_mask;
    UILabel *_percent;
    NSTimer *_timer;
    double _shown, _target;
    CFTimeInterval _lastTick;
    int _lastPercent;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _track = [UIView new];
        _track.backgroundColor = White(0.12);
        _track.clipsToBounds = YES;
        [self addSubview:_track];

        // The gradient spans the whole track; the mask shows the part that's done.
        _fill = [CAGradientLayer layer];
        _fill.colors = [MXDream accentCGColors];
        _fill.startPoint = CGPointMake(0, 0.5);
        _fill.endPoint = CGPointMake(1, 0.5);
        _mask = [CALayer layer];
        _mask.backgroundColor = [UIColor whiteColor].CGColor;
        _fill.mask = _mask;
        [_track.layer addSublayer:_fill];

        // A soft light that keeps sliding along the finished part.
        _shine = [CAGradientLayer layer];
        _shine.colors = @[(id)White(0).CGColor, (id)White(0.55).CGColor, (id)White(0).CGColor];
        _shine.startPoint = CGPointMake(0, 0.5);
        _shine.endPoint = CGPointMake(1, 0.5);
        [_fill addSublayer:_shine];

        _percent = [UILabel new];
        _percent.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
        _percent.textColor = MXDream.secondaryText;
        _percent.textAlignment = NSTextAlignmentRight;
        _percent.hidden = YES;
        [self addSubview:_percent];
        _lastPercent = -1;

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"Progress";
        self.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
        [self show];
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(UIViewNoIntrinsicMetric, _showsPercent ? 18 : 3);
}

- (void)setShowsPercent:(BOOL)showsPercent {
    _showsPercent = showsPercent;
    _percent.hidden = !showsPercent;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat labelWidth = _showsPercent ? 44 : 0;
    CGFloat h = _showsPercent ? 6 : b.size.height;
    _track.frame = CGRectMake(0, (b.size.height - h) / 2, MAX(0, b.size.width - labelWidth), h);
    _track.layer.cornerRadius = h / 2;
    _percent.frame = CGRectMake(b.size.width - labelWidth, 0, labelWidth, b.size.height);
    NoActions(^{
        self->_fill.frame = self->_track.bounds;
        self->_shine.frame = CGRectMake(-60, 0, 60, h);
    });
    [_shine removeAnimationForKey:@"slide"];
    [self startShine];
    [self show];
}

- (void)startShine {
    CGFloat w = _track.bounds.size.width;
    if ([MXDream reduceMotion] || w <= 0 || [_shine animationForKey:@"slide"]) return;
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position.x"];
    slide.fromValue = @(-30);
    slide.toValue = @(w + 30);
    slide.duration = 1.6;
    slide.repeatCount = HUGE_VALF;
    slide.timingFunction = EaseInOut();
    slide.removedOnCompletion = NO;
    [_shine addAnimation:slide forKey:@"slide"];
}

- (void)show {
    CGFloat w = _track.bounds.size.width, h = _track.bounds.size.height;
    NoActions(^{
        self->_mask.frame = CGRectMake(0, 0, w * self->_shown, h);
        self->_mask.cornerRadius = h / 2;
    });
    int percent = (int)floor(_shown * 100 + 0.0001);
    if (percent != _lastPercent) {
        _lastPercent = percent;
        _percent.text = [NSString stringWithFormat:@"%d%%", percent];
        self.accessibilityValue = _percent.text;
    }
}

- (void)setProgress:(double)progress {
    double p = MAX(0, MIN(1, progress));
    _target = _steady ? p : MAX(_target, p);
    [self run];
}

- (void)reset {
    _shown = _target = 0;
    [self show];
    [self run];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) { [self startShine]; [self run]; }
    else [self stop];
}

- (void)run {
    if (_timer || !self.window) return;
    _lastTick = 0;
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *t) {
        MXProgressBar *bar = weakSelf;
        if (bar) [bar tick]; else [t invalidate];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stop {
    [_timer invalidate];
    _timer = nil;
}

- (BOOL)onScreen {
    if (!self.window) return NO;
    for (UIView *v = self; v; v = v.superview) if (v.hidden || v.alpha < 0.01) return NO;
    return YES;
}

- (void)tick {
    if (![self onScreen]) { [self stop]; return; }
    CFTimeInterval now = CACurrentMediaTime();
    double dt = _lastTick > 0 ? MIN(0.1, now - _lastTick) : 1.0 / 30;
    _lastTick = now;
    double shown = _shown;
    if (shown < _target || (_steady && shown > _target)) {
        // A step finished (or the count changed): catch up within about half a second.
        shown += (_target - shown) * MIN(1, dt * 6);
        if (fabs(_target - shown) < 0.002) shown = _target;
    } else if (!_steady) {
        // Waiting for the next step: creep on toward a little past it, slower and slower.
        double ceiling = MIN(0.97, _target + 0.07);
        if (ceiling > shown) shown += (ceiling - shown) * dt * 0.08;
    }
    if (fabs(shown - _shown) < 0.00005) return;
    _shown = shown;
    [self show];
}

- (void)dealloc {
    [_timer invalidate];
}

@end

#pragma mark - Orb

@implementation MXOrbView {
    CAGradientLayer *_halo, *_core, *_shade, *_gloss;
    CALayer *_ball;
    BOOL _wantsAnimation;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;

        _halo = [CAGradientLayer layer];
        _halo.type = kCAGradientLayerRadial;
        _halo.startPoint = CGPointMake(0.5, 0.5);
        _halo.endPoint = CGPointMake(1, 1);
        _halo.colors = @[(id)[MXDream.lavender colorWithAlphaComponent:0.6].CGColor,
                         (id)[MXDream.pink colorWithAlphaComponent:0.22].CGColor,
                         (id)[MXDream.pink colorWithAlphaComponent:0].CGColor];
        _halo.locations = @[@0.3, @0.62, @1];
        [self.layer addSublayer:_halo];

        _ball = [CALayer layer];
        _ball.masksToBounds = YES;
        [self.layer addSublayer:_ball];

        // Colours swirl inside the ball...
        _core = [CAGradientLayer layer];
        _core.type = kCAGradientLayerConic;
        _core.startPoint = CGPointMake(0.5, 0.5);
        _core.endPoint = CGPointMake(0.5, 0);
        _core.colors = @[(id)MXDream.pink.CGColor, (id)MXDream.lavender.CGColor, (id)MXDream.sky.CGColor,
                         (id)MXDream.peach.CGColor, (id)MXDream.pink.CGColor];
        [_ball addSublayer:_core];

        // ...with a darker rim and a soft highlight, so it reads as a sphere.
        _shade = [CAGradientLayer layer];
        _shade.type = kCAGradientLayerRadial;
        _shade.startPoint = CGPointMake(0.5, 0.5);
        _shade.endPoint = CGPointMake(1, 1);
        _shade.colors = @[(id)[MXDream.night colorWithAlphaComponent:0].CGColor, (id)[MXDream.night colorWithAlphaComponent:0].CGColor,
                          (id)[MXDream.night colorWithAlphaComponent:0.45].CGColor];
        _shade.locations = @[@0, @0.55, @1];
        [_ball addSublayer:_shade];

        _gloss = [CAGradientLayer layer];
        _gloss.type = kCAGradientLayerRadial;
        _gloss.startPoint = CGPointMake(0.34, 0.28);
        _gloss.endPoint = CGPointMake(0.95, 0.9);
        _gloss.colors = @[(id)White(0.7).CGColor, (id)White(0.15).CGColor, (id)White(0).CGColor];
        _gloss.locations = @[@0, @0.35, @1];
        [_ball addSublayer:_gloss];
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(200, 200); }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat d = MIN(b.size.width, b.size.height), ball = d * 0.6;
    CGPoint center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    NoActions(^{
        self->_halo.bounds = CGRectMake(0, 0, d, d);
        self->_halo.position = center;
        self->_ball.bounds = CGRectMake(0, 0, ball, ball);
        self->_ball.position = center;
        self->_ball.cornerRadius = ball / 2;
        // Bigger than the ball so the spinning square always covers it.
        self->_core.bounds = CGRectMake(0, 0, ball * 1.5, ball * 1.5);
        self->_core.position = CGPointMake(ball / 2, ball / 2);
        self->_shade.frame = self->_ball.bounds;
        self->_gloss.frame = self->_ball.bounds;
    });
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && _wantsAnimation) [self startAnimating];
}

- (void)startAnimating {
    _wantsAnimation = YES;
    if ([MXDream reduceMotion]) return;
    [self stopAnimatingLayers];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0;
    spin.toValue = @(2 * M_PI);
    spin.duration = 5.5;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [_core addAnimation:spin forKey:@"spin"];
    [_halo addAnimation:Loop(@"transform.scale", @0.82, @1.08, 2.0) forKey:@"pulse"];
    [_halo addAnimation:Loop(@"opacity", @0.65, @1, 2.0) forKey:@"glow"];
    [_ball addAnimation:Loop(@"transform.scale", @0.96, @1.04, 2.0) forKey:@"breathe"];
}

- (void)stopAnimatingLayers {
    [_core removeAllAnimations];
    [_halo removeAllAnimations];
    [_ball removeAllAnimations];
}

- (void)stopAnimating {
    _wantsAnimation = NO;
    [self stopAnimatingLayers];
}

@end

#pragma mark - Toast

@implementation MXToast

+ (void)show:(NSString *)text in:(UIView *)view {
    if (!text.length || !view) return;
    static const NSInteger kToastTag = 0x4D58544F;
    [[view viewWithTag:kToastTag] removeFromSuperview];

    MXGlassView *toast = [[MXGlassView alloc] initWithCornerRadius:22];
    toast.tag = kToastTag;
    toast.userInteractionEnabled = NO;
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [MXDream rounded:15 weight:UIFontWeightSemibold];
    label.textColor = MXDream.text;
    label.numberOfLines = 4;
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [toast.contentView addSubview:label];
    // Long enough to read: about a second per 20 characters, 2.6 to 6 seconds.
    double seconds = MAX(2.6, MIN(6.0, text.length / 20.0));
    [view addSubview:toast];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:toast.contentView.topAnchor constant:12],
        [label.bottomAnchor constraintEqualToAnchor:toast.contentView.bottomAnchor constant:-12],
        [label.leadingAnchor constraintEqualToAnchor:toast.contentView.leadingAnchor constant:18],
        [label.trailingAnchor constraintEqualToAnchor:toast.contentView.trailingAnchor constant:-18],
        [toast.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [toast.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:6],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor constant:-48],
    ]];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);

    toast.alpha = 0;
    toast.transform = CGAffineTransformMakeTranslation(0, -24);
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.3 options:0 animations:^{
        toast.alpha = 1;
        toast.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!toast.superview) return;
            [UIView animateWithDuration:0.35 animations:^{
                toast.alpha = 0;
                toast.transform = CGAffineTransformMakeTranslation(0, -16);
            } completion:^(BOOL done) { [toast removeFromSuperview]; }];
        });
    }];
}

@end
