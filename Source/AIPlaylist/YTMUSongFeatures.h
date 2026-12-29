#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"
#import "YTMUSoundLabels.h"

// What to look up online for a song.
typedef NS_OPTIONS(NSUInteger, YTMULookup) {
    YTMULookupMetadata = 1 << 0, // Deezer: release year, genres, explicit flag
    YTMULookupDetails  = 1 << 1, // Deezer: BPM and loudness (one more request per song)
    YTMULookupLyrics   = 1 << 2, // LRCLIB: lyrics, so language, mood and whether it has vocals
    YTMULookupGender   = 1 << 3, // MusicBrainz: whether the singer is a woman, a man or a group
    YTMULookupSound    = 1 << 4, // the music model listens to Deezer's 30-second preview
    // With YTMULookupSound, for a playlist being made: listen only while the other lookups go
    // on; once they're done the run doesn't wait for it (songs not heard by then are left for later).
    YTMULookupSoundAlongside = 1 << 5,
    // Its speed, measured on the same preview. About as much work as the listening,
    // so only when it's asked for.
    YTMULookupSpeed    = 1 << 6,
    YTMULookupAll      = YTMULookupMetadata | YTMULookupDetails | YTMULookupLyrics,
};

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
@property (atomic, copy) NSString *credited;      // all its artists, as YouTube Music lists them; not saved
@property (nonatomic) double bpm;                    // 0 = unknown
@property (nonatomic) double gain;                   // loudness in dB, 0 = unknown
@property (nonatomic) NSInteger explicitFlag;        // -1 unknown, 0 clean, 1 explicit
@property (nonatomic) NSInteger year;                // the store's, 0 = unknown
@property (nonatomic) NSInteger albumYear;           // the earliest YouTube Music shows for it, 0 = unknown
- (void)noteAlbumYear:(NSInteger)year;
- (NSInteger)firstYear;                              // the earlier of the two: reissues and compilations come later
@property (atomic, copy) NSArray<NSString *> *genres; // lowercased
@property (atomic, copy) NSString *lyrics;        // short excerpt, may be nil
@property (nonatomic) NSInteger instrumental;        // -1 unknown, 0 no, 1 yes
@property (atomic, copy) NSString *vocalGender;   // nil, "female", "male", "group"
@property (atomic, copy) NSString *language;      // ISO code or nil
// What its artist sings in, by the songs of theirs that are sure; nil when that can't be told. Worked out, not saved.
@property (atomic, copy) NSString *artistSings;
@property (nonatomic) double energy;                 // 0...1 estimate
@property (nonatomic) double valence;                // 0...1 estimate (happiness)
@property (atomic, strong) NSData *embedding;     // normalized float vector
@property (nonatomic) BOOL metadataDone, detailsDone, lyricsDone, genderDone;
// Listened to, or given up on (not on Deezer, or 3 failed tries); sound is nil when given up on.
@property (nonatomic) BOOL soundDone;
@property (nonatomic) NSInteger soundTries;          // failed tries so far: a preview that couldn't be had or used
@property (nonatomic) NSTimeInterval soundAgain;      // given up on, until then (since the reference date); 0 = when it was isn't known
@property (nonatomic) NSInteger lookupTries;         // lookups that got no answer (a service down or too busy); given up on at 3
@property (atomic, copy) NSString *deezerId;      // Deezer track, once found
// Its speed in beats a minute as the beat finder (MusicModel/mx_beats) hears it in the preview, and
// how steady that is, 0-1. 0 with speedDone: no beat to go by. `bpm` above is only Deezer's word.
@property (nonatomic) double speed, speedSteady;
@property (nonatomic) BOOL speedDone;
// The beats a minute to go by and to show: the measured speed, counted at double or half when
// that's how Deezer counts it; Deezer's own where none was measured. 0 = unknown.
- (double)tempo;
@property (nonatomic) NSUInteger duration;           // length on YouTube Music in seconds, 0 = unknown
@property (atomic, copy) NSString *version;       // which recording: "live", "remix", "sped up"…; "" = the usual one
@property (nonatomic) NSInteger rank;                // Deezer's popularity rank, 0 = unknown
@property (atomic, copy) NSString *isrc;          // the recording's ISRC from Deezer, nil = unknown
@property (atomic, copy) NSString *previewURL;    // Deezer's 30-second preview; the link expires, so it isn't saved
// Labels from the optional AI (only for songs it says it knows).
@property (nonatomic) BOOL aiDone, aiKnown;
@property (nonatomic) double aiEnergy, aiValence;
@property (atomic, copy) NSArray<NSString *> *aiGenres;
@property (nonatomic) NSInteger aiYear;            // when the recording first came out, 0 = unknown
@property (atomic, copy) NSString *aiLanguage;    // ISO code of the lyrics, nil = none or unsure
// What the music model heard in the song's preview, nil until it has listened.
@property (atomic, strong) YTMUSoundLabels *sound;
// What they said themselves is right about it (YTMUSongFixes.h), nil when nothing. Saved apart from
// what's looked up, so it outlives a new analysis.
@property (atomic, copy) NSDictionary<NSString *, id> *fixed;

