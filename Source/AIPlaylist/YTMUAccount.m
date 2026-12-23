#import "YTMUAccount.h"
#import <CommonCrypto/CommonDigest.h>

NSString *const YTMUAccountDidChangeNotification = @"YTMUAccountDidChangeNotification";

@interface YTMUAccountPlace ()
@property (nonatomic, copy) NSString *folder; // with everything of Musicx's
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *objects;
@end

@implementation YTMUAccountPlace

- (instancetype)initWithName:(NSString *)name folder:(NSString *)folder {
    if ((self = [super init])) {
        _name = [name copy];
        _folder = [folder copy];
        _objects = [NSMutableDictionary dictionary];
        if (name) [[NSFileManager defaultManager] createDirectoryAtPath:[folder stringByAppendingPathComponent:name]
                                            withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return self;
}

- (NSString *)pathFor:(NSString *)file {
    return self.name ? [[self.folder stringByAppendingPathComponent:self.name] stringByAppendingPathComponent:file] : nil;
}

- (NSString *)keyFor:(NSString *)key {
    return self.name.length ? [NSString stringWithFormat:@"%@.%@", key, self.name.lastPathComponent] : key;
}

- (id)settingFor:(NSString *)key {
    return self.name ? [[NSUserDefaults standardUserDefaults] objectForKey:[self keyFor:key]] : nil;
}

- (void)setSetting:(id)value for:(NSString *)key {
    if (!self.name) return;
    if (value) [[NSUserDefaults standardUserDefaults] setObject:value forKey:[self keyFor:key]];
    else [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self keyFor:key]];
}

- (id)personal:(Class)cls {
    NSString *key = NSStringFromClass(cls);
    @synchronized (self) {
        id have = self.objects[key];
        if (!have) {
            have = [[cls alloc] initWithPlace:self];
            if (have) self.objects[key] = have;
        }
        return have;
    }
}

- (NSArray *)everything {
    @synchronized (self) { return self.objects.allValues; }
}

@end

typedef NS_ENUM(NSInteger, YTMUSignInState) {
    YTMUSignInUnseen, YTMUSignInChecking, YTMUSignInConfirmed, YTMUSignInNoAnswer, YTMUSignInCantTell, YTMUSignInOut,
};

static NSMutableArray<Class> *sAlwaysTold;

@interface YTMUAccount ()
@property (atomic, strong) YTMUAccountPlace *place;
@end

@implementation YTMUAccount {
    NSCondition *_lock;                 // guards everything below
    NSString *_folder, *_salt, *_last;
    NSMutableArray<NSDictionary *> *_accounts; // @{@"name", @"ids": scrambled, @"seen"}
    NSMutableDictionary<NSString *, YTMUAccountPlace *> *_places;
    YTMUSignInState _state;
    NSUInteger _check, _switches;
}

+ (instancetype)shared {
    static YTMUAccount *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[YTMUAccount alloc] initWithFolder:[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                                                 stringByAppendingPathComponent:@"YTMUAIPlaylist"]];
    });
    return s;
}

+ (void)alwaysTell:(Class)cls {
    @synchronized ([YTMUAccount class]) {
        if (!sAlwaysTold) sAlwaysTold = [NSMutableArray array];
        [sAlwaysTold addObject:cls];
    }
}

- (instancetype)initWithFolder:(NSString *)folder {
    if ((self = [super init])) {
        _lock = [NSCondition new];
        _folder = [folder copy];
        _places = [NSMutableDictionary dictionary];
        [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:[self listPath]];
        _accounts = [NSMutableArray array];
        for (NSDictionary *a in [saved[@"accounts"] isKindOfClass:[NSArray class]] ? saved[@"accounts"] : @[])
            if ([a isKindOfClass:[NSDictionary class]] && [a[@"name"] isKindOfClass:[NSString class]] && [a[@"ids"] isKindOfClass:[NSArray class]]) [_accounts addObject:a];
        _salt = [saved[@"salt"] isKindOfClass:[NSString class]] ? saved[@"salt"] : [NSUUID UUID].UUIDString;
        _last = [saved[@"last"] isKindOfClass:[NSString class]] ? saved[@"last"] : @"";
        _place = [self placeNamed:_last];
    }
    return self;
}

