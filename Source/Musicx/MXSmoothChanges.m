#import "MXSmoothChanges.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "MXPrefs.h"
#import "MXProbe.h"
#import "../Headers/YTPlayerViewController.h"
#import "../AIPlaylist/MusicModel/mx_fade.h"

static const double kKeepSeconds = 22;     // how much of a song's end is kept
static const double kMeasureSeconds = 20;  // how much of it is measured for silence
static const double kLongestCut = 12;      // never cut more silence than this
static const double kIntroSeconds = 2.5;   // how much of the next song is measured
static const double kLongestSong = 15 * 60; // longer is likely a podcast or a mix: left alone
static const double kStopWait = 1.0;       // how long YouTube may take to leave the song
static const double kNewSongWait = 6.0;    // how long the old ending waits for the next song
static const double kStepSeconds = 0.02;   // fade steps
static const NSUInteger kMaxKept = 4000;   // buffers: about 80 s of opus
static const int kMaxNotes = 40;           // lines in the test log

typedef NS_ENUM(NSInteger, MXChange) {
    MXChangeNone,    // a song plays
    MXChangeLeaving, // YouTube was told to go on; the old song still plays there
    MXChangeWaiting, // the old ending plays on our player; the next song hasn't started
    MXChangeFading,  // both play, cross-fading
};

static char kOursKey;
static int sEnabled = -1;            // -1: not read yet
static double sLastVideoFrame = -100; // host time

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }
static CMTime Time(double seconds) { return CMTimeMakeWithSeconds(seconds, 48000); }

static void Note(NSString *line) {
    static int notes = 0;
    if (notes >= kMaxNotes) return;
    notes++;
    MXProbeNote([@"Smooth change: " stringByAppendingString:line]);
}

#pragma mark - Buffers

// Where a buffer's audio starts and ends, on its renderer's clock.
static void Span(CMSampleBufferRef buffer, double *start, double *end) {
    double s = Seconds(CMSampleBufferGetPresentationTimeStamp(buffer));
    double d = Seconds(CMSampleBufferGetDuration(buffer));
    if (!(d > 0)) {
        CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
        const AudioStreamBasicDescription *a = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
        double frames = (double)CMSampleBufferGetNumSamples(buffer) * (a && a->mFramesPerPacket ? a->mFramesPerPacket : 1);
        d = a && a->mSampleRate > 0 ? frames / a->mSampleRate : 0;
    }
    *start = s;
    *end = s + (d > 0 ? d : 0);
}

// A copy with its own bytes: YouTube's player may reuse the memory of its own.
static CMSampleBufferRef CopyBuffer(CMSampleBufferRef source) {
    CMBlockBufferRef data = CMSampleBufferGetDataBuffer(source);
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(source);
    if (!data || !format || !CMSampleBufferDataIsReady(source)) return NULL;
    size_t length = CMBlockBufferGetDataLength(data);
    if (!length) return NULL;
    CMBlockBufferRef copy = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, length, kCFAllocatorDefault, NULL, 0, length,
                                           kCMBlockBufferAssureMemoryNowFlag, &copy) != kCMBlockBufferNoErr || !copy) return NULL;
    char *bytes = NULL;
    if (CMBlockBufferGetDataPointer(copy, 0, NULL, NULL, &bytes) != kCMBlockBufferNoErr || !bytes
        || CMBlockBufferCopyDataBytes(data, 0, length, bytes) != kCMBlockBufferNoErr) {
        CFRelease(copy);
        return NULL;
    }
    const AudioStreamPacketDescription *packets = NULL;
    size_t packetsSize = 0;
    if (CMSampleBufferGetAudioStreamPacketDescriptionsPtr(source, &packets, &packetsSize) != noErr) packets = NULL;
    CMSampleBufferRef out = NULL;
    OSStatus status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, copy, format,
        CMSampleBufferGetNumSamples(source), CMSampleBufferGetPresentationTimeStamp(source), packets, &out);
    CFRelease(copy);
    return status == noErr ? out : NULL;
}

