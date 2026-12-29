#include "mx_change.h"

#include <math.h>
#include <string.h>

#define SHORTEST_SONG 31.0      // a song shorter than this is left alone
#define SHORTEST_MIXED 60.0
#define SHORTEST_CUT 0.5        // less dead air than this isn't worth cutting
#define COLD_SECONDS 2.1        // playback started closer to the end than this: left alone (Apple's rule)
#define A_LITTLE_LATE 0.3       // our player can still make it when it starts this much later
#define PLAIN_BEAT 0.5          // for a song with no beat to go by
#define PLAIN_LEFT 1.0          // ...and this much of its sound is left under the next song
#define SAME_SPEED 1e-4
#define NO_FURTHER 400          // steps a change is moved on at once

static double clamp01(double x) { return x > 0 ? (x < 1 ? x : 1) : 0; }

static int has_beat(const mx_song_beats *b) {
    return b && b->beats > 0 && isfinite(b->period) && b->period > 0.2 && b->period < 2.5;
}

static int can_mix(const mx_song_beats *b) { return has_beat(b) && b->steady >= MX_MIX_STEADY && b->tight >= MX_MIX_TIGHT; }

// How fast the old song has to go for its beats to fit the next one's; half and double count as the same.
static double speed_for(const mx_song_beats *old, const mx_song_beats *next) {
    double r = old->period / next->period, best = r;
    for (double k = 0.5; k <= 2; k *= 2) if (fabs(log(r * k)) < fabs(log(best))) best = r * k;
    return fabs(best - 1) < SAME_SPEED ? 1 : best;
}

// Where a short fade comes into the next song, and what's heard before that.
static void short_entry(mx_change *c, const mx_song_beats *next, int may_skip) {
    c->skip = 0;
    c->match = c->rise = 0;
    c->next_beat = has_beat(next) ? next->period : 0;
    c->enter = has_beat(next) ? fmax(0, next->first_bar) : NAN;
    double loud = !may_skip || !has_beat(next) ? NAN : next->early_bar >= 0 ? next->early_bar : next->loud_bar;
    if (loud > c->enter && loud - c->enter <= MX_MOST_SKIPPED) c->enter = loud;
    if (next && !has_beat(next) && next->first_bar > 0) { // no beat, but it's known where there's something to hear
        c->enter = next->first_bar;
        c->from = fmax(0, c->enter - 0.25);
        if (may_skip && c->enter > MX_SKIP_FROM) c->skip = fmax(0, c->from - 0.5);
        return;
    }
    double most = c->echo ? MX_ECHO_PICKUP : MX_PICKUP_SECONDS;
    c->from = c->enter > most ? c->enter - most : c->enter >= 0 ? 0 : NAN;
    if (may_skip && c->enter > MX_SKIP_FROM) c->skip = fmax(0, c->from - 0.5);
}

static double go_for(const mx_change *c, const mx_change_facts *f) {
    double ahead = c->enter - c->skip;
    if (!(ahead > MX_SPARE_SECONDS)) ahead = MX_SPARE_SECONDS; // also when it isn't known
    return c->land - ahead - f->lead - (c->skip > 0 ? f->seek : 0);
}

// Whether there's still time for a change that sounds different from `touched` on.
static int in_time(const mx_change_facts *f, double go, double touched) {
    double latest = f->now - A_LITTLE_LATE;
    if (f->taken) return go >= latest && touched >= f->made;
    return fmin(go, touched) - MX_TAKE_SECONDS >= latest;
}

// How many of the next song's bars a mix takes when there's room for it.
static int bars_for(const mx_change_facts *f) {
    double bar = 4 * f->next->period;
    if (!(f->mix_seconds > 0) || f->mix_seconds == MX_MIX_SECONDS) return MX_MIX_BARS * bar > MX_MIX_LONGEST ? MX_MIX_BARS - 1 : MX_MIX_BARS;
    return (int)fmax(MX_MIX_FEWEST, round(f->mix_seconds / bar - 1e-6));
}

// The mix over `bars` bars of the next song, ending at the old one's own time `last`.
static mx_change mix_for(const mx_change_facts *f, double speed, double last, int bars) {
    const mx_song_beats *old = f->old, *next = f->next;
    mx_change c;
    memset(&c, 0, sizeof c);
    c.kind = MX_CHANGE_MIX;
    c.speed = speed;
    c.next_beat = next->period;
    c.bar = 4 * next->period;
    c.length = bars * c.bar;
    c.beat = old->period / speed;
    c.ease_length = MX_EASE_BEATS * old->period;
    double begins = last - c.length * speed; // the old song's own time
    c.ease = begins - c.ease_length * (1 + speed) / 2;
    c.land = c.ease + c.ease_length;
    if (speed == 1) c.land = begins; // exactly
    c.end = c.land + c.length;
    c.enter = fmax(0, next->first_bar);
    double loud = next->loud_bar - c.length;
    if (next->loud_bar > 0 && loud > c.enter + 0.05 && loud - c.enter <= MX_MOST_SKIPPED) c.enter = loud;
    c.from = c.enter;
    if (c.enter > MX_SKIP_FROM) c.skip = c.enter - 0.5;
    c.go = go_for(&c, f);
    c.take = (speed != 1 && c.ease < c.go ? c.ease : c.go) - MX_TAKE_SECONDS;
    return c;
}

