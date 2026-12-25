#import <Foundation/Foundation.h>
#import "YTMUStart.h"

// One of their own playlists to start from. It's only read: what's made of it is a new list.

@interface YTMUSongToDrop : NSObject
@property (nonatomic, readonly) NSUInteger place;
@property (nonatomic, strong, readonly) YTMUTrack *song;
@property (nonatomic, readonly) BOOL repeated;            // else one they always skip
@property (nonatomic, copy, readonly) NSString *why;      // "The same song as number 3", "Skipped 5 times, never played through"
@end

@interface YTMUFromPlaylist : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSArray<YTMUTrack *> *songs; // in its order
- (instancetype)initWithName:(NSString *)name songs:(NSArray<YTMUTrack *> *)songs;

- (NSArray<YTMUSongToDrop *> *)toCleanUp; // in the order of the playlist
+ (NSString *)lineFor:(NSArray<YTMUSongToDrop *> *)drops; // "3 repeats, and 6 songs you always skip"
- (YTMUFromPlaylist *)without:(NSArray<YTMUSongToDrop *> *)drops;

- (YTMUStart *)start:(YTMUFromAct)act more:(NSUInteger)songs; // `songs`: how many to add, for YTMUFromGrow
@end
