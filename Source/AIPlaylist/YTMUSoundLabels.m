#import "YTMUSoundLabels.h"
#import "YTMUHeardFeeling.h"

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

@implementation YTMUSoundLabels {
    double _energy, _valence;
    BOOL _felt; // both are worked out; set last, so another thread never sees them half done
}

@synthesize moods = _moods, fingerprint = _fingerprint;

- (void)setMoods:(NSDictionary<NSString *, NSNumber *> *)moods {
    _moods = [moods copy];
    __atomic_store_n(&_felt, NO, __ATOMIC_RELEASE);
}

- (void)setFingerprint:(NSData *)fingerprint {
    _fingerprint = [fingerprint copy];
    __atomic_store_n(&_felt, NO, __ATOMIC_RELEASE);
}

- (instancetype)init {
    if ((self = [super init])) { _keyTonic = -1; _keyMode = -1; _keyClarity = -1; }
    return self;
}

- (BOOL)hasKey {
    return self.keyTonic >= 0 && self.keyTonic <= 11 && (self.keyMode == 0 || self.keyMode == 1) &&
           self.keyClarity >= 0 && self.keyClarity <= 1;
}

- (BOOL)keyMeasured {
    return [self hasKey] || (self.keyTonic == -1 && self.keyMode == -1 && self.keyClarity == 0);
}

- (NSString *)keyName {
    if (![self hasKey]) return nil;
    NSArray *names = @[@"C", @"C#", @"D", @"Eb", @"E", @"F", @"F#", @"G", @"Ab", @"A", @"Bb", @"B"];
    return [NSString stringWithFormat:@"%@ %@", names[self.keyTonic], self.keyMode ? @"minor" : @"major"];
}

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
    if ([self keyMeasured]) d[@"k"] = @[@(self.keyTonic), @(self.keyMode), Rounded(self.keyClarity)];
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
    NSArray *key = d[@"k"];
    if ([key isKindOfClass:[NSArray class]] && key.count == 3 && [key[0] isKindOfClass:[NSNumber class]] &&
        [key[1] isKindOfClass:[NSNumber class]] && [key[2] isKindOfClass:[NSNumber class]]) {
        labels.keyTonic = [key[0] integerValue]; labels.keyMode = [key[1] integerValue]; labels.keyClarity = [key[2] doubleValue];
        if (![labels keyMeasured]) { labels.keyTonic = -1; labels.keyMode = -1; labels.keyClarity = -1; }
    }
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

#pragma mark - Matching

static const double kSure = 0.8;

- (double)energyByMoods {
    double relaxed = [self mood:@"relaxed"], up = 0;
    int n = 0;
    for (NSString *k in @[@"aggressive", @"party", @"danceable"]) {
        double v = [self mood:k];
        if (v >= 0) { up += v; n++; }
    }
    return relaxed < 0 || !n ? -1 : Clamp01(0.5 + 0.5 * (up / n - relaxed));
}

- (double)valenceByMoods {
    double happy = [self mood:@"happy"], sad = [self mood:@"sad"];
    return happy < 0 || sad < 0 ? -1 : Clamp01(0.5 + 0.5 * (happy - sad));
}

// Asked for very often while a playlist is put in order, so worked out once.
- (void)feel {
    if (__atomic_load_n(&_felt, __ATOMIC_ACQUIRE)) return;
    double energy = [self energyByMoods], valence = [self valenceByMoods];
    YTMUHeardFeeling(self.fingerprint, &energy, &valence);
    _energy = energy;
    _valence = valence;
    __atomic_store_n(&_felt, YES, __ATOMIC_RELEASE);
}

- (double)energy { [self feel]; return _energy; }
- (double)valence { [self feel]; return _valence; }

- (NSInteger)instrumental {
    double voice = [self mood:@"voice"];
    return voice < 0 ? -1 : voice >= kSure ? 0 : voice <= 1 - kSure ? 1 : -1;
}

- (NSString *)singer {
    double female = [self mood:@"female"];
    if ([self instrumental] != 0 || female < 0) return nil;
    return female >= kSure ? @"female" : female <= 1 - kSure ? @"male" : nil;
}

