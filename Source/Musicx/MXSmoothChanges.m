#import "MXSmoothChanges.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "MXBuffers.h"
#import "MXClocks.h"
#import "MXOpening.h"
#import "MXPrefs.h"
#import "MXProbe.h"
#import "../Headers/YTPlayerViewController.h"
#import "../AIPlaylist/MusicModel/mx_fade.h"
#import "../AIPlaylist/YTMUListenLog.h"

static const double kKeepSeconds = 22;     // how much of a song's end is kept
static const double kMeasureSeconds = 20;  // how much of it is measured for silence
static const int kMeasures = 5;            // a song's end is measured at most this often
static const double kLongestCut = 12;      // never cut more silence than this
static const double kLongestSong = 15 * 60; // longer is likely a podcast or a mix: left alone
static const double kLastMoment = 2.0;     // this far before its sound ends, stop waiting for the ending to load
static const double kSyncAhead = 0.25;     // our player takes over from this far ahead of YouTube's
static const double kSyncWait = 1.0;       // how long it may take to get in step
static const double kSwapSeconds = 0.1;    // the sound moves from YouTube's player to ours
static const double kNewSongWait = 6.0;    // past the lead, how long the old ending waits for the next song
static const double kLongestChange = 20;    // not counting pauses
static const double kLongestPause = 300;    // paused for longer, a change isn't finished any more
static const double kEarlier = 0.4;        // the next song is brought in this much sooner, so its start can be held to the moment
static const double kLeastLoaded = 0.3;    // of the next song, before its start is held
static const double kMoveAhead = 0.05;     // a held start can be moved until this long before it
static const double kOwnStop = 0.5;        // stopped while held and started again sooner than this: YouTube did it, not you
static const double kAfterPause = 0.5;     // everything has to be back in place this long after a pause
static const double kStepSeconds = 0.02;   // fade steps
static const NSUInteger kMaxKept = 4000;   // buffers: about 80 s of opus
static const int kMaxNotes = 160;          // lines in the test log
enum { kLatencies = 7 };                   // how many recent changes the lead is learned from
static NSString *const kLatencyKey = @"MusicxSmoothLatency";

typedef NS_ENUM(NSInteger, MXChange) {
    MXChangeNone,     // a song plays
    MXChangeSyncing,  // our player starts on the old song's ending, silent, in step with YouTube's
    MXChangeSwapping, // the old song's sound moves across to our player
    MXChangeLeaving,  // YouTube was told to go on; the old song plays on ours until the next is in
    MXChangeFading,   // the next song rises as the old one sinks
};

static char kOursKey;
static int sEnabled = -1;            // -1: not read yet
static double sLastVideoFrame = -100; // host time

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }

static void Note(NSString *line) {
    static int notes = 0;
    if (notes >= kMaxNotes) return;
    notes++;
    MXProbeNote([@"Smooth change: " stringByAppendingString:line]);
}

#pragma mark - Buffers

// The buffers' sound as mono floats, from where the first one starts. Compressed
// audio only (opus, AAC); nil when it can't be decoded.
static NSData *DecodeMono(NSArray *buffers, double *rateOut, double *startOut) {
    MXDecoder *decoder = [MXDecoder new];
    NSMutableData *mono = [NSMutableData data];
    double start = NAN, expected = 0;
    for (id item in buffers) {
        CMSampleBufferRef buffer = (__bridge CMSampleBufferRef)item;
        AVAudioPCMBuffer *pcm = nil;
        MXDecoded result = [decoder decode:buffer into:&pcm];
        if (result == MXDecodedFailed) return nil;
        if (result == MXDecodedNothing) continue;
        if (result == MXDecodedNewFormat) {
            if (mono.length) break; // the format changed part way: keep what's done
            decoder = [MXDecoder new];
            result = [decoder decode:buffer into:&pcm];
            if (result == MXDecodedFailed) return nil;
            if (result != MXDecodedSound) continue;
        }
        double first, last;
        MXBufferSpan(buffer, &first, &last);
        if (!isfinite(start)) start = first;
        expected += last - first;
        AVAudioFrameCount frames = pcm.frameLength;
        AVAudioChannelCount channels = pcm.format.channelCount;
        float *const *planes = pcm.floatChannelData;
        if (!frames || !planes) continue;
        NSUInteger at = mono.length;
        [mono increaseLengthBy:frames * sizeof(float)];
        float *out = (float *)mono.mutableBytes + at / sizeof(float);
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            float sum = 0;
            for (AVAudioChannelCount c = 0; c < channels; c++) sum += planes[c][i];
            out[i] = sum / channels;
        }
    }
    double rate = decoder.output.sampleRate;
    double decoded = rate > 0 ? mono.length / sizeof(float) / rate : 0;
    // Much less sound than the buffers hold: the decoder didn't really work.
    if (!(rate > 0) || decoded < 0.8 * expected) return nil;
    *rateOut = rate;
    *startOut = start;
    return mono;
}

static float *LevelsOf(NSData *mono, double rate, int *count) {
    long n = (long)(mono.length / sizeof(float));
    int max = (int)(n / (rate * MX_LEVEL_WINDOW)) + 2;
    float *db = malloc(sizeof(float) * (size_t)max);
    *count = db ? mx_levels(mono.bytes, n, rate, db, max) : 0;
    return db;
}

// Where the sound ends, on the buffers' clock, and where the song's fade should end
// (earlier, if it fades out by itself); -1 if not known.
static double SoundEndOf(NSArray *buffers, double *fadeEnd) {
    *fadeEnd = -1;
    double rate = 0, start = 0;
    NSData *mono = DecodeMono(buffers, &rate, &start);
    if (!mono) return -1;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    double end = mx_sound_end(db, count), fades = mx_fade_end(db, count);
    free(db);
    if (fades >= 0) *fadeEnd = start + fades;
    return end >= 0 ? start + end : -1; // all quiet: can't tell silence from a decoder fault
}

// Where the sound starts, on the buffers' clock; NAN if there's none. `decoded`
// says whether they could be decoded at all.
static double SoundStartOf(NSArray *buffers, BOOL *decoded) {
    double rate = 0, start = 0;
    NSData *mono = DecodeMono(buffers, &rate, &start);
    *decoded = mono != nil;
    if (!mono) return NAN;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    double at = mx_sound_start(db, count);
    free(db);
    return at >= 0 ? start + at : NAN;
}

#pragma mark - What YouTube loads once it was told to go on

// One run of buffers on one of YouTube's players, loaded after it was told to go
// on: perhaps the next song.
@interface MXSegment : NSObject {
@public
    double first, last;       // its player's clock
    double soundStart;        // its player's clock; NAN until measured, or when silent
    BOOL candidate;           // not just more of what was loaded before
    BOOL measuring, measured;
    CFTimeInterval host;      // when its first buffer came
    NSMutableArray *intro;
    MXOpening *opening;       // plays it with its bass held back; nil before iOS 14.5
}
@end

@implementation MXSegment
@end

#pragma mark - Our player for the old song's ending

@interface MXTail : NSObject
@property (nonatomic, readonly) AVSampleBufferAudioRenderer *renderer;
@property (nonatomic, readonly) AVSampleBufferRenderSynchronizer *synchronizer;
@property (nonatomic, readonly) float base;  // the old song's volume
@property (nonatomic, readonly) CMTime start; // its first buffer, its clock
@property (nonatomic, readonly) double end;   // where its sound runs out, its clock
@property (nonatomic, readonly) BOOL timed;   // started at a set host time
@end

@implementation MXTail

