#import <UIKit/UIKit.h>
#import "YTMUInnerTube.h"
#import "YTMUSongFeatures.h"
#import "YTMUVibeQuery.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUListEdits.h"
#import "YTMUStart.h"

// What is happening and how far along it is, for someone waiting. fraction is
// 0...1 of the engine's own work. Called on a background thread.
typedef void (^YTMUProgress)(NSString *text, double fraction);

@interface YTMUPlaylistItem : NSObject
@property (nonatomic, strong) YTMUTrack *track;
@property (nonatomic, strong) YTMUSongFeatures *features;
@property (nonatomic) double score;
@property (nonatomic) BOOL discovery;   // from outside the user's library
@property (nonatomic) BOOL secondChance; // skipped before, never listened through: tried again
@property (nonatomic, copy) NSString *why; // one short line: why it was picked
@property (nonatomic) BOOL held;        // locked: changes to the whole playlist leave it in
- (NSString *)label;                    // "Title — Artist"
@end

// The list as it was after one change.
@interface YTMUListVersion : NSObject
@property (nonatomic, copy, readonly) NSString *text;   // "Swapped 3 songs"
@property (nonatomic, strong, readonly) NSDate *date;
@property (nonatomic, readonly) NSUInteger songs;
@end

// Songs of the list that go together.
@interface YTMUListSection : NSObject
@property (nonatomic, copy, readonly) NSString *title;  // "Warm-up"
@property (nonatomic, readonly) NSRange range;
@end

// What of their own songs fits a request.
@interface YTMUFitting : NSObject
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *sure;    // surely what was asked, best first
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *unheard; // may fit: not looked up or listened to yet
@property (nonatomic, readonly) NSTimeInterval seconds;              // of the sure ones together
@property (nonatomic, readonly) NSUInteger most;                     // how long a list can be with every part of it getting its share
@property (nonatomic, readonly) BOOL counted;                        // NO: asked for songs like others, which every song is more or less
@end

// Picks real songs for a YTMUVibeQuery:
//   1. the pool: liked songs and/or history, and for "Everywhere" also
//      YouTube Music searches and radio made from the request
//   2. the rules of the request, never broken: artists asked for; artists,
//      words, genres and languages ruled out; the era; clean only
//   3. ranking: how close each song is to the request (on-device vectors and
//      mood), and what this person really listens to (liked songs, full
//      listens, skips, the artists they play). Never earlier playlists.
//   4. an order made for mixing (YTMUMixing: neighbours whose speeds can mix, sound and key that
//      fit, energy along the arc, no back-to-back artist); a song that breaks the mix makes way
//      for one that was nearly chosen
// When too few songs fit, it first takes songs it can't check (year or
// language unknown), then loosens mood limits, and says so in shortfallNote.
// Keeps its scored candidates so refinements tweak instead of starting over.
@interface YTMUPlaylistEngine : NSObject
// Their own playlists, name -> video ids (YTMULibrary). A request using a playlist's name
// favours its songs and songs that sound like them.
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *playlistLabels;
// The video ids they were given the last times they asked for the same, newest first, each in its order:
// other songs come this time, while others fit as well, and another one opens the list.
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *givenBefore;

// What's picked from, in place of all their songs: those of a card. Also ones that aren't in the library any more.
@property (nonatomic, copy) NSArray<YTMUTrack *> *only;

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library;

@property (nonatomic, strong, readonly) YTMUVibeQuery *query;
// After building or refining: why there are fewer songs than asked for, or
// what was loosened to reach the number. nil when everything fit.
@property (nonatomic, copy, readonly) NSString *shortfallNote;

// Blocking.
- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query progress:(YTMUProgress)progress;
// A list of exactly these songs, but for what they never want to hear, in an order made for mixing.
// Changed like any other from then on; `query` is what songs added later are picked by.
- (NSArray<YTMUPlaylistItem *> *)listOf:(NSArray<YTMUTrack *> *)songs for:(YTMUVibeQuery *)query progress:(YTMUProgress)progress;
// Their own songs that fit, without making a list: quick, never online, and the list made before stays as
// it is. At least as many as a list would have: a search can still show more to fit. Blocking; any thread.
- (YTMUFitting *)whatFits:(YTMUVibeQuery *)query;
// To play at once, nothing saved: songs of theirs that surely fit, in an order made for mixing, fewer when fewer
// fit. As quick as counting, never online either, and other songs than those `givenBefore` while there are.
- (NSArray<YTMUTrack *> *)quick:(YTMUVibeQuery *)query count:(NSUInteger)count;
// The same with nothing asked for: what they play most now, at this time of day.
- (NSArray<YTMUTrack *> *)somethingNow:(NSUInteger)count;
// These, but for what they never want to hear, in such an order.
- (NSArray<YTMUTrack *> *)quickOrder:(NSArray<YTMUTrack *> *)songs;

// A start from one of their pages: exactly its songs, a playlist of theirs, or what `query` asks for.
- (NSArray<YTMUPlaylistItem *> *)make:(YTMUStart *)start for:(YTMUVibeQuery *)query progress:(YTMUProgress)progress;
// While a list is made: the songs it would have by now. Called a few times, on the thread that makes it.
@property (nonatomic, copy) void (^soFar)(NSArray<YTMUPlaylistItem *> *songs);
@property (nonatomic, copy, readonly) NSString *basisName; // the playlist of theirs it started from, nil for any other
@property (nonatomic, copy) NSString *title; // its name when it has one already ("My evenings")

