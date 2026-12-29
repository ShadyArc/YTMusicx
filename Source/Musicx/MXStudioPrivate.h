#import "MXStudioViewController.h"
#import "MXDeck.h"
#import "MXDeckView.h"
#import "MXDreamUI.h"
#import "MXListViews.h"
#import "MXMaking.h"
#import "MXPage.h"
#import "MXPickerPage.h"
#import "MXTalk.h"
#import "MXTalkOver.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUChips.h"
#import "../AIPlaylist/YTMUMadeLists.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"

// The studio in five files: MXStudioViewController (the request, making the playlist, playing it),
// MXStudioCards (Play now, and the cards made for them),
// MXStudioStart (what else to start from), MXStudioChips (what's understood while typing) and MXStudioList (the playlist and every change to it).

typedef NS_ENUM(NSInteger, MXStudioState) {
    MXStudioStateCompose,
    MXStudioStateMaking,
    MXStudioStateResult,
};

// Changes the list, off the main thread; gives the new one, or nil when nothing changed. said: what was
// done, or why nothing was.
typedef NSArray<YTMUPlaylistItem *> *(^MXListWork)(YTMUPlaylistEngine *engine, NSArray<YTMUPlaylistItem *> *items, NSString **said, YTMUProgress progress);

// A list and all that's shown about it, taken together while the engine does nothing else: the screen
// never reads the engine, which may be looking something up.
@interface MXShownList : NSObject
+ (instancetype)of:(NSArray<YTMUPlaylistItem *> *)items in:(YTMUPlaylistEngine *)engine;
@property (nonatomic, copy, readonly) NSArray<YTMUPlaylistItem *> *items;
@property (nonatomic, copy, readonly) NSArray<YTMUListSection *> *sections;
@property (nonatomic, copy, readonly) NSArray<YTMUListVersion *> *versions; // newest first
@property (nonatomic, copy, readonly) YTMUVibeQuery *query;
@property (nonatomic, copy, readonly) NSString *shortfall;
@property (nonatomic, readonly) NSTimeInterval seconds;
@property (nonatomic, readonly) NSUInteger mixes; // changes of song that can be beat to beat
@property (nonatomic, readonly) BOOL canUndo, canRedo;
@end

@class MXBubble;

