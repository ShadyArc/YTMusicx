#include "mx_beats.h"
#include "mx_change.h"
#include "mx_beat_table.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static const double kPi = 3.14159265358979323846;

// ---------------------------------------------------------------------------------------
// The sound picture: magnitudes of a 1024-point FFT every 441 samples (Hann window, the clip
// mirrored at its edges), in 128 mel bands, as log(1 + 1000 x).

#define FFT 1024
#define FFT_BITS 10
#define HOP 441

int mx_beat_frames(int n) { return n > FFT / 2 ? n / HOP + 1 : 0; }

typedef struct {
    double window[FFT], cos_t[FFT / 2], sin_t[FFT / 2], re[FFT], im[FFT];
    short rev[FFT];
} tables;

static void fft(tables *t) {
    double *re = t->re, *im = t->im;
    for (int i = 0; i < FFT; i++) {
        int j = t->rev[i];
        if (j > i) {
            double a = re[i]; re[i] = re[j]; re[j] = a;
            a = im[i]; im[i] = im[j]; im[j] = a;
        }
    }
    for (int len = 2; len <= FFT; len <<= 1) {
        int half = len >> 1, step = FFT / len;
        for (int i = 0; i < FFT; i += len) {
            for (int j = 0; j < half; j++) {
                double wr = t->cos_t[j * step], wi = t->sin_t[j * step];
                int a = i + j, b = a + half;
                double xr = re[b] * wr - im[b] * wi, xi = re[b] * wi + im[b] * wr;
                re[b] = re[a] - xr; im[b] = im[a] - xi;
                re[a] += xr; im[a] += xi;
            }
        }
    }
}

int mx_beat_mel(const float *pcm, int n, float *out, int max_frames) {
    int frames = mx_beat_frames(n);
    if (frames > max_frames) frames = max_frames;
    if (frames <= 0 || !pcm || !out) return 0;
    tables *t = malloc(sizeof *t);
    if (!t) return 0;
    for (int k = 0; k < FFT; k++) t->window[k] = (0.5 - 0.5 * cos(2 * kPi * k / FFT)) / sqrt(FFT);
    for (int j = 0; j < FFT / 2; j++) {
        t->cos_t[j] = cos(2 * kPi * j / FFT);
        t->sin_t[j] = -sin(2 * kPi * j / FFT);
    }
    for (int i = 0; i < FFT; i++) {
        int r = 0;
        for (int b = 0; b < FFT_BITS; b++) if (i & (1 << b)) r |= 1 << (FFT_BITS - 1 - b);
        t->rev[i] = (short)r;
    }
    double power[FFT / 2 + 1];
    for (int f = 0; f < frames; f++) {
        long from = (long)f * HOP - FFT / 2;
        for (int k = 0; k < FFT; k++) {
            long at = from + k;
            if (at < 0) at = -at;
            if (at >= n) at = 2 * ((long)n - 1) - at;
            t->re[k] = pcm[at] * t->window[k];
            t->im[k] = 0;
        }
        fft(t);
        for (int k = 0; k <= FFT / 2; k++) power[k] = sqrt(t->re[k] * t->re[k] + t->im[k] * t->im[k]);
        for (int b = 0; b < MX_BEAT_BANDS; b++) {
            const float *w = mx_beat_mel_weights + mx_beat_mel_offset[b];
            double sum = 0;
            for (int i = 0; i < mx_beat_mel_len[b]; i++) sum += w[i] * power[mx_beat_mel_start[b] + i];
            out[(size_t)f * MX_BEAT_BANDS + (size_t)b] = (float)log1p(1000 * sum);
        }
    }
    free(t);
    return frames;
}

// ---------------------------------------------------------------------------------------
// The network over a whole clip. Its answer for the outer 6 frames of a run is dropped, so
// runs overlap by 12 and the clip's edges are padded with silence.

#define EDGE 6

