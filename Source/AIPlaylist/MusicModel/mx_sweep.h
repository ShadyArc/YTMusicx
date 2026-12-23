// Holding back a song's bass while it rises under another one, so two basses never sound
// at once. A 24 dB per octave high-pass (4th order Butterworth) whose cutoff glides down
// while the song comes in, and which then blends out until the song is untouched. And the
// other way round for the song that goes: a low-pass that glides down takes its highs away.
#ifndef MX_SWEEP_H
#define MX_SWEEP_H

#ifdef __cplusplus
extern "C" {
#endif

// After the rise the filter blends out over this long.
#define MX_DRY_SECONDS 2.0

typedef struct {
    double z[2][2][2];       // per section, per channel
    double c[2][5];          // b0 b1 b2 a1 a2 per section
    long long step;          // which 10 ms step the numbers in c are for
    int ready;
} mx_filter;

void mx_filter_reset(mx_filter *f);

// The high-pass cutoff in Hz at point t (0 to 1) of the rise.
double mx_rise_cutoff(double t);

// Filters `frames` interleaved frames in place. `at` is how many seconds into the rise the
// first one is, `length` how long the rise lasts. One or two channels; call it buffer by
// buffer with the same filter. Anything senseless leaves the sound alone.
void mx_rise(mx_filter *f, double at, double length, double rate, float *pcm, int frames, int channels);

// The low-pass cutoff in Hz at point t (0 to 1) of the old song's fall.
#define MX_WET_SECONDS 1.0 // the filter blends in over this long from the start of the fall
double mx_fall_cutoff(double t);

// As mx_rise, for the song that goes. Before the fall the song is untouched.
void mx_fall(mx_filter *f, double at, double length, double rate, float *pcm, int frames, int channels);

#ifdef __cplusplus
}
#endif
#endif
