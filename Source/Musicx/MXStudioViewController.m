#import "MXStudioViewController.h"
#import "MXDreamUI.h"
#import "MXSettingsController.h"
#import "MXKeyFlow.h"
#import "MXLibraryViewController.h"
#import "MXPrefs.h"
#import "MXPlayer.h"
#import "MXPage.h"
#import "MXTalk.h"
#import "MXTalkCard.h"
#import "../AIPlaylist/YTMUPlayLinks.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUAIClient.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"
#import "../AIPlaylist/YTMUSpoken.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"


typedef NS_ENUM(NSInteger, MXStudioState) {
    MXStudioStateCompose,
    MXStudioStateDreaming,
    MXStudioStateResult,
};

#pragma mark - Words

// Chip title, then the request it writes.
static NSArray<NSArray<NSString *> *> *Vibes(void) {
    return @[@[@"🌙  Late night drive", @"late night drive, moody synths, steady energy"],
             @[@"☔️  Rainy day", @"rainy day, soft and cozy, nothing too upbeat"],
             @[@"🔥  Gym energy", @"high energy workout songs, hype and fast"],
             @[@"📚  Deep focus", @"calm instrumental music to focus and study"],
             @[@"🌅  Golden hour", @"golden hour, warm and dreamy, feel good"],
             @[@"💔  In my feels", @"sad songs for when I'm in my feels"],
             @[@"🪩  Party", @"party songs, danceable and upbeat"],
             @[@"✨  Songs like…", @"songs like "]];
}

static NSArray<NSArray<NSString *> *> *Refinements(void) {
    return @[@[@"⚡️ More upbeat", @"more upbeat"], @[@"🌙 Calmer", @"calmer"], @[@"☀️ Happier", @"happier"],
             @[@"🌧 Moodier", @"moodier"], @[@"🧭 New finds", @"more new finds"], @[@"➕ Longer", @"longer"],
             @[@"➖ Shorter", @"shorter"]];
}

// Shown in the empty prompt, one after another.
static NSArray<NSString *> *Examples(void) {
    return @[@"rainy sunday morning, soft and warm…", @"songs like Blinding Lights", @"edm from my history for the gym",
             @"chill english songs from my liked songs", @"late night drive, moody synths", @"happy 2000s throwbacks, nothing too slow",
             @"focus music without lyrics"];
}

static NSArray<NSString *> *Surprises(void) {
    return @[@"sunday morning coffee, soft acoustic and warm", @"night swim, dreamy and floaty", @"main character energy, upbeat and confident",
             @"90s and 2000s throwbacks that still slap", @"cozy rainy evening, lo-fi and mellow", @"road trip singalongs, happy and loud",
             @"heartbreak but make it danceable", @"songs like Blinding Lights", @"stargazing, slow and spacey", @"sunset on the beach, warm and easy"];
}

static NSString *Ordinal(NSUInteger n) {
    NSUInteger m100 = n % 100, m10 = n % 10;
    NSString *suffix = (m100 >= 11 && m100 <= 13) ? @"th" : m10 == 1 ? @"st" : m10 == 2 ? @"nd" : m10 == 3 ? @"rd" : @"th";
    return [NSString stringWithFormat:@"%lu%@", (unsigned long)n, suffix];
}

static NSString *Trimmed(NSString *s) {
    return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *Capitalized(NSString *s) {
    return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s;
}

static UILabel *Label(NSString *text, UIFont *font, UIColor *color) {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = font;
    l.textColor = color;
    return l;
}

static UILabel *SectionHeader(NSString *text) {
    UILabel *l = [UILabel new];
    l.attributedText = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:12 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.tertiaryText, NSKernAttributeName: @2}];
    l.accessibilityTraits = UIAccessibilityTraitHeader;
    return l;
}

#pragma mark - Artwork

static NSCache<NSString *, UIImage *> *ArtCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 400; });
    return cache;
}

static UIImage *ArtPlaceholder(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56)];
        image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[(id)[MXDream.lavender colorWithAlphaComponent:0.55].CGColor, (id)[MXDream.sky colorWithAlphaComponent:0.35].CGColor];
            CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
            CGContextDrawLinearGradient(ctx.CGContext, g, CGPointZero, CGPointMake(56, 56), 0);
            CGGradientRelease(g);
            CGColorSpaceRelease(space);
            UIImage *note = [[UIImage systemImageNamed:@"music.note" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold]]
                             imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.85] renderingMode:UIImageRenderingModeAlwaysOriginal];
            CGSize s = note.size;
            [note drawInRect:CGRectMake((56 - s.width) / 2, (56 - s.height) / 2, s.width, s.height)];
        }];
    });
    return image;
}

// YouTube's thumbnails are 16:9 with the album art in the middle: keep the middle square.
static UIImage *SquareArt(UIImage *image) {
    CGSize s = image.size;
    CGFloat side = MIN(s.width, s.height);
    if (side <= 0) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 2;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56) format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGFloat k = 56 / side;
        [image drawInRect:CGRectMake(-(s.width - side) / 2 * k, -(s.height - side) / 2 * k, s.width * k, s.height * k)];
    }];
}

#pragma mark - Track cell

@interface MXTrackCell : UITableViewCell
- (void)configureWith:(YTMUPlaylistItem *)item index:(NSUInteger)index;
@end

@implementation MXTrackCell {
    UIView *_card;
    UILabel *_number, *_title, *_artist, *_why, *_meta, *_badge;
    UIImageView *_art;
    UIView *_energyTrack;
    CAGradientLayer *_energyFill;
    double _energy;
    NSString *_videoId;
    NSURLSessionDataTask *_task;
}

static const CGFloat kEnergyWidth = 40, kEnergyHeight = 4;

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _card = [UIView new];
        _card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
        _card.layer.cornerRadius = 18;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.layer.borderWidth = 1;
        _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
        _card.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_card];

        _number = Label(nil, [MXDream fixedRounded:13 weight:UIFontWeightBold], MXDream.tertiaryText);
        _number.textAlignment = NSTextAlignmentCenter;
        _art = [UIImageView new];
        _art.contentMode = UIViewContentModeScaleAspectFill;
        _art.clipsToBounds = YES;
        _art.layer.cornerRadius = 10;
        _art.layer.cornerCurve = kCACornerCurveContinuous;
        _title = Label(nil, [MXDream rounded:16 weight:UIFontWeightSemibold], MXDream.text);
        _artist = Label(nil, [MXDream rounded:14 weight:UIFontWeightRegular], MXDream.secondaryText);
        _why = Label(nil, [MXDream rounded:12 weight:UIFontWeightMedium], [MXDream.sky colorWithAlphaComponent:0.85]);
        _why.lineBreakMode = NSLineBreakByTruncatingTail;
        _meta = Label(nil, [MXDream fixedRounded:12 weight:UIFontWeightMedium], MXDream.tertiaryText);
        _meta.textAlignment = NSTextAlignmentRight;
        _badge = Label(nil, [MXDream fixedRounded:11 weight:UIFontWeightHeavy], MXDream.pink);
        _energyTrack = [UIView new];
        _energyTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        _energyTrack.layer.cornerRadius = 2;
        _energyTrack.clipsToBounds = YES;
        _energyFill = [CAGradientLayer layer];
        _energyFill.colors = [MXDream accentCGColors];
        _energyFill.startPoint = CGPointMake(0, 0.5);
        _energyFill.endPoint = CGPointMake(1, 0.5);
        _energyFill.cornerRadius = 2;
        [_energyTrack.layer addSublayer:_energyFill];

        UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _artist, _why]];
        texts.axis = UILayoutConstraintAxisVertical;
        texts.spacing = 2;
        UIStackView *side = [[UIStackView alloc] initWithArrangedSubviews:@[_badge, _meta, _energyTrack]];
        side.axis = UILayoutConstraintAxisVertical;
        side.alignment = UIStackViewAlignmentTrailing;
        side.spacing = 5;
        for (UIView *v in @[_number, _art, texts, side]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [_card addSubview:v];
        }
        [side setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [side setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [texts setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        [NSLayoutConstraint activateConstraints:@[
            [_card.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:4],
            [_card.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-4],
            [_card.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_card.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [_card.heightAnchor constraintGreaterThanOrEqualToConstant:70],
            [_number.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:6],
            [_number.widthAnchor constraintEqualToConstant:26],
            [_number.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_art.leadingAnchor constraintEqualToAnchor:_number.trailingAnchor constant:4],
            [_art.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_art.widthAnchor constraintEqualToConstant:50],
            [_art.heightAnchor constraintEqualToConstant:50],
            [texts.leadingAnchor constraintEqualToAnchor:_art.trailingAnchor constant:12],
            [texts.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [texts.topAnchor constraintGreaterThanOrEqualToAnchor:_card.topAnchor constant:10],
            [texts.trailingAnchor constraintLessThanOrEqualToAnchor:side.leadingAnchor constant:-10],
            [side.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-14],
            [side.centerYAnchor constraintEqualToAnchor:_card.centerYAnchor],
            [_energyTrack.widthAnchor constraintEqualToConstant:kEnergyWidth],
            [_energyTrack.heightAnchor constraintEqualToConstant:kEnergyHeight],
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_task cancel];
    _task = nil;
}

- (void)configureWith:(YTMUPlaylistItem *)item index:(NSUInteger)index {
    YTMUSongFeatures *f = item.features;
    NSString *artist = f.artist.length ? f.artist : item.track.artist;
    _number.text = [NSString stringWithFormat:@"%lu", (unsigned long)index + 1];
    _title.text = item.track.title;
    _artist.text = artist;
    _why.text = item.why; // why it was picked
    _why.hidden = !item.why.length;

    NSMutableArray *meta = [NSMutableArray array];
    if (f.tempo > 0) [meta addObject:[NSString stringWithFormat:@"%d BPM", (int)llround(f.tempo)]];
    if (f.year > 0) [meta addObject:[NSString stringWithFormat:@"%ld", (long)f.year]];
    _meta.text = [meta componentsJoinedByString:@" · "];
    _meta.hidden = meta.count == 0;
    if (item.discovery) { _badge.text = @"✦ NEW"; _badge.textColor = MXDream.pink; _badge.hidden = NO; }
    else if ([item.track.source isEqualToString:@"liked"]) { _badge.text = @"♥ LIKED"; _badge.textColor = MXDream.lavender; _badge.hidden = NO; }
    else _badge.hidden = YES;
    if (item.held) { _badge.text = @"🔒 LOCKED"; _badge.textColor = MXDream.text; _badge.hidden = NO; }
    _energy = MAX(0, MIN(1, f.energy));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _energyFill.frame = CGRectMake(0, 0, MAX(kEnergyHeight, kEnergyWidth * _energy), kEnergyHeight);
    [CATransaction commit];
    _energyTrack.accessibilityElementsHidden = YES;

    self.isAccessibilityElement = YES;
    self.accessibilityLabel = [NSString stringWithFormat:@"%lu. %@%@%@%@", (unsigned long)index + 1, item.track.title ?: @"",
                               artist.length ? [@", " stringByAppendingString:artist] : @"", item.discovery ? @", new find" : @"",
                               item.why.length ? [@". " stringByAppendingString:item.why] : @""];
    self.accessibilityHint = @"Double tap to play it";
    [self loadArt:item.track.videoId];
}

- (void)loadArt:(NSString *)videoId {
    _videoId = videoId;
    UIImage *cached = videoId ? [ArtCache() objectForKey:videoId] : nil;
    _art.image = cached ?: ArtPlaceholder();
    if (cached || !videoId.length) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/mqdefault.jpg", videoId]];
    if (!url) return;
    __weak typeof(self) weakSelf = self;
    _task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data ? SquareArt([UIImage imageWithData:data] ?: [UIImage new]) : nil;
        if (!image) return;
        [ArtCache() setObject:image forKey:videoId];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXTrackCell *cell = weakSelf;
            if (!cell || ![cell->_videoId isEqualToString:videoId]) return;
            [UIView transitionWithView:cell->_art duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ cell->_art.image = image; } completion:nil];
        });
    }];
    [_task resume];
}

