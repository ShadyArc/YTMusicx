#import "YTMUAIClient.h"
#import <Security/Security.h>

static NSString *const kKeychainService = @"com.ytmusicultimate.aiplaylist";
static NSString *const kClaudeAccount = @"anthropic-api-key";
static NSString *const kGeminiAccount = @"gemini-api-key";
static NSString *const kProviderDefaultsKey = @"YTMUAIPlaylistProvider";
static NSString *const kGeminiModelCacheKey = @"YTMUAIPlaylistGeminiModel";   // @{@"models": best first, @"at": when listed}
static NSString *const kGeminiLimitsKey = @"YTMUAIPlaylistGeminiLimits";      // model -> when its free limit is back
static NSString *const kGeminiThinkingKey = @"YTMUAIPlaylistGeminiThinking";  // model -> thinking settings it refused
static NSString *const kKeyProblemsKey = @"YTMUAIPlaylistKeyProblems";         // provider -> why its saved key doesn't work
static NSString *const kRequestsKey = @"YTMUAIPlaylistRequests";              // provider -> @{@"n", @"until": when the day is over there}
static NSString *const kOtherTakesOverKey = @"YTMUAIPlaylistOtherTakesOver";
static NSString *const kNoSongsKey = @"YTMUAIPlaylistNoSongs";                // the AI may not describe songs
static NSString *const kNoNamesKey = @"YTMUAIPlaylistNoNames";                // nor name playlists
static NSString *const kAnthropicVersion = @"2026-10-21";
static NSString *const kModelDefaultsKey = @"YTMUAIPlaylistModel";
static NSString *const kDefaultModel = @"claude-opus-5-5";

static NSError *AIError(NSString *message) {
    return [NSError errorWithDomain:@"YTMUAIClient" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSTimeInterval Now(void) { return [[NSDate date] timeIntervalSince1970]; }

// modelName's background lookup of the Gemini models (guarded by the class).
static BOOL gLookingUpModels = NO;
static NSTimeInterval gLastModelLookup = 0;

// The models of the Gemini key checked last, so saving that key doesn't list them again.
static NSString *gCheckedGeminiKey = nil;
static NSArray<NSString *> *gCheckedGeminiModels = nil;

static NSString *Sentence(NSString *text) {
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [text hasSuffix:@"."] || [text hasSuffix:@"!"] || [text hasSuffix:@"?"] ? text : [text stringByAppendingString:@"."];
}

// The message in an error answer from Google or Anthropic (both use {"error": {"message": …}}).
static NSString *ErrorMessage(id json) {
    id err = [json isKindOfClass:[NSDictionary class]] ? json[@"error"] : nil;
    id msg = [err isKindOfClass:[NSDictionary class]] ? err[@"message"] : nil;
    return [msg isKindOfClass:[NSString class]] && [msg length] ? msg : nil;
}

// Why Google refused a key, for the person; nil when the answer isn't about the key.
static NSString *GeminiKeyRejection(NSInteger status, id json) {
    NSString *msg = ErrorMessage(json);
    id err = [json isKindOfClass:[NSDictionary class]] ? json[@"error"] : nil;
    id state = [err isKindOfClass:[NSDictionary class]] ? err[@"status"] : nil;
    if (status == 400 && [msg containsString:@"API key"])
        return [msg.lowercaseString containsString:@"expired"]
            ? @"Google says the Gemini key has expired. Make a new one at aistudio.google.com."
            : @"Google says the Gemini key isn't valid. Copy it again from aistudio.google.com (it starts with “AIza”).";
    if (status == 401 || status == 403)
        return msg ? Sentence([NSString stringWithFormat:@"Google refused the Gemini key: %@", msg]) : @"Google refused the Gemini key.";
    if (status == 400 && [state isEqual:@"FAILED_PRECONDITION"]) // e.g. not offered where you are
        return Sentence([NSString stringWithFormat:@"Google doesn't allow the Gemini key to be used here: %@", msg ?: @"no reason given"]);
    return nil;
}

// Why Anthropic refused a key, for the person; nil when the answer isn't about the key.
static NSString *ClaudeKeyRejection(NSInteger status, id json) {
    NSString *msg = ErrorMessage(json);
    if (status == 401) return @"Anthropic says the Claude key isn't valid. Copy it again from console.anthropic.com (it starts with “sk-ant-”).";
    if (status == 402) return Sentence([NSString stringWithFormat:@"Anthropic says the Claude key's account has a billing problem: %@", msg ?: @"check Plans & Billing at console.anthropic.com"]);
    if (status == 403) return msg ? Sentence([NSString stringWithFormat:@"Anthropic refused the Claude key: %@", msg]) : @"Anthropic refused the Claude key.";
    if (status == 400 && [msg.lowercaseString containsString:@"credit balance"]) return Sentence(msg);
    return nil;
}

// For describing songs (many small requests): Flash-Lite first (fast, and it
// usually has the most free requests), and never the best model when there are
// others, so its few free requests are kept for reading what you ask.
static NSArray<NSString *> *GeminiBulkOrder(NSArray<NSString *> *best) {
    if (best.count < 2) return best;
    NSMutableArray<NSString *> *lite = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSString *m in [best subarrayWithRange:NSMakeRange(1, best.count - 1)])
        [([m containsString:@"lite"] ? lite : rest) addObject:m];
    return [lite arrayByAddingObjectsFromArray:rest];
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
    [self setKeyProblem:nil for:YTMUAIProviderClaude];
    if ([self claudeKey].length) [self setProvider:YTMUAIProviderClaude];
    else if ([[self provider] isEqualToString:YTMUAIProviderClaude]) [self setProvider:[self geminiKey].length ? YTMUAIProviderGemini : YTMUAIProviderDevice];
}

+ (void)setGeminiKey:(NSString *)key {
    [self setKey:key for:kGeminiAccount];
    // Another key can mean other models and fresh free limits.
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:kGeminiModelCacheKey];
    [d removeObjectForKey:kGeminiLimitsKey];
    [self setKeyProblem:nil for:YTMUAIProviderGemini];
    NSString *saved = [self geminiKey];
    @synchronized (self) {
        gLastModelLookup = 0; // look the new key's models up right away
        // Just checked: keep the models the check found.
        if (saved.length && [saved isEqualToString:gCheckedGeminiKey] && gCheckedGeminiModels.count)
            [d setObject:@{@"models": gCheckedGeminiModels, @"at": @(Now())} forKey:kGeminiModelCacheKey];
    }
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

+ (NSString *)keyProblemFor:(NSString *)provider {
    if (!provider.length) return nil;
    id why = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kKeyProblemsKey][provider];
    return [why isKindOfClass:[NSString class]] && [why length] ? why : nil;
}

