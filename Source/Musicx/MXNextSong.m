#import "MXNextSong.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "MXProbe.h"

static NSString *const kSourcesKey = @"MusicxNextSongSources"; // place -> [times right, times wrong]
static const int kDeepest = 5;            // steps from the queue controller
static const NSUInteger kMostObjects = 400;
static const NSUInteger kLongestList = 3000;
static const NSUInteger kMostInside = 40; // of a list that isn't songs: looked into this many
static const int kMostCounted = 20;       // older results count less and less
static const int kMissesUntilNoted = 5;

static BOOL IsId(id value) { return [value isKindOfClass:[NSString class]] && [(NSString *)value length] == 11; }

#pragma mark - Looking into objects

// Whether the word-th ivar word of a class holds its object: the runtime's own notes say so
// (each byte: how many words don't, how many do). The others may point to something gone.
static BOOL Holds(const uint8_t *layout, size_t word) {
    size_t at = 0;
    for (; layout && *layout; layout++) {
        at += *layout >> 4;
        size_t held = *layout & 15;
        if (word < at) return NO;
        if (word < at + held) return YES;
        at += held;
    }
    return NO;
}

// The objects this one holds, by the names of its ivars.
static void EachHeld(id object, void (^each)(NSString *name, id value)) {
    for (Class c = object_getClass(object); c && c != [NSObject class]; c = class_getSuperclass(c)) {
        const char *name = class_getName(c);
        if (!strncmp(name, "NS", 2) || !strncmp(name, "UI", 2) || strchr(name, '.') || !strncmp(name, "_Tt", 3)) return; // Apple's, or Swift's
        const uint8_t *layout = class_getIvarLayout(c);
        if (!layout) continue;
        size_t start = (class_getInstanceSize(class_getSuperclass(c)) + sizeof(void *) - 1) & ~(sizeof(void *) - 1);
        unsigned count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            ptrdiff_t offset = ivar_getOffset(ivars[i]);
            if (!type || type[0] != '@' || type[1] == '?' || offset < (ptrdiff_t)start || offset % (ptrdiff_t)sizeof(void *)) continue;
            if (!Holds(layout, ((size_t)offset - start) / sizeof(void *))) continue;
            id value = object_getIvar(object, ivars[i]);
            if (value) each(@(ivar_getName(ivars[i]) ?: "?"), value);
        }
        free(ivars);
    }
}

// What a plain getter returns; nil if there's none by that name, or it isn't one for an object.
static id Got(id object, SEL name) {
    Method method = class_getInstanceMethod(object_getClass(object), name);
    if (!method || method_getNumberOfArguments(method) != 2) return nil;
    char *type = method_copyReturnType(method);
    BOOL fine = type && type[0] == '@';
    free(type);
    return fine ? ((id (*)(id, SEL))objc_msgSend)(object, name) : nil;
}

// The video id of one entry of a list: its own, or that of the video inside it.
static NSString *IdOf(id item, int deeper) {
    if (IsId(item)) return item;
    if (!item || deeper < 0 || [item isKindOfClass:[NSString class]] || [item isKindOfClass:[NSNumber class]]) return nil;
    for (NSString *name in @[@"videoID", @"videoId"]) {
        id value = Got(item, NSSelectorFromString(name));
        if (IsId(value)) return value;
    }
    for (NSString *name in @[@"playlistPanelVideoRenderer", @"video", @"singleVideo", @"renderer", @"videoRenderer", @"navigationEndpoint", @"watchEndpoint"]) {
        id inside = Got(item, NSSelectorFromString(name));
        NSString *found = inside && inside != item ? IdOf(inside, deeper - 1) : nil;
        if (found) return found;
    }
    __block NSString *found = nil;
    EachHeld(item, ^(NSString *name, id value) {
        if (found || value == item) return;
        NSString *lower = name.lowercaseString;
        if ([lower containsString:@"video"] || [lower containsString:@"renderer"] || [lower containsString:@"endpoint"]) found = IdOf(value, deeper - 1);
    });
    return found;
}

static BOOL BelongsToTheQueue(id object) {
    if ([object isKindOfClass:NSClassFromString(@"UIView")] || [object isKindOfClass:NSClassFromString(@"UIViewController")]) return NO;
    NSString *name = NSStringFromClass(object_getClass(object));
    for (NSString *word in @[@"Queue", @"Playlist", @"Autoplay", @"Autonav", @"Panel"]) if ([name containsString:word]) return YES;
    return NO;
}

static NSArray *Entries(id value) {
    if ([value isKindOfClass:[NSArray class]]) return [value count] <= kLongestList ? [value copy] : nil;
    if ([value isKindOfClass:[NSOrderedSet class]]) return [value count] <= kLongestList ? [[(NSOrderedSet *)value array] copy] : nil;
    if ([value isKindOfClass:[NSDictionary class]]) return [value count] <= kMostInside ? [(NSDictionary *)value allValues] : nil;
    return nil;
}

