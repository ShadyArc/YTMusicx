#include "mx_resample.h"

#include <math.h>
#include <stdlib.h>

#define REACH 32       // how many samples of the slower of the two rates each side
#define SHARPNESS 9.0  // of the Kaiser window: over 90 dB
#define EDGE 0.94      // of the highest frequency that fits: where the filter lets go

static double bessel(double x) { // I0
    double sum = 1, term = 1;
    for (int k = 1; k < 40; k++) {
        term *= x / 2 / k;
        sum += term * term;
    }
    return sum;
}

int mx_resample(const float *in, int n, double rate, float *out, int max) {
    if (!in || !out || n <= 0 || max <= 0 || !(rate >= 8000 && rate <= 192000) || rate != floor(rate)) return 0;
    const int from = (int)rate, to = MX_RESAMPLED_RATE;
    int a = from, b = to;
    while (b) { int r = a % b; a = b; b = r; }
    const int phases = to / a, step = from / a; // out[i] is at in[i * step / phases]
    const double slower = from < to ? 1.0 : (double)to / from; // compared with the rate it comes in at
    const int half = (int)ceil(REACH / slower), width = 2 * half + 1;
    float *table = malloc(sizeof(float) * (size_t)phases * (size_t)width);
    if (!table) return 0;
    for (int p = 0; p < phases; p++) {
        float *w = table + (size_t)p * (size_t)width;
        double sum = 0;
        for (int k = 0; k < width; k++) {
            double x = k - half - (double)p / phases, y = x / (half + 1), z = 3.14159265358979323846 * x * slower * EDGE;
            double v = (fabs(z) < 1e-9 ? 1 : sin(z) / z) * (fabs(y) < 1 ? bessel(SHARPNESS * sqrt(1 - y * y)) : 0);
            w[k] = (float)v;
            sum += v;
        }
        for (int k = 0; k < width; k++) w[k] = (float)(w[k] / sum);
    }
    long long total = ((long long)n * phases + step / 2) / step;
    if (total < 1) total = 1;
    int count = total < max ? (int)total : max;
    for (int i = 0; i < count; i++) {
        long long at = (long long)i * step;
        int middle = (int)(at / phases), first = middle - half, k = first < 0 ? -first : 0;
        int last = n - first < width ? n - first : width;
        const float *w = table + (size_t)(at % phases) * (size_t)width, *x = in + first;
        float lanes[8] = {0}, sum = 0;
        for (; k + 8 <= last; k += 8) for (int l = 0; l < 8; l++) lanes[l] += w[k + l] * x[k + l];
        for (; k < last; k++) sum += w[k] * x[k];
        for (int l = 0; l < 8; l++) sum += lanes[l];
        out[i] = sum;
    }
    free(table);
    return count;
}
