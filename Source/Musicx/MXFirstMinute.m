#import "MXFirstMinute.h"
#import "MXBeatListener.h"
#import <QuartzCore/QuartzCore.h>
#import "MXBeatStore.h"
#import "MXProbe.h"

static const double kSeconds = 62;       // of the song: a little more than what is heard
static const double kSpare = 1.1;        // songs' beginnings can take more bytes than their average
static const double kEnoughBits = 45000; // a second; copies with less leave out too much
static const double kRetryAfter = 10;    // seconds, without a connection
static const int kMostRefused = 3;       // in a row, until the app starts again
static const int kMostNotes = 60;        // lines in the test log

// YouTube's player as it runs in visionOS's browser: its answers have plain links to the copies.
static NSString *const kAsk = @"https://www.youtube.com/youtubei/v1/player?prettyPrint=false";
static NSString *const kAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15";
static NSString *const kClientVersion = @"1.02", *const kClientNumber = @"101";

static id As(Class kind, id value) { return [value isKindOfClass:kind] ? value : nil; }
static NSDictionary *Dictionary(id value) { return As([NSDictionary class], value); }
static NSString *Text(id value) {
    NSString *text = As([NSString class], value);
    return text.length ? text : nil;
}
static double Number(id value) { return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0; }
static NSInteger StatusOf(NSURLResponse *response) {
    return [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
}

static double BitsOf(NSDictionary *copy) {
    double average = Number(copy[@"averageBitrate"]);
    return average > 0 ? average : Number(copy[@"bitrate"]);
}

// The smallest opus copy that still has all that's needed to find the beat.
static NSDictionary *SmallestGoodCopy(NSDictionary *answer) {
    NSDictionary *best = nil;
    for (id item in As([NSArray class], Dictionary(answer[@"streamingData"])[@"adaptiveFormats"])) {
        NSDictionary *copy = Dictionary(item), *track = Dictionary(copy[@"audioTrack"]);
        NSString *kind = Text(copy[@"mimeType"]);
        if (![kind hasPrefix:@"audio/webm"] || ![kind containsString:@"opus"] || ![Text(copy[@"url"]) hasPrefix:@"https://"]) continue;
        if (Number(copy[@"isDrc"]) || (track && !Number(track[@"audioIsDefault"]))) continue; // its loudness evened out; another language
        if (BitsOf(copy) < kEnoughBits || (best && BitsOf(copy) >= BitsOf(best))) continue;
        best = copy;
    }
    return best;
}

@implementation MXFirstMinute {
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NSString *_current;        // being asked for or downloaded
    NSUInteger _run;           // which one that is: answers for the ones before it don't count
    NSMutableSet *_done;       // answered, one way or the other
    NSString *_visitor;        // the name YouTube gave this phone's questions; until the app closes
    CFTimeInterval _notBefore; // host time
    int _refused;              // in a row
    int _notes;
}

+ (instancetype)shared {
    static MXFirstMinute *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MXFirstMinute new]; });
    return s;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _done = [NSMutableSet set];
    NSURLSessionConfiguration *setup = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    setup.HTTPCookieStorage = nil; // nothing of the account goes along
    setup.HTTPShouldSetCookies = NO;
    setup.URLCache = nil;
    setup.allowsConstrainedNetworkAccess = NO; // Low Data Mode
    setup.timeoutIntervalForRequest = 10;
    setup.timeoutIntervalForResource = 30;
    _session = [NSURLSession sessionWithConfiguration:setup];
    return self;
}

- (void)want:(NSString *)videoId {
    if (!videoId.length || ![[MXBeatListener shared] canHearFiles]
        || [[MXBeatStore shared] heard:NULL edge:MXSongStart of:videoId]) return;
    @synchronized (self) {
        if ([videoId isEqualToString:_current] || [_done containsObject:videoId]
            || _refused >= kMostRefused || CACurrentMediaTime() < _notBefore) return;
        [_task cancel];
        _current = [videoId copy];
        _run++;
        [self ask:NO];
    }
}

// All below is called locked.