// The buffers' sound as mono floats, from where the first one starts. Compressed
// audio only (opus, AAC); nil when it can't be decoded.
static NSData *DecodeMono(NSArray *buffers, double *rateOut, double *startOut) {
    AVAudioConverter *converter = nil;
    AVAudioFormat *input = nil, *output = nil;
    CMFormatDescriptionRef current = NULL;
    NSMutableData *mono = [NSMutableData data];
    double start = NAN, expected = 0;
    for (id item in buffers) {
        CMSampleBufferRef buffer = (__bridge CMSampleBufferRef)item;
        CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
        if (!format) continue;
        if (!current || !CMFormatDescriptionEqual(format, current)) {
            if (mono.length) break; // the format changed part way: keep what's done
            const AudioStreamBasicDescription *a = CMAudioFormatDescriptionGetStreamBasicDescription(format);
            if (!a || a->mFormatID == kAudioFormatLinearPCM || !(a->mSampleRate > 0) || a->mChannelsPerFrame < 1) return nil;
            input = [[AVAudioFormat alloc] initWithCMAudioFormatDescription:format];
            if (input && !input.magicCookie) {
                size_t size = 0;
                const void *cookie = CMAudioFormatDescriptionGetMagicCookie(format, &size);
                if (cookie && size) input.magicCookie = [NSData dataWithBytes:cookie length:size];
            }
            output = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:a->mSampleRate
                                                        channels:a->mChannelsPerFrame interleaved:NO];
            converter = input && output ? [[AVAudioConverter alloc] initFromFormat:input toFormat:output] : nil;
            if (!converter) return nil;
            current = format;
        }
        const AudioStreamPacketDescription *packets = NULL;
        size_t packetsSize = 0;
        CMBlockBufferRef data = CMSampleBufferGetDataBuffer(buffer);
        if (!data || CMSampleBufferGetAudioStreamPacketDescriptionsPtr(buffer, &packets, &packetsSize) != noErr || !packets) continue;
        AVAudioPacketCount count = (AVAudioPacketCount)(packetsSize / sizeof(AudioStreamPacketDescription));
        size_t length = CMBlockBufferGetDataLength(data);
        NSInteger largest = 0;
        for (AVAudioPacketCount i = 0; i < count; i++) largest = MAX(largest, (NSInteger)packets[i].mDataByteSize);
        if (!count || !length || !largest) continue;
        AVAudioCompressedBuffer *packed = [[AVAudioCompressedBuffer alloc] initWithFormat:input packetCapacity:count maximumPacketSize:largest];
        if (!packed || (size_t)count * (size_t)largest < length
            || CMBlockBufferCopyDataBytes(data, 0, length, packed.data) != kCMBlockBufferNoErr) continue;
        memcpy(packed.packetDescriptions, packets, count * sizeof(AudioStreamPacketDescription));
        packed.packetCount = count;
        packed.byteLength = (uint32_t)length;

        double first, last;
        Span(buffer, &first, &last);
        if (!isfinite(start)) start = first;
        expected += last - first;
        UInt32 perPacket = input.streamDescription->mFramesPerPacket ?: 5760; // opus packets are up to 120 ms
        AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:output frameCapacity:count * perPacket + 4096];
        __block BOOL given = NO;
        NSError *error = nil;
        AVAudioConverterOutputStatus status = [converter convertToBuffer:pcm error:&error
            withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount wanted, AVAudioConverterInputStatus *inputStatus) {
                if (given) { *inputStatus = AVAudioConverterInputStatus_NoDataNow; return nil; }
                given = YES;
                *inputStatus = AVAudioConverterInputStatus_HaveData;
                return packed;
            }];
        if (status == AVAudioConverterOutputStatus_Error) return nil;
        AVAudioFrameCount frames = pcm.frameLength;
        AVAudioChannelCount channels = output.channelCount;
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
    double rate = output.sampleRate;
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

// Where the sound ends, on the buffers' clock; -1 if not known.
static double SoundEndOf(NSArray *buffers) {
    double rate = 0, start = 0;
    NSData *mono = DecodeMono(buffers, &rate, &start);
    if (!mono) return -1;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    double end = mx_sound_end(db, count);
    free(db);
    return end >= 0 ? start + end : -1; // all quiet: can't tell silence from a decoder fault
}

// Where the sound starts, on the buffers' clock; NAN if not known.
static double SoundStartOf(NSArray *buffers) {
    double rate = 0, start = 0;
    NSData *mono = DecodeMono(buffers, &rate, &start);
    if (!mono) return NAN;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    double at = mx_sound_start(db, count);
    free(db);
    return at >= 0 ? start + at : NAN;
}

#pragma mark - Our player for the old song's ending

@interface MXTail : NSObject
@property (nonatomic, readonly) AVSampleBufferAudioRenderer *renderer;
@property (nonatomic, readonly) AVSampleBufferRenderSynchronizer *synchronizer;
@property (nonatomic, readonly) float base; // the old song's volume
@property (nonatomic, readonly) double end;
@end

