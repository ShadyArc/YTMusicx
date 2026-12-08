#import "YTMUAIClient.h"
#import <Security/Security.h>

static NSString *const kKeychainService = @"com.ytmusicultimate.aiplaylist";
static NSString *const kKeychainAccount = @"anthropic-api-key";
static NSString *const kModelDefaultsKey = @"YTMUAIPlaylistModel";
static NSString *const kDefaultModel = @"claude-opus-5-5";

static NSError *AIError(NSString *message) {
    return [NSError errorWithDomain:@"YTMUAIClient" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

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
        if (error) *error = AIError(@"No Claude API key set.");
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

#pragma mark - Public helpers

+ (NSDictionary *)jsonWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema
                          effort:(NSString *)effort error:(NSError **)error {
    return [self sendWithSystem:@[@{@"type": @"text", @"text": system}] user:user schema:schema effort:effort error:error];
}

+ (NSDictionary *)nameForRequest:(NSString *)prompt summary:(NSString *)summary tracks:(NSArray<NSString *> *)tracks error:(NSError **)error {
    NSString *system = @"You name playlists. Given the request and some of the songs that were chosen, write a title of 2 to 5 words "
                       @"that captures the mood (evocative, not generic; no emoji, no quotes) and a description of one short sentence.";
    NSString *user = [NSString stringWithFormat:@"<request>%@</request>\n<parameters>%@</parameters>\n<songs>\n%@\n</songs>",
                      prompt, summary, [tracks componentsJoinedByString:@"\n"]];
    NSDictionary *schema = @{@"type": @"object",
                             @"properties": @{@"title": @{@"type": @"string"}, @"description": @{@"type": @"string"}},
                             @"required": @[@"title", @"description"], @"additionalProperties": @NO};
    return [self jsonWithSystem:system user:user schema:schema effort:@"low" error:error];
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
