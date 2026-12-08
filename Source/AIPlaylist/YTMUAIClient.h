#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

// Optional: calls the Claude API (Messages endpoint) over plain HTTPS when the
// user has added an API key. Everything works without it. Claude only reads
// requests and names playlists; it never chooses songs.
// The key is kept in the Keychain.
@interface YTMUAIClient : NSObject

+ (NSString *)apiKey;
+ (void)setApiKey:(NSString *)key;

// Model ID, e.g. claude-opus-5-5 (default), claude-sonnet-5-5, claude-haiku-5-5.
+ (NSString *)model;
+ (void)setModel:(NSString *)model;
+ (NSArray<NSDictionary *> *)availableModels; // @{@"id", @"title"}

// Blocking: run off the main thread. Asks for JSON matching schema and
// returns the parsed object.
+ (NSDictionary *)jsonWithSystem:(NSString *)system
                            user:(NSString *)user
                          schema:(NSDictionary *)schema
                          effort:(NSString *)effort
                           error:(NSError **)error;

// Title and one-sentence description for a finished playlist.
+ (NSDictionary *)nameForRequest:(NSString *)prompt
                         summary:(NSString *)summary
                          tracks:(NSArray<NSString *> *)tracks
                           error:(NSError **)error;

// Rewrites the taste profile after new feedback. Returns the new profile text.
+ (NSString *)updatedProfileFrom:(NSString *)oldProfile
                        feedback:(NSString *)feedback
                           error:(NSError **)error;
@end
