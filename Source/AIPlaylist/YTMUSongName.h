// What a song can be called elsewhere, and whether a song found there is this one. A wrong match is worse
// than none: it gives a song another one's year, genre, words, language and sound.
#import <Foundation/Foundation.h>

@interface YTMUSongName : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray<NSString *> *artists;
@property (nonatomic) BOOL split; // read out of an upload's title
// A song under its own title, then read out of it: "Artist - Song", "Film - Song Video | Singer", "Song | Film | Artist".
+ (NSArray<YTMUSongName *> *)namesOfTitle:(NSString *)title artist:(NSString *)artist credited:(NSString *)credited;
- (BOOL)isBy:(NSString *)artist;
// Whether a song called that, by them, is this one; the lengths are in seconds, 0 when not known.
- (BOOL)isTitle:(NSString *)title by:(NSString *)artist seconds:(double)theirs mine:(double)mine;
@end

// 3: the same title; 2: the same but for how it was put up; 1: only spelled otherwise ("Kaadhal", "Kadhal"),
// which counts when `sameLength`; 0: another song, or another recording of it.
FOUNDATION_EXPORT NSInteger YTMUTitlesMatch(NSString *a, NSString *b, BOOL sameLength);

FOUNDATION_EXPORT NSString *YTMUFoldedName(NSString *text);   // lowercase, no accents, letters and digits only
FOUNDATION_EXPORT NSString *YTMUBareTitle(NSString *title);   // no brackets, "ft. …", "Official Video"
FOUNDATION_EXPORT NSString *YTMUVersionWords(NSString *text); // the words in it that mean another recording: "live", "remix"
FOUNDATION_EXPORT NSString *YTMUSpelledTitle(NSString *title); // folded, and the same for "Kaadhal" and "Kadhal"
FOUNDATION_EXPORT BOOL YTMUSameArtist(NSString *a, NSString *b); // "Mira Sol" and "MiraSolVEVO", "Sol" or "Mira Soll"
FOUNDATION_EXPORT NSArray<NSString *> *YTMUSplit(NSString *text, NSRegularExpression *at); // what stands between the matches, the empty pieces too
FOUNDATION_EXPORT NSArray<NSString *> *YTMUPeopleIn(NSString *names); // "Mira Sol, Ana Reyes & Dex ft. Ray": four
FOUNDATION_EXPORT BOOL YTMULengthsDiffer(double theirs, double mine); // too far apart for one recording: over max(10 s, 8%)
