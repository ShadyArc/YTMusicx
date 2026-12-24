#import <Foundation/Foundation.h>
#import "YTMUSongFeatures.h"

// How likely the change from one song to the next can be a mix, beat to beat, 0 to 1: by the
// best that's known of their speeds. That's what the beat finder heard of `from`'s ending and
// `to`'s start when they were played, else what it measured in their previews, else Deezer's word.
double YTMUMixChance(YTMUSongFeatures *from, YTMUSongFeatures *to);
