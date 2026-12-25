#import <Foundation/Foundation.h>
#import "YTMUListening.h"
#import "YTMUVibeQuery.h"

// A playlist to make with one tap on the Listening and artist pages: "Forgotten", "Evenings",
// "The best of Mira Sol". Either exactly these songs, or a request that's picked for as always.

typedef NS_ENUM(NSInteger, YTMUStartKind) {
    YTMUStartRepeat, YTMUStartForgotten, YTMUStartDayPart, YTMUStartNew, YTMUStartMonth, // from their listening
    YTMUStartBest, YTMUStartAlike, YTMUStartBlend,                                       // from an artist
    YTMUStartSong,                                                                       // like one song
    YTMUStartThese,                                                                      // songs they looked up
};

@interface YTMUStart : NSObject
@property (nonatomic, readonly) YTMUStartKind kind;
@property (nonatomic, copy, readonly) NSString *name, *note;       // on its tile: "Forgotten", "23 you loved"
@property (nonatomic, copy, readonly) NSString *title;             // the playlist's: "Forgotten favourites"
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *songs; // exactly these; nil: picked for the request
@property (nonatomic, readonly) YTMUDayPart dayPart;               // of YTMUStartDayPart
// A new one each time. With an AI, similar artists are worth asking it for (`words`), nil otherwise.
- (YTMUVibeQuery *)query;
@property (nonatomic, copy, readonly) NSString *words;

// The tiles of the Listening page: only those with enough songs to make a playlist of.
+ (NSArray<YTMUStart *> *)startsFrom:(YTMUListening *)listening library:(NSArray<YTMUTrack *> *)library now:(NSTimeInterval)now;
+ (YTMUStart *)repeatOf:(NSArray<YTMUTrack *> *)songs; // nil when there are too few
+ (YTMUStart *)these:(NSArray<YTMUTrack *> *)songs title:(NSString *)title; // however few; nil without any
+ (YTMUStart *)bestOf:(NSString *)artist;
+ (YTMUStart *)alike:(NSString *)artist;
+ (YTMUStart *)likeSong:(YTMUTrack *)song;
+ (YTMUStart *)blendOf:(NSString *)artist with:(NSString *)other;
@end
