#import "../AIPlaylist/YTMUMadeLists.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"
#import "MXPage.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

// Song covers from YouTube, artist pictures from Deezer (found by name, like the songs' details),
// both kept on the phone so a page fills at once the next time.

static NSURLSession *Pictures(void) {
    static NSURLSession *session; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration defaultSessionConfiguration];
        c.URLCache = [[NSURLCache alloc] initWithMemoryCapacity:2 << 20 diskCapacity:60 << 20 diskPath:@"MusicxPictures"];
        c.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        c.timeoutIntervalForRequest = 20;
        session = [NSURLSession sessionWithConfiguration:c];
    });
    return session;
}

static NSCache<NSString *, UIImage *> *Shown(void) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 300; });
    return cache;
}

// The middle square, at the size it's shown in: YouTube's pictures are wide, with the cover in the middle.
static UIImage *Square(UIImage *image, CGFloat side, CGFloat scale) {
    CGSize s = image.size;
    CGFloat least = MIN(s.width, s.height);
    if (least <= 0) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = scale;
    format.opaque = YES;
    CGFloat k = side / least;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [image drawInRect:CGRectMake((side - s.width * k) / 2, (side - s.height * k) / 2, s.width * k, s.height * k)];
    }];
}

#pragma mark - Which picture an artist has

static NSString *LinksPath(void) {
    return [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"MusicxArtists.json"];
}

// Name -> @{l: the link, "" for none; t: when that was}. Main thread.
static NSMutableDictionary<NSString *, NSDictionary *> *Links(void) {
    static NSMutableDictionary *links;
    if (!links) {
        NSData *data = [NSData dataWithContentsOfFile:LinksPath()];
        id kept = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        links = [kept isKindOfClass:[NSDictionary class]] ? [kept mutableCopy] : [NSMutableDictionary dictionary];
    }
    return links;
}

static void KeepLinks(void) {
    static BOOL waiting;
    if (waiting) return;
    waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        waiting = NO;
        NSDictionary *links = [Links() copy];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [[NSJSONSerialization dataWithJSONObject:links options:0 error:nil] writeToFile:LinksPath() atomically:YES];
        });
    });
}

// found(nil): they have none, or it can't be known now. Main thread.
static void FindArtist(NSString *name, void (^found)(NSString *link)) {
    NSString *key = [YTMUVibeInterpreter normalizedName:name ?: @""];
    if (!key.length) { found(nil); return; }
    NSDictionary *kept = Links()[key];
    double now = [[NSDate date] timeIntervalSince1970];
    if ([kept isKindOfClass:[NSDictionary class]] && [kept[@"l"] isKindOfClass:[NSString class]] && [kept[@"t"] isKindOfClass:[NSNumber class]]) {
        BOOL some = [kept[@"l"] length] > 0;
        if (now - [kept[@"t"] doubleValue] < (some ? 90 : 14) * 86400) { found(some ? kept[@"l"] : nil); return; }
    }
    NSString *q = [name stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]];
    NSURL *url = q ? [NSURL URLWithString:[@"https://api.deezer.com/search/artist?limit=10&q=" stringByAppendingString:q]] : nil;
    if (!url) { found(nil); return; }
    [[Pictures() dataTaskWithRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20]
                   completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id reply = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        BOOL answered = [reply isKindOfClass:[NSDictionary class]] && [reply[@"data"] isKindOfClass:[NSArray class]];
        NSString *link = answered ? YTMUArtistPicture(reply, name) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (answered) { Links()[key] = @{@"l": link ?: @"", @"t": @(now)}; KeepLinks(); }
            found(link);
        });
    }] resume];
}

#pragma mark - The view

@implementation MXPicture {
    CGFloat _side;
    BOOL _round;
    UILabel *_letter;
    NSString *_wanted; // what it's to show now
    NSURLSessionDataTask *_task;
}

- (instancetype)initWithSide:(CGFloat)side round:(BOOL)round {
    if ((self = [super initWithFrame:CGRectMake(0, 0, side, side)])) {
        _side = side;
        _round = round;
        self.contentMode = UIViewContentModeScaleAspectFill;
        self.clipsToBounds = YES;
        self.layer.cornerRadius = round ? side / 2 : 6;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        self.tintColor = MXDream.tertiaryText;
        self.isAccessibilityElement = NO;
        _letter = [UILabel new];
        _letter.font = [MXDream fixedRounded:side * 0.4 weight:UIFontWeightBold];
        _letter.textColor = [UIColor colorWithWhite:1 alpha:0.75];
        _letter.textAlignment = NSTextAlignmentCenter;
        _letter.frame = self.bounds;
        _letter.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_letter];
        [self setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        NSLayoutConstraint *wide = [self.widthAnchor constraintEqualToConstant:side], *high = [self.heightAnchor constraintEqualToConstant:side];
        wide.priority = high.priority = 999;
        [NSLayoutConstraint activateConstraints:@[wide, high]];
    }
    return self;
}

