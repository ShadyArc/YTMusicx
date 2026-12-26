#import "MXBeatListener.h"
#import <QuartzCore/QuartzCore.h>
#import "MXBeatStore.h"
#import "MXBuffers.h"
#import "MXProbe.h"
#import "../AIPlaylist/MusicModel/mx_resample.h"
#import "../Utils/NSBundle+YTMU.h"

static const double kShortest = 30;        // seconds of a song's start or ending that are enough to go by
static const double kBetter = 10;          // it's heard again when there's this much more of it
static const double kShortestSong = 45;    // seconds: shorter is likely an ad or a jingle
static const double kLongestSong = 15 * 60; // longer is likely a podcast or a mix
static const double kMostUnknown = 70;     // seconds held while it isn't known which song it is
static const double kLargestGap = 0.02;    // buffers further apart than this don't belong together
static const double kSongTime = 0.3;       // the player's clock counts as the song's time when it's this close
static const double kNearlyAll = 0.35;    // the ending is loaded early up to 0.3 s before the song's end (mx_wants_more)
static const double kUnloadAfter = 60;     // seconds without listening
static const double kOpusStart = -312.0 / 48000; // where opus songs start on the player's clock, until one was seen
static const NSUInteger kMostWaiting = 4;  // stretches of audio (about 1.2 MB each)
static const int kMostNotes = 500;         // lines in the test log

static void Note(NSString *line) {
    static int notes = 0;
    @synchronized ([MXBeatListener class]) { if (notes++ >= kMostNotes) return; }
    MXProbeNote([@"Beats: " stringByAppendingString:line]);
}

static uint32_t KindOf(CMAudioFormatDescriptionRef format) {
    const AudioStreamBasicDescription *a = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
    return a ? (uint32_t)a->mFormatID : 0;
}

// The loaded network. Each hearing holds its own reference.
@interface MXBeatNet : NSObject {
@public
    NSData *file; // mapped into memory; the network reads its weights from it
    mx_beatnet *net;
}
@end
@implementation MXBeatNet
- (void)dealloc { mx_beatnet_free(net); }
@end

// One unbroken stretch of audio on one of YouTube's players.
@interface MXStretch : NSObject {
@public
    double start, end;       // the player's clock
    double seen;             // where it ended the last time the song's time came by
    NSMutableArray *buffers; // of the parts still needed, in order
    NSString *song;          // nil until it's known
    double length;           // the song's; NAN until known
    BOOL startDone, endingDone;
}
@end
@implementation MXStretch
@end

@implementation MXBeatListener {
    NSMapTable *_stretches;  // renderer -> MXStretch (weak keys)
    NSMutableSet *_waiting;  // song and edge, to be heard
    dispatch_queue_t _queue, _soonQueue; // the second one for what's needed in seconds
    NSObject *_netLock;      // for the three below
    MXBeatNet *_net;
    BOOL _broken;            // no model, or it didn't load
    CFTimeInterval _lastUse;
    id _heardFormat;         // the CMAudioFormatDescription of what YouTube's player loaded last
    double _opusStart;       // where the last opus song started on its player's clock
    BOOL _otherClockSaid;
}