@implementation MXTail

- (instancetype)initWithBuffers:(NSArray *)buffers volume:(float)volume {
    if (!(self = [super init])) return nil;
    _base = volume;
    double first, last;
    Span((__bridge CMSampleBufferRef)buffers.lastObject, &first, &last);
    _end = last;
    _renderer = [AVSampleBufferAudioRenderer new];
    _synchronizer = [AVSampleBufferRenderSynchronizer new];
    objc_setAssociatedObject(_renderer, &kOursKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(_synchronizer, &kOursKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    _renderer.volume = volume;
    [_synchronizer addRenderer:_renderer];
    // Loaded now, played from the moment YouTube stops the song.
    AVSampleBufferAudioRenderer *renderer = _renderer;
    NSArray *all = [buffers copy];
    __block NSUInteger next = 0;
    [renderer requestMediaDataWhenReadyOnQueue:dispatch_queue_create("musicx.smooth.tail", DISPATCH_QUEUE_SERIAL) usingBlock:^{
        while (next < all.count && renderer.isReadyForMoreMediaData)
            [renderer enqueueSampleBuffer:(__bridge CMSampleBufferRef)all[next++]];
        if (next >= all.count) [renderer stopRequestingMediaData];
    }];
    return self;
}

- (void)playFrom:(double)time { [_synchronizer setRate:1 time:Time(time)]; }
- (void)setPaused:(BOOL)paused { if ((_synchronizer.rate > 0) == paused) _synchronizer.rate = paused ? 0 : 1; }
- (void)setGain:(double)gain { _renderer.volume = (float)(_base * gain); }
- (double)now { return Seconds(_synchronizer.currentTime); }

- (void)stop {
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
    float _gain;                 // on YouTube's audio: 1, or 0 to 1 during a change

    // The song playing, in YouTube's media time unless said
    __weak YTPlayerViewController *_player;
    NSString *_videoId;
    double _offset;              // renderer clock minus media time; NAN until known
    double _songEnd, _soundEnd, _startedAt, _fade;
    BOOL _measuring, _measured, _settled, _armed;
    NSString *_album, *_previousAlbum;
    BOOL _albumQueue;            // the last play command was an album
    NSString *_queueAlbum;       // the album it began with

    // The song's ending, as YouTube loaded it, on the renderer clock
    __weak AVSampleBufferAudioRenderer *_keptFrom;
    NSMutableArray *_kept;
    double _keepFrom, _keptEnd;
    CFTimeInterval _lastFlush;

    // A change in progress
    MXChange _change;
    CFTimeInterval _changeAt;    // host time the step began
    MXTail *_tail;
    NSString *_leavingId;
    double _leavingEnd;          // media time of the song left
    double _leaveAt;             // renderer clock where the old song was asked to stop
    __weak AVSampleBufferAudioRenderer *_leaving;
    __weak AVSampleBufferRenderSynchronizer *_leavingSync;
    __weak AVSampleBufferAudioRenderer *_incoming;
    BOOL _newSongSeen, _introMeasuring;
    double _inFirst, _inSoundStart, _fadeFrom, _fadeLength; // the next song's renderer clock
    CFTimeInterval _inFirstHost, _fadeFromHost;
    NSMutableArray *_intro;
    double _cut;                 // silence cut, for the test log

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
    _kept = [NSMutableArray array];
    _intro = [NSMutableArray array];
    _gain = 1;
    _offset = _songEnd = _keepFrom = NAN;
    _soundEnd = -1;
    _keptEnd = -INFINITY;
    return self;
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

#pragma mark Hooks in

+ (void)playerTick:(YTPlayerViewController *)player { if ([self isEnabled]) [[self shared] tick:player]; }

+ (void)renderer:(AVSampleBufferAudioRenderer *)renderer willEnqueue:(CMSampleBufferRef)buffer {
    if ([self isEnabled] && buffer && ![self isOurs:renderer]) [[self shared] renderer:renderer enqueues:buffer];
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
        if (_change == MXChangeWaiting && (![videoId isEqualToString:_leavingId] || now < _leavingEnd - 10)) _newSongSeen = YES;
        if ([album isKindOfClass:[NSString class]] && album.length && !_album) _album = album;

        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_keptFrom];
        if (sync && sync.rate > 0) {
            double offset = Seconds(sync.currentTime) - now;
            if (isfinite(offset) && (!isfinite(_offset) || fabs(offset - _offset) > 0.25)) _offset = offset;
        }
        _songEnd = total > 0 && isfinite(total) ? total : NAN;
        _fade = _songEnd <= kLongestSong ? mx_fade_length(_songEnd) : 0;
        _keepFrom = isfinite(_offset) && isfinite(_songEnd) ? _songEnd + _offset - kKeepSeconds : NAN;
        [self dropKeptBefore:_keepFrom];

        if (_change == MXChangeNone && !_settled && _fade > 0 && isfinite(_songEnd)) {
            // Measure the silence at the end once YouTube has the end loaded.
            if (!_measuring && !_measured && now >= _songEnd - kKeepSeconds - 3 && isfinite(_offset)
                && _keptEnd >= _songEnd + _offset - 1.0) {
                _measuring = YES;
                double from = _songEnd + _offset - kMeasureSeconds;
                measure = [self keptFrom:from];
                measureOffset = _offset;
                measureEnd = _songEnd;
            }
            double end = _soundEnd > 0 ? _soundEnd : _songEnd;
            arm = now >= end - _fade - 3;
        }
        if (arm) _armed = YES;
        change = _change;
    }
    if (measure.count) {
        NSString *song = videoId;
        double offset = measureOffset, songEnd = measureEnd;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            double end = SoundEndOf(measure); // renderer clock
            dispatch_async(dispatch_get_main_queue(), ^{
                @synchronized (self) {
                    if (![song isEqualToString:self->_videoId]) return;
                    self->_measuring = NO;
                    self->_measured = YES;
                    self->_soundEnd = end > 0 ? MAX(end - offset, songEnd - kLongestCut) : -1;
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
    _soundEnd = -1;
    _startedAt = now;
    _measuring = _measured = _settled = _armed = NO;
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
        Span((__bridge CMSampleBufferRef)item, &start, &end);
        if (end >= from) break;
        drop++;
    }
    if (drop) [_kept removeObjectsInRange:NSMakeRange(0, drop)];
}

- (NSArray *)keptFrom:(double)from {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in _kept) {
        double start, end;
        Span((__bridge CMSampleBufferRef)item, &start, &end);
        if (end > from) [out addObject:item];
    }
    return out;
}

- (void)renderer:(AVSampleBufferAudioRenderer *)renderer enqueues:(CMSampleBufferRef)buffer {
    double start, end;
    Span(buffer, &start, &end);
    if (!isfinite(start)) return;
    NSArray *intro = nil;
    @synchronized (self) {
        [_renderers addObject:renderer];
        if (_change == MXChangeWaiting) {
            if (!_incoming) {
                _incoming = renderer;
                _inFirst = start;
                _inFirstHost = CACurrentMediaTime();
                _inSoundStart = NAN;
                [_intro removeAllObjects];
            }
            if (renderer == _incoming && !_introMeasuring && start < _inFirst + kIntroSeconds) {
                CMSampleBufferRef copy = CopyBuffer(buffer);
                if (copy) [_intro addObject:(__bridge_transfer id)copy];
                if (end >= _inFirst + kIntroSeconds) { _introMeasuring = YES; intro = [_intro copy]; }
            }
        }
        // Keep the song's ending: copies of what YouTube loads past the keep point.
        if (renderer != _keptFrom) {
            _keptFrom = renderer;
            [self clearKept];
        }
        if (!isfinite(_keepFrom) || end >= _keepFrom) {
            CMSampleBufferRef copy = CopyBuffer(buffer);
            if (copy) {
                if (start < _keptEnd - 0.5) [self clearKept]; // went back without a flush
                [_kept addObject:(__bridge_transfer id)copy];
                _keptEnd = MAX(_keptEnd, end);
                if (_kept.count > kMaxKept) [_kept removeObjectsInRange:NSMakeRange(0, _kept.count - kMaxKept)];
            }
        }
    }
    if (intro.count) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            double at = SoundStartOf(intro);
            @synchronized (self) { if (self->_change == MXChangeWaiting) self->_inSoundStart = at; }
        });
    }
}

