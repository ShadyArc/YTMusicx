#include "mx_feel.h"
#include <math.h>
#include <string.h>

#define VALUES 1280
#define HEAD 8
#define ROW (3 + VALUES) // bias, what the moods count for, their typical value, the weights

int mx_feel(const void *file, size_t length, const int8_t *fingerprint, const float moods[2], float feel[2]) {
    int32_t values;
    if (!file || !fingerprint || length != HEAD + 2 * ROW * sizeof(float) || memcmp(file, "MXF1", 4)) return -1;
    memcpy(&values, (const char *)file + 4, 4);
    if (values != VALUES) return -1;
    double size = 0;
    for (int i = 0; i < VALUES; i++) size += fingerprint[i] * fingerprint[i];
    if (size <= 0) return -1;
    size = sqrt(size);
    float out[2];
    for (int k = 0; k < 2; k++) {
        float row[ROW];
        memcpy(row, (const char *)file + HEAD + (size_t)k * sizeof row, sizeof row);
        double sum = 0;
        for (int i = 0; i < VALUES; i++) sum += (double)row[3 + i] * fingerprint[i];
        double v = row[0] + row[1] * (moods && moods[k] >= 0 ? moods[k] : row[2]) + sum / size;
        if (!isfinite(v)) return -1;
        out[k] = (float)(v < 0 ? 0 : v > 1 ? 1 : v);
    }
    memcpy(feel, out, sizeof out);
    return 0;
}
