#import <Foundation/Foundation.h>
@class YTMUAccountPlace;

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
@property (nonatomic) NSInteger year;            // of its album, when YouTube Music showed it ("up next" lists do); 0 unknown, not saved here
@property (nonatomic) BOOL markedExplicit;           // YouTube Music shows an E next to it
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

// A request of the app's own to YouTube, once its headers are set (the hook in AIPlaylist.x).
// Its sign-in is the one Musicx uses, and a new one is asked about: who is it (YTMUAccount)?
+ (void)noteRequest:(NSURLRequest *)request;
+ (void)noteRequest:(NSURLRequest *)request at:(NSTimeInterval)now;
+ (BOOL)hasAuthorization;
// Blocking. Before and after reading something that's one account's: when the two are the
// same, it was that account all along. nil when it isn't known who's signed in.
+ (NSString *)accountPass;
// The picture's link from the answer that said who's signed in; nil when there was none.
+ (NSString *)knownAccountPhotoURL;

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
// Empty when there are none; kept for half an hour, for the account they were asked for.
+ (NSArray<YTMUTrack *> *)picksForYou;
// What plays after a song: the song itself first, each with its album's year.
+ (NSArray<YTMUTrack *> *)upNextFor:(NSString *)videoId error:(NSError **)error;
// The same without the song itself.
+ (NSArray<YTMUTrack *> *)radioForVideoId:(NSString *)videoId limit:(NSUInteger)limit error:(NSError **)error;

// YouTube Music search, songs only. Used to find "songs like X" references and,
// for "Everywhere" playlists, songs beyond the library.
+ (NSArray<YTMUTrack *> *)searchSongs:(NSString *)query limit:(NSUInteger)limit error:(NSError **)error;

// Returns the new playlist's ID. `privacy`: PRIVATE, UNLISTED or PUBLIC (YTMUUsual); nil is private.
+ (NSString *)createPlaylistWithTitle:(NSString *)title
                          description:(NSString *)description
                             videoIds:(NSArray<NSString *> *)videoIds
                              privacy:(NSString *)privacy
                                error:(NSError **)error;

+ (BOOL)deletePlaylist:(NSString *)playlistId error:(NSError **)error;

// Every playlist in their library, for choosing one: @"title", @"id", and when YouTube Music says them
// @"songs" (how many, a number) and @"picture" (a link). nil when it couldn't be read. Blocking.
+ (NSArray<NSDictionary<NSString *, id> *> *)theirPlaylists:(BOOL *)all error:(NSError **)error; // all: every page of them could be read
// Its songs in its order, a song that's in it twice twice. page(n): songs read so far. Blocking.
+ (NSArray<YTMUTrack *> *)songsOfPlaylist:(NSString *)playlistId page:(void (^)(NSUInteger count))page error:(NSError **)error;
// For changing one (YTMUPlaylistUpdate): its entries, each @[its own id in the playlist, the video id], all of
// them or nil. Songs that were taken down aren't among them. Blocking.
+ (NSArray<NSArray<NSString *> *> *)entriesOfPlaylist:(NSString *)playlistId error:(NSError **)error;
// Changes in YouTube's words, done in their order. refused: it answered, and didn't take them. Blocking.
+ (BOOL)editPlaylist:(NSString *)playlistId actions:(NSArray<NSDictionary *> *)actions refused:(BOOL *)refused error:(NSError **)error;
// Their library's playlists in a browse page: @[@{@"title", @"id"}], without Liked Music,
// Episodes for Later, repeats or the ids in skip.
+ (NSArray<NSDictionary<NSString *, id> *> *)playlistsIn:(id)page skipping:(NSSet<NSString *> *)skip;
// Their playlists and the songs in each (name -> video ids), at most 30 playlists of
// 300 songs; Musicx's own playlists are left out. Blocking.
+ (NSDictionary<NSString *, NSArray<NSString *> *> *)fetchPlaylistLabels;
// Remembers a playlist the studio saved for this account, so it's never read back as theirs.
+ (void)noteMadePlaylist:(NSString *)playlistId in:(YTMUAccountPlace *)place;
+ (NSArray<NSString *> *)madePlaylistsIn:(YTMUAccountPlace *)place; // their ids, the newest last

// Removes the private "Musicx preview" playlist older versions played the studio through
// (network; background thread). Playing no longer saves anything.
+ (void)removeOldPreviewPlaylist;
// The signed-in account's profile picture link (largest size) in an account menu
// reply; nil when there's none.
+ (NSString *)accountPhotoURLIn:(id)reply;
// Asks YouTube Music for it. Blocking: call off the main thread.
+ (NSString *)fetchAccountPhotoURL;
+ (NSString *)fetchAccountPhotoURL:(NSString **)why; // the account menu, the web player's, then the accounts list; why: what each had, when none has it
@end