- (void)flushed:(AVSampleBufferAudioRenderer *)renderer {
    [self leavingStoppedBy:renderer];
    BOOL cancel = NO;
    @synchronized (self) {
        _lastFlush = CACurrentMediaTime();
        if (renderer == _keptFrom) [self clearKept];
        if (renderer == _incoming) {
            if (_change == MXChangeWaiting) { // still settling in: wait for its real start
                _incoming = nil;
                _introMeasuring = NO;
                [_intro removeAllObjects];
            } else if (_change == MXChangeFading) cancel = YES; // skipped or sought during the fade
        }
    }
    if (cancel) dispatch_async(dispatch_get_main_queue(), ^{ [self finish:@"stopped: you skipped or sought during the fade"]; });
}

- (void)synchronizer:(AVSampleBufferRenderSynchronizer *)sync willMoveTo:(CMTime)time {
    [self leavingStoppedBy:sync];
    BOOL cancel = NO;
    @synchronized (self) {
        double to = Seconds(time), was = Seconds(sync.currentTime);
        BOOL jump = isfinite(to) && isfinite(was) && fabs(to - was) > 0.5;
        if (!jump) return;
        if (_change == MXChangeNone && sync == [self synchronizerFor:_keptFrom] && isfinite(_offset)) {
            _startedAt = to - _offset; // a seek: Apple's cold-start rule looks at this
            _settled = NO;
        }
        if (_change == MXChangeFading && sync == [self synchronizerFor:_incoming]) cancel = YES;
    }
    if (cancel) dispatch_async(dispatch_get_main_queue(), ^{ [self finish:@"stopped: you sought during the fade"]; });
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
    if (change == MXChangeNone) [self stepPlaying];
    else [self stepChanging];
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
    AVSampleBufferRenderSynchronizer *sync;
    @synchronized (self) {
        if (!_armed || _settled) { _armed = NO; [self stopTimer]; return; }
        player = _player;
        sync = [self synchronizerFor:_keptFrom];
    }
    mx_handover handover;
    double now, songEnd;
    @synchronized (self) {
        // Only while it plays: never start a change while you've paused.
        if (!sync || !(sync.rate > 0) || !isfinite(_offset)) return;
        now = Seconds(sync.currentTime) - _offset;
        songEnd = _songEnd;
        handover = mx_handover_at(now, _startedAt, _soundEnd, _songEnd, _fade);
    }
    switch (handover.kind) {
        case MX_HANDOVER_WAIT:
            return;
        case MX_HANDOVER_NONE:
            [self settle:@"playback started right by the end"];
            return;
        case MX_HANDOVER_JUMP: {
            NSString *why = [self leaveAloneBecause];
            [self settle:why];
            if (why) return;
            Note([NSString stringWithFormat:@"cut %.1f s of silence at the end, no fade", songEnd - now]);
            [player seekToTime:songEnd]; // YouTube goes on as if the song had ended
            return;
        }
        case MX_HANDOVER_FADE:
            [self fadeOver:handover.fade at:now player:player];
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

- (void)fadeOver:(double)fade at:(double)now player:(YTPlayerViewController *)player {
    NSString *why = [self leaveAloneBecause];
    if (why) { [self settle:why]; return; }
    NSArray *ending;
    float volume;
    AVSampleBufferAudioRenderer *leaving;
    double from, songEnd, cut;
    @synchronized (self) {
        from = now + _offset;
        double end = (_soundEnd > 0 ? _soundEnd : _songEnd - 1.0) + _offset;
        // Up to the song's end: YouTube may already have the next song after it.
        NSMutableArray *own = [NSMutableArray array];
        for (id item in [self keptFrom:from - 0.3]) {
            double start, ignored;
            Span((__bridge CMSampleBufferRef)item, &start, &ignored);
            if (start < _songEnd + _offset + 0.3) [own addObject:item];
        }
        ending = own;
        double first = NAN, last = NAN;
        if (ending.count) {
            double ignored;
            Span((__bridge CMSampleBufferRef)ending.firstObject, &first, &ignored);
            Span((__bridge CMSampleBufferRef)ending.lastObject, &ignored, &last);
        }
        // The ending must be here in full, from now to where the sound ends.
        if (!isfinite(_offset) || !(first <= from + 0.05) || !(last >= end - 0.1)) {
            _settled = YES;
            _armed = NO;
            Note(isfinite(_offset) ? @"none: the song's ending wasn't loaded yet" : @"none: the player's clock wasn't found");
            return;
        }
        leaving = _keptFrom;
        NSNumber *wanted = leaving ? [_wanted objectForKey:leaving] : nil;
        volume = wanted ? wanted.floatValue : 1;
        songEnd = _songEnd;
        cut = _cut;
        _settled = YES;
        _armed = NO;
    }
    MXTail *tail = [[MXTail alloc] initWithBuffers:ending volume:volume];
    @synchronized (self) {
        _tail = tail;
        _change = MXChangeLeaving;
        _changeAt = CACurrentMediaTime();
        _leaving = leaving;
        _leavingSync = [self synchronizerFor:leaving];
        _leavingId = _videoId;
        _leavingEnd = songEnd;
        _leaveAt = from;
        _fadeLength = fade;
        _incoming = nil;
        _newSongSeen = _introMeasuring = NO;
        _inFirst = _inSoundStart = _fadeFrom = NAN;
        [_intro removeAllObjects];
    }
    Note([NSString stringWithFormat:@"cross-fade %.1f s from %.1f of %.1f s (silence cut %.1f s)", fade, now, songEnd, cut]);
    [self startTimer];
    [player seekToTime:songEnd]; // YouTube goes on as if the song had ended
}

// YouTube stopped the old song: its ending goes on, on our player, from that point.
- (void)leavingStoppedBy:(id)object {
    MXTail *tail;
    double at;
    @synchronized (self) {
        if (_change != MXChangeLeaving || !object || (object != _leaving && object != _leavingSync)) return;
        double clock = _leavingSync ? Seconds(_leavingSync.currentTime) : NAN;
        at = isfinite(clock) ? clock : _leaveAt + (CACurrentMediaTime() - _changeAt);
        Note([NSString stringWithFormat:@"YouTube left the song after %.0f ms", (CACurrentMediaTime() - _changeAt) * 1000]);
        _change = MXChangeWaiting;
        _changeAt = CACurrentMediaTime();
        _gain = 0; // YouTube's next song stays silent until the fade
        tail = _tail;
    }
    [tail playFrom:at - 0.02];
    [self applyGain];
}

- (void)stepChanging {
    MXTail *tail;
    MXChange change;
    double out = 1, in = 0;
    BOOL done = NO, startFade = NO, paused = NO;
    NSString *why = nil;
    @synchronized (self) {
        change = _change;
        tail = _tail;
        CFTimeInterval host = CACurrentMediaTime(), since = host - _changeAt;
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_incoming];
        double clock = sync ? Seconds(sync.currentTime) : NAN;
        BOOL playing = sync && sync.rate > 0;
        if (change == MXChangeLeaving) {
            if (since > kStopWait) { done = YES; why = @"none: YouTube didn't leave the song"; }
        } else if (change == MXChangeWaiting) {
            // The next song is in once YouTube shows it and its own sound starts; or once
            // something has played on for 1.5 s (YouTube may not show it at once).
            if (_incoming && sync && playing) {
                double start = isfinite(_inSoundStart) ? _inSoundStart : _inFirst;
                startFade = (_newSongSeen && clock >= start) || clock - _inFirst > 1.5;
            } else if (_incoming && !sync) { // its clock wasn't found: go by the time
                startFade = (_newSongSeen && host - _inFirstHost > 0.3) || host - _inFirstHost > 1.5;
            }
            if (startFade) {
                _change = MXChangeFading;
                _fadeFrom = isfinite(clock) ? clock : NAN;
                _fadeFromHost = host;
                Note([NSString stringWithFormat:@"next song in after %.0f ms, its sound at %.2f s",
                      since * 1000, isfinite(_inSoundStart) && isfinite(_inFirst) ? _inSoundStart - _inFirst : 0]);
            } else if (since > kNewSongWait) { done = YES; why = @"ended: the next song didn't start"; }
        } else if (change == MXChangeFading) {
            double t = isfinite(_fadeFrom) && isfinite(clock) ? (clock - _fadeFrom) / _fadeLength
                                                              : (host - _fadeFromHost) / _fadeLength;
            mx_fade_gains(t, &out, &in);
            _gain = (float)in;
            paused = sync && !playing;
            if (t >= 1) done = YES;
        }
        if (since > 15) { done = YES; why = @"ended: took too long"; }
    }
    if (change == MXChangeFading && !done) {
        [tail setPaused:paused];
        [tail setGain:out];
        [self applyGain];
    }
    if (done) [self finish:why];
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

- (void)finish:(NSString *)why {
    MXTail *tail;
    @synchronized (self) {
        if (_change == MXChangeNone && _gain == 1) return;
        if (why) Note(why);
        else if (_change == MXChangeFading) Note(@"done");
        tail = _tail;
        _tail = nil;
        _change = MXChangeNone;
        _gain = 1;
        _incoming = nil;
        [_intro removeAllObjects];
    }
    [tail stop];
    [self applyGain];
}

@end
