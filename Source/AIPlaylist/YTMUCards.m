#import "YTMUCards.h"
#import "YTMUListenLog.h"
#import "YTMUPlaylistEngine.h"

static const NSUInteger kGivenCards = 60, kGivenTimes = 3; // whose songs are remembered, and how often
static const NSUInteger kCounted = 400;     // cards whose taps and showings are remembered
static const NSUInteger kTurns = 3;         // of "new ones", whose cards don't come back yet
static const NSTimeInterval kTurn = 3 * 86400;
static const NSUInteger kLongName = 60;

static NSArray *ArrayIn(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }

static NSMutableArray<YTMUCard *> *CardsIn(id v) {
    NSMutableArray *out = [NSMutableArray array];
    for (id d in ArrayIn(v)) { YTMUCard *c = [YTMUCard cardWithDictionary:d]; if (c) [out addObject:c]; }
    return out;
}

static YTMUCard *Find(YTMUCard *card, NSArray<YTMUCard *> *among) {
    for (YTMUCard *c in among) if ([c.key isEqualToString:card.key]) return c;
    return nil;
}

static void Out(YTMUCard *card, NSMutableArray<YTMUCard *> *of) {
    YTMUCard *c = Find(card, of);
    if (c) [of removeObject:c];
}

// How often, by key, the one counted last at the end: @[key, number].
static NSMutableArray<NSArray *> *CountsIn(id v) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *p in ArrayIn(v)) if ([p isKindOfClass:[NSArray class]] && p.count == 2 && [p[0] isKindOfClass:[NSString class]] && [p[1] isKindOfClass:[NSNumber class]]) [out addObject:p];
    return out;
}
static void Count(NSString *key, NSMutableArray<NSArray *> *counts) {
    NSUInteger was = 0;
    for (NSUInteger i = 0; i < counts.count; i++) if ([counts[i][0] isEqualToString:key]) { was = [counts[i][1] unsignedIntegerValue]; [counts removeObjectAtIndex:i]; break; }
    [counts addObject:@[key, @(was + 1)]];
    if (counts.count > kCounted) [counts removeObjectAtIndex:0];
}
static NSDictionary<NSString *, NSNumber *> *ByKey(NSArray<NSArray *> *counts) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSArray *p in counts) d[p[0]] = p[1];
    return d;
}

@interface YTMUCards ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@end

static double Day(NSTimeInterval at) { return floor((at + [[NSTimeZone localTimeZone] secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:at]]) / 86400); }