// Applies a refinement to the current list: first the changes to particular songs ("swap the
// slow ones"), then those to the whole playlist ("calmer"). Returns the new list; summary says
// what changed. A refinement that wasn't understood changes nothing. When no
// song fits the change it returns no songs, summary says why, and the request
// stays as it was.
- (NSArray<YTMUPlaylistItem *> *)apply:(YTMURefinement *)refinement
                                    to:(NSArray<YTMUPlaylistItem *> *)items
                               summary:(NSString **)summary
                              progress:(YTMUProgress)progress;

// Whether the last refinement changed anything ("no Hindi songs in it" doesn't).
@property (nonatomic, readonly) BOOL changed;
// Undo and redo, also as refinements ("undo that"). Before a change made by hand: remember:.
@property (nonatomic, readonly) BOOL canUndo, canRedo;
- (void)remember:(NSArray<YTMUPlaylistItem *> *)items;
- (NSArray<YTMUPlaylistItem *> *)undo:(NSArray<YTMUPlaylistItem *> *)items; // blocking; nil when there's nothing to undo
- (NSArray<YTMUPlaylistItem *> *)redo:(NSArray<YTMUPlaylistItem *> *)items;
// What's known of each song, for the AI: "118 bpm, energy 0.7, English, 2020".
- (NSArray<NSString *> *)factsOf:(NSArray<YTMUPlaylistItem *> *)items;

// Where the songs the last change was about are in the list ("lock it"), nil when it was about the whole list.
- (NSIndexSet *)lastIn:(NSArray<YTMUPlaylistItem *> *)items;

- (NSArray<YTMUPlaylistItem *> *)swapItemAt:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items;
// A song the user took out: it won't come back in this playlist.
- (void)dropItem:(YTMUPlaylistItem *)item;

// Done with a finger. Each is a change of its own, to undo; those with `summary` say what they did, or why
// nothing changed (`changed`). All are blocking; the ones with `progress` may ask YouTube Music.
// Move (to the top), Lock, Unlock, Swap or Remove for the songs that are ticked, also the locked ones.
- (NSArray<YTMUPlaylistItem *> *)do:(YTMUEditAct)act with:(NSIndexSet *)places in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress;
- (NSArray<YTMUPlaylistItem *> *)remake:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress; // all but the locked ones
- (NSArray<YTMUPlaylistItem *> *)othersFor:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items count:(NSUInteger)n progress:(YTMUProgress)progress; // for one place, by different artists; nothing changes yet
- (NSArray<YTMUPlaylistItem *> *)choose:(YTMUPlaylistItem *)item at:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items; // one of those
- (NSArray<YTMUPlaylistItem *> *)fitting:(NSUInteger)n for:(NSArray<YTMUPlaylistItem *> *)items progress:(YTMUProgress)progress; // that could be added
- (NSArray<YTMUPlaylistItem *> *)add:(NSArray<YTMUTrack *> *)songs to:(NSArray<YTMUPlaylistItem *> *)items at:(NSInteger)index progress:(YTMUProgress)progress; // -1: where each fits best; nil when they're all in it
- (NSArray<YTMUPlaylistItem *> *)move:(NSUInteger)from to:(NSUInteger)to in:(NSArray<YTMUPlaylistItem *> *)items;
- (NSArray<YTMUPlaylistItem *> *)pin:(NSUInteger)index first:(BOOL)first in:(NSArray<YTMUPlaylistItem *> *)items; // starts, or ends, with it
- (NSArray<YTMUPlaylistItem *> *)flow:(NSString *)arc in:(NSArray<YTMUPlaylistItem *> *)items; // the same songs, in another order
- (NSArray<YTMUPlaylistItem *> *)change:(YTMUVibeQuery *)query in:(NSArray<YTMUPlaylistItem *> *)items as:(NSString *)what summary:(NSString **)summary progress:(YTMUProgress)progress; // what they asked for is changed
- (NSArray<YTMUPlaylistItem *> *)without:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress; // its artist
- (NSArray<YTMUPlaylistItem *> *)moreLike:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress;
- (NSArray<YTMUPlaylistItem *> *)lessLike:(YTMUPlaylistItem *)item in:(NSArray<YTMUPlaylistItem *> *)items summary:(NSString **)summary progress:(YTMUProgress)progress;

// Every version up to this one, the newest first; and back to the one so many changes ago.
- (NSArray<YTMUListVersion *> *)versions:(NSArray<YTMUPlaylistItem *> *)items;
- (NSArray<YTMUPlaylistItem *> *)back:(NSUInteger)changes from:(NSArray<YTMUPlaylistItem *> *)items;

// "Warm-up", "Peak" and "Cool-down" when the list goes that way; else one section of everything.
- (NSArray<YTMUListSection *> *)sectionsOf:(NSArray<YTMUPlaylistItem *> *)items;
- (NSTimeInterval)secondsOfAll:(NSArray<YTMUPlaylistItem *> *)items;

// How many of the changes from song to song in the list can likely be mixes, beat to beat.
+ (NSUInteger)mixesIn:(NSArray<YTMUPlaylistItem *> *)items;

// Stops a build or change under way at its next step (from any thread). A
// stopped build returns no songs; a stopped change returns the songs it was given.
- (void)cancel;

// Title and description. With an AI key, the name asked for while the list was
// being made (waiting a few seconds at most); otherwise made on the device
// from the request. Blocking.
- (NSDictionary *)nameFor:(NSArray<YTMUPlaylistItem *> *)items;
// The description's numbers: "25 songs · 20 of yours, 5 new finds". `was`: one from before the list
// changed, its words kept and its numbers right again.
+ (NSString *)describe:(NSArray<YTMUPlaylistItem *> *)items;
+ (NSString *)describe:(NSArray<YTMUPlaylistItem *> *)items was:(NSString *)description;

// variant: another drawing for the same name.
+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query variant:(NSUInteger)variant;
@end