// Remembers (or with nil forgets) why a provider's saved key doesn't work, and
// tells the screens when that changes.
+ (void)setKeyProblem:(NSString *)why for:(NSString *)provider {
    @synchronized (self) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *all = [[d dictionaryForKey:kKeyProblemsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
        id known = all[provider];
        if ((!why && !known) || [known isEqual:why]) return; // unchanged
        if (why) all[provider] = why; else [all removeObjectForKey:provider];
        [d setObject:all forKey:kKeyProblemsKey];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAIModelDidChangeNotification object:nil];
    });
}

#pragma mark - What it may do, and who stands in

static BOOL Flag(NSString *key) { return [[NSUserDefaults standardUserDefaults] boolForKey:key]; }
static void SetFlag(NSString *key, BOOL on) {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:key];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAIModelDidChangeNotification object:nil];
    });
}

+ (BOOL)mayDescribeSongs { return !Flag(kNoSongsKey); }
+ (void)setMayDescribeSongs:(BOOL)on { SetFlag(kNoSongsKey, !on); }
+ (BOOL)mayNamePlaylists { return !Flag(kNoNamesKey); }
+ (void)setMayNamePlaylists:(BOOL)on { SetFlag(kNoNamesKey, !on); }
+ (BOOL)describesSongs { return [self isConfigured] && [self mayDescribeSongs]; }
+ (BOOL)namesPlaylists { return [self isConfigured] && [self mayNamePlaylists]; }
+ (BOOL)otherTakesOver { return Flag(kOtherTakesOverKey); }
+ (void)setOtherTakesOver:(BOOL)on { SetFlag(kOtherTakesOverKey, on); }

// The other one, when they want it to take over and its key works.
+ (NSString *)other {
    NSString *p = [self provider];
    if (![self otherTakesOver] || [p isEqualToString:YTMUAIProviderDevice]) return nil;
    BOOL gemini = [p isEqualToString:YTMUAIProviderGemini];
    NSString *other = gemini ? YTMUAIProviderClaude : YTMUAIProviderGemini;
    return (gemini ? [self claudeKey] : [self geminiKey]).length && ![self keyProblemFor:other] ? other : nil;
}

+ (NSString *)standIn {
    NSString *p = [self provider], *other = [self other];
    if (!other || (![self keyProblemFor:p] && ![self limitNote])) return nil;
    return [other isEqualToString:YTMUAIProviderGemini] && [self geminiLimitNote] ? nil : other;
}

