#import "YTMUBackup.h"
#include <zlib.h>

static const char kStart[] = "MUSICX1\n";       // then how long it is unpacked (8 bytes), then zlib
static const NSUInteger kHead = 16;
static const uint64_t kMost = 256 << 20;        // unpacked: more than anyone's
static const NSInteger kVersion = 1;
static NSString *const kSettingsFile = @"settings.plist"; // written last: with it, one brought back is whole
static NSString *const kOwnKey = @"MusicxBackups";        // of this phone only: never in a backup
static const NSUInteger kKeptWeekly = 4;
static const NSTimeInterval kDay = 86400;

@interface YTMUBackup ()
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, strong) NSUserDefaults *settings;
@end

@implementation YTMUBackup

+ (instancetype)shared {
    static YTMUBackup *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[YTMUBackup alloc] initWithFolder:[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                                                stringByAppendingPathComponent:@"YTMUAIPlaylist"]
                                      settings:[NSUserDefaults standardUserDefaults]];
    });
    return s;
}

- (instancetype)initWithFolder:(NSString *)folder settings:(NSUserDefaults *)settings {
    if ((self = [super init])) { _folder = [folder copy]; _settings = settings; }
    return self;
}

#pragma mark - What belongs in one

// What's about songs and the phone; what each account has.
static NSArray<NSString *> *SharedFiles(void) { return @[@"accounts.plist", @"features.plist", @"fixes.plist", @"beats.plist", @"wrongchanges.plist"]; }
static NSArray<NSString *> *AccountFiles(void) { return @[@"rules.json", @"memory.json", @"taste.json", @"listens.json", @"library.plist", @"playlists.plist", @"made.json", @"cards.json"]; }
static NSArray<NSString *> *PhoneSettings(void) {
    return @[@"Musicx", @"YTMUAIPlaylistAutoAnalyze", @"YTMUAIPlaylistProvider", @"YTMUAIPlaylistModel", @"YTMUAIPlaylistOtherTakesOver", @"YTMUAIPlaylistNoSongs", @"YTMUAIPlaylistNoNames"];
}
static NSArray<NSString *> *AccountSettings(void) { return @[@"usual", @"MXUnlikedSongs", @"MXLikeDates", @"MXMadePlaylistIds", @"YTMUAIPlaylistAnalysisStarted", @"MXLibraryPaused"]; }

// An account's part of a name: 16 hex digits.
static BOOL IsAccount(NSString *s) {
    return s.length == 16 && [s rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location == NSNotFound;
}
static BOOL IsOurFile(id name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    if ([SharedFiles() containsObject:name] || [AccountFiles() containsObject:name]) return YES;
    NSArray<NSString *> *p = [name componentsSeparatedByString:@"/"];
    return p.count == 3 && [p[0] isEqualToString:@"accounts"] && IsAccount(p[1]) && [AccountFiles() containsObject:p[2]];
}
static BOOL IsOurSetting(id key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    if ([PhoneSettings() containsObject:key] || [AccountSettings() containsObject:key]) return YES;
    NSRange dot = [key rangeOfString:@"."];
    return dot.location != NSNotFound && [AccountSettings() containsObject:[key substringToIndex:dot.location]] && IsAccount([key substringFromIndex:NSMaxRange(dot)]);
}

- (NSArray<NSString *> *)files {
    NSMutableArray *all = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *f in [SharedFiles() arrayByAddingObjectsFromArray:AccountFiles()]) if ([fm fileExistsAtPath:[self.folder stringByAppendingPathComponent:f]]) [all addObject:f];
    for (NSString *who in [fm contentsOfDirectoryAtPath:[self.folder stringByAppendingPathComponent:@"accounts"] error:nil]) for (NSString *f in AccountFiles()) {
        NSString *path = [NSString stringWithFormat:@"accounts/%@/%@", who, f];
        if (IsOurFile(path) && [fm fileExistsAtPath:[self.folder stringByAppendingPathComponent:path]]) [all addObject:path];
    }
    return all;
}