@end

#pragma mark - Small controls

// A tappable glass row (recent requests).
@interface MXPressRow : UIControl
@property (nonatomic, copy) NSString *payload;
@end

@implementation MXPressRow
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.13 : 0.06];
        self.transform = highlighted ? CGAffineTransformMakeScale(0.98, 0.98) : CGAffineTransformIdentity;
    } completion:nil];
}
@end

// A small capsule pointing at a setup step that's still missing: a coloured
// dot, a short line, a chevron. Grows to two lines on a narrow screen.
@interface MXBubble : UIControl
- (instancetype)initWithDot:(UIColor *)color;
- (void)setText:(NSString *)text dot:(UIColor *)color;
@end

@implementation MXBubble {
    UILabel *_label;
    UIView *_dot;
}

- (instancetype)initWithDot:(UIColor *)color {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        self.layer.cornerRadius = 17;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _dot = [UIView new];
        _dot.layer.cornerRadius = 3.5;
        _dot.layer.shadowRadius = 4;
        _dot.layer.shadowOpacity = 0.9;
        _dot.layer.shadowOffset = CGSizeZero;
        _label = Label(nil, [MXDream fixedRounded:13 weight:UIFontWeightSemibold], MXDream.text);
        _label.numberOfLines = 0;
        UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]]];
        chevron.tintColor = MXDream.tertiaryText;
        for (UIView *v in @[_dot, chevron]) {
            [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        }
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_dot, _label, chevron]];
        row.spacing = 8;
        row.alignment = UIStackViewAlignmentCenter;
        row.userInteractionEnabled = NO;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [_dot.widthAnchor constraintEqualToConstant:7],
            [_dot.heightAnchor constraintEqualToConstant:7],
            [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
            [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8],
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:13],
            [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:34],
        ]];
        [self setText:nil dot:color];
    }
    return self;
}

- (void)setText:(NSString *)text dot:(UIColor *)color {
    if (![_label.text isEqualToString:text]) _label.text = text;
    _dot.backgroundColor = color;
    _dot.layer.shadowColor = color.CGColor;
    self.accessibilityLabel = text;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.14 : 0.07];
        self.transform = highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - Studio

@interface MXStudioViewController () <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UITextFieldDelegate>
// Always there
@property (nonatomic, strong) MXDreamBackgroundView *background;
@property (nonatomic, strong) UIView *topFade;
@property (nonatomic, strong) CAGradientLayer *topFadeLayer;
@property (nonatomic, strong) UIButton *accountButton;       // their profile picture, top right, like YouTube Music's
@property (nonatomic, strong) UIImageView *accountPhotoView;
@property (nonatomic, strong) MXGlassButton *leftButton, *settingsButton;
// Compose
@property (nonatomic, strong) UIScrollView *composer;
@property (nonatomic, strong) UIView *promptGlow;
@property (nonatomic, strong) MXGlassView *promptCard;
@property (nonatomic, strong) UITextView *promptView;
@property (nonatomic, strong) UILabel *placeholderLabel, *recentHeader, *footerLabel;
@property (nonatomic, strong) UIStackView *recentStack;
@property (nonatomic, strong) UIStackView *composerStack, *bubbleStack; // bubbles: setup steps still missing
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) MXBubble *libraryBubble, *keyBubble;
@property (nonatomic, strong) MXPillPicker *sourcePicker;
@property (nonatomic, strong) UILabel *sourceCaption;
@property (nonatomic, strong) MXTap *createButton, *micButton, *spareButton; // spare: "Surprise me", or "Clear"
@property (nonatomic, strong) UILabel *createLabel, *spareLabel;
@property (nonatomic, strong) UIImageView *micIcon, *spareIcon;
// While they talk: into the prompt, or into the field under a playlist.
@property (nonatomic, strong) MXTalk *talk;
@property (nonatomic, strong) UIView *talkView;  // what shows it: the card, or a shade with the card
@property (nonatomic, strong) UILabel *talkHint; // under the card on the prompt
@property (nonatomic, strong) MXTap *changeMic;
@property (nonatomic, strong) NSTimer *placeholderTimer;
@property (nonatomic) NSUInteger placeholderIndex;
// Dreaming
@property (nonatomic, strong) UIView *dreaming;
@property (nonatomic, strong) MXOrbView *orb;
@property (nonatomic, strong) UILabel *dreamStatus, *dreamHint;
@property (nonatomic, strong) MXProgressBar *progressBar;
// Result
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) MXGlassView *refineBar;
@property (nonatomic, strong) UITextField *refineField;
@property (nonatomic, strong) UIScrollView *refineChips; // changes to tap
@property (nonatomic, strong) MXGradientButton *sendButton, *saveButton;
@property (nonatomic, strong) NSLayoutConstraint *refineBottom;
@property (nonatomic, strong) MXProgressBar *refineProgress;
// State
@property (nonatomic) MXStudioState state;
@property (nonatomic) NSUInteger generation;   // bumped to drop work that's no longer wanted
@property (nonatomic) CGFloat keyboardLift;
@property (nonatomic) BOOL busy, saved, loadingLibrary;
@property (nonatomic) BOOL fromPlays; // made from a tile, not from words
@property (nonatomic, strong) YTMUPlaylistEngine *engine;
@property (atomic, strong) YTMUPlaylistEngine *buildingEngine; // the one making a playlist right now, to stop it on cancel
@property (nonatomic, strong) NSArray<YTMUPlaylistItem *> *items;
@property (nonatomic, copy) NSString *playlistTitle, *playlistDescription, *understoodBy;
@property (nonatomic, copy) NSString *savedPlaylistId; // once saved, Play uses it
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic, strong) YTMUAccountPlace *place; // the account all this is for
@property (nonatomic) BOOL findingAccount;             // a playlist is waiting to know who's signed in
@end

// The studio that closed to play its playlist: ✨ opens it again, playlist and all.
static MXStudioViewController *sKept;

@implementation MXStudioViewController

+ (instancetype)studio {
    MXStudioViewController *kept = sKept;
    sKept = nil;
    if (kept && !kept.presentingViewController && !kept.view.window) return kept;
    return [self new];
}

// The studio a page was opened from, if it was.
static MXStudioViewController *Under(UIViewController *page) {
    for (UIViewController *vc = page; vc; vc = vc.presentingViewController)
        if ([vc isKindOfClass:[MXStudioViewController class]]) return (MXStudioViewController *)vc;
    return nil;
}

+ (void)make:(YTMUStart *)start from:(UIViewController *)page {
    if (!start || !page) return;
    MXStudioViewController *under = Under(page);
    if (under) { [under dismissViewControllerAnimated:YES completion:^{ [under make:start]; }]; return; }
    MXStudioViewController *studio = [self studio];
    studio.modalPresentationStyle = UIModalPresentationFullScreen;
    [page presentViewController:studio animated:YES completion:^{ [studio make:start]; }];
}

+ (void)play:(NSArray<YTMUTrack *> *)songs at:(NSUInteger)index from:(UIViewController *)page {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSUInteger start = NSNotFound;
    for (NSUInteger i = 0; i < songs.count; i++) {
        if (!songs[i].videoId.length) continue;
        if (i >= index && start == NSNotFound) start = ids.count;
        [ids addObject:songs[i].videoId];
    }
    if (start == NSNotFound) return;
    MXStudioViewController *under = Under(page);
    if (under.state == MXStudioStateResult && under.items.count) sKept = under; // ✨ brings it back
    [MXPlayer closeMusicxScreens:^{ [MXPlayer playIds:ids from:start savedPlaylist:nil done:nil]; }];
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MXDream.night;
    self.view.tintColor = MXDream.pink;

    self.background = [MXDreamBackgroundView new];
    [self fill:self.background];
    [self buildComposer];
    [self buildDreaming];
    [self buildResult];
    [self buildTopBar];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(libraryProgress) name:YTMULibraryProgressNotification object:nil];
    [nc addObserver:self selector:@selector(playRecorded) name:YTMUListenLogDidRecordNotification object:nil];
    [nc addObserver:self selector:@selector(setupChanged) name:YTMUAIModelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(setupChanged) name:MXKeyFlowChangedNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:MXThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(accountChanged) name:YTMUAccountDidChangeNotification object:nil];
    self.place = [YTMUAccount shared].place;

    if (self.initialPrompt.length) self.promptView.text = self.initialPrompt;
    [self promptChanged];
    [self setState:MXStudioStateCompose animated:NO];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_placeholderTimer invalidate];
    [_buildingEngine cancel]; // closed while making a playlist: stop the work behind it
    [_engine cancel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRecents];
    [[YTMULibrary shared] refreshCounts]; // the bubble's percentage; it posts progress when counted
    [self setupChanged];
    [self startPlaceholderTimer];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Gets to know songs not looked up yet while you type, so the playlist is quicker.
    YTMULibrary *library = [YTMULibrary shared];
    if ([library hasSavedCopy]) [library analyzeInBackground];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self endTalk];
    [self.placeholderTimer invalidate];
    self.placeholderTimer = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [[YTMUFeatureStore shared] save]; });
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.topFadeLayer.frame = self.topFade.bounds;
    [CATransaction commit];
    self.promptGlow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.promptGlow.bounds cornerRadius:26].CGPath;
    [self sizeHero];
    [self updateTableInsets];
}

- (void)fill:(UIView *)v {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
}

// A full-width container that centres v.
- (UIView *)centered:(UIView *)v {
    UIView *box = [UIView new];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:box.topAnchor],
        [v.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
        [v.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [v.leadingAnchor constraintGreaterThanOrEqualToAnchor:box.leadingAnchor],
    ]];
    return box;
}

- (UIScrollView *)chipRow:(NSArray<NSArray<NSString *> *> *)chips action:(SEL)action {
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.alwaysBounceHorizontal = YES;
    UIStackView *row = [UIStackView new];
    row.spacing = 8;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSArray<NSString *> *c in chips) {
        MXGlassButton *chip = [[MXGlassButton alloc] initWithTitle:c[0] symbol:nil height:38];
        chip.payload = c[1];
        [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:chip];
    }
    [scroll addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [scroll.heightAnchor constraintEqualToConstant:38],
    ]];
    return scroll;
}

#pragma mark - Building: top bar

// The top of the colour wash, so the fade under the buttons doesn't show as a band.
- (NSArray *)topFadeColors {
    return @[(id)[MXDream.washTop colorWithAlphaComponent:0.9].CGColor, (id)[MXDream.washTop colorWithAlphaComponent:0].CGColor];
}

- (void)themeChanged {
    self.topFadeLayer.colors = [self topFadeColors];
    [self showAccountPhoto];
}

// Your picture at the top right, like YouTube Music's: it opens your Musicx page. Until
// Musicx has found the picture, a person on the account colour.
- (void)showAccountPhoto {
    UIImage *photo = [MXDream accountPhoto];
    if (photo) {
        self.accountPhotoView.image = photo;
        self.accountPhotoView.contentMode = UIViewContentModeScaleAspectFill;
        self.accountButton.backgroundColor = nil;
    } else {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
        self.accountPhotoView.image = [UIImage systemImageNamed:@"person.fill" withConfiguration:config];
        self.accountPhotoView.tintColor = MXDream.text;
        self.accountPhotoView.contentMode = UIViewContentModeCenter;
        self.accountButton.backgroundColor = MXDream.control;
    }
    self.accountButton.hidden = NO;
    self.settingsButton.hidden = YES;
}

