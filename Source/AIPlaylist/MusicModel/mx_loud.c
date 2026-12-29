#include "mx_loud.h"

#include <math.h>

typedef struct { double b0, b1, b2, a1, a2, x1, x2, y1, y2; } section;

static double through(section *s, double x) {
    double y = s->b0 * x + s->b1 * s->x1 + s->b2 * s->x2 - s->a1 * s->y1 - s->a2 * s->y2;
    s->x2 = s->x1;
    s->x1 = x;
    s->y2 = s->y1;
    s->y1 = y;
    return y;
}

// The standard gives its two filters at 48 kHz; these are the same ones at any rate.
static section head(double rate) { // a head's: 4 dB more above about 1.7 kHz
    double k = tan(M_PI * 1681.974450955533 / rate), q = 0.7071752369554196, high = pow(10, 3.999843853973347 / 20);
    double mid = pow(high, 0.4996667741545416), a0 = 1 + k / q + k * k;
    section s = { (high + mid * k / q + k * k) / a0, 2 * (k * k - high) / a0, (high - mid * k / q + k * k) / a0,
                  2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, 0, 0, 0, 0 };
    return s;
}

static section no_deep_bass(double rate) { // from about 40 Hz down
    double k = tan(M_PI * 38.13547087602444 / rate), q = 0.5003270373238773, a0 = 1 + k / q + k * k;
    section s = { 1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, 0, 0, 0, 0 };
    return s;
}

double mx_loudness(const float *pcm, long frames, int channels, double rate) {
    if (!pcm || channels < 1 || !(rate >= 8000 && rate <= 192000) || frames < rate / 20) return NAN;
    section a = head(rate), b = no_deep_bass(rate);
    double sum = 0;
    for (long i = 0; i < frames; i++) {
        double x = 0;
        for (int c = 0; c < channels; c++) x += pcm[i * channels + c];
        x = through(&b, through(&a, x / channels));
        sum += x * x;
    }
    return -0.691 + 10 * log10(sum / (double)frames + 1e-12);
}
