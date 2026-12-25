#import <Foundation/Foundation.h>
#import "YTMUAccount.h"
#import "YTMUSongFeatures.h"
#import "YTMUUsual.h"
#import "YTMUVibeQuery.h"
#import "YTMUChips.h"

// What someone wants remembered for every new playlist ("no songs over 6 minutes"), and what their own
// words mean ("when I say gym, I mean fast kuthu"). One per account (rules.json). A request always wins:
// no rule holds back what it asks for.

@interface YTMURule : NSObject
@property (nonatomic, copy, readonly) NSString *text; // as they said it: "No songs over 6 minutes"
@property (nonatomic, readonly) BOOL on;
@end

@interface YTMUOwnWord : NSObject
@property (nonatomic, copy, readonly) NSString *word;    // "gym", in small letters
@property (nonatomic, copy, readonly) NSString *meaning; // as they said it
@end

@interface YTMURules : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in
@property (nonatomic, readonly) YTMUUsual *usual; // how their new playlists start out

@property (nonatomic, copy, readonly) NSArray<YTMURule *> *rules; // in the order added
// nil when it's remembered, else why it can't be. What the phone can't read an AI may, with a key:
// that takes seconds, so not on the main thread.
- (NSString *)remember:(NSString *)words;
- (void)set:(YTMURule *)rule on:(BOOL)on;
- (void)forget:(YTMURule *)rule;
- (void)putBack:(YTMURule *)rule; // one forgotten, as it was
@property (class, nonatomic, readonly) NSArray<NSString *> *ideas; // rules to offer

@property (nonatomic, copy, readonly) NSArray<YTMUOwnWord *> *words;
- (NSString *)teach:(NSString *)word means:(NSString *)meaning; // nil when it's learned, else why it can't be
- (void)forgetWord:(NSString *)word;
// "Gym means fast kuthu", "when I say gym I mean…": YES when it teaches a word.
+ (BOOL)readWord:(NSString **)word means:(NSString **)meaning in:(NSString *)sentence;

// The request with what their words mean put in; itself when it has none of them.
- (NSString *)meant:(NSString *)request;
- (NSString *)changed:(NSString *)change; // the same for a change to a list
// Reads a request with their words in mind (YTMUVibeInterpreter). `said` is still what they typed.
- (YTMUVibeQuery *)interpret:(NSString *)request sources:(NSUInteger)sources usedAI:(BOOL *)usedAI;
// While they type: the phone alone, at once.
- (YTMUVibeQuery *)read:(NSString *)request sources:(NSUInteger)sources;
// With chips changed by hand (YTMUChips): the words of what they took out aren't read. What they chose goes on
// top with settle:, once their library is in and artists are known.
- (YTMUVibeQuery *)interpret:(NSString *)request byHand:(YTMUByHand *)hand sources:(NSUInteger)sources usedAI:(BOOL *)usedAI;
- (YTMUVibeQuery *)settle:(YTMUVibeQuery *)query byHand:(YTMUByHand *)hand sources:(NSUInteger)sources;

// For the engine: the request with the rules that apply to it, and what the leaning ones ("more women
// singing") add to the score of a song, -0.3 to 0.3.
- (YTMUVibeQuery *)followedBy:(YTMUVibeQuery *)query;
- (NSArray<YTMURule *> *)leaningFor:(YTMUVibeQuery *)query; // the leaning ones that apply to it
+ (BOOL)leanOnSinger:(NSArray<YTMURule *> *)rules; // one of them needs to know who sings
+ (double)leanOf:(YTMUSongFeatures *)f artist:(NSString *)artist by:(NSArray<YTMURule *> *)rules for:(YTMUVibeQuery *)query;
@end
