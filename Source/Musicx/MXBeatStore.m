#import "MXBeatStore.h"
#import "../AIPlaylist/MusicModel/mx_change.h"

static const int kVersion = 1; // of the beat finder: what another one heard doesn't count
static const NSUInteger kNumbers = 14; // the last one only says that silence was told from a quiet opening

@interface MXBeatStore ()
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *songs; // id -> @"s" and @"e" -> the numbers
@end

@implementation MXBeatStore {
    NSObject *_writing; // held while the file is written, so an older list never replaces a newer one
}

+ (instancetype)shared {
    static MXBeatStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                         stringByAppendingPathComponent:@"YTMUAIPlaylist"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        s = [[MXBeatStore alloc] initWithPath:[dir stringByAppendingPathComponent:@"beats.plist"]];
    });
    return s;
}

- (instancetype)initWithPath:(NSString *)path {
    if (!(self = [super init])) return nil;
    _path = [path copy];
    _writing = [NSObject new];
    NSData *data = [NSData dataWithContentsOfFile:path];
    id root = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    if (![root isKindOfClass:[NSDictionary class]]) root = nil;
    NSDictionary *songs = [root[@"version"] isEqual:@(kVersion)] ? root[@"songs"] : nil;
    _songs = [songs isKindOfClass:[NSDictionary class]] ? [songs mutableCopy] : [NSMutableDictionary dictionary];
    return self;
}

static NSString *KeyFor(MXSongEdge edge) { return edge == MXSongStart ? @"s" : @"e"; }

- (BOOL)heard:(MXHeard *)out edge:(MXSongEdge)edge of:(NSString *)videoId {
    if (!videoId.length) return NO;
    NSDictionary *song;
    @synchronized (self) { song = _songs[videoId]; }
    NSArray *n = [song isKindOfClass:[NSDictionary class]] ? song[KeyFor(edge)] : nil;
    if (![n isKindOfClass:[NSArray class]] || n.count < kNumbers - 2) return NO;
    for (id value in n) if (![value isKindOfClass:[NSNumber class]]) return NO;
    MXHeard h;
    memset(&h, 0, sizeof h);
    h.seconds = [n[0] doubleValue];
    h.codec = [n[1] unsignedIntValue];
    h.beats.beats = [n[2] intValue];
    h.beats.start = [n[3] doubleValue];
    h.beats.period = [n[4] doubleValue];
    h.beats.steady = [n[5] floatValue];
    h.beats.tight = [n[6] floatValue];
    h.beats.sure = [n[7] floatValue];
    h.beats.first_bar = [n[8] doubleValue];
    h.beats.loud_bar = [n[9] doubleValue];
    h.beats.last_bar = [n[10] doubleValue];
    h.beats.loud_end = [n[11] doubleValue];
    if (n.count >= kNumbers - 1) h.beats.early_bar = [n[12] doubleValue];
    // Saved without it: a quiet opening may only have a break in it, so that's heard again.
    else if (edge == MXSongStart && h.beats.loud_bar >= 0) return NO;
    else h.beats.early_bar = -1;
    // From before that: a long opening may have been silence, so it's heard again.
    if (n.count < kNumbers && edge == MXSongStart && h.beats.loud_bar - h.beats.first_bar > MX_MOST_SKIPPED) return NO;
    if (out) *out = h;
    return YES;
}

- (void)keep:(MXHeard)h edge:(MXSongEdge)edge of:(NSString *)videoId {
    if (!videoId.length) return;
    NSArray *numbers = @[@(h.seconds), @(h.codec), @(h.beats.beats), @(h.beats.start), @(h.beats.period), @(h.beats.steady),
                         @(h.beats.tight), @(h.beats.sure), @(h.beats.first_bar), @(h.beats.loud_bar), @(h.beats.last_bar), @(h.beats.loud_end), @(h.beats.early_bar), @1];
    @synchronized (_writing) {
        NSData *data;
        @synchronized (self) { // not for the writing: the main thread looks things up here
            id before = _songs[videoId];
            NSMutableDictionary *song = [before isKindOfClass:[NSDictionary class]] ? [before mutableCopy] : [NSMutableDictionary dictionary];
            song[KeyFor(edge)] = numbers;
            _songs[videoId] = song;
            data = [NSPropertyListSerialization dataWithPropertyList:@{@"version": @(kVersion), @"songs": _songs}
                                                              format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        }
        [data writeToFile:_path atomically:YES];
    }
}

- (void)clear {
    @synchronized (_writing) {
        @synchronized (self) { [_songs removeAllObjects]; }
        [[NSFileManager defaultManager] removeItemAtPath:_path error:nil];
    }
}

@end
