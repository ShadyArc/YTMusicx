#import "MXOpening.h"
#import <objc/message.h>
#import "MXBuffers.h"
#import "MXSmoothChanges.h"
#import "../AIPlaylist/MusicModel/mx_sweep.h"

static const double kMostKept = 15;      // seconds of the song taken in before it starts
static const double kPastTheRise = 2.0;  // decoded past the end of the filter: time to move the sound over
static const double kStartAhead = 0.12;  // the start is set this far ahead, so both players get there
static const double kLargestGap = 0.02;  // buffers further apart than this don't belong together

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }

// A stretch of decoded sound, stereo or mono, interleaved.
@interface MXSound : NSObject {
@public
    NSMutableData *pcm;
    int frames;
    long long first; // counted from the song's first decoded frame
}
@end
@implementation MXSound
@end

@interface MXOpening ()
@property (atomic) MXOpeningState state;
@property (atomic, copy) NSString *trouble;
@property (atomic, strong) AVSampleBufferAudioRenderer *renderer;
@property (atomic, strong) AVSampleBufferRenderSynchronizer *synchronizer;
@property (atomic) double wholeFrom, soundTo; // on the song's clock
@property (atomic) BOOL stopped;
@end

@implementation MXOpening {
    dispatch_queue_t _queue; // everything below is only touched here
    MXDecoder *_decoder;
    CMAudioFormatDescriptionRef _format;
    NSMutableArray<MXSound *> *_waiting; // decoded, until it starts
    CMTime _origin;                      // the song's first frame, its clock
    double _loadedTo;                    // where the last buffer ended
    long long _decoded;                  // frames
    double _expected;                    // frames the buffers should hold
    int _buffers, _channels;
    double _rate;
    BOOL _started;
    double _riseFrom, _riseLength;
    mx_filter _filter;
    id _observer;
}

+ (BOOL)isPossible {
    return [AVSampleBufferRenderSynchronizer instancesRespondToSelector:@selector(setRate:time:atHostTime:)];
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _queue = dispatch_queue_create("musicx.smooth.opening",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    _decoder = [MXDecoder new];
    _decoder.keepsPriming = YES;
    _waiting = [NSMutableArray array];
    _loadedTo = _wholeFrom = _soundTo = NAN;
    _origin = kCMTimeInvalid;
    mx_filter_reset(&_filter);
    return self;
}

- (void)dealloc {
    if (_observer) [[NSNotificationCenter defaultCenter] removeObserver:_observer];
    if (_format) CFRelease(_format);
}

- (void)fail:(NSString *)why {
    if (self.stopped || self.state == MXOpeningFailed) return;
    self.trouble = why;
    self.state = MXOpeningFailed;
}

#pragma mark Taking in the song

- (void)add:(CMSampleBufferRef)buffer {
    if (!buffer) return;
    id kept = (__bridge id)buffer;
    dispatch_async(_queue, ^{ [self take:(__bridge CMSampleBufferRef)kept]; });
}

- (void)take:(CMSampleBufferRef)buffer {
    if (self.stopped || self.state == MXOpeningFailed) return;
    double start, end;
    MXBufferSpan(buffer, &start, &end);
    if (!isfinite(start) || !(end > start)) return;
    if (_started ? start >= _riseFrom + _riseLength + MX_DRY_SECONDS + kPastTheRise
                 : _buffers && start >= Seconds(_origin) + kMostKept) return; // enough
    if (_buffers && fabs(start - _loadedTo) > kLargestGap) { [self fail:@"a gap in what YouTube loaded"]; return; }
    AVAudioPCMBuffer *pcm = nil;
    MXDecoded result = [_decoder decode:buffer into:&pcm];
    if (result == MXDecodedNewFormat || result == MXDecodedFailed) {
        [self fail:result == MXDecodedFailed ? @"its sound couldn't be decoded" : @"its format changed"];
        return;
    }
    if (!_buffers) {
        _origin = CMSampleBufferGetPresentationTimeStamp(buffer);
        _rate = _decoder.output.sampleRate;
        _channels = (int)_decoder.output.channelCount;
        if (!(_rate > 0) || _channels < 1 || _channels > 2 || ![self makeFormat]) { [self fail:@"not stereo or mono"]; return; }
    }
    _buffers++;
    _loadedTo = end;
    _expected += (end - start) * _rate;
    int frames = (int)pcm.frameLength;
    float *const *planes = pcm.floatChannelData;
    // Much less sound than the buffers hold: the decoder doesn't really work.
    if (_buffers >= 25 && (double)(_decoded + frames) < 0.8 * _expected) { [self fail:@"its sound came out short"]; return; }
    if (frames <= 0 || !planes) return;
    MXSound *sound = [MXSound new];
    sound->frames = frames;
    sound->first = _decoded;
    sound->pcm = [NSMutableData dataWithLength:(NSUInteger)frames * (NSUInteger)_channels * sizeof(float)];
    float *out = sound->pcm.mutableBytes;
    for (int c = 0; c < _channels; c++)
        for (int i = 0; i < frames; i++) out[i * _channels + c] = planes[c][i];
    _decoded += frames;
    if (_started) [self play:sound];
    else [_waiting addObject:sound];
}

- (BOOL)makeFormat {
    AudioStreamBasicDescription a = {0};
    a.mSampleRate = _rate;
    a.mFormatID = kAudioFormatLinearPCM;
    a.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    a.mChannelsPerFrame = (UInt32)_channels;
    a.mBitsPerChannel = 32;
    a.mFramesPerPacket = 1;
    a.mBytesPerFrame = a.mBytesPerPacket = (UInt32)(_channels * sizeof(float));
    return CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &a, 0, NULL, 0, NULL, NULL, &_format) == noErr && _format;
}

