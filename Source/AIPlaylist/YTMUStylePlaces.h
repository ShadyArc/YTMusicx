#import "YTMUSoundLabels.h"

// Where a style comes in the music model's list of 400 for a song: 0 is the one it sounds most like.
// Worked out from the fingerprint saved with the song, so those heard long ago have it too.
//
// Measured on 3,500 songs whose artists named the style: theirs is among the first 8 for 66% and
// past the 40th for 8%; for songs of other styles that's 15% and 56%.
FOUNDATION_EXPORT const NSInteger YTMUStyleNear; // before this it sounds like it
FOUNDATION_EXPORT const NSInteger YTMUStyleFar;  // from here on it sounds like something else

// The best place among the styles `pattern` matches, in lowercase, as "jazz / bop". NSNotFound
// when the song wasn't heard.
FOUNDATION_EXPORT NSInteger YTMUStylePlace(YTMUSoundLabels *sound, NSString *pattern);
// How many of the 400 it matches. One of rock's many comes near in any song, so for those a near
// place says nothing.
FOUNDATION_EXPORT NSUInteger YTMUStylesMatching(NSString *pattern);
