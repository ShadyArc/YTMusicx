#import "YTMUInnerTube.h"
#import "YTMUAccount.h"
#import "../Musicx/MXProbe.h"
#import <zlib.h>
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>

NSString *const YTMUInnerTubeErrorDomain = @"YTMUInnerTube";

@implementation YTMUTrack
- (NSDictionary *)dictionaryValue {
    NSMutableDictionary *d = [@{@"videoId": self.videoId ?: @"", @"title": self.title ?: @"",
                                @"artist": self.artist ?: @"", @"source": self.source ?: @"", @"plays": @(self.playCount)} mutableCopy];
    if (self.duration) d[@"dur"] = @(self.duration);
    if (self.recentRank) d[@"rr"] = @(self.recentRank);
    if (self.replayRank) d[@"rp"] = @(self.replayRank);
    if (self.kind) d[@"k"] = self.kind;
    if (self.markedExplicit) d[@"x"] = @1;
    if (self.likedRank) d[@"lr"] = @(self.likedRank);
    if (self.likedSince > 0) d[@"ls"] = @(self.likedSince);
    if (self.unlikedAt > 0) d[@"ul"] = @(self.unlikedAt);
    return d;
}
+ (instancetype)trackWithDictionary:(NSDictionary *)dict {
    YTMUTrack *t = [YTMUTrack new];
    t.videoId = dict[@"videoId"]; t.title = dict[@"title"];
    t.artist = dict[@"artist"]; t.source = dict[@"source"];
    t.playCount = [dict[@"plays"] unsignedIntegerValue];
    id duration = dict[@"dur"]; // missing in libraries saved by earlier builds
    if ([duration isKindOfClass:[NSNumber class]] && [duration integerValue] > 0) t.duration = [duration unsignedIntegerValue];
    if ([dict[@"rr"] isKindOfClass:[NSNumber class]]) t.recentRank = [dict[@"rr"] unsignedIntegerValue];
    if ([dict[@"rp"] isKindOfClass:[NSNumber class]]) t.replayRank = [dict[@"rp"] unsignedIntegerValue];
    if ([dict[@"k"] isKindOfClass:[NSString class]]) t.kind = dict[@"k"];
    if ([dict[@"x"] isKindOfClass:[NSNumber class]]) t.markedExplicit = [dict[@"x"] boolValue];
    if ([dict[@"lr"] isKindOfClass:[NSNumber class]]) t.likedRank = [dict[@"lr"] unsignedIntegerValue];
    if ([dict[@"ls"] isKindOfClass:[NSNumber class]]) t.likedSince = [dict[@"ls"] doubleValue];
    if ([dict[@"ul"] isKindOfClass:[NSNumber class]]) t.unlikedAt = [dict[@"ul"] doubleValue];
    return t;
}
@end

static NSString *gBearer = nil, *gPage = nil; // the app's sign-in, and the channel's page id when it sends one
static NSString *gSignIn = nil;               // the sign-in last asked about
static NSUInteger gUnsigned = 0;              // pages asked for without a sign-in, since the last request with one
static NSTimeInterval gUnsignedSince = 0;
static NSString *gPhotoURL = nil;
static BOOL gPageInBody = NO;                 // the app names the channel in what it sends, not in a header
static NSMutableArray<NSString *> *gTokens;   // seen in this run, only to number them in the test log; never saved
static NSMutableSet<NSString *> *gAskedLike;  // kinds of requests the test log has already
static NSMutableDictionary<NSString *, NSDictionary *> *gChecked; // sign-ins checked in this run -> @{@"ids", @"photo"}; never saved
static NSObject *gLock = nil;

static NSError *ITErrorCode(NSString *message, NSInteger code) {
    return [NSError errorWithDomain:YTMUInnerTubeErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}
static NSError *ITError(NSString *message) { return ITErrorCode(message, 1); }

// What a reply had, for the test log: its top keys, or the error.
static NSString *ReplyNote(NSDictionary *reply, NSError *error) {
    if (!reply) return [NSString stringWithFormat:@"error: %@", error.localizedDescription ?: @"no answer"];
    NSArray *keys = [reply isKindOfClass:[NSDictionary class]] ? [[reply allKeys] sortedArrayUsingSelector:@selector(compare:)] : @[];
    return [NSString stringWithFormat:@"keys: %@", [keys componentsJoinedByString:@", "]];
}

#pragma mark - The channel in a request's body

static NSString *const kOurs = @"MusicxOwn"; // on Musicx's own requests: they say nothing about who uses the app now

static NSData *Unpacked(NSData *d) {
    const uint8_t *b = d.bytes;
    if (d.length < 18 || b[0] != 0x1f || b[1] != 0x8b) return d;
    NSMutableData *out = [NSMutableData dataWithLength:256 * 1024]; // a request is far smaller
    z_stream z;
    memset(&z, 0, sizeof z);
    if (inflateInit2(&z, 15 + 16) != Z_OK) return nil;
    z.next_in = (Bytef *)b;
    z.avail_in = (uInt)d.length;
    z.next_out = out.mutableBytes;
    z.avail_out = (uInt)out.length;
    int end = inflate(&z, Z_FINISH);
    out.length = z.total_out;
    inflateEnd(&z);
    return end == Z_STREAM_END ? out : nil;
}

static BOOL Number(const uint8_t **p, const uint8_t *end, uint64_t *out) {
    *out = 0;
    for (int shift = 0; *p < end && shift < 64; shift += 7) {
        uint8_t b = *(*p)++;
        *out |= (uint64_t)(b & 127) << shift;
        if (!(b & 128)) return YES;
    }
    return NO;
}

// Google numbers its channels with 21 digits.
static BOOL IsChannel(const uint8_t *b, uint64_t n) {
    if (n != 21) return NO;
    for (int i = 0; i < 21; i++) if (b[i] < '0' || b[i] > '9') return NO;
    return YES;
}

// The app's own form: numbered fields inside numbered fields. The context is field 1; its own
// field 1 is about the phone, and what's about the user is in the others.
static NSString *ChannelInFields(const uint8_t *p, const uint8_t *end, int depth) {
    while (p < end) {
        uint64_t tag, n;
        if (!Number(&p, end, &tag)) return nil;
        int field = (int)(tag >> 3), kind = tag & 7;
        if (kind == 0) { if (!Number(&p, end, &n)) return nil; continue; }
        if (kind == 1 || kind == 5) {
            n = kind == 1 ? 8 : 4;
            if (n > (uint64_t)(end - p)) return nil;
            p += n;
            continue;
        }
        if (kind != 2 || !Number(&p, end, &n) || n > (uint64_t)(end - p)) return nil;
        BOOL look = depth == 0 ? field == 1 : depth == 1 ? field != 1 : depth < 5;
        if (look && depth > 0 && IsChannel(p, n)) return [[NSString alloc] initWithBytes:p length:21 encoding:NSASCIIStringEncoding];
        NSString *found = look ? ChannelInFields(p, p + n, depth + 1) : nil;
        if (found) return found;
        p += n;
    }
    return nil;
}

// Whether it's whole and has a context (field 1).
static BOOL HasContext(const uint8_t *p, const uint8_t *end) {
    BOOL context = NO;
    while (p < end) {
        uint64_t tag, n;
        if (!Number(&p, end, &tag)) return NO;
        int kind = tag & 7;
        if (kind == 0) { if (!Number(&p, end, &n)) return NO; continue; }
        if (kind == 1 || kind == 5) n = kind == 1 ? 8 : 4;
        else if (kind != 2 || !Number(&p, end, &n)) return NO;
        if (n > (uint64_t)(end - p)) return NO;
        if (tag == (1 << 3 | 2)) context = YES;
        p += n;
    }
    return context;
}

// The app sends a second copy of its requests with the body as a stream, which can't be read here.
// That says nothing about the channel, unlike a body that names none (the main one): `readable`.
static NSString *ChannelInBody(NSData *body, BOOL *readable) {
    *readable = NO;
    body = Unpacked(body);
    if (!body.length) return nil;
    const uint8_t *b = body.bytes;
    if (b[0] != '{') {
        *readable = HasContext(b, b + body.length);
        return *readable ? ChannelInFields(b, b + body.length, 0) : nil;
    }
    id json = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil], context = [json isKindOfClass:[NSDictionary class]] ? json[@"context"] : nil;
    *readable = [context isKindOfClass:[NSDictionary class]];
    id user = *readable ? context[@"user"] : nil, page = [user isKindOfClass:[NSDictionary class]] ? user[@"onBehalfOfUser"] : nil;
    return [page isKindOfClass:[NSString class]] && [page length] ? page : nil;
}

