#import "YTMUUsual.h"
#import "YTMULibrary.h"
#import "YTMUTaste.h"
#import "YTMUTextMatching.h"

static NSString *const kKey = @"usual";
static const NSInteger kSongs = 25;
static const double kNew = 0.4;

@interface YTMUUsual ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@end

@implementation YTMUUsual

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) _place = place;
    return self;
}

- (NSDictionary *)kept {
    id d = [self.place settingFor:kKey];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}

- (double)number:(NSString *)key otherwise:(double)usual from:(double)lo to:(double)hi {
    id v = [self kept][key];
    return [v isKindOfClass:[NSNumber class]] ? MAX(lo, MIN(hi, [v doubleValue])) : usual;
}

- (void)keep:(id)value for:(NSString *)key {
    @synchronized (self) {
        NSMutableDictionary *d = [[self kept] mutableCopy];
        d[key] = value;
        [self.place setSetting:d for:kKey];
    }
}

- (NSInteger)songs { return (NSInteger)[self number:@"songs" otherwise:kSongs from:5 to:100]; }
- (void)setSongs:(NSInteger)n { [self keep:@(n) for:@"songs"]; }
- (double)newShare { return [self number:@"new" otherwise:kNew from:0.1 to:1]; }
- (void)setNewShare:(double)share { [self keep:@(share) for:@"new"]; }
- (NSInteger)perArtist { return (NSInteger)[self number:@"artist" otherwise:0 from:0 to:10]; }
- (void)setPerArtist:(NSInteger)n { [self keep:@(n) for:@"artist"]; }
- (BOOL)clean { return [self number:@"clean" otherwise:0 from:0 to:1] > 0; }
- (void)setClean:(BOOL)on { [self keep:@(on) for:@"clean"]; }
- (BOOL)anyVersion { return [self number:@"versions" otherwise:0 from:0 to:1] > 0; }
- (void)setAnyVersion:(BOOL)on { [self keep:@(on) for:@"versions"]; }
- (BOOL)plainOrder { return [self number:@"plain" otherwise:0 from:0 to:1] > 0; }
- (void)setPlainOrder:(BOOL)on { [self keep:@(on) for:@"plain"]; }
- (YTMUWhoSees)whoSees {
    NSInteger n = (NSInteger)[self number:@"who" otherwise:YTMUOnlyMe from:-1 to:100];
    return n == YTMUWithLink || n == YTMUEveryone ? n : YTMUOnlyMe; // in doubt, nobody else
}
- (void)setWhoSees:(YTMUWhoSees)who { [self keep:@(who) for:@"who"]; }

- (NSString *)privacy { return self.whoSees == YTMUEveryone ? @"PUBLIC" : self.whoSees == YTMUWithLink ? @"UNLISTED" : @"PRIVATE"; }
- (NSString *)summary { return [NSString stringWithFormat:@"%ld songs, %.0f%% new to you", (long)self.songs, self.newShare * 100]; }

- (BOOL)changed {
    return self.songs != kSongs || fabs(self.newShare - kNew) > 0.001 || self.perArtist || self.clean || self.anyVersion || self.plainOrder || self.whoSees != YTMUOnlyMe;
}
- (void)putBack { [self.place setSetting:nil for:kKey]; }

- (void)fill:(YTMUVibeQuery *)q {
    if (!q.countSaid && !q.minutes && !q.everything) q.count = (NSUInteger)self.songs;
    if (!(q.sources & YTMULibrarySourceEverywhere) || q.newAsked || q.discovery <= 0) return;
    q.discovery = MIN(1, q.discovery * self.newShare / kNew); // a little more for songs like others, as before
}

- (void)rule:(YTMUVibeQuery *)q asked:(YTMUVibeQuery *)query {
    BOOL (^open)(NSString *) = ^BOOL(NSString *key) { return ![query.settled containsObject:key]; }; // not chosen for this one
    if (!q.perArtist && !query.artists.count && open(@"per_artist")) q.perArtist = self.perArtist;
    if (self.clean && open(@"allow_explicit")) {
        YTMUVibeQuery *read = [YTMUVibeQuery defaultQuery];
        read.allowExplicit = NO;
        [YTMUTaste rule:read outOf:q asked:query];
    }
    if (self.anyVersion && !q.versions.count && open(@"any_version")) q.anyVersion = YES;
    if (self.plainOrder && open(@"plain_order") && !Matches([NSString stringWithFormat:@" %@ ", query.prompt ?: @""], @"\\b(?:mix(?:es|ing|able)?\\s+(?:well|together|into)|flow\\w*|transition\\w*|seamless\\w*|dj)\\b")) q.plainOrder = YES;
}

@end
