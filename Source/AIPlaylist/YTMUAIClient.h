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
+ (NSString *)providerName;             // the one that answers: "Gemini", "Claude" or "your phone"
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
// Why the AI isn't used right now, as a sentence to show: the saved key was
// refused (e.g. "Google says the Gemini key isn't valid. …"), or the free
// limit is used up on every model the key can use ("Gemini's free limit is
// used up until 1:30 PM, so your phone does it alone until then."). Nil when
// it's working.
+ (NSString *)whyNotWorking;
// Why a provider's saved key doesn't work, from the last time it was used
// (invalid, expired, refused, out of credit); nil when it works.
+ (NSString *)keyProblemFor:(NSString *)provider;

// When the active one can't answer (its free limit is used up, it's overloaded, its key is refused):
// the phone does it alone, or with this on the other one is asked, if it has a key.
+ (BOOL)otherTakesOver;                 // off unless they choose it
+ (void)setOtherTakesOver:(BOOL)on;
+ (NSString *)standIn;                  // the provider answering for the active one right now; nil when it answers itself

// Requests a provider answered today, counted on this phone. For Gemini a day ends when its free
// limit starts over (midnight in California).
+ (NSInteger)requestsTodayFor:(NSString *)provider;

// What the AI may do besides reading requests; both on unless they say no.
+ (BOOL)mayDescribeSongs;               // sends titles and artists
+ (void)setMayDescribeSongs:(BOOL)on;
+ (BOOL)mayNamePlaylists;               // sends some of the playlist's songs
+ (void)setMayNamePlaylists:(BOOL)on;
+ (BOOL)describesSongs;                 // an AI is set up, and it may
+ (BOOL)namesPlaylists;

// Checks a key with Google or Anthropic before it's saved: that it's valid and
// can really be used. Blocking: run off the main thread. Returns the models
// the key can use for Musicx AI, best first, as @{@"id", @"name"} (e.g. "Gemini
// 4 Hydrogen"), or nil with an error that says what's wrong, for the person.
// Doesn't save the key.
+ (NSArray<NSDictionary *> *)checkKey:(NSString *)key provider:(NSString *)provider error:(NSError **)error;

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
