#import "YTMUAIClient.h"
#import <Security/Security.h>

static NSString *const kKeychainService = @"com.ytmusicultimate.aiplaylist";
static NSString *const kClaudeAccount = @"anthropic-api-key";
static NSString *const kGeminiAccount = @"gemini-api-key";
static NSString *const kProviderDefaultsKey = @"YTMUAIPlaylistProvider";
static NSString *const kGeminiModelCacheKey = @"YTMUAIPlaylistGeminiModel";
static NSString *const kModelDefaultsKey = @"YTMUAIPlaylistModel";
static NSString *const kDefaultModel = @"claude-opus-5-5";

static NSError *AIError(NSString *message) {
    return [NSError errorWithDomain:@"YTMUAIClient" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation YTMUAIClient

#pragma mark - Settings

+ (NSDictionary *)keychainQuery:(NSString *)account {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: kKeychainService,
             (__bridge id)kSecAttrAccount: account};
}

+ (NSString *)keyFor:(NSString *)account {
    NSMutableDictionary *q = [[self keychainQuery:account] mutableCopy];
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &result) != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

+ (void)setKey:(NSString *)key for:(NSString *)account {
    SecItemDelete((__bridge CFDictionaryRef)[self keychainQuery:account]);
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!key.length) return;
    NSMutableDictionary *q = [[self keychainQuery:account] mutableCopy];
    q[(__bridge id)kSecValueData] = [key dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)q, NULL);
}

+ (NSString *)claudeKey { return [self keyFor:kClaudeAccount]; }
+ (NSString *)geminiKey { return [self keyFor:kGeminiAccount]; }

+ (void)setClaudeKey:(NSString *)key {
    [self setKey:key for:kClaudeAccount];
    if ([self claudeKey].length) [self setProvider:YTMUAIProviderClaude];
    else if ([[self provider] isEqualToString:YTMUAIProviderClaude]) [self setProvider:[self geminiKey].length ? YTMUAIProviderGemini : YTMUAIProviderDevice];
}

+ (void)setGeminiKey:(NSString *)key {
    [self setKey:key for:kGeminiAccount];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGeminiModelCacheKey];
    if ([self geminiKey].length) [self setProvider:YTMUAIProviderGemini];
    else if ([[self provider] isEqualToString:YTMUAIProviderGemini]) [self setProvider:[self claudeKey].length ? YTMUAIProviderClaude : YTMUAIProviderDevice];
}

+ (NSString *)provider {
    NSString *p = [[NSUserDefaults standardUserDefaults] stringForKey:kProviderDefaultsKey];
    if ([p isEqualToString:YTMUAIProviderGemini] && [self geminiKey].length) return p;
    if ([p isEqualToString:YTMUAIProviderClaude] && [self claudeKey].length) return p;
    return YTMUAIProviderDevice;
}

+ (void)setProvider:(NSString *)provider {
    [[NSUserDefaults standardUserDefaults] setObject:provider forKey:kProviderDefaultsKey];
}

+ (BOOL)isConfigured {
    return ![[self provider] isEqualToString:YTMUAIProviderDevice];
}

+ (NSString *)providerName {
    NSString *p = [self provider];
    return [p isEqualToString:YTMUAIProviderGemini] ? @"Gemini" : [p isEqualToString:YTMUAIProviderClaude] ? @"Claude" : @"your phone";
}

// "gemini-2.5-flash" -> "Gemini 2.5 Flash", "gemini-2.5-flash-lite-preview-09-2025" -> "Gemini 2.5 Flash-Lite (preview)".
static NSString *GeminiDisplayName(NSString *model) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    BOOL preview = NO;
    NSCharacterSet *notVersion = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet];
    for (NSString *p in [model.lowercaseString componentsSeparatedByString:@"-"]) {
        if (!p.length || [p isEqualToString:@"latest"]) continue;
        if ([p isEqualToString:@"preview"] || [p isEqualToString:@"exp"]) { preview = YES; break; } // dates follow
        BOOL number = [p rangeOfCharacterFromSet:notVersion].location == NSNotFound;
        if (number && words.count > 2) continue; // "-001" builds
        if ([p isEqualToString:@"lite"] && [words.lastObject isEqualToString:@"Flash"]) { words[words.count - 1] = @"Flash-Lite"; continue; }
        [words addObject:number ? p : p.capitalizedString];
    }
    NSString *name = [words componentsJoinedByString:@" "];
    if (!name.length) name = @"Gemini";
    return preview ? [name stringByAppendingString:@" (preview)"] : name;
}

