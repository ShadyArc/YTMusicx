#import <Foundation/Foundation.h>
#import "YTMUSongFixes.h"
#import "YTMUListenLog.h"

// The page of one song: what Musicx knows about it, what they can say is right instead, and how it
// went between the two of them. Plain, so it's tested off the phone.

@interface YTMUSongFact : NSObject
@property (nonatomic, copy, readonly) NSString *what;        // YTMUFixSpeed…
@property (nonatomic, copy, readonly) NSString *name, *value; // "Speed", "118 BPM, steady"; "Not known"
@property (nonatomic, readonly) BOOL known, fixed;
@end

@interface YTMUSongChoice : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, strong, readonly) id value; // for -[YTMUFeatureStore fix:of:to:]
@property (nonatomic, readonly) BOOL chosen;      // what it is now
@end

// Speed, Kind, Language, Feel, Came out, Sung by.
FOUNDATION_EXPORT NSArray<YTMUSongFact *> *YTMUSongFacts(YTMUSongFeatures *f);
// What it may be instead, the likeliest first. all: every kind or language there is, for "Something
// else…". languages: the codes most common in their library.
FOUNDATION_EXPORT NSArray<YTMUSongChoice *> *YTMUSongChoices(NSString *what, YTMUSongFeatures *f, NSArray<NSString *> *languages, BOOL all);
// A number they typed, as a fix: a speed of 40 to 240, a year of 1900 to this one. nil when it can't be one.
FOUNDATION_EXPORT NSNumber *YTMUTypedFix(NSString *what, NSString *typed, NSInteger thisYear);
// "Liked. Played 34 times since July, skipped once. It mixes on the beat with 58 of your songs."
// since: when Musicx started listening along, 0 when it never did; mixes: -1 when not counted yet.
FOUNDATION_EXPORT NSString *YTMUSongStory(YTMUTrack *track, YTMUListenStats *stats, NSTimeInterval since, NSInteger mixes, NSTimeInterval now);