@implementation YTMUInnerTube

+ (void)initialize {
    if (self == [YTMUInnerTube class]) gLock = [NSObject new];
}

// What the app asks for as the account in use. Other requests can be another account's: its
// account switcher asks for each one's picture and name in turn.
+ (BOOL)isPersonal:(NSURL *)url {
    NSRange v = [url.path rangeOfString:@"/youtubei/v1/"];
    if (v.location == NSNotFound) return NO;
    NSString *endpoint = [url.path substringFromIndex:NSMaxRange(v)];
    if ([@[@"browse", @"next", @"player", @"search", @"guide"] containsObject:endpoint]) return YES;
    for (NSString *about in @[@"music/", @"like/", @"browse/", @"playlist/", @"player/"]) if ([endpoint hasPrefix:about]) return YES;
    return NO;
}

+ (void)noteRequest:(NSURLRequest *)request {
    [self noteRequest:request at:[NSDate timeIntervalSinceReferenceDate]];
}

// For the test log, once for each kind of request and sign-in: enough to see a switch. Sign-ins are
// numbered in the order they came; whose they are, and what was asked for, isn't said.
+ (void)noteHow:(NSURLRequest *)request bearer:(NSString *)bearer inHeader:(BOOL)inHeader inBody:(BOOL)inBody told:(BOOL)told {
    NSRange v = [request.URL.path rangeOfString:@"/youtubei/v1/"];
    if (v.location == NSNotFound) return;
    NSData *body = request.HTTPBody;
    const uint8_t *b = body.bytes;
    NSString *form = !body.length ? (request.HTTPBodyStream ? @"a stream" : @"none") : b[0] == '{' ? @"text" : b[0] == 0x1f ? @"packed" : @"fields";
    NSUInteger who = 0;
    @synchronized (gLock) {
        if (!gTokens) { gTokens = [NSMutableArray array]; gAskedLike = [NSMutableSet set]; }
        if (bearer.length) {
            if (![gTokens containsObject:bearer]) [gTokens addObject:bearer];
            who = [gTokens indexOfObject:bearer] + 1;
        }
        NSString *kind = [NSString stringWithFormat:@"%@ %lu %d %d %d", [request.URL.path substringFromIndex:NSMaxRange(v)], (unsigned long)who, inHeader, inBody, told];
        if (gAskedLike.count >= 80 || [gAskedLike containsObject:kind]) return;
        [gAskedLike addObject:kind];
    }
    MXProbeNote([NSString stringWithFormat:@"Request: %@, %@, channel %@; body: %@", [request.URL.path substringFromIndex:NSMaxRange(v)],
                 who ? [NSString stringWithFormat:@"sign-in %lu", (unsigned long)who] : @"no sign-in",
                 inHeader ? @"in a header" : inBody ? @"in the body" : told ? @"none (the main one)" : @"can't be read", form]);
}

+ (void)noteRequest:(NSURLRequest *)request at:(NSTimeInterval)now {
    NSString *bearer = [request valueForHTTPHeaderField:@"Authorization"], *page = [request valueForHTTPHeaderField:@"X-Goog-PageId"];
    if ((bearer && ![bearer hasPrefix:@"Bearer "]) || [NSURLProtocol propertyForKey:kOurs inRequest:request]) return;
    BOOL personal = [self isPersonal:request.URL], out = NO, inHeader = page.length > 0, told = inHeader;
    if (!inHeader) page = ChannelInBody(request.HTTPBody, &told);
    BOOL inBody = !inHeader && page.length > 0;
    [self noteHow:request bearer:bearer inHeader:inHeader inBody:inBody told:told];
    @synchronized (gLock) {
        if (!bearer.length) {
            // Only pages: a song may be asked for without a sign-in while signed in. And a request
            // can be seen before it's signed, so signed out is several over some seconds.
            if (!gBearer || ![request.URL.path hasSuffix:@"/youtubei/v1/browse"]) return;
            if (!gUnsigned++) gUnsignedSince = now;
            out = gUnsigned >= 3 && now - gUnsignedSince >= 10;
            if (!out) return;
            gBearer = gPage = gSignIn = gPhotoURL = nil;
            gUnsigned = 0;
        } else {
            gUnsigned = 0; // whatever it asks for, somebody is signed in
            if (!personal && gBearer) return;
            if (!told) return; // its other copy says which channel it is
            gBearer = [bearer copy];
            gPage = page.length ? [page copy] : nil;
            gPageInBody = inBody;
        }
    }
    if (out) {
        [[YTMUAccount shared] signedOut];
        MXProbeNote(@"Account: signed out");
        return;
    }
    NSString *signIn = [self signIn];
    NSUInteger check;
    NSDictionary *checked;
    @synchronized (gLock) {
        if (!signIn || [signIn isEqualToString:gSignIn]) return;
        gSignIn = signIn;
        checked = gChecked[signIn];
        gPhotoURL = checked[@"photo"];
        check = [[YTMUAccount shared] signInChanged];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // The app may use more than one token for an account, in turn: each is asked about once.
        if (!checked) [self askWhoItIs:check attempt:0];
        else if ([[YTMUAccount shared] confirm:checked[@"ids"] check:check]) MXProbeNote(@"Account: another one, seen before");
    });
}

// The sign-in Musicx's requests go out with, as one text to compare.
+ (NSString *)signIn {
    NSString *bearer, *page;
    @synchronized (gLock) { bearer = gBearer; page = gPage; }
    if (bearer) return [NSString stringWithFormat:@"%@|%@", bearer, page ?: @""];
    return [self webCookieAuth][@"sapisid"];
}

#pragma mark - Who's signed in

// Whether asking again later could help: no internet, or YouTube having trouble.
static BOOL WorthAskingAgain(NSError *error) {
    return error && (![error.domain isEqualToString:YTMUInnerTubeErrorDomain] || error.code == 1 || error.code == 401 || error.code == 403 || error.code == 429 || error.code >= 500);
}

