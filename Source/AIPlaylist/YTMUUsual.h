#import <Foundation/Foundation.h>
#import "YTMUAccount.h"
#import "YTMUVibeQuery.h"

// How new playlists start out when a request doesn't say, as chosen in Your Musicx: how many songs,
// how many new ones, who can see them. One per account. A request always wins, then what's always
// remembered (YTMURules), then this.

typedef NS_ENUM(NSInteger, YTMUWhoSees) { YTMUOnlyMe, YTMUWithLink, YTMUEveryone };

@interface YTMUUsual : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in

@property (nonatomic) NSInteger songs;       // 5 to 100
@property (nonatomic) double newShare;       // 0.1 to 1, when songs may come from everywhere
@property (nonatomic) NSInteger perArtist;   // 1 to 10; 0: Musicx keeps them mixed
@property (nonatomic) BOOL clean;            // no explicit songs
@property (nonatomic) BOOL anyVersion;       // remixes and live versions too, when songs are new
@property (nonatomic) BOOL plainOrder;       // not ordered for mixing
@property (nonatomic) YTMUWhoSees whoSees;
@property (nonatomic, readonly) NSString *privacy;           // in YouTube's words
@property (nonatomic, copy, readonly) NSString *summary;     // "25 songs, 40% new to you"
@property (nonatomic, readonly) BOOL changed;                // from how Musicx comes
- (void)putBack;                                             // as Musicx comes

- (void)fill:(YTMUVibeQuery *)query;                         // what it doesn't say: how many, how many new
- (void)rule:(YTMUVibeQuery *)q asked:(YTMUVibeQuery *)query; // for the engine: the rest
@end
