#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, YTMUSongAudioAnswer) {
    YTMUSongAudioHere,
    YTMUSongAudioNotHad,   // YouTube can't give this one
    YTMUSongAudioBlocked,  // it wants no more questions for now
    YTMUSongAudioNotNow,   // no answer: another time
    YTMUSongAudioOffline,  // no network
};

// Half a minute of a song's own audio from YouTube, for the songs Deezer has no preview of: many in
// Sinhala or Tamil, remixes, uploads. From its middle, where a song shows what it is, in a small copy
// (about 0.4 MB), without the account, on any connection.
@interface YTMUSongAudio : NSObject
// As a sound file (.caf) the phone can open; nil says why in `answer`. Blocking; from any thread, spaced out.
+ (NSData *)pieceOf:(NSString *)videoId answer:(YTMUSongAudioAnswer *)answer;
@end

// The question about a song to YouTube's player, and the smallest copy in its answer that still has all
// that's needed to hear it by (opus; nil when there's none with a plain link).
FOUNDATION_EXPORT NSMutableURLRequest *YTMUPlayerRequest(NSString *videoId, NSString *visitor);
FOUNDATION_EXPORT NSDictionary *YTMUSmallestCopy(NSDictionary *answer);
FOUNDATION_EXPORT double YTMUBitsOfCopy(NSDictionary *copy); // a second
FOUNDATION_EXPORT NSString *YTMUVisitorIn(NSDictionary *answer);
