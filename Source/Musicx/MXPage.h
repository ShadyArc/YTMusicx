#import <UIKit/UIKit.h>
#import "../AIPlaylist/YTMUListening.h"
@class MXTap, YTMUMadeList;

// What Musicx's pages are built of, in YouTube Music's look: a page that scrolls on the account's
// colour, cards, rows, switches with a few choices, bars, pictures, tiles, and sheets that come up
// from the bottom. iOS 13+.

// Clear at the top so the colour shows through, with the title only once scrolled.
void MXStyleBar(UIViewController *page);

UILabel *MXLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color); // as many lines as it needs
UIView *MXInset(UIView *view, CGFloat top, CGFloat side, CGFloat bottom);
void MXFill(UIView *view, UIView *in, CGFloat top, CGFloat side, CGFloat bottom);    // the same, straight into a view
UIView *MXCard(UIView *content);                                                     // with the page's margins
UIView *MXSectionHead(NSString *title, NSString *button, void (^tapped)(void));      // button nil: only the title
CGFloat MXHeightOf(UIView *view, CGFloat width);                                     // laid out at that width
MXTap *MXSmallButton(NSString *title, void (^tapped)(void)); // outlined, next to a section's name
UIImage *MXSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight);
UITextField *MXSearchField(NSString *hint);                                          // 44 high, with a magnifying glass
UITextField *MXWordsField(NSString *hint);                                           // the same for anything else, without it

// Scrolls also when the finger comes down on a button.
@interface MXScrollView : UIScrollView
@end
@interface MXTableView : UITableView
@end

// A page opened from another. Subclasses fill `stack`; rebuild empties it and has it filled again.
@interface MXPage : UIViewController
@property (nonatomic, strong, readonly) UIStackView *stack;
@property (nonatomic, strong, readonly) UIScrollView *scroll;
@property (nonatomic, readonly) BOOL titled; // its title is in the bar from the start; NO unless a page says so
@property (nonatomic, readonly) BOOL asks;   // "Ask or change anything" at its bottom; YES unless a page says no
- (void)fill;
- (void)rebuild;
@end

// Anything to tap.
@interface MXTap : UIControl
@property (nonatomic, copy) void (^onTap)(void);
- (void)hold:(UIView *)content top:(CGFloat)top side:(CGFloat)side bottom:(CGFloat)bottom;
@end

// Their profile picture, round, like YouTube Music's at the top right. Until Musicx has found it, a person
// on the account's colour.
@interface MXAccountButton : MXTap
- (instancetype)initWithSide:(CGFloat)side;
@end

// A picture and what it's of: a song's cover, an artist, an icon.
@interface MXPicture : UIImageView
- (instancetype)initWithSide:(CGFloat)side round:(BOOL)round;
- (void)showSong:(NSString *)videoId;
- (void)showLink:(NSString *)link;
- (void)showArtist:(NSString *)name song:(NSString *)videoId; // the cover of that song when there's no picture of them
- (void)showMade:(YTMUMadeList *)list; // a playlist Musicx made: the cover it drew for it
@end

// A line of a page: a picture or an icon, a title, a line under it, and what's at its end.
@interface MXRow : MXTap
- (instancetype)initWithPicture:(UIView *)picture title:(NSString *)title note:(NSString *)note;
- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title note:(NSString *)note;
@property (nonatomic, strong, readonly) UILabel *titleLabel, *noteLabel;
@property (nonatomic, strong) UIView *end; // a switch, a button; an arrow with showArrow
- (void)showArrow;
- (void)makeRed;
- (void)setNote:(NSString *)note;
@end
MXRow *MXRadio(NSString *title, NSString *note, BOOL on, void (^tapped)(void)); // one of a few on a page, one of them on
// White for the main thing to do, grey for the rest.
UIControl *MXButton(NSString *title, NSString *symbol, BOOL main, CGFloat height, void (^tapped)(void));
MXTap *MXDots(NSString *what, void (^tapped)(void)); // the ⋮ of a song
UISwitch *MXSwitch(BOOL on, id target, SEL action);

// A few choices side by side. solid: the one chosen is white, for a setting; else quiet, for a view.
@interface MXSegments : UIControl
- (instancetype)initWithItems:(NSArray<NSString *> *)items solid:(BOOL)solid;
@property (nonatomic) NSInteger selectedIndex; // -1 for none
@end

// Listening time as bars, one of them picked.
@interface MXBars : UIView
@property (nonatomic, copy) void (^onPick)(NSUInteger index);
- (void)show:(NSArray<YTMUListenBar *> *)bars picked:(NSUInteger)picked growing:(BOOL)growing;
@end

// Shares of a whole in one bar, in steps of one colour.
@interface MXShares : UIView
- (instancetype)initWithValues:(NSArray<NSNumber *> *)values;
+ (UIColor *)colorAt:(NSUInteger)index;
@end

// A playlist to make with one tap.
@interface MXTile : MXTap
- (instancetype)initWithSymbol:(NSString *)symbol color:(UIColor *)color name:(NSString *)name note:(NSString *)note;
- (instancetype)initWithPicture:(UIView *)picture name:(NSString *)name note:(NSString *)note; // 44 by 44
@end

// Views of their own width, side by side, going on in a next line.
@interface MXFlow : UIView
- (instancetype)initWithViews:(NSArray<UIView *> *)views;
@end

// A sheet from the bottom, with things to pick.
@interface MXSheet : UIViewController
- (instancetype)initWithTitle:(NSString *)title text:(NSString *)text;
- (void)addView:(UIView *)view;
- (MXRow *)add:(NSString *)name note:(NSString *)note symbol:(NSString *)symbol then:(void (^)(void))then; // closes it first; symbol nil: only text
- (MXRow *)choose:(NSString *)name note:(NSString *)note symbol:(NSString *)symbol chosen:(BOOL)chosen then:(void (^)(void))then; // one of a few, the one chosen ticked
- (void)showFrom:(UIViewController *)page;
- (void)closeThen:(void (^)(void))then;
@end

// A long list to pick from, with a field to search in.
@interface MXPick : NSObject
@property (nonatomic, copy) NSString *title, *note, *videoId, *artist, *picture; // artist: shows theirs; picture: a link
@property (nonatomic, strong) YTMUMadeList *made; // shows its cover
@property (nonatomic, strong) id value;
+ (instancetype)artist:(NSString *)name note:(NSString *)note song:(NSString *)videoId;
+ (instancetype)song:(YTMUTrack *)song note:(NSString *)note;
@end
@interface MXPickPage : UIViewController
// groups: @[@[@"Artists", @[MXPick…]], …].
- (instancetype)initWithTitle:(NSString *)title groups:(NSArray<NSArray *> *)groups;
@property (nonatomic, copy) NSString *hint;                    // in the search field; nil: no field
@property (nonatomic, copy) NSArray<NSArray *> *groups;         // nil: they're on their way, and it says so
- (void)say:(NSString *)text button:(NSString *)button then:(void (^)(void))then; // in place of a list
@property (nonatomic) BOOL typed;                              // what was typed can be picked too (its value is nil)
@property (nonatomic, copy) void (^onPick)(MXPick *pick);      // one of them
@property (nonatomic, copy) NSString *(^doneTitle)(NSUInteger count); // several: the button to end with
@property (nonatomic, copy) void (^onDone)(NSArray<MXPick *> *picks);
@end

// The page goes to black under what's at the bottom.
@interface MXShade : UIView
@end

// A question before something that can't be undone.
void MXAsk(UIViewController *page, NSString *title, NSString *text, NSString *button, void (^then)(void));
