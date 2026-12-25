#import "YTMUMixes.h"

static const NSInteger kLeastPercent = 5, kLeastMinutes = 5, kMostMinutes = 120;

static NSString *Trimmed(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }

#pragma mark - Artists

@implementation YTMUBlend {
    NSMutableArray<NSString *> *_names;
    NSMutableArray<NSNumber *> *_percents;
}

+ (NSUInteger)most { return 6; }

- (instancetype)init {
    if ((self = [super init])) { _names = [NSMutableArray array]; _percents = [NSMutableArray array]; }
    return self;
}

- (NSArray<NSString *> *)artists { return [_names copy]; }
- (NSInteger)percentOf:(NSUInteger)index { return index < _percents.count ? _percents[index].integerValue : 0; }

// Splits `rest` over all but one (NSNotFound: over all), each by its size now, none under the least.
- (void)split:(NSInteger)rest except:(NSUInteger)one {
    NSUInteger n = _percents.count;
    double size[8] = {0}, left = rest, sizes = 0;
    BOOL least[8] = {NO};
    if (n > 8) return;
    for (NSUInteger i = 0; i < n; i++) if (i != one) { size[i] = MAX(1, _percents[i].doubleValue); sizes += size[i]; }
    for (BOOL again = YES; again;) {
        again = NO;
        for (NSUInteger i = 0; i < n; i++) {
            if (i == one || least[i] || left * size[i] / sizes >= kLeastPercent) continue;
            least[i] = again = YES;
            left -= kLeastPercent; sizes -= size[i];
            break;
        }
    }
    NSInteger given = 0;
    double over[8] = {0};
    for (NSUInteger i = 0; i < n; i++) {
        if (i == one) continue;
        double exact = least[i] ? kLeastPercent : left * size[i] / sizes;
        NSInteger whole = (NSInteger)floor(exact + 1e-9);
        over[i] = least[i] ? -1 : exact - whole;
        _percents[i] = @(whole);
        given += whole;
    }
    for (; given < rest; given++) { // what rounding left goes to who lost most by it
        NSUInteger most = NSNotFound;
        for (NSUInteger i = 0; i < n; i++) if (i != one && (most == NSNotFound || over[i] > over[most])) most = i;
        if (most == NSNotFound) return;
        _percents[most] = @(_percents[most].integerValue + 1);
        over[most] -= 1;
    }
}

- (BOOL)add:(NSString *)artist {
    NSString *name = Trimmed(artist);
    if (!name.length || _names.count >= YTMUBlend.most) return NO;
    for (NSString *n in _names) if ([n caseInsensitiveCompare:name] == NSOrderedSame) return NO;
    [_names addObject:name];
    NSInteger mine = lround(100.0 / _names.count);
    [_percents addObject:@(mine)];
    if (_names.count > 1) [self split:100 - mine except:_names.count - 1];
    return YES;
}

- (void)remove:(NSUInteger)index {
    if (index >= _names.count) return;
    [_names removeObjectAtIndex:index];
    [_percents removeObjectAtIndex:index];
    if (_names.count) [self split:100 except:NSNotFound];
}

- (void)set:(NSInteger)percent at:(NSUInteger)index {
    NSUInteger n = _names.count;
    if (index >= n || n < 2) return;
    percent = MAX(kLeastPercent, MIN(100 - kLeastPercent * (NSInteger)(n - 1), percent));
    _percents[index] = @(percent);
    [self split:100 - percent except:index];
}

- (NSString *)title {
    if (_names.count <= 3) return [_names componentsJoinedByString:@" + "];
    return [NSString stringWithFormat:@"%@, %@ + %lu more", _names[0], _names[1], (unsigned long)_names.count - 2];
}

- (YTMUVibeQuery *)over:(YTMUVibeQuery *)said {
    YTMUVibeQuery *q = [said copy];
    if (!_names.count) return q;
    NSString *who = _names.count == 1 ? _names[0] : [NSString stringWithFormat:@"%@ and %@", [[_names subarrayWithRange:NSMakeRange(0, _names.count - 1)] componentsJoinedByString:@", "], _names.lastObject];
    NSString *words = Trimmed(q.said);
    q.prompt = [NSString stringWithFormat:@"songs by %@%@%@", who, self.others ? @" and artists like them" : @"", words.length ? [@", " stringByAppendingString:words] : @""];
    q.vibeText = words.length ? words : q.prompt;
    q.typed = nil;
    double theirs = self.others ? 2.0 / 3 : 1;
    NSMutableArray *shares = [NSMutableArray array];
    for (NSUInteger i = 0; i < _names.count; i++)
        [shares addObject:@{@"share": @(theirs * _percents[i].doubleValue / 100), @"text": _names[i], @"artists": @[_names[i]]}];
    if (self.others) {
        [shares addObject:@{@"share": @(1 - theirs), @"text": @"artists like them", @"exclude_artists": [_names copy]}];
        q.seeds = _names;
    }
    q.artists = self.others ? @[] : _names;
    // One artist on their own is no mix.
    q.shares = shares.count > 1 ? shares : @[];
    return q;
}

@end

#pragma mark - Parts

@interface YTMUMixPart ()
- (NSString *)said;
@end

@implementation YTMUMixPart
+ (instancetype)name:(NSString *)name words:(NSString *)words minutes:(NSInteger)minutes {
    YTMUMixPart *p = [self new];
    p.name = name; p.words = words; p.minutes = minutes;
    return p;
}
- (id)copyWithZone:(NSZone *)zone { return [YTMUMixPart name:self.name words:self.words minutes:self.minutes]; }
// What it's to be like: its words, or its name when there are none ("Cool-down").
- (NSString *)said { return Trimmed(self.words).length ? Trimmed(self.words) : Trimmed(self.name); }
@end

