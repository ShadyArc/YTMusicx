#import <Foundation/Foundation.h>
#import "YTMUListening.h"
#import "YTMUShelf.h"
#import "YTMUStart.h"
#import "YTMUVibeQuery.h"

@class YTMUFitting, YTMUTaste;

// The cards of the start screen: playlists worked out from what they listen to, each one tap from
// playing. A card is a request with a name, so it's made, read and changed like a typed one; how many
// songs it says is what the engine counted. Plain, so it's tested off the phone.
@interface YTMUCard : NSObject
@property (nonatomic, copy, readonly) NSString *key;   // the same card another day has the same one
@property (nonatomic, copy) NSString *name;            // "Sinhala club"; they can rename it
@property (nonatomic, copy, readonly) NSString *note;  // "41 songs, mostly beat"
@property (nonatomic, copy, readonly) NSString *words; // what one would type for it; nil for a card of certain songs, or of a request of theirs
@property (nonatomic, strong, readonly) YTMUStart *start; // what it starts from, when it isn't words
@property (nonatomic, readonly) NSUInteger count;      // songs of theirs that surely fit
@property (nonatomic, readonly) BOOL fresh;            // brings songs they don't have: needs a connection
@property (nonatomic, copy, readonly) NSString *icon;  // an SF Symbol of iOS 13
@property (nonatomic, readonly) double hue;            // 0-1
@property (nonatomic, copy, readonly) NSArray<NSString *> *about; // what it is, as the deck sees it: "k:techno", "f:calm"
- (YTMUVibeQuery *)query; // a new one each time

// A request of theirs as a card; nil name: named after what it asks for. `count`: songs of theirs that surely fit.
+ (YTMUCard *)cardOf:(YTMUVibeQuery *)query name:(NSString *)name songs:(NSUInteger)count;
// A playlist that's there as a card: what it was asked for, from only `among` when it was picked from those; its songs
// when nothing was asked for. nil without either.
+ (YTMUCard *)cardOfList:(NSString *)title asked:(YTMUVibeQuery *)query songs:(NSArray<YTMUTrack *> *)songs among:(NSArray<YTMUTrack *> *)among;
- (YTMUCard *)counted:(NSUInteger)count; // the same with another number of songs, in its note too
- (YTMUCard *)called:(NSString *)name;   // the same under another name
- (YTMUCard *)lookingLike:(YTMUCard *)card; // with that one's icon and colour; nil: as it is
- (YTMUCard *)from:(YTMUStart *)start;   // the same, but of certain songs

- (NSDictionary *)dictionaryValue; // to keep one
+ (YTMUCard *)cardWithDictionary:(NSDictionary *)dict; // nil when it isn't one
@end

@interface YTMUCardRow : NSObject
@property (nonatomic, copy, readonly) NSString *key, *name; // "you", "worlds", "kinds", "back", "further", "doing"
@property (nonatomic, copy, readonly) NSArray<YTMUCard *> *cards;
+ (YTMUCardRow *)row:(NSString *)key name:(NSString *)name cards:(NSArray<YTMUCard *> *)cards;
@end

// What the cards are worked out from.
@interface YTMUDeckFacts : NSObject
@property (nonatomic, strong) YTMUShelf *shelf;                                   // nil: their songs aren't read yet
@property (nonatomic, copy) NSArray<YTMUTrack *> *library;
@property (nonatomic, strong) YTMUListening *listening;                           // nil when Musicx isn't to learn from it
@property (nonatomic, copy) NSDictionary<NSString *, YTMUListenStats *> *listens; // by video id; nil likewise
@property (nonatomic, strong) YTMUTaste *taste;                                   // Less, More and Never
@property (nonatomic) NSTimeInterval now;
@property (nonatomic) BOOL allLikes;                                              // every like was read, back to the first
@property (nonatomic, copy) NSSet<NSString *> *hidden;                            // keys not to show
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *less;                 // `about` of those they want fewer like
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *taps, *showings; // by key
@property (nonatomic, copy) NSSet<NSString *> *before;                            // keys "New ones" is to replace
@end

// What a kind is called on the cards: "Sinhala dance", "Techno"; inside a sentence "techno". nil for no kind.
FOUNDATION_EXPORT NSString *YTMUKindCalled(NSString *mark, BOOL inside);

@interface YTMUDeck : NSObject
// fits: what the engine counts for a request (YTMUPlaylistEngine whatFits:). Takes a while: not on the main thread.
// The kinds of music they have songs of, most played first: "k:techno", "si/edm". Ones heard by ear come last.
+ (NSArray<NSString *> *)kindsOf:(YTMUDeckFacts *)facts;
+ (NSArray<YTMUCardRow *> *)rowsFrom:(YTMUDeckFacts *)facts fits:(YTMUFitting *(^)(YTMUVibeQuery *query))fits;
@end
