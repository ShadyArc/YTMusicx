#import <Foundation/Foundation.h>
#import "YTMUListening.h"
#import "YTMUVibeQuery.h"
@class YTMUMadeList;

// A playlist to make with one tap on the Listening and artist pages: "Forgotten", "Evenings",
// "The best of Mira Sol". Either exactly these songs, or a request that's picked for as always.

typedef NS_ENUM(NSInteger, YTMUStartKind) {
    YTMUStartRepeat, YTMUStartForgotten, YTMUStartDayPart, YTMUStartNew, YTMUStartMonth, // from their listening
    YTMUStartBest, YTMUStartAlike, YTMUStartBlend,                                       // from an artist
    YTMUStartSong,                                                                       // like one song
    YTMUStartThese,                                                                      // songs they looked up
    YTMUStartPlaylist,                                                                   // one of their own playlists
    YTMUStartMade,                                                                       // a blend or parts
    YTMUStartAgain,                                                                      // one that's saved, opened again
    YTMUStartAnother,                                                                    // like one that's there, with other songs
};

// What to make of a playlist of theirs: open it as it is, put more songs in, others that feel the same, or
// the same songs in an order that mixes.
typedef NS_ENUM(NSInteger, YTMUFromAct) { YTMUFromOpen, YTMUFromGrow, YTMUFromTwin, YTMUFromOrder };

@interface YTMUStart : NSObject
@property (nonatomic, readonly) YTMUStartKind kind;
@property (nonatomic, copy, readonly) NSString *name, *note;       // on its tile: "Forgotten", "23 you loved"
@property (nonatomic, copy) NSString *title;                       // the playlist's: "Forgotten favourites"
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *songs; // exactly these; nil: picked for the request
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *among; // picked from only these; nil: from all
@property (nonatomic, readonly) YTMUDayPart dayPart;               // of YTMUStartDayPart
// A new one each time. With an AI, similar artists are worth asking it for (`words`), nil otherwise.
- (YTMUVibeQuery *)query;
@property (nonatomic, copy, readonly) NSString *words;
// Put together on a page of its own (a blend, parts): `reads` gives the request, off the main thread; usedAI
// says whether an AI read any of it.
+ (YTMUStart *)made:(NSString *)title reads:(YTMUVibeQuery *(^)(NSUInteger sources, BOOL *usedAI))reads; // title nil: named after the songs
@property (nonatomic, copy, readonly) YTMUVibeQuery *(^reads)(NSUInteger sources, BOOL *usedAI);
@property (nonatomic) BOOL asks; // once it's there they say what to change

// To keep one: certain songs, the forgotten ones, or songs like an artist's. nil for the others.
- (NSDictionary *)dictionaryValue;
+ (YTMUStart *)startWithDictionary:(NSDictionary *)dict; // nil when it isn't one

// The tiles of the Listening page: only those with enough songs to make a playlist of.
+ (NSArray<YTMUStart *> *)startsFrom:(YTMUListening *)listening library:(NSArray<YTMUTrack *> *)library now:(NSTimeInterval)now;
+ (YTMUStart *)repeatOf:(NSArray<YTMUTrack *> *)songs; // nil when there are too few
+ (YTMUStart *)these:(NSArray<YTMUTrack *> *)songs title:(NSString *)title; // however few; nil without any
+ (YTMUStart *)played:(NSArray<YTMUTrack *> *)songs title:(NSString *)title asked:(YTMUVibeQuery *)query; // these, in the order they're playing in; query nil: nothing was asked for
@property (nonatomic, readonly) BOOL inOrder;
@property (nonatomic) BOOL sure; // only songs that surely fit, however few: nothing that only comes close to fill it up
@property (nonatomic, copy) NSString *card; // the card it comes from (YTMUCard's key): other songs than the last times
+ (YTMUStart *)among:(NSArray<YTMUTrack *> *)songs title:(NSString *)title asked:(YTMUVibeQuery *)query; // picked for the request, from only these
+ (YTMUStart *)bestOf:(NSString *)artist;
+ (YTMUStart *)alike:(NSString *)artist;
+ (YTMUStart *)likeSong:(YTMUTrack *)song;
+ (YTMUStart *)blendOf:(NSString *)artist with:(NSString *)other;
+ (YTMUStart *)playlist:(NSString *)name songs:(NSArray<YTMUTrack *> *)songs act:(YTMUFromAct)act more:(NSUInteger)more; // nil without songs
@property (nonatomic, readonly) YTMUFromAct act;  // of YTMUStartPlaylist
@property (nonatomic, readonly) NSUInteger more;  // songs to put in, for YTMUFromGrow
@property (nonatomic, copy, readonly) NSString *playlist; // its name

// A saved one as it is in the library now: `songs` reads them, and is run by -load:, off the main thread.
+ (YTMUStart *)again:(YTMUMadeList *)list songs:(NSArray<YTMUTrack *> *(^)(NSError **error))songs;
- (BOOL)load:(NSError **)error; // YES as well when its songs are there already
// What a playlist was asked for, with none of its songs. When it came from songs and not from words:
// songs like those.
+ (YTMUStart *)another:(NSString *)title asked:(YTMUVibeQuery *)query of:(NSArray<YTMUTrack *> *)songs;
@property (nonatomic, strong) YTMUMadeList *list;                    // the one in the library it is: what's saved goes there
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *without; // of YTMUStartAnother: the songs that don't come back
@property (nonatomic, readonly) BOOL likeThem;                       // ...and what the new ones have to be like
@property (nonatomic, copy) NSString *basis;                         // of both: the playlist of theirs its request is about, by name

// "Songs like this one", "same vibe as what's playing": with that song's name in it. As it is when it isn't
// about the song that's playing; `about` says whether it is, also when nothing plays.
+ (NSString *)words:(NSString *)words playing:(YTMUTrack *)song about:(BOOL *)about;

// The start screen. What the Liked, History and New switches give (YTMULibrarySource bits), in a line.
+ (NSString *)whenAt:(NSTimeInterval)time; // "this afternoon", "tonight"
+ (NSString *)captionFor:(NSUInteger)sources newShare:(double)share;
// Ideas for the time of day: @[on the chip, the request it writes].
+ (NSArray<NSArray<NSString *> *> *)ideasAt:(NSInteger)hour;
@end
