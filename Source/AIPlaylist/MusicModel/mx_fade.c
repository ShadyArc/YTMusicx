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

double mx_sound_start(const float *db, int count) {
    if (!db) return -1;
    for (int i = 0; i < count; i++)
        if (db[i] >= MX_SILENCE_DB) return i * MX_LEVEL_WINDOW;
    return -1;
}

mx_handover mx_handover_at(double now, double startedAt, double soundEnd, double songEnd, double fade, double lead) {
    mx_handover h = { MX_HANDOVER_NONE, 0 };
    if (!isfinite(songEnd) || songEnd <= 0 || !(fade >= MX_FADE_MIN_SECONDS)) return h;
    if (!isfinite(now)) { h.kind = MX_HANDOVER_WAIT; return h; }
    if (!(lead > 0) || !isfinite(lead)) lead = 0;

    double end = soundEnd > 0 && soundEnd <= songEnd ? soundEnd : songEnd;
    double cut = end - fade;
    // Apple cancels the cross-fade when playback starts within 0.1 s of it, or after it.
    if (isfinite(startedAt) && startedAt >= cut - MX_FADE_COLD_START) return h;
    if (now < cut - lead) { h.kind = MX_HANDOVER_WAIT; return h; }
    if (songEnd - now < MX_FADE_MIN_SECONDS) return h; // about to end anyway

    if (now <= cut + 0.5) { h.kind = MX_HANDOVER_FADE; h.fade = fade; return h; }
    double left = end - now;
    if (left >= MX_FADE_MIN_SECONDS) { h.kind = MX_HANDOVER_FADE; h.fade = left; return h; }
    h.kind = MX_HANDOVER_JUMP; // only the silence at the end is left
    return h;
}

static double Clamp01(double x) { return x < 0 ? 0 : x > 1 ? 1 : x; }

double mx_outgoing_gain(double now, double soundEnd, double fade) {
    if (!isfinite(now) || !isfinite(soundEnd) || !(fade > 0)) return 1;
    return sqrt(1.0 - Clamp01((now - (soundEnd - fade)) / fade));
}

#define MX_LONGEST_EXTRA 1.5 // an early cross-fade may run this much longer than planned
#define MX_QUICKEST 0.3      // the shortest way in: no click, no cut

mx_overlap mx_overlap_plan(double arrive, double soundEnd, double fade) {
    mx_overlap p = { arrive, MX_QUICKEST, arrive, MX_QUICKEST };
    if (!isfinite(arrive) || !isfinite(soundEnd) || !(fade > 0)) return p;
    double fadeOut = soundEnd - fade;
    if (arrive <= fadeOut) { // early or on time: together, until the old song's sound ends
        double span = soundEnd - arrive;
        if (span > fade + MX_LONGEST_EXTRA) span = fade + MX_LONGEST_EXTRA;
        p.outFrom = p.inFrom = arrive;
        p.outLength = p.inLength = span;
        return p;
    }
    p.outFrom = fadeOut; // late: the old song has been fading on time
    p.outLength = fade;
    p.inFrom = arrive;
    p.inLength = soundEnd - arrive > MX_QUICKEST ? soundEnd - arrive : MX_QUICKEST;
    return p;
}

void mx_overlap_gains(const mx_overlap *plan, double now, double *out, double *in) {
    double o = 1, i = 0;
    if (plan && isfinite(now)) {
        o = sqrt(1.0 - Clamp01((now - plan->outFrom) / plan->outLength));
        i = sqrt(Clamp01((now - plan->inFrom) / plan->inLength));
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