- (instancetype)initWithBuffers:(NSArray *)buffers volume:(float)volume {
    if (!buffers.count || !(self = [super init])) return nil;
    _base = volume;
    _start = CMSampleBufferGetPresentationTimeStamp((__bridge CMSampleBufferRef)buffers.firstObject);
    double first, last;
    MXBufferSpan((__bridge CMSampleBufferRef)buffers.lastObject, &first, &last);
    _end = last;
    _renderer = [AVSampleBufferAudioRenderer new];
    _synchronizer = [AVSampleBufferRenderSynchronizer new];
    [MXSmoothChanges markOurs:_renderer];
    [MXSmoothChanges markOurs:_synchronizer];
    _renderer.volume = 0; // silent until it plays in step with YouTube's
    // iOS 14.5 and later: start when told, not when it thinks it has enough.
    SEL delays = NSSelectorFromString(@"setDelaysRateChangeUntilHasSufficientMediaData:");
    if ([_synchronizer respondsToSelector:delays]) ((void (*)(id, SEL, BOOL))objc_msgSend)(_synchronizer, delays, NO);
    [_synchronizer addRenderer:_renderer];
    // Loaded before it starts: what it takes now, the rest as it asks.
    AVSampleBufferAudioRenderer *renderer = _renderer;
    NSArray *all = [buffers copy];
    __block NSUInteger next = 0;
    while (next < all.count && renderer.isReadyForMoreMediaData)
        [renderer enqueueSampleBuffer:(__bridge CMSampleBufferRef)all[next++]];
    if (next < all.count) {
        [renderer requestMediaDataWhenReadyOnQueue:dispatch_queue_create("musicx.smooth.tail", DISPATCH_QUEUE_SERIAL) usingBlock:^{
            while (next < all.count && renderer.isReadyForMoreMediaData)
                [renderer enqueueSampleBuffer:(__bridge CMSampleBufferRef)all[next++]];
            if (next >= all.count) [renderer stopRequestingMediaData];
        }];
    }
    return self;
}

// Starts so that our first buffer plays the moment YouTube's clock reaches it,
// `correction` seconds later (from an earlier try). NO if that can't be worked out.
- (BOOL)startWith:(CMTimebaseRef)theirs correction:(double)correction {
    if (!theirs) return NO;
    CMClockRef host = CMClockGetHostTimeClock();
    SEL atHost = @selector(setRate:time:atHostTime:);
    if ([_synchronizer respondsToSelector:atHost]) { // iOS 14.5 and later
        CMTime at = CMTimeAdd(CMSyncConvertTime(_start, theirs, host), CMTimeMakeWithSeconds(correction, 1000000000));
        double ahead = Seconds(at) - Seconds(CMClockGetTime(host));
        if (!(ahead >= 0.05 && ahead < 2)) return NO;
        ((void (*)(id, SEL, float, CMTime, CMTime))objc_msgSend)(_synchronizer, atHost, 1.0f, _start, at);
        _timed = YES;
        return YES;
    }
    // Earlier: from YouTube's time right now.
    CMTime now = CMTimeSubtract(CMTimebaseGetTime(theirs), CMTimeMakeWithSeconds(correction, 1000000000));
    if (!CMTIME_IS_NUMERIC(now)) return NO;
    [_synchronizer setRate:1 time:now];
    return YES;
}

// Whether our first buffer has played for a moment, so a check means something.
- (BOOL)isUnderway { return _synchronizer.rate > 0 && [self now] >= Seconds(_start) + 0.06; }

- (void)setPaused:(BOOL)paused { if ((_synchronizer.rate > 0) == paused) _synchronizer.rate = paused ? 0 : 1; }
- (void)setGain:(double)gain { _renderer.volume = (float)(_base * gain); }
- (double)now { return MXClockNow(_synchronizer); }

- (void)stop {
    _renderer.volume = 0;
    _synchronizer.rate = 0;
    [_renderer stopRequestingMediaData];
    [_renderer flush];
}

@end

#pragma mark - The controller

@implementation MXSmoothChanges {
    // YouTube Music's audio
    NSMapTable *_synchronizerOf; // renderer -> its synchronizer (weak, weak)
    NSMapTable *_wanted;         // renderer -> the volume YouTube set (weak keys)
    NSHashTable *_renderers;     // YouTube's audio renderers (weak)
    NSMapTable *_lastEndOf;      // renderer -> where its last buffer ends, until a flush (weak keys)
    float _gain;                 // on YouTube's audio: 1, or 0 to 1 during a change

    // The song playing, in YouTube's media time unless said
    __weak YTPlayerViewController *_player;
    NSString *_videoId;
    double _offset;              // renderer clock minus media time; NAN until known
    double _songEnd, _soundEnd, _startedAt, _fade;
    double _fadeEnd;             // where its fade should end: its sound end, or earlier if it fades out by itself
    BOOL _measuring, _measured, _settled, _armed;
    int _measures;
    double _measuredTo;          // how much was loaded when it was measured, renderer clock
    double _loadedLeft;          // how long before the song's end its ending was loaded; NAN: not yet
    NSString *_album, *_previousAlbum;
    BOOL _albumQueue;            // the last play command was an album
    NSString *_queueAlbum;       // the album it began with
    double _cut;                 // silence cut, for the test log

    // The song's ending, as YouTube loaded it, on the renderer clock
    __weak AVSampleBufferAudioRenderer *_keptFrom;
    NSMutableArray *_kept;
    double _keepFrom, _keptEnd;
    CFTimeInterval _lastFlush;

    // How long changes took lately: from the handover to the next song's first audio
    NSMutableArray *_latencies;
    double _lead;                // how early to hand over (mx_handover_lead)

    // A change in progress
    MXChange _change;
    CFTimeInterval _changeAt;    // host time the handover began
    CFTimeInterval _stepAt;      // host time the current step began
    CFTimeInterval _silentAt;    // host time YouTube's player went silent (0: not yet)
    CFTimeInterval _seekAt;      // host time YouTube was told to go on
    MXTail *_tail;
    NSArray *_ending;            // what our player was given, for another try
    float _tailVolume;
    int _syncTries;
    double _syncCorrection;
    NSString *_leavingId;
    double _leavingEnd;          // media time of the song left
    double _leavingOffset;       // its renderer clock minus media time
    double _endOfFade, _fadeLength; // where the old song's fade ends (media time), how long it is
    double _hold;                // how long to wait before telling YouTube to go on
    __weak AVSampleBufferAudioRenderer *_leaving;
    __weak AVSampleBufferRenderSynchronizer *_leavingSync;
    NSMapTable *_segments;       // renderer -> MXSegment loaded since YouTube was told to go on (weak keys)
    mx_clock _clock;             // the change's clock, the old song's media time
    mx_overlap _plan;            // both songs' fades, on that clock
    __weak AVSampleBufferRenderSynchronizer *_inSync; // the next song's
    NSString *_incomingId;

    // YouTube's start of the next song, held to the moment its sound is due
    BOOL _startSeen;             // YouTube started it
    double _startFrom;           // where on its clock: nothing before that is heard
    NSString *_startNote;        // how, for the test log
    __weak AVSampleBufferRenderSynchronizer *_heldSync;
    CMTime _heldTime, _heldHost; // its clock reads this at this host time
    double _heldFor;             // seconds; 0: not held
    BOOL _heldToSound;           // it was set knowing where the song's sound starts
    double _heldLeft, _heldStopped; // stopped while held: how much was left, and when (host time); 0: not stopped
    int _heldAgain;              // times YouTube started it again meanwhile
    BOOL _holdsOff;              // YouTube stopped one by itself: not held any more until the app starts again

    // The next song's opening on our player
    MXOpening *_opening;
    __weak AVSampleBufferAudioRenderer *_openingOf; // YouTube's, silent meanwhile
    double _soundAt;             // where the next song's sound starts, its player's clock
    double _carried;             // 0 to 1: how much of the next song's sound is on our player
    BOOL _inStepOnce, _handedBack, _landed;
    CFTimeInterval _lastStep;    // host time; 0: not started yet

    // Pausing while the next song rises: both songs go on exactly as they were
    double _apart;               // how far our old song's clock is ahead of the next song's; NAN until known
    mx_keep _tailKeep, _openingKeep;
    CFTimeInterval _pausedAt, _resumedAt, _changeStep; // host time; 0: not
    double _pausedFor, _lastPause; // seconds: in this change, and the last one
    BOOL _pauseNoted;

    dispatch_source_t _timer;
}

+ (instancetype)shared {
    static MXSmoothChanges *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MXSmoothChanges new]; });
    return s;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _synchronizerOf = [NSMapTable weakToWeakObjectsMapTable];
    _wanted = [NSMapTable weakToStrongObjectsMapTable];
    _renderers = [NSHashTable weakObjectsHashTable];
    _lastEndOf = [NSMapTable weakToStrongObjectsMapTable];
    _segments = [NSMapTable weakToStrongObjectsMapTable];
    _kept = [NSMutableArray array];
    _gain = 1;
    _offset = _songEnd = _keepFrom = _measuredTo = _loadedLeft = NAN;
    _soundEnd = _fadeEnd = -1;
    _keptEnd = -INFINITY;
    _latencies = [NSMutableArray array];
    for (id value in [[NSUserDefaults standardUserDefaults] arrayForKey:kLatencyKey])
        if ([value isKindOfClass:[NSNumber class]]) [_latencies addObject:value];
    [self updateLead];
    return self;
}