+ (instancetype)shared {
    static MXBeatListener *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MXBeatListener new]; });
    return s;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _stretches = [NSMapTable weakToStrongObjectsMapTable];
    _waiting = [NSMutableSet set];
    _queue = dispatch_queue_create("musicx.beats", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    _soonQueue = dispatch_queue_create("musicx.beats.soon", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    _netLock = [NSObject new];
    _opusStart = kOpusStart;
    return self;
}

#pragma mark Holding on to the audio

- (void)player:(id)renderer loads:(CMSampleBufferRef)buffer from:(double)start to:(double)end {
    if (!renderer || !buffer || !isfinite(start) || !(end > start)) return;
    CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
    @synchronized (self) {
        if (format) _heardFormat = (__bridge id)format;
        MXStretch *s = [_stretches objectForKey:renderer];
        if (s && fabs(start - s->end) > kLargestGap) {
            [self leave:s];
            s = nil;
        }
        if (!s) {
            s = [MXStretch new];
            s->start = s->end = start;
            s->length = NAN;
            s->buffers = [NSMutableArray array];
            [_stretches setObject:s forKey:renderer];
            if (fabs(start) < 0.02 && KindOf(format) == kAudioFormatOpus) _opusStart = start;
        }
        s->end = end;
        BOOL needed = isfinite(s->length)
            ? (!s->startDone && start < MX_BEAT_SECONDS) || (!s->endingDone && end > s->length - MX_BEAT_SECONDS)
            : end - s->start < kMostUnknown;
        CMSampleBufferRef copy = needed ? MXCopyBuffer(buffer) : NULL;
        if (copy) [s->buffers addObject:(__bridge_transfer id)copy];
    }
}

- (void)playerStartsOver:(id)renderer {
    if (!renderer) return;
    @synchronized (self) {
        MXStretch *s = [_stretches objectForKey:renderer];
        if (!s) return;
        [self leave:s];
        [_stretches removeObjectForKey:renderer];
    }
}

- (void)forget {
    @synchronized (self) { [_stretches removeAllObjects]; }
}

#pragma mark Which song it is

- (void)song:(NSString *)videoId playsOn:(id)renderer clockAhead:(double)ahead length:(double)length at:(double)now {
    if (!videoId.length || !renderer) return;
    @synchronized (self) {
        // Another player's song is over: what there is of its start may still do.
        NSMutableArray *left = nil;
        for (id other in _stretches) {
            MXStretch *s = [_stretches objectForKey:other];
            if (other == renderer || !s->song || [s->song isEqualToString:videoId]) continue;
            if (!left) left = [NSMutableArray array];
            [left addObject:other];
        }
        for (id other in left) {
            [self leave:[_stretches objectForKey:other]];
            [_stretches removeObjectForKey:other];
        }

        MXStretch *s = [_stretches objectForKey:renderer];
        if (!s || !isfinite(length) || length <= 0) return;
        if (!(fabs(ahead) <= kSongTime)) {
            // It says the old song while the next one loads, or it counts in another way.
            if (s->song) return;
            if (now > 2 && now < length - 2 && !_otherClockSaid) {
                _otherClockSaid = YES;
                Note([NSString stringWithFormat:@"the player's clock is %.1f s ahead of the song's time: such songs aren't listened to", ahead]);
            }
            if (now > 2 && now < length - 2) [self drop:s];
            return;
        }
        if (![s->song isEqualToString:videoId] || fabs(s->length - length) > 0.05 || !isfinite(s->length)) {
            BOOL right = length >= kShortestSong && length <= kLongestSong;
            s->song = [videoId copy];
            s->length = length;
            s->startDone = !right || s->start > 0.1 || ![self wants:MXSongStart of:videoId seconds:MIN(length, MX_BEAT_SECONDS)];
            s->endingDone = !right || ![self wants:MXSongEnding of:videoId seconds:length - MAX(s->start, length - MX_BEAT_SECONDS)];
        }
        // All of it is there once nothing more comes. Near the end, what there is will do.
        BOOL whole = s->end == s->seen && s->end >= length - (now > length - 4 ? 1.0 : kNearlyAll);
        s->seen = s->end;
        if (!s->startDone && (whole || s->end >= MX_BEAT_SECONDS)) {
            s->startDone = YES;
            [self hear:s edge:MXSongStart];
        }
        if (!s->endingDone && whole) {
            s->endingDone = YES;
            [self hear:s edge:MXSongEnding];
        }
        [self tidy:s];
    }
}

- (BOOL)wants:(MXSongEdge)edge of:(NSString *)videoId seconds:(double)seconds {
    MXHeard before;
    if (seconds < kShortest) return NO;
    return ![[MXBeatStore shared] heard:&before edge:edge of:videoId] || seconds > before.seconds + kBetter;
}

- (void)drop:(MXStretch *)s {
    s->startDone = s->endingDone = YES;
    s->length = 0;
    [s->buffers removeAllObjects];
}

// Lets go of the buffers that aren't needed any more.
- (void)tidy:(MXStretch *)s {
    if (s->startDone && s->endingDone) {
        [s->buffers removeAllObjects];
        return;
    }
    double from = s->endingDone ? INFINITY : s->length - MX_BEAT_SECONDS;
    NSUInteger drop = 0;
    if (s->startDone) {
        for (id item in s->buffers) {
            double start, end;
            MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
            if (end > from) break;
            drop++;
        }
    }
    if (drop) [s->buffers removeObjectsInRange:NSMakeRange(0, drop)];
}

// You skipped or sought: the part of the song's start that was loaded may be enough.
- (void)leave:(MXStretch *)s {
    if (s->song && !s->startDone && s->end >= kShortest && [self wants:MXSongStart of:s->song seconds:MIN(s->end, MX_BEAT_SECONDS)])
        [self hear:s edge:MXSongStart];
    s->startDone = s->endingDone = YES;
    [s->buffers removeAllObjects];
}

#pragma mark Hearing it

// Called locked.
- (void)hear:(MXStretch *)s edge:(MXSongEdge)edge {
    double from = edge == MXSongStart ? s->start : MAX(s->start, s->end - MX_BEAT_SECONDS), to = MIN(s->end, from + MX_BEAT_SECONDS);
    NSString *song = s->song, *key = [NSString stringWithFormat:@"%d%@", (int)edge, song];
    if ([_waiting containsObject:key] || _waiting.count >= kMostWaiting) return;
    NSMutableArray *buffers = [NSMutableArray array];
    for (id item in s->buffers) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (end > from && start < to) [buffers addObject:item];
    }
    if (!buffers.count) return;
    [_waiting addObject:key];
    dispatch_async(_queue, ^{
        @autoreleasepool { [self hear:buffers from:from to:to edge:edge soon:NO of:song]; }
        @synchronized (self) { [self->_waiting removeObject:key]; }
    });
}

