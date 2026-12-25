#import "MXTalk.h"
#import "MXPlayer.h"
#import "MXProbe.h"
#import "../AIPlaylist/YTMUSpoken.h"
#import "../AIPlaylist/YTMUArtistNames.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <Accelerate/Accelerate.h>

@implementation MXTalk {
    SFSpeechRecognizer *_recognizer;
    SFSpeechAudioBufferRecognitionRequest *_request;
    SFSpeechRecognitionTask *_task;
    AVAudioEngine *_engine;
    YTMUSpeechPause *_pause;
    NSTimer *_timer;
    NSArray<NSString *> *_heard; // the ways the last words were understood, likeliest first
    BOOL _tapped, _held, _asked, _stopping, _over;
    double _rate;      // of the sound the recognition began with
    NSInteger _starts; // how often the microphone was started
    NSArray<NSString *> *_artists;
    // The sound as it was before.
    AVAudioSessionCategory _category;
    AVAudioSessionMode _mode;
    AVAudioSessionCategoryOptions _options;
}

+ (BOOL)allowedInThisBuild {
    for (NSString *key in @[@"NSMicrophoneUsageDescription", @"NSSpeechRecognitionUsageDescription"]) {
        id why = [[NSBundle mainBundle] objectForInfoDictionaryKey:key];
        if (![why isKindOfClass:[NSString class]] || ![why length]) return NO;
    }
    return YES;
}

// The phone's language, else English. Its region's own accent when Apple has it.
+ (SFSpeechRecognizer *)recognizer {
    NSMutableDictionary<NSString *, NSLocale *> *has = [NSMutableDictionary dictionary];
    for (NSLocale *l in [SFSpeechRecognizer supportedLocales]) has[[l.localeIdentifier stringByReplacingOccurrencesOfString:@"_" withString:@"-"]] = l;
    // Where Apple has no accent of the place's own: the nearest one.
    NSDictionary *near = @{@"LK": @"IN", @"PK": @"IN", @"BD": @"IN", @"NP": @"IN", @"MV": @"IN", @"MY": @"SG"};
    NSDictionary *usual = @{@"en": @"en-US", @"es": @"es-ES", @"fr": @"fr-FR", @"de": @"de-DE", @"pt": @"pt-BR", @"zh": @"zh-CN", @"ar": @"ar-SA", @"it": @"it-IT", @"nl": @"nl-NL"};
    NSString *region = [NSLocale currentLocale].countryCode ?: @"";
    for (NSString *wanted in [NSLocale preferredLanguages]) {
        NSString *language = [wanted componentsSeparatedByString:@"-"].firstObject;
        NSMutableArray *tries = [NSMutableArray arrayWithObjects:wanted, [NSString stringWithFormat:@"%@-%@", language, near[region] ?: region], nil];
        if (usual[language]) [tries addObject:usual[language]];
        for (NSString *id_ in tries) if (has[id_]) return [[SFSpeechRecognizer alloc] initWithLocale:has[id_]];
        for (NSString *id_ in [has.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if ([[id_ componentsSeparatedByString:@"-"].firstObject isEqualToString:language]) return [[SFSpeechRecognizer alloc] initWithLocale:has[id_]];
    }
    return [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
}

- (BOOL)listening { return _engine != nil; }

- (void)dealloc { [self cancel]; }

#pragma mark - Asking first

- (void)startWithArtists:(NSArray<NSString *> *)artists {
    if (_asked) return;
    _asked = YES;
    if (![MXTalk allowedInThisBuild]) {
        [self endWith:nil problem:@"This build can't use the microphone. The 🎤 on your keyboard works too." inSettings:NO];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MXTalk *s = weakSelf;
            if (!s || s->_over) return;
            if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [s endWith:nil problem:status == SFSpeechRecognizerAuthorizationStatusRestricted ? @"Speech recognition is turned off on this phone." : @"Allow Speech Recognition for YouTube Music in Settings to talk to Musicx."
                    inSettings:status == SFSpeechRecognizerAuthorizationStatusDenied];
                return;
            }
            [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    MXTalk *t = weakSelf;
                    if (!t || t->_over) return;
                    if (granted) [t listenFor:artists];
                    else [t endWith:nil problem:@"Allow the Microphone for YouTube Music in Settings to talk to Musicx." inSettings:YES];
                });
            }];
        });
    }];
}