- (void)updateLead {
    double recent[kLatencies];
    int count = 0;
    for (NSNumber *value in _latencies) if (count < kLatencies) recent[count++] = value.doubleValue;
    // A little sooner than it takes: when it's early its start is held, so it's on time.
    _lead = mx_handover_lead(recent, count) + (!_holdsOff && [MXOpening isPossible] ? kEarlier : 0);
}

- (void)rememberLatency:(double)seconds {
    if (!(seconds >= 0 && seconds < 10)) return;
    [_latencies addObject:@(seconds)];
    while (_latencies.count > kLatencies) [_latencies removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:[_latencies copy] forKey:kLatencyKey];
    [self updateLead];
}

+ (BOOL)isEnabled {
    if (sEnabled < 0) sEnabled = MXPrefBool(MXSmoothChangesOffKey) ? 0 : 1;
    return sEnabled == 1;
}

+ (void)setEnabled:(BOOL)enabled {
    MXSetPrefBool(MXSmoothChangesOffKey, !enabled);
    sEnabled = enabled ? 1 : 0;
    if (!enabled) dispatch_async(dispatch_get_main_queue(), ^{ [[self shared] finish:@"turned off"]; });
}

+ (BOOL)isOurs:(id)object { return object && objc_getAssociatedObject(object, &kOursKey) != nil; }
+ (void)markOurs:(id)object { objc_setAssociatedObject(object, &kOursKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

#pragma mark Hooks in

+ (void)playerTick:(YTPlayerViewController *)player { if ([self isEnabled]) [[self shared] tick:player]; }

+ (void)renderer:(AVSampleBufferAudioRenderer *)renderer willEnqueue:(CMSampleBufferRef)buffer {
    if ([self isEnabled] && buffer && ![self isOurs:renderer]) [[self shared] renderer:renderer enqueues:buffer];
}

// YouTube's player loads only about 5 s ahead. Near a song's end it's told there's
// room for more, so the whole ending is there in time for a slow fade.
+ (BOOL)rendererWantsMore:(AVSampleBufferAudioRenderer *)renderer {
    if (![self isEnabled] || [self isOurs:renderer]) return NO;
    if (CACurrentMediaTime() - sLastVideoFrame < 1.5) return NO; // videos are left alone
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        if (me->_change != MXChangeNone || renderer != me->_keptFrom || !(me->_fade > 0)) return NO;
        NSNumber *loaded = [me->_lastEndOf objectForKey:renderer];
        AVSampleBufferRenderSynchronizer *sync = [me synchronizerFor:renderer];
        if (!loaded || !sync || !(sync.rate > 0)) return NO;
        return mx_wants_more(Seconds(sync.currentTime), loaded.doubleValue, me->_songEnd + me->_offset) != 0;
    }
}

+ (void)rendererWillFlush:(AVSampleBufferAudioRenderer *)renderer {
    if (![self isOurs:renderer]) [[self shared] flushed:renderer];
}

+ (float)volumeFor:(AVSampleBufferAudioRenderer *)renderer wanted:(float)volume {
    if ([self isOurs:renderer]) return volume;
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        [me->_wanted setObject:@(volume) forKey:renderer];
        [me->_renderers addObject:renderer];
        return volume * me->_gain;
    }
}

+ (void)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer added:(id)renderer {
    if ([self isOurs:synchronizer] || ![renderer isKindOfClass:[AVSampleBufferAudioRenderer class]]) return;
    MXSmoothChanges *me = [self shared];
    @synchronized (me) { [me->_synchronizerOf setObject:synchronizer forKey:renderer]; }
}

+ (void)synchronizerWillChange:(AVSampleBufferRenderSynchronizer *)synchronizer time:(CMTime)time {
    if (![self isOurs:synchronizer]) [[self shared] synchronizer:synchronizer willMoveTo:time];
}

static __thread BOOL sStarting = NO; // our own start of YouTube's player, which goes through the hooks again

static void StartAt(AVSampleBufferRenderSynchronizer *sync, float rate, CMTime time, CMTime host) {
    sStarting = YES;
    ((void (*)(id, SEL, float, CMTime, CMTime))objc_msgSend)(sync, @selector(setRate:time:atHostTime:), rate, time, host);
    sStarting = NO;
}

+ (BOOL)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer starts:(float)rate time:(CMTime)time by:(NSString *)call {
    if (sStarting || ![self isEnabled] || [self isOurs:synchronizer] || ![MXOpening isPossible]) return NO;
    CMTime at = kCMTimeInvalid;
    if (![[self shared] synchronizer:synchronizer starts:rate time:&time by:call at:&at]) return NO;
    StartAt(synchronizer, rate, time, at);
    return YES;
}

+ (void)videoFrameShown { sLastVideoFrame = CACurrentMediaTime(); }

+ (void)playbackStartedFromPlaylist:(NSString *)playlistId {
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        // Album playlists on YouTube Music start with OLAK5uy_.
        me->_albumQueue = [playlistId hasPrefix:@"OLAK5uy_"];
        me->_queueAlbum = nil;
    }
}

#pragma mark The song playing

- (AVSampleBufferRenderSynchronizer *)synchronizerFor:(AVSampleBufferAudioRenderer *)renderer {
    return renderer ? [_synchronizerOf objectForKey:renderer] : nil;
}

- (void)tick:(YTPlayerViewController *)player {
    NSString *videoId = [player currentVideoID];
    double now = [player currentVideoMediaTime], total = player.currentVideoTotalMediaTime;
    if (!videoId.length || !isfinite(now)) return;
    NSString *album = now > 5 ? [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPMediaItemPropertyAlbumTitle] : nil;
    NSArray *measure = nil;
    double measureOffset = NAN, measureEnd = NAN;
    BOOL arm = NO;
    MXChange change;
    @synchronized (self) {
        _player = player;
        if (![videoId isEqualToString:_videoId]) [self songStarted:videoId at:now];
        if ([album isKindOfClass:[NSString class]] && album.length && !_album) _album = album;

        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_keptFrom];
        if (sync && sync.rate > 0 && now > 0.2) { // its time stands still at 0 while a start is held
            double offset = Seconds(sync.currentTime) - now;
            if (isfinite(offset) && (!isfinite(_offset) || fabs(offset - _offset) > 0.25)) _offset = offset;
        }
        _songEnd = total > 0 && isfinite(total) ? total : NAN;
        _fade = _songEnd <= kLongestSong ? mx_fade_length(_songEnd) : 0;
        _keepFrom = isfinite(_offset) && isfinite(_songEnd) ? _songEnd + _offset - kKeepSeconds : NAN;
        [self dropKeptBefore:_keepFrom];

        if (_change == MXChangeNone && !_settled && _fade > 0 && isfinite(_songEnd)) {
            if (!isfinite(_loadedLeft) && isfinite(_offset) && _keptEnd >= _songEnd + _offset - 0.5) _loadedLeft = _songEnd - now;
            // Measure the silence at the end once YouTube has the end loaded; again if there
            // was sound right up to the last of it and more has come since.
            BOOL wanted = !_measured || (_measures < kMeasures
                && mx_measure_again(_soundEnd > 0 ? _soundEnd + _offset : -1, _measuredTo, _keptEnd));
            if (!_measuring && wanted && now >= _songEnd - kKeepSeconds - 3 && isfinite(_offset)
                && _keptEnd >= _songEnd + _offset - 1.0) {
                _measuring = YES;
                _measures++;
                _measuredTo = _keptEnd;
                double from = _songEnd + _offset - kMeasureSeconds;
                measure = [self keptFrom:from];
                measureOffset = _offset;
                measureEnd = _songEnd;
            }
            double end = _fadeEnd > 0 ? _fadeEnd : _songEnd;
            arm = now >= end - _fade - _lead - 3;
        }
        if (arm) _armed = YES;
        change = _change;
    }
    if (measure.count) {
        NSString *song = videoId;
        double offset = measureOffset, songEnd = measureEnd;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            double fades, end = SoundEndOf(measure, &fades); // renderer clock
            dispatch_async(dispatch_get_main_queue(), ^{
                @synchronized (self) {
                    if (![song isEqualToString:self->_videoId]) return;
                    self->_measuring = NO;
                    self->_measured = YES;
                    self->_soundEnd = end > 0 ? MAX(end - offset, songEnd - kLongestCut) : -1;
                    self->_fadeEnd = self->_soundEnd > 0 && fades > 0 ? MAX(fades - offset, songEnd - kLongestCut) : self->_soundEnd;
                    self->_cut = self->_soundEnd > 0 ? songEnd - self->_soundEnd : 0;
                }
            });
        });
    }
    if (arm || change != MXChangeNone) [self startTimer];
}

