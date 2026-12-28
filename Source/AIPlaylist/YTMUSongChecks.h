#import <Foundation/Foundation.h>
#import "YTMUSongFeatures.h"
#import "YTMUVibeQuery.h"

// How well a song fits what was asked for, best first. Songs are taken in this order, so a list only
// goes further down when it runs out.
typedef NS_ENUM(NSInteger, YTMUFit) {
    YTMUFitYes = 0,         // fits
    YTMUFitUnchecked = 1,   // can't be checked yet (its sound not heard, language in English letters, singer unknown…)
    YTMUFitClose = 2,       // just outside in how it feels: a little calmer, a little slower
    YTMUFitLoosened = 3,    // further outside: only to fill the list, and it's said
    YTMUFitIfChecked = 4,   // only once its year, language or speed is known to be right: not picked as it is, but worth looking up
    YTMUFitNo = 99,         // ruled out
};

// One thing asked for, checked against what's known of one song. Each returns how well it fits, and for
// anything but a yes puts in *why how it differs, to finish "3 songs are …" ("calmer than you asked").
// Plain functions of the song and the request: the engine puts them together.
FOUNDATION_EXPORT double YTMUEnergyOf(YTMUSongFeatures *f);   // 0-1: what the music model heard, else the estimate
FOUNDATION_EXPORT double YTMUValenceOf(YTMUSongFeatures *f);
// Made for dancing, with at most a few words of the song it's made of: heard as club music and not as sung
// all through. (That it has lyrics says nothing: those are the other song's.)
FOUNDATION_EXPORT BOOL YTMUIsClubTrack(YTMUSongFeatures *f);
// How much singing was asked for: `beat` is hardly any (none is fine too), `sung` songs to sing along to.
FOUNDATION_EXPORT YTMUFit YTMUCheckSinging(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why);
FOUNDATION_EXPORT NSInteger YTMUInstrumental(YTMUSongFeatures *f); // 1 no singing, 0 sung, -1 not known
FOUNDATION_EXPORT NSString *YTMUSinger(YTMUSongFeatures *f);  // "female", "male", "group" or nil
FOUNDATION_EXPORT BOOL YTMUGenreMatches(NSArray<NSString *> *songGenres, NSString *genre);

// How far a song is outside the energy and mood asked for (0: inside), and how likely it really is
// inside, 0-1: neither hearing it nor guessing is exact.
FOUNDATION_EXPORT double YTMUFeelingOff(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why);
FOUNDATION_EXPORT double YTMUFeelingCloseness(YTMUSongFeatures *f, YTMUVibeQuery *q);
FOUNDATION_EXPORT YTMUFit YTMUCheckFeeling(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why);
FOUNDATION_EXPORT YTMUFit YTMUCheckTempo(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why);
// `found`: it came up in a search for this genre.
FOUNDATION_EXPORT YTMUFit YTMUCheckGenre(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL found, NSString **why);
// "No metal": No when the store says so or it sounds like it, Unchecked while that isn't known.
// Whether the music model hears this style in it.
FOUNDATION_EXPORT BOOL YTMUSoundsLikeStyle(YTMUSongFeatures *f, NSString *style);
// The odds its sound gives for the best of these styles, as a natural logarithm: above 0 it speaks for
// one, below 0 against them all; 0 when it wasn't heard.
FOUNDATION_EXPORT double YTMUStyleOdds(YTMUSongFeatures *f, NSArray<NSString *> *styles);
// The same for a style within the genre ("soft rock"); `found`: by a search for that style; `around`:
// the odds the artist's other songs give.
FOUNDATION_EXPORT YTMUFit YTMUCheckStyle(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL found, double around, NSString **why);
FOUNDATION_EXPORT YTMUFit YTMUCheckGenresLeftOut(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why);
// Well-known or not is told by comparing: `low` and `high` are the ranks a third of the songs in question
// are under, and over.
FOUNDATION_EXPORT YTMUFit YTMUCheckPopularity(YTMUSongFeatures *f, YTMUVibeQuery *q, NSInteger low, NSInteger high, NSString **why);
FOUNDATION_EXPORT YTMUFit YTMUCheckThemes(YTMUSongFeatures *f, NSString *title, YTMUVibeQuery *q, BOOL found, NSString **why);
// Live, remix, sped up…: when asked for, only those; when not, never a new song that is one.
FOUNDATION_EXPORT YTMUFit YTMUCheckVersion(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL theirs, NSString **why);
