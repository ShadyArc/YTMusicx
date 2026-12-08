#import "YTMUAIClient.h"
#import <Security/Security.h>

static NSString *const kKeychainService = @"com.ytmusicultimate.aiplaylist";
static NSString *const kKeychainAccount = @"anthropic-api-key";
static NSString *const kModelDefaultsKey = @"YTMUAIPlaylistModel";
static NSString *const kDefaultModel = @"claude-opus-5-5";
static const NSUInteger kMaxPlaylistTracks = 100;

static NSError *AIError(NSString *message) {
    return [NSError errorWithDomain:@"YTMUAIClient" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation YTMUAIPlaylistResult
@end

@implementation YTMUAIClient

#pragma mark - Settings

+ (NSDictionary *)keychainQuery {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: kKeychainService,
             (__bridge id)kSecAttrAccount: kKeychainAccount};
}

+ (NSString *)apiKey {
    NSMutableDictionary *q = [[self keychainQuery] mutableCopy];
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &result) != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

+ (void)setApiKey:(NSString *)key {
    SecItemDelete((__bridge CFDictionaryRef)[self keychainQuery]);
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!key.length) return;
    NSMutableDictionary *q = [[self keychainQuery] mutableCopy];
    q[(__bridge id)kSecValueData] = [key dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)q, NULL);
}

+ (NSArray<NSDictionary *> *)availableModels {
    return @[@{@"id": @"claude-opus-5-5",   @"title": @"Claude Opus 5.5 (best picks)"},
             @{@"id": @"claude-sonnet-5-5", @"title": @"Claude Sonnet 5.5 (faster, cheaper)"},
             @{@"id": @"claude-haiku-5-5",  @"title": @"Claude Haiku 5.5 (fastest, cheapest)"}];
}

+ (NSString *)model {
    NSString *m = [[NSUserDefaults standardUserDefaults] stringForKey:kModelDefaultsKey];
    return m.length ? m : kDefaultModel;
}

+ (void)setModel:(NSString *)model {
    [[NSUserDefaults standardUserDefaults] setObject:model forKey:kModelDefaultsKey];
}

#pragma mark - Messages API

// Sends one Messages request and returns the parsed JSON object the model wrote
// (the request always asks for structured JSON output).
+ (NSDictionary *)sendWithSystem:(NSArray *)system user:(NSString *)user schema:(NSDictionary *)schema
                          effort:(NSString *)effort error:(NSError **)error {
    NSString *key = [self apiKey];
    if (!key.length) {
        if (error) *error = AIError(@"Add your Claude API key first (gear button, top right).");
        return nil;
    }
    NSString *model = [self model];
    // Haiku has no server-side refusal fallback; the others route a declined
    // request to a suitable model automatically.
    BOOL useFallbacks = ![model hasPrefix:@"claude-haiku"];

    NSMutableDictionary *body = [@{
        @"model": model,
        @"max_tokens": @16000,
        @"system": system,
        @"messages": @[@{@"role": @"user", @"content": user}],
        @"output_config": @{@"effort": effort,
                            @"format": @{@"type": @"json_schema", @"schema": schema}}
    } mutableCopy];
    if (useFallbacks) body[@"fallbacks"] = @"default";

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 180;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:key forHTTPHeaderField:@"x-api-key"];
    [req setValue:@"2026-10-21" forHTTPHeaderField:@"anthropic-version"];
    if (useFallbacks) [req setValue:@"server-side-fallback-2026-07-01" forHTTPHeaderField:@"anthropic-beta"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

    __block NSData *data = nil;
    __block NSHTTPURLResponse *http = nil;
    __block NSError *netError = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 180;
    cfg.timeoutIntervalForResource = 240;
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; netError = e;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) http = (NSHTTPURLResponse *)r;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);

    if (netError || !data) {
        if (error) *error = netError ?: AIError(@"No answer from Claude.");
        return nil;
    }
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:[NSDictionary class]]) {
        if (error) *error = AIError([NSString stringWithFormat:@"Unexpected answer from Claude (HTTP %ld).", (long)http.statusCode]);
        return nil;
    }
    if (http.statusCode < 200 || http.statusCode >= 300) {
        NSString *msg = json[@"error"][@"message"] ?: @"unknown error";
        if (http.statusCode == 401) msg = @"Your Claude API key was rejected. Check it in settings.";
        else if (http.statusCode == 429) msg = @"Claude is rate limiting this key. Wait a minute and try again.";
        else if (http.statusCode == 529) msg = @"Claude is overloaded right now. Try again shortly.";
        if (error) *error = AIError(msg);
        return nil;
    }

    NSString *stopReason = json[@"stop_reason"];
    if ([stopReason isEqualToString:@"refusal"]) {
        if (error) *error = AIError(@"Claude declined this request. Try rewording it.");
        return nil;
    }
    if ([stopReason isEqualToString:@"max_tokens"]) {
        if (error) *error = AIError(@"Claude's answer was cut off. Try asking for fewer songs.");
        return nil;
    }

    NSString *text = nil;
    for (NSDictionary *block in json[@"content"]) {
        if ([block isKindOfClass:[NSDictionary class]] && [block[@"type"] isEqualToString:@"text"])
            text = block[@"text"];
    }
    NSDictionary *result = text ? [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    if (![result isKindOfClass:[NSDictionary class]]) {
        if (error) *error = AIError(@"Claude's answer could not be read. Try again.");
        return nil;
    }
    return result;
}

