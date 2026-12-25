#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// What everyday words feel like, read by a small language model that ships in the app (words.mxw).
// It's for what the word list doesn't have: "hookah lounge", "assembling furniture". Nothing is
// sent anywhere. Takes about a twentieth of a second for a phrase, so not for the main thread.
@interface YTMUWordModel : NSObject
// Energy and mood (0 to 1); -1 for one the words say nothing about. NO when that's both.
+ (BOOL)feelingOf:(NSString *)phrase energy:(double *)energy valence:(double *)valence;
@end

NS_ASSUME_NONNULL_END
