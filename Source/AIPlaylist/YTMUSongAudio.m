#import "YTMUSongAudio.h"
#import "MusicModel/mx_caf.h"

static const double kPiece = 30, kSpare = 1.1; // seconds; a stretch can take more bytes than the song's average
static const double kStretch = 11;             // a file's stretches of sound are about 10 seconds: the first is cut off
static const double kFromStart = 48;           // when only the beginning can be had
static const double kEnoughBits = 45000;       // a second; copies with less leave out too much
static const NSTimeInterval kPace = 0.5, kRest = 3600; // between songs; after being told no
static const NSInteger kMostRefused = 3;       // in a row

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

double YTMUBitsOfCopy(NSDictionary *copy) {
    double average = Number(copy[@"averageBitrate"]);
    return average > 0 ? average : Number(copy[@"bitrate"]);
}

NSString *YTMUVisitorIn(NSDictionary *answer) { return Text(Dictionary(answer[@"responseContext"])[@"visitorData"]); }

NSDictionary *YTMUSmallestCopy(NSDictionary *answer) {
    NSDictionary *best = nil;
    for (id item in As([NSArray class], Dictionary(answer[@"streamingData"])[@"adaptiveFormats"])) {
        NSDictionary *copy = Dictionary(item), *track = Dictionary(copy[@"audioTrack"]);
        NSString *kind = Text(copy[@"mimeType"]);
        if (![kind hasPrefix:@"audio/webm"] || ![kind containsString:@"opus"] || ![Text(copy[@"url"]) hasPrefix:@"https://"]) continue;
        if (Number(copy[@"isDrc"]) || (track && !Number(track[@"audioIsDefault"]))) continue; // its loudness evened out; another language
        if (YTMUBitsOfCopy(copy) < kEnoughBits || (best && YTMUBitsOfCopy(copy) >= YTMUBitsOfCopy(best))) continue;
        best = copy;
    }
    return best;
}

NSMutableURLRequest *YTMUPlayerRequest(NSString *videoId, NSString *visitor) {
    NSMutableDictionary *client = [@{@"clientName": @"VISIONOS", @"clientVersion": kClientVersion, @"deviceMake": @"Apple",
                                     @"deviceModel": @"RealityDevice17,1", @"osName": @"visionOS", @"osVersion": @"26.5.23O471", @"hl": @"en"} mutableCopy];
    if (visitor) client[@"visitorData"] = visitor;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kAsk]];
    request.HTTPMethod = @"POST";
    [request setValue:kAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:kClientNumber forHTTPHeaderField:@"X-YouTube-Client-Name"];
    [request setValue:kClientVersion forHTTPHeaderField:@"X-YouTube-Client-Version"];
    if (visitor) [request setValue:visitor forHTTPHeaderField:@"X-Goog-Visitor-Id"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"context": @{@"client": client}, @"videoId": videoId} options:0 error:nil];
    return request;
}

static NSURLSession *Session(void) {
    static NSURLSession *session; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *setup = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        setup.HTTPCookieStorage = nil; // nothing of the account goes along
        setup.timeoutIntervalForRequest = 20;
        session = [NSURLSession sessionWithConfiguration:setup];
    });
    return session;
}

// What came back and its status; 0 when nothing did, *offline when that's for want of a network.
static NSData *Send(NSURLRequest *request, NSInteger *status, BOOL *offline) {
    __block NSData *data = nil; __block NSInteger code = 0; __block NSError *error = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[Session() dataTaskWithRequest:request completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; error = e;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) code = ((NSHTTPURLResponse *)r).statusCode;
        dispatch_semaphore_signal(sem);
    }] resume];
    *status = 0; *offline = NO;
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC))) return nil;
    if (error) {
        *offline = [error.domain isEqualToString:NSURLErrorDomain]
            && [@[@(NSURLErrorNotConnectedToInternet), @(NSURLErrorDataNotAllowed), @(NSURLErrorInternationalRoamingOff), @(NSURLErrorCallIsActive)] containsObject:@(error.code)];
        return nil;
    }
    *status = code;
    return data.length && data.length < 8 * 1024 * 1024 ? data : nil;
}

static NSData *Part(NSString *link, long long from, long long bytes, NSInteger *status, BOOL *offline) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:link]];
    [request setValue:kAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", from, from + bytes - 1] forHTTPHeaderField:@"Range"];
    NSData *data = Send(request, status, offline);
    return *status == 206 || (*status == 200 && !from) ? data : nil;
}