// Asks YouTube who the sign-in is, by its own ids (never by name or email).
+ (void)askWhoItIs:(NSUInteger)check attempt:(NSUInteger)attempt {
    YTMUAccount *account = [YTMUAccount shared];
    NSError *webError = nil, *listError = nil;
    NSDictionary *web = [self post:@"account/account_menu" body:@{} asWebPlayer:YES error:&webError], *list = nil;
    NSArray<NSString *> *ids = [YTMUAccount idsIn:web];
    NSString *by = @"web menu";
    if (!ids.count) {
        list = [self post:@"account/accounts_list" body:@{} error:&listError];
        ids = [YTMUAccount idsIn:list];
        by = @"accounts list";
    }
    BOOL again = !ids.count && (WorthAskingAgain(webError) || WorthAskingAgain(listError));
    if (!ids.count && !again) {
        [account cantTell:check];
        if (!account.cannotTell) return;
        MXProbeNote([NSString stringWithFormat:@"Account: can't tell. Web menu %@ (signed in there: %@); accounts list%@",
                     web ? [ReplyNote(web, nil) stringByReplacingOccurrencesOfString:@"keys:" withString:@"had:"] : ReplyNote(nil, webError),
                     [web[@"responseContext"][@"mainAppWebResponseContext"][@"loggedOut"] boolValue] ? @"no" : @"it doesn't say",
                     list ? [ReplyNote(list, nil) stringByReplacingOccurrencesOfString:@"keys:" withString:@" had:"] : [@": " stringByAppendingString:ReplyNote(nil, listError)]]);
        MXProbeAccountClasses();
        return;
    }
    if (again) {
        [account noAnswer:check];
        MXProbeNote([NSString stringWithFormat:@"Account: no answer to who's signed in (web menu %@; accounts list %@)", ReplyNote(web, webError), ReplyNote(list, listError)]);
        static const double waits[] = {5, 20, 60};
        if (attempt < 3)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waits[attempt] * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                if (account.wantsCheck && [account isLatest:check]) [self askWhoItIs:check attempt:attempt + 1];
            });
        return;
    }
    // The app says which channel it is; an answer about another one (the main one) doesn't.
    NSString *channel;
    @synchronized (gLock) { channel = gPage; }
    // The list has every channel's picture, the main one's first. A web menu that doesn't say whose
    // it is may show the main one's too.
    NSString *photo = [self accountPhotoURLIn:[YTMUAccount selectedIn:list]] ?: ((list && channel) ? nil : [self accountPhotoURLIn:web]), *page;
    if (channel && [[ids componentsJoinedByString:@" "] rangeOfString:channel].location == NSNotFound) {
        ids = @[[NSString stringWithFormat:@"sync:%@||", channel]];
        by = @"the app, YouTube didn't say";
        photo = nil; // it's the other's
    }
    BOOL first = !account.known;
    @synchronized (gLock) { if ([account isLatest:check]) gPhotoURL = [photo copy]; } // there when the switch is told
    BOOL other = [account confirm:ids check:check];
    if (![account isLatest:check] || !account.confirmed) return; // another sign-in came meanwhile
    @synchronized (gLock) {
        page = gPage;
        if (!gChecked) gChecked = [NSMutableDictionary dictionary];
        if (gChecked.count >= 20) [gChecked removeAllObjects];
        NSMutableDictionary *kept = [@{@"ids": ids} mutableCopy];
        if (photo) kept[@"photo"] = photo;
        if (gSignIn) gChecked[gSignIn] = kept;
    }
    MXProbeNote([NSString stringWithFormat:@"Account: %@ (told by: %@; page id: %@)",
                 first ? @"the first one on this phone" : other ? [NSString stringWithFormat:@"another one, %lu known on this phone", (unsigned long)account.known] : @"the same",
                 by, page ? @"yes" : @"no"]);
}

+ (NSString *)accountPass {
    YTMUAccount *account = [YTMUAccount shared];
    if (account.isSignedOut) return nil;
    NSString *signIn = [self signIn];
    if (!signIn) return nil;
    NSUInteger check = 0;
    @synchronized (gLock) {
        // Also when it isn't the one that was checked: a token that was refused leaves the web
        // sign-in, and that can be another account's.
        if (account.wantsCheck || ![signIn isEqualToString:gSignIn]) { gSignIn = signIn; check = [account signInChanged]; }
    }
    if (check) [self askWhoItIs:check attempt:3]; // now, and no more by itself: whoever needs it asks again
    return [account passWithin:20];
}

+ (NSString *)knownAccountPhotoURL {
    @synchronized (gLock) { return gPhotoURL; }
}

+ (NSString *)bearer {
    @synchronized (gLock) { return gBearer; }
}

+ (BOOL)hasAuthorization {
    return [self bearer].length > 0 || [self webCookieAuth] != nil;
}

#pragma mark - Auth fallback: web cookies (SAPISIDHASH)

// Returns @{cookie, authorization} or nil.
+ (NSDictionary *)webCookieAuth {
    NSURL *url = [NSURL URLWithString:@"https://music.youtube.com"];
    NSMutableArray *parts = [NSMutableArray array];
    NSString *sapisid = nil;
    for (NSHTTPCookie *c in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url]) {
        if (c.name.length && c.value.length) [parts addObject:[NSString stringWithFormat:@"%@=%@", c.name, c.value]];
        if (!sapisid && ([c.name isEqualToString:@"SAPISID"] || [c.name isEqualToString:@"__Secure-3PAPISID"]))
            sapisid = c.value;
    }
    if (!sapisid.length) return nil;

    NSString *ts = [NSString stringWithFormat:@"%lld", (long long)[[NSDate date] timeIntervalSince1970]];
    NSString *input = [NSString stringWithFormat:@"%@ %@ https://music.youtube.com", ts, sapisid];
    const char *cstr = input.UTF8String;
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(cstr, (CC_LONG)strlen(cstr), digest);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return @{@"sapisid": sapisid, @"cookie": [parts componentsJoinedByString:@"; "],
             @"authorization": [NSString stringWithFormat:@"SAPISIDHASH %@_%@", ts, hex]};
}

#pragma mark - Requests

static NSString *const kEditPlaylist = @"browse/edit_playlist";

+ (NSDictionary *)post:(NSString *)endpoint body:(NSDictionary *)body error:(NSError **)error {
    return [self post:endpoint body:body asWebPlayer:NO error:error];
}

// asWebPlayer: asked the way music.youtube.com asks, with the app's own sign-in. Some answers
// (the account menu's picture) only come back in the web player's form.
+ (NSDictionary *)post:(NSString *)endpoint body:(NSDictionary *)body asWebPlayer:(BOOL)asWebPlayer error:(NSError **)error {
    NSString *bearer, *page;
    BOOL pageInBody;
    @synchronized (gLock) { bearer = gBearer; page = gPage; pageInBody = gPageInBody; }
    NSDictionary *web = bearer.length ? nil : [self webCookieAuth];
    if (!bearer.length && !web) {
        if (error) *error = ITError(@"Not signed in yet. Play a song or open your Library once so the app refreshes your sign-in, then try again.");
        return nil;
    }

    NSString *appVersion = [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"] ?: @"7.0.0";
    BOOL appClient = bearer.length && !asWebPlayer;
    NSDictionary *client = appClient
        ? @{@"clientName": @"IOS_MUSIC", @"clientVersion": appVersion, @"hl": @"en", @"gl": @"US",
            @"deviceMake": @"Apple", @"osName": @"iOS", @"osVersion": [UIDevice currentDevice].systemVersion ?: @"16.5"}
        : @{@"clientName": @"WEB_REMIX", @"clientVersion": @"1.20260707.12.00", @"hl": @"en", @"gl": @"US"};

    NSMutableDictionary *payload = [body mutableCopy];
    payload[@"context"] = bearer.length && page.length && pageInBody ? @{@"client": client, @"user": @{@"onBehalfOfUser": page}} : @{@"client": client};

    NSString *base = appClient ? @"https://youtubei.googleapis.com/youtubei/v1/" : @"https://music.youtube.com/youtubei/v1/";
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@?prettyPrint=false", base, endpoint]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [NSURLProtocol setProperty:@YES forKey:kOurs inRequest:req];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 25;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if (appClient) {
        [req setValue:bearer forHTTPHeaderField:@"Authorization"];
        [req setValue:@"26" forHTTPHeaderField:@"X-YouTube-Client-Name"];
        [req setValue:appVersion forHTTPHeaderField:@"X-YouTube-Client-Version"];
    } else {
        NSString *origin = @"https://music.youtube.com";
        if (bearer.length) {
            [req setValue:bearer forHTTPHeaderField:@"Authorization"];
        } else {
            [req setValue:web[@"cookie"] forHTTPHeaderField:@"Cookie"];
            [req setValue:web[@"authorization"] forHTTPHeaderField:@"Authorization"];
        }
        [req setValue:@"0" forHTTPHeaderField:@"X-Goog-AuthUser"];
        [req setValue:origin forHTTPHeaderField:@"Origin"];
        [req setValue:origin forHTTPHeaderField:@"X-Origin"];
        [req setValue:@"67" forHTTPHeaderField:@"X-YouTube-Client-Name"];
        [req setValue:@"1.20260707.12.00" forHTTPHeaderField:@"X-YouTube-Client-Version"];
    }
    if (bearer.length && page.length) [req setValue:page forHTTPHeaderField:@"X-Goog-PageId"]; // the channel in use, as the app says it
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];

    __block NSData *data = nil;
    __block NSHTTPURLResponse *http = nil;
    __block NSError *netError = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.HTTPCookieStorage = nil;
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; netError = e;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) http = (NSHTTPURLResponse *)r;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));

    if (netError || !data) {
        if (error) *error = netError ?: ITError(@"YouTube Music did not answer.");
        return nil;
    }
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (http.statusCode == 401 || http.statusCode == 403) {
        // The web player's way can refuse a token that's fine in the app's own, and a playlist that isn't theirs says 403.
        if (!asWebPlayer && ![endpoint isEqualToString:kEditPlaylist]) @synchronized (gLock) { if ([gBearer isEqualToString:bearer]) gBearer = nil; }
        if (error) *error = ITErrorCode(@"YouTube Music rejected the sign-in (it may have expired). Browse the app for a moment, then try again.", http.statusCode);
        return nil;
    }
    if (http.statusCode < 200 || http.statusCode >= 300 || ![json isKindOfClass:[NSDictionary class]]) {
        if (error) *error = ITErrorCode([NSString stringWithFormat:@"YouTube Music request failed (HTTP %ld).", (long)http.statusCode], http.statusCode);
        return nil;
    }
    return json;
}

