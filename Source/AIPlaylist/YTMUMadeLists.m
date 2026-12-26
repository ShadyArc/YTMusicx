#import "YTMUMadeLists.h"

static const NSUInteger kMost = 300;
static const NSTimeInterval kNew = 600; // saved this long ago, the library may not list it yet

static NSString *TextIn(id v) { return [v isKindOfClass:[NSString class]] && [v length] ? v : nil; }
static NSArray<NSString *> *TextsIn(id v) {
    NSMutableArray *out = [NSMutableArray array];
    if ([v isKindOfClass:[NSArray class]]) for (id x in v) if (TextIn(x)) [out addObject:x];
    return out;
}
static double NumberIn(id v) { return [v isKindOfClass:[NSNumber class]] ? MAX(0, [v doubleValue]) : 0; }

@interface YTMUMadeList ()
@property (nonatomic) BOOL gone; // no longer in the library
@end

@implementation YTMUMadeList

- (NSDictionary *)dictionaryValue {
    NSMutableDictionary *d = [@{@"id": self.playlistId ?: @"", @"title": self.title ?: @"", @"ids": self.ids ?: @[], @"kept": self.kept ?: @[],
                                @"cover": @(self.cover), @"songs": @(self.songs), @"made": @(self.made), @"changed": @(self.changed)} mutableCopy];
    if (self.details.length) d[@"details"] = self.details;
    if (self.query) d[@"query"] = self.query;
    if (self.asked.length) d[@"asked"] = self.asked;
    if (self.from.length) d[@"from"] = self.from;
    if (self.basis.length) d[@"basis"] = self.basis;
    if (self.picture.length) d[@"picture"] = self.picture;
    if (self.gone) d[@"gone"] = @YES;
    return d;
}

- (id)copyWithZone:(NSZone *)zone {
    YTMUMadeList *l = [YTMUMadeList listWithDictionary:self.dictionaryValue];
    l.theirs = self.theirs;
    return l;
}

+ (YTMUMadeList *)listWithDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || !TextIn(d[@"id"])) return nil;
    YTMUMadeList *l = [YTMUMadeList new];
    l.playlistId = d[@"id"];
    l.title = TextIn(d[@"title"]) ?: @"Playlist";
    l.details = TextIn(d[@"details"]);
    id query = d[@"query"];
    l.query = [query isKindOfClass:[NSDictionary class]] ? query : nil;
    l.asked = TextIn(d[@"asked"]);
    l.from = TextIn(d[@"from"]);
    l.basis = TextIn(d[@"basis"]);
    l.picture = TextIn(d[@"picture"]);
    l.ids = TextsIn(d[@"ids"]);
    l.kept = TextsIn(d[@"kept"]);
    l.cover = NumberIn(d[@"cover"]);
    l.songs = NumberIn(d[@"songs"]);
    l.made = NumberIn(d[@"made"]);
    l.changed = NumberIn(d[@"changed"]);
    l.gone = NumberIn(d[@"gone"]) > 0;
    return l;
}

@end

@interface YTMUMadeLists ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (nonatomic, strong) NSMutableArray<YTMUMadeList *> *lists; // the last changed first
@property (nonatomic, copy) NSArray<NSString *> *names;              // of every playlist seen in the library
@end

@implementation YTMUMadeLists

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        _lists = [NSMutableArray array];
        NSString *path = [place pathFor:@"made.json"];
        NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id saved = [json isKindOfClass:[NSDictionary class]] ? json[@"lists"] : nil;
        if ([saved isKindOfClass:[NSArray class]]) for (id d in saved) { YTMUMadeList *l = [YTMUMadeList listWithDictionary:d]; if (l) [_lists addObject:l]; }
    }
    return self;
}