int mx_beat_logits(const mx_beatnet *net, const float *mel, int frames, float *beat, float *downbeat) {
    if (!net || !mel || !beat || !downbeat || frames < 1) return -1;
    const int step = MX_BEAT_CHUNK - 2 * EDGE;
    float *in = malloc(sizeof(float) * MX_BEAT_CHUNK * (MX_BEAT_BANDS + 2));
    if (!in) return -2;
    float *b = in + (size_t)MX_BEAT_CHUNK * MX_BEAT_BANDS, *d = b + MX_BEAT_CHUNK;
    int done = 0, result = 0; // frames that have their answer: the earlier run's counts
    for (int start = -EDGE; start < frames - EDGE && !result; start += step) {
        int from = start;
        if (frames > step && start + step >= frames - EDGE) from = frames - (MX_BEAT_CHUNK - EDGE); // the last run ends with the clip
        int left = from < 0 ? -from : 0, first = from < 0 ? 0 : from;
        int last = from + MX_BEAT_CHUNK < frames ? from + MX_BEAT_CHUNK : frames;
        int right = from + MX_BEAT_CHUNK - frames;
        right = right < 0 ? 0 : right > EDGE ? EDGE : right;
        int count = left + last - first + right;
        memset(in, 0, sizeof(float) * (size_t)count * MX_BEAT_BANDS);
        memcpy(in + (size_t)left * MX_BEAT_BANDS, mel + (size_t)first * MX_BEAT_BANDS, sizeof(float) * (size_t)(last - first) * MX_BEAT_BANDS);
        result = mx_beatnet_run(net, in, count, b, d);
        for (int i = EDGE; i < count - EDGE && !result; i++) {
            int at = from + i;
            if (at < done || at >= frames) continue;
            beat[at] = b[i];
            downbeat[at] = d[i];
            done = at + 1;
        }
    }
    free(in);
    return result;
}

// Frames that are over 0 and the highest within 3 frames either way, neighbours as one, in seconds.
static int peaks(const float *x, int frames, double *out, int max) {
    int count = 0, joined = 0;
    double at = 0;
    for (int i = 0; i < frames; i++) {
        if (!(x[i] > 0)) continue;
        int top = 1;
        for (int j = i - 3; j <= i + 3 && top; j++) if (j >= 0 && j < frames && x[j] > x[i]) top = 0;
        if (!top) continue;
        if (joined && i - at <= 1) {
            joined++;
            at += (i - at) / joined;
            continue;
        }
        if (joined && count < max) out[count++] = at / MX_BEAT_FPS;
        at = i;
        joined = 1;
    }
    if (joined && count < max) out[count++] = at / MX_BEAT_FPS;
    return count;
}

int mx_beat_times(const float *beat, const float *downbeat, int frames, double *beats, int max_beats, int *beat_count,
                  double *bars, int max_bars, int *bar_count) {
    if (!beat || !downbeat || !beats || !bars || !beat_count || !bar_count || frames < 0) return -1;
    int nb = peaks(beat, frames, beats, max_beats), found = peaks(downbeat, frames, bars, max_bars), kept = 0;
    for (int i = 0, near = 0; i < found && nb; i++) { // every bar starts on a beat
        while (near + 1 < nb && fabs(beats[near + 1] - bars[i]) < fabs(beats[near] - bars[i])) near++;
        if (!kept || beats[near] > bars[kept - 1]) bars[kept++] = beats[near];
    }
    *beat_count = nb;
    *bar_count = nb ? kept : found;
    return 0;
}

// ---------------------------------------------------------------------------------------
// The straight line through the beats

static int ascending(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return x < y ? -1 : x > y;
}

// The value `share` of the way up when they're sorted (they are, afterwards).
static double level_at(double *x, int n, double share) {
    qsort(x, (size_t)n, sizeof *x, ascending);
    double at = share * (n - 1);
    int i = (int)at;
    return i + 1 < n ? x[i] + (at - i) * (x[i + 1] - x[i]) : x[n - 1];
}

