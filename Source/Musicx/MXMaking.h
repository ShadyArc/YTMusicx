#import <UIKit/UIKit.h>
#import "../AIPlaylist/YTMUPlaylistEngine.h"

// A song as it's shown while a playlist is made: taken from the engine's on the thread that makes it.
@interface MXMadeSong : NSObject
+ (NSArray<MXMadeSong *> *)of:(NSArray<YTMUPlaylistItem *> *)items; // as many as anyone will see
@end

// A playlist being made: what's going on, how far it is, and its songs as they're found.
@interface MXMakingView : UIView
@property (nonatomic, copy) void (^onStop)(void);
@property (nonatomic, strong, readonly) UIView *status; // for VoiceOver to start at
- (void)beginWith:(NSString *)text;     // without any songs
- (void)say:(NSString *)text;           // nil or "" keeps what's there
- (void)setProgress:(double)progress;   // 0 to 1, never back
- (void)setHint:(NSString *)hint;       // under the bar; nil for none
- (void)show:(NSArray<MXMadeSong *> *)songs; // they drop in one after the other
- (void)end;                            // it isn't shown any more
@end
