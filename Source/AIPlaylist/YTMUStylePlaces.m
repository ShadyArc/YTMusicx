#import "YTMUStylePlaces.h"
#import "../Utils/NSBundle+YTMU.h"
#import "MusicModel/mx_styles.h"

const NSInteger YTMUStyleNear = 12;
const NSInteger YTMUStyleFar = 40;

// The model's last layer and its style names, read once.
static NSData *gLayer;
static NSArray<NSString *> *gNames;

static void Load(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *folder = [NSBundle.ytmu_defaultBundle.bundlePath stringByAppendingPathComponent:@"MusicModel"];
        NSData *layer = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"styles.mxs"]];
        NSData *json = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"labels.json"]];
        NSDictionary *labels = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
        NSArray *styles = [labels isKindOfClass:[NSDictionary class]] ? labels[@"styles"] : nil;
        if (![styles isKindOfClass:[NSArray class]] || !styles.count || mx_styles_count(layer.bytes, layer.length) != (int)styles.count) return;
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (id s in styles) {
            if (![s isKindOfClass:[NSString class]]) return;
            [names addObject:[[s lowercaseString] stringByReplacingOccurrencesOfString:@"---" withString:@" / "]];
        }
        gNames = [names copy];
        gLayer = layer;
    });
}

static NSIndexSet *Matching(NSString *pattern) {
    static NSMutableDictionary<NSString *, NSIndexSet *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSMutableDictionary dictionary]; });
    Load();
    if (!pattern.length || !gNames) return nil;
    @synchronized (known) {
        NSIndexSet *set = known[pattern];
        if (!set) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
            NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
            [gNames enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
                if ([re firstMatchInString:name options:0 range:NSMakeRange(0, name.length)]) [found addIndex:i];
            }];
            set = known[pattern] = [found copy];
        }
        return set;
    }
}

NSUInteger YTMUStylesMatching(NSString *pattern) {
    return Matching(pattern).count;
}

NSInteger YTMUStylePlace(YTMUSoundLabels *sound, NSString *pattern) {
    NSIndexSet *styles = Matching(pattern);
    if (!sound || !styles.count) return NSNotFound;
    NSData *places = sound.stylePlaces;
    if (!places && sound.fingerprint.length == 1280) {
        NSMutableData *d = [NSMutableData dataWithLength:gNames.count * sizeof(uint16_t)];
        BOOL worked = !mx_styles_places(gLayer.bytes, gLayer.length, sound.fingerprint.bytes, d.mutableBytes);
        places = sound.stylePlaces = worked ? d : [NSData data];
    }
    if (places.length != gNames.count * sizeof(uint16_t)) return NSNotFound;
    const uint16_t *place = places.bytes;
    NSInteger best = NSNotFound;
    for (NSUInteger i = styles.firstIndex; i != NSNotFound; i = [styles indexGreaterThanIndex:i]) best = MIN(best, place[i]);
    return best;
}