// How well beats fit a period (0 to 1), and where in it they fall (seconds).
static double fit_period(const double *b, int n, double period, double *phase) {
    double re = 0, im = 0;
    for (int i = 0; i < n; i++) {
        double a = 2 * kPi * b[i] / period;
        re += cos(a);
        im += sin(a);
    }
    *phase = atan2(im, re) / (2 * kPi) * period;
    return sqrt(re * re + im * im) / n;
}

typedef struct { float *x; int n; double rate; } envelope;

// How loud the drum hits are (1.5 to 9 kHz), every millisecond. Not the kick's low boom,
// which sits up to 80 ms late.
static envelope hits(const float *pcm, int n) {
    enum { STEP = 22 };
    envelope e = {malloc(sizeof(float) * (size_t)(n / STEP + 1)), 0, (double)MX_BEAT_RATE / STEP};
    if (!e.x) return e;
    double c[4][5], z[4][2] = {{0}}; // two second-order steps up from 1.5 kHz, two down from 9 kHz
    for (int s = 0; s < 4; s++) {
        int high = s < 2;
        double w = 2 * kPi * (high ? 1500.0 : 9000.0) / MX_BEAT_RATE, q = s % 2 ? 1.30656296 : 0.54119610;
        double alpha = sin(w) / (2 * q), a0 = 1 + alpha, k = high ? 1 + cos(w) : 1 - cos(w);
        c[s][0] = c[s][2] = k / 2 / a0;
        c[s][1] = (high ? -k : k) / a0;
        c[s][3] = -2 * cos(w) / a0;
        c[s][4] = (1 - alpha) / a0;
    }
    double sum = 0;
    for (int i = 0; i < n; i++) {
        double x = pcm[i];
        for (int s = 0; s < 4; s++) {
            double y = c[s][0] * x + z[s][0];
            z[s][0] = c[s][1] * x - c[s][3] * y + z[s][1];
            z[s][1] = c[s][2] * x - c[s][4] * y;
            x = y;
        }
        sum += x * x;
        if (i % STEP == STEP - 1) {
            e.x[e.n++] = (float)sqrt(sum / STEP);
            sum = 0;
        }
    }
    return e;
}

// How far (seconds, at most 45 ms) from `count` beats starting at `first` the drums really
// hit: where their loudness, averaged over the beats, rises the most. *clear: how steep
// that rise is, compared with the loudness around it.
static double hit_at(const envelope *e, double first, double period, int count, double *clear) {
    enum { SPAN = 90 };
    double s[SPAN] = {0}, best = 0, at = 0, all = 0, length = e->n / e->rate;
    int used = 0;
    *clear = 0;
    for (int i = 0; i < count; i++) {
        double q = first + i * period;
        if (!(q > .055 && q < length - .055)) continue;
        used++;
        for (int k = 0; k < SPAN; k++) {
            double x = (q + (k - SPAN / 2) * .001) * e->rate;
            int j = (int)x;
            s[k] += j + 1 < e->n ? e->x[j] + (x - j) * (e->x[j + 1] - e->x[j]) : e->x[e->n - 1];
        }
    }
    if (!used) return 0;
    for (int k = 0; k < SPAN; k++) all += s[k] / SPAN;
    for (int k = 4; k < SPAN - 5; k++) { // the 4 ms after against the 4 ms before
        double rise = s[k + 2] - s[k - 2];
        if (rise > best) {
            best = rise;
            at = (k - SPAN / 2) * .001;
        }
    }
    if (all > 0) *clear = best / 4 / all;
    return at;
}

#define STRETCHES 16

