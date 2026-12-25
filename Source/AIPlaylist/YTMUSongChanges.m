#import "YTMUSongChanges.h"
#import "../Musicx/MXPrefs.h"

static const NSUInteger kLast = 8;
static const NSUInteger kMostPairs = 1000;
enum { kMixWrong = 1, kFadeWrong = 2 };

@interface YTMUSongChange ()
@property (nonatomic, copy, readwrite) NSString *names, *how;
@property (nonatomic, readwrite) BOOL wrong;
@property (nonatomic, copy) NSString *pair;
@property (nonatomic) YTMUChangeKind kind;
@end

@implementation YTMUSongChange
- (NSString *)next {
    if (!self.wrong) return nil;
    return self.kind == YTMUChangeFade ? @"Next time: left alone" : @"Next time: a short fade";
}
@end

@interface YTMUSongChanges ()
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *pairs; // "from to" -> what sounded wrong
@property (nonatomic, strong) NSMutableArray<NSString *> *order; // the oldest first
@property (nonatomic, strong) NSMutableArray<YTMUSongChange *> *heard;
@end

@implementation YTMUSongChanges

+ (instancetype)shared {
    static YTMUSongChanges *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                         stringByAppendingPathComponent:@"YTMUAIPlaylist"];
        s = [[YTMUSongChanges alloc] initWithPath:[dir stringByAppendingPathComponent:@"wrongchanges.plist"]];
    });
    return s;
}

static NSString *PairOf(NSString *from, NSString *to) { return from.length && to.length ? [NSString stringWithFormat:@"%@ %@", from, to] : nil; }

- (instancetype)initWithPath:(NSString *)path {
    if (!(self = [super init])) return nil;
    _path = [path copy];
    _pairs = [NSMutableDictionary dictionary];
    _order = [NSMutableArray array];
    _heard = [NSMutableArray array];
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    id root = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    NSArray *kept = [root isKindOfClass:[NSDictionary class]] ? root[@"pairs"] : nil;
    for (NSArray *p in [kept isKindOfClass:[NSArray class]] ? kept : @[]) {
        if (![p isKindOfClass:[NSArray class]] || p.count < 2 || ![p[0] isKindOfClass:[NSString class]] || ![p[1] isKindOfClass:[NSNumber class]] || _pairs[p[0]]) continue;
        _pairs[p[0]] = p[1];
        [_order addObject:p[0]];
    }
    return self;
}

- (void)save { // called locked
    NSMutableArray *kept = [NSMutableArray array];
    for (NSString *pair in _order) [kept addObject:@[pair, _pairs[pair]]];
    [[NSPropertyListSerialization dataWithPropertyList:@{@"pairs": kept} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:_path atomically:YES];
}

#pragma mark - Chosen

- (YTMUMixLength)length {
    NSInteger n = MXPrefInteger(MXMixLengthKey, YTMUMixNormal);
    return n == YTMUMixShort || n == YTMUMixLong ? n : YTMUMixNormal;
}
- (void)setLength:(YTMUMixLength)length { MXSetPrefInteger(MXMixLengthKey, length); }
- (BOOL)alwaysShort { return MXPrefBool(MXNeverMixKey); }
- (void)setAlwaysShort:(BOOL)on { MXSetPrefBool(MXNeverMixKey, on); }
- (BOOL)keepsSilence { return MXPrefBool(MXKeepSilenceKey); }
- (void)setKeepsSilence:(BOOL)on { MXSetPrefBool(MXKeepSilenceKey, on); }

+ (double)secondsOf:(YTMUMixLength)length { return length == YTMUMixShort ? 5 : length == YTMUMixLong ? 12 : MX_MIX_SECONDS; }

- (NSString *)summary {
    return self.alwaysShort ? @"Always a short fade" : [NSString stringWithFormat:@"On the beat, about %.0f seconds", [YTMUSongChanges secondsOf:self.length]];
}

- (NSInteger)wrongFrom:(NSString *)from to:(NSString *)to {
    NSString *pair = PairOf(from, to);
    @synchronized (self) { return pair ? _pairs[pair].integerValue : 0; }
}

- (void)choose:(mx_change_facts *)facts from:(NSString *)from to:(NSString *)to {
    NSInteger wrong = [self wrongFrom:from to:to];
    facts->mix_seconds = [YTMUSongChanges secondsOf:self.length];
    facts->no_mix = self.alwaysShort ? 2 : wrong & kMixWrong ? 1 : 0;
    facts->no_echo = wrong & kMixWrong ? 1 : 0;
    facts->alone = wrong & kFadeWrong ? 1 : 0;
    facts->keep_silence = self.keepsSilence;
}

- (NSString *)whyNoMixFrom:(NSString *)from to:(NSString *)to {
    if ([self wrongFrom:from to:to] & kMixWrong) return @"the mix sounded wrong to you";
    return self.alwaysShort ? @"as you chose" : nil;
}

#pragma mark - The last few

- (void)changedFrom:(NSString *)from named:(NSString *)name to:(NSString *)to named:(NSString *)next
                how:(YTMUChangeKind)kind seconds:(double)seconds why:(NSString *)why {
    NSString *pair = PairOf(from, to);
    if (!pair || (!name.length && !next.length)) return;
    YTMUSongChange *c = [YTMUSongChange new];
    c.pair = pair;
    c.kind = kind;
    c.names = [from isEqualToString:to] ? [NSString stringWithFormat:@"%@, again", name ?: next]
        : [NSString stringWithFormat:@"%@ to %@", name.length ? name : @"A song", next.length ? next : @"the next song"];
    c.how = kind == YTMUChangeMix ? [NSString stringWithFormat:@"On the beat, %.0f seconds", seconds]
        : kind == YTMUChangeEcho ? @"Beat to beat, over its echo"
        : why.length ? [@"Short fade, " stringByAppendingString:why] : @"Short fade";
    @synchronized (self) {
        [_heard insertObject:c atIndex:0];
        if (_heard.count > kLast) [_heard removeLastObject];
    }
}

- (NSArray<YTMUSongChange *> *)last { @synchronized (self) { return [_heard copy]; } }
- (void)forgetLast { @synchronized (self) { [_heard removeAllObjects]; } }

- (void)set:(YTMUSongChange *)change wrong:(BOOL)wrong {
    if (!change.pair) return;
    NSInteger bit = change.kind == YTMUChangeFade ? kFadeWrong : kMixWrong;
    @synchronized (self) {
        change.wrong = wrong;
        NSInteger was = _pairs[change.pair].integerValue, now = wrong ? was | bit : was & ~bit;
        if (now == was) return;
        [_order removeObject:change.pair];
        if (now) {
            _pairs[change.pair] = @(now);
            [_order addObject:change.pair];
        } else [_pairs removeObjectForKey:change.pair];
        while (_order.count > kMostPairs) {
            [_pairs removeObjectForKey:_order.firstObject];
            [_order removeObjectAtIndex:0];
        }
        [self save];
    }
}

- (NSUInteger)wrongPairs { @synchronized (self) { return _pairs.count; } }

- (void)forgetWrongPairs {
    @synchronized (self) {
        [_pairs removeAllObjects];
        [_order removeAllObjects];
        for (YTMUSongChange *c in _heard) c.wrong = NO;
        [self save];
    }
}

@end
