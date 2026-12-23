#import <Foundation/Foundation.h>

// Who's signed in to YouTube Music, and where what Musicx learned about them is kept.
// The first account uses the files and settings Musicx always had; each other one has a
// folder and settings of its own. What's known about songs isn't here: every account shares it.

@class YTMUAccountPlace;

// Something kept once per account: one object for each, made with -[YTMUAccountPlace personal:].
@protocol YTMUPersonal <NSObject>
- (instancetype)initWithPlace:(YTMUAccountPlace *)place;
@optional
// A sign-in was checked: it's this place's account. Told to the account shown until then.
- (void)accountConfirmed:(YTMUAccountPlace *)place;
- (void)accountLeft; // another account is signed in now: save, and stop
@end

@interface YTMUAccountPlace : NSObject
@property (nonatomic, copy, readonly) NSString *name; // "" the first account, "accounts/<16 hex digits>", nil signed out
- (NSString *)pathFor:(NSString *)file;               // nil when signed out: nothing is read or saved
- (id)settingFor:(NSString *)key;
- (void)setSetting:(id)value for:(NSString *)key;     // nil takes it away
- (id)personal:(Class)cls;                            // this account's one object of that class
@end

// Posted on the main thread when another account, or nobody, is signed in.
extern NSString *const YTMUAccountDidChangeNotification;

@interface YTMUAccount : NSObject
+ (instancetype)shared;
- (instancetype)initWithFolder:(NSString *)folder;
@property (atomic, strong, readonly) YTMUAccountPlace *place; // the last account until a sign-in says otherwise
@property (nonatomic, readonly) BOOL confirmed;    // the sign-in in use was checked: it's this account
@property (nonatomic, readonly) BOOL isChecking, isSignedOut, cannotTell;
@property (nonatomic, readonly) BOOL wantsCheck;   // no sign-in was checked, and none is being checked
@property (nonatomic, readonly) NSUInteger known;    // accounts seen on this phone
@property (nonatomic, readonly) NSUInteger switches; // in this run

// The ids that say who a reply of YouTube's is for: "sync:<channel>||<user>" and "user:<channel>||<user>".
+ (NSArray<NSString *> *)idsIn:(NSDictionary *)reply;
// The account that's in use in an accounts list, or nil.
+ (NSDictionary *)selectedIn:(NSDictionary *)reply;

// A sign-in not seen before. The number goes with its answer; answers for older ones are ignored.
- (NSUInteger)signInChanged;
- (BOOL)confirm:(NSArray<NSString *> *)ids check:(NSUInteger)check; // YES: another account than before
- (void)cantTell:(NSUInteger)check;   // answered, but not with who it is
- (void)noAnswer:(NSUInteger)check;   // no internet, say
- (void)signedOut;
- (BOOL)isLatest:(NSUInteger)check;   // no other sign-in was seen since

// For reading an account's own things: the same before and after says it was one account all
// along. Waits for a check under way; nil when it isn't known who's signed in. Off the main thread.
- (NSString *)passWithin:(NSTimeInterval)seconds;

// Classes whose object must hear of every sign-in, also before anything else used it.
+ (void)alwaysTell:(Class)cls;
@end
