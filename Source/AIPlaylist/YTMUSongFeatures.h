#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

// Everything the playlist engine knows about one song. Metadata comes from
// free public services (Deezer for BPM/loudness/year/genre/explicit, LRCLIB
// for lyrics, MusicBrainz for vocalist gender); the vibe numbers and the
// embedding are computed on the device with Apple's NaturalLanguage framework.
// Unknown numbers are -1 (or 0 for bpm/year).
@interface YTMUSongFeatures : NSObject
// Object properties are atomic: lookups running in the background update a
// song while the playlist engine may be reading it.
@property (atomic, copy) NSString *videoId;
@property (atomic, copy) NSString *title;
@property (atomic, copy) NSString *artist;        // primary artist
@property (nonatomic) double bpm;                    // 0 = unknown
@property (nonatomic) double gain;                   // loudness in dB, 0 = unknown
@property (nonatomic) NSInteger explicitFlag;        // -1 unknown, 0 clean, 1 explicit
@property (nonatomic) NSInteger year;                // 0 = unknown
@property (atomic, copy) NSArray<NSString *> *genres; // lowercased
@property (atomic, copy) NSString *lyrics;        // short excerpt, may be nil
@property (nonatomic) NSInteger instrumental;        // -1 unknown, 0 no, 1 yes
@property (atomic, copy) NSString *vocalGender;   // nil, "female", "male", "group"
@property (atomic, copy) NSString *language;      // ISO code or nil
@property (nonatomic) double energy;                 // 0...1 estimate
@property (nonatomic) double valence;                // 0...1 estimate (happiness)
@property (atomic, strong) NSData *embedding;     // normalized float vector
@property (nonatomic) BOOL metadataDone, lyricsDone, genderDone;
// Labels from the optional AI (only for songs it says it knows).
@property (nonatomic) BOOL aiDone, aiKnown;
@property (nonatomic) double aiEnergy, aiValence;
@property (atomic, copy) NSArray<NSString *> *aiGenres;

- (NSString *)searchableText; // lowercased title, artist, genres
@end

@interface YTMUFeatureStore : NSObject
+ (instancetype)shared;

- (YTMUSongFeatures *)featuresFor:(NSString *)videoId;

// Makes sure every track has at least an on-device embedding and estimates.
// Fast (no network). Returns features in the same order as tracks.
- (NSArray<YTMUSongFeatures *> *)baseFeaturesFor:(NSArray<YTMUTrack *> *)tracks;

// Looks up metadata and lyrics online for tracks that don't have them yet,
// then recomputes their estimates. Blocking; stops early when shouldStop
// returns YES. progress(done, total) is called on a background thread.
- (void)enrich:(NSArray<YTMUTrack *> *)tracks
        gender:(BOOL)includeGender
      progress:(void (^)(NSUInteger done, NSUInteger total))progress
    shouldStop:(BOOL (^)(void))shouldStop;

// Asks the optional AI (Gemini/Claude) to label songs it knows: energy, mood,
// genres, vocals, language. Batched and cached. No-op without an AI key.
- (void)labelWithAI:(NSArray<YTMUTrack *> *)tracks shouldStop:(BOOL (^)(void))shouldStop;

- (NSUInteger)enrichedCountFor:(NSArray<YTMUTrack *> *)tracks;
- (void)save;

// Text embedding helpers (on-device sentence embedding, English model).
+ (NSData *)embed:(NSString *)text;
+ (double)cosine:(NSData *)a with:(NSData *)b;
@end
