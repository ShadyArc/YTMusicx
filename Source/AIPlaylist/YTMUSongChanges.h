#import <Foundation/Foundation.h>
#import "MusicModel/mx_change.h"

// How songs change into each other, as chosen in Your Musicx: the same for every account on this
// phone. Also which songs' change sounded wrong, and the last few changes (gone when the app closes).

typedef NS_ENUM(NSInteger, YTMUMixLength) { YTMUMixNormal, YTMUMixShort, YTMUMixLong };
typedef NS_ENUM(NSInteger, YTMUChangeKind) { YTMUChangeMix, YTMUChangeEcho, YTMUChangeFade };

@interface YTMUSongChange : NSObject
@property (nonatomic, copy, readonly) NSString *names; // "One Two to Three Four"
@property (nonatomic, copy, readonly) NSString *how;   // "On the beat, 8 seconds"
@property (nonatomic, readonly) BOOL wrong;
@property (nonatomic, copy, readonly) NSString *next;  // once it sounded wrong: "Next time: a short fade"
@end

@interface YTMUSongChanges : NSObject
+ (instancetype)shared;
- (instancetype)initWithPath:(NSString *)path; // where the pairs that sounded wrong are kept

@property (nonatomic) YTMUMixLength length;
@property (nonatomic) BOOL alwaysShort;    // never a mix
@property (nonatomic) BOOL keepsSilence;   // the silence at a song's end is played
+ (double)secondsOf:(YTMUMixLength)length; // about
@property (nonatomic, copy, readonly) NSString *summary; // "On the beat, about 8 seconds"

// The choices, for a change between these two; `to` is nil while it isn't known.
- (void)choose:(mx_change_facts *)facts from:(NSString *)from to:(NSString *)to;
// Why there's no mix, when that was chosen; else nil.
- (NSString *)whyNoMixFrom:(NSString *)from to:(NSString *)to;

// A change that was heard. `why`: why it's a short fade, in a few words, or nil.
- (void)changedFrom:(NSString *)from named:(NSString *)name to:(NSString *)to named:(NSString *)next
                how:(YTMUChangeKind)kind seconds:(double)seconds why:(NSString *)why;
@property (nonatomic, copy, readonly) NSArray<YTMUSongChange *> *last; // the newest first
// It sounded wrong: those two get a short fade from now on, and nothing at all when that was it.
- (void)set:(YTMUSongChange *)change wrong:(BOOL)wrong;
- (void)forgetLast; // another account is signed in
@property (nonatomic, readonly) NSUInteger wrongPairs;
- (void)forgetWrongPairs;
@end