- (void)buildTopBar {
    // Darkens the very top a little so the floating buttons and status bar stay readable over the list.
    self.topFade = [UIView new];
    self.topFade.userInteractionEnabled = NO;
    self.topFadeLayer = [CAGradientLayer layer];
    self.topFadeLayer.colors = [self topFadeColors];
    [self.topFade.layer addSublayer:self.topFadeLayer];

    self.leftButton = [MXGlassButton circleWithSymbol:@"xmark" size:40];
    [self.leftButton addTarget:self action:@selector(leftTapped) forControlEvents:UIControlEventTouchUpInside];
    self.settingsButton = [MXGlassButton circleWithSymbol:@"gearshape" size:40];
    self.settingsButton.accessibilityLabel = @"Musicx Settings";
    [self.settingsButton addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    self.accountButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.accountButton.accessibilityLabel = @"Your Musicx";
    self.accountButton.layer.cornerRadius = 18;
    self.accountButton.clipsToBounds = YES;
    [self.accountButton addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    self.accountPhotoView = [UIImageView new];
    self.accountPhotoView.contentMode = UIViewContentModeScaleAspectFill;
    self.accountPhotoView.userInteractionEnabled = NO;
    self.accountPhotoView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.accountButton addSubview:self.accountPhotoView];

    for (UIView *v in @[self.topFade, self.leftButton, self.settingsButton, self.accountButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.topFade.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.topFade.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.topFade.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.topFade.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:60],
        [self.leftButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.leftButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.settingsButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.settingsButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.accountButton.centerYAnchor constraintEqualToAnchor:self.settingsButton.centerYAnchor],
        [self.accountButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
        [self.accountButton.widthAnchor constraintEqualToConstant:36],
        [self.accountButton.heightAnchor constraintEqualToConstant:36],
        [self.accountPhotoView.topAnchor constraintEqualToAnchor:self.accountButton.topAnchor],
        [self.accountPhotoView.bottomAnchor constraintEqualToAnchor:self.accountButton.bottomAnchor],
        [self.accountPhotoView.leadingAnchor constraintEqualToAnchor:self.accountButton.leadingAnchor],
        [self.accountPhotoView.trailingAnchor constraintEqualToAnchor:self.accountButton.trailingAnchor],
    ]];
    [self showAccountPhoto];
}

#pragma mark - Building: compose

- (NSString *)whenText {
    NSInteger h = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    return h >= 5 && h < 12 ? @"this morning?" : h >= 12 && h < 18 ? @"today?" : @"tonight?";
}

- (void)buildComposer {
    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.composer = scroll;
    [self fill:scroll];

    UILabel *overlineText = [UILabel new];
    overlineText.attributedText = [[NSAttributedString alloc] initWithString:@"✦  MUSICX AI" attributes:@{
        NSFontAttributeName: [MXDream fixedRounded:13 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: MXDream.secondaryText, NSKernAttributeName: @2.6}];
    UIStackView *overline = [[UIStackView alloc] initWithArrangedSubviews:@[overlineText]];
    overline.spacing = 10;
    overline.alignment = UIStackViewAlignmentCenter;
    MXGradientLabel *line1 = [MXGradientLabel new], *line2 = [MXGradientLabel new];
    line1.label.font = line2.label.font = [MXDream fixedRounded:36 weight:UIFontWeightHeavy];
    [line1 setText:@"What's the vibe"];
    [line2 setText:[self whenText]];
    line1.accessibilityLabel = [NSString stringWithFormat:@"What's the vibe %@", [self whenText]];
    line2.isAccessibilityElement = NO;
    UILabel *sub = Label(@"Tell me a mood, a moment or a song you love, and I'll make the playlist.",
                         [MXDream rounded:16 weight:UIFontWeightRegular], MXDream.secondaryText);
    sub.numberOfLines = 0;

    // The prompt: a glass card that glows while you type.
    self.promptGlow = [UIView new];
    self.promptGlow.layer.shadowColor = MXDream.lavender.CGColor;
    self.promptGlow.layer.shadowRadius = 24;
    self.promptGlow.layer.shadowOpacity = 0;
    self.promptGlow.layer.shadowOffset = CGSizeZero;
    self.promptCard = [[MXGlassView alloc] initWithCornerRadius:26];
    self.promptCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptGlow addSubview:self.promptCard];

    self.promptView = [UITextView new];
    self.promptView.backgroundColor = [UIColor clearColor];
    self.promptView.textColor = MXDream.text;
    self.promptView.font = [MXDream rounded:20 weight:UIFontWeightMedium];
    self.promptView.tintColor = MXDream.pink;
    self.promptView.keyboardAppearance = UIKeyboardAppearanceDark;
    self.promptView.returnKeyType = UIReturnKeyGo;
    self.promptView.textContainerInset = UIEdgeInsetsMake(18, 18, 6, 18);
    self.promptView.textContainer.lineFragmentPadding = 0;
    self.promptView.delegate = self;
    self.promptView.accessibilityLabel = @"Describe the playlist";
    self.promptView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptCard.contentView addSubview:self.promptView];

    self.placeholderLabel = Label(Examples().firstObject, self.promptView.font, [UIColor colorWithWhite:1 alpha:0.36]);
    self.placeholderLabel.numberOfLines = 2;
    self.placeholderLabel.userInteractionEnabled = NO;
    self.placeholderLabel.isAccessibilityElement = NO;
    self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.promptCard.contentView addSubview:self.placeholderLabel];

    // Under the words: something to start with or a way to start over, talking, and off it goes.
    __weak typeof(self) weakSelf = self;
    self.spareIcon = [UIImageView new];
    self.spareIcon.tintColor = MXDream.secondaryText;
    self.spareLabel = MXLabel(nil, 15, UIFontWeightSemibold, MXDream.secondaryText);
    self.spareLabel.numberOfLines = 1;
    UIStackView *spare = [[UIStackView alloc] initWithArrangedSubviews:@[self.spareIcon, self.spareLabel]];
    spare.spacing = 8;
    spare.alignment = UIStackViewAlignmentCenter;
    self.spareButton = [MXTap new];
    [self.spareButton hold:spare top:12 side:6 bottom:12];
    self.spareButton.onTap = ^{ [weakSelf spareTapped]; };
    self.micIcon = [[UIImageView alloc] initWithImage:MXSymbol(@"mic", 17, UIImageSymbolWeightSemibold)];
    self.micIcon.contentMode = UIViewContentModeCenter;
    self.micButton = [MXTap new];
    [self.micButton hold:self.micIcon top:0 side:0 bottom:0];
    self.micButton.layer.cornerRadius = 21;
    self.micButton.accessibilityLabel = @"Talk instead of typing";
    self.micButton.onTap = ^{ [weakSelf talkForChange:NO]; };
    self.micButton.hidden = ![MXTalk allowedInThisBuild]; // iOS closes an app that asks without saying why
    self.createLabel = MXLabel(@"Create", 15, UIFontWeightSemibold, MXDream.night);
    self.createLabel.numberOfLines = 1;
    self.createButton = [MXTap new];
    [self.createButton hold:self.createLabel top:0 side:19 bottom:0];
    self.createButton.layer.cornerRadius = 21;
    self.createButton.accessibilityLabel = @"Create my playlist";
    self.createButton.onTap = ^{ [weakSelf generate]; };
    for (UIView *v in @[self.spareButton, self.micButton, self.createButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.promptCard.contentView addSubview:v];
    }
    [self.createButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.createLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *content = self.promptCard.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [self.promptCard.topAnchor constraintEqualToAnchor:self.promptGlow.topAnchor],
        [self.promptCard.bottomAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor],
        [self.promptCard.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor],
        [self.promptCard.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor],
        [self.promptGlow.heightAnchor constraintEqualToConstant:164],
        [self.promptView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.promptView.bottomAnchor constraintEqualToAnchor:self.createButton.topAnchor constant:-4],
        [self.promptView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.promptView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.placeholderLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [self.placeholderLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [self.placeholderLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [self.spareButton.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
        [self.spareButton.centerYAnchor constraintEqualToAnchor:self.createButton.centerYAnchor],
        [self.spareButton.trailingAnchor constraintLessThanOrEqualToAnchor:self.micButton.leadingAnchor constant:-6],
        [self.micButton.widthAnchor constraintEqualToConstant:42],
        [self.micButton.heightAnchor constraintEqualToConstant:42],
        [self.micButton.trailingAnchor constraintEqualToAnchor:self.createButton.leadingAnchor constant:-8],
        [self.micButton.centerYAnchor constraintEqualToAnchor:self.createButton.centerYAnchor],
        [self.createButton.heightAnchor constraintEqualToConstant:42],
        [self.createButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
        [self.createButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
    ]];

    UILabel *vibesHeader = SectionHeader(@"TRY A VIBE");
    UIScrollView *vibes = [self chipRow:Vibes() action:@selector(vibeTapped:)];
    vibes.clipsToBounds = NO; // chips run on past the margins as you scroll
    UILabel *fromHeader = SectionHeader(@"MADE FROM");
    self.sourcePicker = [[MXPillPicker alloc] initWithItems:@[@"♥ Liked", @"↺ History", @"✦ Both", @"🌍 Everywhere"]];
    self.sourcePicker.selectedIndex = MAX(0, MIN(3, MXPrefInteger(MXStudioSourceKey, 2)));
    [self.sourcePicker addTarget:self action:@selector(sourceChanged) forControlEvents:UIControlEventValueChanged];
    self.sourceCaption = Label(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.sourceCaption.numberOfLines = 0;
    self.sourceCaption.textAlignment = NSTextAlignmentCenter;
    [self updateSourceCaption];

    self.recentHeader = SectionHeader(@"RECENT");
    self.recentStack = [UIStackView new];
    self.recentStack.axis = UILayoutConstraintAxisVertical;
    self.recentStack.spacing = 8;

    self.footerLabel = Label(nil, [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    self.footerLabel.numberOfLines = 0;
    self.footerLabel.textAlignment = NSTextAlignmentCenter;

    // Small bubbles for the setup steps still missing, under the subtitle.
    self.subtitleLabel = sub;
    self.libraryBubble = [[MXBubble alloc] initWithDot:MXDream.sky];
    [self.libraryBubble addTarget:self action:@selector(libraryBubbleTapped) forControlEvents:UIControlEventTouchUpInside];
    self.keyBubble = [[MXBubble alloc] initWithDot:MXDream.pink];
    [self.keyBubble addTarget:self action:@selector(keyBubbleTapped) forControlEvents:UIControlEventTouchUpInside];
    self.bubbleStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.libraryBubble, self.keyBubble]];
    self.bubbleStack.axis = UILayoutConstraintAxisVertical;
    self.bubbleStack.alignment = UIStackViewAlignmentLeading;
    self.bubbleStack.spacing = 8;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[overline, line1, line2, sub, self.bubbleStack, self.promptGlow, vibesHeader, vibes,
                                                                         fromHeader, self.sourcePicker, self.sourceCaption,
                                                                         self.recentHeader, self.recentStack, self.footerLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:10 afterView:overline];
    [stack setCustomSpacing:0 afterView:line1];
    [stack setCustomSpacing:12 afterView:line2];
    [stack setCustomSpacing:24 afterView:sub]; // 14 while there are bubbles, see updateBubbles
    [stack setCustomSpacing:24 afterView:self.bubbleStack];
    [stack setCustomSpacing:28 afterView:self.promptGlow];
    [stack setCustomSpacing:26 afterView:vibes];
    [stack setCustomSpacing:8 afterView:self.sourcePicker];
    [stack setCustomSpacing:34 afterView:self.sourceCaption];
    [stack setCustomSpacing:28 afterView:self.recentStack];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    self.composerStack = stack;
    [self updateBubbles];

    NSLayoutConstraint *fullWidth = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48];
    fullWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:64],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        fullWidth,
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
}

- (UIView *)recentRowFor:(NSDictionary *)session {
    MXPressRow *row = [MXPressRow new];
    row.payload = session[@"prompt"];
    row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    row.layer.cornerRadius = 18;
    row.layer.cornerCurve = kCACornerCurveContinuous;
    row.layer.borderWidth = 1;
    row.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.08].CGColor;
    [row addTarget:self action:@selector(recentTapped:) forControlEvents:UIControlEventTouchUpInside];

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"clock.arrow.circlepath"]];
    icon.tintColor = MXDream.lavender;
    icon.contentMode = UIViewContentModeCenter;
    UILabel *prompt = Label(session[@"prompt"], [MXDream rounded:15 weight:UIFontWeightMedium], MXDream.text);
    NSString *name = [session[@"name"] isKindOfClass:[NSString class]] ? session[@"name"] : @"";
    UILabel *named = Label(name.length ? name : @"Not saved", [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[prompt, named]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.left"]];
    arrow.tintColor = MXDream.tertiaryText;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[icon, texts, arrow]];
    line.spacing = 12;
    line.alignment = UIStackViewAlignmentCenter;
    line.userInteractionEnabled = NO;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:line];
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [line.topAnchor constraintEqualToAnchor:row.topAnchor constant:12],
        [line.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-12],
        [line.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14],
        [line.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14],
        [icon.widthAnchor constraintEqualToConstant:24],
    ]];
    row.isAccessibilityElement = YES;
    row.accessibilityLabel = [NSString stringWithFormat:@"Use again: %@", session[@"prompt"]];
    row.accessibilityTraits = UIAccessibilityTraitButton;
    return row;
}

