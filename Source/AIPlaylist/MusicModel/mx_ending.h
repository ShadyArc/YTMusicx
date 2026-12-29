// Makes the old song's sound during a change (mx_change.h): its own sound until its part
// begins, then its speed eased, its highs or its bass taken away and its volume brought down.
// Frame i of what's made is at `start` + i / rate on the change's clock.
#ifndef MX_ENDING_H
#define MX_ENDING_H

#include "mx_change.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mx_ending mx_ending;

// `start`: the song time of the first frame it's given. One or two channels. NULL on nonsense.
mx_ending *mx_ending_new(double start, double rate, int channels);
void mx_ending_free(mx_ending *e);

// More of the song's sound, in order, interleaved. 0, or negative when there's no memory for it.
int mx_ending_add(mx_ending *e, const float *pcm, int frames);
double mx_ending_loaded(const mx_ending *e); // song time up to which it has sound
double mx_ending_loudness(const mx_ending *e, double from, double to); // of the song itself (mx_loud.h), song time; NAN: no sound there

// Makes `frames` frames from frame `first` on. One stretch after the other: the filters carry on.
// Silent where it has no sound.
void mx_ending_make(mx_ending *e, const mx_change *c, long long first, float *out, int frames);

#ifdef __cplusplus
}
#endif
#endif