@interface MXStudioViewController ()
// Always there
@property (nonatomic, strong) MXDreamBackgroundView *background;
@property (nonatomic, strong) UIView *topFade;
@property (nonatomic, strong) CAGradientLayer *topFadeLayer;
@property (nonatomic, strong) MXAccountButton *accountButton; // top right
@property (nonatomic, strong) MXGlassButton *leftButton, *undoButton, *redoButton;
@property (nonatomic, strong) UILabel *topTitle;             // "Musicx AI", on the start screen
// Compose
@property (nonatomic, strong) UIScrollView *composer;
@property (nonatomic, strong) UIView *promptGlow;
@property (nonatomic, strong) MXGlassView *promptCard;
@property (nonatomic, strong) UITextView *promptView;
@property (nonatomic, strong) NSLayoutConstraint *promptHigh, *promptLow;
@property (nonatomic, strong) UILabel *placeholderLabel, *recentHeader, *footerLabel;
@property (nonatomic, strong) UIStackView *recentStack;
@property (nonatomic, strong) UIStackView *composerStack, *headStack, *restStack; // over and under the prompt and its chips
@property (nonatomic, strong) UIStackView *bubbleStack; // setup steps still missing
@property (nonatomic, strong) UIView *pillFace;         // on the empty prompt: "Or say what you want…"
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *micByCreate, *micInPill;
@property (nonatomic, readonly) BOOL pill;            // nothing typed, nothing going on: only a line high
// Play now and the cards (MXStudioCards)
@property (nonatomic, strong) MXTap *playNow, *playDisc;
@property (nonatomic, strong) UILabel *playNote;
@property (nonatomic, strong) MXRow *mixRow;            // Pick and mix
@property (nonatomic, strong) MXDeckView *deckView;
@property (nonatomic, copy) NSString *deckShown, *deckSeen; // what's in it now; what they were last shown
@property (nonatomic, copy) NSString *deckBefore;       // “New ones” was tapped: what was there
@property (nonatomic, strong) YTMUCards *cards;       // of the account they're of
@property (nonatomic) NSUInteger playTurn;            // bumped by every ▶: the last one plays
@property (nonatomic, copy) void (^whenRead)(void);   // tapped before their songs were read
@property (nonatomic, copy) NSString *playsWhenMade;  // the list being made plays by itself; what's said then
@property (nonatomic, weak) MXCardsPage *cardsPage;
@property (nonatomic, weak) MXPickerPage *pickerPage;
@property (nonatomic, strong) MXBubble *libraryBubble, *keyBubble;
@property (nonatomic, strong) UIStackView *sourceTop;                  // the same switches under the chips, once there are words
@property (nonatomic, strong) UIView *sourceLow;
@property (nonatomic, strong) UIStackView *sourceHolder, *startHolder, *madeHolder, *ideaHolder; // MXStudioStart fills them
@property (nonatomic, strong) UILabel *sourceCaption, *sourceTopCaption;
@property (nonatomic, strong) MXTap *createButton, *micButton, *spareButton; // spare: "Surprise me", or "Clear"
@property (nonatomic, strong) UILabel *createLabel;
@property (nonatomic, strong) UIImageView *micIcon;
// What's understood so far (MXStudioChips)
@property (nonatomic) BOOL typing;                    // only the request and its chips are shown
@property (nonatomic) BOOL choosing;                  // a chip was opened: that stays without the keyboard
@property (nonatomic, strong) YTMUByHand *hand;       // what they changed on the chips; only on the main thread
@property (nonatomic, strong) YTMUVibeQuery *reading; // what the words say, without that
@property (nonatomic) NSUInteger readings;            // bumped with every letter
@property (nonatomic, copy) NSString *chipsShown;
@property (nonatomic, strong) UIStackView *chipStack, *chipHolder;
@property (nonatomic, strong) UILabel *chipHead, *chipIdeas;
@property (nonatomic, strong) UIControl *createPill;  // over the keyboard
@property (nonatomic, strong) NSLayoutConstraint *pillBottom;
// While they talk: into the prompt, or (talkOver) into the field under a playlist.
@property (nonatomic, strong) MXTalkOver *talkOver;
@property (nonatomic, strong) MXTalk *talk;
@property (nonatomic, strong) UIView *talkView;  // the card that shows it
@property (nonatomic, strong) UILabel *talkHint; // under the card on the prompt
@property (nonatomic, strong) NSTimer *placeholderTimer;
@property (nonatomic) NSUInteger placeholderIndex;
// Making
@property (nonatomic, strong) MXMakingView *making;
// Result (MXStudioList)
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *changeBar;             // at the bottom: changes to tap, and the field
@property (nonatomic, strong) UIStackView *quickRow;
@property (nonatomic, strong) MXChangeField *changeField;
@property (nonatomic, strong) MXTap *saveAct;
@property (nonatomic, strong) NSLayoutConstraint *changeBottom;
@property (nonatomic, strong) MXShownList *shown;
@property (nonatomic, copy) NSSet<NSString *> *fresh;        // songs the last change brought or moved, a little lighter
// State
@property (nonatomic) MXStudioState state;
@property (nonatomic) NSUInteger generation;   // bumped to drop work that's no longer wanted
@property (nonatomic) CGFloat keyboardLift;
@property (nonatomic) BOOL busy, loadingLibrary;
@property (nonatomic, copy) NSArray<YTMUTrack *> *madeAmong; // its songs were picked from only these; nil: from all
@property (nonatomic, copy) NSString *madeFrom; // "Made from what you play", "From “Road Trip”"; nil: from their words
@property (nonatomic, strong) YTMUPlaylistEngine *engine;
@property (nonatomic, strong) dispatch_queue_t engineQueue; // one thing after another
@property (atomic, strong) YTMUPlaylistEngine *buildingEngine; // the one making a playlist right now, to stop it on cancel
@property (nonatomic, copy) NSString *playlistTitle, *playlistDescription, *understoodBy;
@property (nonatomic, strong) YTMUMadeList *origin;          // the playlist in their library this is, as it is there; nil: not saved yet
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic) NSUInteger coverVariant;
@property (nonatomic, strong) YTMUAccountPlace *place; // the account all this is for
@property (nonatomic) BOOL findingAccount;             // a playlist is waiting to know who's signed in