#pragma mark - Response parsing

static void YTMUCollectTexts(id node, NSMutableArray<NSString *> *out, int depth) {
    if (depth > 12) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = node;
        // Skip menus and accessibility labels: they hold "Play", "Add to queue", etc.
        for (NSString *key in d) {
            if ([key isEqualToString:@"menu"] || [key isEqualToString:@"accessibility"] ||
                [key isEqualToString:@"accessibilityData"] || [key isEqualToString:@"overlay"] ||
                [key isEqualToString:@"badges"] || [key isEqualToString:@"thumbnail"]) continue;
            id v = d[key];
            if ([key isEqualToString:@"text"] && [v isKindOfClass:[NSString class]]) [out addObject:v];
            else YTMUCollectTexts(v, out, depth + 1);
        }
        // Dictionaries are unordered; for runs/flexColumns order matters, handled by arrays below.
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) YTMUCollectTexts(v, out, depth + 1);
    }
}

static NSString *YTMUFindVideoId(id node, int depth) {
    if (depth > 10) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = node;
        id direct = d[@"playlistItemData"][@"videoId"] ?: d[@"watchEndpoint"][@"videoId"] ?: d[@"videoId"];
        if ([direct isKindOfClass:[NSString class]] && [direct length] == 11) return direct;
        for (NSString *key in d) {
            if ([key isEqualToString:@"menu"]) continue;
            NSString *found = YTMUFindVideoId(d[key], depth + 1);
            if (found) return found;
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) {
            NSString *found = YTMUFindVideoId(v, depth + 1);
            if (found) return found;
        }
    }
    return nil;
}

// Whether a list item is the song itself (YouTube Music's "ATV", the audio) or a video of it
// (an official video or an upload): its musicVideoType, outside the menu. nil when not said.
static NSString *YTMUKindOf(id node, int depth) {
    if (depth > 12) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id type = node[@"musicVideoType"];
        if ([type isKindOfClass:[NSString class]]) {
            if ([type hasSuffix:@"_ATV"]) return @"song";
            if ([type hasSuffix:@"_OMV"] || [type hasSuffix:@"_UGC"] || [type hasSuffix:@"_OFFICIAL_SOURCE_MUSIC"]) return @"video";
            return nil;
        }
        for (NSString *key in node) {
            if ([key isEqualToString:@"menu"]) continue;
            NSString *found = YTMUKindOf(node[key], depth + 1);
            if (found) return found;
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) { NSString *found = YTMUKindOf(v, depth + 1); if (found) return found; }
    }
    return nil;
}

// Whether it's marked with an E (outside the menu).
static BOOL YTMUMarkedExplicit(id node, int depth) {
    if (depth > 12) return NO;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id icon = node[@"iconType"];
        if ([icon isKindOfClass:[NSString class]] && [icon isEqualToString:@"MUSIC_EXPLICIT_BADGE"]) return YES;
        for (NSString *key in node) if (![key isEqualToString:@"menu"] && YTMUMarkedExplicit(node[key], depth + 1)) return YES;
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) if (YTMUMarkedExplicit(v, depth + 1)) return YES;
    }
    return NO;
}

// "Artist • Album • 2014", an "up next" line: its last part is the album's year. With only two parts
// "1989" can be the album itself.
static NSInteger YTMUAlbumYear(NSDictionary *renderer) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    YTMUCollectTexts(renderer[@"longBylineText"], texts, 0);
    NSArray<NSString *> *parts = [[texts componentsJoinedByString:@""] componentsSeparatedByString:@"•"];
    NSString *last = [parts.lastObject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return parts.count >= 3 && [last rangeOfString:@"^(19|20)\\d\\d$" options:NSRegularExpressionSearch].location != NSNotFound ? last.integerValue : 0;
}

// Builds one track from a list-item renderer, title first then artist info.
static YTMUTrack *YTMUTrackFromRenderer(NSDictionary *renderer, NSString *source) {
    NSString *videoId = YTMUFindVideoId(renderer, 0);
    if (!videoId) return nil;

    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    // Prefer the ordered parts when present (web: flexColumns; iOS: title/subtitle).
    NSArray *ordered = @[@"flexColumns", @"title", @"subtitle", @"byline", @"secondaryText", @"longBylineText"];
    BOOL usedOrdered = NO;
    for (NSString *key in ordered) {
        if (renderer[key]) { YTMUCollectTexts(renderer[key], texts, 0); usedOrdered = YES; }
    }
    if (!usedOrdered) YTMUCollectTexts(renderer, texts, 0);
    // Then the length, when it is kept apart: fixedColumns (web lists), lengthText (up next).
    else for (NSString *key in @[@"fixedColumns", @"lengthText"]) if (renderer[key]) YTMUCollectTexts(renderer[key], texts, 0);

    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    NSUInteger duration = 0;
    NSInteger year = YTMUAlbumYear(renderer);
    // The year is no part of the song's name.
    NSString *shown = [NSString stringWithFormat:@"%ld", (long)year];
    for (NSUInteger i = texts.count; year && i-- > 0;) if ([texts[i] rangeOfString:shown].location != NSNotFound) { [texts removeObjectAtIndex:i]; break; }
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSString *raw in texts) {
        NSString *t = [raw stringByTrimmingCharactersInSet:ws];
        if (!t.length || [t isEqualToString:@"•"] || [t isEqualToString:@"&"] || [t isEqualToString:@","]) continue;
        if ([@[@"Song", @"Video", @"Single", @"EP", @"Album", @"Episode"] containsObject:t]) continue;
        if ([t rangeOfString:@"^[\\d.,]+[KMB]? (plays|views)$" options:NSRegularExpressionSearch].location != NSNotFound) continue;
        // A length like 3:45 or 1:02:03 is kept as the song's length, not as text (a song
        // called "4:44" comes first, as the title, and stays the title).
        if (clean.count && [t rangeOfString:@"^\\d{1,2}:\\d{2}(:\\d{2})?$" options:NSRegularExpressionSearch].location != NSNotFound) {
            if (!duration) for (NSString *part in [t componentsSeparatedByString:@":"]) duration = duration * 60 + (NSUInteger)part.integerValue;
            continue;
        }
        if (![clean containsObject:t]) [clean addObject:t];
    }
    if (!clean.count) return nil;

    YTMUTrack *track = [YTMUTrack new];
    track.videoId = videoId;
    track.title = clean.firstObject;
    track.artist = clean.count > 1 ? [[clean subarrayWithRange:NSMakeRange(1, MIN(clean.count - 1, 3))] componentsJoinedByString:@" · "] : @"";
    track.source = source;
    track.duration = duration;
    track.year = year;
    track.kind = YTMUKindOf(renderer, 0);
    track.markedExplicit = YTMUMarkedExplicit(renderer, 0);
    return track;
}

