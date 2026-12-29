#import <Foundation/Foundation.h>
#import "YTMUAccount.h"
#import "YTMUDeck.h"

// The start screen's cards of one account (cards.json): the last ones worked out, so they're there at
// once, and what was said about them: kept, renamed, never shown again, fewer like it.
@interface YTMUCards : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in

@property (nonatomic, copy, readonly) NSArray<YTMUCardRow *> *rows; // those they kept first; nil before the first time
// Worth working out again: `state`, all that they come from in a few words, is another one, or the day or its part is.
- (BOOL)isDue:(NSString *)state at:(NSTimeInterval)now;
// `make` gets what was said about cards (hidden, less, taps, showings, before) and gives the rows; `fits` counts
// for those they kept. Takes a while: not on the main thread.
- (void)workOut:(NSString *)state at:(NSTimeInterval)now from:(NSArray<YTMUCardRow *> *(^)(YTMUDeckFacts *said))make fits:(YTMUFitting *(^)(YTMUVibeQuery *query))fits;
- (void)newOnes:(NSTimeInterval)now; // those that wait; else, the next time they're worked out, others than those there now
// While they're looked at, others worked out meanwhile wait, so that none changes under a finger.
@property (nonatomic) BOOL onScreen;
@property (nonatomic, readonly) BOOL newerWait;
- (void)showNewer;

@property (nonatomic, copy, readonly) NSArray<YTMUCard *> *kept; // the last one first
- (YTMUCard *)keep:(YTMUCard *)card;                // as it is among them; one with the same key makes way
- (void)letGo:(YTMUCard *)card;
- (YTMUCard *)rename:(YTMUCard *)card to:(NSString *)name; // which keeps it
- (YTMUCard *)change:(YTMUCard *)card to:(YTMUVibeQuery *)query songs:(NSUInteger)count; // in its place, under its name

@property (nonatomic, copy, readonly) NSArray<YTMUCard *> *hidden, *less; // the last one first
- (void)hide:(YTMUCard *)card;     // never shown again
- (void)lessLike:(YTMUCard *)card; // gone for now, and fewer of its kind
- (void)bringBack:(YTMUCard *)card;
- (void)bringAllBack;

// The video ids of the lists a card gave the last three times, the last one first: another time others come first.
// `key`: the card's, or "now" for Play now. Not kept while they listen privately.
- (NSArray<NSArray<NSString *> *> *)given:(NSString *)key;
- (void)gave:(NSArray<NSString *> *)videoIds for:(NSString *)key;

// A card half changed (key nil: Pick and mix half picked), there again the same day when the page or the app was
// closed. One at a time; query nil: done with it.
- (void)halfway:(YTMUVibeQuery *)query for:(NSString *)key at:(NSTimeInterval)now;
- (YTMUVibeQuery *)halfwayFor:(NSString *)key at:(NSTimeInterval)now;

// What they do with cards moves them up or down. Not kept while they listen privately, or when Musicx isn't to learn.
- (void)tapped:(YTMUCard *)card;
- (void)shown:(NSArray<YTMUCard *> *)cards;
@end
