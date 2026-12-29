#import "MXPage.h"
#import "../AIPlaylist/YTMUPicker.h"

// What the pages of "Change it" work on together: the settings so far, and how many songs fit them. Counts
// in the background a moment after the last tap; what's no longer asked for is dropped. Main thread only.
@interface MXPicking : NSObject
- (instancetype)initWithCard:(YTMUCard *)card; // goes on where it was left earlier today
@property (nonatomic, strong, readonly) YTMUCard *card;
@property (nonatomic, strong, readonly) YTMUPicker *picker;
@property (nonatomic, readonly) BOOL wentOn;                             // it was half changed earlier
@property (nonatomic, strong, readonly) YTMUFitting *fitting;            // nil until counted; the last one while it counts
@property (nonatomic, readonly) BOOL counting;
@property (nonatomic, copy, readonly) NSArray<YTMUPickWay *> *ways;      // when they're too few; nil until worked out
@property (nonatomic, copy) void (^onCount)(void);

- (void)changed;                                                          // after every change
- (void)done;                                                             // made or kept: nothing half changed any more
- (void)is:(YTMUCard *)card;                                              // it's this one from now on
- (void)readAgain;                                                        // their songs came in
- (YTMUCard *)now;                                                        // as a card, with everything changed so far
- (YTMUStart *)start;

// How many fit with each of these alone on its line: comes in handfuls, those known already at once.
- (void)numbersOf:(NSArray<YTMUPick *> *)picks each:(void (^)(YTMUPick *pick, NSUInteger songs))each;
@end

// What's at the bottom of those pages, over the keyboard: how many fit, what would bring more when they're
// too few, and the buttons.
@interface MXPickBar : UIView
- (instancetype)initWithButtons:(NSArray<UIView *> *)buttons; // the last one takes the room there is
@property (nonatomic) BOOL quiet;                             // the page says it itself: only there when they're too few
@property (nonatomic, copy) void (^onSongs)(void);            // the line was tapped; nil: only a line
@property (nonatomic, copy) void (^onWay)(YTMUPickWay *way);
- (void)addTo:(UIViewController *)page scroll:(UIScrollView *)scroll;
- (void)show:(MXPicking *)work;
@end

BOOL MXNarrow(void); // the narrowest phones: buttons side by side go without their icons there
