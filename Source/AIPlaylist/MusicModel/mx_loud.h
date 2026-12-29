// How loud music sounds, the way broadcasters measure it (ITU-R BS.1770): deep bass counts for
// less than its plain level, the upper middle for more. In dB, so two songs can be compared.
#ifndef MX_LOUD_H
#define MX_LOUD_H

#ifdef __cplusplus
extern "C" {
#endif

// Of interleaved sound, all channels as one. NAN for under a twentieth of a second.
double mx_loudness(const float *pcm, long frames, int channels, double rate);

#ifdef __cplusplus
}
#endif
#endif
