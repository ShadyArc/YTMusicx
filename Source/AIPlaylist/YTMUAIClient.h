#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

static NSString *const YTMUAIProviderDevice = @"device";
static NSString *const YTMUAIProviderGemini = @"gemini";
static NSString *const YTMUAIProviderClaude = @"claude";
static NSString *const YTMUAIModelDidChangeNotification = @"YTMUAIModelDidChangeNotification";

// Optional AI for Musicx AI: Gemini (free tier) or Claude, when the user adds
// a key. Everything works without one. The AI reads requests, labels songs it
// knows and names playlists; it never chooses songs.
// Keys are kept in the Keychain.
@interface YTMUAIClient : NSObject

+ (NSString *)geminiKey;
+ (void)setGeminiKey:(NSString *)key;   // also makes Gemini the active provider
+ (NSString *)claudeKey;
+ (void)setClaudeKey:(NSString *)key;   // also makes Claude the active provider

+ (NSString *)provider;                 // YTMUAIProvider*
+ (void)setProvider:(NSString *)provider;
+ (BOOL)isConfigured;                   // a provider with a key is active
+ (NSString *)providerName;             // "Gemini", "Claude" or "your phone"
// The model that reads requests, e.g. "Gemini 4 Hydrogen" or "Claude Opus 5.5".
// On Gemini it's the best model the key can use (from Google's own list:
// Hydrogen, then the newest Flash, then Flash-Lite) whose free limit isn't used
// up; when one's is, the next takes over until it's back. Never waits: until
// the Gemini models have been looked up it says "Gemini" and looks them up in
// the background, then posts YTMUAIModelDidChangeNotification on the main
// thread (also posted when a model's free limit runs out).
+ (NSString *)modelName;
// The model that describes songs and names playlists. On Gemini that's a
// lighter one (Flash-Lite first), so the best model's few free requests are
// kept for reading requests; otherwise the same as modelName.
+ (NSString *)bulkModelName;
// When Gemini's free limit is used up on every model the key can use, says
// until when, e.g. "Gemini's free limit is used up until 1:30 PM"; else nil.
+ (NSString *)limitNote;

// Claude model ID, e.g. claude-opus-5-5 (default), claude-sonnet-5-5, claude-haiku-5-5.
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
// The same for many small jobs (describing songs), on bulkModelName, low effort.
+ (NSDictionary *)bulkJSONWithSystem:(NSString *)system
                                user:(NSString *)user
                              schema:(NSDictionary *)schema
                               error:(NSError **)error;

// Title and one-sentence description for a finished playlist.
+ (NSDictionary *)nameForRequest:(NSString *)prompt
                         summary:(NSString *)summary
                          tracks:(NSArray<NSString *> *)tracks
                           error:(NSError **)error;

@end
