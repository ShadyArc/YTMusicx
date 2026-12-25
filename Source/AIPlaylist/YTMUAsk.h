#import "YTMUAccount.h"
#import "YTMUListenLog.h"
#import "YTMUShelf.h"

// The ask box of "Your Musicx": questions about their music and any setting, typed or spoken, several
// at once. The phone knows the common ways of asking; with an AI key, the AI puts anything else in
// those words, and the phone does it. So the AI can't do anything that isn't here.

// Where what was done can be seen: a page of "Your Musicx".
extern NSString *const YTMUAskTaste, *const YTMUAskListening, *const YTMUAskLibrary, *const YTMUAskAI, *const YTMUAskSettings;

// One thing it did: "Remixes: never, in any playlist".
@interface YTMUAskDone : NSObject
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, copy, readonly) NSString *page;
@property (nonatomic, readonly) BOOL undone, canUndo;
- (void)undo; // as it was before
@end

@interface YTMUAskAnswer : NSObject
@property (nonatomic, copy, readonly) NSArray<YTMUAskDone *> *done;
@property (nonatomic, copy, readonly) NSString *text;               // the answer to a question, and what it couldn't do
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *songs;  // that go with it
@property (nonatomic, copy, readonly) NSArray<NSString *> *notes;   // a line for each: "Echo Valley · 14 times"
@property (nonatomic, copy, readonly) NSString *title;              // for a playlist of them
@property (nonatomic, copy, readonly) NSArray<NSString *> *artists; // it's about these
@property (nonatomic, copy, readonly) NSString *make;               // a playlist they asked for: the request
@property (nonatomic, copy, readonly) NSString *open;               // something to open for them: YTMUAskBackup…
// What can't be undone waits for a yes: "Forget what you played today?", "Forget".
@property (nonatomic, copy, readonly) NSString *sure, *sureButton;
- (void)goAhead; // does it; `done` and `text` then say so
- (void)undoAll;
@end

// What only the app itself can do.
extern NSString *const YTMUAskSongChanges, *const YTMUAskTopButton, *const YTMUAskAnalysis, *const YTMUAskAutoAnalyze,
    *const YTMUAskOnTheBeat, *const YTMUAskCutSilence, *const YTMUAskCreateWhenDone; // on or off
extern NSString *const YTMUAskMixLength;     // @0 normal, @1 short, @2 long (YTMUMixLength)
extern NSString *const YTMUAskColour;        // "picture", "song" or a colour's name (YTMUPickedColours)
extern NSString *const YTMUAskTalkLanguage;  // "ta", or "" for the phone's
extern NSString *const YTMUAskBackup, *const YTMUAskBringBack, *const YTMUAskSpace; // to open
@protocol YTMUAskHands <NSObject>
- (BOOL)isOn:(NSString *)what;
- (void)set:(NSString *)what on:(BOOL)on;
- (id)choiceOf:(NSString *)what;
- (void)choose:(id)choice for:(NSString *)what;
- (NSArray<NSString *> *)talkLanguages; // iOS can listen in
- (NSString *)spaceNote;    // "Musicx uses 52 MB"
- (void)fix:(NSString *)what of:(YTMUTrack *)song to:(id)value; // a detail of a song (YTMUSongFixes.h)
- (YTMUTrack *)playing;     // "this song"; nil when nothing is
- (NSString *)analysisNote; // how far their library is
@end

@interface YTMUAsk : NSObject
// shelf: their library to look through, nil until it's there.
- (instancetype)initWithPlace:(YTMUAccountPlace *)place log:(YTMUListenLog *)log shelf:(YTMUShelf *)shelf hands:(id<YTMUAskHands>)hands;
@property (atomic, strong) YTMUShelf *shelf; // again, once it's worked out anew
@property (nonatomic) NSTimeInterval now; // the clock's, unless set
// Reads it and does it; "undo" undoes the last one. May ask the AI, which takes seconds: not on the main thread.
- (YTMUAskAnswer *)ask:(NSString *)text;
// Things to tap: about what they have and play, what it can do.
- (NSArray<NSString *> *)ideas;
@end
