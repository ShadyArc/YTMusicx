#import <Foundation/Foundation.h>

// Changes to the songs of a finished list, as people say them: "swap the slow ones", "put this one
// first", "keep the Tamil ones and change the rest", "add 2 rap songs at the start", "undo that".
// Plain rules, tested on Linux. Reads only: YTMUPlaylistEngine finds the songs and makes the change.

typedef NS_ENUM(NSInteger, YTMUEditAct) {
    YTMUEditSwap = 1, // others in their place
    YTMUEditRemove,
    YTMUEditMove,
    YTMUEditTrade,    // two songs change places
    YTMUEditGather,   // next to each other
    YTMUEditOrder,    // the whole list in another order
    YTMUEditAdd,
    YTMUEditLock, YTMUEditUnlock,
    YTMUEditUndo, YTMUEditRedo,
};

// Which songs of the list are meant.
@interface YTMUSongPick : NSObject
@property (nonatomic, copy) NSIndexSet *places;           // by number or name, from 0
@property (nonatomic) BOOL pointed;                       // each of those was tapped: also the locked ones are meant
@property (nonatomic, copy) NSDictionary *like;           // what they're like: settings under YTMUVibeQuery's partKeys, "new"/"known", and
                                                          // "explicit" (yes/no), "longer"/"shorter" (seconds)
@property (nonatomic, copy) NSString *most;               // the songs with the most of something: "slow", "fast", "sad"… (the orders of YTMUListEdit)
@property (nonatomic) NSInteger number;                   // how many of those, 0 = one
@property (nonatomic, copy) NSArray<YTMUSongPick *> *any; // all that any of these mean
@property (nonatomic) BOOL locked;                        // the locked ones
@property (nonatomic) BOOL copies;                        // songs that are in the list twice
@property (nonatomic) BOOL others;                        // all but those
@property (nonatomic) BOOL half;                          // about half of those: "less rap"
@property (nonatomic, copy) NSString *words;              // as it was said: "slow", "song 20"
@end

@interface YTMUListEdit : NSObject
@property (nonatomic) YTMUEditAct act;
@property (nonatomic, strong) YTMUSongPick *songs;        // nil for Order, Add, Undo and Redo
@property (nonatomic, copy) NSDictionary *with;           // Swap, Add: what the new songs are like (as YTMUSongPick.like), empty = as the playlist
@property (nonatomic) NSInteger energy, valence;          // Swap, Add: more (1) or less (-1) of it than the songs it's about
@property (nonatomic, copy) NSString *named;              // Swap, Add: one song by its name: "paper planes by nova kay"
@property (nonatomic) NSInteger count;                    // Add: how many
@property (nonatomic) NSInteger to;                       // Move, Add: the place, from 0; YTMUEditEnd the end; YTMUEditAnywhere not said
@property (nonatomic) NSInteger by;                       // Move: so many places down (up when negative)
@property (nonatomic, strong) YTMUSongPick *beside;       // Move, Add: next to this song
@property (nonatomic) BOOL before;                        // before it, not after
@property (nonatomic, copy) NSString *order;              // Order: "shuffle", "reverse", "flow" (best for mixing), "artist", or what comes first:
                                                          // "slow" "fast" "calm" "wild" "sad" "happy" "old" "new" "title" "long" "short" "known" "hidden"
@property (nonatomic, copy) NSString *then;               // Undo, Redo: what was said after it, about the list that gives
@end

FOUNDATION_EXPORT const NSInteger YTMUEditEnd, YTMUEditAnywhere;

@interface YTMUListEdits : NSObject
// `titles`: the list's songs as "Title — Artist". `here`: the song playing, -1 none. `last`: the songs the
// message before this one was about, for "it" and "that one", or nil. `wish`: what a phrase
// says songs are like, nil when nothing. `rest`: the words that aren't about particular songs ("make
// it calmer"). A song that was meant but isn't known ("this one" with nothing playing) gives an edit
// whose pick has no places, only words.
+ (NSArray<YTMUListEdit *> *)editsIn:(NSString *)text titles:(NSArray<NSString *> *)titles here:(NSInteger)here last:(NSIndexSet *)last
                                wish:(NSDictionary *(^)(NSString *phrase))wish rest:(NSString **)rest;

// Whether a phrase asks for more or less energy or brightness: "calmer", "too slow", "less sad", "turn it up".
+ (BOOL)shiftIn:(NSString *)phrase energy:(NSInteger *)energy valence:(NSInteger *)valence;
@end
