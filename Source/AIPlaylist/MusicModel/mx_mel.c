#include "mx_mel.h"
#include "mx_mel_table.h"

#include <math.h>
#include <stdlib.h>

static const double kPi = 3.14159265358979323846;

int mx_frame_count(int n_samples) {
    return n_samples > 0 ? (n_samples + MX_HOP - 1) / MX_HOP + 1 : 0;
}

int mx_patch_count(int n_frames) {
    return n_frames >= MX_PATCH ? (n_frames - MX_PATCH) / MX_PATCH_HOP + 1 : 0;
}

typedef struct {
    double window[MX_FRAME];
    double cos_t[MX_FRAME / 2], sin_t[MX_FRAME / 2];
    short rev[MX_FRAME];
} Tables;

static void make_tables(Tables *t) {
    // Symmetric Hann, not normalized (Essentia's Windowing as TensorflowInputMusiCNN sets it).
    for (int k = 0; k < MX_FRAME; k++) t->window[k] = 0.5 - 0.5 * cos(2.0 * kPi * k / (MX_FRAME - 1));
    for (int j = 0; j < MX_FRAME / 2; j++) {
        t->cos_t[j] = cos(2.0 * kPi * j / MX_FRAME);
        t->sin_t[j] = -sin(2.0 * kPi * j / MX_FRAME);
    }
    for (int i = 0; i < MX_FRAME; i++) {
        int r = 0;
        for (int b = 0; b < 9; b++) if (i & (1 << b)) r |= 1 << (8 - b); // 512 = 2^9
        t->rev[i] = (short)r;
    }
}

// In-place radix-2 FFT of MX_FRAME points.
static void fft(const Tables *t, double *re, double *im) {
    for (int i = 0; i < MX_FRAME; i++) {
        int j = t->rev[i];
        if (j > i) {
            double a = re[i]; re[i] = re[j]; re[j] = a;
            a = im[i]; im[i] = im[j]; im[j] = a;
        }
    }
    for (int len = 2; len <= MX_FRAME; len <<= 1) {
        int half = len >> 1, step = MX_FRAME / len;
        for (int i = 0; i < MX_FRAME; i += len) {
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

int mx_mel(const float *pcm, int n_samples, float *out, int max_frames) {
    int frames = mx_frame_count(n_samples);
    if (frames > max_frames) frames = max_frames;
    if (frames <= 0 || !pcm || !out) return 0;
    Tables *t = malloc(sizeof *t);
    if (!t) return 0;
    make_tables(t);
    double re[MX_FRAME], im[MX_FRAME], power[MX_FRAME / 2 + 1];
    for (int f = 0; f < frames; f++) {
        long start = (long)f * MX_HOP - MX_FRAME / 2; // the first frame is centered on sample 0
        for (int k = 0; k < MX_FRAME; k++) {
            long s = start + k;
            re[k] = (s >= 0 && s < n_samples ? pcm[s] : 0.0) * t->window[k];
            im[k] = 0;
        }
        fft(t, re, im);
        for (int k = 0; k <= MX_FRAME / 2; k++) power[k] = re[k] * re[k] + im[k] * im[k];
        float *o = out + (size_t)f * MX_BANDS;
        for (int b = 0; b < MX_BANDS; b++) {
            const float *w = mx_mel_weights + mx_mel_offset[b];
            const double *p = power + mx_mel_start[b];
            double sum = 0;
            for (int i = 0; i < mx_mel_len[b]; i++) sum += w[i] * p[i];
            o[b] = (float)log10(1.0 + 10000.0 * sum);
        }
    }
    free(t);
    return frames;
}
