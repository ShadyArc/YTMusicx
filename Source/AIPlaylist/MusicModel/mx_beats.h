// Finds a song's beats and bars in a minute of its sound, and draws a straight line through
// them, so another song can be lined up with it (docs/superpowers/plans/musicx-backlog.md,
// section 12). Plain C, checked against the scripts the owner's samples were made with.
#pragma once

#include "mx_beatnet.h"

#ifdef __cplusplus
extern "C" {
#endif

#define MX_BEAT_RATE 22050   // samples per second, mono
#define MX_BEAT_FPS 50       // frames per second
#define MX_BEAT_SECONDS 59.5 // the clip to use: two runs of the network
#define MX_START_SECONDS 20  // enough for a song's start; 15 leave some lines 4 ms off, 10 up to 60 ms

// The sound picture: frames for n samples (0 when too short), and the frames themselves,
// at most max_frames of MX_BEAT_BANDS values. Returns how many.
int mx_beat_frames(int n);
int mx_beat_mel(const float *pcm, int n, float *out, int max_frames);

// The network over any number of frames, 30 s at a time. 0, or negative on an error.
int mx_beat_logits(const mx_beatnet *net, const float *mel, int frames, float *beat, float *downbeat);

// The beats and the bars' first beats in seconds. 0, or negative on an error.
int mx_beat_times(const float *beat, const float *downbeat, int frames, double *beats, int max_beats, int *beat_count,
                  double *bars, int max_bars, int *bar_count);

// Times are seconds from the clip's first sample. Bars are 4 beats.
typedef struct {
    double start, period;  // beat i is at start + i * period
    float steady;          // share of the beats found within 35 ms of that line: 1 is a perfectly steady song
    float tight;           // how well the drum hits agree on the line: 1 is all of them, 0 none (or no drums)
    float sure;            // share of the bar starts found that agree on where the bar begins
    double first_bar;      // the first bar line with something to hear after it; without a beat: where that begins
    double loud_bar;       // where a quiet opening ends: from here four bars in a row are near its usual level; -1: no quiet opening
    double early_bar;      // it's near that level from here already, but for a bar's break, so that opening isn't quiet as such; -1: it is, or there's none
    double last_bar;       // the last bar line before the music ends (or up to 0.25 s after)
    double loud_end;       // where the music ends: the last quarter second near its loud level
    int beats;             // found in the clip
} mx_song_beats;

// pcm: n samples at MX_BEAT_RATE. 0 when *out is filled, 1 when there's no beat to find (then only first_bar is),
// negative on an error.
int mx_song_beats_find(const mx_beatnet *net, const float *pcm, int n, mx_song_beats *out);

// The same for a song's start, when it's needed soon: only its first MX_START_SECONDS go
// through the network, which is what takes the time. Its loudness is looked at all over, to find a
// quiet opening. When those seconds don't settle it, or the song's full sound comes in after
// them, all of it is listened to as above. `heard`: how many seconds went through the network.
int mx_song_start_find(const mx_beatnet *net, const float *pcm, int n, double *heard, mx_song_beats *out);

#ifdef __cplusplus
}
#endif
