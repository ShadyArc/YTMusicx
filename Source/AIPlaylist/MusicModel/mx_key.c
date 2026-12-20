#include "mx_key.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define SR 16000
#define N 4096          // 0.256 s, about 3.9 Hz a bin: enough to tell neighbouring notes apart from C3 up
#define HOP 2048
#define BANDS 60       // semitones from C3 to B7
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// Krumhansl and Kessler's key profiles (1982): how well each note of the scale, from the
// tonic up, fits the key.
static const double kMajor[12] = {6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88};
static const double kMinor[12] = {6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17};

// Notes from C3 to just under C8, whole octaves, so every note class gets the same share of
// the spectrum (half a semitone either side of each note's centre).
static const double kLowHz = 127.14;   // C3 less half a semitone
static const double kHighHz = 4066.84; // C8 less half a semitone

static void FFT(double *re, double *im, const double *cs, const double *sn) {
    for (int i = 1, j = 0; i < N; i++) {
        int bit = N >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) { double t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (int len = 2; len <= N; len <<= 1) {
        int step = N / len;
        for (int i = 0; i < N; i += len)
            for (int k = 0; k < len / 2; k++) {
                double wr = cs[k * step], wi = -sn[k * step];
                double xr = re[i + k + len / 2] * wr - im[i + k + len / 2] * wi;
                double xi = re[i + k + len / 2] * wi + im[i + k + len / 2] * wr;
                re[i + k + len / 2] = re[i + k] - xr; im[i + k + len / 2] = im[i + k] - xi;
                re[i + k] += xr; im[i + k] += xi;
            }
    }
}

static double Pearson(const double *x, const double *p, int rotate) {
    double mx = 0, mp = 0;
    for (int i = 0; i < 12; i++) { mx += x[i]; mp += p[i]; }
    mx /= 12; mp /= 12;
    double sxy = 0, sxx = 0, spp = 0;
    for (int c = 0; c < 12; c++) {
        double a = x[c] - mx, b = p[(c - rotate + 12) % 12] - mp;
        sxy += a * b; sxx += a * a; spp += b * b;
    }
    return sxx > 1e-12 && spp > 0 ? sxy / sqrt(sxx * spp) : 0;
}

int mx_key_detect(const float *pcm, int n, mx_key *out) {
    memset(out, 0, sizeof *out);
    out->tonic = -1;
    if (!pcm || n < N) return 1;
    double *buf = malloc(sizeof(double) * (N * 5 + N / 2 + 1));
    if (!buf) return -1;
    double *re = buf, *im = buf + N, *win = buf + 2 * N, *cs = buf + 3 * N, *sn = buf + 4 * N, *mag = buf + 5 * N;
    for (int i = 0; i < N; i++) {
        win[i] = 0.5 - 0.5 * cos(2 * M_PI * i / N);
        cs[i] = cos(2 * M_PI * i / N); sn[i] = sin(2 * M_PI * i / N);
    }
    int kLo = (int)floor(kLowHz * N / SR), kHi = (int)ceil(kHighHz * N / SR);
    double total[12] = {0};
    int heard = 0;
    for (int at = 0; at + N <= n; at += HOP) {
        for (int i = 0; i < N; i++) { re[i] = pcm[at + i] * win[i]; im[i] = 0; }
        FFT(re, im, cs, sn);
        double top = 0;
        for (int k = 0; k <= N / 2; k++) { mag[k] = sqrt(re[k] * re[k] + im[k] * im[k]); if (mag[k] > top) top = mag[k]; }
        if (top < 1e-3) continue; // silence (a full-scale tone is about N/4)
        // Each semitone from C3 up keeps only its strongest peak: higher semitones span more
        // bins, so adding up every peak would tilt noise towards the upper note classes.
        double band[BANDS] = {0}, frame[12] = {0}, fmax = 0;
        for (int k = kLo > 1 ? kLo : 1; k <= kHi && k < N / 2; k++) {
            if (!(mag[k] > mag[k - 1] && mag[k] >= mag[k + 1]) || mag[k] < top * 0.01) continue; // peaks within 40 dB
            // The peak's true frequency and height from a parabola through the log magnitudes.
            double a = log(mag[k - 1] + 1e-12), b = log(mag[k] + 1e-12), c = log(mag[k + 1] + 1e-12);
            double d = a - 2 * b + c, p = d < 0 ? 0.5 * (a - c) / d : 0;
            double hz = (k + p) * SR / N, amp = exp(b - 0.25 * (a - c) * p);
            if (hz < kLowHz || hz >= kHighHz) continue;
            double note = 12 * log2(hz / kLowHz) - 0.5; // semitones above C3
            int nearest = (int)floor(note + 0.5);
            if (nearest < 0 || nearest >= BANDS) continue;
            double w = cos(M_PI * (note - nearest)); // full weight on the note, none half a semitone off
            if (amp * w * w > band[nearest]) band[nearest] = amp * w * w;
        }
        for (int s = 0; s < BANDS; s++) frame[s % 12] += band[s];
        for (int cl = 0; cl < 12; cl++) if (frame[cl] > fmax) fmax = frame[cl];
        if (fmax <= 0) continue;
        for (int cl = 0; cl < 12; cl++) total[cl] += frame[cl] / fmax;
        heard++;
    }
    free(buf);
    if (!heard) return 1;
    double peak = 0, low = 1;
    for (int cl = 0; cl < 12; cl++) if (total[cl] > peak) peak = total[cl];
    for (int cl = 0; cl < 12; cl++) {
        out->chroma[cl] = (float)(total[cl] / peak);
        if (out->chroma[cl] < low) low = out->chroma[cl];
    }
    double best = -2;
    for (int t = 0; t < 12; t++)
        for (int m = 0; m < 2; m++) {
            double r = Pearson(total, m ? kMinor : kMajor, t);
            if (r > best) { best = r; out->tonic = t; out->mode = m; }
        }
    // A correlation ignores how flat the picture is: noise or drums give nearly equal note
    // classes whose small wobbles can still line up with a profile. So the clarity also needs
    // a real gap between the strongest and weakest note class (full marks from a 0.5 gap).
    double shape = (1 - low) / 0.5;
    if (shape > 1) shape = 1;
    out->strength = (float)(best > 0 ? best * shape : 0);
    return 0;
}