static NSTimeInterval NextMidnightInCalifornia(void);
static NSTimeInterval NextMidnight(void) {
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *day = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
    day.day += 1;
    NSDate *midnight = [cal dateFromComponents:day];
    return midnight ? midnight.timeIntervalSince1970 : Now() + 86400;
}

+ (NSInteger)requestsTodayFor:(NSString *)provider {
    NSDictionary *used = provider ? [[NSUserDefaults standardUserDefaults] dictionaryForKey:kRequestsKey][provider] : nil;
    return [used isKindOfClass:[NSDictionary class]] && [used[@"until"] doubleValue] > Now() ? [used[@"n"] integerValue] : 0;
}

+ (void)countRequestTo:(NSString *)provider {
    @synchronized (self) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *all = [[d dictionaryForKey:kRequestsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
        NSInteger n = [self requestsTodayFor:provider];
        NSTimeInterval until = n ? [all[provider][@"until"] doubleValue] : [provider isEqualToString:YTMUAIProviderGemini] ? NextMidnightInCalifornia() : NextMidnight();
        all[provider] = @{@"n": @(n + 1), @"until": @(until)};
        [d setObject:all forKey:kRequestsKey];
    }
}

+ (NSString *)whyNotWorking {
    if ([self standIn]) return nil; // the other one answers
    NSString *p = [self provider];
    if ([p isEqualToString:YTMUAIProviderDevice]) return nil;
    NSString *problem = [self keyProblemFor:p];
    if (problem) return [problem stringByAppendingString:@" Until then, your phone does it alone."];
    NSString *limit = [self limitNote];
    return limit ? [limit stringByAppendingString:@", so your phone does it alone until then."] : nil;
}

+ (NSString *)providerName {
    NSString *p = [self standIn] ?: [self provider];
    return [p isEqualToString:YTMUAIProviderGemini] ? @"Gemini" : [p isEqualToString:YTMUAIProviderClaude] ? @"Claude" : @"your phone";
}

// "gemini-4-hydrogen" -> "Gemini 4 Hydrogen", "gemini-3.5-flash-lite-preview-09-2026" -> "Gemini 3.5 Flash-Lite (preview)".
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
    NSString *p = [self standIn] ?: [self provider];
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
        NSArray<NSString *> *models = [self knownGeminiModels];
        if (models.count) return GeminiDisplayName([self geminiModelFrom:models] ?: models.firstObject);
        // Not looked up yet: look it up once in the background (at most once a
        // minute, so an offline phone or a rejected key doesn't keep asking).
        BOOL start = NO;
        @synchronized (self) {
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (!gLookingUpModels && now - gLastModelLookup > 60) { gLookingUpModels = YES; gLastModelLookup = now; start = YES; }
        }
        if (start) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [self geminiModels]; // posts YTMUAIModelDidChangeNotification once they're known
                @synchronized (self) { gLookingUpModels = NO; }
            });
        }
        return @"Gemini";
    }
    return @"your phone";
}

+ (NSString *)bulkModelName {
    NSArray<NSString *> *models = [([self standIn] ?: [self provider]) isEqualToString:YTMUAIProviderGemini] ? [self knownGeminiModels] : nil;
    if (!models.count) return [self modelName];
    NSArray<NSString *> *bulk = GeminiBulkOrder(models);
    return GeminiDisplayName([self geminiModelFrom:bulk] ?: bulk.firstObject);
}

+ (NSString *)limitNote {
    return [[self provider] isEqualToString:YTMUAIProviderGemini] ? [self geminiLimitNote] : nil; // (only with a key)
}