// The whole numbers an object holds that could be a place in a queue, by the names of its ivars.
static NSString *NumbersIn(id object) {
    NSMutableString *line = [NSMutableString string];
    for (Class c = object_getClass(object); c && c != [NSObject class]; c = class_getSuperclass(c)) {
        const char *name = class_getName(c);
        if (!strncmp(name, "NS", 2) || !strncmp(name, "UI", 2) || strchr(name, '.') || !strncmp(name, "_Tt", 3)) break;
        unsigned count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || !type[0] || type[1]) continue;
            const char *at = (const char *)(__bridge const void *)object + ivar_getOffset(ivars[i]);
            long long value;
            if (strchr("qQ", type[0])) memcpy(&value, at, sizeof value);
            else if (strchr("iIlL", type[0])) { int small; memcpy(&small, at, sizeof small); value = small; }
            else continue;
            if (value >= 0 && value <= (long long)kLongestList) [line appendFormat:@" %s: %lld;", ivar_getName(ivars[i]) ?: "?", value];
        }
        free(ivars);
    }
    return line;
}

// Which of the places a list has a song at is the one playing: the one nearest to what played
// before, at `last`. It stays that one while it plays, wherever it's moved. NSNotFound: can't tell.
static NSUInteger PlayingOf(NSIndexSet *copies, NSUInteger last) {
    if (copies.count < 2) return copies.firstIndex;
    if (last == NSNotFound) return NSNotFound;
    NSUInteger after = [copies indexGreaterThanOrEqualToIndex:last], before = [copies indexLessThanIndex:last];
    if (after == NSNotFound || before == NSNotFound) return after == NSNotFound ? before : after;
    return after - last <= last - before ? after : before;
}

#pragma mark -

@implementation MXNextSong {
    NSHashTable *_queues;            // weak
    NSMutableDictionary *_scores;    // place -> [right, wrong]
    NSHashTable *_playing;           // weak: the entries of the queue's lists that were last taken for the playing one
    NSString *_askedFor;             // the song it was last asked about
    NSString *_noted;                // the last note about a song that's in there more than once
    NSDictionary *_said;             // place -> the song it said comes after that
    int _misses;
    BOOL _notedShuffle;
}

+ (instancetype)shared {
    static MXNextSong *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MXNextSong new]; });
    return s;
}

- (instancetype)init {
    // By address: they may not be set up yet.
    if ((self = [super init])) _queues = [self weakTable];
    return self;
}

- (NSHashTable *)weakTable {
    return [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
}

+ (void)queueMade:(id)controller {
    MXNextSong *me = [self shared];
    if (controller) @synchronized (me) { [me->_queues addObject:controller]; }
}

- (NSMutableDictionary *)scores {
    if (_scores) return _scores;
    _scores = [NSMutableDictionary dictionary];
    NSDictionary *kept = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSourcesKey];
    for (NSString *place in kept) {
        NSArray *score = kept[place];
        if ([score isKindOfClass:[NSArray class]] && score.count == 2 && [score[0] isKindOfClass:[NSNumber class]]
            && [score[1] isKindOfClass:[NSNumber class]]) _scores[place] = score;
    }
    return _scores;
}

- (NSArray *)queues {
    @synchronized (self) { return _queues.allObjects; }
}

// Every list with the song in it: place -> the song after it. A place that isn't the same
// in two queues says nothing.
- (NSDictionary *)lookAfter:(NSString *)videoId {
    NSHashTable *playing = [self weakTable];
    NSMutableArray *copies = [NSMutableArray array]; // what to note about lists that have it more than once
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    NSMutableSet *unsure = [NSMutableSet set];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableArray *todo = [NSMutableArray array]; // [object, place, depth]
    for (id queue in [self queues]) [todo addObject:@[queue, NSStringFromClass(object_getClass(queue)), @0]];
    for (NSUInteger i = 0; i < todo.count && i < kMostObjects; i++) {
        id object = todo[i][0];
        NSString *place = todo[i][1];
        int depth = [todo[i][2] intValue];
        if ([seen containsObject:object]) continue;
        [seen addObject:object];
        void (^look)(NSString *, id) = ^(NSString *name, id value) {
            if (todo.count >= kMostObjects) return;
            if (Entries(value) || BelongsToTheQueue(value)) [todo addObject:@[value, name, @(depth + 1)]];
        };
        NSArray *entries = Entries(object);
        if (!entries) {
            if (depth < kDeepest) EachHeld(object, ^(NSString *name, id value) { look([place stringByAppendingFormat:@".%@", name], value); });
            continue;
        }
        BOOL songs = NO;
        NSString *next = [object isKindOfClass:[NSDictionary class]] ? nil : [self after:videoId in:entries songs:&songs playing:playing copies:copies];
        if (next) {
            if (found[place] && ![found[place] isEqualToString:next]) [unsure addObject:place];
            found[place] = next;
        }
        if (songs || depth >= kDeepest) continue;
        NSUInteger inside = 0;
        for (id entry in entries) {
            if (++inside > kMostInside) break;
            look([place stringByAppendingString:@"[]"], entry);
        }
    }
    [found removeObjectsForKeys:unsure.allObjects];
    _playing = playing;
    if (copies.count) [self noteCopies:copies of:videoId in:seen.allObjects];
    if (!_notedShuffle) [self noteWhatShuffleCan:seen.allObjects];
    return found;
}