// Holds its bass back as far as it should be at that moment, and gives it to our player.
- (void)play:(MXSound *)sound {
    CMTime at = CMTimeAdd(_origin, CMTimeMake(sound->first, (int32_t)_rate));
    double start = Seconds(at);
    mx_rise(&_filter, start - _riseFrom, _riseLength, _rate, sound->pcm.mutableBytes, sound->frames, _channels);
    size_t length = sound->pcm.length;
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef buffer = NULL;
    BOOL made = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, length, kCFAllocatorDefault, NULL, 0, length,
                                                   kCMBlockBufferAssureMemoryNowFlag, &block) == kCMBlockBufferNoErr && block
        && CMBlockBufferReplaceDataBytes(sound->pcm.bytes, block, 0, length) == kCMBlockBufferNoErr
        && CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, block, _format, sound->frames, at, NULL, &buffer) == noErr
        && buffer;
    if (made) {
        // At most about 10 s, however full the player says it is.
        [self.renderer enqueueSampleBuffer:buffer];
        self.soundTo = start + sound->frames / _rate;
    }
    if (buffer) CFRelease(buffer);
    if (block) CFRelease(block);
    if (!made) [self fail:@"its sound couldn't be handed over"];
    else if (self.renderer.status == AVQueuedSampleBufferRenderingStatusFailed) [self fail:@"our player wouldn't play it"];
}

#pragma mark Playing

- (void)startWith:(AVSampleBufferRenderSynchronizer *)theirs risingFrom:(double)from over:(double)length {
    dispatch_async(_queue, ^{
        if (self->_started || self.stopped || self.state == MXOpeningFailed) return;
        if (!(length > 0) || !isfinite(from)) { [self fail:@"no plan for it"]; return; }
        self->_started = YES;
        self->_riseFrom = from;
        self->_riseLength = length;
        self.wholeFrom = from + length + MX_DRY_SECONDS;
        AVSampleBufferAudioRenderer *renderer = [AVSampleBufferAudioRenderer new];
        AVSampleBufferRenderSynchronizer *synchronizer = [AVSampleBufferRenderSynchronizer new];
        [MXSmoothChanges markOurs:renderer];
        [MXSmoothChanges markOurs:synchronizer];
        renderer.volume = 0;
        SEL delays = NSSelectorFromString(@"setDelaysRateChangeUntilHasSufficientMediaData:");
        if ([synchronizer respondsToSelector:delays]) ((void (*)(id, SEL, BOOL))objc_msgSend)(synchronizer, delays, NO);
        [synchronizer addRenderer:renderer];
        __weak MXOpening *weakSelf = self;
        // Headphones plugged in or out: the player drops what it had.
        self->_observer = [[NSNotificationCenter defaultCenter] addObserverForName:AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification
            object:renderer queue:nil usingBlock:^(__unused NSNotification *n) { [weakSelf fail:@"the sound output changed"]; }];
        self.renderer = renderer;
        self.synchronizer = synchronizer;
        for (MXSound *sound in self->_waiting) [self play:sound];
        [self->_waiting removeAllObjects];
        if (self.stopped) { [self silence]; return; }
        if (self.state == MXOpeningFailed) return;
        if (![self alignWith:theirs]) { [self fail:@"our player couldn't be started in step"]; return; }
        self.state = MXOpeningPlaying;
    });
}

