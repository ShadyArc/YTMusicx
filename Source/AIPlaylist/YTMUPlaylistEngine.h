#import <UIKit/UIKit.h>
#import "YTMUInnerTube.h"
#import "YTMUSongFeatures.h"
#import "YTMUVibeQuery.h"
#import "YTMUVibeInterpreter.h"

@interface YTMUPlaylistItem : NSObject
@property (nonatomic, strong) YTMUTrack *track;
@property (nonatomic, strong) YTMUSongFeatures *features;
@property (nonatomic) double score;
@property (nonatomic) BOOL discovery;   // from outside the user's library
- (NSString *)label;                    // "Title — Artist"
@end

// Picks real songs for a YTMUVibeQuery:
//   1. hybrid search: hard filters on metadata + vector similarity of the
//      request against each song's on-device embedding
//   2. personal ranking: liked songs, play counts, learned affinities
//   3. discovery picks from YouTube Music's radio for the best matches
//   4. sequencing for flow (energy/tempo steps, no back-to-back artist, arc)
// Keeps its scored candidates so refinements tweak instead of starting over.
@interface YTMUPlaylistEngine : NSObject

- (instancetype)initWithLibrary:(NSArray<YTMUTrack *> *)library;

@property (nonatomic, strong, readonly) YTMUVibeQuery *query;

// Blocking. status() is called on a background thread.
- (NSArray<YTMUPlaylistItem *> *)buildFor:(YTMUVibeQuery *)query status:(void (^)(NSString *text))status;

// Applies a refinement to the current list. Returns the new list; summary says what changed.
- (NSArray<YTMUPlaylistItem *> *)apply:(YTMURefinement *)refinement
                                    to:(NSArray<YTMUPlaylistItem *> *)items
                               summary:(NSString **)summary
                                status:(void (^)(NSString *text))status;

- (NSArray<YTMUPlaylistItem *> *)swapItemAt:(NSUInteger)index in:(NSArray<YTMUPlaylistItem *> *)items;

// Title and description (Claude if a key is set, otherwise on the device).
- (NSDictionary *)nameFor:(NSArray<YTMUPlaylistItem *> *)items;

+ (UIImage *)coverWithTitle:(NSString *)title query:(YTMUVibeQuery *)query;
@end