@implementation YTMUCards {
    BOOL _onScreen;
    NSArray<YTMUCardRow *> *_worked;               // the last ones worked out, all of them
    NSString *_state;                              // what they were worked out from; nil: again
    NSTimeInterval _at;
    NSMutableArray<YTMUCard *> *_kept, *_hidden, *_less;
    NSMutableArray<NSArray *> *_taps, *_showings;  // @[key, number]
    NSMutableArray<NSDictionary *> *_turns;        // each "new ones": when, and the cards there were
    NSMutableSet<NSString *> *_gone;               // fewer like those: not shown until worked out again
    NSArray<YTMUCardRow *> *_newer;                // worked out while the others are on the screen
    NSMutableSet<NSString *> *_newerGone;          // of `_gone`, those said since then
    BOOL _asked;                                   // they asked for new ones: those come at once
    NSMutableArray<NSDictionary *> *_given;        // key and lists, the one used last at the end
    NSDictionary *_halfway;                        // key, at, query
}

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        NSString *path = [self path];
        NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
        NSDictionary *d = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![d isKindOfClass:[NSDictionary class]]) {
            if (data) { // put aside, not written over
                NSString *aside = [path stringByAppendingString:@".broken"];
                [[NSFileManager defaultManager] removeItemAtPath:aside error:nil];
                [[NSFileManager defaultManager] moveItemAtPath:path toPath:aside error:nil];
            }
            d = @{};
        }
        _kept = CardsIn(d[@"kept"]); _hidden = CardsIn(d[@"hidden"]); _less = CardsIn(d[@"less"]);
        _taps = CountsIn(d[@"taps"]); _showings = CountsIn(d[@"showings"]);
        _turns = [NSMutableArray array]; _gone = [NSMutableSet set]; _newerGone = [NSMutableSet set];
        for (NSDictionary *t in ArrayIn(d[@"turns"])) {
            if (![t isKindOfClass:[NSDictionary class]] || ![t[@"at"] isKindOfClass:[NSNumber class]]) continue;
            NSMutableArray *keys = [NSMutableArray array];
            for (id k in ArrayIn(t[@"keys"])) if ([k isKindOfClass:[NSString class]]) [keys addObject:k];
            [_turns addObject:@{@"at": t[@"at"], @"keys": keys}];
        }
        for (id k in ArrayIn(d[@"gone"])) if ([k isKindOfClass:[NSString class]]) [_gone addObject:k];
        _given = [NSMutableArray array];
        for (NSDictionary *g in ArrayIn(d[@"given"])) {
            if (![g isKindOfClass:[NSDictionary class]] || ![g[@"key"] isKindOfClass:[NSString class]]) continue;
            NSMutableArray *lists = [NSMutableArray array];
            for (NSArray *l in ArrayIn(g[@"lists"])) {
                NSMutableArray *ids = [NSMutableArray array];
                for (id v in ArrayIn(l)) if ([v isKindOfClass:[NSString class]]) [ids addObject:v];
                if (ids.count) [lists addObject:ids];
            }
            if (lists.count) [_given addObject:@{@"key": g[@"key"], @"lists": lists}];
        }
        NSDictionary *h = d[@"halfway"];
        if ([h isKindOfClass:[NSDictionary class]] && [h[@"at"] isKindOfClass:[NSNumber class]] && [h[@"key"] isKindOfClass:[NSString class]] && [h[@"query"] isKindOfClass:[NSDictionary class]]) _halfway = h;
        NSMutableArray<YTMUCardRow *> *rows = [NSMutableArray array];
        for (NSDictionary *r in ArrayIn(d[@"rows"])) {
            if (![r isKindOfClass:[NSDictionary class]] || ![r[@"key"] isKindOfClass:[NSString class]] || ![r[@"name"] isKindOfClass:[NSString class]]) continue;
            NSArray *cards = CardsIn(r[@"cards"]);
            if (cards.count) [rows addObject:[YTMUCardRow row:r[@"key"] name:r[@"name"] cards:cards]];
        }
        if (rows.count) _worked = rows;
        if ([d[@"state"] isKindOfClass:[NSString class]] && [d[@"at"] isKindOfClass:[NSNumber class]]) { _state = d[@"state"]; _at = [d[@"at"] doubleValue]; }
    }
    return self;
}

- (NSString *)path { return [self.place pathFor:@"cards.json"]; }

