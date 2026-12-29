#import "MXEnding.h"
#import <objc/message.h>
#import "MXBuffers.h"
#import "MXClocks.h"
#import "MXSmoothChanges.h"
#import "../AIPlaylist/MusicModel/mx_ending.h"

static const double kRunUp = 0.1;       // the decoder's first moments aren't its best
static const double kPiece = 0.1;       // seconds made at once
static const double kAhead = 0.4;       // made this far ahead while the change can still move
static const double kFarAhead = 8;      // ...and once it can't
static const double kDecodedAtOnce = 2; // seconds
static const double kReach = 0.05;      // the shaping looks this far ahead in the song
static const double kEvery = 0.04;      // looks this often whether to make more
static const double kAtOnce = 0.03;     // after its player lost what it had, it's made again from this far ahead

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }

@interface MXEnding ()
@property (atomic) BOOL isReady, stopped;
@property (atomic, copy) NSString *trouble;
@end

@implementation MXEnding {
    AVSampleBufferAudioRenderer *_renderer;
    float _volume;
    double _clockAhead;
    double _underwayFrom;          // its player's clock
    id _observer;
    double _begins, _beganAt;      // until it's started: the song's time at that host time

    // Under the lock
    mx_change _change;
    double _made;                  // the change's clock; what's before is made, or about to be
    BOOL _startSet;                // the next song will be on time: the change stays where it is
    BOOL _settled;                 // ...and it runs

    // On the queue
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    NSArray *_buffers;
    NSUInteger _next;              // of them
    MXDecoder *_decoder;
    CMAudioFormatDescriptionRef _format;
    CMTime _origin;
    double _rate, _loadedTo;       // _loadedTo: its player's clock
    int _channels;
    long long _frame;              // the next one to make
    mx_ending *_sound;
    BOOL _over;
}

- (instancetype)initWithBuffers:(NSArray *)buffers clockAhead:(double)ahead now:(double)now volume:(float)volume change:(mx_change)change {
    if (!buffers.count || !isfinite(ahead) || !isfinite(now) || !(self = [super init])) return nil;
    _buffers = [buffers copy];
    _clockAhead = ahead;
    _begins = now;
    _beganAt = CACurrentMediaTime();
    _volume = volume;
    _change = change;
    _made = _underwayFrom = NAN;
    _origin = kCMTimeInvalid;
    _decoder = [MXDecoder new];
    _decoder.keepsPriming = YES;
    _renderer = [AVSampleBufferAudioRenderer new];
    _synchronizer = [AVSampleBufferRenderSynchronizer new];
    [MXSmoothChanges markOurs:_renderer];
    [MXSmoothChanges markOurs:_synchronizer];
    _renderer.volume = 0; // silent until it plays in step with YouTube's
    // iOS 14.5 and later: start when told, not when it thinks it has enough.
    SEL delays = NSSelectorFromString(@"setDelaysRateChangeUntilHasSufficientMediaData:");
    if ([_synchronizer respondsToSelector:delays]) ((void (*)(id, SEL, BOOL))objc_msgSend)(_synchronizer, delays, NO);
    [_synchronizer addRenderer:_renderer];
    _queue = dispatch_queue_create("musicx.smooth.ending",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(kEvery * NSEC_PER_SEC), NSEC_PER_MSEC * 5);
    __weak MXEnding *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf carryOn]; });
    dispatch_resume(_timer);
    // Headphones plugged in or out: the player drops what it had.
    _observer = [[NSNotificationCenter defaultCenter] addObserverForName:AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification
        object:_renderer queue:nil usingBlock:^(__unused NSNotification *n) { [weakSelf startOver]; }];
    return self;
}

- (void)dealloc {
    if (_timer) dispatch_source_cancel(_timer);
    if (_observer) [[NSNotificationCenter defaultCenter] removeObserver:_observer];
    if (_format) CFRelease(_format);
    mx_ending_free(_sound);
}

- (mx_change)change { @synchronized (self) { return _change; } }

- (double)now {
    if (_synchronizer.rate > 0 || isfinite(_underwayFrom)) return MXClockNow(_synchronizer) - _clockAhead;
    return _begins + CACurrentMediaTime() - _beganAt;
}

