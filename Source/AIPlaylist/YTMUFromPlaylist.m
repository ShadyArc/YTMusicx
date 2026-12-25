#import "YTMUFromPlaylist.h"
#import "YTMUListenLog.h"
#import "YTMUSongCopies.h"

@implementation YTMUSongToDrop
+ (instancetype)place:(NSUInteger)place song:(YTMUTrack *)song repeated:(BOOL)repeated why:(NSString *)why {
    YTMUSongToDrop *d = [self new];
    d->_place = place; d->_song = song; d->_repeated = repeated; d->_why = [why copy];
    return d;
}
@end

@implementation YTMUFromPlaylist

- (instancetype)initWithName:(NSString *)name songs:(NSArray<YTMUTrack *> *)songs {
    if ((self = [super init])) { _name = [name copy]; _songs = [songs copy]; }
    return self;
}

// Skipped on three days or more, lately still, and hardly ever played to the end.
static BOOL AlwaysSkipped(YTMUListenStats *s) {
    return s.skips >= 3 && s.skipWeight >= 1 && s.full * 5 <= s.skips;
}

- (NSArray<YTMUSongToDrop *> *)toCleanUp {
    NSMutableArray<YTMUSongToDrop *> *out = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *first = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < self.songs.count; i++) {
        YTMUTrack *t = self.songs[i];
        NSString *key = [YTMUSongCopies keyForTitle:t.title artist:t.artist];
        NSNumber *was = (t.videoId.length ? first[t.videoId] : nil) ?: (key.length ? first[key] : nil);
        if (was) {
            [out addObject:[YTMUSongToDrop place:i song:t repeated:YES why:[NSString stringWithFormat:@"The same song as number %ld", (long)was.integerValue + 1]]];
            continue;
        }
        if (t.videoId.length) first[t.videoId] = @(i);
        if (key.length) first[key] = @(i);
        YTMUListenStats *s = [[YTMUListenLog shared] statsFor:t.videoId];
        if (AlwaysSkipped(s))
            [out addObject:[YTMUSongToDrop place:i song:t repeated:NO why:[NSString stringWithFormat:s.full ? @"Skipped %lu times, played to the end %@" : @"Skipped %lu times, never played to the end",
                                                                           (unsigned long)s.skips, s.full == 1 ? @"once" : [NSString stringWithFormat:@"%lu times", (unsigned long)s.full]]]];
    }
    return out;
}

+ (NSString *)lineFor:(NSArray<YTMUSongToDrop *> *)drops {
    NSUInteger again = 0;
    for (YTMUSongToDrop *d in drops) if (d.repeated) again++;
    NSUInteger skipped = drops.count - again;
    NSString *a = again ? [NSString stringWithFormat:@"%lu repeat%@", (unsigned long)again, again == 1 ? @"" : @"s"] : nil;
    NSString *b = skipped ? [NSString stringWithFormat:@"%lu song%@ you always skip", (unsigned long)skipped, skipped == 1 ? @"" : @"s"] : nil;
    return a && b ? [NSString stringWithFormat:@"%@, and %@", a, b] : a ?: b;
}

- (YTMUFromPlaylist *)without:(NSArray<YTMUSongToDrop *> *)drops {
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (YTMUSongToDrop *d in drops) [gone addIndex:d.place];
    NSMutableArray *left = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.songs.count; i++) if (![gone containsIndex:i]) [left addObject:self.songs[i]];
    return [[YTMUFromPlaylist alloc] initWithName:self.name songs:left];
}

- (YTMUStart *)start:(YTMUFromAct)act more:(NSUInteger)songs {
    return [YTMUStart playlist:self.name songs:self.songs act:act more:songs];
}

@end
