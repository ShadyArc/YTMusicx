#include "mx_fade.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MX_LEVEL_FLOOR_DB -120.0f

// Apple's curves (sqrt) are steep at the ends: the new song is at -10 dB a tenth of the
// way in, and the old one drops from there to nothing in the last tenth. Here the point
// moves slowly at both ends (smoothstep) along a quarter circle.
void mx_fade_gains(double t, double *out, double *in) {
    if (!(t > 0)) t = 0; // also NaN
    double o = 0, i = 1; // exactly, at the end
    if (t < 1) {
        double angle = t * t * (3.0 - 2.0 * t) * M_PI_2;
        o = cos(angle);
        i = sin(angle);
    }
    if (out) *out = o;
    if (in) *in = i;
}

double mx_fade_length(double songSeconds) {
    if (!isfinite(songSeconds) || songSeconds <= 0) return 0;
    double fade = MX_FADE_SECONDS;
    double room = (songSeconds - MX_FADE_FREE_SECONDS) / 2; // a fade in and a fade out
    if (room < fade) fade = room;
    return fade >= MX_FADE_MIN_SECONDS ? fade : 0;
}

int mx_levels(const float *mono, long n, double rate, float *db, int max) {
    if (!mono || n <= 0 || !(rate > 0) || !db || max <= 0) return 0;
    long window = lround(rate * MX_LEVEL_WINDOW);
    if (window < 1) window = 1;
    int count = 0;
    for (long at = 0; at < n && count < max; at += window) {
        long len = n - at < window ? n - at : window;
        if (len * 2 < window) break; // a scrap at the end
        double sum = 0;
        for (long i = 0; i < len; i++) sum += (double)mono[at + i] * mono[at + i];
        double rms = sqrt(sum / len);
        float level = rms > 0 ? (float)(20.0 * log10(rms)) : MX_LEVEL_FLOOR_DB;
        db[count++] = level < MX_LEVEL_FLOOR_DB ? MX_LEVEL_FLOOR_DB : level;
    }
    return count;
}

static int CompareFloats(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x > y) - (x < y);
}

// The loud part: the level 90 % of readings stay under, so one click doesn't set it.
static float LoudPart(const float *db, int count) {
    float *sorted = malloc(sizeof(float) * (size_t)count);
    if (!sorted) return MX_LEVEL_FLOOR_DB;
    memcpy(sorted, db, sizeof(float) * (size_t)count);
    qsort(sorted, (size_t)count, sizeof(float), CompareFloats);
    float loud = sorted[(int)(0.9 * (count - 1))];
    free(sorted);
    return loud;
}

// Dead air: what Apple's Dead-Air Removal cuts. Only what you can't hear: 45 dB
// below the song's loud part, never louder than -50 dBFS (a soft outro stays) and
// never quieter than -62 dBFS (a quiet song's own floor).
double mx_sound_end(const float *db, int count) {
    if (!db || count <= 0) return -1;
    float loud = LoudPart(db, count);
    if (loud < MX_SILENCE_FLOOR_DB) return -1; // nothing but silence
    float quiet = loud - (float)MX_SILENCE_BELOW_LOUD_DB;
    if (quiet > MX_SILENCE_CEIL_DB) quiet = (float)MX_SILENCE_CEIL_DB;
    if (quiet < MX_SILENCE_FLOOR_DB) quiet = (float)MX_SILENCE_FLOOR_DB;
    for (int i = count - 1; i >= 0; i--)
        if (db[i] >= quiet) return (i + 1) * MX_LEVEL_WINDOW;
    return -1;
}

static double MeanLevel(const float *db, int from, int to) {
    double sum = 0;
    for (int i = from; i < to; i++) sum += db[i] > MX_SILENCE_FLOOR_DB ? db[i] : MX_SILENCE_FLOOR_DB;
    return to > from ? sum / (to - from) : MX_SILENCE_FLOOR_DB;
}

double mx_fade_end(const float *db, int count) {
    double sound = mx_sound_end(db, count);
    if (sound < 0) return -1;
    int last = (int)lround(sound / MX_LEVEL_WINDOW); // one past its last sound
    float loud = LoudPart(db, count);
    int quiet = last; // one past the last moment it was still up
    while (quiet > 0 && db[quiet - 1] < loud - MX_GONE_QUIET_DB) quiet--;
    int middle = (quiet + last) / 2;
    if (!quiet || MeanLevel(db, quiet, middle) - MeanLevel(db, middle, last) < MX_FALLING_DB) return sound;
    double end = quiet * MX_LEVEL_WINDOW;
    return end > sound - MX_LONGEST_FADED_END ? end : sound - MX_LONGEST_FADED_END;
}

