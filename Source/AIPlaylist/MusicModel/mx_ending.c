#include "mx_ending.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "mx_loud.h"
#include "mx_sweep.h"

#define REACH 32            // frames read each side of a point between two frames
#define PHASES 512          // points between two frames the reading table has
#define BASS_HZ 180.0
#define BASS_SECONDS 0.012  // each side of the filter that finds the bass: it takes nothing from its timing
#define GAIN_STEP 32        // the volume is worked out every so many frames, straight lines between
#define LARGEST 1.0e8       // frames: far more than any song

struct mx_ending {
    double start, rate;
    int channels;
    float *pcm;
    long long frames, room;
    float *table;           // (PHASES + 1) rows of 2 * REACH
    float *bass;            // the bass filter's half, from the middle outwards
    int bass_reach;
    mx_filter filter;
    float *work;
    int work_room;          // frames
};

mx_ending *mx_ending_new(double start, double rate, int channels) {
    if (!isfinite(start) || !(rate >= 8000 && rate <= 192000) || channels < 1 || channels > 2) return NULL;
    mx_ending *e = calloc(1, sizeof *e);
    if (!e) return NULL;
    e->start = start;
    e->rate = rate;
    e->channels = channels;
    e->bass_reach = (int)lround(BASS_SECONDS * rate);
    e->table = malloc(sizeof(float) * (PHASES + 1) * 2 * REACH);
    e->bass = malloc(sizeof(float) * (size_t)(e->bass_reach + 1));
    if (!e->table || !e->bass) {
        mx_ending_free(e);
        return NULL;
    }
    // Row p reads p / PHASES of a frame past frame REACH - 1: a sinc under a Hann window.
    for (int p = 0; p <= PHASES; p++) {
        double sum = 0, v[2 * REACH];
        for (int k = 0; k < 2 * REACH; k++) {
            double x = k - (REACH - 1) - (double)p / PHASES, z = M_PI * x;
            v[k] = fabs(x) >= REACH ? 0 : (fabs(z) < 1e-9 ? 1 : sin(z) / z) * (0.5 + 0.5 * cos(z / REACH));
            sum += v[k];
        }
        for (int k = 0; k < 2 * REACH; k++) e->table[p * 2 * REACH + k] = (float)(v[k] / sum);
    }
    double sum = 0;
    for (int k = 0; k <= e->bass_reach; k++) {
        double z = 2 * M_PI * BASS_HZ / rate * k, v = (k ? sin(z) / z : 1) * (0.5 + 0.5 * cos(M_PI * k / (e->bass_reach + 1)));
        e->bass[k] = (float)v;
        sum += k ? 2 * v : v;
    }
    for (int k = 0; k <= e->bass_reach; k++) e->bass[k] = (float)(e->bass[k] / sum);
    mx_filter_reset(&e->filter);
    return e;
}

void mx_ending_free(mx_ending *e) {
    if (!e) return;
    free(e->pcm);
    free(e->table);
    free(e->bass);
    free(e->work);
    free(e);
}

int mx_ending_add(mx_ending *e, const float *pcm, int frames) {
    if (!e || !pcm || frames <= 0) return 0;
    if (e->frames + frames > LARGEST) return -1;
    if (e->frames + frames > e->room) {
        long long room = e->room ? e->room * 2 : (long long)(e->rate * 10);
        while (room < e->frames + frames) room *= 2;
        float *more = realloc(e->pcm, sizeof(float) * (size_t)room * (size_t)e->channels);
        if (!more) return -1;
        e->pcm = more;
        e->room = room;
    }
    memcpy(e->pcm + e->frames * e->channels, pcm, sizeof(float) * (size_t)frames * (size_t)e->channels);
    e->frames += frames;
    return 0;
}

double mx_ending_loaded(const mx_ending *e) { return e ? e->start + (double)e->frames / e->rate : NAN; }

double mx_ending_loudness(const mx_ending *e, double from, double to) {
    if (!e || !isfinite(from) || !isfinite(to)) return NAN;
    double first = fmax(0, floor((from - e->start) * e->rate)), last = fmin((double)e->frames, floor((to - e->start) * e->rate));
    return last > first ? mx_loudness(e->pcm + (long long)first * e->channels, (long)(last - first), e->channels, e->rate) : NAN;
}

