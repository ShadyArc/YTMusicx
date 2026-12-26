#import <Foundation/Foundation.h>
#import "YTMUAccount.h"

// The playlists Musicx saved: what was asked for each and how it was, so one can be opened again, changed
// on, and brought up to date in their library. One set per account, on the phone (and in a backup).

@interface YTMUMadeList : NSObject <NSCopying>
@property (nonatomic, copy) NSString *playlistId, *title, *details;
@property (nonatomic, copy) NSDictionary *query;          // the request (YTMUVibeQuery.dictionaryValue)
@property (nonatomic, copy) NSString *asked;              // only its words: one saved before Musicx kept the rest
@property (nonatomic, copy) NSArray<NSString *> *ids;     // its songs, as YouTube Music last had them; empty when not known
@property (nonatomic, copy) NSArray<NSString *> *kept;    // the locked ones
@property (nonatomic, copy) NSString *from;               // "From “Road Trip”", nil when it came from words
@property (nonatomic, copy) NSString *basis;              // the playlist of theirs its request is about ("songs like Road Trip"), by name
@property (nonatomic, copy) NSString *picture;            // YouTube Music's, a link
@property (nonatomic) NSUInteger cover, songs;            // which of the covers for its name; how many songs
@property (nonatomic) NSTimeInterval made, changed;       // 0 when not known
@property (nonatomic) BOOL theirs;                        // one Musicx didn't make: never changed without asking, and not kept here
@end

@interface YTMUMadeLists : NSObject <YTMUPersonal>
+ (instancetype)shared; // of the account signed in
@property (nonatomic, copy, readonly) NSArray<YTMUMadeList *> *shown; // those still in the library, the last changed first
- (YTMUMadeList *)listFor:(NSString *)playlistId;
- (void)put:(YTMUMadeList *)list; // a new one, or the one with its id as it is now
- (void)remove:(NSString *)playlistId;
// Their library's playlists (+theirPlaylists:), all of them or as far as it could be read; the ids of those
// Musicx ever made, and the recent requests (YTMUTasteMemory), for those from before this was kept.
- (void)seen:(NSArray<NSDictionary<NSString *, id> *> *)library complete:(BOOL)complete made:(NSArray<NSString *> *)ids requests:(NSArray<NSDictionary *> *)requests;
// A name none of `names` has yet: "Leg Day 2".
+ (NSString *)copyOf:(NSString *)name besides:(NSArray<NSString *> *)names;
- (NSString *)nameFor:(NSString *)name; // one no playlist seen has yet: "Leg Day 2"
@end