- (NSString *)listPath { return [_folder stringByAppendingPathComponent:@"accounts.plist"]; }

- (YTMUAccountPlace *)placeNamed:(NSString *)name {
    YTMUAccountPlace *p = _places[name];
    if (!p) _places[name] = p = [[YTMUAccountPlace alloc] initWithName:name folder:_folder];
    return p;
}

#pragma mark - Who a reply is for

static id Find(id node, NSString *key, int depth) {
    if (depth > 14) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id v = node[key];
        if ([v isKindOfClass:[NSString class]] && [v length]) return v;
        for (id k in node) { id f = Find(node[k], key, depth + 1); if (f) return f; }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id x in node) { id f = Find(x, key, depth + 1); if (f) return f; }
    }
    return nil;
}

static NSDictionary *SelectedIn(id node, int depth) {
    if (depth > 20) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        id on = node[@"isSelected"];
        if ([on isKindOfClass:[NSNumber class]] && [on boolValue]) return node;
        for (id k in node) { NSDictionary *f = SelectedIn(node[k], depth + 1); if (f) return f; }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id x in node) { NSDictionary *f = SelectedIn(x, depth + 1); if (f) return f; }
    }
    return nil;
}

+ (NSDictionary *)selectedIn:(NSDictionary *)reply { return SelectedIn(reply, 0); }

+ (NSArray<NSString *> *)idsIn:(NSDictionary *)reply {
    if (![reply isKindOfClass:[NSDictionary class]]) return @[];
    NSString *sync = Find(reply[@"responseContext"], @"datasyncId", 0);
    if (sync) return @[[@"sync:" stringByAppendingString:sync]];
    // The accounts list says who's selected, and what each one's ids are.
    NSDictionary *selected = SelectedIn(reply, 0);
    NSMutableArray *ids = [NSMutableArray array];
    sync = Find(selected, @"datasyncIdToken", 0);
    if (sync) [ids addObject:[@"sync:" stringByAppendingString:sync]];
    NSString *user = Find(selected, @"obfuscatedGaiaId", 0);
    if (user) [ids addObject:[NSString stringWithFormat:@"user:%@||%@", Find(selected, @"pageId", 0) ?: @"", user]];
    return ids;
}

#pragma mark - Sign-ins

- (NSString *)scrambled:(NSString *)text {
    NSData *d = [[NSString stringWithFormat:@"%@:%@", _salt, text] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, out);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < 8; i++) [hex appendFormat:@"%02x", out[i]];
    return hex;
}

- (NSUInteger)indexOf:(NSString *)scrambled {
    return [_accounts indexOfObjectPassingTest:^BOOL(NSDictionary *a, NSUInteger i, BOOL *stop) { return [a[@"ids"] containsObject:scrambled]; }];
}

// The name of the account with these ids, put on the list when it's new. Called locked.
- (NSString *)nameFor:(NSArray<NSString *> *)ids {
    // A channel's "sync" id decides by itself: channels of one Google account share the rest.
    BOOL hasSync = [ids.firstObject hasPrefix:@"sync:"];
    NSMutableArray<NSString *> *mine = [NSMutableArray array];
    for (NSString *i in ids) [mine addObject:[self scrambled:i]];
    NSUInteger at = [self indexOf:mine.firstObject];
    // Known until now only by the user id: the same account, unless it has another "sync" id.
    if (at == NSNotFound && hasSync && mine.count > 1) {
        NSUInteger by = [self indexOf:mine[1]];
        if (by != NSNotFound && ![_accounts[by][@"sync"] boolValue]) at = by;
    }
    NSMutableDictionary *a;
    if (at == NSNotFound) {
        a = [@{@"name": _accounts.count ? [@"accounts/" stringByAppendingString:mine.firstObject] : @"", @"ids": @[]} mutableCopy];
        at = _accounts.count;
        [_accounts addObject:a];
    } else a = [_accounts[at] mutableCopy];
    NSMutableArray *all = [a[@"ids"] mutableCopy];
    for (NSString *i in mine) if ([self indexOf:i] == NSNotFound) [all addObject:i];
    a[@"ids"] = all;
    a[@"seen"] = [NSDate date];
    if (hasSync) a[@"sync"] = @YES;
    _accounts[at] = a;
    return a[@"name"];
}

