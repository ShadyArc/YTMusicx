#import "YTMUPlaylistUpdate.h"
#import "YTMUInnerTube.h"
#import "../Musicx/MXProbe.h"

static const NSUInteger kBatch = 100;     // changes in one request
static const NSUInteger kFirst = 200;     // songs a new playlist starts with
static const int kWaits = 3;              // for an answer that still shows the list from before

@interface YTMUPlaylistUpdate ()
@property (nonatomic, copy) NSString *playlistId;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *there, *refused;
@property (nonatomic) NSUInteger added, moved, removed, reads;
@end

static NSError *Says(NSString *text) { return [NSError errorWithDomain:@"YTMUPlaylistUpdate" code:1 userInfo:@{NSLocalizedDescriptionKey: text}]; }
static NSArray<NSString *> *Videos(NSArray<NSArray<NSString *> *> *entries) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray<NSString *> *e in entries) [out addObject:e[1]];
    return out;
}
static NSArray *Part(NSArray *all, NSUInteger from) { return [all subarrayWithRange:NSMakeRange(from, MIN(kBatch, all.count - from))]; }

@implementation YTMUPlaylistUpdate

// What an error means for a playlist.
static NSError *Meaning(NSError *e) {
    if (e.code == 404 || e.code == 400) return Says(@"This playlist isn't in your library any more. Save it as a new playlist instead.");
    if (e.code == 403) return Says(@"YouTube Music doesn't let you change this playlist. Save it as a new playlist instead.");
    return e ?: Says(@"YouTube Music did not answer.");
}

- (NSArray<NSArray<NSString *> *> *)read:(NSError **)error {
    self.reads++;
    return [YTMUInnerTube entriesOfPlaylist:self.playlistId error:error];
}

#pragma mark - What to change

// The entries that can stay where they are: the longest run that's already in the right order.
static NSIndexSet *Staying(NSArray<NSNumber *> *places) {
    NSUInteger n = places.count, length = 0;
    NSMutableData *ends = [NSMutableData dataWithLength:n * sizeof(NSUInteger)], *before = [NSMutableData dataWithLength:n * sizeof(NSUInteger)];
    NSUInteger *end = ends.mutableBytes, *back = before.mutableBytes; // the last one of the best run of each length; the one before each
    for (NSUInteger i = 0; i < n; i++) {
        NSUInteger low = 0, high = length;
        while (low < high) {
            NSUInteger mid = (low + high) / 2;
            if (places[end[mid]].unsignedIntegerValue < places[i].unsignedIntegerValue) low = mid + 1; else high = mid;
        }
        back[i] = low ? end[low - 1] : NSNotFound;
        end[low] = i;
        if (low == length) length++;
    }
    NSMutableIndexSet *stay = [NSMutableIndexSet indexSet];
    for (NSUInteger i = length ? end[length - 1] : NSNotFound; i != NSNotFound; i = back[i]) [stay addIndex:i];
    return stay;
}

static NSDictionary *Before(NSArray<NSString *> *entry, NSArray<NSString *> *next) {
    return @{@"action": @"ACTION_MOVE_VIDEO_BEFORE", @"setVideoId": entry[0], @"movedSetVideoIdSuccessor": next[0]};
}

// Every song of `want` is among the entries: the moves, then what goes.
- (NSArray<NSDictionary *> *)from:(NSArray<NSArray<NSString *> *> *)entries to:(NSArray<NSString *> *)want {
    NSMutableDictionary<NSString *, NSNumber *> *first = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < entries.count; i++) if (!first[entries[i][1]]) first[entries[i][1]] = @(i);
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    for (NSString *v in want) [places addObject:first[v]];
    NSIndexSet *stay = Staying(places);
    NSMutableArray<NSDictionary *> *actions = [NSMutableArray array];
    NSArray<NSString *> *(^entry)(NSUInteger) = ^(NSUInteger i) { return entries[places[i].unsignedIntegerValue]; };
    NSUInteger last = want.count - 1;
    if (![stay containsIndex:last]) {
        // To the end: before the one that's there now, then that one before it.
        NSArray<NSString *> *final = entries.lastObject;
        [actions addObject:Before(entry(last), final)];
        if ([stay containsIndex:[places indexOfObject:@(entries.count - 1)]]) [actions addObject:Before(final, entry(last))];
    }
    for (NSUInteger i = last; i-- > 0;) if (![stay containsIndex:i]) [actions addObject:Before(entry(i), entry(i + 1))];
    self.moved += actions.count;
    NSSet *keep = [NSSet setWithArray:places];
    for (NSUInteger i = 0; i < entries.count; i++) {
        if ([keep containsObject:@(i)]) continue;
        [actions addObject:@{@"action": @"ACTION_REMOVE_VIDEO", @"setVideoId": entries[i][0], @"removedVideoId": entries[i][1]}];
        self.removed++;
    }
    return actions;
}