double mx_sound_start(const float *db, int count) {
    if (!db) return -1;
    for (int i = 0; i < count; i++)
        if (db[i] >= MX_SILENCE_DB) return i * MX_LEVEL_WINDOW;
    return -1;
}

double mx_next_due(double soundEnd, double fade) { return soundEnd - fade * (1 - MX_FADE_LATER); }

double mx_handover_hold(double now, double soundEnd, double fade, double lead) {
    double hold = mx_next_due(soundEnd, fade) - lead - now;
    return hold > 0 && isfinite(hold) ? hold : 0;
}

mx_handover mx_handover_at(double now, double startedAt, double soundEnd, double songEnd, double fade, double lead) {
    mx_handover h = { MX_HANDOVER_NONE, 0 };
    if (!isfinite(songEnd) || songEnd <= 0 || !(fade >= MX_FADE_MIN_SECONDS)) return h;
    if (!isfinite(now)) { h.kind = MX_HANDOVER_WAIT; return h; }
    if (!(lead > 0) || !isfinite(lead)) lead = 0;

    double end = soundEnd > 0 && soundEnd <= songEnd ? soundEnd : songEnd;
    double due = mx_next_due(end, fade) - lead;
    double start = end - fade < due ? end - fade : due;
    // Apple cancels the cross-fade when playback starts within 0.1 s of it, or after it.
    double cold = end - (fade < MX_COLD_FADE_SECONDS ? fade : MX_COLD_FADE_SECONDS);
    if (isfinite(startedAt) && startedAt >= cold - MX_FADE_COLD_START) return h;
    if (now < start) { h.kind = MX_HANDOVER_WAIT; return h; }
    if (songEnd - now < MX_FADE_MIN_SECONDS) return h; // about to end anyway

    double left = end - now;
    if (left >= MX_FADE_MIN_SECONDS) {
        double least = left < MX_FADE_SHORT_SECONDS ? left : MX_FADE_SHORT_SECONDS;
        // From now at the latest, and short enough for the next song to be in when it's due.
        double room = (left - lead) / (1 - MX_FADE_LATER);
        if (room > left) room = left;
        if (room < least) room = least;
        h.kind = MX_HANDOVER_FADE;
        h.fade = room < fade ? room : fade;
        return h;
    }
    h.kind = MX_HANDOVER_JUMP; // only the silence at the end is left
    return h;
}

static double Clamp01(double x) { return x < 0 ? 0 : x > 1 ? 1 : x; }

double mx_outgoing_gain(double now, double soundEnd, double fade) {
    if (!isfinite(now) || !isfinite(soundEnd) || !(fade > 0)) return 1;
    double out = 1;
    mx_fade_gains((now - (soundEnd - fade)) / fade, &out, NULL);
    return out;
}

#define MX_EARLIEST 0.5 // the new song starts rising at most this long before it's due
#define MX_CATCH_UP 3.0 // late, it rises this much quicker for each second
#define MX_QUICKEST MX_FADE_SHORT_SECONDS // the shortest way in: a rise, never a jump

mx_overlap mx_overlap_plan(double arrive, double soundEnd, double fade) {
    mx_overlap p = { arrive, MX_QUICKEST, arrive, MX_QUICKEST };
    if (!isfinite(arrive) || !isfinite(soundEnd) || !(fade > 0)) return p;
    p.outFrom = soundEnd - fade;
    p.outLength = fade;
    double due = mx_next_due(soundEnd, fade);
    if (arrive < due - MX_EARLIEST) arrive = due - MX_EARLIEST;
    double late = arrive - due;
    double rise = fade - late * (late > 0 ? MX_CATCH_UP : 1);
    p.inFrom = arrive;
    p.inLength = rise > MX_QUICKEST ? rise : MX_QUICKEST;
    return p;
}

void mx_overlap_gains(const mx_overlap *plan, double now, double *out, double *in) {
    double o = 1, i = 0;
    if (plan && isfinite(now)) {
        mx_fade_gains((now - plan->outFrom) / plan->outLength, &o, NULL);
        mx_fade_gains((now - plan->inFrom) / plan->inLength, NULL, &i);
    }
    if (out) *out = o;
    if (in) *in = i;
}