// A short fade at `land`, or as many beats later as it takes to be in time. 0 when it can't be before `until`.
static int short_from(mx_change *c, const mx_change_facts *f, double land, double until) {
    for (c->land = land; c->land <= until; c->land += c->beat) {
        c->go = go_for(c, f);
        if (!in_time(f, c->go, c->land)) continue;
        c->due = c->down = c->land;
        if (!c->echo) {
            c->down = fmax(c->land - MX_DOWN_BEATS * c->beat, f->taken ? f->made : f->now - A_LITTLE_LATE + MX_TAKE_SECONDS);
            if (c->down > c->due - c->beat) {
                if (f->taken) c->due = c->down + c->beat;
                else c->down = c->due - c->beat;
            }
        }
        c->take = fmin(c->down, c->go) - MX_TAKE_SECONDS;
        return 1;
    }
    return 0;
}

mx_change mx_change_plan(const mx_change_facts *f) {
    mx_change c;
    memset(&c, 0, sizeof c);
    c.speed = 1;
    c.early = INFINITY;
    if (!f || !isfinite(f->now) || !(f->song_end >= SHORTEST_SONG) || !isfinite(f->song_end)) return c;
    if (f->alone && !f->taken) return c; // once our player has the old song, a short fade is the least
    double sound = f->sound_end > 0 && f->sound_end < f->song_end ? f->sound_end : f->song_end;

    int silence = f->keep_silence && f->song_end - sound >= SHORTEST_CUT; // ...and it's played

    if (!(f->started >= sound - COLD_SECONDS)) {
        double last = sound, early = INFINITY, stops = NAN; // where only an echo is left, on a bar line
        int cut = 1; // its quiet end is left out
        if (has_beat(f->old)) {
            last = f->old->last_bar;
            double bar = 4 * f->old->period;
            if (last > sound + 0.25) last -= ceil((last - sound - 0.25) / bar) * bar; // heard before the silence was known: a last hit after it
            if (sound - last > MX_MOST_CUT) {
                cut = 0;
                // Just past a bar line it's that bar's first beat that rings out.
                if (f->echo > 0 && f->echo < sound) stops = last + fmax(0, ceil((f->echo - last) / bar - 0.25 - 1e-6)) * bar;
                last += floor((sound - last) / bar + 1e-6) * bar;
                if (isfinite(stops)) last = fmin(last, stops + MX_ECHO_BARS * bar);
                else if (f->hushed > 0) {
                    double line = fmax(f->old->last_bar, last - floor((last - f->hushed) / bar + 0.25) * bar);
                    if (line < last + 1e-6) last = line, cut = 1;
                }
            }
        } else {
            last = sound - PLAIN_LEFT;
            if (f->loud_end > 0 && f->loud_end < last && sound - f->loud_end <= MX_MOST_CUT) last = f->loud_end;
            if (f->echo > 0 && sound - f->echo > MX_MOST_CUT) last = f->echo + MX_ECHO_PLAYED;
            if (f->hushed > 0 && f->hushed < last) last = f->hushed;
        }

        if ((cut || isfinite(stops)) && f->exact && f->song_end >= SHORTEST_MIXED && can_mix(f->old) && !(cut && f->no_mix > 1))
            early = (cut ? last : stops) - MX_TAKE_EARLY - fmax(0, f->mix_seconds - MX_MIX_SECONDS);
        if (cut && isfinite(early) && !f->no_mix && !f->alone && can_mix(f->next)) {
            double speed = speed_for(f->old, f->next);
            for (int bars = bars_for(f); fabs(speed - 1) <= MX_MIX_SPEED && bars >= MX_MIX_FEWEST; bars--) {
                mx_change mix = mix_for(f, speed, last, bars);
                mix.early = early;
                if (in_time(f, mix.go, speed != 1 ? mix.ease : mix.land)) return mix;
            }
        }

        c.kind = MX_CHANGE_SHORT;
        c.early = early;
        c.beat = has_beat(f->old) ? f->old->period : PLAIN_BEAT;
        c.echo = !cut && isfinite(early) && !f->no_echo && can_mix(f->next);
        c.length = MX_ECHO_SECONDS;
        short_entry(&c, f->next, f->exact);
        if (c.echo && short_from(&c, f, stops, sound - PLAIN_LEFT)) return c;
        c.echo = 0;
        c.length = MX_TRAIL_SECONDS;
        short_entry(&c, f->next, f->exact);
        if (!silence && short_from(&c, f, last, sound + 0.5)) return c;
        memset(&c, 0, sizeof c);
        c.speed = 1;
        c.early = INFINITY;
    }
    if (!silence && f->song_end - sound >= SHORTEST_CUT && f->now < f->song_end - SHORTEST_CUT) {
        c.kind = MX_CHANGE_JUMP;
        c.go = c.take = sound;
    }
    return c;
}

