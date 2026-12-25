#import <UIKit/UIKit.h>

// The Musicx look, matching YouTube Music: its black, with the colour of the
// account's profile picture filling the top of the screen and fading out further
// down (like its profile and playlist pages), flat cards, white main buttons and
// that colour as the accent. iOS 13+. No @available checks: this toolchain can't
// link them. (pink, lavender, sky and peach are all the accent now.)

extern NSString *const MXThemeDidChangeNotification; // the account colour arrived or changed

@interface MXDream : NSObject
+ (UIColor *)night;   // YouTube Music's black
+ (UIColor *)dusk;    // the account colour, dark: the wash further down
+ (UIColor *)washTop; // the account colour at the very top
+ (UIColor *)accent;  // the account colour, bright
+ (UIColor *)control; // switches that are on: the account colour, dark enough for the white knob
// The profile picture (saved from the last time it was fetched), or nil.
+ (UIImage *)accountPhoto;
// Fetches the profile picture and its colour in the background, at most twice a
// day; posts MXThemeDidChangeNotification when it has it.
+ (void)refreshAccountColor;
// Where the colour comes from: "picture", "song" (the one playing), or the name of a colour (YTMUPickedColours).
@property (class, nonatomic, copy) NSString *look;
+ (void)followSong; // another song is playing: its colour, when that's what was chosen. Main thread
// Another account, or nobody, is signed in: its own picture and colour, or neutral until they're found.
+ (void)accountChanged;
// YouTube Music's account menu opened: its picture is read from it, a moment later.
+ (void)noteAccountMenu:(UIView *)menu;
// Whether the picture is still wanted (none yet, or half a day old).
+ (BOOL)wantsAccountPicture;
// YouTube Music's top bar: its rightmost button (your picture), or nil if it has none.
+ (void)noteTopBarButton:(UIView *)button;
+ (UIColor *)pink;
+ (UIColor *)lavender;
+ (UIColor *)sky;
+ (UIColor *)peach;
+ (UIColor *)text;           // near-white
+ (UIColor *)secondaryText;
+ (UIColor *)tertiaryText;
+ (NSArray *)accentCGColors; // pink → lavender → sky, for buttons
+ (NSArray *)pastelCGColors; // lighter, for headline text
// Four glow colours for a mood: cool and soft for sad or calm, warm and
// bright for happy or energetic. Pass -1 for the default dreamy palette.
+ (NSArray<UIColor *> *)moodColorsForEnergy:(double)energy valence:(double)valence;
+ (UIFont *)rounded:(CGFloat)size weight:(UIFontWeight)weight;      // follows Dynamic Type a little
+ (UIFont *)fixedRounded:(CGFloat)size weight:(UIFontWeight)weight; // fixed size
// ✨ filled with the accent gradient, drawn as-is (not tinted).
+ (UIImage *)sparklesWithPointSize:(CGFloat)pointSize canvas:(CGSize)canvas;
+ (BOOL)reduceMotion;
+ (void)tap;
+ (void)select;
+ (void)success;
+ (void)warning;
@end

// Full-screen animated background.
@interface MXDreamBackgroundView : UIView
- (void)setMoodEnergy:(double)energy valence:(double)valence animated:(BOOL)animated;
@end

// Frosted glass with a hairline border. Put content in contentView.
@interface MXGlassView : UIView
@property (nonatomic, strong, readonly) UIView *contentView;
- (instancetype)initWithCornerRadius:(CGFloat)radius;
@end

// Gradient capsule with a slow shine. Without a title it's a circle.
@interface MXGradientButton : UIControl
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic) BOOL loading;
@end

// Translucent capsule (chips, secondary buttons) or blurred circle (floating buttons).
@interface MXGlassButton : UIControl
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol height:(CGFloat)height;
+ (instancetype)circleWithSymbol:(NSString *)symbol size:(CGFloat)size;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic, copy) NSString *payload; // what a chip does
@property (nonatomic) BOOL selectedLook;       // brighter fill and a pink edge
@end

// One line of text filled with the pastel gradient.
@interface MXGradientLabel : UIView
@property (nonatomic, strong, readonly) UILabel *label;
- (void)setText:(NSString *)text;
@end

// Capsule picker with a sliding gradient thumb.
@interface MXPillPicker : UIControl
- (instancetype)initWithItems:(NSArray<NSString *> *)items;
@property (nonatomic) NSInteger selectedIndex;
@end

// A slim gradient progress bar. Set progress as steps finish; between steps it
// keeps creeping slowly toward the next one, so it never looks stuck. It never
// goes backwards until reset. With showsPercent the percentage sits beside it.
@interface MXProgressBar : UIView
@property (nonatomic) BOOL showsPercent;
// For a count (songs analyzed) rather than steps: shows exactly the progress
// set, without creeping ahead, and goes down when the count does.
@property (nonatomic) BOOL steady;
- (void)setProgress:(double)progress; // 0...1
- (void)reset;                        // back to 0
@end

// Swirling glowing orb, for while a playlist is being made.
@interface MXOrbView : UIView
- (void)startAnimating;
- (void)stopAnimating;
@end

// A short glass message that drops in at the top and fades away.
@interface MXToast : NSObject
+ (void)show:(NSString *)text in:(UIView *)view;
@end
