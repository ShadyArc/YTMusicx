#import <Foundation/Foundation.h>
#import "YTMUChips.h"
#import "YTMUDeck.h"

@class YTMUFitting, YTMUUsual;

// "Change it" and "Pick and mix": every setting of a request as a line to open, with the choices they'd most
// likely want first and no words needed. The last tap wins: what it can't go with goes back, and it says so.
// Plain values, tested off the phone.

// One thing to tap.
@interface YTMUPick : NSObject
@property (nonatomic, copy, readonly) NSString *text;         // "Techno"
@property (nonatomic, readonly) BOOL chosen;
@property (nonatomic, copy, readonly) NSString *kind;         // of its line
@property (nonatomic, strong, readonly) YTMUTrack *track;     // an artist's: a song of theirs, for the picture
@property (nonatomic, readonly) BOOL counts;                  // how many of their songs fit it can be said
@end

@interface YTMUPickGroup : NSObject
@property (nonatomic, copy, readonly) NSString *title;        // "Yours"; nil when it needs none
@property (nonatomic, copy, readonly) NSArray<YTMUPick *> *picks;
@property (nonatomic, readonly) BOOL several;                 // more than one can be on
@end

// "Put in" and "Leave out": a page has one or more of them.
@interface YTMUPickSide : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSArray<YTMUPickGroup *> *groups;
@property (nonatomic, copy, readonly) NSString *hint;         // for what they can type or say instead; nil when nothing can
@end

@interface YTMUPickLine : NSObject
@property (nonatomic, copy, readonly) NSString *kind, *title, *icon; // icon: an SF Symbol of iOS 13
@property (nonatomic, copy, readonly) NSString *value;        // "Techno, not rap"; "Any" when it says nothing
@property (nonatomic, readonly) BOOL set;                     // says something
@property (nonatomic, readonly) BOOL onOff;                   // a switch, on when `set`
@end

// What's theirs, to show first.
@interface YTMUPickFacts : NSObject
@property (nonatomic, copy) NSArray<NSString *> *kinds;       // marks as the deck's: "k:techno", "si/edm"; most played first
@property (nonatomic, copy) NSArray<NSString *> *languages;   // codes
@property (nonatomic, copy) NSArray<YTMUTrack *> *artists;    // one song of each, most played first
@property (nonatomic, copy) NSArray<NSNumber *> *decades;     // 1990
+ (YTMUPickFacts *)of:(YTMUDeckFacts *)facts; // takes a moment with a big library: not on the main thread
@end

// A way out of too few songs, with what it brings.
@interface YTMUPickWay : NSObject
@property (nonatomic, copy, readonly) NSString *text;         // "Any feel, not just calm"
@property (nonatomic, copy, readonly) NSString *brings;       // "41 songs", "1 hour"
@property (nonatomic, readonly) NSUInteger songs;             // of theirs that fit then
@property (nonatomic, strong, readonly) YTMUVibeQuery *query;
@end

@interface YTMUPicker : NSObject <NSCopying>
// query nil: nothing picked yet. songs: a card of certain songs is changed within these, nil for any other.
// usual: what their playlists are like when they don't say; nil: as Musicx comes.
+ (YTMUPicker *)with:(YTMUVibeQuery *)query songs:(NSArray<YTMUTrack *> *)songs facts:(YTMUPickFacts *)facts usual:(YTMUUsual *)usual;
@property (nonatomic, strong, readonly) YTMUVibeQuery *query;
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *songs;   // picked from only these; nil: from all
@property (nonatomic, strong) YTMUPickFacts *facts;                  // may come later

- (NSArray<NSArray<YTMUPickLine *> *> *)lines;       // the main ones, the finer ones, the switches
- (YTMUPickLine *)line:(NSString *)kind;
- (NSArray<YTMUPickSide *> *)sidesOf:(NSString *)kind;
- (YTMUPickGroup *)few:(NSString *)kind;             // the handful for the page without lines, "Any" first
- (NSUInteger)moreThanFew:(NSString *)kind;          // "+ 13"

// Each is one change, to take back. They give what else had to change with it ("Sad songs aren't left out any
// more"), nil when nothing did.
- (NSString *)tap:(YTMUPick *)pick;
- (NSString *)flip:(NSString *)kind;                 // a switch
- (NSString *)clear:(NSString *)kind;                // back to "Any"
- (BOOL)type:(NSString *)text in:(YTMUPickSide *)side said:(NSString **)said; // NO: it says nothing of the kind
- (NSString *)take:(YTMUPickWay *)way;

// The songs that fit, looked at one by one: a tap leaves one out, another puts it back; or all of them.
- (void)leaveOut:(NSString *)videoId;
- (void)allBack;
- (void)goOnWith:(YTMUVibeQuery *)query;             // as it was left the last time; nil: as it is

@property (nonatomic, readonly) BOOL canUndo, changed; // changed: from how it was opened
- (void)undo;
- (void)asItWas;                                     // also to take back

- (NSString *)says;                                  // "Techno and Sinhala dance, wild, mostly beat"; nil when it says nothing
// The request to count for how many of their songs fit with this alone on its line.
- (YTMUVibeQuery *)queryWith:(YTMUPick *)pick;

// "73 of your songs fit", and what else there is to say about that ("About 15 minutes, not 1 hour").
- (NSString *)titleFor:(YTMUFitting *)fitting;
- (NSString *)noteFor:(YTMUFitting *)fitting;
- (BOOL)isShort:(YTMUFitting *)fitting;              // too few for how long it's to be, and nothing new to fill it up
// At most three ways to loosen it, the smallest that's enough first; then new songs. Counts a dozen times: not on
// the main thread, with a copy.
- (NSArray<YTMUPickWay *> *)waysFrom:(YTMUFitting *)now fits:(YTMUFitting *(^)(YTMUVibeQuery *query))fits;

- (YTMUStart *)startNamed:(NSString *)name;          // to make it
// ...with too few that fit: as many as there are and only those, as it says. nil: not counted yet.
- (YTMUStart *)startNamed:(NSString *)name fitting:(YTMUFitting *)fitting;
- (YTMUCard *)cardNamed:(NSString *)name songs:(NSUInteger)count; // to keep it
@end
