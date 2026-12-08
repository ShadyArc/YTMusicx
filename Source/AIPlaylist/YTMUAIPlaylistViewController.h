#import <UIKit/UIKit.h>

// "AI Playlist": describe a mood, get a playlist built from your liked songs
// and history, review it, save it to your YouTube Music library, rate it.
@interface YTMUAIPlaylistViewController : UIViewController
// Pre-filled request (e.g. a recent playlist made again).
@property (nonatomic, copy) NSString *initialPrompt;
@end
