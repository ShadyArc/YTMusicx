#import <Foundation/Foundation.h>

// Everything Musicx knows, in one file they keep: every account's listens, taste, rules and words,
// what's known about songs, and the settings. Never an AI key (those are in the keychain) or a sign-in.
//
// Bringing one back only puts it ready next to what's there: the change happens when the app opens
// again (finish), before anything of Musicx's has been read, so nothing half old and half new is left.

@interface YTMUBackup : NSObject
+ (instancetype)shared;
- (instancetype)initWithFolder:(NSString *)folder settings:(NSUserDefaults *)settings; // for tests; shared is what the app uses

- (NSData *)make:(NSDate *)now;                  // takes a moment: not on the main thread
+ (NSString *)nameAt:(NSDate *)now;              // "Musicx backup 2026-12-25.musicx"
// What's in one: @"date", @"songs", @"listens", @"accounts" (numbers). nil when it can't be used, and why.
+ (NSDictionary *)look:(NSData *)data why:(NSString **)why;
- (NSString *)bringBack:(NSData *)data;          // nil: ready for the next start; else why not
@property (nonatomic, readonly) BOOL ready;      // one waits for the next start
- (void)forgetReady;
- (BOOL)finish;                                  // at the start, first of all. YES: brought back

// Every week, into a folder they picked (`bookmark` finds it again).
@property (nonatomic) BOOL weekly;
@property (nonatomic, copy) NSData *bookmark;
@property (nonatomic, copy, readonly) NSDate *last;       // the last one that worked, by hand or weekly
@property (nonatomic, copy, readonly) NSString *problem;  // why the last weekly one didn't
- (BOOL)dueAt:(NSDate *)now;
- (NSString *)saveInto:(NSString *)folder at:(NSDate *)now; // and keeps the last four it put there; nil, or why not
- (void)couldNot:(NSString *)why at:(NSDate *)now;          // it tries again tomorrow
- (void)savedByHandAt:(NSDate *)now;

// Space used: @{@"name", @"bytes"}, biggest first.
- (NSArray<NSDictionary *> *)space;
+ (NSString *)sizeOf:(unsigned long long)bytes;  // "52 MB"
@end
