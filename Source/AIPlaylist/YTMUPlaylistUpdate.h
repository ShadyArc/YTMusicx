#import <Foundation/Foundation.h>

// Brings a playlist in their library to the songs and the order it should have. What to change is worked out
// from how it is, then it's read again until it's right, so an answer that was lost or came late does no
// harm. New songs go in before any goes out: whatever fails, nothing they had is lost. Blocking.

@interface YTMUPlaylistUpdate : NSObject
@property (nonatomic, copy, readonly) NSArray<NSString *> *there;   // its songs now
@property (nonatomic, copy, readonly) NSArray<NSString *> *refused; // songs YouTube Music wouldn't take

+ (YTMUPlaylistUpdate *)bring:(NSString *)playlistId to:(NSArray<NSString *> *)ids title:(NSString *)title details:(NSString *)details error:(NSError **)error; // title, details nil: stay; nil when it couldn't be done
// Its songs as they are there now, one that's in it twice twice. nil when it can't be read.
+ (NSArray<NSString *> *)songsIn:(NSString *)playlistId error:(NSError **)error;
// Whether it got other songs since it was `was`: changed in the app, or by somebody else.
+ (BOOL)changed:(NSArray<NSString *> *)there since:(NSArray<NSString *> *)was;
// Both changes: the list as it is here, without what went there, and at its end what came there.
+ (NSArray<NSString *> *)join:(NSArray<NSString *> *)ids was:(NSArray<NSString *> *)was there:(NSArray<NSString *> *)there;
+ (NSString *)whatChanges:(NSArray<NSString *> *)there to:(NSArray<NSString *> *)ids; // "2 songs go in, 4 go out."; nil: nothing
// A new playlist, a long one in pieces. Its id; when it can't be finished nothing is left of it.
+ (NSString *)create:(NSString *)title details:(NSString *)details ids:(NSArray<NSString *> *)ids privacy:(NSString *)privacy error:(NSError **)error;
@end
