#import "YTMUSongFeatures.h"

// What they said themselves is right about a song, under these names in YTMUSongFeatures.fixed.
// It wins over everything looked up or heard, and only they change it.
FOUNDATION_EXPORT NSString *const YTMUFixSpeed;    // beats a minute
FOUNDATION_EXPORT NSString *const YTMUFixKind;     // genres, as the stores name them: @[@"films/games"]
FOUNDATION_EXPORT NSString *const YTMUFixLanguage; // "ta"; "none": there are no words
FOUNDATION_EXPORT NSString *const YTMUFixFeel;     // @[energy, happiness], each 0-1
FOUNDATION_EXPORT NSString *const YTMUFixYear;
FOUNDATION_EXPORT NSString *const YTMUFixSinger;   // "female", "male", "group"; "none": nobody sings

@interface YTMUSongFeatures (Fixed)
- (NSArray<NSString *> *)kinds; // its genres: as fixed, else the store's
- (NSString *)sungIn;           // its language: as fixed, else as found in its words; nil without words, or when not known
- (NSInteger)cameOut;           // the year: as fixed, else the AI's when it knows the song, else the earliest seen; 0 = unknown
@end

// These with one of them said (or taken back: nil). "Nobody sings" and "no words" go together.
// nil when nothing is left.
FOUNDATION_EXPORT NSDictionary *YTMUFixesWith(NSDictionary *fixes, NSString *what, id value);
