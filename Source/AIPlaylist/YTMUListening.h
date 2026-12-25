#import <Foundation/Foundation.h>
#import "YTMUListenLog.h"

// What someone listened to, in numbers to show: how long, when, which artists and songs. Worked
// out from the plays of YTMUListenLog; plain, so it's tested off the phone.

typedef NS_ENUM(NSInteger, YTMUPeriod) {
    YTMUPeriodWeek,  // the last 7 days, today last
    YTMUPeriodMonth, // the last 4 weeks
    YTMUPeriodAll,
};

// One bar: a day, a week or a month.
@interface YTMUListenBar : NSObject
@property (nonatomic) NSTimeInterval from, to; // to: just past the end
@property (nonatomic) double seconds;          // listened, with someone there
@property (nonatomic, copy) NSString *label, *name; // "Fri", "Friday"
@end

@interface YTMUListening : NSObject
// plays and names (video id -> @[title, artist]) as YTMUListenLog keeps them, oldest play first;
// older: "2026-07" -> seconds of plays it no longer has.
- (instancetype)initWithPlays:(NSArray<NSDictionary *> *)plays names:(NSDictionary<NSString *, NSArray<NSString *> *> *)names
                        older:(NSDictionary<NSString *, NSNumber *> *)older now:(NSTimeInterval)now;

@property (nonatomic, readonly) NSTimeInterval first; // when the first play was, 0 for none
- (NSTimeInterval)startOf:(YTMUPeriod)period;
- (NSArray<YTMUListenBar *> *)barsFor:(YTMUPeriod)period;
- (double)secondsIn:(YTMUPeriod)period;
// "1 h 20 min more than the week before" (up to the same time of day), "About 1 h 19 min a day", "Since July".
- (NSString *)noteFor:(YTMUPeriod)period;
// "Friday: 2 h 18 min, Mira Sol the most, mainly in the evening".
- (NSString *)sentenceFor:(YTMUListenBar *)bar;
// The bar to show first: the latest one with music in it.
+ (NSUInteger)startingBar:(NSArray<YTMUListenBar *> *)bars;

// By real listens, most first: @[@[name, @listens], ...].
- (NSArray<NSArray *> *)artistsSince:(NSTimeInterval)from limit:(NSUInteger)limit;
- (NSUInteger)listensTo:(NSString *)artist since:(NSTimeInterval)from;
// Songs whose name is known, most listened first (playCount: real listens since then). by: one artist, nil for all.
- (NSArray<YTMUTrack *> *)songsSince:(NSTimeInterval)from by:(NSString *)artist limit:(NSUInteger)limit;

// The part of the day they listen most in, and the songs that are mostly for it.
@property (nonatomic, readonly) YTMUDayPart favouritePart;
- (NSArray<YTMUTrack *> *)songsMostlyIn:(YTMUDayPart)part limit:(NSUInteger)limit;
// First heard in the last 30 days and liked enough to listen to; none while Musicx hasn't been
// watching long enough to know what's new. known: ids of songs they had before that.
- (NSArray<YTMUTrack *> *)newSongs:(NSUInteger)limit known:(NSSet<NSString *> *)known;
// The most played of this month, or of the last one while this one is young. *name: "December".
- (NSArray<YTMUTrack *> *)songsOfMonth:(NSString **)name limit:(NSUInteger)limit;
// The days with music in them, latest first.
- (NSArray<YTMUListenBar *> *)days:(NSUInteger)limit;
- (NSUInteger)songsFrom:(NSTimeInterval)from to:(NSTimeInterval)to; // different songs played, skipped ones too

+ (NSString *)timeOf:(double)seconds;                       // "9 h 42 min", "12 min", "Under a minute"
+ (NSTimeInterval)morningAfter:(NSTimeInterval)time;        // 6 in the morning, at least 3 hours on
// The artist a name goes under: "A, B" with "A" when A is there by name too. known: lowercased names.
+ (NSString *)artistOf:(NSString *)line among:(NSSet<NSString *> *)known;
@end
