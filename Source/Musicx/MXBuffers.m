#import "MXBuffers.h"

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