- (void)songStarted:(NSString *)videoId at:(double)now {
    _previousAlbum = _album;
    _album = nil;
    _videoId = videoId;
    _offset = NAN;
    _soundEnd = _fadeEnd = -1;
    _startedAt = now;
    _measuring = _measured = _settled = _armed = NO;
    _measures = 0;
    _measuredTo = _loadedLeft = NAN;
    _cut = 0;
    // What was kept belongs to the song before, unless YouTube has flushed since.
    if (CACurrentMediaTime() - _lastFlush > 5) [self clearKept];
}

- (void)clearKept {
    [_kept removeAllObjects];
    _keptEnd = -INFINITY;
}

- (void)dropKeptBefore:(double)from {
    if (!isfinite(from)) return;
    NSUInteger drop = 0;
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (end >= from) break;
        drop++;
    }
    if (drop) [_kept removeObjectsInRange:NSMakeRange(0, drop)];
}

- (NSArray *)keptFrom:(double)from {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (end > from) [out addObject:item];
    }
    return out;
}

- (void)renderer:(AVSampleBufferAudioRenderer *)renderer enqueues:(CMSampleBufferRef)buffer {
    double start, end;
    MXBufferSpan(buffer, &start, &end);
    if (!isfinite(start)) return;
    NSArray *intro = nil;
    MXSegment *measure = nil;
    MXOpening *opening = nil;
    BOOL mute = NO;
    @synchronized (self) {
        [_renderers addObject:renderer];
        // A player YouTube hasn't set the volume of plays at full volume: during a
        // change it gets the gain at once, so the next song can't come in loud.
        mute = _gain < 1 && ![_wanted objectForKey:renderer];
        if (_change == MXChangeLeaving) {
            NSNumber *before = [_lastEndOf objectForKey:renderer];
            MXSegment *segment = [_segments objectForKey:renderer];
            if (!segment || mx_new_timeline(segment->last, start)) {
                BOOL carriesOn = !segment && before && !mx_new_timeline(before.doubleValue, start);
                segment = [MXSegment new];
                segment->first = segment->last = start;
                segment->soundStart = NAN;
                segment->host = CACurrentMediaTime();
                segment->candidate = !carriesOn; // more of what was loaded before isn't the next song
                segment->intro = [NSMutableArray array];
                if (segment->candidate && [MXOpening isPossible]) segment->opening = [MXOpening new];
                [_segments setObject:segment forKey:renderer];
            }
            segment->last = MAX(segment->last, end);
            opening = segment->opening;
            if (segment->candidate && !segment->measuring && start < segment->first + MX_INTRO_SECONDS) {
                CMSampleBufferRef copy = MXCopyBuffer(buffer);
                if (copy) [segment->intro addObject:(__bridge_transfer id)copy];
                if (end >= segment->first + MX_INTRO_SECONDS) {
                    segment->measuring = YES;
                    intro = [segment->intro copy];
                    [segment->intro removeAllObjects];
                    measure = segment;
                }
            }
        }
        if (_change == MXChangeFading && renderer == _openingOf) opening = _opening;
        [_lastEndOf setObject:@(end) forKey:renderer];
        // Keep the song's ending: copies of what YouTube loads past the keep point.
        if (renderer != _keptFrom) {
            _keptFrom = renderer;
            [self clearKept];
        }
        if (!isfinite(_keepFrom) || end >= _keepFrom) {
            CMSampleBufferRef copy = MXCopyBuffer(buffer);
            if (copy) {
                if (start < _keptEnd - 0.5) [self clearKept]; // went back without a flush
                [_kept addObject:(__bridge_transfer id)copy];
                _keptEnd = MAX(_keptEnd, end);
                if (_kept.count > kMaxKept) [_kept removeObjectsInRange:NSMakeRange(0, _kept.count - kMaxKept)];
            }
        }
    }
    if (mute) [renderer setVolume:1]; // through the hook, which adds the gain
    if (opening) {
        CMSampleBufferRef copy = MXCopyBuffer(buffer);
        if (copy) {
            [opening add:copy];
            CFRelease(copy);
        }
    }
    if (intro.count) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL decoded = NO;
            double at = SoundStartOf(intro, &decoded);
            @synchronized (self) {
                measure->soundStart = at;
                measure->measured = decoded; // undecodable counts as not measured: half a second in
            }
        });
    }
}

- (void)flushed:(AVSampleBufferAudioRenderer *)renderer {
    BOOL abandon = NO;
    @synchronized (self) {
        _lastFlush = CACurrentMediaTime();
        [_lastEndOf removeObjectForKey:renderer];
        if (renderer == _keptFrom) [self clearKept];
        if (_change == MXChangeLeaving) [_segments removeObjectForKey:renderer]; // what comes next is new
        abandon = (_change == MXChangeSyncing || _change == MXChangeSwapping) && renderer == _leaving;
    }
    if (abandon) dispatch_async(dispatch_get_main_queue(), ^{ [self abandon:@"YouTube's player started over"]; });
}

- (void)synchronizer:(AVSampleBufferRenderSynchronizer *)sync willMoveTo:(CMTime)time {
    NSString *abandon = nil, *cancel = nil;
    @synchronized (self) {
        double to = Seconds(time), was = Seconds(sync.currentTime);
        BOOL jump = isfinite(to) && isfinite(was) && fabs(to - was) > 0.5;
        if (!jump) return;
        if (sync == _heldSync && fabs(to - Seconds(_heldTime)) < 0.01) return; // its held start, again
        // A seek in the song playing (also one that stops a handover before YouTube
        // moved on): Apple's cold-start rule looks at where it starts again.
        BOOL before = _change == MXChangeNone || _change == MXChangeSyncing || _change == MXChangeSwapping;
        if (before && sync == [self synchronizerFor:_keptFrom] && isfinite(_offset)) {
            _startedAt = to - _offset;
            _settled = NO;
        }
        if ((_change == MXChangeSyncing || _change == MXChangeSwapping) && sync == _leavingSync) abandon = @"you sought or skipped";
        if (_change == MXChangeFading && sync == _inSync) cancel = @"stopped: you sought or skipped during the fade";
    }
    if (abandon) dispatch_async(dispatch_get_main_queue(), ^{ [self abandon:abandon]; });
    if (cancel) dispatch_async(dispatch_get_main_queue(), ^{ [self finish:cancel]; });
}

// The latest fresh run of buffers for that player. Called locked.
- (MXSegment *)candidateOn:(AVSampleBufferRenderSynchronizer *)sync {
    MXSegment *latest = nil;
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *one = [_segments objectForKey:renderer];
        if (one->candidate && [self synchronizerFor:renderer] == sync && (!latest || one->host > latest->host)) latest = one;
    }
    return latest;
}