// Sets our clock to YouTube's from a moment just ahead. Ours never starts below the
// song's first frame, so while YouTube's start is held, ours waits with it.
- (BOOL)alignWith:(AVSampleBufferRenderSynchronizer *)theirs {
    CMTimebaseRef timebase = theirs.timebase;
    if (!timebase || !(theirs.rate > 0) || !CMTIME_IS_NUMERIC(_origin)) return NO;
    CMClockRef host = CMClockGetHostTimeClock();
    CMTime at = CMTimeAdd(CMClockGetTime(host), CMTimeMakeWithSeconds(kStartAhead, 1000000000));
    CMTime time = CMSyncConvertTime(at, host, timebase);
    if (!CMTIME_IS_NUMERIC(time)) return NO;
    if (CMTimeCompare(time, _origin) < 0) {
        time = _origin;
        at = CMSyncConvertTime(time, timebase, host);
        if (!CMTIME_IS_NUMERIC(at)) return NO;
    }
    ((void (*)(id, SEL, float, CMTime, CMTime))objc_msgSend)(self.synchronizer, @selector(setRate:time:atHostTime:), 1.0f, time, at);
    return YES;
}

- (BOOL)isUnderway {
    AVSampleBufferRenderSynchronizer *ours = self.synchronizer;
    return self.state == MXOpeningPlaying && ours.rate > 0;
}

- (double)offFrom:(CMTimebaseRef)theirs {
    CMTimebaseRef ours = self.synchronizer.timebase;
    if (!theirs || !ours) return NAN;
    CMClockRef host = CMClockGetHostTimeClock();
    CMTime now = CMClockGetTime(host);
    return Seconds(CMSyncConvertTime(now, host, ours)) - Seconds(CMSyncConvertTime(now, host, theirs));
}

- (BOOL)isWholeAt:(double)clock { return clock >= self.wholeFrom; }
- (BOOL)hasSoundAt:(double)clock { return clock < self.soundTo; }
- (void)setVolume:(float)volume { self.renderer.volume = volume; }
- (void)pause { if (self.synchronizer.rate > 0) self.synchronizer.rate = 0; }

- (void)resumeWith:(AVSampleBufferRenderSynchronizer *)theirs {
    dispatch_async(_queue, ^{
        if (self.stopped || self.state != MXOpeningPlaying || self.synchronizer.rate > 0) return;
        if (![self alignWith:theirs]) [self fail:@"our player couldn't be started in step again"];
    });
}

- (void)silence {
    self.renderer.volume = 0;
    self.synchronizer.rate = 0;
    [self.renderer flush];
}

- (void)stop {
    self.stopped = YES;
    self.renderer.volume = 0;
    dispatch_async(_queue, ^{
        [self silence];
        [self->_waiting removeAllObjects];
        if (self->_observer) [[NSNotificationCenter defaultCenter] removeObserver:self->_observer];
        self->_observer = nil;
    });
}

- (NSString *)facts {
    __block NSString *line;
    dispatch_sync(_queue, ^{
        line = [NSString stringWithFormat:@"%d buffers decoded at %.0f Hz, %d channels, %.0f frames short", self->_buffers, self->_rate,
                self->_channels, self->_expected - (double)self->_decoded];
    });
    return line;
}

@end