+ (NSString *)geminiLimitNote {
    NSArray<NSString *> *models = [self knownGeminiModels];
    if (!models.count) return nil;
    NSDictionary *limits = [self geminiLimits];
    NSTimeInterval now = Now(), soonest = DBL_MAX;
    for (NSString *m in models) {
        NSTimeInterval back = [limits[m] doubleValue];
        if (back <= now) return nil; // this one still has free requests
        soonest = MIN(soonest, back);
    }
    if (soonest - now < 120) return @"Gemini's free limit is used up for the next minute";
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:soonest];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterNoStyle;
    f.timeStyle = NSDateFormatterShortStyle;
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSCalendarUnit units = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay;
    NSDateComponents *a = [cal components:units fromDate:date], *b = [cal components:units fromDate:[NSDate date]];
    BOOL today = a.year == b.year && a.month == b.month && a.day == b.day;
    return [NSString stringWithFormat:@"Gemini's free limit is used up until %@%@", today ? @"" : @"tomorrow ", [f stringFromDate:date]];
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
    [req setValue:kAnthropicVersion forHTTPHeaderField:@"anthropic-version"];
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
        NSString *msg = ErrorMessage(json) ?: @"unknown error";
        NSString *rejection = ClaudeKeyRejection(http.statusCode, json);
        if (rejection) { [self setKeyProblem:rejection for:YTMUAIProviderClaude]; msg = rejection; }
        else if (http.statusCode == 429) msg = @"Claude is rate limiting this key. Wait a minute and try again.";
        else if (http.statusCode == 529) msg = @"Claude is overloaded right now. Try again shortly.";
        if (error) *error = AIError(msg);
        return nil;
    }
    [self setKeyProblem:nil for:YTMUAIProviderClaude];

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

// One provider's answer, counted.
+ (NSDictionary *)ask:(NSString *)provider system:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema
               effort:(NSString *)effort bulk:(BOOL)bulk error:(NSError **)error {
    NSDictionary *out = [provider isEqualToString:YTMUAIProviderGemini]
        ? [self geminiWithSystem:system user:user schema:schema bulk:bulk error:error]
        : [self sendWithSystem:@[@{@"type": @"text", @"text": system}] user:user schema:schema effort:effort error:error];
    if (out) [self countRequestTo:provider];
    return out;
}

+ (NSDictionary *)askWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema
                         effort:(NSString *)effort bulk:(BOOL)bulk error:(NSError **)error {
    NSString *provider = [self provider];
    if ([provider isEqualToString:YTMUAIProviderDevice]) {
        if (error) *error = AIError(@"No AI service set up.");
        return nil;
    }
    NSString *standIn = [self standIn];
    NSError *why = nil;
    NSDictionary *out = [self ask:standIn ?: provider system:system user:user schema:schema effort:effort bulk:bulk error:&why];
    // It couldn't after all: the other one, unless it was the other one, or there's no connection.
    NSString *other = out || standIn || [why.domain isEqualToString:NSURLErrorDomain] ? nil : [self other];
    if (other) out = [self ask:other system:system user:user schema:schema effort:effort bulk:bulk error:nil];
    if (!out && error) *error = why;
    return out;
}

+ (NSDictionary *)jsonWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema
                          effort:(NSString *)effort error:(NSError **)error {
    return [self askWithSystem:system user:user schema:schema effort:effort bulk:NO error:error];
}

+ (NSDictionary *)bulkJSONWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema error:(NSError **)error {
    return [self askWithSystem:system user:user schema:schema effort:@"low" bulk:YES error:error];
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

// Where a model comes in the list (higher is better; below 0 = not suited, e.g.
// image, speech or live-audio models): stable before preview (previews have
// tighter free limits and can vanish), then Gemini 4 Hydrogen (free and fast),
// then the newest version, then full Flash before Flash-Lite.
static double GeminiRank(NSString *name) {
    BOOL hydrogen = [name containsString:@"hydrogen"];
    if (![name hasPrefix:@"gemini-"] || (!hydrogen && ![name containsString:@"flash"])) return -1;
    for (NSString *bad in @[@"image", @"tts", @"live", @"audio", @"embedding", @"8b", @"thinking", @"exp", @"vision", @"latest", @"computer", @"robotics"])
        if ([name containsString:bad]) return -1;
    NSTextCheckingResult *v = [[NSRegularExpression regularExpressionWithPattern:@"gemini-(\\d+(?:\\.\\d+)?)" options:0 error:nil]
                               firstMatchInString:name options:0 range:NSMakeRange(0, name.length)];
    double version = v ? [[name substringWithRange:[v rangeAtIndex:1]] doubleValue] : 0;
    return ([name containsString:@"preview"] ? 0 : 10000) + (hydrogen ? 1000 : 0) + version * 10 + ([name containsString:@"lite"] ? 0 : 3);
}

+ (NSArray<NSString *> *)knownGeminiModels {
    NSDictionary *cached = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiModelCacheKey];
    NSArray *models = [cached[@"models"] isKindOfClass:[NSArray class]] ? cached[@"models"] : nil;
    return models.count ? models : nil;
}