double mx_change_song_time(const mx_change *c, double clock) {
    if (c->kind < MX_CHANGE_SHORT || c->speed == 1 || !(c->ease_length > 0) || !(clock > c->ease)) return clock;
    double n = c->ease_length, x = clock - c->ease, more = c->speed - 1, t = x < n ? x : n;
    double own = c->ease + t + more * (t / 2 - n / (2 * M_PI) * sin(M_PI * t / n));
    return x > n ? own + c->speed * (x - n) : own;
}

#pragma mark - When it is not on time

// From now on a short fade that lands at `land`.
static void become_short(mx_change *c, double land, double made) {
    c->kind = MX_CHANGE_SHORT;
    c->echo = 0;
    c->land = c->due = land;
    c->length = MX_TRAIL_SECONDS;
    c->down = fmax(land - MX_DOWN_BEATS * c->beat, isfinite(made) ? made : -INFINITY);
    if (c->down > c->due - c->beat) c->due = c->down + c->beat;
    if (c->from >= c->enter) c->from = fmax(fmax(0, c->skip), c->enter - MX_PICKUP_SECONDS);
}

static void later(mx_change *c, double made) {
    if (c->kind == MX_CHANGE_MIX) {
        if (c->land + 2 * c->bar <= c->end + 1e-6) {
            c->land += c->bar;
            c->length = c->end - c->land;
        } else become_short(c, c->end, made);
    } else c->land += c->beat > 0.05 ? c->beat : PLAIN_BEAT;
}

// The earliest it can land when the old song is made up to `made`: its bass takes half a beat to go.
static double earliest(const mx_change *c, double made) { return made + (c->kind == MX_CHANGE_SHORT && !c->echo ? c->beat / 2 : 0); }

void mx_change_push(mx_change *c, double until) {
    if (!c || c->kind < MX_CHANGE_SHORT || !isfinite(until)) return;
    for (int i = 0; i < NO_FURTHER && c->land < earliest(c, until) - 1e-9; i++) later(c, until);
}

mx_change_start_at mx_change_start(mx_change *c, double now, double made, double at, double loaded) {
    mx_change_start_at s = { 0, at };
    if (!c || c->kind < MX_CHANGE_SHORT || !isfinite(now) || !isfinite(at)) return s;
    if (c->enter < at - 1e-6) { // it starts further in than planned
        double bar = 4 * c->next_beat;
        c->enter = bar > 0 ? c->enter + ceil((at - c->enter) / bar - 1e-6) * bar : at;
        if (c->kind == MX_CHANGE_MIX) c->from = c->enter;
    }
    double enter = isfinite(c->enter) ? c->enter : at, furthest = fmin(enter, loaded - MX_LEAST_LOADED);
    mx_change_push(c, made);
    for (int i = 0; i < NO_FURTHER; i++) {
        double needs = enter - (c->land - now - MX_START_SOON); // from here it's on time when it starts soon
        if (needs <= at + 1e-9) {
            s.wait = c->land - (enter - at) - now;
            break;
        }
        if (needs <= furthest) {
            s.wait = MX_START_SOON;
            s.from = needs;
            break;
        }
        later(c, made);
    }
    if (s.wait > MX_WAIT_MOST) s.wait = MX_WAIT_MOST;
    if (isfinite(c->from) && c->from < s.from) c->from = s.from;
    return s;
}

int mx_change_sound(mx_change *c, double sound) {
    if (!c || c->kind != MX_CHANGE_SHORT || !isfinite(sound)) return 0;
    if (!isfinite(c->enter)) {
        c->enter = c->from = sound;
        return 1;
    }
    if (sound <= c->enter + 0.1) return 0;
    double bar = 4 * c->next_beat;
    c->enter = bar > 0 ? c->enter + ceil((sound - 0.1 - c->enter) / bar) * bar : sound;
    c->from = fmax(c->from, sound);
    return 1;
}

