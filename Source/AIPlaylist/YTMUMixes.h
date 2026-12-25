#import <Foundation/Foundation.h>
#import "YTMUVibeQuery.h"

// Playlists put together by hand: artists blended with sliders, and parts one after the other. Both end up
// as a request, picked for like any other. Plain values, tested on Linux.

// Several artists, each with a share of the songs. The shares always add up to 100.
@interface YTMUBlend : NSObject
@property (nonatomic, copy, readonly) NSArray<NSString *> *artists;
@property (nonatomic) BOOL others;         // artists like them too, about a third of the songs
@property (class, nonatomic, readonly) NSUInteger most; // artists
- (NSInteger)percentOf:(NSUInteger)index;
- (BOOL)add:(NSString *)artist;            // NO when they're in it already, or it's full
- (void)remove:(NSUInteger)index;
- (void)set:(NSInteger)percent at:(NSUInteger)index; // the others make room, each by its size
@property (nonatomic, readonly) NSString *title;     // "Mira Sol + Luna Park"
- (YTMUVibeQuery *)over:(YTMUVibeQuery *)said;       // what else was asked for, by these artists
@end

@interface YTMUMixPart : NSObject <NSCopying>
@property (nonatomic, copy) NSString *name, *words; // "Warm-up", "easy and warm"
@property (nonatomic) NSInteger minutes;
+ (instancetype)name:(NSString *)name words:(NSString *)words minutes:(NSInteger)minutes;
@end

// Parts one after the other: "Warm-up" 10 minutes, "Peak" 25, "Cool-down" 10.
@interface YTMUPartsMix : NSObject <NSCopying>
@property (nonatomic, copy, readonly) NSString *name; // "Night out"; nil once its parts are other ones
@property (nonatomic, copy, readonly) NSArray<YTMUMixPart *> *parts;
@property (class, nonatomic, readonly) NSArray<YTMUPartsMix *> *ready; // to start from
@property (class, nonatomic, readonly) NSUInteger most;                // parts
@property (nonatomic, readonly) NSInteger minutes;
- (void)longer:(NSInteger)minutes at:(NSUInteger)index; // 5 to 120 each
- (BOOL)add:(YTMUMixPart *)part;
- (void)remove:(NSUInteger)index; // two stay
- (void)move:(NSUInteger)from to:(NSUInteger)to;
- (void)put:(YTMUMixPart *)part at:(NSUInteger)index;
// The request: `read` reads the words of one part, on several threads at once.
- (YTMUVibeQuery *)reading:(YTMUVibeQuery *(^)(NSString *words))read;
// How wild each part is, 0 to 1, for the line over them; `read` as above.
- (NSArray<NSNumber *> *)energies:(YTMUVibeQuery *(^)(NSString *words))read;
@end
