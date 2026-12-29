// How one song goes over into the next once their beats are known
// (docs/superpowers/plans/musicx-backlog.md, section 12; the owner picked these by ear):
// - The mix: both songs have a steady beat at about the same speed. For about 8 seconds, whole
//   bars, both play with their beats on top of each other. The old song eases to the next one's
//   speed over the 8 beats before. Volumes cross at equal power, and filters keep the two basses
//   apart (mx_sweep.h). It ends on the last bar line before the old song's music ends.
// - The short fade, for everything else: the next song's first bar lands on that bar line. The
//   old one eases down a little before it, loses its bass just before it, and trails off under it.
//   When the old one is much quieter by then, the next song lands about as loud as that and rises
//   to its own volume over a few bars, so it doesn't come in all of a sudden.
// - Beat to beat, when the old song's beat stops and a long echo is all that's left: the next song's
//   first bar lands on the bar line where the beat stops, and the echo fades away under it. When the
//   two can't do that, it's a short fade soon after: the next song never waits until the echo is gone.
// A song that fades out, or whose end is next to silence, has the change done by the time that's so.
// A next song with a long quiet opening starts partway in, so its full sound is there when the old
// one is gone, but never more than 13 s of music is left out. When the next song isn't ready in time the change moves on by a bar or a beat.
// Which song is next can change up to the moment YouTube is told to go on (mx_change_again).
//
// Times are on "the clock" unless said: the old song's own time until it's sped up, and plain
// seconds from there on. Our player for the old song (mx_ending.h) runs on it.
#ifndef MX_CHANGE_H
#define MX_CHANGE_H

#include "mx_beats.h"

