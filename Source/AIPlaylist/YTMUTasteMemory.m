#import "YTMUTasteMemory.h"

static const NSUInteger kMaxSessions = 30;
static const NSUInteger kSessionsInPrompt = 8;
static const NSUInteger kSongsPerListInPrompt = 12;

@interface YTMUTasteMemory ()
@property (nonatomic, copy, readwrite) NSString *profile;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *mutableSessions;
@end

@implementation YTMUTasteMemory

+ (instancetype)shared {
    static YTMUTasteMemory *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [YTMUTasteMemory new]; [shared load]; });
    return shared;
}

- (NSString *)path {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"YTMUAIPlaylist"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"memory.json"];
}

- (void)load {
    NSData *data = [NSData dataWithContentsOfFile:[self path]];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    _profile = [json[@"profile"] isKindOfClass:[NSString class]] ? json[@"profile"] : @"";
    _mutableSessions = [json[@"sessions"] isKindOfClass:[NSArray class]] ? json[@"sessions"] : [NSMutableArray array];
}

- (void)save {
    NSDictionary *json = @{@"profile": self.profile ?: @"", @"sessions": self.mutableSessions};
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToFile:[self path] options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

- (NSArray<NSDictionary *> *)sessions {
    @synchronized (self) { return [self.mutableSessions copy]; }
}

- (NSString *)recordSessionWithPrompt:(NSString *)prompt playlistName:(NSString *)name
                                 kept:(NSArray<NSString *> *)kept removed:(NSArray<NSString *> *)removed {
    NSString *sessionId = [NSUUID UUID].UUIDString;
    @synchronized (self) {
        [self.mutableSessions addObject:[@{
            @"id": sessionId,
            @"date": @([[NSDate date] timeIntervalSince1970]),
            @"prompt": prompt ?: @"",
            @"name": name ?: @"",
            @"kept": kept ?: @[],
            @"removed": removed ?: @[],
            @"rating": @0,
            @"note": @""
        } mutableCopy]];
        while (self.mutableSessions.count > kMaxSessions) [self.mutableSessions removeObjectAtIndex:0];
        [self save];
    }
    return sessionId;
}

- (NSMutableDictionary *)mutableSessionWithId:(NSString *)sessionId {
    for (NSMutableDictionary *s in self.mutableSessions) if ([s[@"id"] isEqualToString:sessionId]) return s;
    return nil;
}

- (NSDictionary *)sessionWithId:(NSString *)sessionId {
    @synchronized (self) { return [[self mutableSessionWithId:sessionId] copy]; }
}

- (void)setRating:(NSInteger)rating note:(NSString *)note forSession:(NSString *)sessionId {
    @synchronized (self) {
        NSMutableDictionary *s = [self mutableSessionWithId:sessionId];
        if (!s) return;
        s[@"rating"] = @(rating);
        s[@"note"] = note ?: @"";
        [self save];
    }
}

- (void)setProfile:(NSString *)profile {
    @synchronized (self) {
        _profile = [profile copy] ?: @"";
        [self save];
    }
}

static NSString *YTMUJoinSongs(NSArray *songs) {
    if (![songs isKindOfClass:[NSArray class]] || !songs.count) return @"none";
    NSArray *slice = songs.count > kSongsPerListInPrompt ? [songs subarrayWithRange:NSMakeRange(0, kSongsPerListInPrompt)] : songs;
    NSString *joined = [slice componentsJoinedByString:@"; "];
    return songs.count > slice.count ? [joined stringByAppendingFormat:@" (+%lu more)", (unsigned long)(songs.count - slice.count)] : joined;
}

- (NSString *)promptContext {
    @synchronized (self) {
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"<taste_profile>\n%@\n</taste_profile>\n",
            self.profile.length ? self.profile : @"(nothing learned yet)"];

        NSUInteger count = self.mutableSessions.count;
        NSUInteger start = count > kSessionsInPrompt ? count - kSessionsInPrompt : 0;
        if (start < count) [out appendString:@"<recent_requests>\n"];
        for (NSUInteger i = start; i < count; i++) {
            NSDictionary *s = self.mutableSessions[i];
            NSInteger rating = [s[@"rating"] integerValue];
            [out appendFormat:@"- Asked: \"%@\" | rating: %@%@\n  removed by user: %@\n",
                s[@"prompt"],
                rating > 0 ? @"liked it" : rating < 0 ? @"disliked it" : @"not rated",
                [s[@"note"] length] ? [NSString stringWithFormat:@" | note: \"%@\"", s[@"note"]] : @"",
                YTMUJoinSongs(s[@"removed"])];
        }
        if (start < count) [out appendString:@"</recent_requests>\n"];
        return out;
    }
}

- (void)reset {
    @synchronized (self) {
        _profile = @"";
        [self.mutableSessions removeAllObjects];
        [self save];
    }
}

@end
