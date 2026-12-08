#import <Foundation/Foundation.h>
@class YTMUVibeQuery, YTMUSongFeatures;

// What the app has learned about the user's taste. Stored on the device only,
// in Application Support/YTMUAIPlaylist/memory.json.
//
//  - affinities: a score from -1 to 1 per artist, genre and song, nudged every
//    time a playlist is saved (kept songs up, removed songs down, scaled by the
//    rating). The engine uses them to rank, so two people typing the same
//    request get different playlists.
//  - standing rules: exclusions from feedback notes ("no Hindi songs") that
//    apply to every later request.
//  - sessions: the last requests with what was kept, removed and rated.
//  - profile: a short written summary (only when a Claude key is set).
@interface YTMUTasteMemory : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, readonly) NSString *profile;
@property (nonatomic, copy, readonly) NSArray<NSDictionary *> *sessions;

// Returns the session's ID.
- (NSString *)recordSessionWithPrompt:(NSString *)prompt
                         playlistName:(NSString *)name
                                 kept:(NSArray<NSString *> *)keptSongs
                              removed:(NSArray<NSString *> *)removedSongs;
- (void)setRating:(NSInteger)rating note:(NSString *)note forSession:(NSString *)sessionId;
- (NSDictionary *)sessionWithId:(NSString *)sessionId;
- (void)setProfile:(NSString *)profile;

// Affinity lookups, -1...1 (0 = no opinion).
- (double)affinityForArtist:(NSString *)artist;
- (double)affinityForGenre:(NSString *)genre;
- (double)affinityForTrack:(NSString *)videoId;

// Learns from one saved playlist.
- (void)learnFromKept:(NSArray<YTMUSongFeatures *> *)kept
              removed:(NSArray<YTMUSongFeatures *> *)removed
               rating:(NSInteger)rating;

// Exclusions that apply to every request.
- (void)addStandingRulesFrom:(YTMUVibeQuery *)noteQuery;
- (void)applyStandingRulesTo:(YTMUVibeQuery *)query;
- (NSString *)standingRulesSummary;
- (NSString *)topAffinitiesSummary;

// Text for the generation prompt: profile plus the most recent sessions.
- (NSString *)promptContext;

- (void)reset;
@end