#ifdef __cplusplus
extern "C" {
#endif

#define MX_MIX_SECONDS 8.0
#define MX_MIX_BARS 4            // for that; another length gets the whole bars nearest to it...
#define MX_MIX_FEWEST 2          // ...from this many
#define MX_MIX_LONGEST 10.5      // four slow bars last longer than this: three
#define MX_MIX_SPEED 0.06        // the old song's speed is changed by at most this share
#define MX_MIX_STEADY 0.85       // mx_song_beats.steady and .tight from which its beat can be relied on
#define MX_MIX_TIGHT 0.7
#define MX_EASE_BEATS 8          // the old song's speed eases over this many of its beats
#define MX_DOWN_DB 2.0           // short: the old song eases down this much...
#define MX_DOWN_BEATS 4          // ...over this many beats
#define MX_TRAIL_SECONDS 2.5     // short: it trails off under the next song over this long...
#define MX_TRAIL_DB 40.0         // ...to this far down
#define MX_ECHO_SECONDS 8.0      // an echo fades away under the next song over this long
#define MX_ECHO_BARS 2           // two songs that can't go beat to beat: the short fade is this many bars into a long echo...
#define MX_ECHO_PLAYED 4.0       // ...or this long, without a beat; what's left of it after that is next to silence
#define MX_ECHO_PICKUP 0.1       // ...with only this much heard before its first bar: the old song's beat still plays there
#define MX_PICKUP_SECONDS 1.5    // short: this much of the next song before its first bar is heard, rising
#define MX_MATCH_SECONDS 3.0     // short: how loud the two are is judged by this much of the old song before it, and of the next from there
#define MX_MATCH_ABOVE_DB 1.0    // ...the next song lands this much louder than the old one at most...
#define MX_MATCH_LEAST_DB 2.0    // ...unless that takes less than this: then it's left as it is
#define MX_MATCH_MOST_DB 12.0    // ...and never lower than this, so it isn't empty
#define MX_MATCH_DB_A_SECOND 1.5 // ...and gets back up to its own volume about this fast, in whole bars
#define MX_SKIP_FROM 3.0         // a point further into the next song than this is reached by a seek
#define MX_MOST_SKIPPED 13.0     // of music at the next song's start; with more of it before its full sound, it plays from its first bar
#define MX_MOST_CUT 15.0         // of the old song's quiet end; a longer quiet end is played, unless it's an echo
#define MX_TAKE_SECONDS 1.2      // our player needs this long to take the old song over, with tries to spare
#define MX_TAKE_EARLY 20.0       // it does so this long before the old song's last bar line when a mix may come of it
#define MX_SPARE_SECONDS 1.2     // the next song is started at least this long before it lands
#define MX_START_SOON 0.03       // a start is set at least this far ahead
#define MX_LEAST_LOADED 0.3      // of the next song, from where it starts
#define MX_WAIT_MOST 4.0         // a start is held at most this long

typedef enum {
    MX_CHANGE_NONE,  // leave the song to end by itself
    MX_CHANGE_JUMP,  // go on at `go`: only silence is left by then
    MX_CHANGE_SHORT,
    MX_CHANGE_MIX
} mx_change_kind;

// What is known. Song times in seconds; negative or NAN when unknown.
typedef struct {
    double now;                 // the song's own time
    double started;             // where playback last started: a seek, or the song's start
    double song_end;            // the song's length
    double sound_end;           // where dead air begins
    double loud_end;            // where its music ends, by its level only
    double echo;                // where its music stops and only its echo is left, dying away
    double hushed;              // next to nothing is left to hear from here on
    const mx_song_beats *old;   // its last minute; NULL: not heard yet
    const mx_song_beats *next;  // the next song's first minute; NULL: not heard yet, or it isn't known which song it is
    double lead;                // from telling YouTube to go on until the next song starts
    double seek;                // ...and until it starts again after a seek
    int exact;                  // the next song's start can be set to an exact moment
    int taken;                  // our player has the old song already...
    double made;                // ...and its sound is made up to here
    // what was chosen; all 0: as the owner picked by ear
    double mix_seconds;         // about how long a mix is; 0: MX_MIX_SECONDS
    int no_mix;                 // 1: not these two songs, 2: never
    int no_echo;                // these two don't go beat to beat either
    int alone;                  // nothing at all for these two
    int keep_silence;           // silence at the end is played; so a song that has some gets no short fade
} mx_change_facts;

typedef struct {
    mx_change_kind kind;
    double early, take, go;     // our player may take the old song over from `early` on, and has to by `take`; YouTube is told to go on
    // the old song
    double ease, ease_length, speed; // its speed goes from 1 to `speed` from here on, over this long
    double beat;                // its beat's length during the change
    double down, due;           // short: it eases down from `down` to `due`
    int echo;                   // short: only its echo is left when the next song lands
    // the change
    double land;                // `enter` is heard here: the mix begins, or the next song's first bar lands
    double length;              // mix: how long both play; short: how long the old one trails off
    double bar;                 // mix: how much later it can begin instead
    double end;                 // mix: always over here
    // the next song, its own time
    double enter;               // NAN: where its sound starts, not known yet
    double from;                // nothing before this is heard
    double skip;                // it's started here, by a seek; 0: from its start
    double next_beat;           // 0: not known
    double match, rise;         // short: it lands at this many dB (0 or less), and is at its own volume this much later
} mx_change;

// What to do, asked again and again as the song nears its end.
mx_change mx_change_plan(const mx_change_facts *f);

// The old song's own time at `clock`.
double mx_change_song_time(const mx_change *c, double clock);

// The old song's sound is about to be made up to `until`, and the next song still isn't sure to be
// on time: moves the change on until nothing before `until` belongs to it. Always asked before that
// sound is made, so nothing that's made ever has to be different. A mix begins a bar later; with
// under a bar left it becomes a short fade, which moves on by beats.
void mx_change_push(mx_change *c, double until);

// The next song is about to start, at `at` on its own clock, loaded up to `loaded`. Works out when
// it lands (moving the change on if needed) and returns how long to hold its start, and from where
// to start it: further in than `at` when it's late, but never past what will be heard.
typedef struct { double wait, from; } mx_change_start_at;
mx_change_start_at mx_change_start(mx_change *c, double now, double made, double at, double loaded);

// The next song's sound was found to start at `sound` on its clock. For a short fade the point that
// lands must have sound: moves it when it doesn't, or when it wasn't known. 1 when it moved.
int mx_change_sound(mx_change *c, double sound);

// The next song plays already, at `at` on its clock, and its start couldn't be set: the change
// is made to fit it.
void mx_change_arrived(mx_change *c, double now, double made, double at);

// How loud (mx_loud.h) the old song is in the MX_MATCH_SECONDS before the next one lands, without
// what the change does to it, and how loud the next one is from there on. When the next one is clearly
// louder it lands lower and rises. 1 when it does; 0 when it doesn't, or when it's too late at `clock`.
int mx_change_match(mx_change *c, double clock, double old, double next);

// Before YouTube is told to go on: another song is next now, or more is known about it. Plans the
// change again, as far as what's made of the old song allows. `f->taken` is set.
void mx_change_again(mx_change *c, const mx_change_facts *f);

// Another song than expected is next: a short fade into that one. `next` as in the facts.
void mx_change_other(mx_change *c, double made, const mx_song_beats *next);

// Volumes from 0 to 1 at `clock`. The old song's bass goes separately in a short fade.
double mx_change_old_gain(const mx_change *c, double clock);
double mx_change_old_bass(const mx_change *c, double clock);
double mx_change_next_gain(const mx_change *c, double clock);
int mx_change_old_over(const mx_change *c, double clock); // nothing of it is left to hear

#ifdef __cplusplus
}
#endif
#endif
