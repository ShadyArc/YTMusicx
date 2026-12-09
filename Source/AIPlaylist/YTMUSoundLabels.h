#import <Foundation/Foundation.h>

// What the music model heard in a song's 30-second preview (MTG's Discogs-EffNet and
// its heads, see MusicModel/): moods, top styles, themes, instruments and a sound
// fingerprint. Plain Foundation, so it is tested on Linux.
@interface YTMUSoundLabels : NSObject
// 0-1 each: happy sad relaxed aggressive party acoustic electronic danceable voice
// female engagement approachability ("voice" is sung vs instrumental, "female" the
// singer's voice when there is one).
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *moods;
@property (nonatomic, copy) NSArray<NSString *> *styles;      // top 5 Discogs styles ("Electronic---House"), best first
@property (nonatomic, copy) NSArray<NSNumber *> *styleScores; // 0-1, the same order
@property (nonatomic, copy) NSData *themes;                   // 56 bytes, 0-255, in +themeNames order
@property (nonatomic, copy) NSData *instruments;              // 40 bytes, 0-255, in +instrumentNames order
@property (nonatomic, copy) NSData *fingerprint;              // 1280 signed bytes: the mean embedding, scaled to +-127

+ (NSArray<NSString *> *)themeNames;      // the 56 MTG-Jamendo mood and theme tags
+ (NSArray<NSString *> *)instrumentNames; // the 40 MTG-Jamendo instrument tags

// From the model's averaged outputs (floats, see mx_listen.h) and labels.json. nil
// when they don't fit together.
+ (instancetype)labelsWithStyles:(NSData *)styles heads:(NSData *)heads embedding:(NSData *)embedding
                      vocabulary:(NSDictionary *)vocabulary;

- (NSDictionary *)dictionaryValue;
// nil for labels from another model version, or anything that isn't labels.
+ (instancetype)labelsWithDictionary:(NSDictionary *)dictionary;

- (double)mood:(NSString *)name;        // 0-1, -1 when unknown
- (double)theme:(NSString *)name;       // 0-1, -1 when unknown
- (double)instrument:(NSString *)name;  // 0-1, -1 when unknown
- (double)similarityTo:(YTMUSoundLabels *)other; // fingerprint cosine, -1...1; 0 when either has none
@end
