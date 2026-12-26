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
@property (nonatomic, copy) NSData *stylePlaces;              // worked out from it when needed (YTMUStylePlaces), never saved
// The key the preview is in (MusicModel/mx_key): tonic 0 = C ... 11 = B, mode 0 major or
// 1 minor, clarity 0-1 (how clearly the music sits in that key). -1 each when not known:
// labels saved before keys were measured have none.
@property (nonatomic) NSInteger keyTonic;
@property (nonatomic) NSInteger keyMode;
@property (nonatomic) double keyClarity;
- (BOOL)hasKey;
// The key was looked for: a key, or none to hear (tonic and mode -1, clarity 0).
- (BOOL)keyMeasured;
- (NSString *)keyName; // "A minor", "F# major"; nil without a key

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

// Read for matching. "Sure" means 0.8 or more either way.
// How it feels comes from the fingerprint (YTMUHeardFeeling), so songs heard long ago have it too;
// without one, from the moods.
- (double)energy;          // 0 calm to 1 wild; -1 when unknown
- (double)valence;         // 0 sad to 1 happy; -1 when unknown
- (NSInteger)instrumental; // 1 instrumental, 0 sung, -1 not sure
- (NSString *)singer;      // "female" or "male" when it's sung and the model is sure, else nil
// The top styles as genre words for matching a request's genres ("electronic / house"): the
// top 3 that score 0.1 or more.
- (NSArray<NSString *> *)genreWords;

// The labels a request's mood words call for ("sad", "chill", "romantic"…): label name ->
// weight, + for high and - for low. Mood and theme tags are "t:" + the tag. A phrase it doesn't
// know whole is read word by word; words it doesn't know add nothing.
+ (NSDictionary<NSString *, NSNumber *> *)targetsForWords:(NSArray<NSString *> *)words;
// How well these labels fit the targets: 1 fits, -1 the opposite, 0 nothing to compare. A mood
// tag counts by where it stands among the song's 56 (its strongest 1, its weakest -1).
- (double)fitTo:(NSDictionary<NSString *, NSNumber *> *)targets;
// The same; *compared says whether any target could be compared (when not, it's 0).
- (double)fitTo:(NSDictionary<NSString *, NSNumber *> *)targets compared:(BOOL *)compared;
@end