@implementation YTMUPartsMix { NSMutableArray<YTMUMixPart *> *_all; }

+ (NSUInteger)most { return 8; }

- (id)copyWithZone:(NSZone *)zone {
    YTMUPartsMix *m = [YTMUPartsMix new];
    m->_name = _name;
    m->_all = [[NSMutableArray alloc] initWithArray:_all copyItems:YES];
    return m;
}

+ (YTMUPartsMix *)named:(NSString *)name parts:(NSArray<NSArray *> *)parts {
    YTMUPartsMix *m = [self new];
    m->_name = [name copy];
    m->_all = [NSMutableArray array];
    for (NSArray *p in parts) [m->_all addObject:[YTMUMixPart name:p[0] words:p[1] minutes:[p[2] integerValue]]];
    return m;
}

+ (NSArray<YTMUPartsMix *> *)ready {
    return @[[self named:@"Night out" parts:@[@[@"Warm-up", @"easy and warm", @10], @[@"Peak", @"go crazy, party songs", @25], @[@"Cool-down", @"slow and chill", @10]]],
             [self named:@"Workout" parts:@[@[@"Warm-up", @"upbeat, not too fast", @10], @[@"Push", @"high energy workout songs", @30], @[@"Stretch", @"calm and slow", @10]]],
             [self named:@"Dinner" parts:@[@[@"Arriving", @"warm and easy", @20], @[@"Dinner", @"soft and mellow", @60], @[@"Afterwards", @"happy, danceable", @40]]],
             [self named:@"Focus" parts:@[@[@"Settle in", @"calm", @10], @[@"Focus", @"instrumental music to focus", @40], @[@"Break", @"happy and upbeat", @10]]],
             [self named:@"Wind down" parts:@[@[@"Evening", @"relaxed", @20], @[@"Quieter", @"slow and calm", @20], @[@"Sleep", @"quiet songs to fall asleep", @20]]]];
}

- (NSArray<YTMUMixPart *> *)parts { return [_all copy]; }
- (NSInteger)minutes {
    NSInteger sum = 0;
    for (YTMUMixPart *p in _all) sum += p.minutes;
    return sum;
}

- (void)longer:(NSInteger)minutes at:(NSUInteger)index {
    if (index < _all.count) _all[index].minutes = MAX(kLeastMinutes, MIN(kMostMinutes, _all[index].minutes + minutes));
}
- (BOOL)add:(YTMUMixPart *)part {
    if (_all.count >= YTMUPartsMix.most) return NO;
    [_all addObject:[part copy]];
    _name = nil; // no longer the one it was
    return YES;
}
- (void)remove:(NSUInteger)index {
    if (_all.count <= 2 || index >= _all.count) return;
    [_all removeObjectAtIndex:index];
    _name = nil;
}
- (void)move:(NSUInteger)from to:(NSUInteger)to {
    if (from >= _all.count || to >= _all.count || from == to) return;
    YTMUMixPart *p = _all[from];
    [_all removeObjectAtIndex:from];
    [_all insertObject:p atIndex:to];
}
- (void)put:(YTMUMixPart *)part at:(NSUInteger)index {
    if (index >= _all.count) return;
    if (![_all[index].said isEqualToString:part.said]) _name = nil;
    _all[index] = [part copy];
}

- (NSArray<YTMUVibeQuery *> *)readAll:(YTMUVibeQuery *(^)(NSString *))read {
    NSArray<YTMUMixPart *> *parts = self.parts;
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < parts.count; i++) [out addObject:[NSNull null]];
    dispatch_group_t group = dispatch_group_create();
    for (NSUInteger i = 0; i < parts.count; i++) dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUVibeQuery *q = read([parts[i] said]) ?: [YTMUVibeQuery defaultQuery];
        @synchronized (out) { out[i] = q; }
    });
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    return out;
}

- (YTMUVibeQuery *)reading:(YTMUVibeQuery *(^)(NSString *words))read {
    NSArray<YTMUVibeQuery *> *said = [self readAll:read];
    YTMUVibeQuery *q = [read(@"") copy] ?: [YTMUVibeQuery defaultQuery];
    NSDictionary *none = [[YTMUVibeQuery defaultQuery] dictionaryValue];
    NSMutableArray *stages = [NSMutableArray array], *words = [NSMutableArray array];
    double total = MAX((NSInteger)1, self.minutes);
    NSUInteger sources = 0;
    for (NSUInteger i = 0; i < _all.count; i++) {
        NSDictionary *d = [said[i] dictionaryValue];
        NSMutableDictionary *s = [NSMutableDictionary dictionary];
        for (NSString *k in YTMUVibeQuery.partKeys) if (d[k] && ![d[k] isEqual:none[k]]) s[k] = d[k];
        s[@"text"] = [_all[i] said];
        if (Trimmed(_all[i].name).length) s[@"name"] = Trimmed(_all[i].name);
        s[@"share"] = @(_all[i].minutes / total);
        s[@"minutes"] = @(_all[i].minutes);
        [stages addObject:s];
        [words addObject:[NSString stringWithFormat:@"%@%@ for %ld minutes", i ? @"then " : @"start ", [_all[i] said], (long)_all[i].minutes]];
        sources |= said[i].sources;
    }
    q.stages = stages;
    q.minutes = self.minutes;
    q.sources |= sources;
    q.prompt = q.vibeText = [words componentsJoinedByString:@", "];
    return q;
}

- (NSArray<NSNumber *> *)energies:(YTMUVibeQuery *(^)(NSString *words))read {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUVibeQuery *q in [self readAll:read]) [out addObject:@(q.energy >= 0 ? q.energy : q.maxEnergy >= 0 ? q.maxEnergy * 0.8 : 0.5)];
    return out;
}

@end
