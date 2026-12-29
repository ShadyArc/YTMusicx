#import <UIKit/UIKit.h>
#import "../AIPlaylist/YTMUCards.h"
#import "../AIPlaylist/YTMUPicker.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"

// The start screen's cards for the account signed in: worked out in the background, counted while someone
// changes one, and played at once without a playlist being made.

extern NSString *const MXDeckDidChangeNotification; // on the main thread

@interface MXDeck : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in
@property (nonatomic, strong, readonly) YTMUCards *cards;
@property (nonatomic, strong, readonly) YTMUPickFacts *facts; // nil until their songs are read
@property (nonatomic, readonly) BOOL reading;  // their songs are being read, for the first time
@property (nonatomic, readonly) BOOL working;  // the cards are being worked out
@property (nonatomic, readonly) BOOL noMusic;  // read, and there's nothing in it
@property (nonatomic, copy, readonly) NSString *problem; // why their songs couldn't be read

- (void)refresh;  // the start screen comes up: worked out again when it's worth it
- (void)newOnes;

// Something asked of the engine that counts, off the main thread, one after the other; then: on it. Nothing (nil)
// when their songs aren't read yet.
- (void)ask:(id (^)(YTMUPlaylistEngine *engine))work then:(void (^)(id found))then;
// How many of their songs fit; among: only of these. still: NO by the time it's its turn, and it's left out.
- (void)count:(YTMUVibeQuery *)query among:(NSArray<YTMUTrack *> *)songs still:(BOOL (^)(void))still then:(void (^)(YTMUFitting *fitting))then;

// The songs a card (nil: Play now) would play, in their order, and what the list is called.
- (void)songsOf:(YTMUCard *)card then:(void (^)(NSArray<YTMUTrack *> *songs))then;
- (YTMUStart *)startOf:(YTMUCard *)card; // to make its list
@end

// Plays them in YouTube Music's own player, nothing saved, and says so under the player: what (“25 songs for
// this afternoon”) with a way to see them as a list. Musicx's screens close.
void MXPlayAtOnce(NSArray<YTMUTrack *> *songs, NSString *what, YTMUStart *list);
// The same line for a list the studio made and plays by itself.
void MXSayPlaying(NSString *what, void (^see)(void));
void MXHidePlaying(void);