static void YTMUWalk(id node, NSString *source, NSMutableArray<YTMUTrack *> *tracks,
                     NSMutableDictionary<NSString *, YTMUTrack *> *seen, NSMutableArray<NSString *> *continuations, int depth) {
    if (depth > 40) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = node;
        NSString *token = d[@"continuationCommand"][@"token"] ?: d[@"nextContinuationData"][@"continuation"];
        if ([token isKindOfClass:[NSString class]] && token.length) [continuations addObject:token];

        for (NSString *key in d) {
            id v = d[key];
            BOOL isItem = ([key hasSuffix:@"ItemRenderer"] && ![key hasPrefix:@"continuation"]) ||
                          [key isEqualToString:@"playlistPanelVideoRenderer"];
            if (isItem && [v isKindOfClass:[NSDictionary class]]) {
                YTMUTrack *t = YTMUTrackFromRenderer(v, source);
                if (!t) continue;
                YTMUTrack *existing = seen[t.videoId];
                if (existing) {
                    // Seen again in history: another listen.
                    if ([source isEqualToString:@"history"]) existing.playCount++;
                } else {
                    if ([source isEqualToString:@"history"]) t.playCount = 1;
                    seen[t.videoId] = t;
                    [tracks addObject:t];
                }
                continue;
            }
            YTMUWalk(v, source, tracks, seen, continuations, depth + 1);
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) YTMUWalk(v, source, tracks, seen, continuations, depth + 1);
    }
}

// One list (liked songs or history), page by page. page(n) reports the songs read so far.
+ (NSArray<YTMUTrack *> *)browse:(NSString *)browseId source:(NSString *)source maxTracks:(NSUInteger)maxTracks
                             page:(void (^)(NSUInteger count))page error:(NSError **)error {
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    NSString *continuation = nil;
    NSMutableSet *usedTokens = [NSMutableSet set];

    for (int p = 0; p < 40 && tracks.count < maxTracks; p++) {
        NSDictionary *body = continuation ? @{@"continuation": continuation} : @{@"browseId": browseId};
        NSError *err = nil;
        NSDictionary *json = [self post:@"browse" body:body error:&err];
        if (!json) {
            if (p == 0) { if (error) *error = err; return nil; }
            break; // keep what we have
        }
        NSMutableArray *tokens = [NSMutableArray array];
        NSUInteger before = tracks.count;
        YTMUWalk(json, source, tracks, seen, tokens, 0);
        if (page) page(MIN(tracks.count, maxTracks));

        continuation = nil;
        for (NSString *t in tokens) if (![usedTokens containsObject:t]) { continuation = t; break; }
        if (!continuation || tracks.count == before) break;
        [usedTokens addObject:continuation];
    }
    if (tracks.count > maxTracks) [tracks removeObjectsInRange:NSMakeRange(maxTracks, tracks.count - maxTracks)];
    return tracks;
}

+ (NSArray<YTMUTrack *> *)fetchLibrary:(YTMULibrarySource)sources maxTracks:(NSUInteger)maxTracks
                              progress:(void (^)(NSUInteger, NSUInteger))progress error:(NSError **)error {
    // Liked songs and history at the same time: each is a chain of pages.
    __block NSArray<YTMUTrack *> *liked = nil, *history = nil;
    __block NSError *likedError = nil, *historyError = nil;
    __block NSUInteger likedCount = 0, historyCount = 0;
    NSObject *lock = [NSObject new];
    void (^report)(void) = ^{
        if (!progress) return;
        NSUInteger l, h;
        @synchronized (lock) { l = likedCount; h = historyCount; }
        progress(l, h);
    };
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    if (sources & YTMULibrarySourceLiked)
        dispatch_group_async(group, queue, ^{
            NSError *e = nil;
            NSArray *got = [self browse:@"VLLM" source:@"liked" maxTracks:maxTracks
                                   page:^(NSUInteger n) { @synchronized (lock) { likedCount = n; } report(); } error:&e];
            @synchronized (lock) { liked = got; likedError = e; }
        });
    if (sources & YTMULibrarySourceHistory)
        dispatch_group_async(group, queue, ^{
            NSError *e = nil;
            NSArray *got = [self browse:@"FEmusic_history" source:@"history" maxTracks:MIN(maxTracks, 500)
                                   page:^(NSUInteger n) { @synchronized (lock) { historyCount = n; } report(); } error:&e];
            @synchronized (lock) { history = got; historyError = e; }
        });
    __block NSArray<YTMUTrack *> *replay = nil;
    if (sources & YTMULibrarySourceHistory)
        dispatch_group_async(group, queue, ^{
            NSArray *got = [self replayMix];
            @synchronized (lock) { replay = got; }
        });
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

    // Liked songs first; a liked song that is also in the history gets its plays.
    NSArray<YTMUTrack *> *all;
    @synchronized (lock) {
        all = [self mergeLiked:liked history:history replay:replay];
        if (!all.count) {
            NSError *failed = historyError ?: likedError;
            if (error) *error = failed ?: ITError(@"No songs found in your liked songs or history.");
            return failed ? nil : @[]; // a new channel has none: that isn't a failure
        }
    }
    return all;
}

+ (NSArray<YTMUTrack *> *)mergeLiked:(NSArray<YTMUTrack *> *)liked history:(NSArray<YTMUTrack *> *)history replay:(NSArray<YTMUTrack *> *)replay {
    NSMutableArray<YTMUTrack *> *all = [NSMutableArray array];
    NSMutableDictionary<NSString *, YTMUTrack *> *byId = [NSMutableDictionary dictionary];
    BOOL dated = ![self looksAlphabetical:liked];
    NSUInteger likedPlace = 0;
    for (YTMUTrack *t in liked ?: @[]) {
        if (!t.videoId.length || byId[t.videoId]) continue;
        byId[t.videoId] = t;
        t.likedRank = dated ? ++likedPlace : 0;
        [all addObject:t];
    }
    // History is newest first: where a song first shows up says how lately it was played.
    NSUInteger rank = 0;
    for (YTMUTrack *t in history ?: @[]) {
        if (!t.videoId.length) continue;
        rank++;
        YTMUTrack *have = byId[t.videoId];
        if (have) {
            have.playCount += MAX((NSUInteger)1, t.playCount);
            if (!have.recentRank) have.recentRank = rank;
            continue;
        }
        t.recentRank = rank;
        byId[t.videoId] = t;
        [all addObject:t];
    }
    // YouTube Music's own most played lately, in its order.
    rank = 0;
    for (YTMUTrack *t in replay ?: @[]) {
        if (!t.videoId.length) continue;
        rank++;
        YTMUTrack *have = byId[t.videoId];
        if (have) { if (!have.replayRank) have.replayRank = rank; continue; }
        t.source = @"history";
        t.replayRank = rank;
        byId[t.videoId] = t;
        [all addObject:t];
    }
    return all;
}

+ (BOOL)looksAlphabetical:(NSArray<YTMUTrack *> *)tracks {
    if (tracks.count < 10) return NO;
    NSUInteger inOrder = 0;
    for (NSUInteger i = 1; i < tracks.count; i++)
        if ([tracks[i - 1].title ?: @"" localizedCaseInsensitiveCompare:tracks[i].title ?: @""] != NSOrderedDescending) inOrder++;
    return inOrder >= 0.9 * (tracks.count - 1); // shuffled titles are in order about half the time
}

+ (void)carryLikesInto:(NSArray<YTMUTrack *> *)fresh dates:(NSMutableDictionary<NSString *, NSNumber *> *)dates
               unliked:(NSMutableDictionary<NSString *, NSNumber *> *)unliked now:(NSTimeInterval)now cap:(NSUInteger)cap {
    BOOL first = dates.count == 0;
    NSUInteger known = dates.count;
    NSMutableSet<NSString *> *likedNow = [NSMutableSet set];
    for (YTMUTrack *t in fresh) {
        if (!t.videoId || ![t.source isEqualToString:@"liked"]) continue;
        [likedNow addObject:t.videoId];
        if (!dates[t.videoId]) dates[t.videoId] = @(first ? 0 : now);
        t.likedSince = dates[t.videoId].doubleValue;
        t.unlikedAt = 0;
        [unliked removeObjectForKey:t.videoId];
    }
    BOOL complete = likedNow.count && likedNow.count < cap && likedNow.count >= 0.8 * known;
    if (complete)
        for (NSString *vid in dates.allKeys) if (![likedNow containsObject:vid]) {
            [dates removeObjectForKey:vid];
            if (!unliked[vid]) unliked[vid] = @(now);
        }
    for (NSString *vid in unliked.allKeys) if (now - unliked[vid].doubleValue > 365 * 86400) [unliked removeObjectForKey:vid];
    for (YTMUTrack *t in fresh) if (t.videoId && unliked[t.videoId]) t.unlikedAt = unliked[t.videoId].doubleValue;
}

