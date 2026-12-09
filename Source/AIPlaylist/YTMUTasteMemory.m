#import "YTMUTasteMemory.h"

static const NSUInteger kMaxSessions = 30;

@interface YTMUTasteMemory ()
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *mutableSessions;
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
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:[NSDictionary class]]) json = nil;
    _mutableSessions = [NSMutableArray array];
    for (id s in [json[@"sessions"] isKindOfClass:[NSArray class]] ? json[@"sessions"] : @[])
        if ([s isKindOfClass:[NSDictionary class]] && [s[@"prompt"] isKindOfClass:[NSString class]]) [_mutableSessions addObject:s];
    // Earlier versions also kept likes and dislikes learned from saved playlists
    // here. They're no longer used, so they're dropped.
    if (json.count > 1) [self save];
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"sessions": self.mutableSessions} options:0 error:nil];
    [data writeToFile:[self path] options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

- (NSArray<NSDictionary *> *)sessions {
    @synchronized (self) { return [self.mutableSessions copy]; }
}

- (void)recordSessionWithPrompt:(NSString *)prompt playlistName:(NSString *)name songs:(NSArray<NSString *> *)songs {
    @synchronized (self) {
        [self.mutableSessions addObject:@{@"id": [NSUUID UUID].UUIDString,
                                          @"date": @([[NSDate date] timeIntervalSince1970]),
                                          @"prompt": prompt ?: @"",
                                          @"name": name ?: @"",
                                          @"songs": songs ?: @[]}];
        while (self.mutableSessions.count > kMaxSessions) [self.mutableSessions removeObjectAtIndex:0];
        [self save];
    }
}

- (void)reset {
    @synchronized (self) {
        [self.mutableSessions removeAllObjects];
        [self save];
    }
}

@end