- (NSString *)searchableText; // lowercased title, artist, genres
@end

@interface YTMUFeatureStore : NSObject
+ (instancetype)shared;

- (YTMUSongFeatures *)featuresFor:(NSString *)videoId;

// Makes sure every track has at least an on-device embedding and estimates.
// Fast (no network). Returns features in the same order as tracks.
- (NSArray<YTMUSongFeatures *> *)baseFeaturesFor:(NSArray<YTMUTrack *> *)tracks;

// Looks up what's asked for online, for tracks that don't have it yet, then
// recomputes their estimates. Blocking. When shouldStop returns YES it returns
// at once: songs already being looked up finish on their own. progress(done,
// total) is called on a background thread.
- (void)enrich:(NSArray<YTMUTrack *> *)tracks
       lookups:(YTMULookup)lookups
      progress:(void (^)(NSUInteger done, NSUInteger total))progress
    shouldStop:(BOOL (^)(void))shouldStop;
// The same, and each(f) is called (on a background thread) once a song this
// run looked up is done, until the call returns.
- (void)enrich:(NSArray<YTMUTrack *> *)tracks
       lookups:(YTMULookup)lookups
      progress:(void (^)(NSUInteger done, NSUInteger total))progress
    shouldStop:(BOOL (^)(void))shouldStop
          each:(void (^)(YTMUSongFeatures *f))each;
// Everything, plus the singer's gender when asked.
- (void)enrich:(NSArray<YTMUTrack *> *)tracks
        gender:(BOOL)includeGender
      progress:(void (^)(NSUInteger done, NSUInteger total))progress
    shouldStop:(BOOL (^)(void))shouldStop;

// Asks the optional AI (Gemini/Claude) to label songs it knows: energy, mood,
// genres, vocals, language. A few batches at once; cached. No-op without an AI
// key. Returns when done or when shouldStop says so (answers still on the way
// are kept when they arrive).
- (void)labelWithAI:(NSArray<YTMUTrack *> *)tracks
           progress:(void (^)(NSUInteger done, NSUInteger total))progress
         shouldStop:(BOOL (^)(void))shouldStop;
- (void)labelWithAI:(NSArray<YTMUTrack *> *)tracks shouldStop:(BOOL (^)(void))shouldStop;

// Which Deezer search result is this song, or nil: the same artist, the same
// recording (version: "live", "remix"… or "" for the usual one; a live or sped-up
// version is only taken when it's asked for), the same title (a title that starts
// the same only when none is the same), and, when both lengths are known, a length
// within max(10 s, 8%).
+ (NSDictionary *)pickDeezerHit:(NSArray *)hits title:(NSString *)title version:(NSString *)version
                         artist:(NSString *)artist duration:(NSUInteger)duration;

// Songs with everything looked up (YTMULookupAll).
- (NSUInteger)enrichedCountFor:(NSArray<YTMUTrack *> *)tracks;
// Songs the music model has listened to (they have sound labels).
- (NSUInteger)listenedCountFor:(NSArray<YTMUTrack *> *)tracks;
// Songs any of these lookups is still to be done for (not those it was given up on).
- (NSUInteger)countNeeding:(YTMULookup)lookups in:(NSArray<YTMUTrack *> *)tracks;
- (NSUInteger)heardOrSettledCountFor:(NSArray<YTMUTrack *> *)tracks; // listening done: heard, nothing to hear, or given up on
// Whether songs can be listened to: the model is in the bundle and the "Listen to
// songs" switch is on. Listening itself also needs a connection, whichever it is.
+ (BOOL)canListen;
// Like enrich:...each:, but a song whose lookup got no answer (a service busy, a
// download that timed out) is tried again in the same run, after a short wait, while
// songs keep getting done. No network, a few goes in a row with nothing done, or
// shouldStop leave the rest for a later run.
- (void)enrichUntilSettled:(NSArray<YTMUTrack *> *)tracks lookups:(YTMULookup)lookups
                  progress:(void (^)(NSUInteger done, NSUInteger todo))progress
                shouldStop:(BOOL (^)(void))shouldStop each:(void (^)(YTMUSongFeatures *f))each;
+ (void)setRetryDelay:(NSTimeInterval)seconds; // between tries in a run: 20 s; tests use 0
// Temporary, for the test log: one line per song listened to, with how long each part took.
// A plain function, not a block: called from any thread.
typedef void (*YTMUTimingNote)(NSString *line);
+ (void)setTimingNote:(YTMUTimingNote)note;
- (void)save;

// They say this is right about the song (YTMUSongFixes.h), and about every copy of its recording.
// Saved at once, for all its copies. nil takes it back: what was looked up or heard counts again.
- (void)fix:(NSString *)what of:(YTMUTrack *)song to:(id)value;
// The copy of a recording (the song, its video…) they want in playlists.
- (void)pick:(YTMUTrack *)copy among:(NSArray<YTMUTrack *> *)copies;
- (BOOL)isPicked:(YTMUTrack *)copy;

// Text embedding helpers (on-device sentence embedding, English model).
+ (NSData *)embed:(NSString *)text;
+ (double)cosine:(NSData *)a with:(NSData *)b;
@end
