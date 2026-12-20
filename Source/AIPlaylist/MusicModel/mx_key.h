// The musical key of a clip, and how clearly the music sits in it. Apple Music gets the key
// from its servers; this works it out from the preview the music model already decodes:
// the strong frequencies of each frame folded into 12 note classes (as Essentia's HPCP does),
// averaged, then compared with the Krumhansl-Kessler major and minor key profiles.
// Plain C, so it runs and is tested on any machine.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int tonic;         // pitch class, 0 = C ... 11 = B; -1 when nothing was heard
    int mode;          // 0 major, 1 minor (as mx_pair's MX_MAJOR, MX_MINOR)
    float strength;    // key clarity, 0..1: how well the notes match that key's profile
    float chroma[12];  // the averaged note classes, the strongest at 1
} mx_key;

// pcm16k: n samples of 16 kHz mono audio. Returns 0 when *out is filled; 1 when there is
// nothing to hear (under one 0.256 s frame, or silent), with tonic -1 and strength 0; -1 when
// out of memory.
int mx_key_detect(const float *pcm16k, int n, mx_key *out);

#ifdef __cplusplus
}
#endif
