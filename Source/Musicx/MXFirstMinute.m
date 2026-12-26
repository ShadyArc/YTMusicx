#import "MXFirstMinute.h"
#import "MXBeatListener.h"
#import <QuartzCore/QuartzCore.h>
#import "MXBeatStore.h"
#import "MXProbe.h"
#import "../AIPlaylist/YTMUSongAudio.h"

static const double kSeconds = 62;       // of the song: a little more than what is heard
static const double kSpare = 1.1;        // songs' beginnings can take more bytes than their average
static const double kRetryAfter = 10;    // seconds, without a connection
static const int kMostRefused = 3;       // in a row, until the app starts again
static const int kMostNotes = 500;       // lines in the test log

static id As(Class kind, id value) { return [value isKindOfClass:kind] ? value : nil; }
static NSDictionary *Dictionary(id value) { return As([NSDictionary class], value); }
static NSString *Text(id value) {
    NSString *text = As([NSString class], value);
    return text.length ? text : nil;
}
static NSInteger StatusOf(NSURLResponse *response) {
    return [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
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

- (void)send:(NSURLRequest *)request then:(void (^)(NSData *data, NSInteger status, double took))then {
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
    [self send:YTMUPlayerRequest(_current, _visitor) then:^(NSData *data, NSInteger status, double took) {
        NSDictionary *answer = status == 200 ? Dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : nil;
        NSDictionary *playable = Dictionary(answer[@"playabilityStatus"]), *copy = YTMUSmallestCopy(answer);
        NSString *visitor = YTMUVisitorIn(answer), *said = Text(playable[@"status"]);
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
    long long bytes = (long long)(kSeconds * kSpare * YTMUBitsOfCopy(copy) / 8) + 20000;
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
