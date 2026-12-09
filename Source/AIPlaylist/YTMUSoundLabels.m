#import "YTMUSoundLabels.h"

// Bump when the model changes: labels from an older model then read as none, so the
// songs are listened to again.
static const NSInteger kLabelsVersion = 1;
static const NSUInteger kFingerprintSize = 1280, kTopStyles = 5;

static BOOL Finite(NSData *floats) {
    const float *f = floats.bytes;
    for (NSUInteger i = 0; i < floats.length / sizeof(float); i++)
        if (!isfinite(f[i])) return NO;
    return YES;
}

static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static NSNumber *Rounded(double v) { return @(round(v * 1000) / 1000); }

@implementation YTMUSoundLabels

+ (NSArray<NSString *> *)themeNames {
    return @[@"action", @"adventure", @"advertising", @"background", @"ballad", @"calm", @"children", @"christmas",
             @"commercial", @"cool", @"corporate", @"dark", @"deep", @"documentary", @"drama", @"dramatic", @"dream",
             @"emotional", @"energetic", @"epic", @"fast", @"film", @"fun", @"funny", @"game", @"groovy", @"happy",
             @"heavy", @"holiday", @"hopeful", @"inspiring", @"love", @"meditative", @"melancholic", @"melodic",
             @"motivational", @"movie", @"nature", @"party", @"positive", @"powerful", @"relaxing", @"retro",
             @"romantic", @"sad", @"sexy", @"slow", @"soft", @"soundscape", @"space", @"sport", @"summer", @"trailer",
             @"travel", @"upbeat", @"uplifting"];
}

+ (NSArray<NSString *> *)instrumentNames {
    return @[@"accordion", @"acousticbassguitar", @"acousticguitar", @"bass", @"beat", @"bell", @"bongo", @"brass",
             @"cello", @"clarinet", @"classicalguitar", @"computer", @"doublebass", @"drummachine", @"drums",
             @"electricguitar", @"electricpiano", @"flute", @"guitar", @"harmonica", @"harp", @"horn", @"keyboard",
             @"oboe", @"orchestra", @"organ", @"pad", @"percussion", @"piano", @"pipeorgan", @"rhodes", @"sampler",
             @"saxophone", @"strings", @"synthesizer", @"trombone", @"trumpet", @"viola", @"violin", @"voice"];
}

+ (instancetype)labelsWithStyles:(NSData *)styles heads:(NSData *)heads embedding:(NSData *)embedding
                      vocabulary:(NSDictionary *)vocabulary {
    if (![vocabulary isKindOfClass:[NSDictionary class]]) return nil;
    NSArray *styleNames = vocabulary[@"styles"], *headList = vocabulary[@"heads"];
    if (![styleNames isKindOfClass:[NSArray class]] || ![headList isKindOfClass:[NSArray class]] || !styleNames.count) return nil;
    NSUInteger styleCount = styles.length / sizeof(float), headFloats = heads.length / sizeof(float);
    if (styleCount != styleNames.count || embedding.length != kFingerprintSize * sizeof(float)) return nil;
    if (!Finite(styles) || !Finite(heads) || !Finite(embedding)) return nil;
    const float *s = styles.bytes, *h = heads.bytes, *e = embedding.bytes;

    YTMUSoundLabels *labels = [YTMUSoundLabels new];
    NSMutableDictionary<NSString *, NSNumber *> *moods = [NSMutableDictionary dictionary];
    NSUInteger offset = 0;
    for (NSDictionary *head in headList) {
        if (![head isKindOfClass:[NSDictionary class]]) return nil;
        NSString *name = head[@"name"];
        NSArray *classes = head[@"classes"];
        if (![name isKindOfClass:[NSString class]] || ![classes isKindOfClass:[NSArray class]] || !classes.count) return nil;
        NSUInteger n = classes.count;
        if (offset + n > headFloats) return nil;
        BOOL themes = [name isEqualToString:@"themes"], instruments = [name isEqualToString:@"instruments"];
        if (themes || instruments) { // tag scores, one byte each
            if (![classes isEqualToArray:themes ? [self themeNames] : [self instrumentNames]]) return nil;
            NSMutableData *bytes = [NSMutableData dataWithLength:n];
            uint8_t *b = bytes.mutableBytes;
            for (NSUInteger i = 0; i < n; i++) b[i] = (uint8_t)lround(Clamp01(h[offset + i]) * 255);
            if (themes) labels.themes = bytes;
            else labels.instruments = bytes;
        } else if (n == 1) { // a score
            moods[name] = Rounded(Clamp01(h[offset]));
        } else { // yes/no: the chance of the "yes" class
            NSNumber *yes = head[@"positive"];
            if (![yes isKindOfClass:[NSNumber class]] || yes.unsignedIntegerValue >= n) return nil;
            moods[name] = Rounded(Clamp01(h[offset + yes.unsignedIntegerValue]));
        }
        offset += n;
    }
    if (offset != headFloats) return nil;
    labels.moods = moods;

    NSMutableArray<NSString *> *top = [NSMutableArray array];
    NSMutableArray<NSNumber *> *scores = [NSMutableArray array];
    NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
    for (NSUInteger k = 0; k < MIN(kTopStyles, styleCount); k++) {
        NSUInteger best = NSNotFound;
        for (NSUInteger i = 0; i < styleCount; i++)
            if (![taken containsIndex:i] && (best == NSNotFound || s[i] > s[best])) best = i;
        [taken addIndex:best];
        if (![styleNames[best] isKindOfClass:[NSString class]]) return nil;
        [top addObject:styleNames[best]];
        [scores addObject:Rounded(Clamp01(s[best]))];
    }
    labels.styles = top;
    labels.styleScores = scores;

    // Only the direction matters (similarity is a cosine), so scale the largest value to 127.
    float largest = 0;
    for (NSUInteger i = 0; i < kFingerprintSize; i++) largest = MAX(largest, fabsf(e[i]));
    if (largest > 0) {
        NSMutableData *fp = [NSMutableData dataWithLength:kFingerprintSize];
        int8_t *q = fp.mutableBytes;
        for (NSUInteger i = 0; i < kFingerprintSize; i++) q[i] = (int8_t)lrintf(e[i] / largest * 127);
        labels.fingerprint = fp;
    }
    return labels;
}