// The first string under `key` anywhere in node.
static NSString *YTMUFirstString(id node, NSString *key, int depth) {
    if (depth > 12) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id v = node[key];
        if ([v isKindOfClass:[NSString class]] && [v length]) return v;
        for (id child in [node allValues]) { NSString *s = YTMUFirstString(child, key, depth + 1); if (s) return s; }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id child in node) { NSString *s = YTMUFirstString(child, key, depth + 1); if (s) return s; }
    }
    return nil;
}

static NSString *YTMUCardIn(id node, NSString *phrase, int depth);
+ (NSString *)replayPlaylistIdIn:(id)node {
    return YTMUCardIn(node, @"replay", 0);
}

+ (NSArray<NSString *> *)picksPlaylistIdsIn:(id)home {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *phrase in @[@"discover mix", @"supermix"]) {
        NSString *pid = YTMUCardIn(home, phrase, 0);
        if (pid && ![ids containsObject:pid]) [ids addObject:pid];
    }
    return ids;
}

// A home-page card whose title has the phrase ("Replay Mix", "My Replay Mix", "Discover Mix",
// "My Supermix") and its playlist.
static NSString *YTMUCardIn(id node, NSString *phrase, int depth) {
    if (depth > 40) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = node;
        if ([d[@"title"] isKindOfClass:[NSDictionary class]]) {
            NSMutableArray *texts = [NSMutableArray array];
            YTMUCollectTexts(d[@"title"], texts, 0);
            if ([[texts componentsJoinedByString:@" "] rangeOfString:phrase options:NSCaseInsensitiveSearch].location != NSNotFound) {
                NSString *pid = YTMUFirstString(d, @"playlistId", 0);
                if (!pid) {
                    NSString *browse = YTMUFirstString(d, @"browseId", 0);
                    if ([browse hasPrefix:@"VL"]) pid = [browse substringFromIndex:2];
                }
                if (pid.length) return pid;
            }
        }
        for (id child in d.allValues) { NSString *s = YTMUCardIn(child, phrase, depth + 1); if (s) return s; }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id child in node) { NSString *s = YTMUCardIn(child, phrase, depth + 1); if (s) return s; }
    }
    return nil;
}

// YouTube Music's Replay Mix: the songs they've played most lately, in its order, or nil when
// the home page doesn't show one.
+ (NSArray<YTMUTrack *> *)replayMix {
    NSDictionary *home = [self post:@"browse" body:@{@"browseId": @"FEmusic_home"} error:nil];
    NSString *pid = home ? [self replayPlaylistIdIn:home] : nil;
    if (!pid) return nil;
    NSDictionary *json = [self post:@"next" body:@{@"playlistId": pid, @"isAudioOnly": @YES} error:nil];
    if (!json) return nil;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    YTMUWalk(json, @"history", tracks, [NSMutableDictionary dictionary], [NSMutableArray array], 0);
    for (YTMUTrack *t in tracks) t.playCount = 0; // a place in the mix, not a play
    return tracks;
}

+ (NSArray<YTMUTrack *> *)picksForYou {
    static NSArray<YTMUTrack *> *kept; static NSDate *keptAt; static NSString *keptFor; static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    NSString *pass = [self accountPass];
    @synchronized (lock) {
        if (kept && [keptFor isEqualToString:pass] && -[keptAt timeIntervalSinceNow] < 30 * 60) return kept;
    }
    NSDictionary *home = [self post:@"browse" body:@{@"browseId": @"FEmusic_home"} error:nil];
    if (!home) return @[];
    NSMutableArray<YTMUTrack *> *all = [NSMutableArray array];
    NSMutableDictionary<NSString *, YTMUTrack *> *byId = [NSMutableDictionary dictionary];
    for (NSString *pid in [self picksPlaylistIdsIn:home]) {
        NSDictionary *json = [self post:@"next" body:@{@"playlistId": pid, @"isAudioOnly": @YES} error:nil];
        if (!json) continue;
        NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
        YTMUWalk(json, @"discovery", tracks, [NSMutableDictionary dictionary], [NSMutableArray array], 0);
        NSUInteger rank = 0;
        for (YTMUTrack *t in tracks) {
            rank++;
            YTMUTrack *have = byId[t.videoId];
            if (have) { have.pickRank = MIN(have.pickRank, rank); continue; }
            t.playCount = 0; t.pickRank = rank;
            byId[t.videoId] = t;
            [all addObject:t];
        }
    }
    if ([[self accountPass] isEqualToString:pass]) @synchronized (lock) { kept = [all copy]; keptAt = [NSDate date]; keptFor = pass; }
    return all;
}

+ (NSArray<YTMUTrack *> *)upNextFor:(NSString *)videoId error:(NSError **)error {
    if (videoId.length != 11) return @[];
    NSDictionary *json = [self post:@"next" body:@{@"videoId": videoId,
                                                   @"playlistId": [@"RDAMVM" stringByAppendingString:videoId],
                                                   @"isAudioOnly": @YES} error:error];
    if (!json) return nil;
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    YTMUWalk(json, @"discovery", tracks, [NSMutableDictionary dictionary], [NSMutableArray array], 0);
    return tracks;
}

+ (NSArray<YTMUTrack *> *)radioForVideoId:(NSString *)videoId limit:(NSUInteger)limit error:(NSError **)error {
    NSMutableArray<YTMUTrack *> *tracks = [[self upNextFor:videoId error:error] mutableCopy];
    [tracks filterUsingPredicate:[NSPredicate predicateWithFormat:@"videoId != %@", videoId]];
    if (tracks.count > limit) [tracks removeObjectsInRange:NSMakeRange(limit, tracks.count - limit)];
    return tracks;
}

// The "Songs" filter of YouTube Music's search, so results are songs rather
// than albums, artists or playlists.
static NSString *const kSongsOnlyParams = @"EgWKAQIIAWoMEA4QChADEAQQCRAF";
static BOOL gSongsFilterRejected = NO;

+ (NSArray<YTMUTrack *> *)searchSongs:(NSString *)query limit:(NSUInteger)limit error:(NSError **)error {
    if (!query.length) return @[];
    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    if (!gSongsFilterRejected) {
        NSError *e = nil;
        NSDictionary *json = [self post:@"search" body:@{@"query": query, @"params": kSongsOnlyParams} error:&e];
        if (json) {
            // On to the next pages when much more is wanted than one has.
            NSMutableDictionary *seen = [NSMutableDictionary dictionary];
            for (int page = 0; json; page++) {
                NSMutableArray<NSString *> *next = [NSMutableArray array];
                NSUInteger before = tracks.count;
                YTMUWalk(json, @"discovery", tracks, seen, next, 0);
                if (page >= 3 || !next.count || tracks.count == before || tracks.count + 8 >= limit) break;
                json = [self post:@"search" body:@{@"continuation": next[0]} error:nil];
            }
        }
        else if (e.code == 400) gSongsFilterRejected = YES; // this app version doesn't take the filter: search without it
        else { if (error) *error = e; return nil; }
    }
    if (!tracks.count) {
        NSDictionary *json = [self post:@"search" body:@{@"query": query} error:error];
        if (!json) return nil;
        YTMUWalk(json, @"discovery", tracks, [NSMutableDictionary dictionary], [NSMutableArray array], 0);
    }
    if (tracks.count > limit) [tracks removeObjectsInRange:NSMakeRange(limit, tracks.count - limit)];
    return tracks;
}

+ (NSString *)createPlaylistWithTitle:(NSString *)title description:(NSString *)description
                             videoIds:(NSArray<NSString *> *)videoIds privacy:(NSString *)privacy error:(NSError **)error {
    NSDictionary *json = [self post:@"playlist/create" body:@{
        @"title": title ?: @"AI Playlist",
        @"description": description ?: @"",
        @"privacyStatus": [@[@"UNLISTED", @"PUBLIC"] containsObject:privacy ?: @""] ? privacy : @"PRIVATE",
        @"videoIds": videoIds ?: @[]
    } error:error];
    NSString *playlistId = json[@"playlistId"];
    if (![playlistId isKindOfClass:[NSString class]] || !playlistId.length) {
        if (json && error) *error = ITError(@"YouTube Music did not return the new playlist.");
        return nil;
    }
    return playlistId;
}

