#import <Foundation/Foundation.h>
#import "YTMUVibeQuery.h"

@class YTMUTrack;

// A change to a playlist: "more upbeat", "remove all Juice WRLD songs", "swap the 3rd song".
@interface YTMURefinement : NSObject
@property (nonatomic, strong) YTMUVibeQuery *query;              // updated query
@property (nonatomic, copy) NSArray<NSNumber *> *swapPositions;   // 0-based
@property (nonatomic, copy) NSArray<NSNumber *> *removePositions; // 0-based
@property (nonatomic, copy) NSString *explanation;                // what changed, for the user
@property (nonatomic) BOOL queryChanged;
@property (nonatomic) BOOL understood;                            // NO when nothing in the text could be applied
@end

// Turns words into a YTMUVibeQuery. Never chooses songs: the engine does that
// from real tracks, so nothing can be made up.
//
// Works fully on the device (rules plus Apple's sentence embeddings). With an
// AI key (Gemini or Claude) it also asks the AI, which reads loose phrasing
// better; what the user spelled out (a number of songs, years, a language,
// artists to leave out) always comes from the rules, so the AI can't override it.
@interface YTMUVibeInterpreter : NSObject

// Blocking. `sources` is the studio's picker (YTMULibrarySource bits); the
// wording can narrow it ("from my liked songs") or widen it ("new music").
+ (YTMUVibeQuery *)interpret:(NSString *)prompt sources:(NSUInteger)sources usedAI:(BOOL *)usedAI;

+ (YTMURefinement *)refine:(YTMUVibeQuery *)query
                      with:(NSString *)text
             currentTitles:(NSArray<NSString *> *)titles
                    usedAI:(BOOL *)usedAI;

// Device-only versions.
+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources;
+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles;

// The artists in the user's music, so "10 Juice WRLD songs" and "no Drake"
// are read as artists. Call once the library is loaded.
+ (void)learnArtistsFrom:(NSArray<YTMUTrack *> *)tracks;
// Reads the request's artists again with the library known (the request is
// usually read while the library is still loading). YES if the query changed.
+ (BOOL)applyKnownArtistsTo:(YTMUVibeQuery *)query;

// Lowercase, accents folded, punctuation as single spaces:
// "Juice WRLD" -> "juice wrld", "P!nk" -> "pink", "A$AP Rocky" -> "asap rocky".
+ (NSString *)normalizedName:(NSString *)name;
// Whether a normalized name occurs in normalized text as whole words, or for
// longer names with the spaces ignored ("juicewrld").
+ (BOOL)normalizedName:(NSString *)name occursIn:(NSString *)text;

// "sinhala" for "si": the name to search YouTube Music with. Nil if unknown.
+ (NSString *)languageName:(NSString *)code;

// Genre words and the metadata genres they match.
+ (NSArray<NSString *> *)genreSynonyms:(NSString *)genre;

// The part of the day a request names: 0 night, 1 morning, 2 afternoon, 3 evening
// (YTMUDayPart), -1 none. "morning coffee", "late night drive", "dinner", "3am".
+ (NSInteger)dayPartIn:(NSString *)prompt;

// Their playlists whose name the request uses: every word of the name that says something
// (not "my", "playlist", numbers or emoji) is in the request. "gym songs" -> "Gym 💪".
+ (NSArray<NSString *> *)playlistNames:(NSArray<NSString *> *)names matching:(NSString *)prompt;
@end