#pragma mark - Listening

- (void)listenFor:(NSArray<NSString *> *)artists {
    _recognizer = [MXTalk recognizer];
    BOOL onPhone = _recognizer.supportsOnDeviceRecognition;
    if (!_recognizer || (!_recognizer.isAvailable && !onPhone)) {
        [self endWith:nil problem:@"Speech recognition isn't available right now. Check your connection, or type it." inSettings:NO];
        return;
    }
    _artists = artists ?: @[];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    _category = session.category;
    _mode = session.mode;
    _options = session.categoryOptions;
    _held = [MXPlayer hold];
    NSError *error = nil;
    // Without the headset's call mode, which makes everything sound like a phone line: the phone's own microphone.
    BOOL ready = [session setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeMeasurement
                              options:AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothA2DP error:&error]
              && [session setActive:YES error:&error];
    if ([session respondsToSelector:@selector(setAllowHapticsAndSystemSoundsDuringRecording:error:)]) [session setAllowHapticsAndSystemSoundsDuringRecording:YES error:nil];
    if (!ready) MXProbeNote([NSString stringWithFormat:@"Talking: no sound from the microphone (%@)", error.localizedDescription]);
    _engine = [AVAudioEngine new];
    [self recognize];
    if (!ready || ![self openMicrophone]) {
        [self endWith:nil problem:@"The microphone is busy. Try again in a moment." inSettings:NO];
        return;
    }

    _pause = [[YTMUSpeechPause alloc] initAt:CACurrentMediaTime()];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(__unused NSTimer *t) {
        MXTalk *s = weakSelf;
        if (s && [s->_pause finishedAt:CACurrentMediaTime()]) [s stop];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    // A phone call, or the app left: they're done.
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(stop) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(stop) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(soundChanged) name:AVAudioEngineConfigurationChangeNotification object:_engine];
    MXProbeNote([NSString stringWithFormat:@"Talking: listening in %@ (%@)", _recognizer.locale.localeIdentifier, _request.requiresOnDeviceRecognition ? @"on the phone, no connection" : onPhone ? @"on the phone or Apple's servers" : @"Apple's servers"]);
}

- (void)recognize {
    [_task cancel];
    _request = [SFSpeechAudioBufferRecognitionRequest new];
    _request.shouldReportPartialResults = YES;
    _request.taskHint = SFSpeechRecognitionTaskHintDictation;
    _request.contextualStrings = [YTMUSpoken hintsWithArtists:_artists];
    if (!_recognizer.isAvailable) _request.requiresOnDeviceRecognition = YES; // no connection
    if ([_request respondsToSelector:NSSelectorFromString(@"setAddsPunctuation:")]) [_request setValue:@YES forKey:@"addsPunctuation"];
    SFSpeechAudioBufferRecognitionRequest *request = _request;
    __weak typeof(self) weakSelf = self;
    _recognizer.queue = [NSOperationQueue mainQueue];
    _task = [_recognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *problem) {
        MXTalk *s = weakSelf;
        if (s && s->_request == request) [s result:result error:problem];
    }];
}

- (BOOL)openMicrophone {
    NSError *error = nil;
    BOOL ready = NO;
    @try {
        AVAudioInputNode *input = _engine.inputNode;
        if (_tapped) [input removeTapOnBus:0];
        _tapped = NO;
        AVAudioFormat *format = [input outputFormatForBus:0];
        if (format.sampleRate > 0 && format.channelCount > 0) {
            // Sound of another kind needs a recognition of its own: only before anything was said.
            if (_rate && _rate != format.sampleRate) {
                if (_pause.text.length) return NO;
                [self recognize];
            }
            _rate = format.sampleRate;
            SFSpeechAudioBufferRecognitionRequest *request = _request;
            __weak typeof(self) weakSelf = self;
            [input installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer, __unused AVAudioTime *when) {
                [request appendAudioPCMBuffer:buffer];
                float loud = 0;
                if (buffer.floatChannelData && buffer.frameLength) vDSP_rmsqv(buffer.floatChannelData[0], 1, &loud, buffer.frameLength);
                // From a quiet room (-50 dB) to talking close by (-15 dB).
                CGFloat level = MAX(0, MIN(1, (20 * log10f(MAX(loud, 1e-6f)) + 50) / 35));
                dispatch_async(dispatch_get_main_queue(), ^{
                    MXTalk *s = weakSelf;
                    if (s && s->_tapped && s.onLevel) s.onLevel(level);
                });
            }];
            _tapped = YES;
            [_engine prepare];
            ready = [_engine startAndReturnError:&error];
        }
    } @catch (NSException *e) {
        ready = NO;
        MXProbeNote([NSString stringWithFormat:@"Talking: the microphone didn't start (%@)", e.reason]);
    }
    if (!ready) MXProbeNote([NSString stringWithFormat:@"Talking: no sound from the microphone (%@)", error.localizedDescription ?: @"no format"]);
    _starts++;
    return ready;
}

