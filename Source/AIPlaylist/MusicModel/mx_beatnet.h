// Runs the Beat This! network (CPJKU, MIT license; weights converted by
// tools/beatmodel/export_beat.py): for every 1/50 s of a sound picture, how much it sounds
// like a beat and like the first beat of a bar. Plain C, checked against PyTorch.
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MX_BEAT_BANDS 128  // mel bands per frame
#define MX_BEAT_CHUNK 1500 // the most frames at a time (30 s), as it was trained

typedef struct mx_beatnet mx_beatnet;

// `bytes` (beat.mxb, best mapped into memory) are used by every run: keep them until the
// net is freed. NULL when they aren't a whole, valid file.
mx_beatnet *mx_beatnet_load(const void *bytes, size_t length);
void mx_beatnet_free(mx_beatnet *net);

// mel: frames x MX_BEAT_BANDS. beat and downbeat get one value per frame; over 0 means
// more likely than not. Returns 0, or a negative number on an error. Takes about 45 MB
// while it runs. Safe from several threads at once.
int mx_beatnet_run(const mx_beatnet *net, const float *mel, int frames, float *beat, float *downbeat);

#ifdef __cplusplus
}
#endif
