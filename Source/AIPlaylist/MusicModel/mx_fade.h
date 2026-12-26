// Small pieces of the change from one song to the next: where a song's sound starts and ends
// (after Apple Music's rules, docs/research/apple-music-transitions.md), how early YouTube has
// to be told, and keeping two players in step. The change itself is planned in mx_change.h.
#ifndef MX_FADE_H
#define MX_FADE_H

#define MX_LEVEL_WINDOW 0.05       // seconds per level reading
#define MX_GONE_QUIET_DB 20.0      // a song that fades out by itself has gone quiet this far below its loud part
#define MX_LONGEST_FADED_END 6.0   // ...but at most this much of its end is faded away early
#define MX_FALLING_DB 6.0          // it is fading out if the end's second half is this much quieter than its first
#define MX_ECHO_BELOW_DB 12.0      // an echo: from here on everything is this far below the song's loud part...
#define MX_ECHO_STOP_DB 8.0        // ...which goes on up to there: the 2 s before are at most this far below it...
#define MX_ECHO_RISE_DB 4.0        // ...it never comes up again by more than this...
#define MX_ECHO_FALL_DB 6.0        // ...its last third is this much quieter than its first second...
#define MX_ECHO_EARLY_DB 2.0       // ...by half way it has begun to: quiet music can fade out at last too...
#define MX_ECHO_SHORTEST 4.0       // ...and it lasts this long
#define MX_ECHO_WAVES 4.0          // one that comes up again for a moment: it's an echo when it doesn't over stretches this long...
#define MX_ECHO_WAVES_FALL_DB 15.0 // ...it falls this much in all, and its middle third has gone quiet (MX_GONE_QUIET_DB)
#define MX_SILENCE_BELOW_LOUD_DB 45.0 // the end: this far below the song's loud part counts as dead air
#define MX_SILENCE_CEIL_DB -50.0   // ...never louder than this (a soft outro you can hear is kept)
#define MX_SILENCE_FLOOR_DB -62.0  // ...and never quieter than this
#define MX_SILENCE_DB -50.0        // the start: only true silence counts

// RMS level (dBFS) of each 50 ms of mono audio. Returns how many were written.
int mx_levels(const float *mono, long n, double rate, float *db, int max);

// Seconds into the measured part where the sound ends, or -1 if there's none.
double mx_sound_end(const float *db, int count);

// Seconds into the measured part where the old song's fade should end, or -1 if
// there's no sound. That's where its sound ends, unless it fades out by itself: then
// where it has gone quiet, since fading that again would leave a silence between the
// songs. A soft outro that stays at one level isn't a fade-out and is kept.
double mx_fade_end(const float *db, int count);

// Seconds into the measured part where the music stops and only its echo is left, dying away up
// to the end, or -1 when it doesn't end like that: a quiet ending with music in it stays at one
// level or comes up again, and a song that fades out as a whole doesn't stop first.
double mx_echo_start(const float *db, int count);

// How a song ends, all from the levels of its last minute; seconds into it, -1 where there's none.
#define MX_END_SECONDS 20.0        // its silence and its fade are judged by this much of the end; when there's nothing but silence or hiss, by everything
#define MX_HISS_DB -45.0
#define MX_CLICK_SECONDS 3.0       // no more than this after MX_CLICK_GAP of silence (a click, one last hit) doesn't count
#define MX_CLICK_GAP 8.0
#define MX_HUSHED_DB 26.0          // next to silence: everything from there on is this far below its loud part...
#define MX_HUSHED_FALL_DB 8.0      // ...or has gone quiet (MX_GONE_QUIET_DB) and falls this much more
#define MX_HUSHED_SHORTEST 4.0     // ...for this long at least
typedef struct {
    double sound;                  // dead air from here on
    double fade;                   // mx_fade_end
    double echo;                   // mx_echo_start
    double hushed;                 // next to nothing is left to hear from here on
} mx_song_close;
mx_song_close mx_song_close_find(const float *db, int count);

// Seconds into the measured part where the sound starts, or -1 if there's none.
double mx_sound_start(const float *db, int count);

// How many seconds before the next song is due to hand over, from how long YouTube took
// to bring the next song in lately (handover to its sound starting): the middle
// value plus 0.2 s, between 0.4 and 4 s; 1.5 s when nothing is measured yet.
double mx_handover_lead(const double *recent, int count);

// Whether to have YouTube's player load more than it asks for: it loads only about
// 5 s ahead, too late to hear and mix a song's ending. 1 in the last 75 s of a song
// until its ending is loaded. All on that player's clock.
#define MX_LOAD_EARLY_SECONDS 75.0
int mx_wants_more(double clock, double loadedEnd, double songEnd);

// Whether to measure a song's sound end again: it had sound right up to `dataEnd`, the
// last of what was loaded then (or none was found: -1), and more has come since.
int mx_measure_again(double soundEnd, double dataEnd, double loadedEnd);

// The handover itself, the way Apple's player hands over between two prepared
// items: our player starts in step with YouTube's, silent, then the sound moves
// across to it before YouTube is told to go on, so the moment can't be heard.
#define MX_SYNC_TOLERANCE 0.010 // the two players count as in step this close (seconds)
#define MX_SYNC_TRIES 3         // this often a player is set right
#define MX_SYNC_LAST_CHANCE 0.030 // after every try, this far apart is still good enough
#define MX_INTRO_SECONDS 2.5    // how much of the next song is measured for its sound start

// Gains while the sound moves across, at point f (0 to 1): the same sound plays on
// both, so the two add up: youtube = (1 - f) * outgoing, ours = f * outgoing.
// `outgoing` is the old song's own gain at that moment.
void mx_swap_gains(double f, double outgoing, double *youtube, double *ours);

// Whether a buffer starting at `start` begins a new timeline on its player, after
// one that ended at `lastEnd` (NAN: none): a jump back of over 0.25 s or ahead of
// over 0.5 s. A new song, or a seek.
int mx_new_timeline(double lastEnd, double start);

// Where on the next song's own clock it counts as in: where its sound starts if
// that's measured; 2.5 s in if the measured part was silent; half a second in until
// it's measured. Never before its first audio (`first`).
double mx_arrival_target(double first, double soundStart, int measured);

// Keeps a player of ours where it belongs next to YouTube's: `off` is how far out of place
// it is (seconds; NAN: unknown). Off for 0.1 s: set it right, at most three times; after
// that 30 ms is good enough, and further off for 0.1 s means give up. Start from {0},
// also after a pause.
typedef struct { double since; int tries; } mx_keep; // since: host time it went off; 0: in place
typedef enum { MX_KEEP_FINE, MX_KEEP_ALIGN, MX_KEEP_GIVE_UP } mx_keep_action;
mx_keep_action mx_keep_step(mx_keep *keep, double off, double host);

#endif