#pragma mark Making its sound, on the queue

- (void)carryOn {
    if (self.stopped || self.trouble) return;
    if (_next < _buffers.count) [self decodeMore];
    if (!self.trouble) [self make];
}

- (void)startOver {
    dispatch_async(_queue, ^{
        if (!self->_sound || self.stopped) return;
        long long from = llround((self.now + kAtOnce - (Seconds(self->_origin) - self->_clockAhead)) * self->_rate);
        if (from < self->_frame) self->_frame = MAX(from, 0);
        self->_over = NO;
        [self carryOn];
    });
}

- (void)decodeMore {
    double until = isfinite(_loadedTo) && _loadedTo > 0 ? _loadedTo + kDecodedAtOnce : INFINITY;
    while (_next < _buffers.count) {
        CMSampleBufferRef buffer = (__bridge CMSampleBufferRef)_buffers[_next];
        double start, end;
        MXBufferSpan(buffer, &start, &end);
        if (until == INFINITY) until = start + kDecodedAtOnce;
        if (start >= until) return;
        _next++;
        AVAudioPCMBuffer *pcm = nil;
        MXDecoded result = [_decoder decode:buffer into:&pcm];
        if (result == MXDecodedNothing) continue;
        if (result == MXDecodedNewFormat && _sound) { // the next song's, already
            _next = _buffers.count;
            return;
        }
        if (result != MXDecodedSound) { self.trouble = @"the old song's sound couldn't be decoded"; return; }
        if (!_sound) {
            _origin = CMSampleBufferGetPresentationTimeStamp(buffer);
            _rate = _decoder.output.sampleRate;
            _channels = (int)_decoder.output.channelCount;
            _format = MXSoundFormat(_rate, _channels);
            _sound = _format ? mx_ending_new(Seconds(_origin) - _clockAhead, _rate, _channels) : NULL;
            if (!_sound) { self.trouble = @"the old song isn't stereo or mono"; return; }
            _frame = llround(kRunUp * _rate);
            @synchronized (self) { _made = Seconds(_origin) - _clockAhead + (double)_frame / _rate; }
        }
        _loadedTo = end;
        NSData *sound = MXInterleaved(pcm, _channels);
        if (sound && mx_ending_add(_sound, sound.bytes, (int)pcm.frameLength)) { self.trouble = @"there was no memory for the old song's sound"; return; }
    }
    // Much less sound than the buffers hold: the decoder doesn't really work.
    double held = _loadedTo - Seconds(_origin), got = mx_ending_loaded(_sound) + _clockAhead - Seconds(_origin);
    if (!_sound || got < 0.8 * held) self.trouble = @"the old song's sound came out short";
}

- (void)make {
    if (!_sound || _over) return;
    int frames = (int)lround(kPiece * _rate);
    NSMutableData *pcm = [NSMutableData dataWithLength:(NSUInteger)frames * (NSUInteger)_channels * sizeof(float)];
    BOOL all = _next >= _buffers.count;
    double start = Seconds(_origin) - _clockAhead, now = self.now;
    while (!self.stopped) {
        double from = start + (double)_frame / _rate, until = from + frames / _rate;
        mx_change change;
        @synchronized (self) {
            if (from >= now + (_settled ? kFarAhead : kAhead)) break;
            if (!all && mx_change_song_time(&_change, until) + kReach > mx_ending_loaded(_sound)) break;
            if (!_startSet) mx_change_push(&_change, until);
            change = _change;
            _made = until;
        }
        if (mx_change_old_over(&change, from)) {
            _over = YES;
            break;
        }
        mx_ending_make(_sound, &change, _frame, pcm.mutableBytes, frames);
        CMSampleBufferRef buffer = MXSoundBuffer(pcm.bytes, frames, _channels, _format, CMTimeAdd(_origin, CMTimeMake(_frame, (int32_t)_rate)));
        if (!buffer) { self.trouble = @"the old song's sound couldn't be handed over"; return; }
        [_renderer enqueueSampleBuffer:buffer];
        CFRelease(buffer);
        _frame += frames;
        if (_renderer.status == AVQueuedSampleBufferRenderingStatusFailed) { self.trouble = @"our player wouldn't play the old song"; return; }
        if (!self.isReady && until >= now + kAhead / 2) self.isReady = YES;
    }
}

