#import "MXPage.h"
#import "../AIPlaylist/YTMURules.h"

// The AI tab of "Your Musicx": the AI in use, what's remembered for every playlist, their own words,
// which AI, what it may do, and the keys.
@interface MXAITab : NSObject
- (instancetype)initWithPage:(MXPage *)page;
- (void)fill:(UIStackView *)stack;
@end

// What each reader gets from a request, without making a playlist.
@interface MXTryPage : MXPage
@end

// Teaches it a word, or changes one (nil: a new one). saved: when it's learned or forgotten.
void MXTeachWord(UIViewController *page, YTMUOwnWord *word, void (^saved)(void));
