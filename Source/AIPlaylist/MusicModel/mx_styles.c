#include "mx_styles.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MOST_STYLES 4096
#define MOST_VALUES 8192
#define HEAD 12

static int shape(const void *file, size_t length, int *styles, int *values) {
    int32_t n, d;
    if (!file || length < HEAD || memcmp(file, "MXS1", 4)) return 0;
    memcpy(&n, (const char *)file + 4, 4);
    memcpy(&d, (const char *)file + 8, 4);
    if (n < 1 || n > MOST_STYLES || d < 1 || d > MOST_VALUES) return 0;
    if (length != HEAD + (size_t)n * 8 + (size_t)n * (size_t)d) return 0;
    *styles = n;
    *values = d;
    return 1;
}

int mx_styles_count(const void *file, size_t length) {
    int n, d;
    return shape(file, length, &n, &d) ? n : 0;
}

typedef struct { float score; int style; } entry;

static int higher(const void *a, const void *b) {
    const entry *x = a, *y = b;
    if (x->score != y->score) return x->score > y->score ? -1 : 1;
    return x->style - y->style;
}

int mx_styles_places(const void *file, size_t length, const int8_t *fingerprint,
                     uint16_t *places) {
    int n, d;
    if (!shape(file, length, &n, &d) || !fingerprint || !places) return -1;
    const char *numbers = (const char *)file + HEAD;
    const int8_t *weights = (const int8_t *)numbers + (size_t)n * 8;
    entry *e = malloc((size_t)n * sizeof *e);
    if (!e) return -1;
    int heard = 0, whole = 1;
    for (int s = 0; s < n; s++) {
        const int8_t *w = weights + (size_t)s * (size_t)d;
        float line[2]; // scale, bias
        memcpy(line, numbers + (size_t)s * 8, 8);
        int32_t sum = 0;
        for (int i = 0; i < d; i++) sum += w[i] * fingerprint[i];
        heard |= sum != 0;
        e[s] = (entry){ sum * line[0] + line[1], s };
        whole &= isfinite(e[s].score) != 0;
    }
    if (!heard || !whole) { free(e); return -1; }
    qsort(e, (size_t)n, sizeof *e, higher);
    for (int i = 0; i < n; i++) places[e[i].style] = (uint16_t)i;
    free(e);
    return 0;
}