#pragma mark Playing

- (BOOL)startWith:(AVSampleBufferRenderSynchronizer *)theirs correction:(double)correction {
    if (!theirs || !(theirs.rate > 0) || !isfinite(correction)) return NO;
    double clock = MXClockNow(theirs);
    if (!isfinite(clock)) return NO;
    if (!MXFollowClock(_synchronizer, theirs, -correction, kCMTimeInvalid)) {
        // Before iOS 14.5: from YouTube's time right now.
        CMTime at = CMTimeSubtract(CMTimebaseGetTime(theirs.timebase), CMTimeMakeWithSeconds(correction, 1000000000));
        if (!CMTIME_IS_NUMERIC(at)) return NO;
        [_synchronizer setRate:1 time:at];
    }
    _underwayFrom = clock + 0.18;
    return YES;
}

- (BOOL)isUnderway { return _synchronizer.rate > 0 && MXClockNow(_synchronizer) >= _underwayFrom; }
- (double)offFrom:(AVSampleBufferRenderSynchronizer *)theirs { return MXClocksApart(_synchronizer, theirs); }
- (void)setShare:(double)share { if (!self.stopped) _renderer.volume = (float)(_volume * share); }
- (void)setPaused:(BOOL)paused { if ((_synchronizer.rate > 0) == paused) _synchronizer.rate = paused ? 0 : 1; }

- (void)stop {
    self.stopped = YES;
    _renderer.volume = 0;
    _synchronizer.rate = 0;
    dispatch_source_t timer = _timer;
    AVSampleBufferAudioRenderer *renderer = _renderer;
    if (timer) dispatch_source_cancel(timer);
    _timer = nil;
    dispatch_async(_queue, ^{ [renderer flush]; }); // after what's being made
}

#pragma mark The next song

- (void)planAgain:(mx_change_facts)facts {
    @synchronized (self) {
        facts.taken = 1;
        facts.now = self.now;
        facts.made = _made;
        mx_change_again(&_change, &facts);
    }
}

- (mx_change_start_at)nextStartsAt:(double)at loaded:(double)loaded {
    @synchronized (self) {
        _startSet = YES;
        return mx_change_start(&_change, self.now, _made, at, loaded);
    }
}

- (BOOL)nextSoundsFrom:(double)sound {
    @synchronized (self) { return mx_change_sound(&_change, sound) != 0; }
}

- (void)nextArrivedAt:(double)at {
    @synchronized (self) {
        mx_change_arrived(&_change, self.now, _made, at);
        _startSet = YES;
    }
}

- (void)nextIsOther:(const mx_song_beats *)beats {
    @synchronized (self) {
        mx_change_other(&_change, _made, beats);
        _startSet = NO;
    }
}

- (void)nextIsAsLoudAs:(double)level from:(double)enter done:(void (^)(double old, NSString *before, mx_change change))done {
    dispatch_async(_queue, ^{
        mx_change change = self.change;
        double at = mx_change_song_time(&change, change.land), theirs = 20 * log10(MAX(self->_volume, 1e-4)), old;
        while (self->_sound && !self.trouble && self->_next < self->_buffers.count && mx_ending_loaded(self->_sound) < at) [self decodeMore];
        old = mx_ending_loudness(self->_sound, at - MX_MATCH_SECONDS, at) + theirs;
        NSMutableArray<NSString *> *before = [NSMutableArray array];
        for (double from = at - 20; from < at - 1; from += 5) {
            double level = mx_ending_loudness(self->_sound, from, from + 5) + theirs;
            [before addObject:isfinite(level) ? [NSString stringWithFormat:@"%.1f", level] : @"?"];
        }
        @synchronized (self) {
            // Not when it comes in somewhere else by now: that gets its own level.
            if (fabs(self->_change.enter - enter) < MX_START_SOON) mx_change_match(&self->_change, self.now, old, level);
            change = self->_change;
        }
        done(old, [before componentsJoinedByString:@", "], change);
    });
}

- (void)nextStartIsOff { @synchronized (self) { _startSet = NO; } }

- (void)settle { @synchronized (self) { _startSet = _settled = YES; } }

@end