+ (BOOL)deletePlaylist:(NSString *)playlistId error:(NSError **)error {
    if (!playlistId.length) return NO;
    return [self post:@"playlist/delete" body:@{@"playlistId": playlistId} error:error] != nil;
}

static NSString *YTMUTokenIn(NSDictionary *d) {
    id command = d[@"continuationCommand"], next = d[@"nextContinuationData"];
    id token = [command isKindOfClass:[NSDictionary class]] ? command[@"token"] : [next isKindOfClass:[NSDictionary class]] ? next[@"continuation"] : nil;
    return [token isKindOfClass:[NSString class]] && [token length] ? token : nil;
}

// Where a list goes on.
static void YTMUCollectTokens(id node, NSMutableArray<NSString *> *tokens, int depth) {
    if (depth > 40) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSString *token = YTMUTokenIn(node);
        if (token) [tokens addObject:token];
        for (id v in [node allValues]) YTMUCollectTokens(v, tokens, depth + 1);
    } else if ([node isKindOfClass:[NSArray class]]) for (id v in node) YTMUCollectTokens(v, tokens, depth + 1);
}

// The entries of a list, repeated ones too, and where it goes on.
static void YTMUCollectEntries(id node, NSMutableArray<NSDictionary *> *entries, NSMutableArray<NSString *> *tokens, int depth) {
    if (depth > 40) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSString *token = YTMUTokenIn(node);
        if (token) [tokens addObject:token];
        for (NSString *key in node) {
            id v = node[key];
            if ([key hasSuffix:@"ItemRenderer"] && ![key hasPrefix:@"continuation"] && [v isKindOfClass:[NSDictionary class]]) [entries addObject:v];
            else YTMUCollectEntries(v, entries, tokens, depth + 1);
        }
    } else if ([node isKindOfClass:[NSArray class]]) for (id v in node) YTMUCollectEntries(v, entries, tokens, depth + 1);
}

static NSString *const kPreviewPlaylistKey = @"MXPreviewPlaylistId";
static NSString *const kMadePlaylistsKey = @"MXMadePlaylistIds";

static NSString *YTMULargestPicture(id node, int depth) {
    if (depth > 12) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id thumbs = node[@"thumbnails"];
        if ([thumbs isKindOfClass:[NSArray class]]) {
            NSString *best = nil;
            double width = -1;
            for (NSDictionary *t in thumbs) {
                if (![t isKindOfClass:[NSDictionary class]] || ![t[@"url"] isKindOfClass:[NSString class]]) continue;
                double w = [t[@"width"] respondsToSelector:@selector(doubleValue)] ? [t[@"width"] doubleValue] : 0;
                if (w >= width) { width = w; best = t[@"url"]; }
            }
            if (best.length) return [best hasPrefix:@"//"] ? [@"https:" stringByAppendingString:best] : best;
        }
        for (id v in [node allValues]) { NSString *s = YTMULargestPicture(v, depth + 1); if (s) return s; }
    } else if ([node isKindOfClass:[NSArray class]]) for (id v in node) { NSString *s = YTMULargestPicture(v, depth + 1); if (s) return s; }
    return nil;
}

static void YTMUCollectPlaylists(id node, NSMutableArray *out, NSMutableSet *seen, NSSet *skip, int depth) {
    if (depth > 40) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = node;
        for (NSString *key in d) {
            id v = d[key];
            if ([key hasSuffix:@"ItemRenderer"] && [v isKindOfClass:[NSDictionary class]] && [v[@"title"] isKindOfClass:[NSDictionary class]]) {
                NSMutableArray *texts = [NSMutableArray array];
                YTMUCollectTexts(v[@"title"], texts, 0);
                NSString *title = [[texts componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                NSString *browse = YTMUFirstString(v[@"navigationEndpoint"], @"browseId", 0);
                NSString *pid = [browse hasPrefix:@"VL"] ? [browse substringFromIndex:2] : YTMUFirstString(v, @"playlistId", 0);
                if (title.length && pid.length && ![pid isEqualToString:@"LM"] && ![pid isEqualToString:@"SE"] &&
                    ![skip containsObject:pid] && ![seen containsObject:pid]) {
                    [seen addObject:pid];
                    NSMutableDictionary *list = [@{@"title": title, @"id": pid} mutableCopy];
                    // "62 songs", in the line under it.
                    [texts removeAllObjects];
                    YTMUCollectTexts(v[@"subtitle"], texts, 0);
                    for (NSString *t in texts) {
                        NSRange r = [t rangeOfString:@"^\\s*\\d[\\d.,]* (?:songs?|tracks?)\\b" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
                        if (r.location != NSNotFound) list[@"songs"] = @([[[t substringWithRange:r] componentsSeparatedByCharactersInSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]] componentsJoinedByString:@""].integerValue);
                    }
                    NSString *picture = YTMULargestPicture(v, 0);
                    if (picture) list[@"picture"] = picture;
                    [out addObject:list];
                }
                continue;
            }
            YTMUCollectPlaylists(v, out, seen, skip, depth + 1);
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id v in node) YTMUCollectPlaylists(v, out, seen, skip, depth + 1);
    }
}

+ (NSArray<NSDictionary<NSString *, id> *> *)playlistsIn:(id)page skipping:(NSSet<NSString *> *)skip {
    NSMutableArray *out = [NSMutableArray array];
    YTMUCollectPlaylists(page, out, [NSMutableSet set], skip ?: [NSSet set], 0);
    return out;
}


+ (NSArray<NSDictionary<NSString *, id> *> *)theirPlaylists:(BOOL *)all error:(NSError **)error {
    if (all) *all = NO;
    NSString *preview = [[YTMUAccount shared].place settingFor:kPreviewPlaylistKey];
    NSMutableSet *seen = [NSMutableSet set], *used = [NSMutableSet set], *skip = [NSMutableSet setWithObjects:preview, nil];
    NSMutableArray *out = [NSMutableArray array];
    NSString *token = nil;
    for (int p = 0; p < 20; p++) {
        NSDictionary *reply = [self post:@"browse" body:token ? @{@"continuation": token} : @{@"browseId": @"FEmusic_liked_playlists"} error:p ? NULL : error];
        if (!reply && !p) return nil;
        if (!reply) break;
        YTMUCollectPlaylists(reply, out, seen, skip, 0);
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        YTMUCollectTokens(reply, tokens, 0);
        token = nil;
        for (NSString *t in tokens) if (![used containsObject:t]) { token = t; break; }
        if (!token) { if (all) *all = YES; break; }
        [used addObject:token];
    }
    return [out filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"title != %@", @"Musicx preview"]];
}

// Every entry of a playlist, as far as `most`. own: whether they have ids of their own; the suggestions
// after them have none, and are left out then. whole: a page that couldn't be read is an error.
+ (NSArray<NSDictionary *> *)entriesOf:(NSString *)playlistId most:(NSUInteger)most whole:(BOOL)whole asWebPlayer:(BOOL)web own:(BOOL *)own
                                  page:(void (^)(NSUInteger count))page error:(NSError **)error {
    NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    NSString *token = nil;
    BOOL known = NO;
    while (all.count < most) {
        NSDictionary *reply = [self post:@"browse" body:token ? @{@"continuation": token} : @{@"browseId": [@"VL" stringByAppendingString:playlistId ?: @""]} asWebPlayer:web error:token && !whole ? NULL : error];
        if (!reply && (!token || whole)) return nil;
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array], *owned = [NSMutableArray array];
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        YTMUCollectEntries(reply, entries, tokens, 0);
        for (NSDictionary *e in entries) if (YTMUFirstString(e, @"playlistSetVideoId", 0)) [owned addObject:e];
        if (owned.count) known = YES;
        if (known) entries = owned;
        [all addObjectsFromArray:entries];
        if (page && entries.count) page(all.count);
        token = nil;
        for (NSString *t in tokens) if (![used containsObject:t]) { token = t; break; }
        if (!token || !entries.count) break;
        [used addObject:token];
    }
    if (own) *own = known;
    return all;
}

