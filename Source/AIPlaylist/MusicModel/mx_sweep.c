#include "mx_sweep.h"
#include <math.h>
#include <string.h>

#define FROM_HZ 2000.0
#define SPAN 0.01            // ends at FROM_HZ * SPAN
#define STEPS_PER_SECOND 100.0

void mx_filter_reset(mx_filter *f) { memset(f, 0, sizeof(*f)); }

double mx_rise_cutoff(double t) {
    if (!(t > 0)) t = 0;
    if (t > 1) t = 1;
    double g = 1 / (1 + exp(-6 * (t - 0.5)));
    return FROM_HZ * pow(SPAN, g);
}

// One Butterworth section's numbers (the usual bilinear high-pass).
static void section(double *c, double hz, double rate, double q) {
    double top = rate * 0.45;
    double w = 2 * M_PI * (hz < top ? hz : top) / rate, alpha = sin(w) / (2 * q), cs = cos(w), a0 = 1 + alpha;
    c[0] = (1 + cs) / 2 / a0;
    c[1] = -(1 + cs) / a0;
    c[2] = c[0];
    c[3] = -2 * cs / a0;
    c[4] = (1 - alpha) / a0;
}

void mx_rise(mx_filter *f, double at, double length, double rate, float *pcm, int frames, int channels) {
    if (!f || !pcm || frames <= 0 || channels < 1 || channels > 2) return;
    if (!isfinite(at) || !isfinite(length) || !isfinite(rate) || length <= 0 || rate <= 0) return;
    long long first = llround(at * rate);
    double end = length + MX_DRY_SECONDS;
    for (int i = 0; i < frames; i++) {
        double t = (first + i) / rate;
        if (t >= end) return;
        // Counted from the start of the rise, so it doesn't matter how the song is cut up.
        long long step = (long long)floor(t * STEPS_PER_SECOND);
        if (!f->ready || step != f->step) {
            double hz = mx_rise_cutoff(step / STEPS_PER_SECOND / length);
            section(f->c[0], hz, rate, 0.54119610014620);
            section(f->c[1], hz, rate, 1.30656296487638);
            f->step = step;
            f->ready = 1;
        }
        double wet = t <= length ? 1 : 1 - (t - length) / MX_DRY_SECONDS;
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
