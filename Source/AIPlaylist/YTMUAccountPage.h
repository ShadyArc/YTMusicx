#import <Foundation/Foundation.h>

// "Your Musicx", the page your profile picture opens: what goes in which tab. Plain values,
// so they're tested off the phone.

typedef NS_ENUM(NSInteger, YTMUAccountTab) {
    YTMUAccountTabListening,
    YTMUAccountTabAI,
    YTMUAccountTabLibrary,
    YTMUAccountTabSettings,
    YTMUAccountTabCount
};

typedef NS_ENUM(NSInteger, YTMUAccountSection) {
    YTMUAccountSectionStats,          // real listens, skips, previews… as cards
    YTMUAccountSectionArtists,        // the artists you play most
    YTMUAccountSectionListening,      // learn from how I listen, what it has learned
    YTMUAccountSectionClearListening,
    YTMUAccountSectionAI,             // which AI, the keys
    YTMUAccountSectionKeyHelp,        // where to get a free Gemini key
    YTMUAccountSectionLibrary,        // analysis progress and its switches
    YTMUAccountSectionPlayback,       // smooth song changes
    YTMUAccountSectionHome,           // the ✨ button in the top bar
    YTMUAccountSectionRecents,        // clear recent requests
    YTMUAccountSectionTest,           // share test log
    YTMUAccountSectionCount
};

NSString *YTMUAccountTabName(YTMUAccountTab tab);

// The sections a tab shows, in order. listeningOn: learning from listening is on;
// hasArtists: there are artists to list; hasGeminiKey: a Gemini key is saved.
NSArray<NSNumber *> *YTMUAccountSections(YTMUAccountTab tab, BOOL listeningOn, BOOL hasArtists, BOOL hasGeminiKey);

// The line under your picture, e.g. "412 real listens · 523 songs analyzed".
NSString *YTMUAccountSummary(NSUInteger realListens, BOOL listeningOn, NSUInteger analyzed, NSUInteger total);

// How far the library analysis is, 0 to 1: the details first, then (if it can) listening.
double YTMULibraryProgress(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen);

// The library card on the Library tab: "523 of 523 songs", and the line under its bar.
NSString *YTMULibraryHeadline(NSUInteger total, NSUInteger analyzed, BOOL analyzing);
NSString *YTMULibraryNote(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing);
