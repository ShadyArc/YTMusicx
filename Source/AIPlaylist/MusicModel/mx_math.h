// Maths for the beat finder's network (mx_beatnet.c): matrix products (Accelerate on Apple
// platforms, any CBLAS with MX_CBLAS, else plain loops) and small functions written so the
// compiler can work on several values at once.
#pragma once

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__APPLE__)
#include <Accelerate/Accelerate.h>
#define MX_HAS_BLAS 1
#elif defined(MX_CBLAS)
#include <cblas.h>
#define MX_HAS_BLAS 1
#endif

// C[m x n] = scale * A[m x k] * B + (add ? C : 0). B is k x n, or n x k when flipped (as
// layers store their weights). lda, ldb, ldc: floats from one row to the next.
static inline void mx_mul(int m, int n, int k, float scale, const float *a, int lda, const float *b, int ldb, int flipped,
                          int add, float *c, int ldc) {
#ifdef MX_HAS_BLAS
    cblas_sgemm(CblasRowMajor, CblasNoTrans, flipped ? CblasTrans : CblasNoTrans, m, n, k, scale, a, lda, b, ldb,
                add ? 1.0f : 0.0f, c, ldc);
#else
    for (int i = 0; i < m; i++) {
        const float *ar = a + (size_t)i * lda;
        float *cr = c + (size_t)i * ldc;
        if (!add) memset(cr, 0, sizeof(float) * (size_t)n);
        if (flipped) {
            for (int j = 0; j < n; j++) {
                const float *br = b + (size_t)j * ldb;
                float lanes[8] = {0}, sum = 0;
                int p = 0;
                for (; p + 8 <= k; p += 8) for (int l = 0; l < 8; l++) lanes[l] += ar[p + l] * br[p + l];
                for (; p < k; p++) sum += ar[p] * br[p];
                for (int l = 0; l < 8; l++) sum += lanes[l];
                cr[j] += scale * sum;
            }
        } else {
            for (int p = 0; p < k; p++) {
                const float v = scale * ar[p], *br = b + (size_t)p * ldb;
                for (int j = 0; j < n; j++) cr[j] += v * br[j];
            }
        }
    }
#endif
}

// 16-bit floats (little-endian) to 32-bit ones.
static inline void mx_halves(const uint8_t *in, float *out, size_t n) {
#ifdef __ARM_FP16_FORMAT_IEEE
    const __fp16 *h = (const __fp16 *)(const void *)in;
    for (size_t i = 0; i < n; i++) out[i] = h[i];
#else
    for (size_t i = 0; i < n; i++) {
        uint32_t h = (uint32_t)in[2 * i] | (uint32_t)in[2 * i + 1] << 8;
        uint32_t bits = (h & 0x7fff) << 13;
        float f, renormal;
        const uint32_t magic = 113u << 23, exponent = bits & (0x7c00u << 13);
        bits += (127u - 15u) << 23;
        if (exponent == 0x7c00u << 13) bits += (128u - 16u) << 23; // infinity, not a number
        else if (!exponent) { // zero and the very small ones
            bits += 1u << 23;
            memcpy(&f, &bits, 4);
            memcpy(&renormal, &magic, 4);
            f -= renormal;
            memcpy(&bits, &f, 4);
        }
        bits |= (h & 0x8000) << 16;
        memcpy(&out[i], &bits, 4);
    }
#endif
}

// e to the x, to within a few parts in ten million. Not a number counts as very small.
static inline float mx_exp(float x) {
    x = x > -87.0f ? x : -87.0f;
    x = x < 88.0f ? x : 88.0f;
    int32_t n = (int32_t)(x * 1.44269504f + (x < 0 ? -0.5f : 0.5f));
    float whole = (float)n, r = x - whole * 0.693359375f + whole * 2.12194440e-4f;
    float p = ((((1.9875691500e-4f * r + 1.3981999507e-3f) * r + 8.3334519073e-3f) * r + 4.1665795894e-2f) * r
               + 1.6666665459e-1f) * r + 5.0000001201e-1f;
    float y = p * r * r + r + 1.0f, power;
    uint32_t bits = (uint32_t)(n + 127) << 23;
    memcpy(&power, &bits, 4);
    return y * power;
}

// GELU: x times the share of a normal distribution below x (Abramowitz and Stegun 7.1.26).
static inline void mx_gelu(float *x, size_t n) {
    for (size_t i = 0; i < n; i++) {
        float v = x[i], z = fabsf(v) * 0.70710678f, t = 1.0f / (1.0f + 0.3275911f * z);
        float tail = ((((1.061405429f * t - 1.453152027f) * t + 1.421413741f) * t - 0.284496736f) * t + 0.254829592f) * t
                     * mx_exp(-z * z);
        x[i] = v > 0 ? v - 0.5f * v * tail : 0.5f * v * tail;
    }
}

// Turns a row into shares that add up to 1, bigger values getting far more.
static inline void mx_softmax(float *x, int n) {
    float top[8], sums[8] = {0}, most = x[0], sum = 0;
    for (int l = 0; l < 8; l++) top[l] = most;
    int i = 0;
    for (; i + 8 <= n; i += 8) for (int l = 0; l < 8; l++) top[l] = x[i + l] > top[l] ? x[i + l] : top[l];
    for (; i < n; i++) most = x[i] > most ? x[i] : most;
    for (int l = 0; l < 8; l++) most = top[l] > most ? top[l] : most;
    for (i = 0; i < n; i++) x[i] = mx_exp(x[i] - most);
    for (i = 0; i + 8 <= n; i += 8) for (int l = 0; l < 8; l++) sums[l] += x[i + l];
    for (; i < n; i++) sum += x[i];
    for (int l = 0; l < 8; l++) sum += sums[l];
    const float k = 1.0f / sum;
    for (i = 0; i < n; i++) x[i] *= k;
}
