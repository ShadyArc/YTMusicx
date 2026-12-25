#import <Foundation/Foundation.h>

// Musicx settings, kept apart from YTMusicUltimate's in their own
// "Musicx" dictionary in the app's defaults.

static NSString *const MXPrefsDomain = @"Musicx";
static NSString *const MXHideTopButtonKey = @"hideTopButton";  // the ✨ button in the top bar
static NSString *const MXListenLogOffKey = @"listenLogOff";     // learning from listening
static NSString *const MXPrivateUntilKey = @"listenPrivatelyUntil"; // learning paused until then (seconds since 1970)
static NSString *const MXSoundListenOffKey = @"soundListenOff"; // the music model listening to song previews
static NSString *const MXStudioSourceKey = @"studioSource";     // the studio's "Made from", one of four, before MXStudioFromKey
static NSString *const MXStudioFromKey = @"studioFrom";         // Liked, History, New: YTMULibrarySource bits
static NSString *const MXWelcomeShownKey = @"welcomeShown";     // the welcome with the two setup steps
static NSString *const MXSmoothChangesOffKey = @"smoothChangesOff"; // songs fading into each other
static NSString *const MXMixLengthKey = @"mixLength";           // 0 normal, 1 short, 2 long
static NSString *const MXNeverMixKey = @"neverMix";             // always a short fade
static NSString *const MXKeepSilenceKey = @"keepSilence";       // silence between songs isn't cut
static NSString *const MXLookKey = @"look";                     // where the colour comes from: "song", a colour's name, or nothing for the picture
static NSString *const MXTalkLanguageKey = @"talkLanguage";     // "ta"; nothing for the phone's
static NSString *const MXCreateWhenDoneKey = @"createWhenDone"; // the playlist is made as soon as they stop talking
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

static inline NSString *MXPrefString(NSString *key) {
    id v = MXPrefs()[key];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static inline void MXSetPrefString(NSString *key, NSString *value) {
    NSMutableDictionary *prefs = [MXPrefs() mutableCopy];
    if (value) prefs[key] = value; else [prefs removeObjectForKey:key];
    [[NSUserDefaults standardUserDefaults] setObject:prefs forKey:MXPrefsDomain];
}
