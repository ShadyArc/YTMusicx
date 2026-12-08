#import <Foundation/Foundation.h>
#import "YTMUInnerTube.h"

@interface YTMUAIPlaylistResult : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *playlistDescription;
@property (nonatomic, copy) NSArray<YTMUTrack *> *tracks;
@end

// Calls the Claude API (Messages endpoint) over plain HTTPS.
// The user's API key is kept in the Keychain.
@interface YTMUAIClient : NSObject

+ (NSString *)apiKey;
+ (void)setApiKey:(NSString *)key;

// Model ID, e.g. claude-opus-5-5 (default), claude-sonnet-5-5, claude-haiku-5-5.
+ (NSString *)model;
+ (void)setModel:(NSString *)model;
+ (NSArray<NSDictionary *> *)availableModels; // @{@"id", @"title"}

// Blocking: run off the main thread.
+ (YTMUAIPlaylistResult *)generatePlaylistForRequest:(NSString *)request
                                             library:(NSArray<YTMUTrack *> *)library
                                        tasteContext:(NSString *)tasteContext
                                               error:(NSError **)error;

// Rewrites the taste profile after new feedback. Returns the new profile text.
+ (NSString *)updatedProfileFrom:(NSString *)oldProfile
                        feedback:(NSString *)feedback
                           error:(NSError **)error;
@end