- (void)reloadRecents {
    for (UIView *v in self.recentStack.arrangedSubviews) {
        [self.recentStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *s in [[YTMUTasteMemory shared].sessions reverseObjectEnumerator]) {
        NSString *prompt = [s[@"prompt"] isKindOfClass:[NSString class]] ? Trimmed(s[@"prompt"]) : nil;
        if (!prompt.length || [seen containsObject:prompt.lowercaseString]) continue;
        [seen addObject:prompt.lowercaseString];
        [self.recentStack addArrangedSubview:[self recentRowFor:s]];
        if (seen.count >= 4) break;
    }
    self.recentHeader.hidden = self.recentStack.hidden = seen.count == 0;
}

- (void)libraryProgress {
    [self updateFooter];
    [self updateBubbles];
    // While the library is read for a playlist, say how far it has got (also when
    // another part of the app started reading it and this playlist waits for it).
    NSString *text = [YTMULibrary shared].loadingText;
    if (self.loadingLibrary && self.state == MXStudioStateDreaming && text.length) [self setDreamStatusText:text];
}

- (void)updateFooter {
    NSString *ai = ![YTMUAIClient isConfigured] ? @"Everything runs on your phone."
        : [YTMUAIClient whyNotWorking] ?: [NSString stringWithFormat:@"%@ helps understand your words and songs.", [YTMUAIClient modelName]];
    self.footerLabel.text = [NSString stringWithFormat:@"Songs only ever come from your music and YouTube Music.\n%@", ai];
}

// Another account, or nobody, is signed in. A playlist made for the last one, or being made,
// is closed; what was typed stays. One being saved is still noted for the account it's for.
- (void)accountChanged {
    MXStudioViewController *me = self; // sKept may be all that holds it
    if (sKept == me) sKept = nil;
    YTMUAccountPlace *now = [YTMUAccount shared].place;
    if (me.findingAccount || now == me.place) return; // the one being made takes whoever it turns out to be
    NSString *text = YTMUSwitchedText(!now.name, !me.place.name);
    me.place = now;
    [me endTalk];
    if (me.state == MXStudioStateResult && [me.presentedViewController isKindOfClass:[UIAlertController class]]) [me dismissViewControllerAnimated:NO completion:nil]; // about that playlist
    me.saveButton.loading = NO;
    me.loadingLibrary = NO;
    if (me.state != MXStudioStateCompose || me.busy) [me startOver];
    else { [me reloadRecents]; [me setupChanged]; }
    [[YTMULibrary shared] refreshCounts];
    if (text && me.view.window) [MXToast show:text in:me.view];
}

// A key was added, checked or removed, the model changed, or settings closed.
- (void)setupChanged {
    [self updateFooter];
    [self updateBubbles];
}

#pragma mark - Bubbles

// What the library bubble says, or nil when the library is analyzed.
- (NSString *)libraryBubbleText {
    YTMULibrary *library = [YTMULibrary shared];
    YTMULibraryStage stage = library.stage;
    if (stage == YTMULibraryStageDone) return nil;
    NSUInteger total = library.totalCount;
    if (stage == YTMULibraryStageListening) { // the details are in: listening is a bonus, said quietly
        long heard = total ? (long)floor(100.0 * MIN(library.heardCount, total) / total) : 0;
        return library.isAnalyzing ? [NSString stringWithFormat:@"Listening to your songs · %ld%%", heard]
                                   : [NSString stringWithFormat:@"Songs %ld%% heard · tap to continue", heard];
    }
    long percent = total ? (long)floor(100.0 * MIN(library.analyzedCount, total) / total) : 0;
    if (library.isAnalyzing) return total ? [NSString stringWithFormat:@"Analyzing your library · %ld%%", percent] : @"Analyzing your library…";
    if (![library wasStarted] || (!total && library.problem)) return @"Library not analyzed · needed for good results";
    return total ? [NSString stringWithFormat:@"Library %ld%% analyzed · tap to continue", percent] : nil; // counts on their way
}

- (void)updateBubbles {
    if (!self.bubbleStack) return;
    NSString *library = [self libraryBubbleText];
    [self.libraryBubble setText:library dot:MXDream.sky];

    NSString *key = nil;
    UIColor *keyDot = MXDream.pink;
    if ([MXKeyFlow checkingProvider]) key = @"Checking your AI key…";
    else if (![YTMUAIClient isConfigured]) // a saved key they chose not to use is their choice
        key = [YTMUAIClient geminiKey].length || [YTMUAIClient claudeKey].length ? nil : @"No AI key · needed for good results";
    else if ([YTMUAIClient keyProblemFor:[YTMUAIClient provider]]) { key = @"AI key not working · tap to fix"; keyDot = MXDream.peach; }
    [self.keyBubble setText:key dot:keyDot];

    BOOL showLibrary = library != nil, showKey = key != nil, any = showLibrary || showKey;
    BOOL same = self.libraryBubble.hidden == !showLibrary && self.keyBubble.hidden == !showKey && self.bubbleStack.hidden == !any;
    void (^change)(void) = ^{
        [self.composerStack setCustomSpacing:any ? 14 : 24 afterView:self.subtitleLabel];
        // Only what changes: setting hidden again inside an animation confuses UIStackView.
        if (self.libraryBubble.hidden != !showLibrary) self.libraryBubble.hidden = !showLibrary;
        if (self.keyBubble.hidden != !showKey) self.keyBubble.hidden = !showKey;
        if (self.bubbleStack.hidden != !any) self.bubbleStack.hidden = !any;
        self.libraryBubble.alpha = showLibrary;
        self.keyBubble.alpha = showKey;
    };
    if (same || !self.view.window) { change(); return; }
    [UIView animateWithDuration:0.3 animations:^{
        change();
        [self.composer layoutIfNeeded];
    }];
}

- (void)libraryBubbleTapped {
    [MXDream tap];
    YTMULibrary *library = [YTMULibrary shared];
    if (!library.isAnalyzing && ![library isComplete]) [library analyzeInBackground]; // start, or carry on
    MXLibraryViewController *screen = [MXLibraryViewController new];
    screen.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:screen animated:YES completion:nil];
}

- (void)keyBubbleTapped {
    if ([MXKeyFlow checkingProvider]) return;
    if (![YTMUAIClient isConfigured]) {
        [MXDream tap];
        [MXKeyFlow offerGeminiKeyFrom:self];
    } else {
        [self openSettings]; // the key that stopped working, to fix
    }
}

#pragma mark - Building: dreaming

- (void)buildDreaming {
    self.dreaming = [UIView new];
    [self fill:self.dreaming];

    self.orb = [MXOrbView new];
    self.dreamStatus = Label(nil, [MXDream rounded:20 weight:UIFontWeightSemibold], MXDream.text);
    self.dreamStatus.numberOfLines = 0;
    self.dreamStatus.textAlignment = NSTextAlignmentCenter;
    self.dreamStatus.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
    self.progressBar = [MXProgressBar new];
    self.progressBar.showsPercent = YES;
    // Only the very first time, while the liked songs and history are read for the first time.
    self.dreamHint = Label(@"The first one takes a little longer while I read your liked songs and history.",
                           [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    self.dreamHint.numberOfLines = 0;
    self.dreamHint.textAlignment = NSTextAlignmentCenter;
    self.dreamHint.hidden = YES;
    MXGlassButton *cancel = [[MXGlassButton alloc] initWithTitle:@"Cancel" symbol:nil height:40];
    [cancel addTarget:self action:@selector(cancelDreaming) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.orb, self.dreamStatus, self.progressBar, self.dreamHint, cancel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    [stack setCustomSpacing:28 afterView:self.orb];
    [stack setCustomSpacing:18 afterView:self.dreamStatus];
    [stack setCustomSpacing:20 afterView:self.progressBar];
    [stack setCustomSpacing:32 afterView:self.dreamHint];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dreaming addSubview:stack];
    NSLayoutConstraint *wide = [stack.widthAnchor constraintEqualToAnchor:self.dreaming.widthAnchor constant:-64];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [stack.centerXAnchor constraintEqualToAnchor:self.dreaming.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.dreaming.centerYAnchor constant:-16],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:420],
        [self.orb.widthAnchor constraintEqualToConstant:210],
        [self.orb.heightAnchor constraintEqualToConstant:210],
        [self.progressBar.widthAnchor constraintEqualToAnchor:stack.widthAnchor multiplier:0.8],
        [self.progressBar.widthAnchor constraintLessThanOrEqualToConstant:300],
    ]];
}

- (void)setDreamStatusText:(NSString *)text {
    if (!text.length || [self.dreamStatus.text isEqualToString:text]) return;
    // Counting up ("12/120") just updates; a new step fades in.
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
    NSString *(^shape)(NSString *) = ^(NSString *s) { return [[s componentsSeparatedByCharactersInSet:digits] componentsJoinedByString:@""]; };
    if (self.dreamStatus.text && [shape(self.dreamStatus.text) isEqualToString:shape(text)]) { self.dreamStatus.text = text; return; }
    [UIView transitionWithView:self.dreamStatus duration:0.4 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ self.dreamStatus.text = text; } completion:nil];
}

#pragma mark - Building: result