// Moves the line onto the drum hits. The beats found are only good to a fiftieth of a
// second, and slide where the drums stop (often in a song's last bars), so the line goes by
// the stretches of about 5 s with clear hits, the clearer the more. Returns how well those
// agree in the end, 0 to 1; 0 without drums to go by, and the line is left as it was.
static float follow_hits(const envelope *e, double until, double *start, double *period) {
    double off[STRETCHES], clear[STRETCHES], middle[STRETCHES], weight[STRETCHES], agree = 0, total = 0;
    for (int round_ = 0; round_ < 5; round_++) { // the last one only looks
        double p = *period, first = ceil(-*start / p), most = 0;
        int beats = (int)floor((until - *start) / p - first) + 1, each = (int)round(5 / p), count;
        each = each < 4 ? 4 : each;
        while ((count = beats / each) > STRETCHES) each++;
        if (count < 1) return 0;
        for (int i = 0; i < count; i++) {
            double from = first + i * each;
            off[i] = hit_at(e, *start + from * p, p, each, &clear[i]);
            middle[i] = from + (each - 1) / 2.0;
            most = clear[i] > most ? clear[i] : most;
        }
        if (most < .1) return 0;
        // What most of the clear stretches say; one that disagrees by far isn't on the beat.
        double sorted[STRETCHES], usual;
        int n = 0;
        for (int i = 0; i < count; i++) {
            weight[i] = clear[i] >= most / 2 ? clear[i] * clear[i] : 0;
            if (weight[i] > 0) sorted[n++] = off[i];
        }
        usual = level_at(sorted, n, .5);
        agree = total = 0;
        for (int i = 0; i < count; i++) {
            total += weight[i];
            if (fabs(off[i] - usual) < .005) agree += weight[i];
        }
        if (round_ == 4) return total > 0 && fabs(usual) < .005 ? (float)(agree / total) : 0;
        double limit = round_ ? .012 : .025, w = 0, sx = 0, sy = 0, sxx = 0, sxy = 0, lo = 1e9, hi = -1e9;
        for (int i = 0; i < count; i++) {
            if (!(weight[i] > 0) || fabs(off[i] - usual) > limit) continue;
            w += weight[i];
            sx += weight[i] * middle[i];
            sy += weight[i] * off[i];
            sxx += weight[i] * middle[i] * middle[i];
            sxy += weight[i] * middle[i] * off[i];
            lo = middle[i] < lo ? middle[i] : lo;
            hi = middle[i] > hi ? middle[i] : hi;
        }
        if (!(w > 0)) return 0; // no two agree
        double change = 0; // of the period: only when they're far enough apart to tell
        if ((hi - lo) * p > 9) change = (w * sxy - sx * sy) / (w * sxx - sx * sx);
        *start += (sy - change * sx) / w;
        *period += change;
    }
    return 0;
}

// Fills start, period, steady and tight from the beats up to `until`. 0 when they don't make a line.
static int fit_line(const double *b, int n, const float *pcm, int samples, double until, mx_song_beats *out) {
    double *gaps = malloc(sizeof(double) * (size_t)n);
    if (!gaps) return 0;
    for (int i = 0; i + 1 < n; i++) gaps[i] = b[i + 1] - b[i];
    double usual = level_at(gaps, n - 1, .5), period = usual, phase = 0, best = -1;
    free(gaps);
    if (!(usual > .15 && usual < 3)) return 0;
    for (double p = usual * .96; p < usual * 1.04; p += .00002) {
        double fit = fit_period(b, n, p, &phase);
        if (fit > best) { best = fit; period = p; }
    }
    fit_period(b, n, period, &phase);
    int close = 0, used = 0;
    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (int i = 0; i < n; i++) {
        double k = round((b[i] - phase) / period), off = fabs(b[i] - phase - k * period);
        close += off < .035;
        if (off >= .09) continue;
        used++;
        sx += k; sy += b[i]; sxx += k * k; sxy += k * b[i];
    }
    double spread = used * sxx - sx * sx;
    if (used < 8 || !(spread > 0)) return 0;
    double p = (used * sxy - sx * sy) / spread, start = (sy - p * sx) / used;
    envelope e = hits(pcm, samples);
    if (!e.x) return 0;
    out->tight = e.n > 1 ? follow_hits(&e, until, &start, &p) : 0;
    free(e.x);
    out->start = start;
    out->period = p;
    out->steady = (float)close / (float)n;
    return 1;
}

