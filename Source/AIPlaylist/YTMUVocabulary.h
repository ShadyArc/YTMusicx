#import <Foundation/Foundation.h>

// What a word says about how music should feel. Weights: 1 when that's what the word is about,
// less when it's only implied ("upbeat" is about energy, "heartbreak" about mood), 0 for nothing.
@interface YTMUFeelingWord : NSObject
@property (nonatomic, copy) NSString *label;   // "sleepy", as YTMUSoundLabels knows moods
@property (nonatomic, copy) NSString *pattern; // the words that mean it
@property (nonatomic) double energy, energyWeight, valence, valenceWeight;
@end

// A style within a genre: "soft rock", "deep house". The music model tells these apart.
@interface YTMUStyle : NSObject
@property (nonatomic, copy) NSString *name, *genre; // "soft rock", "rock"
@property (nonatomic, copy) NSString *pattern;      // the words that ask for it
@property (nonatomic, copy) NSString *heard;        // what the music model calls it, in lowercase
@end

// The words requests are read with.
@interface YTMUVocabulary : NSObject
// Genre -> the words that mean it in a song's details.
+ (NSDictionary<NSString *, NSArray<NSString *> *> *)genres;
// The genres a request names, in the order they're looked for. *rest gets the text without them.
+ (NSArray<NSString *> *)genresAskedIn:(NSString *)text rest:(NSString **)rest;
// The genres that go with one, closest first; and whether a request means it that broadly: "techno", "rock and stuff", not "only techno".
+ (NSArray<NSString *> *)genresWith:(NSString *)genre;
+ (BOOL)isGenre:(NSString *)genre meantBroadlyIn:(NSString *)text;

// The same for styles.
+ (NSArray<YTMUStyle *> *)stylesAskedIn:(NSString *)text rest:(NSString **)rest;
+ (YTMUStyle *)styleNamed:(NSString *)name;
@property (class, nonatomic, readonly) NSArray<YTMUStyle *> *styles;

// Names people type for languages -> ISO 639-1 code, and code -> name.
+ (NSDictionary<NSString *, NSString *> *)languages;
+ (NSDictionary<NSString *, NSString *> *)languageNames;

+ (NSArray<YTMUFeelingWord *> *)feelings;
// Single words with a feeling: they describe music, so they don't name an artist.
+ (NSSet<NSString *> *)feelingWords;

// A long word with one slip put right ("instrumnetal"), nil when it's fine or unknown.
+ (NSString *)corrected:(NSString *)word;

// Well-known artists and what people call them, normalized ("ar rahman", "kanye") -> the name.
+ (NSDictionary<NSString *, NSString *> *)knownArtists;
// Those whose name is an everyday word or phrase ("queen"): only an artist where one is clearly meant.
+ (NSSet<NSString *> *)everydayNames;
@end