// iOS stops the engine when the sound's way changes: headphones in or out, or just
// after the start. It goes on, or what was heard counts.
- (void)soundChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_over || !self->_tapped) return;
        if (self->_starts >= 5 || ![self openMicrophone]) [self stop];
    });
}

- (void)result:(SFSpeechRecognitionResult *)result error:(NSError *)error {
    if (_over) return;
    if (result) {
        NSMutableArray *ways = [NSMutableArray array];
        NSString *best = result.bestTranscription.formattedString;
        if (best.length) [ways addObject:best];
        for (SFTranscription *t in result.transcriptions) if (t.formattedString.length && ![ways containsObject:t.formattedString]) [ways addObject:t.formattedString];
        if (ways.count) {
            _heard = ways;
            [_pause heard:ways[0] at:CACurrentMediaTime()];
            if (self.onWords) self.onWords(_pause.text);
        }
        if (result.isFinal) { [self finish]; return; }
    }
    if (error) {
        MXProbeNote([NSString stringWithFormat:@"Talking: speech recognition ended (%@ %ld)", error.domain, (long)error.code]);
        if (_pause.text.length || error.code == 1110) { [self finish]; return; } // what was heard counts; 1110: no speech
        [self endWith:nil problem:error.code == 201 ? @"Turn on Dictation in the iPhone's Settings (General, Keyboard) to talk to Musicx."
                                                    : @"Speech recognition stopped. Check your connection, or type it." inSettings:NO];
    }
}

- (void)stop {
    if (![NSThread isMainThread]) { dispatch_async(dispatch_get_main_queue(), ^{ [self stop]; }); return; }
    if (_over) return;
    if (!_engine) { if (_asked) [self endWith:nil problem:nil inSettings:NO]; return; }
    if (_stopping) return;
    _stopping = YES;
    [self closeMicrophone];
    [_request endAudio];
    // The last words are still on their way.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf finish]; });
}

- (void)finish {
    if (_over) return;
    NSString *whole = _pause.text;
    if (!whole.length) { [self endWith:nil problem:nil inSettings:NO]; return; }
    // Only the words since the last pause have other readings.
    NSString *best = [YTMUSpoken bestOf:_heard names:^NSUInteger(NSString *text) {
        NSDictionary *names = nil;
        [YTMUArtistNames standIns:text names:&names];
        return names.count;
    }];
    NSString *last = _heard.firstObject;
    if (best.length && last.length && [whole hasSuffix:last]) whole = [[whole substringToIndex:whole.length - last.length] stringByAppendingString:best];
    [self endWith:[YTMUSpoken written:whole] problem:nil inSettings:NO];
}

- (void)cancel {
    if (_over) return;
    _over = YES;
    [self tidyUp];
}

- (void)endWith:(NSString *)text problem:(NSString *)problem inSettings:(BOOL)inSettings {
    if (_over) return;
    _over = YES;
    [self tidyUp];
    if (self.onEnd) self.onEnd(text.length ? text : nil, problem, inSettings);
}

#pragma mark - Putting it all back

- (void)closeMicrophone {
    [_timer invalidate];
    _timer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_tapped) [_engine.inputNode removeTapOnBus:0];
    _tapped = NO;
    [_engine stop];
}

- (void)tidyUp {
    BOOL was = _engine != nil;
    [self closeMicrophone];
    _engine = nil;
    [_task cancel];
    _task = nil;
    _request = nil;
    if (!was) return;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (!_held) [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil]; // another app's music may play on
    if (_category) [session setCategory:_category mode:_mode ?: AVAudioSessionModeDefault options:_options error:nil];
    if (!_held) return;
    [session setActive:YES error:nil];
    [MXPlayer goOn];
}
@end
