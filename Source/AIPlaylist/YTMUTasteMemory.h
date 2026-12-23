#import <Foundation/Foundation.h>
#import "YTMUAccount.h"

// The studio's recent requests (its Recent list), kept on the device only, in
// memory.json, one per account. Nothing here shapes later
// playlists: those follow what you really listen to (YTMUListenLog), your liked
// songs and your history, never which playlists were made or saved.
@interface YTMUTasteMemory : NSObject <YTMUPersonal>

+ (instancetype)shared; // of the account signed in

// Oldest first: @{@"id", @"date", @"prompt", @"name", @"songs"}.
@property (nonatomic, copy, readonly) NSArray<NSDictionary *> *sessions;

- (void)recordSessionWithPrompt:(NSString *)prompt
                   playlistName:(NSString *)name
                          songs:(NSArray<NSString *> *)songs;
- (void)reset;
@end
