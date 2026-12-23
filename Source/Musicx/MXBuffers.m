#import "MXBuffers.h"
#import "../AIPlaylist/MusicModel/mx_webm.h"

void MXBufferSpan(CMSampleBufferRef buffer, double *start, double *end) {
    CMTime at = CMSampleBufferGetPresentationTimeStamp(buffer), length = CMSampleBufferGetDuration(buffer);
    double s = CMTIME_IS_NUMERIC(at) ? CMTimeGetSeconds(at) : NAN;
    double d = CMTIME_IS_NUMERIC(length) ? CMTimeGetSeconds(length) : NAN;
    if (!(d > 0)) {
        CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
        const AudioStreamBasicDescription *a = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
        double frames = (double)CMSampleBufferGetNumSamples(buffer) * (a && a->mFramesPerPacket ? a->mFramesPerPacket : 1);
        d = a && a->mSampleRate > 0 ? frames / a->mSampleRate : 0;
    }
    *start = s;
    *end = s + (d > 0 ? d : 0);
}

CMSampleBufferRef MXCopyBuffer(CMSampleBufferRef source) {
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

@implementation MXDecoder {
    AVAudioConverter *_converter;
    AVAudioFormat *_input;
    id _format; // the CMFormatDescription it was made for
}

- (MXDecoded)prepareFor:(CMAudioFormatDescriptionRef)format {
    const AudioStreamBasicDescription *a = CMAudioFormatDescriptionGetStreamBasicDescription(format);
    if (!a || a->mFormatID == kAudioFormatLinearPCM || !(a->mSampleRate > 0) || a->mChannelsPerFrame < 1) return MXDecodedFailed;
    _input = [[AVAudioFormat alloc] initWithCMAudioFormatDescription:format];
    if (_input && !_input.magicCookie) {
        size_t size = 0;
        const void *cookie = CMAudioFormatDescriptionGetMagicCookie(format, &size);
        if (cookie && size) _input.magicCookie = [NSData dataWithBytes:cookie length:size];
    }
    _output = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:a->mSampleRate
                                                 channels:a->mChannelsPerFrame interleaved:NO];
    _converter = _input && _output ? [[AVAudioConverter alloc] initFromFormat:_input toFormat:_output] : nil;
    if (!_converter) return MXDecodedFailed;
    if (_keepsPriming) _converter.primeMethod = AVAudioConverterPrimeMethod_None;
    _format = (__bridge id)format;
    return MXDecodedSound;
}

- (MXDecoded)decode:(CMSampleBufferRef)buffer into:(AVAudioPCMBuffer **)sound {
    *sound = nil;
    CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
    if (!format) return MXDecodedNothing;
    if (!_format) {
        if ([self prepareFor:format] == MXDecodedFailed) return MXDecodedFailed;
    } else if (!CMFormatDescriptionEqual(format, (__bridge CMFormatDescriptionRef)_format)) {
        return MXDecodedNewFormat;
    }
    const AudioStreamPacketDescription *packets = NULL;
    size_t packetsSize = 0;
    CMBlockBufferRef data = CMSampleBufferGetDataBuffer(buffer);
    if (!data || CMSampleBufferGetAudioStreamPacketDescriptionsPtr(buffer, &packets, &packetsSize) != noErr || !packets) return MXDecodedNothing;
    AVAudioPacketCount count = (AVAudioPacketCount)(packetsSize / sizeof(AudioStreamPacketDescription));
    size_t length = CMBlockBufferGetDataLength(data);
    NSInteger largest = 0;
    for (AVAudioPacketCount i = 0; i < count; i++) largest = MAX(largest, (NSInteger)packets[i].mDataByteSize);
    if (!count || !length || !largest) return MXDecodedNothing;
    AVAudioCompressedBuffer *packed = [[AVAudioCompressedBuffer alloc] initWithFormat:_input packetCapacity:count maximumPacketSize:largest];
    if (!packed || (size_t)count * (size_t)largest < length
        || CMBlockBufferCopyDataBytes(data, 0, length, packed.data) != kCMBlockBufferNoErr) return MXDecodedNothing;
    memcpy(packed.packetDescriptions, packets, count * sizeof(AudioStreamPacketDescription));
    packed.packetCount = count;
    packed.byteLength = (uint32_t)length;

    UInt32 perPacket = _input.streamDescription->mFramesPerPacket ?: 5760; // opus packets are up to 120 ms
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_output frameCapacity:count * perPacket + 4096];
    __block BOOL given = NO;
    NSError *error = nil;
    AVAudioConverterOutputStatus status = [_converter convertToBuffer:pcm error:&error
        withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount wanted, AVAudioConverterInputStatus *inputStatus) {
            if (given) { *inputStatus = AVAudioConverterInputStatus_NoDataNow; return nil; }
            given = YES;
            *inputStatus = AVAudioConverterInputStatus_HaveData;
            return packed;
        }];
    if (status == AVAudioConverterOutputStatus_Error) return MXDecodedFailed;
    *sound = pcm;
    return MXDecodedSound;
}

@end