- (void)buildResult {
    UITableView *t = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    t.backgroundColor = [UIColor clearColor];
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.showsVerticalScrollIndicator = NO;
    t.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 78;
    t.dataSource = self;
    t.delegate = self;
    [t registerClass:[MXTrackCell class] forCellReuseIdentifier:@"track"];
    UILabel *hint = Label(@"Swipe a song left to swap or remove it, right to lock it or get more like it. Or just say it: “swap the slow ones”, “put this one first”.",
                          [MXDream rounded:13 weight:UIFontWeightRegular], MXDream.tertiaryText);
    hint.numberOfLines = 0;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.frame = CGRectMake(0, 0, 320, 84);
    t.tableFooterView = hint;
    self.tableView = t;
    [self fill:t];

    self.refineBar = [[MXGlassView alloc] initWithCornerRadius:28];
    self.refineBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.refineBar];
    UIView *content = self.refineBar.contentView;

    UIScrollView *chips = [self chipRow:Refinements() action:@selector(refineChipTapped:)];
    chips.contentInset = UIEdgeInsetsMake(0, 12, 0, 12);
    chips.contentOffset = CGPointMake(-12, 0);
    chips.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:chips];
    self.refineChips = chips;

    UIView *field = [UIView new];
    field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    field.layer.cornerRadius = 22;
    field.layer.borderWidth = 1;
    field.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:field];

    self.refineField = [UITextField new];
    self.refineField.textColor = MXDream.text;
    self.refineField.font = [MXDream rounded:16 weight:UIFontWeightMedium];
    self.refineField.tintColor = MXDream.pink;
    self.refineField.keyboardAppearance = UIKeyboardAppearanceDark;
    self.refineField.returnKeyType = UIReturnKeySend;
    self.refineField.delegate = self;
    self.refineField.translatesAutoresizingMaskIntoConstraints = NO;
    [self setRefinePlaceholder:@"Tell me what to change…"];
    [field addSubview:self.refineField];
    __weak typeof(self) weakSelf = self;
    UIImageView *mic = [[UIImageView alloc] initWithImage:MXSymbol(@"mic", 17, UIImageSymbolWeightMedium)];
    mic.contentMode = UIViewContentModeCenter;
    mic.tintColor = MXDream.text;
    self.changeMic = [MXTap new];
    [self.changeMic hold:mic top:0 side:0 bottom:0];
    self.changeMic.accessibilityLabel = @"Say a change";
    self.changeMic.onTap = ^{ [weakSelf talkForChange:YES]; };
    self.changeMic.hidden = ![MXTalk allowedInThisBuild];
    self.changeMic.translatesAutoresizingMaskIntoConstraints = NO;
    [field addSubview:self.changeMic];
    // While a change is being made: a thin bar along the bottom of the field.
    self.refineProgress = [MXProgressBar new];
    self.refineProgress.hidden = YES;
    self.refineProgress.translatesAutoresizingMaskIntoConstraints = NO;
    [field addSubview:self.refineProgress];

    self.sendButton = [[MXGradientButton alloc] initWithTitle:nil symbol:@"arrow.up" height:44];
    self.sendButton.accessibilityLabel = @"Apply change";
    [self.sendButton addTarget:self action:@selector(sendRefine) forControlEvents:UIControlEventTouchUpInside];
    self.sendButton.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.sendButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.refineBottom = [self.refineBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8];
    NSLayoutConstraint *wide = [self.refineBar.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-20];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        self.refineBottom, wide,
        [self.refineBar.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.refineBar.widthAnchor constraintLessThanOrEqualToConstant:640],
        [chips.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [chips.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [chips.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:chips.bottomAnchor constant:10],
        [field.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
        [field.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
        [field.heightAnchor constraintEqualToConstant:44],
        [field.trailingAnchor constraintEqualToAnchor:self.sendButton.leadingAnchor constant:-8],
        [self.sendButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
        [self.sendButton.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
        [self.refineField.leadingAnchor constraintEqualToAnchor:field.leadingAnchor constant:16],
        [self.refineField.trailingAnchor constraintEqualToAnchor:self.changeMic.leadingAnchor constant:-2],
        [self.changeMic.trailingAnchor constraintEqualToAnchor:field.trailingAnchor constant:-2],
        [self.changeMic.topAnchor constraintEqualToAnchor:field.topAnchor],
        [self.changeMic.bottomAnchor constraintEqualToAnchor:field.bottomAnchor],
        [self.changeMic.widthAnchor constraintEqualToConstant:self.changeMic.hidden ? 6 : 44],
        [self.refineField.topAnchor constraintEqualToAnchor:field.topAnchor],
        [self.refineField.bottomAnchor constraintEqualToAnchor:field.bottomAnchor],
        [self.refineProgress.leadingAnchor constraintEqualToAnchor:field.leadingAnchor constant:18],
        [self.refineProgress.trailingAnchor constraintEqualToAnchor:field.trailingAnchor constant:-18],
        [self.refineProgress.bottomAnchor constraintEqualToAnchor:field.bottomAnchor constant:-5],
        [self.refineProgress.heightAnchor constraintEqualToConstant:3],
    ]];
}

- (void)setRefinePlaceholder:(NSString *)text {
    self.refineField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:text ?: @""
        attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.4]}];
}

- (void)updateTableInsets {
    CGFloat bottom = self.state == MXStudioStateResult ? self.refineBar.frame.size.height + 20 + self.keyboardLift : 20;
    UIEdgeInsets inset = UIEdgeInsetsMake(52, 0, bottom, 0);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.tableView.contentInset, inset)) {
        self.tableView.contentInset = inset;
        self.tableView.verticalScrollIndicatorInsets = inset;
    }
}

// Cover, name, how the request was understood, and the main buttons.
- (void)rebuildHero {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : self.view.bounds.size.width;
    CGFloat textWidth = MIN(520, width - 48);
    UIView *hero = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 600)];

    // Cover, floating gently, with a glow in the playlist's colours.
    UIView *coverWrap = [UIView new];
    UIColor *glow = [MXDream moodColorsForEnergy:self.engine.query.energy valence:self.engine.query.valence].firstObject;
    coverWrap.layer.shadowColor = [glow colorWithAlphaComponent:1].CGColor;
    coverWrap.layer.shadowOpacity = 0.55;
    coverWrap.layer.shadowRadius = 32;
    coverWrap.layer.shadowOffset = CGSizeMake(0, 16);
    UIImageView *cover = [[UIImageView alloc] initWithImage:self.cover];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 30;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.userInteractionEnabled = YES;
    cover.isAccessibilityElement = YES;
    cover.accessibilityLabel = @"Playlist cover. Double tap to share it.";
    cover.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitImage;
    [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(shareCover)]];
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    [coverWrap addSubview:cover];
    CGFloat side = MIN(240, width * 0.62);
    [NSLayoutConstraint activateConstraints:@[
        [cover.topAnchor constraintEqualToAnchor:coverWrap.topAnchor],
        [cover.bottomAnchor constraintEqualToAnchor:coverWrap.bottomAnchor],
        [cover.leadingAnchor constraintEqualToAnchor:coverWrap.leadingAnchor],
        [cover.trailingAnchor constraintEqualToAnchor:coverWrap.trailingAnchor],
        [cover.widthAnchor constraintEqualToConstant:side],
        [cover.heightAnchor constraintEqualToConstant:side],
    ]];
    coverWrap.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:30].CGPath;
    if (![MXDream reduceMotion]) {
        CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        bob.fromValue = @(-4);
        bob.toValue = @(5);
        bob.duration = 3.4;
        bob.autoreverses = YES;
        bob.repeatCount = HUGE_VALF;
        bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        bob.removedOnCompletion = NO;
        [coverWrap.layer addAnimation:bob forKey:@"bob"];
    }

    // Title with a pencil: tap to rename.
    UILabel *title = [UILabel new];
    NSMutableAttributedString *titleText = [[NSMutableAttributedString alloc] initWithString:self.playlistTitle ?: @"Your Mix" attributes:@{
        NSFontAttributeName: [MXDream rounded:28 weight:UIFontWeightBold], NSForegroundColorAttributeName: MXDream.text}];
    if (!self.saved) {
        UIImage *pencil = [[UIImage systemImageNamed:@"pencil" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]
                           imageWithTintColor:MXDream.tertiaryText renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (pencil) {
            NSTextAttachment *a = [NSTextAttachment new];
            a.image = pencil;
            [titleText appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
            [titleText appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        }
    }
    title.attributedText = titleText;
    title.numberOfLines = 3;
    title.textAlignment = NSTextAlignmentCenter;
    title.preferredMaxLayoutWidth = textWidth;
    title.userInteractionEnabled = YES;
    title.accessibilityTraits = UIAccessibilityTraitHeader | UIAccessibilityTraitButton;
    title.accessibilityHint = @"Double tap to rename";
    [title addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rename)]];

    UILabel *desc = Label(self.playlistDescription, [MXDream rounded:15 weight:UIFontWeightRegular], MXDream.secondaryText);
    desc.numberOfLines = 0;
    desc.textAlignment = NSTextAlignmentCenter;
    desc.preferredMaxLayoutWidth = textWidth;

    // How the request was read.
    NSString *summary = [self.engine.query summary];
    NSString *by = self.fromPlays ? @"Made from what you play" : self.understoodBy ? [NSString stringWithFormat:@"Understood by %@", self.understoodBy] : @"Understood on your phone";
    UILabel *understood = Label([NSString stringWithFormat:summary.length || !self.fromPlays ? @"✦  %@ · %@" : @"✦  %@", by, summary.length ? summary : @"general vibe"],
                                [MXDream rounded:13 weight:UIFontWeightMedium], [UIColor colorWithWhite:1 alpha:0.78]);
    understood.numberOfLines = 0;
    understood.textAlignment = NSTextAlignmentCenter;
    understood.preferredMaxLayoutWidth = textWidth - 32;
    UIView *pill = [UIView new];
    pill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    pill.layer.cornerRadius = 16;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 1;
    pill.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.1].CGColor;
    understood.translatesAutoresizingMaskIntoConstraints = NO;
    [pill addSubview:understood];
    [NSLayoutConstraint activateConstraints:@[
        [understood.topAnchor constraintEqualToAnchor:pill.topAnchor constant:9],
        [understood.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-9],
        [understood.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:16],
        [understood.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-16],
    ]];

    // Buttons.
    BOOL narrow = textWidth < 340; // four buttons: short words on small phones
    self.saveButton = [[MXGradientButton alloc] initWithTitle:self.saved ? (narrow ? @"Saved" : @"Saved to Library") : (narrow ? @"Save" : @"Save to Library")
                                                       symbol:self.saved ? @"checkmark" : @"plus" height:50];
    self.saveButton.userInteractionEnabled = !self.saved;
    [self.saveButton addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *again = [[MXGlassButton alloc] initWithTitle:@"New" symbol:@"arrow.counterclockwise" height:50];
    again.accessibilityLabel = @"Start a new playlist";
    [again addTarget:self action:@selector(startOverAsking) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *share = [[MXGlassButton alloc] initWithTitle:nil symbol:@"square.and.arrow.up" height:50];
    share.accessibilityLabel = @"Share cover";
    [share addTarget:self action:@selector(shareCover) forControlEvents:UIControlEventTouchUpInside];
    MXGlassButton *play = [[MXGlassButton alloc] initWithTitle:nil symbol:@"play.fill" height:50];
    play.accessibilityLabel = self.saved ? @"Play" : @"Play without saving";
    [play addTarget:self action:@selector(playAll) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.saveButton, play, again, share]];
    buttons.spacing = 10;

    // Counts.
    NSUInteger fresh = 0;
    for (YTMUPlaylistItem *it in self.items) if (it.discovery) fresh++;
    NSString *counts = fresh
        ? [NSString stringWithFormat:@"%lu SONGS  ·  %lu YOURS  ·  %lu NEW", (unsigned long)self.items.count, (unsigned long)(self.items.count - fresh), (unsigned long)fresh]
        : [NSString stringWithFormat:@"%lu SONGS  ·  ALL FROM YOUR LIBRARY", (unsigned long)self.items.count];
    UILabel *countLabel = SectionHeader(counts);
    countLabel.textAlignment = NSTextAlignmentCenter;

    // When fewer songs fit than were asked for: how many, and what to do about it.
    UILabel *note = nil;
    if (self.engine.shortfallNote.length) {
        note = Label(self.engine.shortfallNote, [MXDream rounded:14 weight:UIFontWeightMedium], MXDream.peach);
        note.numberOfLines = 0;
        note.textAlignment = NSTextAlignmentCenter;
        note.preferredMaxLayoutWidth = textWidth;
    }

    // How the songs tried from here went. Trying a song out doesn't teach the taste.
    UILabel *tried = nil;
    NSMutableArray *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in self.items) if (it.track.videoId) [ids addObject:it.track.videoId];
    NSString *score = [YTMUListenLog scorecardFor:[[YTMUListenLog shared] tryingOutFor:ids] of:self.items.count];
    if (score) {
        tried = Label(score, [MXDream rounded:13 weight:UIFontWeightMedium], MXDream.sky);
        tried.numberOfLines = 0;
        tried.textAlignment = NSTextAlignmentCenter;
        tried.preferredMaxLayoutWidth = textWidth;
    }

    UIView *coverBox = [self centered:coverWrap], *pillBox = [self centered:pill], *buttonsBox = [self centered:buttons];
    NSMutableArray<UIView *> *rows = [@[coverBox, title, desc, pillBox] mutableCopy];
    if (note) [rows addObject:note];
    [rows addObject:buttonsBox];
    if (tried) [rows addObject:tried];
    [rows addObject:countLabel];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:28 afterView:coverBox];
    [stack setCustomSpacing:6 afterView:title];
    [stack setCustomSpacing:16 afterView:desc];
    [stack setCustomSpacing:note ? 14 : 22 afterView:pillBox];
    if (note) [stack setCustomSpacing:22 afterView:note];
    [stack setCustomSpacing:tried ? 14 : 26 afterView:buttonsBox];
    if (tried) [stack setCustomSpacing:22 afterView:tried];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [hero addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:hero.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:hero.bottomAnchor constant:-12],
        [stack.centerXAnchor constraintEqualToAnchor:hero.centerXAnchor],
        [stack.widthAnchor constraintEqualToConstant:textWidth],
        [pill.widthAnchor constraintLessThanOrEqualToConstant:textWidth],
    ]];
    self.tableView.tableHeaderView = hero;
    [self sizeHero];
}

