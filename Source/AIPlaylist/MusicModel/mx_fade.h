// How one song hands over to the next, by Apple Music's own rules
// (docs/research/apple-music-transitions.md): a 2 s constant-power cross-fade,
// silence at the end of a song cut, 30 s of every song kept free of fades, and
// no fade when playback starts right at the fade point.
#ifndef MX_FADE_H
#define MX_FADE_H

#define MX_FADE_SECONDS 2.0        // Apple's Fallback Cross-Fade
#define MX_FADE_FREE_SECONDS 30.0  // song time that must stay free of fades (in + out)
#define MX_FADE_MIN_SECONDS 0.5    // shorter than this isn't worth a fade
#define MX_FADE_COLD_START 0.1     // Apple's cold-start margin
#define MX_LEVEL_WINDOW 0.05       // seconds per level reading
#define MX_SILENCE_BELOW_LOUD_DB 30.0 // the end: this far below the song's loud part counts as silence
#define MX_SILENCE_FLOOR_DB -60.0  // ...and never above this
#define MX_SILENCE_DB -50.0        // the start: only true silence counts

// Gains at point t (0 to 1) of a cross-fade: out = sqrt(1 - t), in = sqrt(t).
void mx_fade_gains(double t, double *out, double *in);

// How long a song may fade, in seconds (0 = no fade).
double mx_fade_length(double songSeconds);

// RMS level (dBFS) of each 50 ms of mono audio. Returns how many were written.
int mx_levels(const float *mono, long n, double rate, float *db, int max);

// Seconds into the measured part where the sound ends, or -1 if there's none.
double mx_sound_end(const float *db, int count);

// Seconds into the measured part where the sound starts, or -1 if there's none.
double mx_sound_start(const float *db, int count);

typedef enum {
    MX_HANDOVER_WAIT, // not yet
    MX_HANDOVER_FADE, // go on to the next song now, fading over `fade` seconds
    MX_HANDOVER_JUMP, // go on now with no fade: only silence is left
    MX_HANDOVER_NONE  // leave this song to end by itself
} mx_handover_kind;

typedef struct { mx_handover_kind kind; double fade; } mx_handover;

// What to do at `now`, all on the song's own clock in seconds. `startedAt` is
// where playback last started (a seek or the song's start); `soundEnd` is where
// its sound ends (-1 if not known); `songEnd` is where the song ends; `fade` is
// from mx_fade_length.
mx_handover mx_handover_at(double now, double startedAt, double soundEnd, double songEnd, double fade);

#endif