- (void)save {
    NSString *path = [self path];
    if (!path) return; // signed out
    NSMutableArray *rows = [NSMutableArray array];
    for (YTMUCardRow *r in _newer ?: _worked) [rows addObject:@{@"key": r.key, @"name": r.name, @"cards": [r.cards valueForKey:@"dictionaryValue"]}];
    NSMutableDictionary *d = [@{@"rows": rows, @"kept": [_kept valueForKey:@"dictionaryValue"], @"hidden": [_hidden valueForKey:@"dictionaryValue"],
                                @"less": [_less valueForKey:@"dictionaryValue"], @"taps": _taps, @"showings": _showings, @"turns": _turns, @"gone": (_newer ? _newerGone : _gone).allObjects, @"given": _given} mutableCopy];
    if (_halfway) d[@"halfway"] = _halfway;
    if (_state) { d[@"state"] = _state; d[@"at"] = @(_at); }
    [[NSJSONSerialization dataWithJSONObject:d options:0 error:nil] writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

#pragma mark - The rows

- (NSArray<YTMUCardRow *> *)rows {
    @synchronized (self) {
        NSMutableArray<YTMUCardRow *> *out = [NSMutableArray array];
        if (_kept.count) [out addObject:[YTMUCardRow row:@"kept" name:@"Your cards" cards:_kept]];
        for (YTMUCardRow *r in _worked) {
            NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
            for (YTMUCard *c in r.cards) if (!Find(c, _kept) && !Find(c, _hidden) && ![_gone containsObject:c.key]) [cards addObject:c];
            if (cards.count) [out addObject:[YTMUCardRow row:r.key name:r.name cards:cards]];
        }
        return out.count || _worked ? out : nil;
    }
}

- (BOOL)isDue:(NSString *)state at:(NSTimeInterval)now {
    @synchronized (self) {
        return !_state || ![_state isEqualToString:state] || YTMUDayPartAt(_at) != YTMUDayPartAt(now) || fabs(now - _at) > 86400 / 2;
    }
}

- (void)workOut:(NSString *)state at:(NSTimeInterval)now from:(NSArray<YTMUCardRow *> *(^)(YTMUDeckFacts *said))make fits:(YTMUFitting *(^)(YTMUVibeQuery *query))fits {
    YTMUDeckFacts *said = [YTMUDeckFacts new];
    NSArray<YTMUCard *> *kept;
    @synchronized (self) {
        said.now = now;
        NSMutableSet *hidden = [NSMutableSet setWithArray:[_hidden valueForKey:@"key"]], *before = [NSMutableSet set];
        for (YTMUCard *c in _kept) if (!c.start) [hidden addObject:c.key]; // its place goes to another; one of certain songs is brought up to date
        said.hidden = hidden;
        said.less = [_less valueForKey:@"about"];
        if ([YTMUListenLog isEnabled]) { said.taps = ByKey(_taps); said.showings = ByKey(_showings); }
        for (NSDictionary *t in [_turns copy]) {
            if (fabs(now - [t[@"at"] doubleValue]) > kTurn) [_turns removeObject:t];
            else [before addObjectsFromArray:t[@"keys"]];
        }
        said.before = before;
        _state = state; _at = now; // what's said from here on asks for another time
        kept = [_kept copy];
    }
    NSArray<YTMUCardRow *> *rows = make(said) ?: @[];
    NSMutableDictionary<NSString *, YTMUCard *> *today = [NSMutableDictionary dictionary];
    for (YTMUCardRow *r in rows) for (YTMUCard *c in r.cards) today[c.key] = c;
    for (YTMUCard *c in kept) {
        if (c.start || c.fresh) continue;
        YTMUVibeQuery *q = [c query];
        YTMUFitting *f = fits(q);
        today[c.key] = [c counted:q.shares.count > 1 || q.stages.count > 1 ? f.most : f.sure.count];
    }
    @synchronized (self) {
        _newer = rows;
        [_newerGone removeAllObjects];
        if (!_onScreen || !_worked || _asked) [self takeNewer];
        _asked = NO;
        for (NSUInteger i = 0; i < _kept.count; i++) {
            YTMUCard *new = today[_kept[i].key];
            if (new) _kept[i] = [new called:_kept[i].name];
        }
        [self save];
    }
}

- (void)takeNewer {
    if (!_newer) return;
    _worked = _newer; _newer = nil;
    [_gone setSet:_newerGone];
}

- (BOOL)onScreen { @synchronized (self) { return _onScreen; } }
- (void)setOnScreen:(BOOL)on { @synchronized (self) { _onScreen = on; if (!on) [self takeNewer]; } }
- (BOOL)newerWait { @synchronized (self) { return _newer != nil; } }
- (void)showNewer { @synchronized (self) { [self takeNewer]; } }

- (void)newOnes:(NSTimeInterval)now {
    @synchronized (self) {
        if (_newer) { [self takeNewer]; return; }
        _asked = YES;
        NSMutableArray<NSString *> *keys = [NSMutableArray array];
        for (YTMUCardRow *r in _worked) [keys addObjectsFromArray:[r.cards valueForKey:@"key"]];
        [_turns addObject:@{@"at": @(now), @"keys": keys}];
        if (_turns.count > kTurns) [_turns removeObjectAtIndex:0];
        _state = nil;
        [self save];
    }
}

#pragma mark - Kept

- (NSArray<YTMUCard *> *)kept { @synchronized (self) { return [_kept copy]; } }

// Two of one name can't be told apart: the second one gets a number.
- (NSString *)nameFor:(YTMUCard *)card like:(NSString *)name {
    NSString *said = name;
    for (NSUInteger n = 2; ; n++) {
        BOOL taken = NO;
        for (YTMUCard *c in _kept) if (![c.key isEqualToString:card.key] && [c.name caseInsensitiveCompare:said] == NSOrderedSame) taken = YES;
        if (!taken) return said;
        said = [NSString stringWithFormat:@"%@ %lu", name, (unsigned long)n];
    }
}

- (YTMUCard *)keep:(YTMUCard *)card {
    if (!card) return nil;
    @synchronized (self) {
        YTMUCard *mine = [card called:[self nameFor:card like:card.name]];
        Out(card, _hidden); Out(card, _less); Out(card, _kept);
        [_kept insertObject:mine atIndex:0];
        [self save];
        return mine;
    }
}

- (void)letGo:(YTMUCard *)card { @synchronized (self) { Out(card, _kept); [self save]; } }

- (YTMUCard *)rename:(YTMUCard *)card to:(NSString *)name {
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length > kLongName) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:kLongName].location];
    @synchronized (self) {
        YTMUCard *was = Find(card, _kept);
        if (!name.length) return was ?: card;
        if (!was) return [self keep:[card called:name]];
        YTMUCard *mine = [was called:[self nameFor:was like:name]];
        _kept[[_kept indexOfObject:was]] = mine;
        [self save];
        return mine;
    }
}

