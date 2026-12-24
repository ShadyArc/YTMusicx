#import "YTMUSoundModel.h"
#import <AVFoundation/AVFoundation.h>
#import "../Utils/NSBundle+YTMU.h"
#import "MusicModel/mx_listen.h"
#import "MusicModel/mx_key.h"
#import "MusicModel/mx_beats.h"

// The loaded networks. Each listen holds its own reference, so -unload never frees
// them under a listen that is still running.
@interface YTMUSoundNets : NSObject {
  @public
    mx_net *effnet, *heads;
}
@property (nonatomic, strong) NSDictionary *vocabulary; // labels.json
@end

@implementation YTMUSoundNets
- (void)dealloc {
    mx_net_free(effnet);
    mx_net_free(heads);
}
@end

// The beat finder. The file stays mapped into memory, as the network reads its weights from it.
@interface YTMUSpeedNet : NSObject {
  @public
    NSData *file;
    mx_beatnet *net;
}
@end

@implementation YTMUSpeedNet
- (void)dealloc { mx_beatnet_free(net); }
@end

@interface YTMUSoundModel ()
@property (atomic, strong) YTMUSoundNets *nets;
@property (atomic, strong) YTMUSpeedNet *speedNet;
@property (atomic) BOOL speedFailed;
@property (nonatomic, strong) NSObject *speedLock; // one at a time: each takes about 45 MB while it runs
@property (atomic) BOOL failed; // the files are broken: don't try again for every song
@property (atomic) NSTimeInterval lastUse;
@end

static const double kMaxSeconds = 60;
// Of a 30-second preview: enough to be within 0.3 beats a minute of the whole song (checked on 12
// songs), at two thirds of the work.
static const double kSpeedSeconds = 20;

// The audio as mono floats at `wanted` samples a second, or nil.
static NSData *DecodeMono(NSURL *url, double wanted) {
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:nil];
    AVAudioFormat *format = file.processingFormat; // non-interleaved 32-bit floats
    double rate = format.sampleRate;
    AVAudioChannelCount channels = format.channelCount;
    if (!file || file.length <= 0 || rate < 8000 || !channels) return nil;
    AVAudioFrameCount total = (AVAudioFrameCount)MIN((double)file.length, rate * kMaxSeconds);

    // Mix to mono ourselves (the mean of the channels, as Essentia does), a chunk at a time.
    AVAudioFormat *monoFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:rate
                                                                   channels:1 interleaved:NO];
    AVAudioPCMBuffer *mono = [[AVAudioPCMBuffer alloc] initWithPCMFormat:monoFormat frameCapacity:total];
    AVAudioPCMBuffer *chunk = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:32768];
    if (!mono || !chunk) return nil;
    float *m = mono.floatChannelData[0];
    AVAudioFrameCount have = 0;
    while (have < total) {
        if (![file readIntoBuffer:chunk frameCount:MIN(32768u, total - have) error:nil] || !chunk.frameLength) break;
        float *const *in = chunk.floatChannelData;
        if (!in) return nil;
        for (AVAudioFrameCount i = 0; i < chunk.frameLength; i++) {
            float sum = 0;
            for (AVAudioChannelCount c = 0; c < channels; c++) sum += in[c][i];
            m[have + i] = sum / channels;
        }
        have += chunk.frameLength;
    }
    if (!have) return nil;
    mono.frameLength = have;

    AVAudioFormat *outFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:wanted
                                                                  channels:1 interleaved:NO];
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:monoFormat toFormat:outFormat];
    if (!converter) return nil;
    converter.sampleRateConverterQuality = AVAudioQualityMax;
    AVAudioFrameCount capacity = (AVAudioFrameCount)ceil(have * wanted / rate) + 4096;
    AVAudioPCMBuffer *out = [[AVAudioPCMBuffer alloc] initWithPCMFormat:outFormat frameCapacity:capacity];
    if (!out) return nil;
    __block BOOL given = NO;
    AVAudioConverterOutputStatus status = [converter convertToBuffer:out error:nil
        withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount count, AVAudioConverterInputStatus *inputStatus) {
            if (given) {
                *inputStatus = AVAudioConverterInputStatus_EndOfStream;
                return nil;
            }
            given = YES;
            *inputStatus = AVAudioConverterInputStatus_HaveData;
            return mono;
        }];
    if (status == AVAudioConverterOutputStatus_Error || !out.frameLength) return nil;
    return [NSData dataWithBytes:out.floatChannelData[0] length:out.frameLength * sizeof(float)];
}

@implementation YTMUSoundModel

+ (instancetype)shared {
    static YTMUSoundModel *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [YTMUSoundModel new];
        s.speedLock = [NSObject new];
    });
    return s;
}

- (NSString *)pathFor:(NSString *)name {
    return [[NSBundle.ytmu_defaultBundle.bundlePath stringByAppendingPathComponent:@"MusicModel"] stringByAppendingPathComponent:name];
}

- (BOOL)isAvailable {
    if (self.failed) return NO;
    for (NSString *name in @[@"effnet.mxn", @"heads.mxn", @"labels.json"])
        if (![[NSFileManager defaultManager] fileExistsAtPath:[self pathFor:name]]) return NO;
    return YES;
}

