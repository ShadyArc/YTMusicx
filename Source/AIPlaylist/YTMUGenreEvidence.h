#import <Foundation/Foundation.h>

// What one source says of a song being of a genre, from least to most.
typedef NS_ENUM(NSInteger, YTMUSays) {
    YTMUSaysNothing,  // it has nothing on the song
    YTMUSaysNo,
    YTMUSaysMaybe,    // a wider name: "rap" for drill; or a sound close to it: trap for drill
    YTMUSaysLikely,   // a wider name that mostly is this genre: "dance" for edm
    YTMUSaysYes
};

// The genres a store files it under ("rap/hip hop", "asian music").
FOUNDATION_EXPORT YTMUSays YTMUStoreSays(NSArray<NSString *> *names, NSString *genre);
// The styles the music model hears in it ("electronic / electro house").
FOUNDATION_EXPORT YTMUSays YTMUSoundSays(NSArray<NSString *> *styles, NSString *genre);
// The model's styles that are this genre, or those and the ones close to it, as a pattern for
// YTMUStylePlace; nil when it has none.
FOUNDATION_EXPORT NSString *YTMUGenreStyles(NSString *genre, BOOL andClose);
// The languages a genre is sung in, when that makes it what it is ("k-pop"); nil for the others.
FOUNDATION_EXPORT NSArray<NSString *> *YTMUSceneLanguages(NSString *genre);
// Whether a language has a music scene of its own, which someone asking for "techno" or "rap" would name.
FOUNDATION_EXPORT BOOL YTMUHasOwnScene(NSString *language);
// Whether all of these are music for clubs: techno, house, EDM…
FOUNDATION_EXPORT BOOL YTMUIsClubMusic(NSArray<NSString *> *genres);
// The words that mean just this genre: "k-pop", "kpop", not "asian music".
FOUNDATION_EXPORT NSArray<NSString *> *YTMUGenreOwnWords(NSString *genre);