void mx_change_arrived(mx_change *c, double now, double made, double at) {
    if (!c || c->kind < MX_CHANGE_SHORT || !isfinite(now) || !isfinite(at)) return;
    double bar = 4 * c->next_beat;
    if (!isfinite(c->enter)) c->enter = c->from = at;
    if (c->enter < at) c->enter = bar > 0 ? c->enter + ceil((at - c->enter) / bar) * bar : at;
    double heard = now + c->enter - at;
    if (c->kind == MX_CHANGE_MIX) {
        c->from = c->enter;
        if (fabs(heard - c->land) < 0.015 && c->land >= made) return;
        become_short(c, heard, made);
    }
    double wait = earliest(c, made) - heard; // the old song is made past that: a later point lands
    if (wait > 1e-9) {
        if (c->next_beat > 0) wait = ceil(wait / c->next_beat - 1e-6) * c->next_beat;
        c->enter += wait;
        if (c->from < at + wait) c->from = c->next_beat > 0 ? fmin(c->enter, fmax(c->from, at)) : c->enter;
        heard += wait;
    }
    c->land = heard;
}

// What's heard of the next song before it lands, in seconds.
static double pickup(const mx_change *c) { return isfinite(c->enter) && c->from < c->enter ? c->enter - c->from : 0; }

int mx_change_match(mx_change *c, double clock, double old, double next) {
    if (!c || c->kind != MX_CHANGE_SHORT || !isfinite(old) || !isfinite(next)) return 0;
    if (!(clock < c->land - 0.75 * pickup(c))) return 0; // it's being heard already
    double lower = fmin(next - old - MX_MATCH_ABOVE_DB, MX_MATCH_MOST_DB), bar = 4 * c->next_beat;
    c->match = c->rise = 0;
    if (lower < MX_MATCH_LEAST_DB) return 0;
    c->match = -lower;
    c->rise = lower / MX_MATCH_DB_A_SECOND;
    if (bar > 0) c->rise = fmax(1, round(c->rise / bar)) * bar;
    return 1;
}

void mx_change_again(mx_change *c, const mx_change_facts *f) {
    if (!c || !f || c->kind < MX_CHANGE_SHORT) return;
    // What's made may be on its way into the change already.
    int begun = c->kind == MX_CHANGE_SHORT ? c->down < f->made : c->speed != 1 && c->ease < f->made;
    if (!begun) {
        mx_change again = mx_change_plan(f);
        if (again.kind >= MX_CHANGE_SHORT) {
            *c = again;
            return;
        }
    }
    if (c->kind == MX_CHANGE_MIX) become_short(c, c->end, f->made);
    short_entry(c, f->next, f->exact);
    c->go = go_for(c, f);
}

void mx_change_other(mx_change *c, double made, const mx_song_beats *next) {
    if (!c || c->kind < MX_CHANGE_SHORT) return;
    if (c->kind == MX_CHANGE_MIX) become_short(c, c->land, made);
    short_entry(c, next, 0);
}

#pragma mark - Volumes

double mx_change_old_gain(const mx_change *c, double clock) {
    if (c->kind < MX_CHANGE_SHORT || !isfinite(clock)) return 1;
    if (c->kind == MX_CHANGE_MIX) {
        double t = clamp01((clock - c->land) / c->length);
        return t < 1 ? cos(t * M_PI_2) : 0;
    }
    if (c->echo) {
        double t = clamp01((clock - c->land) / c->length);
        return t < 1 ? cos(t * M_PI_2) : 0;
    }
    double until = clock < c->land ? clock : c->land, eased = c->due > c->down ? clamp01((until - c->down) / (c->due - c->down)) : 0;
    double db = -MX_DOWN_DB * eased;
    if (clock > c->land) {
        double t = (clock - c->land) / c->length;
        if (t >= 1) return 0;
        db += (-MX_TRAIL_DB - db) * t;
    }
    return pow(10, db / 20);
}

double mx_change_old_bass(const mx_change *c, double clock) {
    if (c->kind != MX_CHANGE_SHORT || !(c->beat > 0)) return 1;
    if (c->echo) return clamp01(1 - (clock - c->land) / (c->beat / 8)); // it has next to none
    return clamp01((c->land - clock) / (c->beat / 2));
}

double mx_change_next_gain(const mx_change *c, double clock) {
    if (c->kind < MX_CHANGE_SHORT || !isfinite(clock)) return 0;
    if (c->kind == MX_CHANGE_MIX) {
        double t = clamp01((clock - c->land) / c->length);
        return t < 1 ? sin(t * M_PI_2) : 1;
    }
    double heard = pickup(c) + 0.01, up = clamp01((clock - c->land + heard) / heard);
    if (!(c->match < 0)) return up;
    double risen = c->rise > 0 ? clamp01((clock - c->land) / c->rise) : 1;
    return risen < 1 ? up * pow(10, c->match * (1 - risen) / 20) : 1;
}

int mx_change_old_over(const mx_change *c, double clock) { return c->kind >= MX_CHANGE_SHORT && clock >= c->land + c->length; }