// The last half minute of what's there, as a file the phone opens; nil when there's too little of it.
static NSData *Piece(NSData *webm) {
    const int most = (int)((kFromStart + 60) / 0.0025);
    NSMutableData *room = [NSMutableData dataWithLength:(NSUInteger)most * sizeof(mx_webm_packet)];
    const mx_webm_packet *packets = room.mutableBytes;
    mx_webm_info info;
    int count = mx_webm_packets(webm.bytes, webm.length, room.mutableBytes, most, &info), first = 0;
    if (count < 1) return nil;
    double end = packets[count - 1].start;
    if (end < 5) return nil;
    while (packets[first].start < end - kPiece) first++;
    size_t size = mx_caf_opus(webm.bytes, packets + first, count - first, info.channels, NULL, 0);
    if (!size) return nil;
    NSMutableData *file = [NSMutableData dataWithLength:size];
    mx_caf_opus(webm.bytes, packets + first, count - first, info.channels, file.mutableBytes, size);
    return file;
}

@implementation YTMUSongAudio

static NSString *sVisitor;        // the name YouTube gave this phone's questions; until the app closes
static NSInteger sRefused;        // in a row
static NSTimeInterval sNext, sResting; // when the next question may go; and after being told no

+ (NSData *)pieceOf:(NSString *)videoId answer:(YTMUSongAudioAnswer *)answer {
    *answer = YTMUSongAudioNotHad;
    if (!videoId.length) return nil;
    NSTimeInterval wait;
    NSString *visitor;
    @synchronized (self) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now < sResting) { *answer = YTMUSongAudioBlocked; return nil; }
        sNext = MAX(now, sNext) + kPace;
        wait = sNext - kPace - now;
        visitor = sVisitor;
    }
    if (wait > 0) [NSThread sleepForTimeInterval:wait];

    NSDictionary *copy = nil;
    for (int round = 0; !copy; round++) {
        NSInteger status; BOOL offline;
        NSData *data = Send(YTMUPlayerRequest(videoId, visitor), &status, &offline);
        if (!status || status >= 500) { *answer = offline ? YTMUSongAudioOffline : YTMUSongAudioNotNow; return nil; }
        NSDictionary *reply = status == 200 && data ? Dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : nil;
        NSString *said = Text(Dictionary(reply[@"playabilityStatus"])[@"status"]), *name = YTMUVisitorIn(reply);
        BOOL named = name && !visitor;
        if (named) { visitor = name; @synchronized (self) { sVisitor = name; } }
        copy = YTMUSmallestCopy(reply);
        BOOL no = status == 403 || status == 429 || [said isEqualToString:@"LOGIN_REQUIRED"];
        if (!copy && no && named && !round) continue; // it may just want that name back
        if (!copy) {
            if (no) [self toldNo:answer];
            return nil;
        }
    }

    double bits = YTMUBitsOfCopy(copy), a = bits / 8 * kSpare; // bytes for a second
    long long total = (long long)Number(copy[@"contentLength"]), head = (long long)Number(Dictionary(copy[@"initRange"])[@"end"]) + 1;
    NSString *link = copy[@"url"];
    NSInteger status = 0; BOOL offline = NO;
    NSData *piece = nil;
    if (head > 1 && total > (long long)(a * 90)) {
        NSData *beginning = Part(link, 0, head, &status, &offline);
        NSData *middle = (NSInteger)beginning.length >= head ? Part(link, (long long)(total * 0.4), (long long)(a * (kPiece + kStretch)), &status, &offline) : nil;
        size_t from = middle ? mx_webm_stretch(middle.bytes, middle.length) : 0;
        if (middle && from < middle.length) {
            NSMutableData *joined = [[beginning subdataWithRange:NSMakeRange(0, (NSUInteger)head)] mutableCopy];
            [joined appendData:[middle subdataWithRange:NSMakeRange(from, middle.length - from)]];
            piece = Piece(joined);
        }
    }
    if (!piece && !offline) { // a short song, or one YouTube only gives the beginning of
        NSData *beginning = Part(link, 0, (long long)(a * kFromStart) + 20000, &status, &offline);
        piece = beginning ? Piece(beginning) : nil;
    }
    if (piece) {
        @synchronized (self) { sRefused = 0; }
        *answer = YTMUSongAudioHere;
        return piece;
    }
    if (offline) *answer = YTMUSongAudioOffline;
    else if (!status || status >= 500) *answer = YTMUSongAudioNotNow;
    else if (status == 403 || status == 429) [self toldNo:answer];
    return nil;
}

// Told no a few times in a row, it isn't about the song: nothing is asked for a while.
+ (void)toldNo:(YTMUSongAudioAnswer *)answer {
    @synchronized (self) {
        if (++sRefused < kMostRefused) return;
        sRefused = 0;
        sResting = [NSDate timeIntervalSinceReferenceDate] + kRest;
    }
    *answer = YTMUSongAudioBlocked;
}

@end