// YouTube starts the next song the moment it's ready, which is up to a second off. When
// that's early, its clock is set to reach the start exactly when the song is due.
// Returns whether to set it, from `time` at the host time `at`.
- (BOOL)synchronizer:(AVSampleBufferRenderSynchronizer *)sync starts:(float)rate time:(CMTime *)time by:(NSString *)call at:(CMTime *)at {
    float was = sync.rate;
    CMTime current = sync.currentTime;
    CMClockRef host = CMClockGetHostTimeClock();
    CMTime now = CMClockGetTime(host);
    @synchronized (self) {
        if (_change != MXChangeLeaving && _change != MXChangeFading) return NO;
        if (_heldFor > 0 && sync == _heldSync) {
            double left = Seconds(_heldHost) - Seconds(now);
            if (!(rate > 0)) { // stopped while it waits: by you, or because it doesn't like to wait
                if (left > 0 && !(_heldLeft > 0)) {
                    _heldLeft = left;
                    _heldStopped = Seconds(now);
                }
                return NO;
            }
            BOOL moved = CMTIME_IS_NUMERIC(*time) && fabs(Seconds(*time) - Seconds(_heldTime)) > 0.01;
            if (_heldLeft > 0) {
                left = _heldLeft;
                _heldLeft = 0;
                if (moved) return NO;
                if (Seconds(now) - _heldStopped < kOwnStop) {
                    _holdsOff = YES;
                    Note(@"YouTube stopped the next song while its start was held: starts aren't held any more until the app starts again");
                    return NO;
                }
                _heldHost = CMTimeAdd(now, CMTimeMakeWithSeconds(left, 1000000000)); // you paused: what was left of the wait
            } else if (moved || !(left > 0)) return NO; // somewhere else, or it has started
            else _heldAgain++;
            *time = _heldTime;
            *at = _heldHost;
            return YES;
        }
        if (_change != MXChangeLeaving || _startSeen || !(rate > 0) || was > 0) return NO;
        MXSegment *segment = [self candidateOn:sync];
        CMTime from = CMTIME_IS_NUMERIC(*time) ? *time : current;
        double start = Seconds(from), oldEnd = _leavingEnd + _leavingOffset;
        // The old song's own last moments, on its way out.
        if (sync == _leavingSync && start > oldEnd - 30 && start < oldEnd + 0.3) return NO;
        _startSeen = YES;
        _startFrom = start;
        double tau = [_tail now] - _leavingOffset, due = mx_next_due(_endOfFade, _fadeLength);
        double wait = mx_start_wait(tau, due, segment ? segment->soundStart - start : NAN);
        _heldToSound = segment && isfinite(segment->soundStart);
        NSString *why = _holdsOff ? @"it stopped when held before" : !segment ? @"its audio wasn't there yet"
            : segment->last - start < kLeastLoaded ? @"too little of it was loaded" : !(fabsf(rate - 1) < 0.01f) ? @"not at normal speed"
            : !(start >= 0) ? @"its clock is unknown" : !(wait > 0) ? @"it's due already" : nil;
        _startNote = [NSString stringWithFormat:@"YouTube started it (%@) %.2f s %@, %.1f s of it loaded, its sound %@; %@", call,
                      fabs(due - tau), due >= tau ? @"before it's due" : @"after it was due", segment ? segment->last - segment->first : 0,
                      segment && isfinite(segment->soundStart) ? [NSString stringWithFormat:@"%.2f s in", segment->soundStart - start] : @"not measured yet",
                      why ? [@"not held: " stringByAppendingString:why] : [NSString stringWithFormat:@"held %.2f s", wait]];
        if (why) return NO;
        _heldSync = sync;
        _heldTime = from;
        _heldHost = CMTimeAdd(now, CMTimeMakeWithSeconds(wait, 1000000000));
        _heldFor = wait;
        *time = _heldTime;
        *at = _heldHost;
        return YES;
    }
}

// YouTube starts a song with only its first second loaded, and where its sound begins is
// known a moment later. Its start is still ahead then, so it's moved to fit.
- (void)moveHeldStart {
    AVSampleBufferRenderSynchronizer *sync;
    CMTime time, at;
    @synchronized (self) {
        sync = _heldSync;
        if (_change != MXChangeLeaving || !sync || !(_heldFor > 0) || _heldToSound || _heldLeft > 0) return;
        MXSegment *segment = [self candidateOn:sync];
        if (!segment || !(segment->measured || isfinite(segment->soundStart))) return;
        _heldToSound = YES;
        CMTime now = CMClockGetTime(CMClockGetHostTimeClock());
        double soundIn = mx_arrival_target(segment->first, segment->soundStart, segment->measured) - Seconds(_heldTime);
        double left = Seconds(_heldHost) - Seconds(now);
        double wait = MAX(kMoveAhead, mx_start_wait([_tail now] - _leavingOffset, mx_next_due(_endOfFade, _fadeLength), soundIn));
        if (left <= kMoveAhead || fabs(wait - left) < 0.001) return;
        _heldFor += wait - left;
        _heldHost = CMTimeAdd(now, CMTimeMakeWithSeconds(wait, 1000000000));
        _startNote = [_startNote stringByAppendingFormat:@", then %.2f s in all, once its sound was found %.2f s in", _heldFor, soundIn];
        time = _heldTime;
        at = _heldHost;
    }
    StartAt(sync, 1, time, at);
    // Set outside the lock, so you may have paused in that very moment: then it stays paused.
    BOOL stopped;
    @synchronized (self) { stopped = _heldLeft > 0; }
    if (stopped) sync.rate = 0;
}

#pragma mark Deciding

- (void)startTimer {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(kStepSeconds * NSEC_PER_SEC), NSEC_PER_MSEC * 5);
    __weak MXSmoothChanges *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf step]; });
    dispatch_resume(_timer);
}

- (void)stopTimer {
    if (!_timer) return;
    dispatch_source_cancel(_timer);
    _timer = nil;
}

- (void)step {
    if (![MXSmoothChanges isEnabled]) { [self finish:@"turned off"]; [self stopTimer]; return; }
    MXChange change;
    @synchronized (self) { change = _change; }
    switch (change) {
        case MXChangeNone: [self stepPlaying]; break;
        case MXChangeSyncing: [self stepSyncing]; break;
        case MXChangeSwapping: [self stepSwapping]; break;
        case MXChangeLeaving:
        case MXChangeFading: [self stepChanging]; break;
    }
}

// Why this song is left alone, or nil.
- (NSString *)leaveAloneBecause {
    if (CACurrentMediaTime() - sLastVideoFrame < 1.5) return @"a video is showing";
    NSString *album = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPMediaItemPropertyAlbumTitle];
    if (![album isKindOfClass:[NSString class]] || !album.length) album = nil;
    @synchronized (self) {
        if (_albumQueue) {
            if (!_queueAlbum) _queueAlbum = album;
            if (!album || !_queueAlbum || [album isEqualToString:_queueAlbum]) return @"an album played in order";
            _albumQueue = NO; // the album is over: YouTube went on to other music
        }
        if (album && [album isEqualToString:_previousAlbum]) return @"songs of one album in a row";
    }
    return nil;
}

- (void)stepPlaying {
    YTPlayerViewController *player;
    mx_handover handover;
    double now, songEnd, end, soundEnd;
    NSString *videoId;
    BOOL measuring;
    @synchronized (self) {
        if (!_armed || _settled) { _armed = NO; [self stopTimer]; return; }
        player = _player;
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_keptFrom];
        // Only while it plays: never start a change while you've paused.
        if (!sync || !(sync.rate > 0) || !isfinite(_offset)) return;
        now = Seconds(sync.currentTime) - _offset;
        songEnd = _songEnd;
        videoId = _videoId;
        // Early enough for the next song to be in when it's due.
        handover = mx_handover_at(now, _startedAt, _fadeEnd, _songEnd, _fade, _lead);
        end = _fadeEnd > 0 && _fadeEnd <= _songEnd ? _fadeEnd : _songEnd;
        soundEnd = _soundEnd > 0 && _soundEnd <= _songEnd ? _soundEnd : _songEnd;
        measuring = _measuring;
    }
    switch (handover.kind) {
        case MX_HANDOVER_WAIT:
            return;
        case MX_HANDOVER_NONE:
            [self settle:@"playback started right by the end"];
            return;
        case MX_HANDOVER_JUMP: {
            if (now < soundEnd - MX_FADE_MIN_SECONDS) return; // its own fade-out can still be heard
            NSString *why = [self leaveAloneBecause];
            [self settle:why];
            if (why) return;
            Note([NSString stringWithFormat:@"cut %.1f s of silence at the end, no fade", songEnd - now]);
            [[YTMUListenLog shared] songEndingByItself:videoId];
            [player seekToTime:songEnd]; // only silence is left: YouTube goes on as if it had ended
            return;
        }
        case MX_HANDOVER_FADE:
            // Still finding where its sound ends: wait for that while there's time.
            if (measuring && now < end - kLastMoment) return;
            [self handOver:handover.fade at:now player:player];
            return;
    }
}

- (void)settle:(NSString *)why {
    @synchronized (self) {
        if (why && !_settled) Note([NSString stringWithFormat:@"none: %@", why]);
        _settled = YES;
        _armed = NO;
    }
}

// The old song's ending, as YouTube loaded it, from the first buffer at or after
// `from` up to the song's end (YouTube may have the next song after it).
- (NSArray *)endingFrom:(double)from {
    NSMutableArray *out = [NSMutableArray array];
    double songEnd = _songEnd + _offset;
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (!out.count && start < from) continue;
        if (start >= songEnd + 0.3) break;
        [out addObject:item];
    }
    return out;
}