#pragma mark - Changing it

// Adds them. One it won't take is looked for by halves, so it doesn't stop the others.
- (BOOL)add:(NSArray<NSString *> *)ids refused:(NSMutableArray<NSString *> *)refused error:(NSError **)error {
    // As they are, repeats too: only ones that weren't there are added, and one that came twice after all goes later.
    NSMutableArray *actions = [NSMutableArray array];
    for (NSString *v in ids) [actions addObject:@{@"action": @"ACTION_ADD_VIDEO", @"addedVideoId": v, @"dedupeOption": @"DEDUPE_OPTION_SKIP"}];
    BOOL no = NO;
    if ([YTMUInnerTube editPlaylist:self.playlistId actions:actions refused:&no error:error]) { self.added += ids.count; return YES; }
    if (!no) return NO;
    if (ids.count == 1) {
        [refused addObject:ids[0]];
        if (self.added || refused.count < 5) return YES;
        if (error) *error = [NSError errorWithDomain:@"YTMUPlaylistUpdate" code:403 userInfo:nil]; // nothing at all goes in
        return NO;
    }
    NSUInteger half = ids.count / 2;
    return [self add:[ids subarrayWithRange:NSMakeRange(0, half)] refused:refused error:error] &&
           [self add:[ids subarrayWithRange:NSMakeRange(half, ids.count - half)] refused:refused error:error];
}

- (BOOL)to:(NSArray<NSString *> *)ids error:(NSError **)error {
    NSMutableOrderedSet<NSString *> *want = [NSMutableOrderedSet orderedSetWithArray:ids ?: @[]];
    NSMutableArray<NSString *> *refused = [NSMutableArray array];
    NSArray *old = nil;            // how it was before the last change, while that should show
    int waits = 0, adds = 0, sorts = 0, failures = 0;
    NSError *why = nil;
    while (want.count) {
        NSArray<NSArray<NSString *> *> *entries = [self read:&why];
        if (!entries) break;
        if (old && [entries isEqualToArray:old] && waits < kWaits) { [NSThread sleepForTimeInterval:0.4 * (1 << waits++)]; continue; }
        waits = 0;
        NSArray<NSString *> *now = Videos(entries);
        if ([now isEqualToArray:want.array]) { self.there = now; self.refused = refused; return YES; }

        NSMutableOrderedSet<NSString *> *missing = [want mutableCopy];
        [missing minusSet:[NSSet setWithArray:now]];
        if (missing.count && adds == 2) { // said yes twice, and they aren't there
            [refused addObjectsFromArray:missing.array];
            [want minusOrderedSet:missing];
            [missing removeAllObjects];
            if ([now isEqualToArray:want.array]) continue;
            if (!want.count) break;
        }
        old = entries;
        BOOL sent = YES;
        why = nil;
        if (missing.count) {
            adds++;
            NSUInteger no = refused.count, before = self.added;
            for (NSUInteger i = 0; sent && i < missing.count; i += kBatch) sent = [self add:Part(missing.array, i) refused:refused error:&why];
            for (NSUInteger i = no; i < refused.count; i++) [want removeObject:refused[i]];
            if (sent && self.added == before) old = nil; // nothing went in: nothing to wait for
        } else {
            if (++sorts > 4) break;
            NSArray *actions = [self from:entries to:want.array];
            for (NSUInteger i = 0; sent && i < actions.count; i += kBatch) {
                BOOL no = NO;
                sent = [YTMUInnerTube editPlaylist:self.playlistId actions:Part(actions, i) refused:&no error:&why];
                if (no) { old = nil; why = nil; sent = YES; if (sorts > 2) sorts = 5; break; } // it isn't as it was read: again
            }
        }
        if (sent) { failures = 0; continue; }
        // No answer, but maybe it was done: how is it now? Refused outright, or silent twice: no.
        if (why.code == 403 || why.code == 404 || why.code == 400 || ++failures == 2) break;
        old = nil;
    }
    if (error) *error = !want.count ? Says(ids.count ? @"YouTube Music wouldn't take these songs." : @"There are no songs in it.")
                             : why ? Meaning(why) : Says(@"YouTube Music took only part of the changes. Try again, or save it as a new playlist.");
    return NO;
}

- (void)note:(NSString *)what songs:(NSUInteger)songs since:(NSDate *)start error:(NSError *)error {
    MXProbeNote([NSString stringWithFormat:@"%@: %lu songs, %lu added, %lu moved, %lu taken out, %lu not taken, read %lu times, %.1f s%@", what, (unsigned long)songs, (unsigned long)self.added,
                 (unsigned long)self.moved, (unsigned long)self.removed, (unsigned long)self.refused.count, (unsigned long)self.reads, -start.timeIntervalSinceNow,
                 error ? [NSString stringWithFormat:@"; not finished (%@, %ld)", error.localizedDescription, (long)error.code] : @""]);
}

