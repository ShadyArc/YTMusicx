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
// The model in use, e.g. "Gemini 2.5 Flash" (the newest Flash model the Gemini
// key can use, as Google lists them) or "Claude Opus 5.5". Never waits: until
// the Gemini model has been looked up it says "Gemini" and looks it up in the
// background, then posts YTMUAIModelDidChangeNotification on the main thread.
+ (NSString *)modelName;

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

// Title and one-sentence description for a finished playlist.
+ (NSDictionary *)nameForRequest:(NSString *)prompt
                         summary:(NSString *)summary
                          tracks:(NSArray<NSString *> *)tracks
                           error:(NSError **)error;

@end