- (void)send:(NSMutableURLRequest *)request then:(void (^)(NSData *data, NSInteger status, double took))then {
    [request setValue:kAgent forHTTPHeaderField:@"User-Agent"];
    NSUInteger run = _run;
    CFTimeInterval began = CACurrentMediaTime();
    _task = [_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        @synchronized (self) {
            if (run != self->_run) return;
            if (!error && data && response) then(data, StatusOf(response), CACurrentMediaTime() - began);
            else {
                self->_current = nil;
                self->_notBefore = CACurrentMediaTime() + kRetryAfter;
                [self note:[NSString stringWithFormat:@"couldn't be reached (%ld)", (long)error.code]];
            }
        }
    }];
    [_task resume];
}

- (void)ask:(BOOL)again {
    NSMutableDictionary *client = [@{@"clientName": @"VISIONOS", @"clientVersion": kClientVersion, @"deviceMake": @"Apple",
                                     @"deviceModel": @"RealityDevice17,1", @"osName": @"visionOS", @"osVersion": @"26.5.23O471", @"hl": @"en"} mutableCopy];
    if (_visitor) client[@"visitorData"] = _visitor;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kAsk]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:kClientNumber forHTTPHeaderField:@"X-YouTube-Client-Name"];
    [request setValue:kClientVersion forHTTPHeaderField:@"X-YouTube-Client-Version"];
    if (_visitor) [request setValue:_visitor forHTTPHeaderField:@"X-Goog-Visitor-Id"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"context": @{@"client": client}, @"videoId": _current} options:0 error:nil];
    [self send:request then:^(NSData *data, NSInteger status, double took) {
        NSDictionary *answer = status == 200 ? Dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : nil;
        NSDictionary *playable = Dictionary(answer[@"playabilityStatus"]), *copy = SmallestGoodCopy(answer);
        NSString *visitor = Text(Dictionary(answer[@"responseContext"])[@"visitorData"]), *said = Text(playable[@"status"]);
        BOOL named = visitor && !self->_visitor;
        if (named) self->_visitor = visitor;
        if (copy) [self download:copy asked:took];
        else if (named && !again && said && ![said isEqualToString:@"OK"]) [self ask:YES]; // it may just want that name back
        else if (status != 200) [self refusedWith:[NSString stringWithFormat:@"YouTube answered %ld", (long)status]];
        else if ([said isEqualToString:@"OK"]) [self refusedWith:@"YouTube has no small opus copy with a plain link"];
        else [self refusedWith:[NSString stringWithFormat:@"YouTube said %@: %@", said, Text(playable[@"reason"])]];
    }];
}

- (void)download:(NSDictionary *)copy asked:(double)asked {
    long long bytes = (long long)(kSeconds * kSpare * BitsOf(copy) / 8) + 20000;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:copy[@"url"]]];
    [request setValue:[NSString stringWithFormat:@"bytes=0-%lld", bytes - 1] forHTTPHeaderField:@"Range"];
    [self send:request then:^(NSData *data, NSInteger status, double took) {
        if ((status != 200 && status != 206) || !data.length) {
            [self refusedWith:[NSString stringWithFormat:@"the download answered %ld", (long)status]];
            return;
        }
        NSString *song = self->_current;
        [self note:[NSString stringWithFormat:@"is here: asked in %.2f s, %.2f MB in %.2f s", asked, data.length / 1e6, took]];
        self->_refused = 0;
        [self->_done addObject:song];
        self->_current = nil;
        [[MXBeatListener shared] hearStart:data of:song];
    }];
}

- (void)refusedWith:(NSString *)why {
    _refused++;
    [self note:[NSString stringWithFormat:@"can't be had: %@%@", why, _refused >= kMostRefused ? @"; not asked again until the app restarts" : @""]];
    [_done addObject:_current];
    _current = nil;
}

- (void)note:(NSString *)what {
    if (_notes++ >= kMostNotes) return;
    NSString *name = _current ? MXProbeNameOf(_current) : nil;
    MXProbeNote([NSString stringWithFormat:@"First minute: %@ %@", name ? [@"the next song, " stringByAppendingFormat:@"%@,", name] : @"the next song's", what]);
}

@end