- (YTMUCard *)change:(YTMUCard *)card to:(YTMUVibeQuery *)query songs:(NSUInteger)count {
    YTMUCard *new = [[YTMUCard cardOf:query name:card.name songs:count] lookingLike:card];
    @synchronized (self) {
        YTMUCard *was = Find(card, _kept);
        if (!was) return [self keep:new];
        new = [new called:was.name];
        if (![new.key isEqualToString:was.key]) Out(new, _kept); // the same as another of theirs: one is enough
        _kept[[_kept indexOfObject:was]] = new;
        [self save];
        return new;
    }
}

#pragma mark - Not these

- (NSArray<YTMUCard *> *)hidden { @synchronized (self) { return [_hidden copy]; } }
- (NSArray<YTMUCard *> *)less { @synchronized (self) { return [_less copy]; } }

- (void)hide:(YTMUCard *)card {
    if (!card) return;
    @synchronized (self) {
        Out(card, _kept); Out(card, _hidden);
        [_hidden insertObject:card atIndex:0];
        [self save];
    }
}

- (void)lessLike:(YTMUCard *)card {
    if (!card) return;
    @synchronized (self) {
        Out(card, _kept); Out(card, _less);
        [_less insertObject:card atIndex:0];
        [_gone addObject:card.key]; [_newerGone addObject:card.key];
        [self save];
    }
}

- (void)bringBack:(YTMUCard *)card {
    if (!card) return;
    @synchronized (self) {
        Out(card, _hidden); Out(card, _less);
        [_gone removeObject:card.key]; [_newerGone removeObject:card.key];
        _state = nil;
        [self save];
    }
}

- (void)bringAllBack {
    @synchronized (self) {
        [_hidden removeAllObjects]; [_less removeAllObjects]; [_gone removeAllObjects]; [_newerGone removeAllObjects];
        _state = nil;
        [self save];
    }
}

#pragma mark - What they gave, and one half changed

- (NSArray<NSArray<NSString *> *> *)given:(NSString *)key {
    @synchronized (self) {
        for (NSDictionary *g in _given) if ([g[@"key"] isEqualToString:key ?: @""]) return g[@"lists"];
        return nil;
    }
}

- (void)gave:(NSArray<NSString *> *)videoIds for:(NSString *)key {
    if (!videoIds.count || !key.length || [YTMUListenLog privateUntil]) return;
    @synchronized (self) {
        NSMutableArray *lists = [NSMutableArray arrayWithObject:[videoIds copy]];
        for (NSUInteger i = 0; i < _given.count; i++) {
            if (![_given[i][@"key"] isEqualToString:key]) continue;
            for (NSArray *l in _given[i][@"lists"]) if (lists.count < kGivenTimes) [lists addObject:l];
            [_given removeObjectAtIndex:i];
            break;
        }
        [_given addObject:@{@"key": key, @"lists": lists}];
        if (_given.count > kGivenCards) [_given removeObjectAtIndex:0];
        [self save];
    }
}

- (void)halfway:(YTMUVibeQuery *)query for:(NSString *)key at:(NSTimeInterval)now {
    @synchronized (self) {
        if (!query && !_halfway) return;
        _halfway = query ? @{@"key": key ?: @"", @"at": @(now), @"query": query.dictionaryValue} : nil;
        [self save];
    }
}

- (YTMUVibeQuery *)halfwayFor:(NSString *)key at:(NSTimeInterval)now {
    @synchronized (self) {
        if (!_halfway || ![_halfway[@"key"] isEqualToString:key ?: @""]) return nil;
        if (Day([_halfway[@"at"] doubleValue]) != Day(now)) return nil;
        return [YTMUVibeQuery queryWithDictionary:_halfway[@"query"]];
    }
}

#pragma mark - What they do with them

- (void)tapped:(YTMUCard *)card {
    if (!card || ![YTMUListenLog isRecording]) return;
    @synchronized (self) { Count(card.key, _taps); [self save]; }
}

- (void)shown:(NSArray<YTMUCard *> *)cards {
    if (!cards.count || ![YTMUListenLog isRecording]) return;
    @synchronized (self) { for (YTMUCard *c in cards) Count(c.key, _showings); [self save]; }
}

@end
