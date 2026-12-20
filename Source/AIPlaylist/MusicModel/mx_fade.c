#include "mx_fade.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MX_LEVEL_FLOOR_DB -120.0f

// Apple's constant-power curves (style 1 in its style file): the outgoing gain
// eases in with power 0.5 and the incoming eases out with power 0.5, so
// out^2 + in^2 = 1 and the loudness doesn't dip halfway.
void mx_fade_gains(double t, double *out, double *in) {
    if (!(t > 0)) t = 0; // also NaN
    if (t > 1) t = 1;
    if (out) *out = sqrt(1.0 - t);
    if (in) *in = sqrt(t);
}

double mx_fade_length(double songSeconds) {
    if (!isfinite(songSeconds) || songSeconds <= 0) return 0;
    double fade = MX_FADE_SECONDS; // also Apple's cap for songs under 60 s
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

double mx_sound_end(const float *db, int count) {
    if (!db || count <= 0) return -1;
    float loud = LoudPart(db, count);
    if (loud < MX_SILENCE_FLOOR_DB) return -1; // nothing but silence
    float quiet = loud - (float)MX_SILENCE_BELOW_LOUD_DB;
    if (quiet < MX_SILENCE_FLOOR_DB) quiet = (float)MX_SILENCE_FLOOR_DB;
    for (int i = count - 1; i >= 0; i--)
        if (db[i] >= quiet) return (i + 1) * MX_LEVEL_WINDOW;
    return -1;
}

double mx_sound_start(const float *db, int count) {
    if (!db) return -1;
    for (int i = 0; i < count; i++)
        if (db[i] >= MX_SILENCE_DB) return i * MX_LEVEL_WINDOW;
    return -1;
}

mx_handover mx_handover_at(double now, double startedAt, double soundEnd, double songEnd, double fade) {
    mx_handover h = { MX_HANDOVER_NONE, 0 };
    if (!isfinite(songEnd) || songEnd <= 0 || !(fade >= MX_FADE_MIN_SECONDS)) return h;
    if (!isfinite(now)) { h.kind = MX_HANDOVER_WAIT; return h; }

    double end = soundEnd > 0 && soundEnd <= songEnd ? soundEnd : songEnd;
    double cut = end - fade;
    // Apple cancels the cross-fade when playback starts within 0.1 s of it, or after it.
    if (isfinite(startedAt) && startedAt >= cut - MX_FADE_COLD_START) return h;
    if (now < cut) { h.kind = MX_HANDOVER_WAIT; return h; }
    if (songEnd - now < MX_FADE_MIN_SECONDS) return h; // about to end anyway

    if (now <= cut + 0.5) { h.kind = MX_HANDOVER_FADE; h.fade = fade; return h; }
    double left = end - now;
    if (left >= MX_FADE_MIN_SECONDS) { h.kind = MX_HANDOVER_FADE; h.fade = left; return h; }
    h.kind = MX_HANDOVER_JUMP; // only the silence at the end is left
    return h;
}
