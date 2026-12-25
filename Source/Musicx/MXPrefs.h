#import <Foundation/Foundation.h>

// Musicx settings, kept apart from YTMusicUltimate's in their own
// "Musicx" dictionary in the app's defaults.

static NSString *const MXPrefsDomain = @"Musicx";
static NSString *const MXHideTopButtonKey = @"hideTopButton";  // the ✨ button in the top bar
static NSString *const MXListenLogOffKey = @"listenLogOff";     // learning from listening
static NSString *const MXPrivateUntilKey = @"listenPrivatelyUntil"; // learning paused until then (seconds since 1970)
static NSString *const MXSoundListenOffKey = @"soundListenOff"; // the music model listening to song previews
static NSString *const MXStudioSourceKey = @"studioSource";     // the studio's "Made from" choice
static NSString *const MXWelcomeShownKey = @"welcomeShown";     // the welcome with the two setup steps
static NSString *const MXSmoothChangesOffKey = @"smoothChangesOff"; // songs fading into each other
// Posted after a Musicx setting changes.
static NSString *const MXPrefsChangedNotification = @"MusicxPrefsChanged";

static inline NSDictionary *MXPrefs(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *prefs = [defaults dictionaryForKey:MXPrefsDomain];
    if (!prefs) {
        // First run: carry over the two switches the previous build kept with YTMusicUltimate's.
        NSDictionary *old = [defaults dictionaryForKey:@"YTMUltimate"];
        NSMutableDictionary *fresh = [NSMutableDictionary dictionary];
        if (old[@"hideAIButton"]) fresh[MXHideTopButtonKey] = old[@"hideAIButton"];
        if (old[@"aiListenLogOff"]) fresh[MXListenLogOffKey] = old[@"aiListenLogOff"];
        [defaults setObject:fresh forKey:MXPrefsDomain];
        prefs = fresh;
    }
    return prefs;
}

static inline BOOL MXPrefBool(NSString *key) {
    return [MXPrefs()[key] boolValue];
}

static inline void MXSetPrefBool(NSString *key, BOOL value) {
    NSMutableDictionary *prefs = [MXPrefs() mutableCopy];
    prefs[key] = @(value);
    [[NSUserDefaults standardUserDefaults] setObject:prefs forKey:MXPrefsDomain];
    [[NSNotificationCenter defaultCenter] postNotificationName:MXPrefsChangedNotification object:nil];
}

static inline NSInteger MXPrefInteger(NSString *key, NSInteger fallback) {
    id v = MXPrefs()[key];
    return [v isKindOfClass:[NSNumber class]] ? [v integerValue] : fallback;
}

static inline void MXSetPrefInteger(NSString *key, NSInteger value) {
    NSMutableDictionary *prefs = [MXPrefs() mutableCopy];
    prefs[key] = @(value);
    [[NSUserDefaults standardUserDefaults] setObject:prefs forKey:MXPrefsDomain];
}
