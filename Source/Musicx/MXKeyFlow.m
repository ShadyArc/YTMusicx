#import "MXKeyFlow.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUAIClient.h"

NSString *const MXKeyFlowChangedNotification = @"MXKeyFlowChanged";

static NSString *gChecking; // main thread only
static NSString *gStandIn;  // the provider a key is wanted for only as the stand-in

static void Changed(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:MXKeyFlowChangedNotification object:nil];
}

static UIViewController *AppRoot(void) {
    UIWindow *key = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { key = w; break; }
    return (key ?: [UIApplication sharedApplication].windows.firstObject).rootViewController;
}

static BOOL IsGemini(NSString *provider) {
    return [provider isEqualToString:YTMUAIProviderGemini];
}

static NSString *SavedKey(NSString *provider) {
    return IsGemini(provider) ? [YTMUAIClient geminiKey] : [YTMUAIClient claudeKey];
}

@implementation MXKeyFlow

+ (NSString *)checkingProvider {
    return gChecking;
}

+ (void)openKeyPage {
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://aistudio.google.com/apikey"] options:@{} completionHandler:nil];
}

+ (void)present:(UIViewController *)controller from:(UIViewController *)host {
    UIViewController *top = host.viewIfLoaded.window ? host : AppRoot();
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    if (top.presentedViewController.isBeingDismissed) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self present:controller from:host];
        });
        return;
    }
    if (controller.popoverPresentationController && top.view) {
        controller.popoverPresentationController.sourceView = top.view;
        controller.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 40, 1, 1);
    }
    [top presentViewController:controller animated:YES completion:nil];
}

+ (void)offerGeminiKeyFrom:(UIViewController *)host {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Add a free Gemini key"
        message:@"Needed for good results: it lets Musicx AI understand requests the way you'd say them, and know your songs.\n\n"
                @"Get one free at aistudio.google.com: sign in with Google, tap Get API key, and copy it. Then come back and paste it."
        preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Get a free key" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self openKeyPage];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Paste a key" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self askForKey:YTMUAIProviderGemini from:host text:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self present:sheet from:host];
}

+ (void)askForStandInKey:(NSString *)provider from:(UIViewController *)host {
    [self askForKey:provider from:host text:nil];
    gStandIn = provider;
}

+ (void)removeKey:(NSString *)provider {
    if (IsGemini(provider)) [YTMUAIClient setGeminiKey:nil]; else [YTMUAIClient setClaudeKey:nil];
    if ([[YTMUAIClient provider] isEqualToString:provider]) [YTMUAIClient setProvider:YTMUAIProviderDevice];
    Changed();
}

+ (void)askForKey:(NSString *)provider from:(UIViewController *)host text:(NSString *)text {
    if (!text.length) gStandIn = nil; // with a text it's another try of the same
    BOOL gemini = IsGemini(provider);
    NSString *title = gemini ? @"Gemini API key (free)" : @"Claude API key (paid)";
    NSString *message = gemini
        ? @"Get a free key at aistudio.google.com (sign in with Google, then \"Get API key\"). No card needed. On the free tier Google may use what you send (your requests and song titles) to improve its products. The key stays in this device's Keychain."
        : @"A key from console.anthropic.com. API use is billed by Anthropic separately from Claude Pro or Max subscriptions. The key stays in this device's Keychain.";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = gemini ? @"AIza…" : @"sk-ant-…";
        f.secureTextEntry = YES;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.text = text ?: SavedKey(provider);
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if (SavedKey(provider).length)
        [a addAction:[UIAlertAction actionWithTitle:@"Remove key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            [self removeKey:provider];
        }]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Check and Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *key = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (key.length) [self check:key provider:provider from:host];
    }]];
    [self present:a from:host];
}

// Asks Google or Anthropic whether the key works, and only then saves it.
+ (void)check:(NSString *)key provider:(NSString *)provider from:(UIViewController *)host {
    gChecking = provider;
    Changed();
    __weak UIViewController *weakHost = host;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSDictionary *> *models = [YTMUAIClient checkKey:key provider:provider error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL standIn = [gStandIn isEqualToString:provider];
            if (models) { // it works: save it, even if the screen that asked has closed
                NSString *used = [YTMUAIClient provider];
                if (IsGemini(provider)) [YTMUAIClient setGeminiKey:key];
                else {
                    [YTMUAIClient setClaudeKey:key];
                    if (![[models valueForKey:@"id"] containsObject:[YTMUAIClient model]]) [YTMUAIClient setModel:models.firstObject[@"id"]];
                }
                if (standIn) { [YTMUAIClient setProvider:used]; [YTMUAIClient setOtherTakesOver:YES]; gStandIn = nil; }
            }
            gChecking = nil;
            Changed();
            UIViewController *h = weakHost;
            if (models) [self keyWorksFor:provider models:models standIn:standIn from:h];
            else [self key:key failedFor:provider because:error.localizedDescription from:h];
        });
    });
}

+ (void)keyWorksFor:(NSString *)provider models:(NSArray<NSDictionary *> *)models standIn:(BOOL)standIn from:(UIViewController *)host {
    BOOL gemini = IsGemini(provider);
    NSString *reader = [YTMUAIClient modelName], *describer = [YTMUAIClient bulkModelName], *uses;
    if (standIn) uses = [NSString stringWithFormat:@"It answers when %@ can't.", gemini ? @"Claude" : @"Gemini"];
    else if (!gemini) uses = [NSString stringWithFormat:@"Musicx AI uses %@. You can pick another under “Claude model” in Your Musicx (tap your picture in Musicx AI).", reader];
    else if ([reader isEqualToString:describer]) uses = [NSString stringWithFormat:@"Musicx AI uses %@.", reader];
    else uses = [NSString stringWithFormat:@"Musicx AI reads your requests with %@ and describes songs with %@. When a model's free daily limit runs out, the next one takes over.", reader, describer];
    NSString *message = [NSString stringWithFormat:@"Models it can use for Musicx AI:\n%@\n\n%@", [[models valueForKey:@"name"] componentsJoinedByString:@"\n"], uses];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:gemini ? @"Your Gemini key works" : @"Your Claude key works"
                                                               message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self present:a from:host];
    [MXDream success];
}

+ (void)key:(NSString *)key failedFor:(NSString *)provider because:(NSString *)why from:(UIViewController *)host {
    BOOL hasOld = SavedKey(provider).length > 0;
    NSString *message = [NSString stringWithFormat:@"%@\n\n%@", why.length ? why : @"The key couldn't be checked.",
                         hasOld ? @"It wasn't saved. Your earlier key is still used." : @"It wasn't saved."];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"That key didn't work" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIViewController *weakHost = host;
    [a addAction:[UIAlertAction actionWithTitle:@"Try Again" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self askForKey:provider from:weakHost text:key];
    }]];
    [self present:a from:host];
    [MXDream warning];
}

@end