- (NSArray<NSString *> *)genreWords {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN((NSUInteger)3, MIN(self.styles.count, self.styleScores.count)); i++) {
        if (self.styleScores[i].doubleValue < 0.1) continue;
        NSArray *parts = [self.styles[i].lowercaseString componentsSeparatedByString:@"---"];
        NSString *style = parts.lastObject, *family = parts.count > 1 ? parts.firstObject : nil;
        // "Folk, World, & Country" says nothing by itself: a Bollywood song isn't country.
        BOOL vague = !family || [family hasPrefix:@"folk, world"];
        [out addObject:vague ? style : [NSString stringWithFormat:@"%@ / %@", family, style]];
    }
    return out;
}

// What the labels should be for a mood word: the yes/no moods are the model's surest; the
// mood and theme tags ("t:") are weaker, so they count for less.
static NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *MoodTargets(void) {
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *happy = @{@"happy": @1, @"sad": @-1, @"t:happy": @0.5, @"t:positive": @0.5};
        NSDictionary *uplifting = @{@"happy": @1, @"sad": @-0.5, @"t:uplifting": @0.5, @"t:inspiring": @0.5, @"t:hopeful": @0.5};
        NSDictionary *summer = @{@"happy": @1, @"sad": @-0.5, @"t:summer": @0.5};
        NSDictionary *sad = @{@"sad": @1, @"happy": @-1, @"t:sad": @0.5, @"t:melancholic": @0.5};
        NSDictionary *melancholic = @{@"sad": @1, @"happy": @-0.5, @"t:melancholic": @1};
        NSDictionary *chill = @{@"relaxed": @1, @"aggressive": @-1, @"party": @-0.5, @"t:calm": @0.5, @"t:relaxing": @0.5};
        NSDictionary *calm = @{@"relaxed": @1, @"aggressive": @-1, @"t:calm": @0.5};
        NSDictionary *soft = @{@"relaxed": @1, @"aggressive": @-1, @"t:soft": @0.5};
        NSDictionary *cozy = @{@"relaxed": @1, @"aggressive": @-1, @"acoustic": @0.5, @"t:soft": @0.5};
        NSDictionary *energetic = @{@"relaxed": @-1, @"danceable": @0.5, @"party": @0.5, @"t:energetic": @0.5, @"t:powerful": @0.5};
        NSDictionary *workout = @{@"relaxed": @-1, @"danceable": @0.5, @"aggressive": @0.5, @"t:energetic": @0.5, @"t:sport": @0.5, @"t:motivational": @0.5};
        NSDictionary *angry = @{@"aggressive": @1, @"relaxed": @-1, @"happy": @-0.5, @"t:heavy": @0.5};
        table = @{@"happy": happy, @"feel-good": happy, @"cheerful": happy, @"joyful": happy,
                  @"fun": @{@"happy": @0.5, @"party": @0.5, @"t:fun": @1},
                  @"uplifting": uplifting, @"hopeful": uplifting, @"inspiring": uplifting,
                  @"upbeat": @{@"happy": @0.5, @"party": @0.5, @"danceable": @0.5, @"relaxed": @-0.5, @"t:upbeat": @0.5},
                  @"sunny": summer, @"summer": summer, @"beach": summer,
                  @"sad": sad, @"heartbroken": sad, @"heartbreak": sad, @"melancholic": melancholic, @"melancholy": melancholic,
                  @"emotional": @{@"sad": @0.5, @"t:emotional": @1},
                  @"dark": @{@"happy": @-1, @"t:dark": @1},
                  @"moody": @{@"happy": @-0.5, @"sad": @0.5, @"t:dark": @0.5, @"t:melancholic": @0.5},
                  @"chill": chill, @"chilled": chill, @"relaxed": chill, @"relaxing": chill, @"laid-back": chill,
                  @"calm": calm, @"peaceful": calm, @"mellow": soft, @"soft": soft, @"gentle": soft, @"lazy": soft,
                  @"cozy": cozy, @"café": cozy, @"dinner": cozy,
                  @"sleepy": @{@"relaxed": @1, @"aggressive": @-1, @"party": @-1, @"danceable": @-0.5, @"t:calm": @0.5, @"t:soft": @0.5},
                  @"meditative": @{@"relaxed": @1, @"aggressive": @-1, @"voice": @-0.5, @"t:meditative": @1},
                  @"focused": @{@"relaxed": @0.5, @"aggressive": @-0.5, @"party": @-0.5},
                  @"energetic": energetic, @"hype": energetic, @"intense": energetic,
                  @"pumped": workout, @"running": workout, @"workout": workout,
                  @"party": @{@"party": @1, @"danceable": @1, @"relaxed": @-0.5, @"t:party": @0.5},
                  @"dance": @{@"danceable": @1, @"party": @0.5, @"relaxed": @-0.5},
                  @"club": @{@"danceable": @1, @"party": @0.5, @"electronic": @0.5, @"relaxed": @-0.5},
                  @"angry": angry, @"aggressive": angry, @"heavy": angry,
                  @"romantic": @{@"aggressive": @-0.5, @"t:romantic": @1, @"t:love": @0.5},
                  @"sexy": @{@"danceable": @0.5, @"t:sexy": @1},
                  @"dreamy": @{@"relaxed": @0.5, @"aggressive": @-0.5, @"t:dream": @1},
                  @"epic": @{@"relaxed": @-0.5, @"t:epic": @1, @"t:dramatic": @0.5, @"t:powerful": @0.5},
                  @"groovy": @{@"danceable": @1, @"t:groovy": @1},
                  @"slow": @{@"relaxed": @0.5, @"danceable": @-0.5, @"t:slow": @1},
                  @"acoustic": @{@"acoustic": @1, @"electronic": @-1}};
    });
    return table;
}

