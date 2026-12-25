#import "YTMURules.h"

// "Try it" on the AI tab: what each reader (the AI, and the phone alone) gets from a request, and the
// words it couldn't use. Makes no playlist.
@interface YTMUReading : NSObject
@property (nonatomic, copy, readonly) NSString *name;  // "Gemini 4 Hydrogen", "Your phone"
@property (nonatomic, readonly) BOOL byAI;
@property (nonatomic, strong, readonly) YTMUVibeQuery *query; // nil when it gave no answer
@property (nonatomic, copy, readonly) NSArray<YTMUPoint *> *points; // their own words, then what was read
@property (nonatomic, copy, readonly) NSString *missed;  // "for the drive home"; nil when it got all of it
@property (nonatomic, copy, readonly) NSString *problem; // why there's no answer

// The AI first when one is set up, then the phone. Asks the AI, which takes seconds: not on the main thread.
+ (NSArray<YTMUReading *> *)readingsOf:(NSString *)request rules:(YTMURules *)rules;
@end
