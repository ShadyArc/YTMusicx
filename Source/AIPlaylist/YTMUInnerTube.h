#import <Foundation/Foundation.h>

// A song from the user's library, as sent to the AI.
@interface YTMUTrack : NSObject
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;   // artist / album / extra info, joined
@property (nonatomic, copy) NSString *source;   // "liked", "history" or "discovery"
@property (nonatomic) NSUInteger playCount;      // times seen in history
@property (nonatomic) NSUInteger recentRank;     // place in the history, newest first (1 = played last), 0 = not in it
@property (nonatomic) NSUInteger replayRank;     // place in YouTube Music's Replay Mix (its most played lately), 0 = not in it
@property (nonatomic) NSUInteger duration;       // length in seconds, 0 = unknown
@property (nonatomic, copy) NSString *kind;      // "song" (the audio), "video" (a music video or upload), nil unknown
@property (nonatomic, copy) NSArray<NSString *> *otherCopies; // ids of copies merged into this one (YTMUSongCopies), not saved
@property (nonatomic) NSUInteger likedRank;      // place in the liked songs, newest first (1 = liked last), 0 = not liked or order unknown
@property (nonatomic) NSTimeInterval likedSince; // when the like was first seen; 0 = from before it started watching
@property (nonatomic) NSTimeInterval unlikedAt;  // when it was seen no longer liked, 0 = never
@property (nonatomic) NSUInteger pickRank;       // place in YouTube Music's own picks for them (Discover Mix, My Supermix), 0 = not in them; not saved
- (NSDictionary *)dictionaryValue;
+ (instancetype)trackWithDictionary:(NSDictionary *)dict;
@end

typedef NS_OPTIONS(NSUInteger, YTMULibrarySource) {
    YTMULibrarySourceLiked   = 1 << 0,
    YTMULibrarySourceHistory = 1 << 1,
    // Not part of the library: also songs from anywhere on YouTube Music
    // (searches and radio), for "Everywhere" playlists.
    YTMULibrarySourceEverywhere = 1 << 2,
};
static const NSUInteger YTMULibrarySourceBoth = YTMULibrarySourceLiked | YTMULibrarySourceHistory;

// Talks to YouTube Music's internal API (InnerTube) as the signed-in user.
// Auth comes from the bearer token the app itself sends (captured by a hook
// in AIPlaylist.x); the web cookies are a fallback.
@interface YTMUInnerTube : NSObject

// Called from the hook whenever the app sends an authorized request.
+ (void)noteAuthorizationHeader:(NSString *)value;
+ (BOOL)hasAuthorization;

// Blocking calls: run them off the main thread.
// Liked songs and history are fetched at the same time. progress(liked, history)
// gives the songs read so far, from a background thread.
+ (NSArray<YTMUTrack *> *)fetchLibrary:(YTMULibrarySource)sources
                             maxTracks:(NSUInteger)maxTracks
                              progress:(void (^)(NSUInteger liked, NSUInteger history))progress
                                 error:(NSError **)error;

// Songs YouTube Music would play after this one (its "radio"). Used for
// discovery picks outside the user's library.
// Liked songs, then the history (newest first, so each song gets its recentRank), then the
// songs of YouTube Music's Replay Mix (their replayRank; ones not already there join as history).
+ (NSArray<YTMUTrack *> *)mergeLiked:(NSArray<YTMUTrack *> *)liked history:(NSArray<YTMUTrack *> *)history replay:(NSArray<YTMUTrack *> *)replay;
// Liked songs are listed newest first, so each gets its likedRank, unless the list is
// sorted A to Z, which says nothing about when.
+ (BOOL)looksAlphabetical:(NSArray<YTMUTrack *> *)tracks;
// When each like was first seen (dates: video id -> when, 0 = from before it started
// watching; kept apart from the library so a failed read loses nothing), and songs no longer
// liked (unliked: video id -> when, kept a year). Unlikes are only noted when the fresh liked
// list looks complete: not cut at cap, and not much shorter than the likes known.
+ (void)carryLikesInto:(NSArray<YTMUTrack *> *)fresh dates:(NSMutableDictionary<NSString *, NSNumber *> *)dates
               unliked:(NSMutableDictionary<NSString *, NSNumber *> *)unliked now:(NSTimeInterval)now cap:(NSUInteger)cap;
// The Replay Mix's playlist id on the home page's JSON, or nil.
+ (NSString *)replayPlaylistIdIn:(id)home;
// Discover Mix and My Supermix (YouTube Music's picks for them) on the home page's JSON: their
// playlist ids, Discover Mix first. Empty when it shows neither.
+ (NSArray<NSString *> *)picksPlaylistIdsIn:(id)home;
// Their songs, each with its pickRank (its place in the mix it's highest in), as new finds.
// Empty when there are none; kept for half an hour.
+ (NSArray<YTMUTrack *> *)picksForYou;
+ (NSArray<YTMUTrack *> *)radioForVideoId:(NSString *)videoId limit:(NSUInteger)limit error:(NSError **)error;

// YouTube Music search, songs only. Used to find "songs like X" references and,
// for "Everywhere" playlists, songs beyond the library.
+ (NSArray<YTMUTrack *> *)searchSongs:(NSString *)query limit:(NSUInteger)limit error:(NSError **)error;

// Returns the new playlist's ID.
+ (NSString *)createPlaylistWithTitle:(NSString *)title
                          description:(NSString *)description
                             videoIds:(NSArray<NSString *> *)videoIds
                                error:(NSError **)error;

+ (BOOL)deletePlaylist:(NSString *)playlistId error:(NSError **)error;

// Their library's playlists in a browse page: @[@{@"title", @"id"}], without Liked Music,
// Episodes for Later, repeats or the ids in skip.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)playlistsIn:(id)page skipping:(NSSet<NSString *> *)skip;
// Their playlists and the songs in each (name -> video ids), at most 30 playlists of
// 300 songs; Musicx's own playlists are left out. Blocking.
+ (NSDictionary<NSString *, NSArray<NSString *> *> *)fetchPlaylistLabels;
// Remembers a playlist the studio saved, so it's never read back as theirs.
+ (void)noteMadePlaylist:(NSString *)playlistId;

// Puts the songs in the private "Musicx preview" playlist, replacing the last one,
// and returns its ID. Used to play a made playlist without saving it.
+ (NSString *)replacePreviewPlaylistWith:(NSArray<NSString *> *)videoIds error:(NSError **)error;
// The signed-in account's profile picture link (largest size) in an account menu
// reply; nil when there's none.
+ (NSString *)accountPhotoURLIn:(id)reply;
// Asks YouTube Music for it. Blocking: call off the main thread.
+ (NSString *)fetchAccountPhotoURL;
+ (NSString *)fetchAccountPhotoURL:(NSString **)why; // the account menu, then the accounts list; why: what they had, when neither has it
@end