- (void)start:(NSString *)wanted {
    [_task cancel];
    _task = nil;
    _wanted = [wanted copy];
    self.image = nil;
    _letter.text = nil;
}

// The picture at link, for as long as `wanted` is still what's shown. failed: it couldn't be had.
- (void)load:(NSString *)link for:(NSString *)wanted failed:(void (^)(void))failed {
    CGFloat side = _side, scale = [UIScreen mainScreen].scale;
    NSString *key = [NSString stringWithFormat:@"%.0f %@", side, link];
    UIImage *ready = [Shown() objectForKey:key];
    if (ready) { self.image = ready; _letter.text = nil; return; }
    NSURL *url = [NSURL URLWithString:link];
    if (!url) { if (failed) failed(); return; }
    __weak typeof(self) weakSelf = self;
    _task = [Pictures() dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error.code == NSURLErrorCancelled) return;
        UIImage *whole = data ? [UIImage imageWithData:data] : nil, *image = whole ? Square(whole, side, scale) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [Shown() setObject:image forKey:key];
            MXPicture *view = weakSelf;
            if (!view || ![view->_wanted isEqualToString:wanted]) return;
            if (!image) { if (failed) failed(); return; }
            view->_letter.text = nil;
            [UIView transitionWithView:view duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ view.image = image; } completion:nil];
        });
    }];
    [_task resume];
}

static NSString *Cover(NSString *videoId) { return [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/mqdefault.jpg", videoId]; }

- (void)showSong:(NSString *)videoId {
    NSString *wanted = [@"song " stringByAppendingString:videoId ?: @""];
    [self start:wanted];
    if (videoId.length) [self load:Cover(videoId) for:wanted failed:nil];
}

// One after the other: each is drawn large, then made small.
static dispatch_queue_t Drawing(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("musicx.covers", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    return q;
}

- (void)showMade:(YTMUMadeList *)list {
    if (!list.query && list.picture.length) { [self showLink:list.picture]; return; } // from before Musicx kept what its cover is drawn from
    NSString *title = list.title;
    NSUInteger variant = list.cover;
    NSDictionary *asked = list.query;
    YTMUVibeQuery *query = asked ? [YTMUVibeQuery queryWithDictionary:asked] : [YTMUVibeQuery defaultQuery];
    CGFloat side = _side, scale = [UIScreen mainScreen].scale;
    NSString *wanted = [NSString stringWithFormat:@"made %.0f %lu %.2f %.2f %@", side, (unsigned long)variant, query.energy, query.valence, title];
    [self start:wanted];
    UIImage *ready = [Shown() objectForKey:wanted];
    if (ready) { self.image = ready; return; }
    __weak typeof(self) weakSelf = self;
    dispatch_async(Drawing(), ^{
        __block BOOL gone = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{ MXPicture *view = weakSelf; gone = !view || ![view->_wanted isEqualToString:wanted]; }); // scrolled past
        if (gone) return;
        UIImage *image;
        @autoreleasepool { image = Square([YTMUPlaylistEngine coverWithTitle:title query:query variant:variant], side, scale); }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [Shown() setObject:image forKey:wanted];
            MXPicture *view = weakSelf;
            if (!view || ![view->_wanted isEqualToString:wanted]) return;
            [UIView transitionWithView:view duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ view.image = image; } completion:nil];
        });
    });
}

- (void)showLink:(NSString *)link {
    NSString *wanted = [@"link " stringByAppendingString:link ?: @""];
    [self start:wanted];
    if (link.length) [self load:link for:wanted failed:nil];
}

- (void)showArtist:(NSString *)name song:(NSString *)videoId {
    NSString *wanted = [@"artist " stringByAppendingString:name ?: @""];
    [self start:wanted];
    // Their first letter until the picture is there.
    if (name.length) _letter.text = [name substringWithRange:[name rangeOfComposedCharacterSequenceAtIndex:0]].uppercaseString;
    __weak typeof(self) weakSelf = self;
    FindArtist(name, ^(NSString *link) {
        MXPicture *view = weakSelf;
        if (!view || ![view->_wanted isEqualToString:wanted]) return;
        void (^cover)(void) = ^{ if (videoId.length) [weakSelf load:Cover(videoId) for:wanted failed:nil]; };
        if (link) [view load:link for:wanted failed:cover]; else cover();
    });
}

@end