// "claude-opus-5-5" -> "Claude Opus 5.5".
static NSString *ClaudeDisplayName(NSString *model) {
    NSMutableArray<NSString *> *words = [NSMutableArray array], *version = [NSMutableArray array];
    NSCharacterSet *notDigit = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    for (NSString *p in [model componentsSeparatedByString:@"-"]) {
        if (!p.length) continue;
        BOOL number = [p rangeOfCharacterFromSet:notDigit].location == NSNotFound;
        if (number) { if (p.length <= 2) [version addObject:p]; continue; } // dates like 20251001 left out
        [words addObject:p.capitalizedString];
    }
    if (version.count) [words addObject:[version componentsJoinedByString:@"."]];
    return words.count ? [words componentsJoinedByString:@" "] : @"Claude";
}

+ (NSString *)modelName {
    NSString *p = [self provider];
    if ([p isEqualToString:YTMUAIProviderClaude]) {
        NSString *m = [self model];
        for (NSDictionary *d in [self availableModels]) {
            if (![d[@"id"] isEqualToString:m]) continue;
            NSString *t = d[@"title"];
            NSRange r = [t rangeOfString:@" ("];
            return r.location != NSNotFound ? [t substringToIndex:r.location] : t;
        }
        return ClaudeDisplayName(m);
    }
    if ([p isEqualToString:YTMUAIProviderGemini]) {
        NSDictionary *cached = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiModelCacheKey];
        NSString *m = [cached[@"model"] isKindOfClass:[NSString class]] ? cached[@"model"] : nil;
        if (m.length) return GeminiDisplayName(m);
        // Not looked up yet: look it up once in the background (at most once a
        // minute, so an offline phone or a rejected key doesn't keep asking).
        static BOOL looking = NO;
        static NSTimeInterval lastTry = 0;
        BOOL start = NO;
        @synchronized (self) {
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (!looking && now - lastTry > 60) { looking = YES; lastTry = now; start = YES; }
        }
        if (start) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [self geminiModel];
                BOOL known = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiModelCacheKey][@"model"] length] > 0;
                @synchronized (self) { looking = NO; }
                if (known) dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAIModelDidChangeNotification object:nil];
                });
            });
        }
        return @"Gemini";
    }
    return @"your phone";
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
    NSString *key = [self claudeKey];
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
    NSString *provider = [self provider];
    if ([provider isEqualToString:YTMUAIProviderGemini])
        return [self geminiWithSystem:system user:user schema:schema error:error];
    if ([provider isEqualToString:YTMUAIProviderClaude])
        return [self sendWithSystem:@[@{@"type": @"text", @"text": system}] user:user schema:schema effort:effort error:error];
    if (error) *error = AIError(@"No AI service set up.");
    return nil;
}

#pragma mark - Gemini (free tier)

static id HTTPJSON(NSMutableURLRequest *req, NSInteger *status) {
    __block NSData *data = nil; __block NSInteger code = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 120;
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d;
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) code = ((NSHTTPURLResponse *)r).statusCode;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_SEC));
    if (status) *status = code;
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

