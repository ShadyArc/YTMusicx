#import <Foundation/Foundation.h>
#import "YTMUVibeQuery.h"

@class YTMUTrack, YTMUListEdit;

// A change to a playlist: "more upbeat", "remove all Juice WRLD songs", "swap the 3rd song".
@interface YTMURefinement : NSObject
@property (nonatomic, strong) YTMUVibeQuery *query;              // updated query
@property (nonatomic, copy) NSArray<YTMUListEdit *> *edits;       // changes to particular songs, made first
@property (nonatomic, copy) NSString *notRead;                    // words of the message nothing could be made of
@property (nonatomic, copy) NSString *explanation;                // what changed, for the user
@property (nonatomic) BOOL queryChanged;                          // the whole playlist changes; without it the query only has what later songs shouldn't be
@property (nonatomic) BOOL guessed;                               // which songs are meant is the language model's guess: an AI may know better
@property (nonatomic) NSInteger here;                             // the song playing, -1 none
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

// `titles`: the list, as "Title — Artist"; `facts`: what's known of each (YTMUPlaylistEngine factsOf:), for
// the AI, or nil; `here`: the song playing, -1 none; `last`: the songs the message before was about
// (lastIn:), or nil. What says exactly which songs ("swap 3", "undo",
// "remove the Tamil ones") is read on the phone, without asking the AI.
+ (YTMURefinement *)refine:(YTMUVibeQuery *)query
                      with:(NSString *)text
             currentTitles:(NSArray<NSString *> *)titles
                     facts:(NSArray<NSString *> *)facts
                      here:(NSInteger)here
                      last:(NSIndexSet *)last
                    usedAI:(BOOL *)usedAI;

// Device-only versions.
+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources;
+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles
                              here:(NSInteger)here last:(NSIndexSet *)last;

// The artists in the user's music, so "10 Juice WRLD songs" and "no Drake"
// are read as artists. Call once the library is loaded.
+ (void)learnArtistsFrom:(NSArray<YTMUTrack *> *)tracks;
// The names of their playlists, so "songs like Leg Day" goes by the playlist: its name is then a seed.
+ (void)learnPlaylists:(NSArray<NSString *> *)names;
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