// The song after this one in a list; nil if the list has no songs, or doesn't say.
- (NSString *)after:(NSString *)videoId in:(NSArray *)list songs:(BOOL *)songs playing:(NSHashTable *)playing copies:(NSMutableArray *)noted {
    *songs = list.count > 1 && IdOf(list.firstObject, 3);
    if (!*songs) return nil;
    NSMutableArray *ids = [NSMutableArray arrayWithCapacity:list.count];
    NSMutableIndexSet *copies = [NSMutableIndexSet indexSet];
    NSUInteger last = NSNotFound;
    for (id item in list) {
        NSString *one = IdOf(item, 3) ?: @"";
        if ([one isEqualToString:videoId]) [copies addIndex:ids.count];
        if (last == NSNotFound && [_playing containsObject:item]) last = ids.count;
        [ids addObject:one];
    }
    NSUInteger at = PlayingOf(copies, last), stays = at != NSNotFound ? at : last;
    if (stays != NSNotFound) [playing addObject:list[stays]];
    if (copies.count > 1) {
        NSMutableArray *places = [NSMutableArray array];
        [copies enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [places addObject:@(i)]; }];
        [noted addObject:[NSString stringWithFormat:@"%lu times in a list of %lu (at %@), %@", (unsigned long)copies.count, (unsigned long)list.count, [places componentsJoinedByString:@", "],
                          at != NSNotFound ? [NSString stringWithFormat:@"taken for the one at %lu", (unsigned long)at] : @"which one plays can't be told"]];
    }
    NSMutableSet *nexts = [NSMutableSet set];
    [(at != NSNotFound ? [NSIndexSet indexSetWithIndex:at] : copies) enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        if (i + 1 < ids.count && [ids[i + 1] length]) [nexts addObject:ids[i + 1]];
    }];
    return nexts.count == 1 ? nexts.anyObject : nil;
}

// For the test log: which copy it was taken for, and the numbers the queue has, as one of them
// may be the app's own word for it.
- (void)noteCopies:(NSArray *)copies of:(NSString *)videoId in:(NSArray *)objects {
    NSString *what = [copies componentsJoinedByString:@"; "], *key = [videoId stringByAppendingString:what];
    if ([key isEqualToString:_noted]) return;
    _noted = key;
    NSMutableString *line = [NSMutableString stringWithFormat:@"Next song: the one playing is in the app's queue %@", what];
    for (id object in objects) {
        NSString *numbers = Entries(object) || !BelongsToTheQueue(object) ? @"" : NumbersIn(object);
        if (numbers.length && line.length < 1500) [line appendFormat:@" | %@ {%@ }", NSStringFromClass(object_getClass(object)), numbers];
    }
    MXProbeNote(line);
}

// For the test log, once: what the app's own queue and shuffle can do and hold, by names only.
// It shows whether a shuffled queue can be put in an order made for mixing the way the app moves
// songs itself.
- (void)noteWhatShuffleCan:(NSArray *)objects {
    NSMutableSet<NSString *> *told = [NSMutableSet set];
    NSMutableString *all = [NSMutableString string];
    BOOL shuffle = NO;
    for (id object in objects) {
        Class c = object_getClass(object);
        NSString *name = NSStringFromClass(c);
        if (![name containsString:@"Queue"] || [name hasSuffix:@"Item"] || [told containsObject:name] || told.count >= 8) continue;
        [told addObject:name];
        if ([name containsString:@"Shuffle"]) shuffle = YES;
        NSMutableArray<NSString *> *can = [NSMutableArray array], *holds = [NSMutableArray array];
        unsigned count = 0;
        Method *methods = class_copyMethodList(c, &count);
        for (unsigned i = 0; i < count && can.count < 120; i++) {
            NSString *method = NSStringFromSelector(method_getName(methods[i]));
            if (![method hasPrefix:@"."] && ![method isEqualToString:@"dealloc"]) [can addObject:method];
        }
        free(methods);
        count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned i = 0; i < count && holds.count < 40; i++)
            [holds addObject:[NSString stringWithFormat:@"%s (%s)", ivar_getName(ivars[i]) ?: "?", ivar_getTypeEncoding(ivars[i]) ?: "?"]];
        free(ivars);
        [all appendFormat:@"\n   %@ holds %@; can %@", name, [holds componentsJoinedByString:@", "],
         [[can sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]];
    }
    if (!shuffle) return; // no shuffle seen yet: looked for again with the next song
    _notedShuffle = YES;
    MXProbeNote([@"The app's queue and shuffle:" stringByAppendingString:all]);
}