// Picks the best "Flash" model the key can use, from Google's own model list,
// so this keeps working as Google renames and retires models. Cached a day.
+ (NSString *)geminiModel {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSDictionary *cached = [d dictionaryForKey:kGeminiModelCacheKey];
    if ([cached[@"model"] length] && [[NSDate date] timeIntervalSince1970] - [cached[@"at"] doubleValue] < 86400) return cached[@"model"];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://generativelanguage.googleapis.com/v1beta/models?pageSize=200"]];
    [req setValue:[self geminiKey] forHTTPHeaderField:@"x-goog-api-key"];
    NSDictionary *json = HTTPJSON(req, NULL);
    NSArray *models = [json isKindOfClass:[NSDictionary class]] && [json[@"models"] isKindOfClass:[NSArray class]] ? json[@"models"] : nil;
    // Couldn't list them (offline, or the key was refused): use the usual model
    // this time without remembering it, so the real one is shown once known.
    if (!models.count) return [cached[@"model"] length] ? cached[@"model"] : @"gemini-2.5-flash";
    NSString *best = nil; double bestScore = -1;
    for (NSDictionary *m in models) {
        if (![m isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [m[@"name"] isKindOfClass:[NSString class]] ? [m[@"name"] lowercaseString] : @"";
        if (![m[@"supportedGenerationMethods"] containsObject:@"generateContent"]) continue;
        if (![name containsString:@"gemini"] || ![name containsString:@"flash"]) continue;
        BOOL skip = NO;
        for (NSString *bad in @[@"image", @"tts", @"live", @"audio", @"embedding", @"8b", @"thinking", @"exp", @"vision"]) if ([name containsString:bad]) skip = YES;
        if (skip) continue;
        // Stable over preview (previews have tighter free limits and can vanish);
        // then the newest version; then full Flash over Flash-Lite.
        NSTextCheckingResult *v = [[NSRegularExpression regularExpressionWithPattern:@"gemini-(\\d+(?:\\.\\d+)?)" options:0 error:nil]
                                   firstMatchInString:name options:0 range:NSMakeRange(0, name.length)];
        double version = v ? [[name substringWithRange:[v rangeAtIndex:1]] doubleValue] : 0;
        double score = ([name containsString:@"preview"] ? 0 : 1000) + version * 10 + ([name containsString:@"lite"] ? 0 : 3);
        if (score > bestScore) { bestScore = score; best = [m[@"name"] stringByReplacingOccurrencesOfString:@"models/" withString:@""]; }
    }
    if (!best) best = @"gemini-2.5-flash";
    [d setObject:@{@"model": best, @"at": @([[NSDate date] timeIntervalSince1970])} forKey:kGeminiModelCacheKey];
    return best;
}

// Gemini's schema format: OpenAPI-style upper-case types, no additionalProperties.
static id GeminiSchema(id node) {
    if ([node isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id v in node) [out addObject:GeminiSchema(v)];
        return out;
    }
    if (![node isKindOfClass:[NSDictionary class]]) return node;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in node) {
        id v = node[k];
        if ([k isEqualToString:@"additionalProperties"]) continue;
        if ([k isEqualToString:@"type"] && [v isKindOfClass:[NSString class]]) out[k] = [v uppercaseString];
        else if ([k isEqualToString:@"properties"] && [v isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *props = [NSMutableDictionary dictionary];
            for (NSString *p in v) props[p] = GeminiSchema(v[p]);
            out[k] = props;
        } else out[k] = GeminiSchema(v);
    }
    return out;
}

+ (NSDictionary *)geminiWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema error:(NSError **)error {
    NSString *key = [self geminiKey];
    if (!key.length) { if (error) *error = AIError(@"No Gemini API key set."); return nil; }

    for (int attempt = 0; attempt < 3; attempt++) {
        BOOL withSchema = attempt == 0;
        NSString *sys = withSchema ? system : [NSString stringWithFormat:@"%@\n\nReply with only a JSON object matching this JSON Schema:\n%@", system,
            [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:schema options:0 error:nil] encoding:NSUTF8StringEncoding]];
        NSString *model = [self geminiModel];
        NSMutableDictionary *gen = [@{@"responseMimeType": @"application/json"} mutableCopy];
        if (withSchema) gen[@"responseSchema"] = GeminiSchema(schema);
        // 2.5 Flash thinks before every answer unless told not to; these are short
        // labelling jobs that don't need it, and the answer comes several times faster.
        if (withSchema && [model containsString:@"2.5-flash"]) gen[@"thinkingConfig"] = @{@"thinkingBudget": @0};
        NSDictionary *body = @{@"systemInstruction": @{@"parts": @[@{@"text": sys}]},
                               @"contents": @[@{@"role": @"user", @"parts": @[@{@"text": user}]}],
                               @"generationConfig": gen};

        NSString *url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent", model];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
        req.HTTPMethod = @"POST";
        req.timeoutInterval = 120;
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:key forHTTPHeaderField:@"x-goog-api-key"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

        NSInteger status = 0;
        NSDictionary *json = HTTPJSON(req, &status);
        if (status == 404) {
            // Model retired since we cached it: pick again.
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGeminiModelCacheKey];
            continue;
        }
        if (status == 400 && withSchema) continue; // schema not accepted: retry with the schema in the prompt
        if (status < 200 || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) {
            NSString *msg = [json isKindOfClass:[NSDictionary class]] ? json[@"error"][@"message"] : nil;
            if (status == 429) msg = @"Gemini's free limit is used up for now. Try again in a minute (or tomorrow if the daily limit is reached).";
            else if (status == 401 || status == 403) msg = @"Your Gemini API key was rejected. Check it in settings.";
            if (error) *error = AIError(msg ?: [NSString stringWithFormat:@"Gemini request failed (HTTP %ld).", (long)status]);
            return nil;
        }
        NSDictionary *cand = [json[@"candidates"] isKindOfClass:[NSArray class]] ? [json[@"candidates"] firstObject] : nil;
        NSMutableString *text = [NSMutableString string];
        for (NSDictionary *part in cand[@"content"][@"parts"]) {
            if ([part[@"thought"] boolValue]) continue;
            if ([part[@"text"] isKindOfClass:[NSString class]]) [text appendString:part[@"text"]];
        }
        // Tolerate a stray ```json fence.
        NSRange open = [text rangeOfString:@"{"], close = [text rangeOfString:@"}" options:NSBackwardsSearch];
        NSDictionary *result = nil;
        if (open.location != NSNotFound && close.location != NSNotFound && close.location > open.location) {
            NSString *body = [text substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
            result = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        }
        if ([result isKindOfClass:[NSDictionary class]]) return result;
        if (error) *error = AIError(@"Gemini's answer could not be read.");
        return nil;
    }
    if (error) *error = AIError(@"Gemini could not be reached.");
    return nil;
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

@end
