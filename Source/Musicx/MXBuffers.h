#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// Working with the audio buffers YouTube Music's player hands to its renderers.

// Where a buffer's audio starts and ends in seconds, on its renderer's clock.
void MXBufferSpan(CMSampleBufferRef buffer, double *start, double *end);

// A copy with its own bytes (YouTube's player may reuse the memory of its own), or NULL.
CMSampleBufferRef MXCopyBuffer(CMSampleBufferRef source) CF_RETURNS_RETAINED;

typedef NS_ENUM(NSInteger, MXDecoded) {
    MXDecodedSound,     // here is its sound (it can be a little short: decoders start late)
    MXDecodedNothing,   // nothing in this one
    MXDecodedNewFormat, // another format than the buffers before it: not decoded
    MXDecodedFailed,    // this audio can't be decoded
};

// Turns one song's buffers into sound, one after the other. Compressed audio only
// (opus, AAC). One thread at a time.
@interface MXDecoder : NSObject
@property (nonatomic, readonly) AVAudioFormat *output; // floats, one plane per channel; nil until the first buffer
@property (nonatomic) BOOL keepsPriming;               // set before the first buffer: every frame comes out, also the decoder's run-up
- (MXDecoded)decode:(CMSampleBufferRef)buffer into:(AVAudioPCMBuffer **)sound;
@end

// Plain sound to hand to a player of ours: interleaved floats, one or two channels. NULL when
// it can't be made.
CMAudioFormatDescriptionRef MXSoundFormat(double rate, int channels) CF_RETURNS_RETAINED;
CMSampleBufferRef MXSoundBuffer(const float *pcm, int frames, int channels, CMAudioFormatDescriptionRef format, CMTime at) CF_RETURNS_RETAINED;

// The first `seconds` of a WebM file's opus packets (MusicModel/mx_webm.h) as buffers of `format`,
// like the ones YouTube's player loads. The first one is at `start`. nil when they don't fit it.
NSArray *MXOpusBuffers(NSData *file, CMAudioFormatDescriptionRef format, double start, double seconds);

// Decoded sound (one plane per channel) as interleaved floats; nil when there's none.
NSMutableData *MXInterleaved(AVAudioPCMBuffer *sound, int channels);

// The buffers' sound as mono floats, from where the first one starts (`start`, their clock).
// Compressed audio only; nil when it can't be decoded. With `keepsPriming` every frame comes
// out, also the decoder's run-up, so the sound is exactly where the buffers have it.
NSData *MXDecodeMono(NSArray *buffers, BOOL keepsPriming, double *rate, double *start);
