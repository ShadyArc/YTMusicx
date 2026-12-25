#import <Foundation/Foundation.h>

@class YTMUTrack;

// Finding artists in what someone typed: the ones in their music, well-known ones, what
// people call them ("arr", "juice world") and small misspellings.
@interface YTMUArtistNames : NSObject

// Lowercase, accents folded, punctuation as single spaces:
// "Juice WRLD" -> "juice wrld", "P!nk" -> "pink", "A$AP Rocky" -> "asap rocky".
+ (NSString *)normalized:(NSString *)name;
// Whether a normalized name occurs in normalized text as whole words, or for longer names
// with the spaces ignored ("juicewrld").
+ (BOOL)name:(NSString *)name occursIn:(NSString *)text;
// "Juice WRLD & Marshmello" -> the whole line and each name in it.
+ (NSArray<NSString *> *)partsOf:(NSString *)line;
// Those of the songs that are by them, alone or with others. "Queen" isn't "Queen Latifah".
+ (NSArray<YTMUTrack *> *)songs:(NSArray<YTMUTrack *> *)tracks by:(NSString *)artist;

// The artists in the user's music. Call once the library is loaded.
+ (void)learnFrom:(NSArray<YTMUTrack *> *)tracks;

// A normalized phrase that can't be an artist: every word describes music, or is a number.
+ (BOOL)isPlain:(NSString *)normalized;

// The artist a phrase names, as their music (or everyone) writes it. Nil for plain words.
// With `loosely`, also first names and misspellings: only where an artist is clearly meant
// ("songs by anirud", "no kendrik").
+ (NSString *)artistNamed:(NSString *)phrase loosely:(BOOL)loosely;
// Songs by them in the user's music.
+ (NSInteger)songsBy:(NSString *)artist;

// The text with every artist it names replaced by a stand-in word, so "the 1975" isn't a year
// and "florence and the machine" isn't two names. *names: stand-in -> artist.
+ (NSString *)standIns:(NSString *)text names:(NSDictionary<NSString *, NSString *> **)names;
+ (NSString *)text:(NSString *)text withNames:(NSDictionary<NSString *, NSString *> *)names;
@end
