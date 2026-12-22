// How one song hands over to the next, after Apple Music's rules
// (docs/research/apple-music-transitions.md): a constant-power cross-fade, dead
// air at the end of a song cut, 30 s of every song kept free of fades, and no
// fade when playback starts right at the end. Longer and gentler than Apple's
// 2 s on purpose: that one could be felt as a jump. Like Apple's player, the
// outgoing song's fade runs on its own clock and the incoming song is brought in
// ahead of time, so neither waits on the other.
#ifndef MX_FADE_H
#define MX_FADE_H

#define MX_FADE_SECONDS 6.0        // Apple's own is 2 s
#define MX_FADE_SHORT_SECONDS 1.5  // with less time than planned: no shorter than this while there's sound left
#define MX_COLD_FADE_SECONDS 2.0   // started closer to the end than this: left alone (Apple's own fade point)
#define MX_FADE_FREE_SECONDS 30.0  // song time that must stay free of fades (in + out)
#define MX_FADE_MIN_SECONDS 0.5    // shorter than this isn't worth a fade
#define MX_FADE_COLD_START 0.1     // Apple's cold-start margin
#define MX_LEVEL_WINDOW 0.05       // seconds per level reading
#define MX_SILENCE_BELOW_LOUD_DB 45.0 // the end: this far below the song's loud part counts as dead air
#define MX_SILENCE_CEIL_DB -50.0   // ...never louder than this (a soft outro you can hear is kept)
#define MX_SILENCE_FLOOR_DB -62.0  // ...and never quieter than this
#define MX_SILENCE_DB -50.0        // the start: only true silence counts

// Gains at point t (0 to 1) of a cross-fade: slow at both ends, so the new song
// rises out of silence and the old one sinks into it, and out^2 + in^2 = 1.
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
// from mx_fade_length; `lead` is how much earlier than the fade point to hand
// over, so the next song is in by then (mx_handover_lead). Asked later than that
// (YouTube had the ending loaded late, or you moved near the end), the fade is what's
// left after the lead, but at least 1.5 s while there's that much sound. Apple's
// cold-start rule looks at 2 s before the sound's end.
mx_handover mx_handover_at(double now, double startedAt, double soundEnd, double songEnd, double fade, double lead);

// The old song's gain at `now` (its own clock) before the next song is in: full
// until `soundEnd - fade`, then fading out on time, silent from `soundEnd`.
double mx_outgoing_gain(double now, double soundEnd, double fade);

// The cross-fade, planned the moment the next song's sound starts. All times on
// the old song's clock.
typedef struct {
    double outFrom, outLength; // the old song fades out from here, over this long
    double inFrom, inLength;   // the new song fades in from here, over this long
} mx_overlap;

// `arrive`: when the next song's sound started; `soundEnd`: where the old song's
// sound ends; `fade`: the planned length.
// - Early or on time: both fade together from `arrive` until the old song's sound
//   end, so none of it is lost (at most fade + 1.5 s; past that the rest is lost).
// - Late: the old song keeps fading on time; the new one comes in over what's left.
// - Little or nothing left, or no fade length: the new song still takes 1.5 s to rise.
mx_overlap mx_overlap_plan(double arrive, double soundEnd, double fade);

// The gains at `now` (old song's clock): mx_fade_gains, each over its own span, so a
// shared span is constant power.
void mx_overlap_gains(const mx_overlap *plan, double now, double *out, double *in);

// How many seconds before the fade point to hand over, from how long YouTube took
// to bring the next song in lately (handover to its sound starting): the middle
// value plus 0.2 s, between 0.4 and 4 s; 1.5 s when nothing is measured yet.
double mx_handover_lead(const double *recent, int count);

// Whether to have YouTube's player load more than it asks for: it loads only about
// 5 s ahead, too late for a slow fade. 1 in the last 25 s of a song until its ending
// is loaded. All on that player's clock.
#define MX_LOAD_EARLY_SECONDS 25.0
int mx_wants_more(double clock, double loadedEnd, double songEnd);

// Whether to measure a song's sound end again: it had sound right up to `dataEnd`, the
// last of what was loaded then (or none was found: -1), and more has come since.
int mx_measure_again(double soundEnd, double dataEnd, double loadedEnd);

// The handover itself, the way Apple's player hands over between two prepared
// items: our player starts in step with YouTube's, silent, then the sound moves
// across to it before YouTube is told to go on, so the moment can't be heard.
#define MX_SYNC_TOLERANCE 0.010 // the two players count as in step this close (seconds)
#define MX_INTRO_SECONDS 2.5    // how much of the next song is measured for its sound start

// Gains while the sound moves across, at point f (0 to 1): the same sound plays on
// both, so the two add up: youtube = (1 - f) * outgoing, ours = f * outgoing.
// `outgoing` is the old song's own gain at that moment (mx_outgoing_gain).
void mx_swap_gains(double f, double outgoing, double *youtube, double *ours);

// Whether a buffer starting at `start` begins a new timeline on its player, after
// one that ended at `lastEnd` (NAN: none): a jump back of over 0.25 s or ahead of
// over 0.5 s. A new song, or a seek.
int mx_new_timeline(double lastEnd, double start);

// Where on the next song's own clock it counts as in: where its sound starts if
// that's measured; 2.5 s in if the measured part was silent; half a second in until
// it's measured. Never before its first audio (`first`).
double mx_arrival_target(double first, double soundStart, int measured);

// The change's own clock, on the old song's timeline: our player's clock while it
// plays its sound (`reading`, inside `dataEnd`), the time that passed (`host`)
// once that's used up or unread, and still while paused. It never goes back.
typedef struct { double at, host; } mx_clock;
void mx_clock_start(mx_clock *clock, double at, double host);
double mx_clock_step(mx_clock *clock, double reading, double dataEnd, double host, int playing);

#endif