static int CompareDoubles(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

double mx_handover_lead(const double *recent, int count) {
    double kept[32];
    int n = 0;
    for (int i = 0; recent && i < count && n < 32; i++)
        if (isfinite(recent[i]) && recent[i] >= 0) kept[n++] = recent[i];
    if (!n) return 1.5;
    qsort(kept, (size_t)n, sizeof(double), CompareDoubles);
    double middle = n % 2 ? kept[n / 2] : (kept[n / 2 - 1] + kept[n / 2]) / 2;
    double lead = middle + 0.2;
    return lead < 0.4 ? 0.4 : lead > 4.0 ? 4.0 : lead;
}

int mx_wants_more(double clock, double loadedEnd, double songEnd) {
    if (!isfinite(clock) || !isfinite(loadedEnd) || !isfinite(songEnd)) return 0;
    if (clock < songEnd - MX_LOAD_EARLY_SECONDS || clock >= songEnd) return 0;
    return loadedEnd < songEnd - 0.3; // a stream may end a little short of the song's length
}

int mx_measure_again(double soundEnd, double dataEnd, double loadedEnd) {
    return loadedEnd > dataEnd + 0.05 && (soundEnd < 0 || soundEnd >= dataEnd - 0.1);
}

void mx_swap_gains(double f, double outgoing, double *youtube, double *ours) {
    if (!(f > 0)) f = 0; // also NaN
    if (f > 1) f = 1;
    if (!isfinite(outgoing)) outgoing = 1;
    outgoing = Clamp01(outgoing);
    if (youtube) *youtube = (1 - f) * outgoing;
    if (ours) *ours = f * outgoing;
}

int mx_new_timeline(double lastEnd, double start) {
    if (!isfinite(lastEnd) || !isfinite(start)) return 1;
    return start < lastEnd - 0.25 || start > lastEnd + 0.5;
}

double mx_arrival_target(double first, double soundStart, int measured) {
    double at = isfinite(soundStart) ? soundStart : first + (measured ? MX_INTRO_SECONDS : 0.5);
    return at < first ? first : at;
}

double mx_start_wait(double now, double due, double soundIn) {
    if (!isfinite(now) || !isfinite(due)) return 0;
    double wait = due - (isfinite(soundIn) && soundIn > 0 ? soundIn : 0) - now;
    return wait < 0.02 ? 0 : wait > MX_HOLD_MOST ? MX_HOLD_MOST : wait;
}

double mx_arrives_in(double clock, double first, double soundStart, int measured) {
    if (!isfinite(clock) || !isfinite(first)) return NAN;
    double in = mx_arrival_target(first, soundStart, measured) - clock;
    return !measured && !isfinite(soundStart) && in > 0 ? NAN : in;
}

#define MX_KEEP_SETTLE 0.1 // off for this long before anything is done about it

mx_keep_action mx_keep_step(mx_keep *keep, double off, double host) {
    if (!keep) return MX_KEEP_FINE;
    int last = keep->tries >= MX_SYNC_TRIES;
    if (isfinite(off) && fabs(off) <= (last ? MX_SYNC_LAST_CHANCE : MX_SYNC_TOLERANCE)) {
        keep->since = 0;
        return MX_KEEP_FINE;
    }
    if (!(keep->since > 0)) {
        keep->since = host;
        return MX_KEEP_FINE;
    }
    if (host - keep->since < MX_KEEP_SETTLE) return MX_KEEP_FINE;
    if (last) return MX_KEEP_GIVE_UP;
    keep->tries++;
    keep->since = 0;
    return MX_KEEP_ALIGN;
}

void mx_clock_start(mx_clock *clock, double at, double host) {
    if (!clock) return;
    clock->at = at;
    clock->host = host;
}

double mx_clock_step(mx_clock *clock, double reading, double dataEnd, double host, int playing) {
    if (!clock) return NAN;
    double passed = host - clock->host;
    double t = clock->at + (playing && passed > 0 ? passed : 0);
    if (playing && isfinite(reading) && reading < dataEnd - 0.02) t = reading; // what you hear
    if (!(t >= clock->at)) t = clock->at;
    clock->at = t;
    clock->host = host;
    return t;
}