// The models a key can use, best first, from Google's own list (so this keeps
// working as Google adds and retires models). Nil when they couldn't be listed:
// *problem says why, for the person, and *rejected is set when it's because of
// the key (not the connection).
+ (NSArray<NSString *> *)listGeminiModelsWithKey:(NSString *)key problem:(NSString **)problem rejected:(BOOL *)rejected {
    if (rejected) *rejected = NO;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"]];
    req.timeoutInterval = 30;
    [req setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    NSInteger status = 0;
    id json = HTTPJSON(req, &status);
    NSArray *models = [json isKindOfClass:[NSDictionary class]] && [json[@"models"] isKindOfClass:[NSArray class]] ? json[@"models"] : nil;
    if (!models) {
        NSString *why = GeminiKeyRejection(status, json);
        if (rejected) *rejected = why != nil;
        if (problem) *problem = why ?: status
            ? [NSString stringWithFormat:@"Google couldn't list the key's models (error %ld). Try again in a little while.", (long)status]
            : @"Couldn't reach Google. Check your internet connection and try again.";
        return nil;
    }
    NSMutableArray<NSDictionary *> *ranked = [NSMutableArray array];
    for (NSDictionary *m in models) {
        if (![m isKindOfClass:[NSDictionary class]] || ![m[@"name"] isKindOfClass:[NSString class]]) continue;
        NSArray *methods = [m[@"supportedGenerationMethods"] isKindOfClass:[NSArray class]] ? m[@"supportedGenerationMethods"] : nil;
        if (![methods containsObject:@"generateContent"]) continue;
        NSString *name = [[m[@"name"] lowercaseString] stringByReplacingOccurrencesOfString:@"models/" withString:@""];
        double rank = GeminiRank(name);
        if (rank >= 0) [ranked addObject:@{@"name": name, @"rank": @(rank)}];
    }
    [ranked sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"rank"] compare:a[@"rank"]];
    }];
    NSMutableArray<NSString *> *best = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary *r in ranked) {
        NSString *shown = GeminiDisplayName(r[@"name"]);
        if ([seen containsObject:shown]) continue; // the same model under a second name
        [seen addObject:shown];
        [best addObject:r[@"name"]];
        if (best.count == 8) break;
    }
    if (!best.count) {
        if (rejected) *rejected = YES;
        if (problem) *problem = @"The Gemini key works, but it can't use any of the models Musicx AI needs (Gemini Hydrogen or Flash).";
        return nil;
    }
    return best;
}

// The saved key's models, best first. Cached a day.
+ (NSArray<NSString *> *)geminiModels {
    NSArray<NSString *> *known = [self knownGeminiModels];
    NSDictionary *cached = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiModelCacheKey];
    if (known && Now() - [cached[@"at"] doubleValue] < 86400) return known;

    NSString *problem = nil;
    BOOL rejected = NO;
    NSArray<NSString *> *best = [self listGeminiModelsWithKey:[self geminiKey] problem:&problem rejected:&rejected];
    if (rejected) [self setKeyProblem:problem for:YTMUAIProviderGemini];
    // Couldn't list them (offline, or the key was refused): use what was known,
    // or the usual models, this time only, so the real ones are shown once known.
    if (!best) return known ?: @[@"gemini-4-hydrogen", @"gemini-flash-latest"];
    [self setKeyProblem:nil for:YTMUAIProviderGemini];
    [[NSUserDefaults standardUserDefaults] setObject:@{@"models": best, @"at": @(Now())} forKey:kGeminiModelCacheKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAIModelDidChangeNotification object:nil];
    });
    return best;
}

// Google's free tier gives each model a few requests a minute and a few a day
// (the day ends at midnight in California). When a model's are used up, the
// next model takes over until they're back.
+ (NSDictionary *)geminiLimits {
    NSDictionary *limits = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiLimitsKey];
    return limits ?: @{};
}

// The first model in the list whose free limit isn't used up; nil when none.
+ (NSString *)geminiModelFrom:(NSArray<NSString *> *)models {
    NSDictionary *limits = [self geminiLimits];
    NSTimeInterval now = Now();
    for (NSString *m in models) if ([limits[m] doubleValue] <= now) return m;
    return nil;
}

+ (void)geminiModel:(NSString *)model isBackAt:(NSTimeInterval)back {
    @synchronized (self) {
        NSMutableDictionary *limits = [NSMutableDictionary dictionary];
        NSTimeInterval now = Now();
        [[self geminiLimits] enumerateKeysAndObjectsUsingBlock:^(id m, id t, BOOL *stop) {
            if ([t respondsToSelector:@selector(doubleValue)] && [t doubleValue] > now) limits[m] = t; // drop the ones that are back
        }];
        limits[model] = @(MAX(back, [limits[model] doubleValue]));
        [[NSUserDefaults standardUserDefaults] setObject:limits forKey:kGeminiLimitsKey];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUAIModelDidChangeNotification object:nil];
    });
}