CMAudioFormatDescriptionRef MXSoundFormat(double rate, int channels) {
    if (!(rate > 0) || channels < 1 || channels > 2) return NULL;
    AudioStreamBasicDescription a = {0};
    a.mSampleRate = rate;
    a.mFormatID = kAudioFormatLinearPCM;
    a.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    a.mChannelsPerFrame = (UInt32)channels;
    a.mBitsPerChannel = 32;
    a.mFramesPerPacket = 1;
    a.mBytesPerFrame = a.mBytesPerPacket = (UInt32)((size_t)channels * sizeof(float));
    CMAudioFormatDescriptionRef format = NULL;
    return CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &a, 0, NULL, 0, NULL, NULL, &format) == noErr ? format : NULL;
}

CMSampleBufferRef MXSoundBuffer(const float *pcm, int frames, int channels, CMAudioFormatDescriptionRef format, CMTime at) {
    size_t length = (size_t)frames * (size_t)channels * sizeof(float);
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef buffer = NULL;
    BOOL made = format && frames > 0
        && CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, length, kCFAllocatorDefault, NULL, 0, length,
                                              kCMBlockBufferAssureMemoryNowFlag, &block) == kCMBlockBufferNoErr && block
        && CMBlockBufferReplaceDataBytes(pcm, block, 0, length) == kCMBlockBufferNoErr
        && CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, block, format, frames, at, NULL, &buffer) == noErr;
    if (block) CFRelease(block);
    return made ? buffer : NULL;
}

// One buffer of packets `from` up to `to`, which follow each other in the song but not in the file.
static CMSampleBufferRef PacketsBuffer(const uint8_t *file, const mx_webm_packet *packets, int from, int to, CMAudioFormatDescriptionRef format, UInt32 each, double start) CF_RETURNS_RETAINED {
    NSMutableData *bytes = [NSMutableData data], *descriptions = [NSMutableData dataWithLength:(NSUInteger)(to - from) * sizeof(AudioStreamPacketDescription)];
    AudioStreamPacketDescription *d = descriptions.mutableBytes;
    for (int i = from; i < to; i++) {
        d[i - from] = (AudioStreamPacketDescription){.mStartOffset = (SInt64)bytes.length, .mVariableFramesInPacket = each ? 0 : (UInt32)packets[i].frames, .mDataByteSize = (UInt32)packets[i].size};
        [bytes appendBytes:file + packets[i].at length:packets[i].size];
    }
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef buffer = NULL;
    BOOL made = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, bytes.length, kCFAllocatorDefault, NULL, 0, bytes.length,
                                                   kCMBlockBufferAssureMemoryNowFlag, &block) == kCMBlockBufferNoErr && block
        && CMBlockBufferReplaceDataBytes(bytes.bytes, block, 0, bytes.length) == kCMBlockBufferNoErr
        && CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, block, format, to - from,
                                                                CMTimeMake(llround((start + packets[from].start) * 48000), 48000), d, &buffer) == noErr;
    if (block) CFRelease(block);
    return made ? buffer : NULL;
}

NSArray *MXOpusBuffers(NSData *file, CMAudioFormatDescriptionRef format, double start, double seconds) {
    const AudioStreamBasicDescription *a = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
    if (!a || a->mFormatID != kAudioFormatOpus) return nil;
    const int most = (int)ceil(seconds / 0.0025) + 1, together = 50; // packets are 2.5 ms or more, mostly 20
    NSMutableData *room = [NSMutableData dataWithLength:(NSUInteger)most * sizeof(mx_webm_packet)];
    mx_webm_packet *packets = room.mutableBytes;
    mx_webm_info info;
    int count = mx_webm_packets(file.bytes, file.length, packets, most, &info);
    if (count <= 0 || info.channels != (int)a->mChannelsPerFrame) return nil;
    NSMutableArray *out = [NSMutableArray array];
    while (count && packets[count - 1].start >= seconds) count--;
    for (int i = 0; i < count; i++) if (a->mFramesPerPacket && packets[i].frames != (int)a->mFramesPerPacket) return nil;
    for (int from = 0; from < count; from += together) {
        CMSampleBufferRef buffer = PacketsBuffer(file.bytes, packets, from, MIN(from + together, count), format, a->mFramesPerPacket, start);
        if (!buffer) return nil;
        [out addObject:(__bridge_transfer id)buffer];
    }
    return out;
}

NSMutableData *MXInterleaved(AVAudioPCMBuffer *sound, int channels) {
    int frames = (int)sound.frameLength;
    float *const *planes = sound.floatChannelData;
    if (frames <= 0 || !planes) return nil;
    NSMutableData *pcm = [NSMutableData dataWithLength:(NSUInteger)frames * (NSUInteger)channels * sizeof(float)];
    float *out = pcm.mutableBytes;
    for (int c = 0; c < channels; c++)
        for (int i = 0; i < frames; i++) out[i * channels + c] = planes[c][i];
    return pcm;
}

NSData *MXDecodeMono(NSArray *buffers, BOOL keepsPriming, double *rateOut, double *startOut) {
    MXDecoder *decoder = [MXDecoder new];
    decoder.keepsPriming = keepsPriming;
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
            decoder.keepsPriming = keepsPriming;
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