// Like Apple's player handing over between two prepared items: our player starts
// on the old song's ending, silent and in step with YouTube's; the sound moves
// across; only then is YouTube told to go on, where nobody can hear it.
- (void)handOver:(double)fade at:(double)now player:(YTPlayerViewController *)player {
    NSString *why = [self leaveAloneBecause];
    if (why) { [self settle:why]; return; }
    NSArray *ending;
    float volume;
    AVSampleBufferAudioRenderer *leaving;
    AVSampleBufferRenderSynchronizer *leavingSync;
    double songEnd, endOfFade, soundEnd, offset, ahead, silence, loadedLeft, lead, hold;
    @synchronized (self) {
        leaving = _keptFrom;
        leavingSync = [self synchronizerFor:leaving];
        double clock = Seconds(leavingSync.currentTime);
        offset = _offset;
        songEnd = _songEnd;
        soundEnd = _soundEnd > 0 && _soundEnd <= _songEnd ? _soundEnd : _songEnd;
        endOfFade = _fadeEnd > 0 && _fadeEnd <= _songEnd ? _fadeEnd : _songEnd;
        lead = _lead;
        hold = mx_handover_hold(now, endOfFade, fade, lead);
        ahead = _keptEnd - clock;
        silence = _cut;
        loadedLeft = _loadedLeft;
        double from = clock + kSyncAhead;
        ending = isfinite(clock) && isfinite(offset) ? [self endingFrom:from] : @[];
        double first = NAN, last = NAN, ignored;
        if (ending.count) {
            MXBufferSpan((__bridge CMSampleBufferRef)ending.firstObject, &first, &ignored);
            MXBufferSpan((__bridge CMSampleBufferRef)ending.lastObject, &ignored, &last);
        }
        // Our player needs all of it: from just ahead of YouTube's to where the fade ends.
        if (!player || !(first < from + 0.5) || !(last >= endOfFade + offset - 0.1)) {
            if (player && isfinite(clock) && now < endOfFade - kLastMoment) return; // still time for YouTube to load it
            _settled = YES;
            _armed = NO;
            Note(!isfinite(clock) ? @"none: the player's clock wasn't found"
                 : [NSString stringWithFormat:@"none: the song's ending wasn't loaded in time (%.1f s ahead)", ahead]);
            return;
        }
        NSNumber *wanted = leaving ? [_wanted objectForKey:leaving] : nil;
        volume = wanted ? wanted.floatValue : 1;
        _settled = YES;
        _armed = NO;
    }
    MXTail *tail = [[MXTail alloc] initWithBuffers:ending volume:volume];
    if (![tail startWith:leavingSync.timebase correction:0]) {
        [tail stop];
        Note(@"none: our player couldn't be started in step");
        return;
    }
    @synchronized (self) {
        _tail = tail;
        _ending = ending;
        _tailVolume = volume;
        _syncTries = 1;
        _syncCorrection = 0;
        _change = MXChangeSyncing;
        _changeAt = _stepAt = CACurrentMediaTime();
        _silentAt = 0;
        _leaving = leaving;
        _leavingSync = leavingSync;
        _leavingId = _videoId;
        _leavingEnd = songEnd;
        _leavingOffset = offset;
        _endOfFade = endOfFade;
        _fadeLength = fade;
        _hold = hold;
        [_segments removeAllObjects];
        _inSync = nil;
        _incomingId = nil;
        [self forgetStart];
    }
    Note([NSString stringWithFormat:@"handover at %.1f of %.1f s, next song due in %.2f s (lead %.2f s, held %.2f s): fade %.1f s, own fade-out %.1f s, silence cut %.1f s, loaded %.1f s ahead, all of it %.1f s before the end",
          now, songEnd, mx_next_due(endOfFade, fade) - now, lead, hold, fade, soundEnd - endOfFade, silence, ahead, loadedLeft]);
    [self startTimer];
}

// Called locked.
- (void)forgetStart {
    _startSeen = _heldToSound = _inStepOnce = _handedBack = _landed = _pauseNoted = NO;
    _startNote = nil;
    _heldSync = nil;
    _heldFor = _heldLeft = _carried = _lastStep = 0;
    _pausedAt = _resumedAt = _changeStep = _pausedFor = _lastPause = 0;
    _tailKeep = _openingKeep = (mx_keep){0};
    _apart = _startFrom = NAN;
    _heldAgain = 0;
    _opening = nil;
    _openingOf = nil;
    _soundAt = NAN;
}

- (BOOL)stillOn:(NSString *)videoId {
    NSString *now = nil;
    @try { now = [_player currentVideoID]; } @catch (__unused NSException *e) {}
    return !now.length || [now isEqualToString:videoId];
}

// Our player plays silently: once its first buffer is underway, check it's in
// step with YouTube's; if not, try again from a little later.
- (void)stepSyncing {
    MXTail *tail;
    AVSampleBufferRenderSynchronizer *theirs;
    CFTimeInterval since;
    NSString *leavingId;
    int tries;
    BOOL fading = NO;
    @synchronized (self) {
        tail = _tail;
        theirs = _leavingSync;
        since = CACurrentMediaTime() - _stepAt;
        leavingId = _leavingId;
        tries = _syncTries;
        // The old song is already fading, still on YouTube's player.
        double outgoing = mx_outgoing_gain(Seconds(theirs.currentTime) - _leavingOffset, _endOfFade, _fadeLength);
        if (fabs(_gain - outgoing) > 0.001) { _gain = (float)outgoing; fading = YES; }
    }
    if (!theirs || !(theirs.rate > 0)) { [self abandon:@"you paused"]; return; }
    if (![self stillOn:leavingId]) { [self abandon:@"you skipped"]; return; }
    if (fading) [self applyGain];
    if (![tail isUnderway]) {
        if (since > kSyncWait) [self abandon:@"our player didn't start"];
        return;
    }
    double off = MXClocksApart(tail.synchronizer, theirs);
    // In step; or close enough after every try (a 0.1 s swap that far apart is barely heard).
    BOOL close = isfinite(off) && (fabs(off) <= MX_SYNC_TOLERANCE || (tries >= MX_SYNC_TRIES && fabs(off) <= MX_SYNC_LAST_CHANCE));
    if (close) {
        @synchronized (self) {
            _change = MXChangeSwapping;
            _stepAt = CACurrentMediaTime();
        }
        Note([NSString stringWithFormat:@"in step with YouTube's player: %.1f ms apart (try %d, %@ start)",
              off * 1000, tries, tail.timed ? @"timed" : @"plain"]);
        return;
    }
    if (tries >= MX_SYNC_TRIES || !isfinite(off) || fabs(off) > 0.5) {
        [self abandon:[NSString stringWithFormat:@"our player wasn't in step (%.0f ms apart after %d tries)",
                       isfinite(off) ? off * 1000 : NAN, tries]];
        return;
    }
    // Again from a little later, moved by how far off it was.
    NSArray *ending;
    float volume;
    double correction;
    @synchronized (self) {
        _syncCorrection += off;
        correction = _syncCorrection;
        double from = Seconds(theirs.currentTime) + kSyncAhead;
        NSMutableArray *later = [NSMutableArray array];
        for (id item in _ending) {
            double start, end;
            MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
            if (later.count || start >= from) [later addObject:item];
        }
        ending = later;
        volume = _tailVolume;
    }
    [tail stop];
    MXTail *again = ending.count ? [[MXTail alloc] initWithBuffers:ending volume:volume] : nil;
    if (![again startWith:theirs.timebase correction:correction]) {
        [again stop];
        @synchronized (self) { _tail = nil; }
        [self abandon:@"our player couldn't be started in step again"];
        return;
    }
    @synchronized (self) {
        _tail = again;
        _syncTries++;
        _stepAt = CACurrentMediaTime();
    }
}

// The same sound plays on both, in step: it moves across to ours over 0.1 s, so
// the moment can't be heard. Then YouTube, silent now, is told to go on.
- (void)stepSwapping {
    MXTail *tail;
    AVSampleBufferRenderSynchronizer *theirs;
    YTPlayerViewController *player;
    NSString *leavingId;
    double f, outgoing, songEnd;
    CFTimeInterval host = CACurrentMediaTime();
    @synchronized (self) {
        tail = _tail;
        theirs = _leavingSync;
        player = _player;
        leavingId = _leavingId;
        f = (host - _stepAt) / kSwapSeconds;
        outgoing = mx_outgoing_gain([tail now] - _leavingOffset, _endOfFade, _fadeLength);
        songEnd = _leavingEnd;
    }
    if (!theirs || !(theirs.rate > 0)) { [self abandon:@"you paused"]; return; }
    if (!player || ![self stillOn:leavingId]) { [self abandon:@"you skipped"]; return; }
    double youtube, ours;
    mx_swap_gains(f, outgoing, &youtube, &ours);
    @synchronized (self) { _gain = (float)youtube; }
    [tail setGain:ours];
    [self applyGain];
    if (f < 1) return;
    @synchronized (self) {
        // One more step at silence, so YouTube's player is quiet before it moves; and
        // not before it's time, so the next song comes in when it's due.
        if (!_silentAt) { _silentAt = host; return; }
        if (host - _silentAt < MAX(kStepSeconds, _hold)) return;
        _hold = MAX(0, host - _silentAt - kStepSeconds); // what it really took
        _change = MXChangeLeaving;
        _seekAt = _stepAt = host;
        _gain = 0;
        mx_clock_start(&_clock, [tail now] - _leavingOffset, host);
    }
    [[YTMUListenLog shared] songEndingByItself:leavingId];
    [player seekToTime:songEnd]; // YouTube goes on as if the song had ended
}