- (NSString *)after:(NSString *)videoId {
    if (!videoId.length) return nil;
    NSDictionary *said = nil;
    @try { said = [self lookAfter:videoId]; } @catch (NSException *e) { said = nil; }
    _askedFor = [videoId copy];
    _said = said;
    if (!said.count) {
        if (++_misses == kMissesUntilNoted) [self noteWhatTheQueueIs];
        return nil;
    }
    // The places that were right most often; without a wrong one among them they have to agree.
    int best = -1;
    NSString *next = nil;
    BOOL agree = YES;
    for (NSString *place in said) {
        NSArray *score = [self scores][place];
        int right = [score[0] intValue], wrong = [score[1] intValue];
        if (wrong && right <= wrong) continue;
        if (right - wrong > best) {
            best = right - wrong;
            next = said[place];
            agree = YES;
        } else if (right - wrong == best && ![said[place] isEqualToString:next]) agree = NO;
    }
    return agree ? next : nil;
}

- (void)song:(NSString *)videoId cameAfter:(NSString *)before {
    if (!videoId.length || !_said.count || ![before isEqualToString:_askedFor] || [videoId isEqualToString:before]) return;
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *place in _said) {
        BOOL fits = [_said[place] isEqualToString:videoId];
        NSArray *score = [self scores][place];
        int right = [score[0] intValue] + fits, wrong = [score[1] intValue] + !fits;
        if (right + wrong > kMostCounted) {
            right /= 2;
            wrong /= 2;
        }
        [self scores][place] = @[@(right), @(wrong)];
        [lines addObject:[NSString stringWithFormat:@"%@ was %@ (%d right, %d wrong lately)", place, fits ? @"right" : @"wrong", right, wrong]];
    }
    _said = nil;
    [[NSUserDefaults standardUserDefaults] setObject:[[self scores] copy] forKey:kSourcesKey];
    MXProbeNote([@"Next song: " stringByAppendingString:[[lines sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"; "]]);
}

// Where a list of songs has the one it was last asked about.
- (NSString *)placeIn:(NSArray *)list {
    if (!IdOf(list.firstObject, 3)) return @"";
    NSMutableArray *places = [NSMutableArray array];
    [list enumerateObjectsUsingBlock:^(id item, NSUInteger i, BOOL *stop) {
        if ([IdOf(item, 3) isEqualToString:self->_askedFor]) [places addObject:@(i)];
    }];
    return places.count ? [NSString stringWithFormat:@" (this song at %@)", [places componentsJoinedByString:@", "]] : @" (this song isn't in it)";
}

// What the queue holds, by names and classes only, so the place to look can be found.
- (void)noteWhatTheQueueIs {
    NSArray *queues = [self queues];
    NSMutableString *line = [NSMutableString stringWithFormat:@"Next song: not found in the app's queue; %lu seen", (unsigned long)queues.count];
    @try {
        NSMutableArray *todo = [NSMutableArray array];
        NSMutableSet *kinds = [NSMutableSet set];
        for (id queue in queues) {
            NSString *kind = NSStringFromClass(object_getClass(queue));
            if (![kinds containsObject:kind]) [todo addObject:queue];
            [kinds addObject:kind];
        }
        for (NSUInteger i = 0; i < todo.count && i < 8 && line.length < 2500; i++) {
            id object = todo[i];
            [line appendFormat:@" | %@ {", NSStringFromClass(object_getClass(object))];
            EachHeld(object, ^(NSString *name, id value) {
                NSArray *entries = Entries(value);
                [line appendFormat:@" %@: %@%@;", name, NSStringFromClass(object_getClass(value)),
                 entries ? [NSString stringWithFormat:@" of %lu %@%@", (unsigned long)entries.count, entries.count ? NSStringFromClass(object_getClass(entries.firstObject)) : @"", [self placeIn:entries]] : @""];
                id inside = BelongsToTheQueue(value) ? value : entries.count && BelongsToTheQueue(entries.firstObject) ? entries.firstObject : nil;
                if (inside && [todo indexOfObjectIdenticalTo:inside] == NSNotFound) [todo addObject:inside];
            });
            [line appendString:@" }"];
        }
    } @catch (NSException *e) {
        [line appendString:@" (couldn't look further)"];
    }
    MXProbeNote(line);
}

@end
