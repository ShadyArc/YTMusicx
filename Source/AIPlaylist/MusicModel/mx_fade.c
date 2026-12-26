#include "mx_fade.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MX_LEVEL_FLOOR_DB -120.0f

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

// The level of the sound in all of them together.
static double PowerLevel(const float *db, int from, int to) {
    double sum = 0;
    for (int i = from; i < to; i++) sum += pow(10, db[i] / 10.0);
    return to > from ? 10 * log10(sum / (to - from) + 1e-12) : MX_LEVEL_FLOOR_DB;
}

// Whether it only gets quieter from `from` to `to`, looked at in stretches of `each` readings.
static int DiesAway(const float *db, int from, int to, int each) {
    double lowest = INFINITY;
    for (int i = from; i + each <= to; i += each) {
        double level = PowerLevel(db, i, i + each);
        if (level > lowest + MX_ECHO_RISE_DB) return 0;
        if (level < lowest) lowest = level;
    }
    return 1;
}

double mx_echo_start(const float *db, int count) {
    double sound = mx_sound_end(db, count);
    if (sound < 0) return -1;
    const int second = (int)lround(1 / MX_LEVEL_WINDOW);
    int last = (int)lround(sound / MX_LEVEL_WINDOW), stop = last; // each one past its last reading
    double loud = LoudPart(db, count);
    while (stop > 0 && db[stop - 1] < loud - MX_ECHO_BELOW_DB) stop--;
    if (stop < 2 * second || (last - stop) * MX_LEVEL_WINDOW < MX_ECHO_SHORTEST) return -1;
    if (PowerLevel(db, stop - 2 * second, stop) < loud - MX_ECHO_STOP_DB) return -1;
    int third = (last - stop) / 3, waves = (int)lround(MX_ECHO_WAVES / MX_LEVEL_WINDOW);
    double first = PowerLevel(db, stop, stop + second), falls = first - PowerLevel(db, last - third, last);
    if (falls < MX_ECHO_FALL_DB || first - PowerLevel(db, (stop + last) / 2 - second, (stop + last) / 2) < MX_ECHO_EARLY_DB) return -1;
    if (!DiesAway(db, stop, last, second) // its repeats, or a voice in it, can come up again for a moment
        && !(falls >= MX_ECHO_WAVES_FALL_DB && third >= waves && PowerLevel(db, stop + third, last - third) < loud - MX_GONE_QUIET_DB
             && DiesAway(db, stop, last, waves))) return -1;
    return stop * MX_LEVEL_WINDOW;
}

// Where next to nothing is left up to reading `last`.
static double HushedFrom(const float *db, int last) {
    const int second = (int)lround(1 / MX_LEVEL_WINDOW), waves = (int)lround(MX_ECHO_WAVES / MX_LEVEL_WINDOW);
    const int shortest = (int)lround(MX_HUSHED_SHORTEST / MX_LEVEL_WINDOW);
    double loud = LoudPart(db, last);
    int still = last, going = last; // from there on all is that far down; gone quiet
    while (still >= second && PowerLevel(db, still - second, still) < loud - MX_HUSHED_DB) still--;
    while (going >= second && PowerLevel(db, going - second, going) < loud - MX_GONE_QUIET_DB) going--;
    int from = still;
    if (last - going >= shortest && PowerLevel(db, going, going + second) - PowerLevel(db, last - (last - going) / 3, last) >= MX_HUSHED_FALL_DB
        && DiesAway(db, going, last, last - going >= 2 * waves ? waves : second)) from = going;
    return last - from >= shortest && from >= second ? from * MX_LEVEL_WINDOW : -1;
}

mx_song_close mx_song_close_find(const float *db, int count) {
    mx_song_close c = {-1, -1, -1, -1};
    if (!db || count <= 0) return c;
    int window = (int)lround(MX_END_SECONDS / MX_LEVEL_WINDOW), from = count > window ? count - window : 0;
    c.sound = LoudPart(db + from, count - from) < MX_HISS_DB ? -1 : mx_sound_end(db + from, count - from);
    if (c.sound >= 0) c.sound += from * MX_LEVEL_WINDOW;
    else {
        c.sound = mx_sound_end(db, count);
        if (c.sound < 0) return c;
        count = (int)lround(c.sound / MX_LEVEL_WINDOW);
    }
    // A click or one last hit long after the rest.
    float quiet = LoudPart(db, count) - (float)MX_SILENCE_BELOW_LOUD_DB;
    if (quiet > MX_SILENCE_CEIL_DB) quiet = (float)MX_SILENCE_CEIL_DB;
    if (quiet < MX_SILENCE_FLOOR_DB) quiet = (float)MX_SILENCE_FLOOR_DB;
    int last = (int)lround(c.sound / MX_LEVEL_WINDOW), gap = 0, most = (int)lround(MX_CLICK_SECONDS / MX_LEVEL_WINDOW);
    for (int i = last - 1; i >= 0; i--) {
        if (db[i] < quiet) { gap++; continue; }
        if (gap * MX_LEVEL_WINDOW >= MX_CLICK_GAP) {
            count = last = i + 1;
            c.sound = last * MX_LEVEL_WINDOW;
            break;
        }
        if (last - i > most) break;
        gap = 0;
    }
    from = count > window ? count - window : 0;
    c.fade = mx_fade_end(db + from, count - from);
    if (c.fade >= 0) c.fade += from * MX_LEVEL_WINDOW;
    c.echo = mx_echo_start(db, count);
    c.hushed = HushedFrom(db, last);
    return c;
}

double mx_sound_start(const float *db, int count) {
    if (!db) return -1;
    for (int i = 0; i < count; i++)
        if (db[i] >= MX_SILENCE_DB) return i * MX_LEVEL_WINDOW;
    return -1;
}

static double Clamp01(double x) { return x < 0 ? 0 : x > 1 ? 1 : x; }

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