- (void)sizeHero {
    UIView *hero = self.tableView.tableHeaderView;
    if (!hero) return;
    CGFloat w = self.tableView.bounds.size.width;
    if (w <= 0) return;
    CGSize size = [hero systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                      withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(hero.frame.size.height - size.height) > 0.5 || fabs(hero.frame.size.width - w) > 0.5) {
        hero.frame = CGRectMake(0, 0, w, size.height);
        self.tableView.tableHeaderView = hero;
    }
}

#pragma mark - States

- (void)setState:(MXStudioState)state animated:(BOOL)animated {
    self.state = state;
    [self endTalk];
    [self.view endEditing:YES];
    NSArray<UIView *> *views = @[self.composer, self.dreaming, self.tableView, self.refineBar];
    NSArray<NSNumber *> *shown = @[@(state == MXStudioStateCompose), @(state == MXStudioStateDreaming),
                                   @(state == MXStudioStateResult), @(state == MXStudioStateResult)];
    BOOL chrome = state != MXStudioStateDreaming;
    self.leftButton.symbol = state == MXStudioStateResult ? @"chevron.left" : @"xmark";
    self.leftButton.accessibilityLabel = state == MXStudioStateResult ? @"Back" : @"Close";

    if (state == MXStudioStateDreaming) [self.orb startAnimating];
    for (NSUInteger i = 0; i < views.count; i++) {
        if (shown[i].boolValue && views[i].hidden) {
            views[i].hidden = NO;
            views[i].alpha = 0;
            views[i].transform = animated ? CGAffineTransformMakeScale(1.03, 1.03) : CGAffineTransformIdentity;
        }
    }
    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < views.count; i++) {
            views[i].alpha = shown[i].boolValue ? 1 : 0;
            views[i].transform = shown[i].boolValue ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.97, 0.97);
        }
        self.leftButton.alpha = self.settingsButton.alpha = self.accountButton.alpha = self.topFade.alpha = chrome ? 1 : 0;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        if (self.state != state) return; // a newer change is under way
        for (NSUInteger i = 0; i < views.count; i++) {
            views[i].hidden = !shown[i].boolValue;
            views[i].transform = CGAffineTransformIdentity;
        }
        if (state != MXStudioStateDreaming) [self.orb stopAnimating];
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,
            state == MXStudioStateDreaming ? self.dreamStatus : state == MXStudioStateResult ? self.tableView.tableHeaderView : nil);
    };
    self.leftButton.userInteractionEnabled = self.settingsButton.userInteractionEnabled = self.accountButton.userInteractionEnabled = chrome;
    if (animated) [UIView animateWithDuration:0.5 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:done];
    else { apply(); done(YES); }
    [self updateTableInsets];
}

- (void)leftTapped {
    if (self.state == MXStudioStateResult) [self startOverAsking];
    else [self close];
}

- (void)close {
    if (sKept == self) sKept = nil;
    [self.placeholderTimer invalidate];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)openSettings {
    [MXDream tap];
    MXSettingsController *settings = [MXSettingsController new];
    settings.fromStudio = YES;
    __weak typeof(self) weakSelf = self;
    settings.onClose = ^{ [weakSelf setupChanged]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
    nav.modalPresentationStyle = UIModalPresentationFullScreen; // a page of its own, with a back arrow
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Prompt

- (void)promptChanged {
    BOOL empty = self.promptView.text.length == 0;
    self.placeholderLabel.hidden = !empty;
    // With nothing typed talking is what stands out; then making the playlist.
    UIColor *quiet = [UIColor colorWithWhite:1 alpha:0.13];
    self.micButton.backgroundColor = empty ? [UIColor whiteColor] : quiet;
    self.micIcon.tintColor = empty ? MXDream.night : MXDream.text;
    self.createButton.backgroundColor = empty ? quiet : [UIColor whiteColor];
    self.createLabel.textColor = empty ? [UIColor colorWithWhite:1 alpha:0.5] : MXDream.night;
    self.spareIcon.image = MXSymbol(!empty ? @"xmark" : [UIImage systemImageNamed:@"dice"] ? @"dice" : @"shuffle", 15, UIImageSymbolWeightSemibold);
    self.spareLabel.text = self.spareButton.accessibilityLabel = empty ? @"Surprise me" : @"Clear";
}

- (void)spareTapped {
    if (!self.promptView.text.length) { [self surprise]; return; }
    self.promptView.text = nil;
    [self promptChanged];
}

- (void)textViewDidChange:(UITextView *)textView {
    [self promptChanged];
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if ([text isEqualToString:@"\n"]) { [self generate]; return NO; }
    return YES;
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    [self setPromptGlowing:YES];
    [self scrollPromptIntoView];
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    [self setPromptGlowing:NO];
}

- (void)setPromptGlowing:(BOOL)on {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    a.fromValue = @(self.promptGlow.layer.presentationLayer.shadowOpacity);
    a.toValue = @(on ? 0.6f : 0.f);
    a.duration = 0.35;
    [self.promptGlow.layer addAnimation:a forKey:@"glow"];
    self.promptGlow.layer.shadowOpacity = on ? 0.6f : 0.f;
    self.promptCard.layer.borderColor = [UIColor colorWithWhite:1 alpha:on ? 0.3 : 0.13].CGColor;
}

- (void)scrollPromptIntoView {
    CGRect r = [self.composer convertRect:self.promptGlow.bounds fromView:self.promptGlow];
    [self.composer scrollRectToVisible:CGRectInset(r, 0, -24) animated:YES];
}

- (void)startPlaceholderTimer {
    [self.placeholderTimer invalidate];
    if ([MXDream reduceMotion]) return;
    __weak typeof(self) weakSelf = self;
    self.placeholderTimer = [NSTimer scheduledTimerWithTimeInterval:3.4 repeats:YES block:^(NSTimer *timer) {
        MXStudioViewController *s = weakSelf;
        if (!s) { [timer invalidate]; return; }
        if (s.placeholderLabel.hidden || s.state != MXStudioStateCompose) return;
        NSArray *examples = Examples();
        s.placeholderIndex = (s.placeholderIndex + 1) % examples.count;
        [UIView transitionWithView:s.placeholderLabel duration:0.6 options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{ s.placeholderLabel.text = examples[s.placeholderIndex]; } completion:nil];
    }];
}

- (void)setPrompt:(NSString *)text {
    self.promptView.text = text;
    [self promptChanged];
    // A little bounce so it's clear the words landed.
    if (![MXDream reduceMotion]) {
        CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        pop.values = @[@1, @1.025, @0.995, @1];
        pop.duration = 0.4;
        [self.promptGlow.layer addAnimation:pop forKey:@"pop"];
    }
}

- (void)vibeTapped:(MXGlassButton *)chip {
    [MXDream tap];
    [self setPrompt:chip.payload];
    if ([chip.payload hasSuffix:@" "]) [self.promptView becomeFirstResponder]; // "songs like …": type the song
}

- (void)surprise {
    NSArray *options = Surprises();
    NSString *pick = options[arc4random_uniform((uint32_t)options.count)];
    if ([pick isEqualToString:self.promptView.text]) pick = options[(([options indexOfObject:pick] + 1) % options.count)];
    [self setPrompt:pick];
}

- (void)recentTapped:(MXPressRow *)row {
    [MXDream tap];
    [self setPrompt:row.payload];
    [self.composer setContentOffset:CGPointMake(0, -self.composer.adjustedContentInset.top) animated:YES];
}

- (void)shakePrompt {
    CAKeyframeAnimation *shake = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    shake.values = @[@0, @-10, @10, @-6, @6, @-2, @0];
    shake.duration = 0.45;
    [self.promptGlow.layer addAnimation:shake forKey:@"shake"];
}

- (NSUInteger)selectedSources {
    switch (self.sourcePicker.selectedIndex) {
        case 0: return YTMULibrarySourceLiked;
        case 1: return YTMULibrarySourceHistory;
        case 3: return YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
        default: return YTMULibrarySourceBoth;
    }
}

- (void)sourceChanged {
    MXSetPrefInteger(MXStudioSourceKey, self.sourcePicker.selectedIndex);
    [UIView transitionWithView:self.sourceCaption duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self updateSourceCaption]; } completion:nil];
}

- (void)updateSourceCaption {
    NSArray *captions = @[@"Only songs you've liked.",
                          @"Only songs you've played.",
                          @"Songs you've liked or played.",
                          @"Your music plus new finds from all of YouTube Music."];
    NSInteger i = self.sourcePicker.selectedIndex;
    self.sourceCaption.text = captions[MAX(0, MIN(i, (NSInteger)captions.count - 1))];
}

#pragma mark - Talking

// Listens, shows the words as they come, and leaves them in the box: nothing is made or changed
// until they say so.
- (void)talkForChange:(BOOL)change {
    if (self.talk || self.busy) return;
    [self.view endEditing:YES];
    MXTalk *talk = [MXTalk new];
    self.talk = talk;
    NSString *typed = change ? self.refineField.text : self.promptView.text;
    __weak typeof(self) weakSelf = self;
    __block __weak MXTalkCard *card = nil;
    // Not before the microphone is really open: iOS may still be asking whether it may.
    MXTalkCard *(^shown)(void) = ^MXTalkCard *{
        MXStudioViewController *s = weakSelf;
        if (!card && s.talk && !s.talkView) card = [s showTalk:typed change:change];
        return card;
    };
    talk.onLevel = ^(CGFloat level) { [shown() showLevel:level]; };
    talk.onWords = ^(NSString *text) { [shown() showWords:text]; };
    __weak MXTalk *weakTalk = talk;
    talk.onEnd = ^(NSString *text, NSString *problem, BOOL inSettings) {
        // After it has put the sound back and is done with itself.
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || !weakTalk || s.talk != weakTalk) return;
            [s endTalk];
            if (problem) { [s sayTalkProblem:problem inSettings:inSettings]; return; }
            if (!text.length) { [MXToast show:@"I didn't hear anything" in:s.view]; return; }
            [MXDream success];
            NSString *whole = [YTMUSpoken adding:text to:typed];
            if (change) s.refineField.text = whole; else [s setPrompt:whole];
        });
    };
    [talk startWithArtists:[self artistsToListenFor]];
}

// Whose names to expect: who they play most, then who they have most songs of.
- (NSArray<NSString *> *)artistsToListenFor {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (NSArray *a in [[YTMUListenLog shared] topArtists:50]) if ([a.firstObject isKindOfClass:[NSString class]]) [names addObject:a.firstObject];
    NSCountedSet<NSString *> *counts = [NSCountedSet set];
    for (YTMUTrack *t in [YTMULibrary shared].tracks) if (t.artist.length) [counts addObject:t.artist];
    [names addObjectsFromArray:[counts.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger x = [counts countForObject:a], y = [counts countForObject:b];
        return x == y ? [a compare:b] : x > y ? NSOrderedAscending : NSOrderedDescending;
    }]];
    return names.array;
}

