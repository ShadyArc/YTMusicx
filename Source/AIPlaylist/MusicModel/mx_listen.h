// Listens to a clip: mel frames (mx_mel), 128-frame patches through Discogs-EffNet and
// its heads (mx_net), averaged over the patches the way Essentia does it.
#pragma once

#include "mx_mel.h"
#include "mx_net.h"

#ifdef __cplusplus
extern "C" {
#endif

#define MX_STYLES 400       // Discogs styles, labels.json "styles"
#define MX_HEAD_FLOATS 118  // every head's outputs one after another, in labels.json "heads" order
#define MX_EMBED 1280       // embedding size
#define MX_BATCH 4          // patches through the network at a time

typedef struct {
    int patches;                      // how many patches were averaged
    float styles[MX_STYLES];          // mean style activations, 0..1
    float heads[MX_HEAD_FLOATS];      // mean head outputs
    float fingerprint[MX_EMBED];      // mean embedding (not normalized)
} mx_result;

// pcm16k: n samples of 16 kHz mono audio. Returns 0 when *out is filled, 1 when the clip
// is too short for one patch (under 128 frames, about 2 s), negative on an error (nets
// that aren't effnet.mxn and heads.mxn, out of memory). *out is all zero unless 0.
int mx_listen(const mx_net *effnet, const mx_net *heads, const float *pcm16k, int n, mx_result *out);

#ifdef __cplusplus
}
#endif
