#import <Foundation/Foundation.h>

// What someone said into the microphone, on its way to being a request like a typed one.
@interface YTMUSpoken : NSObject

// The words as they were meant: "um can I get like 30 wrap songs" -> "Can I get 30 rap songs".
// Fillers, stutters, music words the phone writes down wrong, and years said in words.
+ (NSString *)written:(NSString *)heard;

// Of the ways the phone understood it, likeliest first: the first one, unless a later one names
// more artists of theirs. `names`: how many of their artists a text names.
+ (NSString *)bestOf:(NSArray<NSString *> *)heard names:(NSUInteger (^)(NSString *text))names;

// Words to listen for: their artists, most played first, then music words. 100 at most.
+ (NSArray<NSString *> *)hintsWithArtists:(NSArray<NSString *> *)artists;
@end

// When they've finished talking. Times in seconds, from any clock.
@interface YTMUSpeechPause : NSObject
- (instancetype)initAt:(NSTimeInterval)now;
- (void)heard:(NSString *)text at:(NSTimeInterval)now; // everything heard so far
- (BOOL)finishedAt:(NSTimeInterval)now;
@property (nonatomic, readonly) NSString *text; // everything said so far
@end