// ---------------------------------------------------------------------------------------
// Bars, and where the music is loud

static double decibels(const float *pcm, int n, double from, double to) {
    long a = (long)(from * MX_BEAT_RATE), b = (long)(to * MX_BEAT_RATE);
    a = a < 0 ? 0 : a;
    b = b > n ? n : b;
    double sum = 0;
    for (long i = a; i < b; i++) sum += (double)pcm[i] * pcm[i];
    return 10 * log10(sum / (b > a ? b - a : 1) + 1e-9);
}

// The end of the last quarter second within 6 dB of its loud level (louder than 3 in 4).
static double music_end(const float *pcm, int n) {
    int count = (int)((double)n / MX_BEAT_RATE / .25);
    double *level = malloc(sizeof(double) * 2 * (size_t)(count + 1)), *sorted = level + count + 1, end = (double)n / MX_BEAT_RATE;
    if (!level || count < 1) { free(level); return end; }
    for (int i = 0; i < count; i++) sorted[i] = level[i] = decibels(pcm, n, i * .25, (i + 1) * .25);
    // A long quiet end can be most of it: then by the loudest tenth.
    double loud = fmax(level_at(sorted, count, .75), level_at(sorted, count, .9) - 12);
    for (int i = count - 1; i >= 0; i--) if (level[i] > loud - 6) { end = (i + 1) * .25; break; }
    free(level);
    return end;
}

// Before the music there's silence, this far below its loud part, and maybe an opening that's
// next to nothing; more than MX_MOST_SKIPPED of that is a quiet opening, and stays.
#define SILENT_DB 50
#define NOTHING_DB 30

// How many of the first levels (`each` seconds long) come before the music.
static int before_music(const double *level, int count, double each, double loud) {
    int silent = 0, nothing;
    while (silent < count - 1 && level[silent] < loud - SILENT_DB) silent++;
    for (nothing = silent; nothing < count - 1 && level[nothing] < loud - NOTHING_DB;) nothing++;
    return (nothing - silent) * each > MX_MOST_SKIPPED ? silent : nothing;
}

// Where the music starts, for a song without a beat.
static double music_start(const float *pcm, int n) {
    int count = (int)((double)n / MX_BEAT_RATE / .25) - 3;
    double *level = count > 0 ? malloc(2 * sizeof(double) * (size_t)count) : NULL, start = 0;
    if (!level) return 0;
    // Each step with the second after it, so a click in silence isn't the start.
    for (int i = 0; i < count; i++) level[i] = fmin(decibels(pcm, n, i * .25, i * .25 + .25), decibels(pcm, n, i * .25 + .25, i * .25 + 1));
    memcpy(level + count, level, sizeof(double) * (size_t)count);
    start = before_music(level, count, .25, level_at(level + count, count, .9)) * .25;
    free(level);
    return start;
}