+ (NSDictionary<NSString *, NSNumber *> *)targetsForWords:(NSArray<NSString *> *)words {
    NSDictionary *table = MoodTargets();
    NSMutableDictionary<NSString *, NSNumber *> *out = [NSMutableDictionary dictionary];
    void (^add)(NSDictionary *) = ^(NSDictionary *targets) {
        for (NSString *k in targets) out[k] = @([out[k] doubleValue] + [targets[k] doubleValue]);
    };
    for (id word in words) {
        if (![word isKindOfClass:[NSString class]]) continue;
        NSString *w = [word lowercaseString];
        if (table[w]) { add(table[w]); continue; }
        for (NSString *part in [w componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -/"]])
            if (part.length && table[part]) add(table[part]);
    }
    return out;
}

// Where a tag stands among the song's tags: 1 for its strongest, -1 for its weakest; NAN unknown.
static double Standing(NSData *bytes, NSArray<NSString *> *names, NSString *name) {
    NSUInteger i = [names indexOfObject:name], n = names.count;
    if (i == NSNotFound || bytes.length != n || n < 2) return NAN;
    const uint8_t *b = bytes.bytes;
    NSUInteger above = 0;
    for (NSUInteger k = 0; k < n; k++) if (b[k] > b[i]) above++;
    return 1 - 2.0 * above / (n - 1);
}

- (double)fitTo:(NSDictionary<NSString *, NSNumber *> *)targets {
    return [self fitTo:targets compared:NULL];
}

- (double)fitTo:(NSDictionary<NSString *, NSNumber *> *)targets compared:(BOOL *)compared {
    double sum = 0, weight = 0;
    for (NSString *key in targets) {
        double w = targets[key].doubleValue, v;
        if (w == 0) continue;
        if ([key hasPrefix:@"t:"]) {
            v = Standing(self.themes, [YTMUSoundLabels themeNames], [key substringFromIndex:2]);
        } else {
            double m = [self mood:key];
            v = m < 0 ? NAN : 2 * m - 1;
        }
        if (isnan(v)) continue;
        sum += (w > 0 ? v : -v) * fabs(w);
        weight += fabs(w);
    }
    if (compared) *compared = weight > 0;
    return weight > 0 ? sum / weight : 0;
}

@end
