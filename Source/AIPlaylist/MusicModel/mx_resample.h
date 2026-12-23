// Converts sound to the 22050 Hz the beat finder listens at, without moving it in time.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

#define MX_RESAMPLED_RATE 22050

// Mono floats at `rate` (a whole number, 8000 to 192000). Writes at most `max` samples;
// returns how many, 0 when there's nothing it can do.
int mx_resample(const float *in, int n, double rate, float *out, int max);

#ifdef __cplusplus
}
#endif