// The beats are looked for in the first `heard` samples, the loudness in all n.
static int find(const mx_beatnet *net, const float *pcm, int n, int heard, mx_song_beats *out) {
    if (!net || !pcm || !out || n < 0) return -1;
    memset(out, 0, sizeof *out);
    out->loud_bar = out->early_bar = -1;
    int frames = mx_beat_frames(heard), max = mx_beat_frames(n) / 2 + 2, result = 1, nb = 0, nd = 0;
    if (frames < 4 * MX_BEAT_FPS) return 1; // a few beats at the very least
    float *mel = malloc(sizeof(float) * (size_t)frames * (MX_BEAT_BANDS + 2));
    double *beats = malloc(sizeof(double) * 3 * (size_t)max), *bars = beats + max, *levels = bars + max;
    if (!mel || !beats) { free(mel); free(beats); return -2; }
    float *beat = mel + (size_t)frames * MX_BEAT_BANDS, *down = beat + frames;
    if (mx_beat_mel(pcm, heard, mel, frames) != frames || mx_beat_logits(net, mel, frames, beat, down)) result = -3;
    else mx_beat_times(beat, down, frames, beats, max, &nb, bars, max, &nd);
    free(mel);
    double length = (double)n / MX_BEAT_RATE, end = music_end(pcm, n), until = end + .25 < length ? end + .25 : length;
    // Past the end of the music there are no drums to go by.
    until = fmin(until, (double)heard / MX_BEAT_RATE);
    while (nb && beats[nb - 1] > until) nb--;
    while (nd && bars[nd - 1] > until) nd--;
    if (result == 1 && nb >= 8 && fit_line(beats, nb, pcm, heard, until, out)) {
        double p = out->period, s = out->start;
        int votes[4] = {0}, bar = 0;
        for (int i = 0; i < nd; i++) votes[((int)round((bars[i] - s) / p) % 4 + 4) % 4]++;
        for (int i = 1; i < 4; i++) if (votes[i] > votes[bar]) bar = i;
        out->sure = nd ? (float)votes[bar] / (float)nd : 0;
        out->beats = nb;
        out->loud_end = end;
        int first = (int)ceil(-s / p), count = 0;
        while (((first % 4) + 4) % 4 != bar) first++;
        out->first_bar = s + first * p;
        out->last_bar = out->first_bar;
        for (double q = out->first_bar; q + 4 * p <= length && count < max; q += 4 * p, count++) levels[count] = decibels(pcm, n, q, q + 4 * p);
        for (int i = 0; out->first_bar + i * 4 * p <= (end + .25 < length ? end + .25 : length); i++) out->last_bar = out->first_bar + i * 4 * p;
        if (count > 4) {
            memcpy(bars, levels, sizeof(double) * (size_t)count);
            double usual = level_at(bars, count, .5);
            for (int k = 0, early = -1; k + 4 < count && out->first_bar + k * 4 * p <= 45; k++) {
                int near = 0;
                for (int j = k; j < k + 4; j++) near += levels[j] >= usual - 4;
                if (early < 0 && near == 3 && levels[k] >= usual - 4) early = k;
                if (near < 4) continue;
                if (k) out->loud_bar = out->first_bar + k * 4 * p;
                if (early >= 0) out->early_bar = out->first_bar + early * 4 * p;
                break;
            }
            // Silence before the music isn't part of its opening.
            usual = fmax(usual, level_at(bars, count, .9)); // a long quiet opening can be most of it
            out->first_bar += before_music(levels, count, 4 * p, usual) * 4 * p;
            if (out->loud_bar >= 0 && out->loud_bar < out->first_bar + p) out->loud_bar = -1;
        }
        result = 0;
    }
    if (result == 1) out->first_bar = music_start(pcm, n);
    free(beats);
    return result;
}

int mx_song_beats_find(const mx_beatnet *net, const float *pcm, int n, mx_song_beats *out) { return find(net, pcm, n, n, out); }

int mx_song_start_find(const mx_beatnet *net, const float *pcm, int n, double *heard, mx_song_beats *out) {
    const int soon = MX_START_SECONDS * MX_BEAT_RATE;
    if (n > soon) {
        int result = find(net, pcm, n, soon, out);
        *heard = MX_START_SECONDS;
        // 20 s got the bar wrong in 2 of 38 stretches of songs, never when 9 in 10 of its starts agreed.
        if (result < 0 || (result == 0 && out->steady >= .85 && out->tight >= .7 && out->sure >= .9 && out->loud_bar <= MX_START_SECONDS)) return result;
    }
    *heard = n > 0 ? (double)n / MX_BEAT_RATE : 0;
    return find(net, pcm, n, n, out);
}
