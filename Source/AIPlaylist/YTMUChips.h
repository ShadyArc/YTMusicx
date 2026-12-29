#import <Foundation/Foundation.h>
#import "YTMUVibeQuery.h"

// What a request says as chips, for the studio: each can be changed or taken out, and what it doesn't say
// added. Settings are named as in YTMUVibeQuery's dictionaryValue. Plain values, tested on Linux.

@interface YTMUChoice : NSObject
@property (nonatomic, copy, readonly) NSString *text;           // "45 min"
@property (nonatomic, readonly) BOOL chosen;
@property (nonatomic, copy, readonly) NSDictionary *settings;   // what the request becomes with it
@end

@interface YTMUChip : NSObject
@property (nonatomic, copy, readonly) NSString *kind;           // as YTMUPoint's
@property (nonatomic, copy, readonly) NSString *text;           // "Half Tamil, half English"
@property (nonatomic, copy, readonly) NSString *question;       // "How long?"
@property (nonatomic, copy, readonly) NSArray<YTMUChoice *> *choices;
@property (nonatomic, readonly) BOOL several;                   // more than one of them can be on; tapped again, it's off
@property (nonatomic, copy, readonly) NSString *hint;           // for what can be typed instead ("Another artist"), nil when nothing can
@property (nonatomic, copy, readonly) NSDictionary *without;    // the request without it; nil when it isn't something they said
@end

@interface YTMUChips : NSObject
// `usual`: how many songs their playlists have when they don't say (YTMUUsual).
+ (NSArray<YTMUChip *> *)in:(YTMUVibeQuery *)query usual:(NSUInteger)usual;
+ (NSArray<YTMUChip *> *)toAddTo:(YTMUVibeQuery *)query usual:(NSUInteger)usual; // named for what they'd say: "Years"
// What they typed for a chip, as settings; nil when it says nothing of the kind.
+ (NSDictionary *)typed:(NSString *)text for:(YTMUChip *)chip in:(YTMUVibeQuery *)query;
// A finished playlist's request with other settings: the words of what's gone go too, so nothing reads it
// back in. Reads the request once for every word: not on the main thread.
+ (YTMUVibeQuery *)change:(YTMUVibeQuery *)query with:(NSDictionary *)settings;
// For a page with every setting on it: the chip of one kind, as it is or as it's to be added; and what a length,
// kinds of music (genres and styles by name) or feelings do to a request.
+ (YTMUChip *)chip:(NSString *)kind in:(YTMUVibeQuery *)query usual:(NSUInteger)usual;
+ (NSDictionary *)minutes:(NSInteger)minutes;
+ (NSDictionary *)songs:(NSUInteger)count; // 0: all that fit
+ (NSDictionary *)kinds:(NSArray<NSString *> *)kinds;
+ (NSArray<NSString *> *)kindsIn:(YTMUVibeQuery *)query; // styles, and the genres that aren't only there for one
+ (NSDictionary *)feelings:(NSArray<NSString *> *)moods in:(YTMUVibeQuery *)query;
+ (NSString *)word:(NSString *)mood in:(YTMUVibeQuery *)query; // the one they used for it, else nil
+ (NSString *)nameOfPart:(NSDictionary *)part;
+ (NSString *)lengthOf:(NSInteger)minutes; // "45 min", "1 hour", "1 h 15 min"
+ (NSString *)whatChanged:(YTMUVibeQuery *)old to:(YTMUVibeQuery *)now; // "1 hour, without “Gym”"; nil when nothing shows
+ (NSString *)alsoSay:(YTMUVibeQuery *)query;                             // "no remixes, only 2020s, female vocals": what it doesn't say; nil when that's nothing
// Under a finished list: @[@"Make it 1 hour", what that says], …; and what it is: "14 songs · 48 min · Gym".
+ (NSArray<NSArray<NSString *> *> *)quickChangesFor:(YTMUVibeQuery *)query songs:(NSUInteger)songs seconds:(NSTimeInterval)seconds;
+ (NSString *)lineFor:(YTMUVibeQuery *)query songs:(NSUInteger)songs seconds:(NSTimeInterval)seconds;
@end

@interface YTMUVibeQuery (Chips)
- (YTMUVibeQuery *)with:(NSDictionary *)settings; // the same request with these
@end

// What they changed by hand while still typing. It holds until the words say something else about it.
@interface YTMUByHand : NSObject <NSCopying>
@property (nonatomic, readonly) BOOL any;
- (void)set:(NSDictionary *)settings reading:(YTMUVibeQuery *)read; // `read`: what the words say, without any of this
- (YTMUVibeQuery *)on:(YTMUVibeQuery *)read;   // while typing: forgets what the words now say something else about
- (YTMUVibeQuery *)over:(YTMUVibeQuery *)read; // on any reading of the same words, an AI's too
- (NSString *)wordsOf:(NSString *)request; // without those of what they changed; reads it once for every word
- (void)clear;
@end

NSString *YTMUAgo(NSDate *then, NSDate *now); // "2 min ago"