- (MXTalkCard *)showTalk:(NSString *)typed change:(BOOL)change {
    MXTalkCard *card = [[MXTalkCard alloc] initWithTyped:typed solid:change];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakSelf = self;
    __weak MXTalkCard *weakCard = card;
    card.onForget = ^{ [weakSelf endTalk]; };
    card.onDone = ^{ [weakCard showEnding]; [weakSelf.talk stop]; };
    BOOL still = [MXDream reduceMotion];
    if (!change) {
        // In the place of the prompt; the rest of the page steps back.
        self.talkView = card;
        [self.promptGlow addSubview:card];
        UILabel *hint = MXLabel(@"Changed your mind? Just say so: “no wait, make it 30”.", 14, UIFontWeightRegular, MXDream.secondaryText);
        hint.translatesAutoresizingMaskIntoConstraints = NO;
        self.talkHint = hint;
        [self.composer addSubview:hint];
        [NSLayoutConstraint activateConstraints:@[
            [card.topAnchor constraintEqualToAnchor:self.promptGlow.topAnchor],
            [card.bottomAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor],
            [card.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor],
            [card.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor],
            [hint.topAnchor constraintEqualToAnchor:self.promptGlow.bottomAnchor constant:14],
            [hint.leadingAnchor constraintEqualToAnchor:self.promptGlow.leadingAnchor constant:6],
            [hint.trailingAnchor constraintEqualToAnchor:self.promptGlow.trailingAnchor constant:-6],
        ]];
        self.composer.scrollEnabled = NO;
        [self scrollPromptIntoView];
        card.alpha = hint.alpha = 0;
        [UIView animateWithDuration:0.25 animations:^{
            card.alpha = hint.alpha = 1;
            [self composerSteppedBack:YES];
        }];
        return card;
    }
    UIView *shade = [UIView new];
    shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
    shade.accessibilityViewIsModal = YES;
    self.talkView = shade;
    [self fill:shade];
    [shade addSubview:card];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-20];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [card.widthAnchor constraintLessThanOrEqualToConstant:640],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [card.heightAnchor constraintEqualToConstant:164],
    ]];
    [self.view layoutIfNeeded];
    shade.alpha = 0;
    if (!still) card.transform = CGAffineTransformMakeTranslation(0, 40);
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        shade.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
    return card;
}

- (void)composerSteppedBack:(BOOL)back {
    self.promptCard.alpha = back ? 0 : 1;
    BOOL above = YES;
    for (UIView *v in self.composerStack.arrangedSubviews) {
        if (v == self.promptGlow) { above = NO; continue; }
        v.alpha = !back ? 1 : above && v != self.bubbleStack ? 0.3 : 0;
    }
}

// Over: done, forgotten, or the page goes elsewhere. What was said is taken in onEnd.
- (void)endTalk {
    [self.talk cancel];
    self.talk = nil;
    UIView *view = self.talkView, *hint = self.talkHint;
    if (!view) return;
    self.talkView = nil;
    self.talkHint = nil;
    view.userInteractionEnabled = NO;
    self.composer.scrollEnabled = YES;
    [UIView animateWithDuration:0.2 animations:^{
        view.alpha = hint.alpha = 0;
        [self composerSteppedBack:NO];
    } completion:^(BOOL done) { [view removeFromSuperview]; [hint removeFromSuperview]; }];
}

- (void)sayTalkProblem:(NSString *)problem inSettings:(BOOL)inSettings {
    [MXDream warning];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Can't listen" message:problem preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:inSettings ? @"Not now" : @"OK" style:UIAlertActionStyleCancel handler:nil]];
    if (inSettings) [a addAction:[UIAlertAction actionWithTitle:@"Open Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Create

- (void)generate {
    if (self.busy) return;
    NSString *prompt = Trimmed(self.promptView.text);
    if (!prompt.length) {
        [MXDream warning];
        [self shakePrompt];
        [self.promptView becomeFirstResponder];
        return;
    }
    [self createFor:prompt start:nil];
}

// The playlist of a tile or a line of another page.
- (void)make:(YTMUStart *)start {
    __weak typeof(self) weakSelf = self;
    [self startOverAsking:^{ [weakSelf createFor:nil start:start]; }];
}

// From what they typed, or from a start made elsewhere.
- (void)createFor:(NSString *)prompt start:(YTMUStart *)start {
    if (self.busy) return;
    NSUInteger sources = [self selectedSources];
    NSUInteger token = ++self.generation;
    self.busy = YES;
    BOOL firstTime = ![[YTMULibrary shared] hasSavedCopy];
    self.findingAccount = YES;
    self.dreamHint.hidden = !firstTime;
    NSString *first = start ? [NSString stringWithFormat:@"Making “%@”…", start.title] : @"Reading your request…";
    self.dreamStatus.text = firstTime ? @"Reading your liked songs and history…" : first;
    [self.progressBar reset];
    [self.progressBar setProgress:0.02];
    self.loadingLibrary = YES;
    [self setState:MXStudioStateDreaming animated:YES];

    __weak typeof(self) weakSelf = self;
    // What's happening now (nil keeps the text) and how far along it all is, 0...1.
    void (^report)(NSString *, double) = ^(NSString *text, double fraction) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            if (text.length) [s setDreamStatusText:text];
            [s.progressBar setProgress:fraction];
        });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // The request is read while the library loads.
        __block YTMUVibeQuery *query = nil;
        __block NSString *readBy = nil, *whyNot = nil; // the AI that read it, or why none did
        dispatch_group_t reading = dispatch_group_create();
        dispatch_group_async(reading, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL ai = NO;
            if (start) {
                YTMUVibeQuery *q = [start query];
                // What to pick is known already; an AI knows more artists like them.
                if (start.words && [YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking]) {
                    YTMUVibeQuery *read = [YTMUVibeInterpreter interpret:start.words sources:q.sources usedAI:&ai];
                    if (ai && read.similarArtists.count) q.similarArtists = read.similarArtists;
                }
                query = q;
                return;
            }
            YTMUVibeQuery *q = [YTMUVibeInterpreter interpret:prompt sources:sources usedAI:&ai];
            query = q;
            // Named now: another model can take over later if a free limit runs out.
            readBy = ai ? [YTMUAIClient modelName] : nil;
            if (!ai && [YTMUAIClient keyProblemFor:[YTMUAIClient provider]])
                whyNot = [NSString stringWithFormat:@"Your %@ key isn't working, so your phone read this request. Tap your picture at the top right to see why.", [YTMUAIClient providerName]];
            else if (!ai) whyNot = [YTMUAIClient whyNotWorking];
        });

        // Who's signed in may still be being checked, just after a switch: whose music it is comes first.
        [[YTMUAccount shared] passWithin:5];
        __block YTMULibrary *library = nil;
        dispatch_sync(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            library = [YTMULibrary shared];
            s.findingAccount = NO;
            s.place = [YTMUAccount shared].place;
            s.dreamHint.hidden = [library hasSavedCopy];
        });
        if (!library) return; // cancelled
        NSError *error = nil;
        __block NSUInteger pages = 0;
        NSArray *tracks = [library load:&error progress:^(NSString *text) {
            pages++;
            report(text, MIN(0.1, 0.02 + pages * 0.004));
        }];
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) weakSelf.loadingLibrary = NO; });
        if (!tracks || (!tracks.count && !(query.sources & YTMULibrarySourceEverywhere))) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf.generation == token) [weakSelf failWith:error]; });
            return;
        }
        if (weakSelf.generation != token) return; // cancelled, or another account's now
        [YTMUVibeInterpreter learnArtistsFrom:tracks];
        if (dispatch_group_wait(reading, DISPATCH_TIME_NOW) != 0) {
            NSString *who = [YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking]
                ? [NSString stringWithFormat:@"%@ is reading your request…", [YTMUAIClient modelName]] : @"Reading your request…";
            report(start ? first : who, 0.1);
            dispatch_group_wait(reading, DISPATCH_TIME_FOREVER);
        }
        if (!start) [YTMUVibeInterpreter applyKnownArtistsTo:query]; // artists only known once the library is in
        if (weakSelf.generation != token) return;

        YTMUPlaylistEngine *engine = [[YTMUPlaylistEngine alloc] initWithLibrary:tracks];
        engine.playlistLabels = [library playlistLabels]; // their own playlists, by name
        weakSelf.buildingEngine = engine;
        if (weakSelf.generation != token) return; // cancelled just now
        engine.title = start.title;
        void (^step)(NSString *, double) = ^(NSString *text, double fraction) { report(text, 0.12 + 0.8 * MAX(0, MIN(1, fraction))); };
        NSArray *items = start.songs ? [engine listOf:start.songs for:query progress:step] : [engine buildFor:query progress:step];
        NSDictionary *name = nil;
        UIImage *cover = nil;
        if (items.count && weakSelf.generation == token) {
            report(@"Giving it a name…", 0.94);
            name = [engine nameFor:items];
            cover = [YTMUPlaylistEngine coverWithTitle:name[@"title"] query:engine.query];
        }
        NSString *model = readBy;

        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            s.busy = NO;
            if (s.buildingEngine == engine) s.buildingEngine = nil;
            if (!items.count) {
                [s setState:MXStudioStateCompose animated:YES];
                [MXDream warning];
                [MXToast show:engine.shortfallNote.length ? engine.shortfallNote : @"Nothing fit that. Try something broader." in:s.view];
                return;
            }
            [s.progressBar setProgress:1];
            s.engine = engine;
            s.items = items;
            [s updateUndo];
            s.playlistTitle = name[@"title"];
            s.playlistDescription = name[@"description"];
            s.cover = cover;
            s.understoodBy = model;
            s.fromPlays = start != nil;
            s.saved = NO;
            [s.background setMoodEnergy:engine.query.energy valence:engine.query.valence animated:YES];
            [s rebuildHero];
            [s.tableView reloadData];
            [s.tableView setContentOffset:CGPointMake(0, -s.tableView.adjustedContentInset.top) animated:NO];
            [s setState:MXStudioStateResult animated:YES];
            [MXDream success];
            if (whyNot) [MXToast show:whyNot in:s.view];
            [[YTMULibrary shared] analyzeInBackground]; // the rest of the library, for next time
        });
    });
}

- (void)cancelDreaming {
    self.generation++;
    [self.buildingEngine cancel];
    self.buildingEngine = nil;
    self.busy = NO;
    self.loadingLibrary = NO;
    self.findingAccount = NO;
    self.place = [YTMUAccount shared].place;
    [self reloadRecents]; // perhaps another account's by now
    [self setState:MXStudioStateCompose animated:YES];
}

- (void)failWith:(NSError *)error {
    self.busy = NO;
    self.loadingLibrary = NO;
    [self reloadRecents];
    [self setState:MXStudioStateCompose animated:YES];
    [self showError:error];
}

- (void)showError:(NSError *)error {
    [MXDream warning];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Couldn't do that"
        message:error.localizedDescription ?: @"Something went wrong. Try again in a moment." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)startOverAsking { [self startOverAsking:nil]; }

- (void)startOverAsking:(void (^)(void))then {
    if (self.saved || !self.items.count) {
        if (!then || self.state != MXStudioStateCompose || self.busy) [self startOver];
        if (then) then();
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Start a new one?"
        message:@"This playlist isn't saved yet." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Keep it" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Start new" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self startOver];
        if (then) then();
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)startOver {
    self.generation++;
    [self.buildingEngine cancel];
    self.buildingEngine = nil;
    [self.engine cancel]; // a change still being made
    self.busy = NO;
    self.engine = nil;
    self.items = nil;
    self.saved = NO;
    self.refineProgress.hidden = YES;
    [self updateUndo];
    [self.background setMoodEnergy:-1 valence:-1 animated:YES];
    [self reloadRecents];
    [self setupChanged];
    [self setState:MXStudioStateCompose animated:YES];
}

#pragma mark - Refine

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendRefine];
    return NO;
}

- (void)sendRefine {
    NSString *text = Trimmed(self.refineField.text);
    if (!text.length) { [self.refineField becomeFirstResponder]; return; }
    [self refineWith:text];
}