- (void)save {
    // The last changed first; those from before this was kept, in the order they were made.
    [self.lists sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTMUMadeList *a, YTMUMadeList *b) { return [@(b.changed) compare:@(a.changed)]; }];
    if (self.lists.count > kMost) [self.lists removeObjectsInRange:NSMakeRange(kMost, self.lists.count - kMost)];
    NSString *path = [self.place pathFor:@"made.json"];
    if (!path) return; // signed out
    NSMutableArray *all = [NSMutableArray array];
    for (YTMUMadeList *l in self.lists) [all addObject:l.dictionaryValue];
    [[NSJSONSerialization dataWithJSONObject:@{@"lists": all} options:0 error:nil] writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

- (YTMUMadeList *)find:(NSString *)playlistId {
    for (YTMUMadeList *l in self.lists) if ([l.playlistId isEqualToString:playlistId ?: @""]) return l;
    return nil;
}

- (YTMUMadeList *)listFor:(NSString *)playlistId { @synchronized (self) { return [self find:playlistId]; } }

- (NSArray<YTMUMadeList *> *)shown {
    @synchronized (self) {
        NSMutableArray *out = [NSMutableArray array];
        for (YTMUMadeList *l in self.lists) if (!l.gone) [out addObject:l];
        return out;
    }
}

- (void)put:(YTMUMadeList *)list {
    if (!list.playlistId.length || list.theirs) return;
    @synchronized (self) {
        YTMUMadeList *mine = [YTMUMadeList listWithDictionary:list.dictionaryValue]; // as it is now
        if (mine.ids.count) mine.songs = mine.ids.count;
        YTMUMadeList *was = [self find:list.playlistId];
        if (was) [self.lists removeObject:was];
        [self.lists insertObject:mine atIndex:0];
        [self save];
    }
}

- (void)remove:(NSString *)playlistId {
    @synchronized (self) {
        YTMUMadeList *l = [self find:playlistId];
        if (l) { [self.lists removeObject:l]; [self save]; }
    }
}

- (void)seen:(NSArray<NSDictionary<NSString *, id> *> *)library complete:(BOOL)complete made:(NSArray<NSString *> *)ids requests:(NSArray<NSDictionary *> *)requests {
    @synchronized (self) {
        NSMutableDictionary<NSString *, NSDictionary *> *there = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSDictionary *d in library) { if (TextIn(d[@"id"])) there[d[@"id"]] = d; if (TextIn(d[@"title"])) [names addObject:d[@"title"]]; }
        self.names = names;
        for (NSString *pid in ids.reverseObjectEnumerator) {
            if (!there[pid] || [self find:pid]) continue;
            YTMUMadeList *l = [YTMUMadeList listWithDictionary:there[pid]];
            for (NSDictionary *r in requests) if (TextIn(r[@"prompt"]) && [r[@"name"] isEqual:l.title]) { l.asked = r[@"prompt"]; l.made = l.changed = NumberIn(r[@"date"]); }
            if (l) [self.lists addObject:l];
        }
        double now = [NSDate date].timeIntervalSince1970;
        for (YTMUMadeList *l in self.lists) {
            NSDictionary *d = there[l.playlistId];
            if (!d) { if (complete && now - l.changed > kNew) l.gone = YES; continue; }
            l.gone = NO;
            if (now - l.changed <= kNew) continue; // what was saved just now is newer than what it lists
            l.title = TextIn(d[@"title"]) ?: l.title;
            if (NumberIn(d[@"songs"])) l.songs = NumberIn(d[@"songs"]);
            l.picture = TextIn(d[@"picture"]) ?: l.picture;
        }
        [self save];
    }
}

+ (NSString *)copyOf:(NSString *)name besides:(NSArray<NSString *> *)names {
    NSMutableSet<NSString *> *taken = [NSMutableSet set];
    for (NSString *n in names) [taken addObject:n.lowercaseString];
    if (![taken containsObject:name.lowercaseString]) return name;
    // "Leg Day 2" of a "Leg Day 2" is the third.
    NSRange number = [name rangeOfString:@" [2-9]$" options:NSRegularExpressionSearch];
    NSString *plain = number.location == NSNotFound ? name : [name substringToIndex:number.location];
    for (NSUInteger i = 2;; i++) {
        NSString *next = [NSString stringWithFormat:@"%@ %lu", plain, (unsigned long)i];
        if (![taken containsObject:next.lowercaseString]) return next;
    }
}

- (NSString *)nameFor:(NSString *)name {
    NSMutableArray *names = [NSMutableArray arrayWithArray:self.names ?: @[]];
    for (YTMUMadeList *l in self.shown) [names addObject:l.title];
    return [YTMUMadeLists copyOf:name besides:names];
}

@end