- (BOOL)canHearFiles {
    @synchronized (self) { return KindOf((__bridge CMAudioFormatDescriptionRef)_heardFormat) == kAudioFormatOpus; }
}

- (void)hearStart:(NSData *)file of:(NSString *)videoId {
    if (!file.length || !videoId.length) return;
    NSString *key = [NSString stringWithFormat:@"%d%@", (int)MXSongStart, videoId];
    id format;
    double from;
    @synchronized (self) {
        if (!_heardFormat || [_waiting containsObject:key]) return;
        [_waiting addObject:key];
        format = _heardFormat;
        from = _opusStart;
    }
    dispatch_async(_soonQueue, ^{
        @autoreleasepool {
            NSArray *buffers = MXOpusBuffers(file, (__bridge CMAudioFormatDescriptionRef)format, from, MX_BEAT_SECONDS);
            if (buffers.count) [self hear:buffers from:from to:from + MX_BEAT_SECONDS edge:MXSongStart soon:YES of:videoId];
            else Note(@"the first minute that was downloaded isn't what this phone plays");
        }
        @synchronized (self) { [self->_waiting removeObject:key]; }
    });
}

- (void)hear:(NSArray *)buffers from:(double)from to:(double)to edge:(MXSongEdge)edge soon:(BOOL)soon of:(NSString *)song {
    NSString *name = MXProbeNameOf(song), *which = edge == MXSongStart ? @"a song's start" : @"a song's ending";
    if (name) which = [(edge == MXSongStart ? @"the start of " : @"the ending of ") stringByAppendingString:name];
    MXBeatNet *net = [self loadedNet];
    if (!net) return;
    CFTimeInterval began = CACurrentMediaTime();
    int count = 0;
    uint32_t codec = 0;
    double start = 0;
    NSData *sound = [self soundOf:buffers from:from to:to start:&start count:&count codec:&codec];
    CFTimeInterval decoded = CACurrentMediaTime();
    if (!sound || (double)count / MX_BEAT_RATE < kShortest - 1) {
        Note([which stringByAppendingString:@" couldn't be decoded"]);
        return;
    }
    MXHeard h, before;
    memset(&h, 0, sizeof h);
    h.seconds = (double)count / MX_BEAT_RATE;
    int result = soon ? mx_song_start_find(net->net, sound.bytes, count, &h.seconds, &h.beats)
                      : mx_song_beats_find(net->net, sound.bytes, count, &h.beats);
    CFTimeInterval found = CACurrentMediaTime();
    [self useAgain];
    if (result < 0) {
        Note([NSString stringWithFormat:@"%@ couldn't be heard (%d)", which, result]);
        return;
    }
    h.codec = codec;
    BOOL again = [[MXBeatStore shared] heard:&before edge:edge of:song];
    if (again && before.seconds > h.seconds) return; // its player was faster
    NSString *took = [NSString stringWithFormat:@"%.1f s of it heard in %.1f s, %.1f s of that decoding", h.seconds, found - began, decoded - began];
    if (result > 0) {
        double sounds = edge == MXSongStart && h.beats.first_bar > 0 ? start + h.beats.first_bar : 0;
        memset(&h.beats, 0, sizeof h.beats);
        h.beats.first_bar = sounds;
        h.beats.loud_bar = h.beats.early_bar = -1;
        Note([NSString stringWithFormat:@"%@: no beat to go by; %@", which, took]);
    } else {
        h.beats.start += start;
        h.beats.first_bar += start;
        h.beats.last_bar += start;
        h.beats.loud_end += start;
        if (h.beats.loud_bar >= 0) h.beats.loud_bar += start;
        if (h.beats.early_bar >= 0) h.beats.early_bar += start;
        mx_song_beats b = h.beats;
        NSString *where = edge == MXSongStart
            ? [NSString stringWithFormat:@"first bar at %.3f s, %@", b.first_bar,
               b.early_bar >= 0 ? [NSString stringWithFormat:@"loud from %.2f s but for a break before %.2f s", b.early_bar, b.loud_bar]
               : b.loud_bar >= 0 ? [NSString stringWithFormat:@"quiet until %.2f s", b.loud_bar] : @"no quiet opening"]
            : [NSString stringWithFormat:@"last bar at %.3f s, music until %.2f s", b.last_bar, b.loud_end];
        Note([NSString stringWithFormat:@"%@: %.3f beats a minute, %@ (steady %.0f%%, drums agree %.0f%%, sure of the bar %.0f%%); %@",
              which, 60 / b.period, where, b.steady * 100, b.tight * 100, b.sure * 100, took]);
        if (again && edge == MXSongStart && before.beats.beats) {
            double at = b.loud_bar >= 0 ? b.loud_bar : b.first_bar, beats = (at - before.beats.first_bar) / before.beats.period;
            Note([NSString stringWithFormat:@"the quick listen had it %.1f ms off there, on beat %d of the bar",
                  (beats - round(beats)) * before.beats.period * 1000, ((int)lround(beats) % 4 + 4) % 4 + 1]);
        }
    }
    [[MXBeatStore shared] keep:h edge:edge of:song];
}