#pragma mark - Playlist generation

static NSString *const kSystemPrompt =
    @"You build playlists inside a YouTube Music app. The user describes what they want "
    @"(a mood, an activity, a genre, a language, an era) and you choose songs from their own "
    @"library, listed in <library>. Each line is: index | title | artist and album info | source, "
    @"where source is \"liked\" (their Liked Songs) or \"history\" (recently played).\n\n"
    @"How to choose:\n"
    @"- Use only songs from the library, referenced by index. Never invent songs.\n"
    @"- If the request names a source (\"from my liked songs\", \"from my history\"), use only that source.\n"
    @"- Judge mood, energy, genre and language from what you know about each song and artist. "
    @"Leave out songs you are unsure fit; a shorter playlist that fits beats a longer one that does not.\n"
    @"- Aim for about 25 songs unless the request asks for a number (at most 100).\n"
    @"- Order the songs so the playlist flows (energy and key changes that make sense together).\n"
    @"- Use <taste_profile> and <recent_requests> to personalize: favour what the user liked, "
    @"and avoid songs and styles they removed or disliked for similar requests.\n"
    @"- Name the playlist in 2 to 5 words, and write a one-sentence description.\n"
    @"If nothing in the library fits, return an empty list and say why in the description.";

+ (YTMUAIPlaylistResult *)generatePlaylistForRequest:(NSString *)request library:(NSArray<YTMUTrack *> *)library
                                        tasteContext:(NSString *)tasteContext error:(NSError **)error {
    NSMutableString *lib = [NSMutableString stringWithString:@"<library>\n"];
    [library enumerateObjectsUsingBlock:^(YTMUTrack *t, NSUInteger i, BOOL *stop) {
        [lib appendFormat:@"%lu | %@ | %@ | %@\n", (unsigned long)i, t.title ?: @"", t.artist ?: @"", t.source ?: @""];
    }];
    [lib appendString:@"</library>"];

    // The library is the large, stable part: cache it so follow-up requests
    // in the same session are cheaper and faster.
    NSArray *system = @[@{@"type": @"text", @"text": kSystemPrompt},
                        @{@"type": @"text", @"text": lib, @"cache_control": @{@"type": @"ephemeral"}}];

    NSString *user = [NSString stringWithFormat:@"%@\n<request>\n%@\n</request>", tasteContext ?: @"", request];

    NSDictionary *schema = @{
        @"type": @"object",
        @"properties": @{
            @"name": @{@"type": @"string"},
            @"description": @{@"type": @"string"},
            @"track_indices": @{@"type": @"array", @"items": @{@"type": @"integer"}}
        },
        @"required": @[@"name", @"description", @"track_indices"],
        @"additionalProperties": @NO
    };

    NSDictionary *out = [self sendWithSystem:system user:user schema:schema effort:@"medium" error:error];
    if (!out) return nil;

    NSMutableArray<YTMUTrack *> *tracks = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id idx in out[@"track_indices"]) {
        if (![idx isKindOfClass:[NSNumber class]]) continue;
        NSInteger i = [idx integerValue];
        if (i < 0 || i >= (NSInteger)library.count) continue;
        YTMUTrack *t = library[i];
        if ([seen containsObject:t.videoId]) continue;
        [seen addObject:t.videoId];
        [tracks addObject:t];
        if (tracks.count >= kMaxPlaylistTracks) break;
    }

    YTMUAIPlaylistResult *result = [YTMUAIPlaylistResult new];
    result.name = [out[@"name"] isKindOfClass:[NSString class]] && [out[@"name"] length] ? out[@"name"] : @"AI Playlist";
    result.playlistDescription = [out[@"description"] isKindOfClass:[NSString class]] ? out[@"description"] : @"";
    result.tracks = tracks;
    return result;
}

#pragma mark - Learning

+ (NSString *)updatedProfileFrom:(NSString *)oldProfile feedback:(NSString *)feedback error:(NSError **)error {
    NSArray *system = @[@{@"type": @"text", @"text":
        @"You maintain a short profile of one person's music taste for a playlist assistant. "
        @"You get the current profile and new feedback from one playlist request: what they asked for, "
        @"which suggested songs they kept and removed, their rating and any note. Rewrite the profile to "
        @"include what the feedback teaches. Keep lasting preferences (genres, artists, languages, energy, "
        @"songs to avoid) and drop guesses the feedback contradicts. Write plain sentences, at most 150 words. "
        @"Do not record anything that is not about music taste."}];
    NSString *user = [NSString stringWithFormat:@"<current_profile>\n%@\n</current_profile>\n<feedback>\n%@\n</feedback>",
                      oldProfile.length ? oldProfile : @"(empty)", feedback];
    NSDictionary *schema = @{@"type": @"object",
                             @"properties": @{@"profile": @{@"type": @"string"}},
                             @"required": @[@"profile"],
                             @"additionalProperties": @NO};
    NSDictionary *out = [self sendWithSystem:system user:user schema:schema effort:@"low" error:error];
    NSString *profile = out[@"profile"];
    return [profile isKindOfClass:[NSString class]] ? profile : nil;
}

@end