- (YTMUSoundNets *)loadedNets {
    @synchronized (self) {
        if (self.nets || self.failed) return self.nets;
        // Mapped, not read: mx_net_load copies the weights out, then the mapping goes away.
        NSData *effnet = [NSData dataWithContentsOfFile:[self pathFor:@"effnet.mxn"] options:NSDataReadingMappedIfSafe error:nil];
        NSData *heads = [NSData dataWithContentsOfFile:[self pathFor:@"heads.mxn"] options:NSDataReadingMappedIfSafe error:nil];
        NSData *json = [NSData dataWithContentsOfFile:[self pathFor:@"labels.json"]];
        id vocabulary = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
        YTMUSoundNets *nets = [YTMUSoundNets new];
        nets->effnet = effnet ? mx_net_load(effnet.bytes, effnet.length) : NULL;
        nets->heads = heads ? mx_net_load(heads.bytes, heads.length) : NULL;
        nets.vocabulary = [vocabulary isKindOfClass:[NSDictionary class]] ? vocabulary : nil;
        if (!nets->effnet || !nets->heads || !nets.vocabulary) {
            self.failed = YES;
            return nil;
        }
        self.nets = nets;
        return nets;
    }
}

- (YTMUSoundLabels *)labelsForAudioFile:(NSURL *)url {
    self.lastUse = [NSDate timeIntervalSinceReferenceDate];
    YTMUSoundLabels *labels = [self listenTo:url];
    [self unloadWhenIdle];
    return labels;
}

- (YTMUSoundLabels *)listenTo:(NSURL *)url {
    YTMUSoundNets *nets = [self loadedNets];
    if (!nets || !url) return nil;
    NSData *pcm;
    @autoreleasepool {
        pcm = DecodeMono(url, MX_SAMPLE_RATE);
    }
    if (!pcm || pcm.length / sizeof(float) > INT_MAX) return nil;
    mx_result result;
    int samples = (int)(pcm.length / sizeof(float));
    if (mx_listen(nets->effnet, nets->heads, pcm.bytes, samples, &result) != 0) return nil;
    YTMUSoundLabels *labels = [YTMUSoundLabels labelsWithStyles:[NSData dataWithBytes:result.styles length:sizeof result.styles]
                                                          heads:[NSData dataWithBytes:result.heads length:sizeof result.heads]
                                                      embedding:[NSData dataWithBytes:result.fingerprint length:sizeof result.fingerprint]
                                                     vocabulary:nets.vocabulary];
    // The key, from the same clip: a few dozen FFTs, next to nothing beside the network.
    mx_key key;
    int found = labels ? mx_key_detect(pcm.bytes, samples, &key) : -1;
    if (found == 0) {
        labels.keyTonic = key.tonic;
        labels.keyMode = key.mode;
        labels.keyClarity = key.strength;
    } else if (found == 1) {
        labels.keyClarity = 0; // looked for, none to hear: not looked for again
    }
    return labels;
}

- (BOOL)hearsBeats {
    return !self.speedFailed && [[NSFileManager defaultManager] fileExistsAtPath:[self pathFor:@"beat.mxb"]];
}

- (BOOL)speedOfAudioFile:(NSURL *)url bpm:(double *)bpm steady:(double *)steady {
    if (!url || ![self hearsBeats]) return NO;
    self.lastUse = [NSDate timeIntervalSinceReferenceDate];
    NSData *pcm;
    @autoreleasepool {
        pcm = DecodeMono(url, MX_BEAT_RATE);
    }
    NSUInteger samples = pcm.length / sizeof(float), wanted = (NSUInteger)(kSpeedSeconds * MX_BEAT_RATE);
    int result = -1;
    mx_song_beats beats;
    if (samples > 2 * MX_BEAT_RATE) @synchronized (self.speedLock) {
        if (!self.speedNet) {
            YTMUSpeedNet *loaded = [YTMUSpeedNet new];
            loaded->file = [NSData dataWithContentsOfFile:[self pathFor:@"beat.mxb"] options:NSDataReadingMappedAlways error:nil];
            loaded->net = loaded->file ? mx_beatnet_load(loaded->file.bytes, loaded->file.length) : NULL;
            if (!loaded->net) {
                self.speedFailed = YES;
                return NO;
            }
            self.speedNet = loaded;
        }
        NSUInteger length = MIN(samples, wanted);
        result = mx_song_beats_find(self.speedNet->net, (const float *)pcm.bytes + (samples - length) / 2, (int)length, &beats);
    }
    [self unloadWhenIdle];
    if (result < 0) return NO;
    BOOL found = result == 0 && beats.beats > 0 && beats.period > 0;
    if (bpm) *bpm = found ? 60 / beats.period : 0;
    if (steady) *steady = found ? beats.steady : 0;
    return YES;
}

// Freed after a minute without listening, whoever was listening: the app needn't
// keep about 30 MB it isn't using.
- (void)unloadWhenIdle {
    NSTimeInterval at = [NSDate timeIntervalSinceReferenceDate];
    self.lastUse = at;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (self.lastUse == at) [self unload]; // nothing listened to since
    });
}

- (void)unload {
    self.nets = nil;
    @synchronized (self.speedLock) { self.speedNet = nil; }
}

@end
