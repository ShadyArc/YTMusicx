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
    YTMUAccountSectionHours,          // how long you listened, day by day
    YTMUAccountSectionArtists,        // the artists you play most
    YTMUAccountSectionRepeat,         // the songs you play most lately
    YTMUAccountSectionStarts,         // playlists to make of it with one tap
    YTMUAccountSectionLearns,         // your taste, listen privately, what counts, forget something
    YTMUAccountSectionAI,             // the AI in use, what it remembers, which one, the keys
    YTMUAccountSectionLibrary,        // analysis progress and its switches
    YTMUAccountSectionPlaying,        // how songs change
    YTMUAccountSectionNewPlaylists,   // how they start out
    YTMUAccountSectionTalking,        // the language, create right away
    YTMUAccountSectionLook,           // the colour, the ✨ button in the top bar
    YTMUAccountSectionData,           // back up, space used, clear recent requests
    YTMUAccountSectionHelp,           // the first steps again, share the test log
    YTMUAccountSectionCount
};

typedef NS_OPTIONS(NSUInteger, YTMUAccountHas) {
    YTMUAccountHasPlays = 1, YTMUAccountHasArtists = 2, YTMUAccountHasRepeat = 4, YTMUAccountHasStarts = 8,
};

NSString *YTMUAccountTabName(YTMUAccountTab tab);

// The sections a tab shows, in order: only those with something in them.
NSArray<NSNumber *> *YTMUAccountSections(YTMUAccountTab tab, YTMUAccountHas has);

// The line under your name, e.g. "412 real listens · 523 songs known".
NSString *YTMUAccountSummary(NSUInteger realListens, NSUInteger analyzed, NSUInteger total);

// The lines of the Listening tab and its pages.
NSString *YTMUCounted(NSUInteger n, NSString *one, NSString *many);        // "1,240 songs"
NSString *YTMUPrivateNote(NSTimeInterval until, NSTimeInterval now);       // "On until tomorrow morning"
// Under the AI in use: "Working · 7 requests today". problem: why it can't answer; standIn: who does instead.
NSString *YTMUAINote(NSString *provider, BOOL hasKey, NSString *problem, NSString *standIn, NSUInteger today);
NSString *YTMUCountsNote(NSUInteger realListens, NSUInteger leftOut);      // "3,140 real listens, 820 left out"
NSString *YTMUPlayedNote(NSUInteger times);                                // "played 11 times"
NSString *YTMULearnNote(NSUInteger accounts);                              // accounts: how many were seen on this phone
NSString *YTMUArtistNote(NSUInteger listens, NSString *since, NSUInteger songs); // since: "Since July"
NSString *YTMULeaningNote(NSInteger leaning);                              // a YTMULeaning, for an artist

// An artist's picture from Deezer's answer to a search for their name: of exactly that name, the best
// known one; nil when they have none.
NSString *YTMUArtistPicture(id reply, NSString *name);

// How far the library analysis is, 0 to 1: the details first, then (if it can) listening.
double YTMULibraryProgress(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen);

// The library card on the Library tab: "431 of 523 songs heard", and the line under it: "Listening, most
// played first". Details are looked up before listening starts, so one count is shown at a time.
// left: seconds to go, below 0 when not known.
NSString *YTMULibraryHeadline(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing);
NSString *YTMULibraryNote(NSUInteger total, NSUInteger analyzed, NSUInteger heard, BOOL canListen, BOOL analyzing, BOOL paused, NSTimeInterval left);

// More than one account on this phone: whose it is is said. accounts: how many were seen.
NSString *YTMUForgetAllTitle(NSUInteger accounts);
NSString *YTMUClearRecentsTitle(NSUInteger accounts);

// What the studio says when the account changes under it; nil for nothing.
NSString *YTMUSwitchedText(BOOL signedOut, BOOL wasSignedOut);

// Whether the picture YouTube Music shows can be taken for the account's own. settled: it's known
// who's signed in; sinceSwitch: seconds since another account signed in, below 0 for not in this
// run; hasLink: the picture's own link is known, which is surer.
BOOL YTMUPictureOnScreenIsTheirs(BOOL settled, NSTimeInterval sinceSwitch, BOOL hasLink);