- (NSArray<YTMUPlaylistItem *> *)items; // of the list that's shown
- (void)fill:(UIView *)v;
- (void)generate;
- (void)promptChanged;
- (void)scrollPromptIntoView;
- (void)usePrompt:(NSString *)text; // as if they had typed it
- (void)make:(YTMUStart *)start;    // asks first when there's a playlist that isn't saved
- (void)playAll;
- (void)playFrom:(NSUInteger)place;
- (void)playFrom:(NSUInteger)place saying:(NSString *)what; // under the player, with a way back here
- (void)talkForChange;
- (void)showError:(NSError *)error;
- (void)reloadRecents;
- (void)createFor:(NSString *)typed start:(YTMUStart *)start;
- (void)surprise;
@end

UILabel *MXStartHead(NSString *text); // over a section of the start screen

@interface MXStudioViewController (Cards)
- (UIView *)buildPlayNow;
- (UIView *)buildMixRow;
- (UIView *)buildDeck;
- (void)showDeck;
- (void)showPlayNow;           // for this part of the day
- (void)cardsOnScreen:(BOOL)on;
- (void)deckChanged:(NSNotification *)note;
- (void)forgetCards;           // another account, or nobody
- (void)playCard:(YTMUCard *)card; // nil: Play now
- (void)stopTurning;
- (void)keepAsCard; // the playlist shown
@end

@interface MXStudioViewController (Start)
- (UIView *)buildSources;      // Liked, History, New
- (UIView *)buildSourceTop;
- (UIView *)buildStarts;       // this song, a playlist, artists, parts
- (UIView *)buildMade;        // the playlists Musicx saved
- (UIView *)buildIdeas;
- (void)showMade;
- (void)refreshMade;           // from their library, when that wasn't read just now
- (void)showSources;
- (void)showStarts;
- (void)showIdeas;
- (void)playingChanged;
- (NSUInteger)selectedSources; // YTMULibrarySource bits, at least one
- (YTMUTrack *)playingSong;    // nil when nothing plays, or its name isn't known
@end

@interface MXStudioViewController (Chips) <UITextViewDelegate>
- (UIView *)buildChips;       // under the prompt
- (void)buildCreatePill;
- (void)readSoon;             // the words changed
- (void)readNow;
- (void)startTyping;
- (void)stopTyping;
- (void)fitPrompt;
- (void)layPrompt;
@end

@interface MXStudioViewController (List) <UITableViewDataSource, UITableViewDelegate>
- (void)buildResult;
- (void)show:(MXShownList *)list;
- (void)rebuildHero;
- (void)sizeHero;
- (void)updateTableInsets;
- (void)updateListButtons;
- (NSArray<NSString *> *)ids;
// Makes a change, then shows it. then: whether anything changed and what was said, on the main thread.
- (void)run:(MXListWork)work at:(NSString *)doing then:(void (^)(BOOL changed, NSString *said))then;
- (void)change:(MXListWork)work; // that, and says so with Undo
- (void)lookUp:(id (^)(YTMUPlaylistEngine *engine, NSArray<YTMUPlaylistItem *> *items))work then:(void (^)(id found))then; // changes nothing
- (void)refineWith:(NSString *)text;
- (void)undo;
- (void)redo;
- (void)closeListPages; // what's open about the list goes
@end

// Its name and cover, and their library: a new playlist, or the one there brought up to date.
@interface MXStudioViewController (Save)
- (BOOL)saved;           // it's in their library just as it is here
- (void)showSaveAct;     // Save, Saved or Update
- (void)save;
- (void)saveCopy;
- (void)makeAnother;     // like this one, with other songs
- (void)rename;
- (void)drawCover;
- (void)newCover;
- (void)shareCover;
- (void)keepLook;        // the cover and the locks: Musicx's own, so they need no Update
@end
