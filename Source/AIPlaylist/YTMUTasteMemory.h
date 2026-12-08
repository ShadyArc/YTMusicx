#import <Foundation/Foundation.h>

// What the AI has learned about the user's taste. Stored on the device only,
// in Application Support/YTMUAIPlaylist/memory.json.
//
// Two layers:
//  - sessions: the last few requests and what the user kept, removed and rated
//  - profile:  a short written summary that Claude rewrites after each piece of
//              feedback, so it stays small however long the history gets
@interface YTMUTasteMemory : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, readonly) NSString *profile;
@property (nonatomic, copy, readonly) NSArray<NSDictionary *> *sessions;

// Returns the session's ID.
- (NSString *)recordSessionWithPrompt:(NSString *)prompt
                         playlistName:(NSString *)name
                                 kept:(NSArray<NSString *> *)keptSongs
                              removed:(NSArray<NSString *> *)removedSongs;
- (void)setRating:(NSInteger)rating note:(NSString *)note forSession:(NSString *)sessionId;
- (NSDictionary *)sessionWithId:(NSString *)sessionId;
- (void)setProfile:(NSString *)profile;

// Text for the generation prompt: profile plus the most recent sessions.
- (NSString *)promptContext;

- (void)reset;
@end
