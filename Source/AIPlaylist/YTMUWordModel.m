#import "YTMUWordModel.h"
#import "../Utils/NSBundle+YTMU.h"
#import "MusicModel/mx_words.h"

#include <math.h>

// The readers in words.mxw, in order.
enum { kFeelings = 0 };

@implementation YTMUWordModel

+ (mx_words *)model {
    static mx_words *model; static NSData *file; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [[NSBundle.ytmu_defaultBundle.bundlePath stringByAppendingPathComponent:@"MusicModel"] stringByAppendingPathComponent:@"words.mxw"];
        // Mapped, and kept that way: iOS reads in the parts that are used and can drop them again.
        file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        model = file ? mx_words_load(file.bytes, file.length) : NULL;
    });
    return model;
}

+ (NSString *)plain:(NSString *)phrase {
    NSString *t = [phrase.lowercaseString decomposedStringWithCanonicalMapping];
    return [[t componentsSeparatedByCharactersInSet:[NSCharacterSet nonBaseCharacterSet]] componentsJoinedByString:@""];
}

+ (BOOL)feelingOf:(NSString *)phrase energy:(double *)energy valence:(double *)valence {
    *energy = *valence = -1;
    mx_words *model = [self model];
    NSString *plain = [self plain:phrase];
    if (!model || !plain.length || mx_words_outputs(model, kFeelings) != 4) return NO;
    float numbers[mx_words_dim(model)], says[4]; // energy, mood, and whether it says anything about each
    if (mx_words_embed(model, plain.UTF8String, numbers)) return NO;
    mx_words_read(model, kFeelings, numbers, says);
    for (int i = 0; i < 4; i++) if (!isfinite(says[i])) return NO;
    // Where to believe it, measured on phrases it wasn't taught: right about the energy of 86%, and
    // energy made up for 8% of those that say nothing of it; the mood of 70%, made up for 7%.
    double e = MIN(1.0, MAX(0.0, says[0])), v = MIN(1.0, MAX(0.0, says[1]));
    // Words it only knows in scraps ("asdfgh") come out in the middle; the ones it has met don't ("kuthu").
    int ids[128], pieces = mx_words_tokens(model, plain.UTF8String, ids, 128) - 2;
    NSUInteger letters = [[plain componentsSeparatedByCharactersInSet:[[NSCharacterSet letterCharacterSet] invertedSet]] componentsJoinedByString:@""].length;
    BOOL scraps = pieces * 5 > (int)letters * 2;
    if (says[2] > (fabs(e - 0.5) >= 0.08 ? 0.7 : 0.8) && (!scraps || fabs(e - 0.5) >= 0.2)) *energy = e;
    if (says[3] > 0.6 && fabs(v - 0.52) >= (scraps ? 0.2 : 0.08)) *valence = v;
    return *energy >= 0 || *valence >= 0;
}

@end