// The song itself at its eased speed, frames first ... first + n - 1.
static void read_song(const mx_ending *e, const mx_change *c, long long first, float *out, long long n) {
    int ch = e->channels;
    // Frame for frame until the speed changes.
    long long plain = n;
    if (c->kind >= MX_CHANGE_SHORT && c->speed != 1 && c->ease_length > 0) {
        plain = (long long)floor((c->ease - e->start) * e->rate) + 1 - first;
        if (plain < 0) plain = 0;
        if (plain > n) plain = n;
    }
    for (long long i = 0; i < plain;) {
        long long at = first + i, count = plain - i;
        if (at < 0) {
            if (count > -at) count = -at;
        } else if (at < e->frames) {
            if (count > e->frames - at) count = e->frames - at;
            memcpy(out + i * ch, e->pcm + at * ch, sizeof(float) * (size_t)count * (size_t)ch);
            i += count;
            continue;
        }
        memset(out + i * ch, 0, sizeof(float) * (size_t)count * (size_t)ch);
        i += count;
    }
    for (long long i = plain; i < n; i++) {
        double pos = (mx_change_song_time(c, e->start + (double)(first + i) / e->rate) - e->start) * e->rate;
        double whole = floor(pos), part = (pos - whole) * PHASES;
        long long from = (long long)whole - (REACH - 1);
        int row = (int)part;
        float mix = (float)(part - row), sum[2] = {0, 0};
        const float *a = e->table + row * 2 * REACH, *b = a + 2 * REACH;
        if (row >= PHASES) b = a;
        if (from >= 0 && from + 2 * REACH <= e->frames) {
            const float *x = e->pcm + from * ch;
            for (int k = 0; k < 2 * REACH; k++) {
                float w = a[k] + mix * (b[k] - a[k]);
                for (int s = 0; s < ch; s++) sum[s] += w * x[k * ch + s];
            }
        } else {
            for (int k = 0; k < 2 * REACH; k++) {
                if (from + k < 0 || from + k >= e->frames) continue;
                float w = a[k] + mix * (b[k] - a[k]);
                for (int s = 0; s < ch; s++) sum[s] += w * e->pcm[(from + k) * ch + s];
            }
        }
        for (int s = 0; s < ch; s++) out[i * ch + s] = sum[s];
    }
}

// Takes the bass out as far as the change says. `x` has bass_reach frames before and after.
static void take_bass(const mx_ending *e, const mx_change *c, long long first, const float *x, float *out, int frames) {
    int ch = e->channels, reach = e->bass_reach;
    for (int i = 0; i < frames; i++) {
        float away = (float)(1 - mx_change_old_bass(c, e->start + (double)(first + i) / e->rate));
        for (int s = 0; s < ch; s++) {
            const float *mid = x + (size_t)(i + reach) * (size_t)ch + s;
            if (away > 0) {
                float low = e->bass[0] * mid[0];
                if (ch == 2) for (int k = 1; k <= reach; k++) low += e->bass[k] * (mid[-2 * k] + mid[2 * k]);
                else for (int k = 1; k <= reach; k++) low += e->bass[k] * (mid[-k] + mid[k]);
                out[i * ch + s] = mid[0] - away * low;
            } else out[i * ch + s] = mid[0];
        }
    }
}

void mx_ending_make(mx_ending *e, const mx_change *c, long long first, float *out, int frames) {
    if (!e || !c || !out || frames <= 0) return;
    int ch = e->channels;
    double from = e->start + (double)first / e->rate, to = from + frames / e->rate;
    if (mx_change_old_over(c, from)) {
        memset(out, 0, sizeof(float) * (size_t)frames * (size_t)ch);
        return;
    }
    if (c->kind == MX_CHANGE_SHORT && to > c->land - c->beat / 2) {
        int all = frames + 2 * e->bass_reach;
        if (all > e->work_room) {
            float *more = realloc(e->work, sizeof(float) * (size_t)all * (size_t)ch);
            if (more) {
                e->work = more;
                e->work_room = all;
            }
        }
        if (all <= e->work_room) {
            read_song(e, c, first - e->bass_reach, e->work, all);
            take_bass(e, c, first, e->work, out, frames);
        } else read_song(e, c, first, out, frames); // no memory: with its bass
    } else read_song(e, c, first, out, frames);
    if (c->kind == MX_CHANGE_MIX && to > c->land) mx_fall(&e->filter, from - c->land, c->length, e->rate, out, frames, ch);
    if (c->kind < MX_CHANGE_SHORT) return;
    for (int i = 0; i < frames; i += GAIN_STEP) {
        int n = frames - i < GAIN_STEP ? frames - i : GAIN_STEP;
        double at = from + i / e->rate, a = mx_change_old_gain(c, at), b = mx_change_old_gain(c, at + n / e->rate);
        if (a == 1 && b == 1) continue;
        for (int k = 0; k < n; k++) {
            float g = mx_change_old_over(c, at + k / e->rate) ? 0 : (float)(a + (b - a) * k / n);
            for (int s = 0; s < ch; s++) out[(i + k) * ch + s] *= g;
        }
    }
}