// The old song plays on ours, fading on its own time; the next song rises on
// YouTube's from the moment its sound starts, when the old one is already sinking.
- (void)stepChanging {
    MXTail *tail;
    CFTimeInterval host = CACurrentMediaTime();
    NSString *videoId = nil, *why = nil, *note = nil;
    double mediaTime = NAN, out = 1, in = 0, tau;
    BOOL done = NO, paused = NO;
    MXChange change;
    @try {
        videoId = [_player currentVideoID];
        mediaTime = [_player currentVideoMediaTime];
    } @catch (__unused NSException *e) {}
    [self moveHeldStart];
    @synchronized (self) {
        tail = _tail;
        BOOL playing = !(_change == MXChangeFading && _inSync && !(_inSync.rate > 0));
        [self notePause:!playing host:host];
        tau = mx_clock_step(&_clock, [tail now] - _leavingOffset, tail.end - _leavingOffset, host, playing);
        paused = !playing;
        if (_change == MXChangeLeaving) {
            out = mx_outgoing_gain(tau, _endOfFade, _fadeLength);
            note = [self arrivalAt:tau host:host videoId:videoId mediaTime:mediaTime];
            if (!note && host - _seekAt > _lead + kNewSongWait) { done = YES; why = @"ended: the next song didn't start"; }
        }
        if (_change == MXChangeFading) {
            mx_overlap_gains(&_plan, tau, &out, &in);
            if (!videoId.length) {} // unknown for a moment
            else if (!_incomingId) { if (![videoId isEqualToString:_leavingId]) _incomingId = videoId; }
            else if (![videoId isEqualToString:_incomingId]) { done = YES; why = @"stopped: you skipped during the fade"; } // also back to the song before
        }
        if (host - _changeAt - _pausedFor > kLongestChange) { done = YES; why = @"ended: took too long"; }
        if (_pausedAt && host - _pausedAt > kLongestPause) { done = YES; why = @"ended: paused for long"; }
        change = _change;
        // With our player in it, stepOpening works out YouTube's part.
        if (!done && !(change == MXChangeFading && _opening && _inSync)) _gain = (float)in;
    }
    if (note) Note(note);
    if (!done && change == MXChangeFading) {
        [self stepTail:tail host:host paused:paused];
        [self checkLanding:tail host:host];
        BOOL ours = [self stepOpening:in at:tau host:host paused:paused];
        done = !ours && out <= 0 && in >= 1;
    }
    if (done) { [self finish:why]; return; }
    [tail setGain:out];
    [self applyGain];
}

// Keeps count of pauses, so they don't count as part of the change. Called locked.
- (void)notePause:(BOOL)paused host:(CFTimeInterval)host {
    if (paused) {
        if (!_pausedAt) _pausedAt = host;
        else _pausedFor += host - _changeStep;
    } else if (_pausedAt) {
        _lastPause = host - _pausedAt;
        _pausedAt = 0;
        _resumedAt = host;
        _pauseNoted = NO;
        _tailKeep = _openingKeep = (mx_keep){0};
    }
    _changeStep = host;
}

// The old song pauses with the next one, and goes on exactly as far from it as it was:
// two players started again one after the other can be a quarter of a second off.
- (void)stepTail:(MXTail *)tail host:(CFTimeInterval)host paused:(BOOL)paused {
    if (paused) { [tail setPaused:YES]; return; }
    AVSampleBufferRenderSynchronizer *theirs;
    double apart, off;
    mx_keep_action action = MX_KEEP_FINE;
    BOOL running = tail.synchronizer.rate > 0;
    NSString *note = nil;
    @synchronized (self) {
        theirs = _inSync;
        off = running && theirs.rate > 0 ? MXClocksApart(tail.synchronizer, theirs) : NAN;
        if (!isfinite(_apart)) _apart = off;
        apart = _apart;
        if (_resumedAt && running && isfinite(apart)) action = mx_keep_step(&_tailKeep, off - apart, host);
        if (_resumedAt && !_pauseNoted && host - _resumedAt > kAfterPause) {
            _pauseNoted = YES;
            note = [NSString stringWithFormat:@"went on after a pause of %.1f s: the old song %.1f ms from its place%@", _lastPause, (off - apart) * 1000,
                    _opening && !_handedBack ? [NSString stringWithFormat:@", our player for the next one %.1f ms", [_opening offFrom:theirs] * 1000] : @""];
        }
    }
    if ((!running || action == MX_KEEP_ALIGN) && !MXFollowClock(tail.synchronizer, theirs, apart, kCMTimeInvalid)) [tail setPaused:NO];
    if (note) Note(note);
}

// Whether the next song is in, at `tau` on the change's clock. If so, plans the
// fades and returns a line for the test log. Called locked.
- (NSString *)arrivalAt:(double)tau host:(CFTimeInterval)host videoId:(NSString *)videoId mediaTime:(double)mediaTime {
    // The latest fresh run of buffers on one of YouTube's players, playing, at its sound.
    MXSegment *latest = nil;
    AVSampleBufferAudioRenderer *on = nil;
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *segment = [_segments objectForKey:renderer];
        if (segment->candidate && (!latest || segment->host > latest->host)) { latest = segment; on = renderer; }
    }
    double soundAgo = NAN, firstAgo = NAN;
    AVSampleBufferRenderSynchronizer *inSync = nil;
    NSString *how = nil;
    if (latest) {
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:on];
        double clock = MXClockNow(sync);
        BOOL moving = _heldFor > 0 && !_heldToSound && (latest->measured || isfinite(latest->soundStart)); // its start is about to be moved
        // Known before its sound starts, so everything can be set to that moment.
        double left = sync.rate > 0 && !moving ? mx_arrives_in(clock, latest->first, latest->soundStart, latest->measured) : NAN;
        if (isfinite(left)) {
            if (isfinite(_startFrom)) left = MAX(left, _startFrom - clock);
            soundAgo = -left;
            firstAgo = clock - latest->first;
            inSync = sync;
            _soundAt = clock + left;
            _opening = latest->opening;
            _openingOf = on;
            how = on == _leaving
                ? [NSString stringWithFormat:@"same player, its clock %+.1f s from the old song's end", latest->first - (_leavingEnd + _leavingOffset)]
                : [NSString stringWithFormat:@"new player, its clock from %.1f s", latest->first];
            if (isfinite(latest->soundStart)) how = [how stringByAppendingFormat:@", its sound %.2f s in", latest->soundStart - latest->first];
        } else if (sync.rate > 0 && isfinite(clock)) {
            return nil; // playing; its sound start is still being found
        }
    }
    // Otherwise by the time YouTube shows for it, once that's moving.
    BOOL otherSong = videoId.length && (![videoId isEqualToString:_leavingId] || mediaTime < _leavingEnd - 10);
    if (!how && otherSong && mediaTime >= 0.2 && host - _seekAt > 0.3) {
        soundAgo = 0; // brought in from now, never at once
        firstAgo = mediaTime;
        inSync = [self synchronizerFor:_keptFrom];
        how = [@"found by its time; " stringByAppendingString:[self segmentsForLog]];
    }
    if (!how) return nil;
    // Rises from about now: never at once, even if it was noticed late.
    double arrive = tau - MIN(soundAgo, 0.05);
    _plan = mx_overlap_plan(arrive, _endOfFade, _fadeLength);
    double latency = host - firstAgo - _changeAt - _hold - _heldFor; // without the time held back on purpose
    double lead = _lead;
    [self rememberLatency:latency];
    _change = MXChangeFading;
    _inSync = inSync;
    double early = mx_next_due(_endOfFade, _fadeLength) - arrive;
    if (_startNote) how = [how stringByAppendingFormat:@"; %@", _startNote];
    if (_heldAgain) how = [how stringByAppendingFormat:@", YouTube started it %d more times", _heldAgain];
    return [NSString stringWithFormat:@"next song in %.0f ms after the handover (lead was %.0f ms; %@); %@ by %.2f s, rises over %.1f s, change %.1f s",
            latency * 1000, lead * 1000, how, early >= 0 ? @"early" : @"late", fabs(early), _plan.inLength,
            MAX(_plan.outFrom + _plan.outLength, _plan.inFrom + _plan.inLength) - MIN(_plan.outFrom, _plan.inFrom)];
}