static NSTimeInterval NextMidnightInCalifornia(void) {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone timeZoneWithName:@"America/Los_Angeles"] ?: [NSTimeZone timeZoneForSecondsFromGMT:-8 * 3600];
    NSDateComponents *day = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
    day.day += 1;
    NSDate *midnight = [cal dateFromComponents:day];
    return midnight ? midnight.timeIntervalSince1970 : Now() + 3600;
}

// What a "too many requests" answer says: whether a daily limit is used up,
// whether the key gets no free requests on that model at all ("limit: 0"), and
// how long Google says to wait.
static void GeminiLimitInfo(id json, BOOL *daily, BOOL *none, double *wait) {
    *daily = NO; *none = NO; *wait = 0;
    NSDictionary *err = [json isKindOfClass:[NSDictionary class]] && [json[@"error"] isKindOfClass:[NSDictionary class]] ? json[@"error"] : nil;
    NSArray *details = [err[@"details"] isKindOfClass:[NSArray class]] ? err[@"details"] : nil;
    for (NSDictionary *detail in details) {
        if (![detail isKindOfClass:[NSDictionary class]]) continue;
        if ([detail[@"retryDelay"] isKindOfClass:[NSString class]]) *wait = [detail[@"retryDelay"] doubleValue]; // "31s"
        NSArray *violations = [detail[@"violations"] isKindOfClass:[NSArray class]] ? detail[@"violations"] : nil;
        for (NSDictionary *v in violations) {
            if (![v isKindOfClass:[NSDictionary class]]) continue;
            NSString *quota = [v[@"quotaId"] isKindOfClass:[NSString class]] ? v[@"quotaId"] : @""; // "GenerateRequestsPerDayPerProjectPerModel-FreeTier"
            if ([quota containsString:@"PerDay"]) *daily = YES;
            if ([[v[@"quotaValue"] description] isEqualToString:@"0"]) *none = YES;
        }
    }
}

// When a model that answered "too many requests" can be asked again: after the
// daily reset when its daily limit is used up (or it has no free requests at
// all), otherwise after the wait Google gives (a minute when it gives none).
static NSTimeInterval GeminiBackAt(id json) {
    BOOL daily, none;
    double wait;
    GeminiLimitInfo(json, &daily, &none, &wait);
    if (daily || none) return NextMidnightInCalifornia();
    return Now() + (wait > 0 ? MIN(wait, 3600) + 1 : 60);
}

static NSMutableURLRequest *GeminiRequest(NSString *key, NSString *model, NSDictionary *body) {
    NSString *url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent", model];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 120;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    return req;
}

// Gemini models think before they answer unless told not to. These are short
// jobs, so each model is asked to think as little as it allows: answers come
// several times faster. A setting a model refuses is not sent to it again.
static NSArray<NSDictionary *> *GeminiThinkingSteps(NSString *model) {
    if ([model hasPrefix:@"gemini-2"]) return @[@{@"thinkingBudget": @0}, @{}];
    if ([model hasPrefix:@"gemini-3"]) return @[@{@"thinkingLevel": @"MINIMAL"}, @{@"thinkingLevel": @"LOW"}, @{}];
    return @[@{@"thinkingLevel": @"LOW"}, @{}]; // Gemini 4 Hydrogen and newer: LOW is the least
}

+ (NSDictionary *)geminiThinkingFor:(NSString *)model {
    NSArray<NSDictionary *> *steps = GeminiThinkingSteps(model);
    id refused = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGeminiThinkingKey][model];
    NSUInteger i = [refused respondsToSelector:@selector(unsignedIntegerValue)] ? [refused unsignedIntegerValue] : 0;
    NSDictionary *step = steps[MIN(i, steps.count - 1)];
    return step.count ? step : nil;
}

+ (void)geminiRefusedThinking:(NSString *)model {
    @synchronized (self) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *refused = [[d dictionaryForKey:kGeminiThinkingKey] mutableCopy] ?: [NSMutableDictionary dictionary];
        id n = refused[model];
        refused[model] = @(([n respondsToSelector:@selector(unsignedIntegerValue)] ? [n unsignedIntegerValue] : 0) + 1);
        [d setObject:refused forKey:kGeminiThinkingKey];
    }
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