#pragma mark - Making one

static NSUInteger PlaysIn(NSData *data) {
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id plays = [json isKindOfClass:[NSDictionary class]] ? json[@"plays"] : json;
    return [plays isKindOfClass:[NSArray class]] ? [plays count] : 0;
}
static NSUInteger SongsIn(NSData *data) {
    id root = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    id songs = [root isKindOfClass:[NSDictionary class]] ? root[@"songs"] : nil;
    return [songs isKindOfClass:[NSDictionary class]] ? [songs count] : 0;
}

- (NSData *)make:(NSDate *)now {
    NSMutableDictionary *files = [NSMutableDictionary dictionary], *settings = [NSMutableDictionary dictionary];
    NSUInteger listens = 0, accounts = 0;
    for (NSString *f in [self files]) {
        NSData *data = [NSData dataWithContentsOfFile:[self.folder stringByAppendingPathComponent:f]];
        if (!data) continue;
        files[f] = data;
        if ([f.lastPathComponent isEqualToString:@"listens.json"]) { accounts++; listens += PlaysIn(data); }
    }
    NSDictionary *all = [self.settings dictionaryRepresentation];
    for (NSString *key in all) if (IsOurSetting(key)) settings[key] = all[key];
    if ([settings[@"Musicx"] isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *m = [settings[@"Musicx"] mutableCopy];
        [m removeObjectForKey:@"listenPrivatelyUntil"];
        settings[@"Musicx"] = m;
    }
    NSDictionary *root = @{@"version": @(kVersion), @"date": now, @"files": files, @"settings": settings,
                           @"songs": @(SongsIn(files[@"features.plist"])), @"listens": @(listens), @"accounts": @(accounts)};
    NSData *plain = [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!plain) return nil;
    uLongf size = compressBound(plain.length);
    NSMutableData *out = [NSMutableData dataWithLength:kHead + size];
    uint8_t *p = out.mutableBytes;
    memcpy(p, kStart, 8);
    for (int i = 0; i < 8; i++) p[8 + i] = (uint8_t)((uint64_t)plain.length >> (56 - 8 * i));
    if (compress(p + kHead, &size, plain.bytes, plain.length) != Z_OK) return nil;
    out.length = kHead + size;
    return out;
}

+ (NSString *)nameAt:(NSDate *)now {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd";
    return [NSString stringWithFormat:@"Musicx backup %@.musicx", [f stringFromDate:now]];
}

#pragma mark - Bringing one back

static NSDictionary *Opened(NSData *data, NSString **why) {
    NSString *not = @"That isn't a Musicx backup, or it's damaged.";
    if (why) *why = not;
    if (data.length <= kHead || memcmp(data.bytes, kStart, 8)) return nil;
    const uint8_t *p = data.bytes;
    uint64_t length = 0;
    for (int i = 0; i < 8; i++) length = length << 8 | p[8 + i];
    if (!length || length > kMost) return nil;
    NSMutableData *plain = [NSMutableData dataWithLength:(NSUInteger)length];
    uLongf size = (uLongf)length;
    if (!plain || uncompress(plain.mutableBytes, &size, p + kHead, data.length - kHead) != Z_OK || size != length) return nil;
    id root = [NSPropertyListSerialization propertyListWithData:plain options:0 format:NULL error:nil];
    if (![root isKindOfClass:[NSDictionary class]] || ![root[@"version"] isKindOfClass:[NSNumber class]]) return nil;
    if ([root[@"version"] integerValue] > kVersion) {
        if (why) *why = @"That backup is from a newer Musicx. Update the app first.";
        return nil;
    }
    if (![root[@"files"] isKindOfClass:[NSDictionary class]] || ![root[@"settings"] isKindOfClass:[NSDictionary class]]) return nil;
    if (why) *why = nil;
    return root;
}

+ (NSDictionary *)look:(NSData *)data why:(NSString **)why {
    NSDictionary *root = Opened(data, why);
    if (!root) return nil;
    NSMutableDictionary *about = [NSMutableDictionary dictionary];
    if ([root[@"date"] isKindOfClass:[NSDate class]]) about[@"date"] = root[@"date"];
    for (NSString *k in @[@"songs", @"listens", @"accounts"]) about[k] = [root[k] isKindOfClass:[NSNumber class]] ? root[k] : @0;
    return about;
}

- (NSString *)next { return [self.folder stringByAppendingString:@".next"]; }
- (NSString *)before { return [self.folder stringByAppendingString:@".before"]; }
- (BOOL)ready { return [[NSFileManager defaultManager] fileExistsAtPath:[[self next] stringByAppendingPathComponent:kSettingsFile]]; }
- (void)forgetReady { [[NSFileManager defaultManager] removeItemAtPath:[self next] error:nil]; }

- (NSString *)bringBack:(NSData *)data {
    NSString *why = nil;
    NSDictionary *root = Opened(data, &why);
    if (!root) return why;
    [self forgetReady];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *files = root[@"files"], *settings = root[@"settings"];
    BOOL fine = [fm createDirectoryAtPath:[self next] withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *f in files) {
        if (!fine) break;
        if (!IsOurFile(f) || ![files[f] isKindOfClass:[NSData class]]) continue;
        NSString *path = [[self next] stringByAppendingPathComponent:f];
        [fm createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        fine = [files[f] writeToFile:path atomically:YES];
    }
    NSMutableDictionary *ours = [NSMutableDictionary dictionary];
    for (NSString *key in settings) if (IsOurSetting(key)) ours[key] = settings[key];
    if (fine) fine = [[NSPropertyListSerialization dataWithPropertyList:ours format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]
                      writeToFile:[[self next] stringByAppendingPathComponent:kSettingsFile] atomically:YES];
    if (fine) return nil;
    [self forgetReady];
    return @"There isn't enough space on this phone to bring it back.";
}

// Each step may be the last one before the app is closed; the next start goes on from there.
- (BOOL)finish {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (self.ready) {
        if ([fm fileExistsAtPath:self.folder]) {
            [fm removeItemAtPath:[self before] error:nil];
            if (![fm moveItemAtPath:self.folder toPath:[self before] error:nil]) return NO;
        }
        [fm moveItemAtPath:[self next] toPath:self.folder error:nil];
    } else if ([fm fileExistsAtPath:[self next]]) [self forgetReady]; // never whole
    if (![fm fileExistsAtPath:self.folder] && [fm fileExistsAtPath:[self before]]) [fm moveItemAtPath:[self before] toPath:self.folder error:nil];
    NSString *path = [self.folder stringByAppendingPathComponent:kSettingsFile];
    NSDictionary *settings = [fm fileExistsAtPath:path] ? [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:path] ?: [NSData data] options:0 format:NULL error:nil] : nil;
    if (!settings) return NO;
    if ([settings isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in [self.settings dictionaryRepresentation].allKeys) if (IsOurSetting(key) && !settings[key]) [self.settings removeObjectForKey:key];
        for (NSString *key in settings) if (IsOurSetting(key)) [self.settings setObject:settings[key] forKey:key];
        [self.settings synchronize];
    }
    [fm removeItemAtPath:path error:nil];
    [fm removeItemAtPath:[self before] error:nil];
    return YES;
}

#pragma mark - Every week

- (NSDictionary *)own {
    id d = [self.settings objectForKey:kOwnKey];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}
- (id)own:(NSString *)key as:(Class)cls { id v = [self own][key]; return [v isKindOfClass:cls] ? v : nil; }
- (void)keep:(NSDictionary *)changes {
    @synchronized (self) {
        NSMutableDictionary *d = [[self own] mutableCopy];
        for (NSString *k in changes) {
            if (changes[k] == [NSNull null]) [d removeObjectForKey:k]; else d[k] = changes[k];
        }
        [self.settings setObject:d forKey:kOwnKey];
    }
}

- (BOOL)weekly { return [[self own:@"weekly" as:[NSNumber class]] boolValue]; }
- (void)setWeekly:(BOOL)on { [self keep:@{@"weekly": @(on), @"problem": [NSNull null], @"tried": [NSNull null]}]; }
- (NSData *)bookmark { return [self own:@"bookmark" as:[NSData class]]; }
- (void)setBookmark:(NSData *)bookmark { [self keep:@{@"bookmark": bookmark ?: (id)[NSNull null], @"problem": [NSNull null], @"tried": [NSNull null]}]; }
- (NSDate *)last { return [self own:@"last" as:[NSDate class]]; }
- (NSString *)problem { return [self own:@"problem" as:[NSString class]]; }

- (BOOL)dueAt:(NSDate *)now {
    if (!self.weekly || !self.bookmark) return NO;
    NSDate *last = self.last, *tried = [self own:@"tried" as:[NSDate class]];
    if (tried && fabs([now timeIntervalSinceDate:tried]) < kDay) return NO;
    return !last || fabs([now timeIntervalSinceDate:last]) >= 7 * kDay; // also when the clock was wrong
}

- (NSString *)saveInto:(NSString *)folder at:(NSDate *)now {
    NSString *name = [YTMUBackup nameAt:now];
    NSData *data = [self make:now];
    if (!data) return @"The backup couldn't be made.";
    if (![data writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES]) return @"The backup couldn't be put in your folder. Pick the folder again.";
    NSMutableArray *names = [NSMutableArray array];
    for (id n in [self own:@"names" as:[NSArray class]]) if ([n isKindOfClass:[NSString class]] && ![n isEqualToString:name]) [names addObject:n];
    [names addObject:name];
    while (names.count > kKeptWeekly) {
        [[NSFileManager defaultManager] removeItemAtPath:[folder stringByAppendingPathComponent:[names[0] lastPathComponent]] error:nil];
        [names removeObjectAtIndex:0];
    }
    [self keep:@{@"names": names, @"last": now, @"problem": [NSNull null], @"tried": [NSNull null]}];
    return nil;
}

- (void)couldNot:(NSString *)why at:(NSDate *)now { [self keep:@{@"problem": why ?: @"The last one couldn't be saved.", @"tried": now}]; }
- (void)savedByHandAt:(NSDate *)now { [self keep:@{@"last": now}]; }

#pragma mark - Space used

- (NSArray<NSDictionary *> *)space {
    NSDictionary *group = @{@"features.plist": @"What's known about songs", @"fixes.plist": @"What's known about songs", @"beats.plist": @"Beats for song changes",
                            @"library.plist": @"Your songs and playlists", @"playlists.plist": @"Your songs and playlists"};
    NSMutableDictionary<NSString *, NSNumber *> *sizes = [NSMutableDictionary dictionary];
    for (NSString *name in [NSSet setWithArray:group.allValues]) sizes[name] = @0;
    sizes[@"Listens, taste and rules"] = @0;
    for (NSString *f in [self files]) {
        NSString *name = group[f.lastPathComponent] ?: @"Listens, taste and rules";
        unsigned long long n = [[[NSFileManager defaultManager] attributesOfItemAtPath:[self.folder stringByAppendingPathComponent:f] error:nil] fileSize];
        sizes[name] = @(sizes[name].unsignedLongLongValue + n);
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in sizes) [out addObject:@{@"name": name, @"bytes": sizes[name]}];
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult r = [b[@"bytes"] compare:a[@"bytes"]];
        return r ? r : [a[@"name"] compare:b[@"name"]];
    }];
    return out;
}

+ (NSString *)sizeOf:(unsigned long long)bytes {
    if (!bytes) return @"Nothing";
    if (bytes < 1000000) return [NSString stringWithFormat:@"%llu KB", MAX(1ULL, (bytes + 500) / 1000)];
    double mb = bytes / 1e6;
    return [NSString stringWithFormat:mb < 10 ? @"%.1f MB" : @"%.0f MB", mb];
}

@end
