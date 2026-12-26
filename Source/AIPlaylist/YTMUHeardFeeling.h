#import <Foundation/Foundation.h>

// How a song feels, 0 (calm, sad) to 1 (wild, happy), from its sound fingerprint: learned from
// songs people rated (MusicModel/mx_feel.h). The model's own yes/no moods alone agree with people
// far less, and hear nearly all of some countries' music as calm and sad.
//
// `energy` and `valence` hold what those moods say (-1 for nothing) and get what the fingerprint
// says. NO, leaving them, without a fingerprint to go by.
FOUNDATION_EXPORT BOOL YTMUHeardFeeling(NSData *fingerprint, double *energy, double *valence);