// Mono at MX_BEAT_RATE, from the player's clock `from` to `to`; nil when it can't be decoded
// or comes out short, as then its times would be off.
- (NSData *)soundOf:(NSArray *)buffers from:(double)from to:(double)to start:(double *)startOut count:(int *)count codec:(uint32_t *)codec {
    CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)buffers.firstObject);
    const AudioStreamBasicDescription *a = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
    *codec = a ? (uint32_t)a->mFormatID : 0;
    double rate = 0, start = 0, first, last, end;
    NSData *mono = MXDecodeMono(buffers, YES, &rate, &start);
    MXBufferSpan((__bridge CMSampleBufferRef)buffers.lastObject, &last, &end);
    if (!mono) return nil;
    long n = (long)(mono.length / sizeof(float));
    if (fabs(n / rate - (end - start)) > 0.025) return nil;
    long skip = lround(MAX(0, from - start) * rate), most = lround((to - from) * rate);
    n = MIN(n - skip, most);
    if (n <= 0) return nil;
    first = start + skip / rate;
    int room = (int)(n * (double)MX_BEAT_RATE / rate) + 2;
    NSMutableData *sound = [NSMutableData dataWithLength:(NSUInteger)room * sizeof(float)];
    *count = mx_resample((const float *)mono.bytes + skip, (int)n, rate, sound.mutableBytes, room);
    *startOut = first;
    return *count > 0 ? sound : nil;
}

#pragma mark The model

- (MXBeatNet *)loadedNet {
    @synchronized (_netLock) { return [self loadNet]; }
}

- (MXBeatNet *)loadNet {
    if (_net || _broken) return _net;
    NSString *path = [[NSBundle.ytmu_defaultBundle.bundlePath stringByAppendingPathComponent:@"MusicModel"] stringByAppendingPathComponent:@"beat.mxb"];
    MXBeatNet *net = [MXBeatNet new];
    net->file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    net->net = net->file ? mx_beatnet_load(net->file.bytes, net->file.length) : NULL;
    if (net->net) _net = net;
    else {
        _broken = YES;
        Note(net->file ? @"the beat finder's file is broken" : @"the beat finder's file isn't in the app");
    }
    return _net;
}

// Let go of after a minute without listening.
- (void)useAgain {
    @synchronized (_netLock) { _lastUse = CACurrentMediaTime(); }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kUnloadAfter * NSEC_PER_SEC)), _queue, ^{
        @synchronized (self->_netLock) { if (CACurrentMediaTime() - self->_lastUse >= kUnloadAfter - 1) self->_net = nil; }
    });
}

@end