- (void)refineChipTapped:(MXGlassButton *)chip {
    [self refineWith:chip.payload];
}

- (void)refineWith:(NSString *)text {
    if (self.busy || !self.engine || !text.length) return;
    [MXDream tap];
    [self.view endEditing:YES];
    self.busy = YES;
    self.sendButton.loading = YES;
    NSString *typed = self.refineField.text;
    self.refineField.text = nil;
    [self setRefinePlaceholder:@"Reading your change…"];
    self.refineProgress.hidden = NO;
    [self.refineProgress reset];
    [self.refineProgress setProgress:0.03];

    NSArray *current = self.items;
    NSMutableArray *titles = [NSMutableArray array];
    NSString *playing = [MXPlayer playingId];
    NSInteger here = -1; // "this one"
    for (YTMUPlaylistItem *it in current) {
        if (playing.length && [it.track.videoId isEqualToString:playing]) here = (NSInteger)titles.count;
        [titles addObject:[it label]];
    }
    YTMUPlaylistEngine *engine = self.engine;
    NSUInteger token = self.generation;
    __weak typeof(self) weakSelf = self;
    void (^report)(NSString *, double) = ^(NSString *t, double fraction) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.generation != token) return;
            if (t.length) [s setRefinePlaceholder:t];
            [s.refineProgress setProgress:fraction];
        });
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if ([YTMUAIClient isConfigured] && ![YTMUAIClient whyNotWorking])
            report([NSString stringWithFormat:@"%@ is reading your change…", [YTMUAIClient modelName]], 0.05);
        BOOL usedAI = NO;
        YTMURefinement *r = [YTMUVibeInterpreter refine:engine.query with:text currentTitles:titles facts:[engine factsOf:current] here:here last:[engine lastIn:current] usedAI:&usedAI];
        NSString *model = usedAI ? [YTMUAIClient modelName] : nil; // named now: another can take over later
        BOOL understood = r.understood && r.query;
        NSString *summary = nil;
        NSArray *updated = understood ? [engine apply:r to:current summary:&summary progress:^(NSString *t, double fraction) {
            report(t, 0.1 + 0.88 * MAX(0, MIN(1, fraction)));
        }] : current;
        BOOL changed = understood && updated.count && engine.changed;
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s) return;
            s.sendButton.loading = NO;
            s.refineProgress.hidden = YES;
            [s setRefinePlaceholder:@"Tell me what to change…"];
            if (s.generation != token) return; // started over meanwhile
            s.busy = NO;
            if (!changed) {
                // Nothing changed: give the words back so they can be fixed.
                s.refineField.text = typed;
                [MXDream warning];
                NSString *why = !understood
                    ? (r.explanation.length ? r.explanation : @"I didn't get that. Try “calmer”, “swap the slow ones” or “put this one first”.")
                    : (summary.length ? Capitalized(summary) : @"Couldn't find songs for that change.");
                [MXToast show:why in:s.view];
                return;
            }
            s.items = updated;
            s.saved = NO;
            if (model) { s.understoodBy = model; s.fromPlays = NO; }
            [s.background setMoodEnergy:engine.query.energy valence:engine.query.valence animated:YES];
            [s rebuildHero];
            [s updateUndo];
            [UIView transitionWithView:s.tableView duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ [s.tableView reloadData]; } completion:nil];
            [MXToast show:Capitalized(summary.length ? summary : @"Updated") in:s.view];
            [MXDream success];
        });
    });
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MXTrackCell *cell = [tableView dequeueReusableCellWithIdentifier:@"track" forIndexPath:indexPath];
    [cell configureWith:self.items[indexPath.row] index:indexPath.row];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.row >= (NSInteger)self.items.count) return;
    NSString *videoId = self.items[indexPath.row].track.videoId;
    if (!videoId.length) return;
    [MXDream tap];
    [self playFrom:indexPath.row];
}

#pragma mark - Play

// Plays the whole list.
- (void)playAll {
    if (self.busy || !self.items.count) return;
    [MXDream tap];
    [self playFrom:0];
}

// Plays in YouTube Music's own player, from the song at row on, with the rest queued after it.
// Nothing is saved: a saved playlist is played as it is, an unsaved one through a temporary
// YouTube list. This screen closes so the player can take over, and is kept, so ✨ brings
// the playlist back.
- (void)playFrom:(NSUInteger)row {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSUInteger start = NSNotFound;
    for (NSUInteger i = 0; i < self.items.count; i++) {
        NSString *videoId = self.items[i].track.videoId;
        if (!videoId.length) continue;
        if (i >= row && start == NSNotFound) start = ids.count;
        [ids addObject:videoId];
    }
    if (start == NSNotFound) return;
    [[YTMUListenLog shared] markTryingOut:YTMUPlayOrder(ids, start, 50)];
    NSString *saved = self.saved && self.savedPlaylistId.length ? self.savedPlaylistId : nil;
    sKept = self;
    [MXPlayer closeMusicxScreens:^{
        [MXPlayer playIds:ids from:start savedPlaylist:saved done:nil];
    }];
}

- (void)playRecorded {
    if (self.state == MXStudioStateResult && self.items.count && !self.busy) [self rebuildHero];
}

// Undo and Redo, before the other changes to tap, while there's something to undo or redo.
- (void)updateUndo {
    UIStackView *row = (UIStackView *)self.refineChips.subviews.firstObject;
    if (![row isKindOfClass:[UIStackView class]]) return;
    for (MXGlassButton *chip in [row.arrangedSubviews copy])
        if ([chip.payload isEqualToString:@"undo"] || [chip.payload isEqualToString:@"redo"]) [chip removeFromSuperview];
    NSUInteger at = 0;
    for (NSArray *c in @[@[@"Undo", @"undo", @"arrow.uturn.backward", @(self.engine.canUndo)], @[@"Redo", @"redo", @"arrow.uturn.forward", @(self.engine.canRedo)]]) {
        if (![c[3] boolValue]) continue;
        MXGlassButton *chip = [[MXGlassButton alloc] initWithTitle:c[0] symbol:c[2] height:38];
        chip.payload = c[1];
        [chip addTarget:self action:@selector(refineChipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [row insertArrangedSubview:chip atIndex:at++];
    }
}

- (void)listChanged {
    self.saved = NO;
    [self rebuildHero];
    [self updateUndo];
    [UIView transitionWithView:self.tableView duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self.tableView reloadData]; } completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.busy) return nil;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        if (indexPath.row >= (NSInteger)self.items.count) { done(NO); return; }
        NSMutableArray *m = [self.items mutableCopy];
        [self.engine remember:self.items];
        [self.engine dropItem:m[indexPath.row]]; // never comes back in this playlist
        [m removeObjectAtIndex:indexPath.row];
        self.items = m;
        [MXDream tap];
        [self listChanged];
        done(YES);
    }];
    remove.backgroundColor = [UIColor colorWithRed:1 green:0.36 blue:0.55 alpha:1];
    remove.image = [UIImage systemImageNamed:@"trash"];

    UIContextualAction *swap = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Swap"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        if (indexPath.row >= (NSInteger)self.items.count) { done(NO); return; }
        NSArray *before = self.items;
        NSArray *after = [self.engine swapItemAt:indexPath.row in:self.items];
        if (!after.count || [after isEqualToArray:before]) {
            [MXToast show:@"No other song fits there." in:self.view];
            done(NO);
            return;
        }
        self.items = after;
        [MXDream tap];
        [self listChanged];
        done(YES);
    }];
    swap.backgroundColor = MXDream.lavender;
    swap.image = [UIImage systemImageNamed:@"arrow.triangle.2.circlepath"] ?: [UIImage systemImageNamed:@"arrow.2.squarepath"];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove, swap]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.busy) return nil;
    UIContextualAction *more = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"More like this"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        done(YES);
        [self refineWith:[NSString stringWithFormat:@"more like the %@ song", Ordinal(indexPath.row + 1)]];
    }];
    more.backgroundColor = [UIColor colorWithRed:0.31 green:0.62 blue:1 alpha:1];
    more.image = [UIImage systemImageNamed:@"sparkles"];
    BOOL held = indexPath.row < (NSInteger)self.items.count && self.items[indexPath.row].held;
    UIContextualAction *lock = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:held ? @"Unlock" : @"Lock"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        if (indexPath.row >= (NSInteger)self.items.count) { done(NO); return; }
        [self.engine remember:self.items];
        self.items[indexPath.row].held = !held;
        [MXDream tap];
        [self updateUndo];
        done(YES);
        [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
        if (!held) [MXToast show:@"Locked: changes leave it in" in:self.view];
    }];
    lock.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1];
    lock.image = [UIImage systemImageNamed:held ? @"lock.open.fill" : @"lock.fill"];
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[more, lock]];
    config.performsFirstActionWithFullSwipe = YES;
    return config;
}

#pragma mark - Name, cover, save

- (void)rename {
    if (self.busy) return;
    if (self.saved) { [MXToast show:@"Already saved. Rename it in your library." in:self.view]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Name your playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = self.playlistTitle;
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *t = Trimmed(weakAlert.textFields.firstObject.text);
        if (!t.length) return;
        self.playlistTitle = t;
        self.cover = [YTMUPlaylistEngine coverWithTitle:t query:self.engine.query];
        [self rebuildHero];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)shareCover {
    if (!self.cover) return;
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[self.cover] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.tableView.tableHeaderView ?: self.view;
    vc.popoverPresentationController.sourceRect = (self.tableView.tableHeaderView ?: self.view).bounds;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)save {
    if (self.busy || !self.items.count || self.saved) return;
    [MXDream tap];
    self.busy = YES;
    self.saveButton.loading = YES;
    NSArray<YTMUPlaylistItem *> *items = self.items;
    NSMutableArray *ids = [NSMutableArray array];
    for (YTMUPlaylistItem *it in items) [ids addObject:it.track.videoId];
    NSString *title = self.playlistTitle, *description = self.playlistDescription, *prompt = self.engine.query.prompt;
    NSUInteger token = self.generation;
    YTMUAccountPlace *place = [YTMUAccount shared].place; // whose playlist it is, also after a switch
    MXGradientButton *button = self.saveButton;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *playlistId = [YTMUInnerTube createPlaylistWithTitle:title description:description videoIds:ids error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            button.loading = NO;
            BOOL current = self.generation == token;
            if (current) self.busy = NO;
            if (!playlistId) { if (current) [self showError:error]; return; }
            // Kept for the Recent list only: what you listen to is what shapes later playlists.
            NSMutableArray *kept = [NSMutableArray array];
            for (YTMUPlaylistItem *it in items) [kept addObject:[it label]];
            [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] recordSessionWithPrompt:prompt playlistName:title songs:kept];
            [YTMUInnerTube noteMadePlaylist:playlistId in:place]; // never read back as one of theirs
            [self reloadRecents];
            if (!current || !self.view.window) return;
            self.saved = YES;
            self.savedPlaylistId = playlistId;
            [MXDream success];
            [self rebuildHero];
            [MXToast show:@"Saved to your library ✨" in:self.view];
        });
    });
}

#pragma mark - Keyboard

- (void)keyboardWillChange:(NSNotification *)n {
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:end fromView:nil];
    BOOL hiding = [n.name isEqualToString:UIKeyboardWillHideNotification];
    CGFloat overlap = hiding ? 0 : MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    self.keyboardLift = MAX(0, overlap - self.view.safeAreaInsets.bottom);

    self.refineBottom.constant = -8 - self.keyboardLift;
    UIEdgeInsets inset = self.composer.contentInset;
    inset.bottom = self.keyboardLift;
    self.composer.contentInset = inset;
    self.composer.verticalScrollIndicatorInsets = inset;
    [self updateTableInsets];

    double duration = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    NSUInteger curve = [n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
    [UIView animateWithDuration:duration delay:0 options:(curve << 16) | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ [self.view layoutIfNeeded]; } completion:nil];
    if (!hiding && self.promptView.isFirstResponder) [self scrollPromptIntoView];
}

@end