- (NSUInteger)signInChanged {
    [_lock lock];
    _state = YTMUSignInChecking;
    NSUInteger check = ++_check;
    [_lock unlock];
    return check;
}

- (void)settle:(YTMUSignInState)state check:(NSUInteger)check {
    [_lock lock];
    if (check == _check && _state != YTMUSignInOut) _state = state;
    [_lock broadcast];
    [_lock unlock];
}

- (BOOL)isLatest:(NSUInteger)check { [_lock lock]; BOOL is = check == _check; [_lock unlock]; return is; }
- (void)cantTell:(NSUInteger)check { [self settle:YTMUSignInCantTell check:check]; }
- (void)noAnswer:(NSUInteger)check { [self settle:YTMUSignInNoAnswer check:check]; }

- (BOOL)confirm:(NSArray<NSString *> *)ids check:(NSUInteger)check {
    if (!ids.count) { [self cantTell:check]; return NO; }
    [_lock lock];
    if (check != _check || _state == YTMUSignInOut) { [_lock unlock]; return NO; }
    NSString *name = [self nameFor:ids];
    _last = name;
    [@{@"salt": _salt, @"last": _last, @"accounts": _accounts} writeToFile:[self listPath] atomically:YES];
    YTMUAccountPlace *before = self.place, *now = [self placeNamed:name];
    BOOL other = now != before;
    [_lock unlock];

    // What was kept while it wasn't known whose it was goes to the right account first. Not
    // under the lock: they may ask who's signed in.
    NSArray<Class> *always;
    @synchronized ([YTMUAccount class]) { always = [sAlwaysTold copy]; }
    if (before.name) for (Class c in always) [before personal:c];
    for (id p in [before everything])
        if ([p respondsToSelector:@selector(accountConfirmed:)]) [p accountConfirmed:now];

    [_lock lock];
    BOOL still = check == _check && _state != YTMUSignInOut;
    if (still) {
        _state = YTMUSignInConfirmed;
        if (other) { self.place = now; _switches++; }
    }
    [_lock broadcast];
    [_lock unlock];
    if (still && other) [self left:before];
    return still && other;
}

- (void)signedOut {
    [_lock lock];
    if (_state == YTMUSignInOut) { [_lock unlock]; return; }
    _state = YTMUSignInOut;
    _check++;
    _switches++;
    YTMUAccountPlace *before = self.place;
    self.place = [[YTMUAccountPlace alloc] initWithName:nil folder:nil];
    [_lock broadcast];
    [_lock unlock];
    [self left:before];
}

- (void)left:(YTMUAccountPlace *)place {
    for (id p in [place everything]) if ([p respondsToSelector:@selector(accountLeft)]) [p accountLeft];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAccountDidChangeNotification object:self];
    });
}

#pragma mark - Asking

- (YTMUSignInState)state { [_lock lock]; YTMUSignInState s = _state; [_lock unlock]; return s; }
- (BOOL)confirmed { return self.state == YTMUSignInConfirmed; }
- (BOOL)isChecking { return self.state == YTMUSignInChecking; }
- (BOOL)isSignedOut { return self.state == YTMUSignInOut; }
- (BOOL)cannotTell { return self.state == YTMUSignInCantTell; }
- (BOOL)wantsCheck { YTMUSignInState s = self.state; return s == YTMUSignInUnseen || s == YTMUSignInNoAnswer; }
- (NSUInteger)known { [_lock lock]; NSUInteger n = _accounts.count; [_lock unlock]; return n; }
- (NSUInteger)switches { [_lock lock]; NSUInteger n = _switches; [_lock unlock]; return n; }

- (NSString *)passWithin:(NSTimeInterval)seconds {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [_lock lock];
    while (_state == YTMUSignInChecking && [_lock waitUntilDate:until]) {}
    NSString *pass = nil;
    if (_state == YTMUSignInConfirmed) pass = [NSString stringWithFormat:@"%@#%lu", self.place.name, (unsigned long)_switches];
    else if (_state == YTMUSignInCantTell && !_accounts.count) pass = @"?#0"; // never told apart on this phone: as before there were accounts
    [_lock unlock];
    return pass;
}

@end
