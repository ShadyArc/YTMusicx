#import <Foundation/Foundation.h>

// What someone said into the microphone, on its way to being a request like a typed one.
@interface YTMUSpoken : NSObject

// The words as they were meant: "um can I get like 30 wrap songs" -> "Can I get 30 rap songs".
// Fillers, stutters, music words the phone writes down wrong, and years said in words.
+ (NSString *)written:(NSString *)heard;

// Of the ways the phone understood it, likeliest first: the first one, unless a later one names
// more artists of theirs. `names`: how many of their artists a text names.
+ (NSString *)bestOf:(NSArray<NSString *> *)heard names:(NSUInteger (^)(NSString *text))names;

// What was said, after what the box has already: "songs like" + "Mira Sol", "rap songs" + "Make it 20" -> "rap songs, make it 20".
+ (NSString *)adding:(NSString *)said to:(NSString *)typed;

// How much of the text heard so far stands: up to the first word that wasn't there, or was another one, a moment ago.
+ (NSUInteger)standing:(NSString *)heard since:(NSString *)before;

// Words to listen for: their artists, most played first, then music words. 100 at most.
+ (NSArray<NSString *> *)hintsWithArtists:(NSArray<NSString *> *)artists;

// The one of Apple's languages ("en-IN") to listen in: the language chosen ("ta"; "" for the phone's own),
// in the accent of where they are when there is one.
+ (NSString *)localeFor:(NSString *)chosen of:(NSArray<NSString *> *)locales phone:(NSArray<NSString *> *)preferred region:(NSString *)region;
+ (NSArray<NSString *> *)languagesOf:(NSArray<NSString *> *)locales; // each once
@end

// When they've finished talking. Times in seconds, from any clock.
@interface YTMUSpeechPause : NSObject
- (instancetype)initAt:(NSTimeInterval)now;
- (void)heard:(NSString *)text at:(NSTimeInterval)now; // everything heard so far
- (BOOL)finishedAt:(NSTimeInterval)now;
@property (nonatomic, readonly) NSString *text; // everything said so far
@end