+ (YTMUPlaylistUpdate *)bring:(NSString *)playlistId to:(NSArray<NSString *> *)ids title:(NSString *)title details:(NSString *)details error:(NSError **)error {
    YTMUPlaylistUpdate *u = [self new];
    u.playlistId = playlistId;
    NSDate *start = [NSDate date];
    NSError *why = nil;
    BOOL done = ids.count > 0;
    if (!done) why = Says(@"There are no songs in it.");
    // The name first: when it isn't theirs to change, that says so before anything else is done.
    NSMutableArray *words = [NSMutableArray array];
    if (title.length) [words addObject:@{@"action": @"ACTION_SET_PLAYLIST_NAME", @"playlistName": title}];
    if (details) [words addObject:@{@"action": @"ACTION_SET_PLAYLIST_DESCRIPTION", @"playlistDescription": details}];
    if (done && words.count && ![YTMUInnerTube editPlaylist:playlistId actions:words refused:NULL error:&why]) { done = NO; why = Meaning(why); }
    if (done) done = [u to:ids error:&why];
    [u note:@"Playlist update" songs:ids.count since:start error:done ? nil : why];
    if (!done && error) *error = why;
    return done ? u : nil;
}

+ (NSArray<NSString *> *)songsIn:(NSString *)playlistId error:(NSError **)error {
    NSError *why = nil;
    NSArray<NSArray<NSString *> *> *entries = [YTMUInnerTube entriesOfPlaylist:playlistId error:&why];
    if (!entries && error) *error = Meaning(why);
    return entries ? Videos(entries) : nil;
}

+ (BOOL)changed:(NSArray<NSString *> *)there since:(NSArray<NSString *> *)was {
    return ![[NSSet setWithArray:there ?: @[]] isEqualToSet:[NSSet setWithArray:was ?: @[]]];
}

+ (NSArray<NSString *> *)join:(NSArray<NSString *> *)ids was:(NSArray<NSString *> *)was there:(NSArray<NSString *> *)there {
    NSMutableSet<NSString *> *went = [NSMutableSet setWithArray:was ?: @[]];
    [went minusSet:[NSSet setWithArray:there ?: @[]]];
    NSSet<NSString *> *before = [NSSet setWithArray:was ?: @[]];
    NSMutableOrderedSet<NSString *> *out = [NSMutableOrderedSet orderedSetWithArray:ids ?: @[]];
    [out minusSet:went];
    for (NSString *v in there) if (![before containsObject:v]) [out addObject:v];
    return out.array;
}

+ (NSString *)whatChanges:(NSArray<NSString *> *)there to:(NSArray<NSString *> *)ids {
    if ([there isEqualToArray:ids]) return nil;
    NSMutableSet *stay = [NSMutableSet setWithArray:there ?: @[]];
    [stay intersectSet:[NSSet setWithArray:ids ?: @[]]];
    NSUInteger in = ids.count - stay.count, out = there.count - stay.count; // repeats go out too
    if (!in && !out) return @"The same songs, in another order.";
    NSString *comes = in == 1 ? @"1 song goes in" : [NSString stringWithFormat:@"%lu songs go in", (unsigned long)in];
    if (!out) return [comes stringByAppendingString:@"."];
    if (!in) return out == 1 ? @"1 song goes out." : [NSString stringWithFormat:@"%lu songs go out.", (unsigned long)out];
    return [NSString stringWithFormat:@"%@, %lu %@ out.", comes, (unsigned long)out, out == 1 ? @"goes" : @"go"];
}

+ (NSString *)create:(NSString *)title details:(NSString *)details ids:(NSArray<NSString *> *)ids privacy:(NSString *)privacy error:(NSError **)error {
    NSUInteger first = MIN(kFirst, ids.count);
    NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:details videoIds:[ids subarrayWithRange:NSMakeRange(0, first)] privacy:privacy error:error];
    if (!playlistId || first == ids.count) return playlistId;
    YTMUPlaylistUpdate *u = [self new];
    u.playlistId = playlistId;
    NSDate *start = [NSDate date];
    NSError *why = nil;
    BOOL done = [u to:ids error:&why];
    [u note:@"Long playlist" songs:ids.count since:start error:done ? nil : why];
    if (done) return playlistId;
    BOOL gone = [YTMUInnerTube deletePlaylist:playlistId error:nil];
    if (error) *error = gone ? why : Says([NSString stringWithFormat:@"%@ The first songs of it are in your library already.", why.localizedDescription]);
    return nil;
}

@end
