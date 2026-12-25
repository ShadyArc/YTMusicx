#import <Foundation/Foundation.h>
#import "YTMUSongFeatures.h"

// What a song's language was told by, from least to most sure.
typedef NS_ENUM(NSInteger, YTMULanguageSign) {
    YTMULanguageUnknown,
    YTMULanguageByWords,    // its words, in English letters: those often fool the reader
    YTMULanguageByArtist,   // what its artist sings in
    YTMULanguageBySearch,   // it came up searching in that language
    YTMULanguageByLetters,  // letters several languages are written in: most likely this one
    YTMULanguageSure
};

// The language a text is written in, by its letters; nil for English letters, which say nothing.
FOUNDATION_EXPORT NSString *YTMUScriptLanguage(NSString *text);
// Languages normally written in English letters.
FOUNDATION_EXPORT BOOL YTMUWrittenInLatin(NSString *code);
// Swedish and Norwegian, Spanish and Portuguese: one is easily taken for the other.
FOUNDATION_EXPORT BOOL YTMULanguagesAlike(NSString *a, NSString *b);

// A song's language from the best sign there is. `text`: its title and artist; `searched`: the language of the
// search that found it; `byArtist`: what its artist sings in. All may be nil.
FOUNDATION_EXPORT NSString *YTMUSongLanguageBy(YTMUSongFeatures *f, NSString *text, NSString *searched, NSString *byArtist, YTMULanguageSign *by);
FOUNDATION_EXPORT NSString *YTMUSongLanguage(YTMUSongFeatures *f, NSString *text, NSString *searched, NSString *byArtist);
// 1 = one of those languages, -1 = another one, 0 = can't be told.
FOUNDATION_EXPORT NSInteger YTMULanguageMatch(NSString *language, BOOL onlyLetters, NSArray<NSString *> *wanted);