+ (NSDictionary *)geminiWithSystem:(NSString *)system user:(NSString *)user schema:(NSDictionary *)schema
                              bulk:(BOOL)bulk error:(NSError **)error {
    NSString *key = [self geminiKey];
    if (!key.length) { if (error) *error = AIError(@"No Gemini API key set."); return nil; }

    BOOL withSchema = YES;
    for (int attempt = 0; attempt < 12; attempt++) {
        NSArray<NSString *> *models = [self geminiModels];
        NSString *model = [self geminiModelFrom:bulk ? GeminiBulkOrder(models) : models];
        if (!model) {
            NSString *note = [self limitNote] ?: @"Gemini's free limit is used up for now";
            if (error) *error = AIError([note stringByAppendingString:@". Your phone does it alone until then."]);
            return nil;
        }
        NSString *sys = withSchema ? system : [NSString stringWithFormat:@"%@\n\nReply with only a JSON object matching this JSON Schema:\n%@", system,
            [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:schema options:0 error:nil] encoding:NSUTF8StringEncoding]];
        NSMutableDictionary *gen = [@{@"responseMimeType": @"application/json"} mutableCopy];
        if (withSchema) gen[@"responseSchema"] = GeminiSchema(schema);
        NSDictionary *thinking = [self geminiThinkingFor:model];
        if (thinking) gen[@"thinkingConfig"] = thinking;
        NSDictionary *body = @{@"systemInstruction": @{@"parts": @[@{@"text": sys}]},
                               @"contents": @[@{@"role": @"user", @"parts": @[@{@"text": user}]}],
                               @"generationConfig": gen};

        NSInteger status = 0;
        NSDictionary *json = HTTPJSON(GeminiRequest(key, model, body), &status);
        NSString *msg = ErrorMessage(json);
        if (status == 429) { // this model's free limit is used up: the next one takes over
            [self geminiModel:model isBackAt:GeminiBackAt(json)];
            continue;
        }
        if (status == 500 || status == 503) { // busy right now: try another model
            [self geminiModel:model isBackAt:Now() + 30];
            continue;
        }
        if (status == 404) { // retired since the list was fetched: list them again
            [self geminiModel:model isBackAt:Now() + 86400];
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGeminiModelCacheKey];
            continue;
        }
        // Not fixable by changing the request: a bad key, or Gemini isn't offered where you are.
        NSString *rejection = GeminiKeyRejection(status, json);
        BOOL fixable = status == 400 && !rejection;
        if (fixable && thinking && ([msg.lowercaseString containsString:@"thinking"] || !withSchema)) {
            // The model refused the thinking setting (or the request fails even
            // without the schema): use the next setting, with the schema again.
            [self geminiRefusedThinking:model];
            withSchema = YES;
            continue;
        }
        if (fixable && withSchema) { withSchema = NO; continue; } // schema not accepted: put it in the prompt
        if (status < 200 || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) {
            if (rejection) [self setKeyProblem:rejection for:YTMUAIProviderGemini];
            if (error) *error = AIError(rejection ?: msg ?: status ? [NSString stringWithFormat:@"Gemini request failed (HTTP %ld).", (long)status] : @"Gemini could not be reached.");
            return nil;
        }
        [self setKeyProblem:nil for:YTMUAIProviderGemini];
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

#pragma mark - Checking a key

+ (NSArray<NSDictionary *> *)checkKey:(NSString *)key provider:(NSString *)provider error:(NSError **)error {
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!key.length) { if (error) *error = AIError(@"Enter a key first."); return nil; }
    NSString *problem = nil;
    NSArray<NSDictionary *> *models = [provider isEqualToString:YTMUAIProviderClaude] ? [self checkClaudeKey:key problem:&problem]
                                                                                     : [self checkGeminiKey:key problem:&problem];
    if (!models && error) *error = AIError(problem ?: @"The key couldn't be checked. Try again.");
    return models;
}

