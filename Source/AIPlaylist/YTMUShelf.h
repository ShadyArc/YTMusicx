#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"
#import "YTMUSongFeatures.h"
#import "YTMUListenLog.h"

// Their library to look through: every song in its places, how many are in each, and the songs in
// several at once. Plain, so it's tested off the phone.
//
// A place has a key: "liked"; "g:Pop", its kind; "d:1990", the decade; "s:slow", "s:medium", "s:fast";
// "l:ta", the language, "l:none" without words; "w:female", who sings; "f:happy", "f:sad", "f:calm",
// "f:wild", clearly so; "c:0" to "c:3", its corner of the map (YTMUShelfCorner); "m:missing",
// "m:unplayed", worth a look.

typedef NS_ENUM(NSInteger, YTMUShelfCorner) {
    YTMUShelfDarkIntense, YTMUShelfHappyWild, YTMUShelfSadCalm, YTMUShelfHappyCalm, // as on the map, top left first
};
typedef NS_ENUM(NSInteger, YTMUShelfBy) { YTMUShelfByGenre, YTMUShelfByDecade, YTMUShelfBySpeed, YTMUShelfByLanguage };
typedef NS_ENUM(NSInteger, YTMUShelfOrder) {
    YTMUShelfPlayed, YTMUShelfLiked, YTMUShelfName, YTMUShelfSlowest, YTMUShelfFastest, YTMUShelfOldest, YTMUShelfNewest, YTMUShelfOrderCount
};

FOUNDATION_EXPORT YTMUShelfCorner YTMUCornerOf(double energy, double happiness);
FOUNDATION_EXPORT NSString *YTMUCornerName(YTMUShelfCorner corner); // "Happy and calm"
FOUNDATION_EXPORT NSString *YTMUKindName(YTMUSongFeatures *f);     // "Tamil film", "House"; nil when not known
FOUNDATION_EXPORT NSString *YTMUWordsOf(YTMUSongFeatures *f);      // the language's code, "none" without words; nil when not known
FOUNDATION_EXPORT BOOL YTMUFeltFor(YTMUSongFeatures *f);           // known how it feels: they said, it was heard, or the AI knows it
FOUNDATION_EXPORT NSString *YTMUSongNote(YTMUSongFeatures *f);     // "Tamil film · 122 BPM · 2023"; nil when nothing's known

// "14 songs with details missing": key "m:missing", "m:unplayed" or "doubles".
FOUNDATION_EXPORT NSString *YTMUWorthLook(NSString *key, NSUInteger count);
// How many of a long list a playlist can take, to choose from: 25, 50, 100 and all, up to 300. None
// for a list short enough to take as it is.
FOUNDATION_EXPORT NSArray<NSNumber *> *YTMUListSizes(NSUInteger count);

@interface YTMUShelfSong : NSObject
@property (nonatomic, strong, readonly) YTMUTrack *track;
@property (nonatomic, strong, readonly) YTMUSongFeatures *features;
@property (nonatomic, readonly) NSUInteger plays;
@property (nonatomic, readonly) BOOL felt;
@property (nonatomic, readonly) double energy, happiness; // where it is on the map, when felt
@property (nonatomic, copy, readonly) NSSet<NSString *> *places;
@end

@interface YTMUShelfRow : NSObject
@property (nonatomic, copy, readonly) NSString *key, *name;
@property (nonatomic, readonly) NSUInteger count;
@property (nonatomic, readonly) double share; // of the fullest row
@end

@interface YTMUShelf : NSObject
// tracks: the library as it is, copies and all; picked: the copy they chose for playlists;
// canListen: whether songs are listened to at all (then an unheard one has something missing).
+ (instancetype)shelfOf:(NSArray<YTMUTrack *> *)tracks song:(YTMUSongFeatures *(^)(NSString *videoId))song
                  stats:(YTMUListenStats *(^)(NSString *videoId))stats picked:(BOOL (^)(YTMUTrack *track))picked
              canListen:(BOOL)canListen now:(NSTimeInterval)now;

@property (nonatomic, copy, readonly) NSArray<YTMUShelfSong *> *songs; // each recording once, most played first
// Songs they have as more than one copy and haven't picked one of, the most played first.
@property (nonatomic, copy, readonly) NSArray<NSArray<YTMUTrack *> *> *doubles;
- (NSArray<YTMUShelfRow *> *)rowsBy:(YTMUShelfBy)by;
- (NSUInteger)countOf:(NSString *)key;
- (YTMUShelfSong *)songFor:(NSString *)videoId; // also by the id of another copy
- (NSArray<YTMUTrack *> *)copiesOf:(YTMUShelfSong *)song; // all they have of it; none when it's only this one
// The line under a song in a list: "Luna Park · 118 BPM", the year in a list by year, what isn't
// known in the list of those with something missing.
- (NSString *)noteFor:(YTMUShelfSong *)song in:(NSArray<NSString *> *)keys order:(YTMUShelfOrder)order;

// The songs in all of these places, with all these words in their title or artist.
- (NSArray<YTMUShelfSong *> *)songsIn:(NSArray<NSString *> *)keys search:(NSString *)text order:(YTMUShelfOrder)order;
// What would narrow these down further, most useful first.
+ (NSArray<NSString *> *)keysNarrowing:(NSArray<YTMUShelfSong *> *)songs;

+ (NSString *)nameOf:(NSString *)key;              // "1990s", "Tamil", "No words", "Sung by women"
+ (NSString *)titleOf:(NSArray<NSString *> *)keys; // "Slow 90s Tamil songs"
+ (NSString *)orderName:(YTMUShelfOrder)order;     // "Most played first"
@end