// What YouTube loaded since it was told to go on, for the test log. Called locked.
- (NSString *)segmentsForLog {
    NSMutableArray *parts = [NSMutableArray array];
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *s = [_segments objectForKey:renderer];
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:renderer];
        [parts addObject:[NSString stringWithFormat:@"%@ player %.1f to %.1f s%@, %@", renderer == _leaving ? @"old" : @"new", s->first, s->last,
                          s->candidate ? @"" : @" (carrying on)", !sync ? @"no clock" : sync.rate > 0
                          ? [NSString stringWithFormat:@"at %.1f s", Seconds(sync.currentTime)] : @"stopped"]];
    }
    return parts.count ? [@"loaded since: " stringByAppendingString:[parts componentsJoinedByString:@" and "]] : @"nothing loaded since";
}

// Once: how far from its moment the next song's sound really started.
- (void)checkLanding:(MXTail *)tail host:(CFTimeInterval)host {
    double off;
    @synchronized (self) {
        AVSampleBufferRenderSynchronizer *theirs = _inSync;
        if (_landed || !tail || !theirs || !isfinite(_soundAt) || !(theirs.rate > 0) || MXClockNow(theirs) < _soundAt + 0.1) return;
        if (_resumedAt && host - _resumedAt < kAfterPause) return; // still going back to its place
        _landed = YES;
        // Where the old song was when the new one's sound started, against where it should have been.
        off = MXClocksApart(tail.synchronizer, theirs) - _leavingOffset + _soundAt - mx_next_due(_endOfFade, _fadeLength);
    }
    Note([NSString stringWithFormat:@"the next song's sound started %.1f ms %@ its moment", fabs(off) * 1000, off < 0 ? @"before" : @"after"]);
}

// The next song on our player, its bass held back: takes the sound over while the song
// is still silent, and gives it back to YouTube's once both sound the same. Leaves
// YouTube's part of the volume `in` in _gain. YES while our player has a part in it.
- (BOOL)stepOpening:(double)in at:(double)tau host:(CFTimeInterval)host paused:(BOOL)paused {
    MXOpening *opening;
    AVSampleBufferRenderSynchronizer *theirs;
    double from, length, carried, soundAt;
    BOOL gone;
    float base;
    BOOL handedBack, inStepOnce, start = NO;
    CFTimeInterval passed;
    @synchronized (self) {
        opening = _opening;
        theirs = _inSync;
        if (!opening) return NO;
        gone = !theirs;
        if (gone) _opening = nil;
        start = !_lastStep;
        passed = start ? 0 : host - _lastStep;
        _lastStep = host;
        soundAt = _soundAt;
        from = _plan.inFrom;
        length = _plan.inLength;
        carried = _carried;
        handedBack = _handedBack;
        inStepOnce = _inStepOnce;
        NSNumber *wanted = _openingOf ? [_wanted objectForKey:_openingOf] : nil;
        base = wanted ? wanted.floatValue : 1;
    }
    if (gone) { // nothing left to be in step with, and its new player has the sound already
        [opening stop];
        Note(@"its bass isn't held back any more: YouTube changed its player");
        return NO;
    }
    double clock = MXClockNow(theirs);
    if (start) [opening startWith:theirs risingFrom:clock + from - tau over:length];
    if (paused) {
        [opening pause];
        @synchronized (self) { _gain = (float)((1 - carried) * in); }
        return YES;
    }
    NSString *note = nil, *trouble = nil;
    double off = NAN;
    if (opening.state == MXOpeningFailed) trouble = opening.trouble ?: @"it failed";
    else if (opening.state == MXOpeningPlaying && !handedBack) {
        if (!opening.isUnderway) [opening alignWith:theirs];
        else off = [opening offFrom:theirs];
        if (clock > soundAt + 0.2 && ![opening hasSoundAt:clock + 0.05]) trouble = @"it ran out of sound";
    }
    BOOL inStep = isfinite(off) && fabs(off) <= MX_SYNC_TOLERANCE;
    mx_keep_action keep = MX_KEEP_FINE;
    BOOL whole = [opening isWholeAt:clock];
    @synchronized (self) {
        if (opening.isUnderway && !handedBack) keep = mx_keep_step(&_openingKeep, off, host);
        if (keep == MX_KEEP_GIVE_UP) trouble = trouble ?: [NSString stringWithFormat:@"it wasn't in step (%.0f ms apart)", off * 1000];
        // Never took over in the time it had: the song goes on as it is.
        if (!inStepOnce && !trouble && clock > soundAt + length / 2) trouble = @"it wasn't ready in time";
    }
    if (keep == MX_KEEP_ALIGN) [opening alignWith:theirs];
    if (!handedBack && (trouble || whole)) {
        handedBack = YES;
        note = trouble ? [NSString stringWithFormat:@"its bass isn't held back%@: %@", inStepOnce ? @" any more" : @"", trouble]
                       : [NSString stringWithFormat:@"its bass is back, %.1f s after its sound started: back on YouTube's player, %.1f ms apart (%@)",
                          clock - soundAt, off * 1000, opening.facts];
    } else if (!handedBack && inStep && !inStepOnce) {
        inStepOnce = YES;
        note = [NSString stringWithFormat:@"its bass is held back: on our player %.2f s %@ its sound started, %.1f ms apart (%@)",
                fabs(clock - soundAt), clock < soundAt ? @"before" : @"after", off * 1000, opening.facts];
    }
    double move = passed / kSwapSeconds;
    if (handedBack) carried = MAX(0, carried - move);
    else if (inStepOnce) carried = MIN(1, carried + move);
    // The same sound on both, in step: the two parts add up.
    double youtube, ours;
    mx_swap_gains(carried, in, &youtube, &ours);
    @synchronized (self) {
        _carried = carried;
        _handedBack = handedBack;
        _inStepOnce = inStepOnce;
        _gain = (float)youtube;
    }
    [opening setVolume:(float)(base * ours)];
    if (note) Note(note);
    if (handedBack && carried <= 0) {
        [opening stop];
        @synchronized (self) { _opening = nil; }
        return NO;
    }
    return YES;
}

// Sets every YouTube renderer's volume again, through the hook that adds the gain.
- (void)applyGain {
    NSMutableArray *renderers = [NSMutableArray array];
    NSMutableArray *volumes = [NSMutableArray array];
    @synchronized (self) {
        for (AVSampleBufferAudioRenderer *r in _renderers) {
            NSNumber *wanted = [_wanted objectForKey:r];
            [renderers addObject:r];
            [volumes addObject:wanted ?: @1];
        }
    }
    for (NSUInteger i = 0; i < renderers.count; i++) [renderers[i] setVolume:[volumes[i] floatValue]];
}

// Before YouTube was told to go on: back to how it was; this song ends by itself.
- (void)abandon:(NSString *)why {
    @synchronized (self) {
        if (_change != MXChangeSyncing && _change != MXChangeSwapping) return;
    }
    [self finish:[@"none: " stringByAppendingString:why]];
}

- (void)finish:(NSString *)why {
    MXTail *tail;
    NSMutableArray *openings = [NSMutableArray array];
    @synchronized (self) {
        if (_change == MXChangeNone && _gain == 1) return;
        if (why) Note(why);
        else if (_change == MXChangeFading) Note(@"done");
        tail = _tail;
        _tail = nil;
        _ending = nil;
        _change = MXChangeNone;
        _gain = 1;
        if (_opening) [openings addObject:_opening];
        for (AVSampleBufferAudioRenderer *renderer in _segments) {
            MXOpening *opening = ((MXSegment *)[_segments objectForKey:renderer])->opening;
            if (opening) [openings addObject:opening];
        }
        [_segments removeAllObjects];
        _inSync = nil;
        _incomingId = nil;
        [self forgetStart];
    }
    [tail stop];
    [openings makeObjectsPerformSelector:@selector(stop)];
    [self applyGain];
}

@end