// Lists the key's models, then sends one tiny request to the lightest one, so a
// key that's valid but can't be used from here, or gets no free requests, is
// caught too. A used-up limit or a busy Google still means the key works.
+ (NSArray<NSDictionary *> *)checkGeminiKey:(NSString *)key problem:(NSString **)problem {
    NSArray<NSString *> *models = [self listGeminiModelsWithKey:key problem:problem rejected:NULL];
    if (!models) return nil;
    NSString *probe = GeminiBulkOrder(models).firstObject;
    NSMutableDictionary *body = [@{@"contents": @[@{@"role": @"user", @"parts": @[@{@"text": @"Reply with the word OK."}]}]} mutableCopy];
    NSDictionary *thinking = [self geminiThinkingFor:probe];
    if (thinking) body[@"generationConfig"] = @{@"thinkingConfig": thinking};
    NSInteger status = 0;
    id json = HTTPJSON(GeminiRequest(key, probe, body), &status);
    if (status == 400 && thinking && [ErrorMessage(json).lowercaseString containsString:@"thinking"]) { // the setting, not the key
        [self geminiRefusedThinking:probe];
        [body removeObjectForKey:@"generationConfig"];
        json = HTTPJSON(GeminiRequest(key, probe, body), &status);
    }
    NSString *rejection = GeminiKeyRejection(status, json);
    if (rejection) { if (problem) *problem = rejection; return nil; }
    BOOL daily, none;
    double wait;
    GeminiLimitInfo(json, &daily, &none, &wait);
    if (status == 429 && none) {
        if (problem) *problem = [NSString stringWithFormat:@"The Gemini key is valid, but Google gives it no free requests on %@, so it can't be used for free.", GeminiDisplayName(probe)];
        return nil;
    }
    @synchronized (self) { gCheckedGeminiKey = key; gCheckedGeminiModels = models; }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *m in models) [out addObject:@{@"id": m, @"name": GeminiDisplayName(m)}];
    return out;
}

// Asks Anthropic which models the key can use (this costs nothing) and keeps
// the ones Musicx AI offers, in its order.
+ (NSArray<NSDictionary *> *)checkClaudeKey:(NSString *)key problem:(NSString **)problem {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/models?limit=100"]];
    req.timeoutInterval = 30;
    [req setValue:key forHTTPHeaderField:@"x-api-key"];
    [req setValue:kAnthropicVersion forHTTPHeaderField:@"anthropic-version"];
    NSInteger status = 0;
    id json = HTTPJSON(req, &status);
    NSArray *data = [json isKindOfClass:[NSDictionary class]] && [json[@"data"] isKindOfClass:[NSArray class]] ? json[@"data"] : nil;
    if (!data) {
        NSString *why = ClaudeKeyRejection(status, json);
        if (problem) *problem = why ?: !status ? @"Couldn't reach Anthropic. Check your internet connection and try again."
            : ErrorMessage(json) ? Sentence(ErrorMessage(json))
            : [NSString stringWithFormat:@"Anthropic couldn't check the key (error %ld). Try again in a little while.", (long)status];
        return nil;
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableArray<NSString *> *offered = [NSMutableArray array];
    for (NSDictionary *m in [self availableModels]) {
        NSString *title = m[@"title"];
        NSRange r = [title rangeOfString:@" ("];
        NSString *name = r.location != NSNotFound ? [title substringToIndex:r.location] : title;
        [offered addObject:name];
        for (NSDictionary *listed in data) {
            NSString *lid = [listed isKindOfClass:[NSDictionary class]] && [listed[@"id"] isKindOfClass:[NSString class]] ? listed[@"id"] : nil;
            if (![lid isEqualToString:m[@"id"]] && ![lid hasPrefix:[m[@"id"] stringByAppendingString:@"-"]]) continue;
            [out addObject:@{@"id": m[@"id"], @"name": name}];
            break;
        }
    }
    if (!out.count) {
        NSString *names = offered.count > 1
            ? [NSString stringWithFormat:@"%@ or %@", [[offered subarrayWithRange:NSMakeRange(0, offered.count - 1)] componentsJoinedByString:@", "], offered.lastObject]
            : offered.firstObject;
        if (problem) *problem = [NSString stringWithFormat:@"The Claude key is valid, but it can't use %@, which Musicx AI needs.", names];
        return nil;
    }
    return out;
}

+ (NSDictionary *)nameForRequest:(NSString *)prompt summary:(NSString *)summary tracks:(NSArray<NSString *> *)tracks error:(NSError **)error {
    NSString *system = @"You name playlists. Given the request and some of the songs that were chosen, write a title of 2 to 5 words "
                       @"that captures the mood (evocative, not generic; no emoji, no quotes) and a description of one short sentence.";
    NSString *user = [NSString stringWithFormat:@"<request>%@</request>\n<parameters>%@</parameters>\n<songs>\n%@\n</songs>",
                      prompt, summary, [tracks componentsJoinedByString:@"\n"]];
    NSDictionary *schema = @{@"type": @"object",
                             @"properties": @{@"title": @{@"type": @"string"}, @"description": @{@"type": @"string"}},
                             @"required": @[@"title", @"description"], @"additionalProperties": @NO};
    return [self bulkJSONWithSystem:system user:user schema:schema error:error];
}

@end