- (NSDictionary *)dictionaryValue {
    NSMutableDictionary *d = [@{@"v": @(kLabelsVersion), @"m": self.moods ?: @{}} mutableCopy];
    if (self.styles.count && self.styles.count == self.styleScores.count) {
        d[@"s"] = self.styles;
        d[@"ss"] = self.styleScores;
    }
    if (self.themes) d[@"t"] = self.themes;
    if (self.instruments) d[@"i"] = self.instruments;
    if (self.fingerprint) d[@"fp"] = self.fingerprint;
    return d;
}

static NSData *DataOfLength(id value, NSUInteger length) {
    return [value isKindOfClass:[NSData class]] && [value length] == length ? value : nil;
}

+ (instancetype)labelsWithDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || ![d[@"v"] isKindOfClass:[NSNumber class]] ||
        [d[@"v"] integerValue] != kLabelsVersion || ![d[@"m"] isKindOfClass:[NSDictionary class]])
        return nil;
    YTMUSoundLabels *labels = [YTMUSoundLabels new];
    NSMutableDictionary *moods = [NSMutableDictionary dictionary];
    NSDictionary *m = d[@"m"];
    for (id k in m)
        if ([k isKindOfClass:[NSString class]] && [m[k] isKindOfClass:[NSNumber class]] && isfinite([m[k] doubleValue]))
            moods[k] = m[k];
    labels.moods = moods;
    NSArray *styles = d[@"s"], *scores = d[@"ss"];
    BOOL ok = [styles isKindOfClass:[NSArray class]] && [scores isKindOfClass:[NSArray class]] && styles.count == scores.count;
    for (NSUInteger i = 0; ok && i < styles.count; i++)
        ok = [styles[i] isKindOfClass:[NSString class]] && [scores[i] isKindOfClass:[NSNumber class]];
    labels.styles = ok ? styles : @[];
    labels.styleScores = ok ? scores : @[];
    labels.themes = DataOfLength(d[@"t"], [self themeNames].count);
    labels.instruments = DataOfLength(d[@"i"], [self instrumentNames].count);
    labels.fingerprint = DataOfLength(d[@"fp"], kFingerprintSize);
    return labels;
}

- (double)mood:(NSString *)name {
    NSNumber *v = self.moods[name.lowercaseString ?: @""];
    return v ? v.doubleValue : -1;
}

static double Tag(NSData *bytes, NSArray<NSString *> *names, NSString *name) {
    NSUInteger i = [names indexOfObject:name.lowercaseString ?: @""];
    if (i == NSNotFound || bytes.length != names.count) return -1;
    return ((const uint8_t *)bytes.bytes)[i] / 255.0;
}

- (double)theme:(NSString *)name { return Tag(self.themes, [YTMUSoundLabels themeNames], name); }
- (double)instrument:(NSString *)name { return Tag(self.instruments, [YTMUSoundLabels instrumentNames], name); }

- (double)similarityTo:(YTMUSoundLabels *)other {
    NSData *a = self.fingerprint, *b = other.fingerprint;
    if (a.length != kFingerprintSize || b.length != kFingerprintSize) return 0;
    const int8_t *x = a.bytes, *y = b.bytes;
    double dot = 0, nx = 0, ny = 0;
    for (NSUInteger i = 0; i < kFingerprintSize; i++) {
        dot += x[i] * y[i];
        nx += x[i] * x[i];
        ny += y[i] * y[i];
    }
    return nx > 0 && ny > 0 ? dot / sqrt(nx * ny) : 0;
}

@end