+ (NSArray<YTMUTrack *> *)songsOfPlaylist:(NSString *)playlistId page:(void (^)(NSUInteger count))page error:(NSError **)error {
    NSArray<NSDictionary *> *entries = [self entriesOf:playlistId most:1000 whole:YES asWebPlayer:NO own:NULL page:page error:error];
    if (!entries) return nil;
    NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
    for (NSDictionary *e in entries) { YTMUTrack *t = YTMUTrackFromRenderer(e, nil); if (t) [songs addObject:t]; }
    return songs;
}

+ (NSArray<NSArray<NSString *> *> *)entriesOfPlaylist:(NSString *)playlistId error:(NSError **)error {
    for (int web = 0; web < 2; web++) {
        BOOL own = NO;
        NSArray<NSDictionary *> *entries = [self entriesOf:playlistId most:6000 whole:YES asWebPlayer:web own:&own page:nil error:error];
        if (!entries) return nil;
        if (!own && entries.count) continue;
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *e in entries) {
            NSString *video = YTMUFindVideoId(e, 0);
            if (video) [out addObject:@[YTMUFirstString(e, @"playlistSetVideoId", 0), video]];
        }
        return out;
    }
    if (error) *error = ITError(@"YouTube Music didn't say which song is which in this playlist, so nothing was changed. Save it as a new playlist instead.");
    return nil;
}

+ (BOOL)editPlaylist:(NSString *)playlistId actions:(NSArray<NSDictionary *> *)actions refused:(BOOL *)refused error:(NSError **)error {
    NSDictionary *reply = [self post:kEditPlaylist body:@{@"playlistId": playlistId ?: @"", @"actions": actions} error:error];
    BOOL done = [reply[@"status"] isEqual:@"STATUS_SUCCEEDED"];
    if (refused) *refused = reply && !done;
    if (reply && !done && error) *error = ITError(@"YouTube Music didn't take the change.");
    return done;
}

+ (void)noteMadePlaylist:(NSString *)playlistId in:(YTMUAccountPlace *)place {
    if (!playlistId.length) return;
    NSMutableArray *made = [([place settingFor:kMadePlaylistsKey] ?: @[]) mutableCopy];
    if (![made containsObject:playlistId]) [made addObject:playlistId];
    if (made.count > 500) [made removeObjectsInRange:NSMakeRange(0, made.count - 500)];
    [place setSetting:made for:kMadePlaylistsKey];
}

+ (NSArray<NSString *> *)madePlaylistsIn:(YTMUAccountPlace *)place {
    id made = [place settingFor:kMadePlaylistsKey];
    return [made isKindOfClass:[NSArray class]] ? made : @[];
}

+ (NSDictionary<NSString *, NSArray<NSString *> *> *)fetchPlaylistLabels {
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    NSDictionary *page = [self post:@"browse" body:@{@"browseId": @"FEmusic_liked_playlists"} error:nil];
    if (!page) return nil;
    NSMutableSet *skip = [NSMutableSet setWithArray:[place settingFor:kMadePlaylistsKey] ?: @[]];
    if ([place settingFor:kPreviewPlaylistKey]) [skip addObject:[place settingFor:kPreviewPlaylistKey]];
    NSArray *lists = [self playlistsIn:page skipping:skip];
    NSMutableDictionary *labels = [NSMutableDictionary dictionary];
    for (NSDictionary *pl in [lists subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, lists.count))]) {
        if ([pl[@"title"] isEqualToString:@"Musicx preview"]) continue;
        NSArray<YTMUTrack *> *songs = [self browse:[@"VL" stringByAppendingString:pl[@"id"]] source:@"playlist" maxTracks:300 page:nil error:nil];
        NSMutableArray *ids = [NSMutableArray array];
        for (YTMUTrack *t in songs) if (t.videoId) [ids addObject:t.videoId];
        if (!ids.count) continue;
        NSString *name = pl[@"title"];
        labels[name] = labels[name] ? [labels[name] arrayByAddingObjectsFromArray:ids] : ids;
    }
    return labels;
}

// Older versions played the studio through a private "Musicx preview" playlist in the
// library. Playing no longer saves anything, so the last one is removed.
+ (void)removeOldPreviewPlaylist {
    NSString *pass = [self accountPass]; // its own account's: another one would only hear "not found"
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    NSString *old = [place settingFor:kPreviewPlaylistKey];
    if (!pass || !old.length) return;
    NSError *error = nil;
    if ([self deletePlaylist:old error:&error] || error.code == 404 || error.code == 400) [place setSetting:nil for:kPreviewPlaylistKey];
}

+ (NSString *)accountPhotoURLIn:(id)reply {
    if ([reply isKindOfClass:[NSArray class]]) {
        for (id x in reply) { NSString *u = [self accountPhotoURLIn:x]; if (u) return u; }
        return nil;
    }
    if (![reply isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *photo = reply[@"accountPhoto"] ?: reply[@"avatar"];
    NSArray *thumbs = [photo isKindOfClass:[NSDictionary class]] ? photo[@"thumbnails"] : nil;
    if ([thumbs isKindOfClass:[NSArray class]]) {
        NSString *best = nil; double bestWidth = -1;
        for (NSDictionary *t in thumbs) {
            if (![t isKindOfClass:[NSDictionary class]] || ![t[@"url"] isKindOfClass:[NSString class]]) continue;
            double width = [t[@"width"] respondsToSelector:@selector(doubleValue)] ? [t[@"width"] doubleValue] : 0;
            if (width >= bestWidth) { bestWidth = width; best = t[@"url"]; } // the largest, else the last
        }
        if (best.length) return [best hasPrefix:@"//"] ? [@"https:" stringByAppendingString:best] : best;
    }
    for (id key in reply) {
        if ([key isEqual:@"accountPhoto"] || [key isEqual:@"avatar"]) continue;
        NSString *u = [self accountPhotoURLIn:reply[key]];
        if (u) return u;
    }
    return nil;
}

+ (NSString *)fetchAccountPhotoURL {
    return [self fetchAccountPhotoURL:NULL];
}

+ (NSString *)fetchAccountPhotoURL:(NSString **)why {
    if (![self hasAuthorization]) { if (why) *why = @"not signed in yet"; return nil; }
    NSError *error = nil;
    NSString *channel;
    @synchronized (gLock) { channel = gPage; }
    if (channel) { // only the list says whose a picture is
        NSDictionary *list = [self post:@"account/accounts_list" body:@{} error:&error];
        BOOL theirs = [[[YTMUAccount idsIn:list] componentsJoinedByString:@" "] rangeOfString:channel].location != NSNotFound;
        NSString *url = theirs ? [self accountPhotoURLIn:[YTMUAccount selectedIn:list]] : nil;
        if (!url && why) *why = [NSString stringWithFormat:@"accounts list %@%@", ReplyNote(list, error), theirs ? @"" : @" (not about this channel)"];
        return url;
    }
    NSDictionary *menu = [self post:@"account/account_menu" body:@{} error:&error];
    NSString *url = [self accountPhotoURLIn:menu];
    if (url) return url;
    NSString *menuNote = ReplyNote(menu, error);
    // The web player's account menu: where ytmusicapi reads the picture.
    error = nil;
    NSDictionary *webMenu = [self post:@"account/account_menu" body:@{} asWebPlayer:YES error:&error];
    url = [self accountPhotoURLIn:webMenu];
    if (url) return url;
    NSString *webNote = ReplyNote(webMenu, error);
    error = nil;
    NSDictionary *list = [self post:@"account/accounts_list" body:@{} error:&error];
    url = [self accountPhotoURLIn:[YTMUAccount selectedIn:list] ?: list]; // none marked: there's only the one
    if (!url && why) *why = [NSString stringWithFormat:@"account menu %@; web menu %@; accounts list %@", menuNote, webNote, ReplyNote(list, error)];
    return url;
}
@end
