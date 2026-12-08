#import <Foundation/Foundation.h>

// A song from the user's library, as sent to the AI.
@interface YTMUTrack : NSObject
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;   // artist / album / extra info, joined
@property (nonatomic, copy) NSString *source;   // "liked", "history" or "discovery"
@property (nonatomic) NSUInteger playCount;      // times seen in history
- (NSDictionary *)dictionaryValue;
+ (instancetype)trackWithDictionary:(NSDictionary *)dict;
@end

typedef NS_OPTIONS(NSUInteger, YTMULibrarySource) {
    YTMULibrarySourceLiked   = 1 << 0,
    YTMULibrarySourceHistory = 1 << 1,
};

// Talks to YouTube Music's internal API (InnerTube) as the signed-in user.
// Auth comes from the bearer token the app itself sends (captured by a hook
// in AIPlaylist.x); the web cookies are a fallback.
@interface YTMUInnerTube : NSObject

// Called from the hook whenever the app sends an authorized request.
+ (void)noteAuthorizationHeader:(NSString *)value;
+ (BOOL)hasAuthorization;

// Blocking calls: run them off the main thread.
+ (NSArray<YTMUTrack *> *)fetchLibrary:(YTMULibrarySource)sources
                             maxTracks:(NSUInteger)maxTracks
                                 error:(NSError **)error;

// Songs YouTube Music would play after this one (its "radio"). Used for
// discovery picks outside the user's library.
+ (NSArray<YTMUTrack *> *)radioForVideoId:(NSString *)videoId limit:(NSUInteger)limit error:(NSError **)error;

// YouTube Music search, songs first. Used to find "songs like X" references.
+ (NSArray<YTMUTrack *> *)searchSongs:(NSString *)query limit:(NSUInteger)limit error:(NSError **)error;

// Returns the new playlist's ID.
+ (NSString *)createPlaylistWithTitle:(NSString *)title
                          description:(NSString *)description
                             videoIds:(NSArray<NSString *> *)videoIds
                                error:(NSError **)error;
@end
