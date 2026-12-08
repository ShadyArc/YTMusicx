#import <Foundation/Foundation.h>
#import "YTMUVibeQuery.h"

// A refinement such as "more upbeat", "less rap", "swap the 3rd song".
@interface YTMURefinement : NSObject
@property (nonatomic, strong) YTMUVibeQuery *query;          // updated query
@property (nonatomic, copy) NSArray<NSNumber *> *swapPositions;   // 0-based
@property (nonatomic, copy) NSArray<NSNumber *> *removePositions; // 0-based
@property (nonatomic, copy) NSString *explanation;            // what changed, for the user
@property (nonatomic) BOOL queryChanged;
@end

// Turns words into a YTMUVibeQuery. Never chooses songs: the engine does that
// from the real library, so nothing can be made up.
//
// Works fully on the device (keyword rules plus Apple's sentence embeddings).
// If an AI key is set (Gemini or Claude) it asks that AI instead, which
// understands loose phrasing better, and falls back to the device if that fails.
@interface YTMUVibeInterpreter : NSObject

// Blocking.
+ (YTMUVibeQuery *)interpret:(NSString *)prompt
                     sources:(NSUInteger)sources
                tasteProfile:(NSString *)profile
                     usedAI:(BOOL *)usedAI;

+ (YTMURefinement *)refine:(YTMUVibeQuery *)query
                      with:(NSString *)text
             currentTitles:(NSArray<NSString *> *)titles
                    usedAI:(BOOL *)usedAI;

// Device-only versions (also used for feedback notes).
+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources;
+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles;

// "sinhala" for "si": the name to search YouTube Music with. Nil if unknown.
+ (NSString *)languageName:(NSString *)code;

// Genre words and the metadata genres they match.
+ (NSArray<NSString *> *)genreSynonyms:(NSString *)genre;
@end
