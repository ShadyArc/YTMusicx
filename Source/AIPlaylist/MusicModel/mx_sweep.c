#include "mx_sweep.h"
#include <math.h>
#include <string.h>

#define FROM_HZ 2000.0
#define FALL_FROM_HZ 20000.0
#define SPAN 0.01            // a sweep ends at this share of where it starts
#define STEPS_PER_SECOND 100.0

void mx_filter_reset(mx_filter *f) { memset(f, 0, sizeof(*f)); }

// How far a sweep is at point t (0 to 1) of it: an S curve, from 1 down to SPAN.
static double swept(double t) {
    if (!(t > 0)) t = 0;
    if (t > 1) t = 1;
    double g = 1 / (1 + exp(-6 * (t - 0.5)));
    return pow(SPAN, g);
}

double mx_rise_cutoff(double t) { return FROM_HZ * swept(t); }
double mx_fall_cutoff(double t) { return FALL_FROM_HZ * swept(t); }

// One Butterworth section's numbers (the usual bilinear high-pass or low-pass).
static void section(double *c, int low, double hz, double rate, double q) {
    double top = rate * 0.45;
    double w = 2 * M_PI * (hz < top ? hz : top) / rate, alpha = sin(w) / (2 * q), cs = cos(w), a0 = 1 + alpha;
    double b = low ? 1 - cs : 1 + cs;
    c[0] = b / 2 / a0;
    c[1] = (low ? b : -b) / a0;
    c[2] = c[0];
    c[3] = -2 * cs / a0;
    c[4] = (1 - alpha) / a0;
}

static void sweep(mx_filter *f, int fall, double at, double length, double rate, float *pcm, int frames, int channels) {
    if (!f || !pcm || frames <= 0 || channels < 1 || channels > 2) return;
    if (!isfinite(at) || !isfinite(length) || !isfinite(rate) || length <= 0 || rate <= 0) return;
    long long first = llround(at * rate);
    double end = length + MX_DRY_SECONDS;
    for (int i = 0; i < frames; i++) {
        double t = (first + i) / rate;
        if (fall && t < 0) continue;
        if (!fall && t >= end) return;
        // Counted from the start of the sweep, so it doesn't matter how the song is cut up.
        long long step = (long long)floor(t * STEPS_PER_SECOND);
        if (!f->ready || step != f->step) {
            double p = step / STEPS_PER_SECOND / length, hz = fall ? mx_fall_cutoff(p) : mx_rise_cutoff(p);
            section(f->c[0], fall, hz, rate, 0.54119610014620);
            section(f->c[1], fall, hz, rate, 1.30656296487638);
            f->step = step;
            f->ready = 1;
        }
        double wet = fall ? (t < MX_WET_SECONDS ? t / MX_WET_SECONDS : 1) : t <= length ? 1 : 1 - (t - length) / MX_DRY_SECONDS;
        for (int ch = 0; ch < channels; ch++) {
            float *s = &pcm[i * channels + ch];
            double x = isfinite(*s) ? *s : 0, y = x;
            for (int k = 0; k < 2; k++) {
                double *c = f->c[k], *z = f->z[k][ch], in = y;
                y = c[0] * in + z[0];
                z[0] = c[1] * in - c[3] * y + z[1];
                z[1] = c[2] * in - c[4] * y;
            }
            *s = (float)(wet * y + (1 - wet) * x);
        }
    }
}

void mx_rise(mx_filter *f, double at, double length, double rate, float *pcm, int frames, int channels) {
    sweep(f, 0, at, length, rate, pcm, frames, channels);
}

void mx_fall(mx_filter *f, double at, double length, double rate, float *pcm, int frames, int channels) {
    sweep(f, 1, at, length, rate, pcm, frames, channels);
}
