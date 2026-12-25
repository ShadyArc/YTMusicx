#import "YTMUThemeColor.h"
#include <math.h>

static float Clamp(float x, float lo, float hi) { return x < lo ? lo : (x > hi ? hi : x); }

void YTMUToHSV(YTMURGB c, float *h, float *s, float *v) {
    float mx = fmaxf(c.r, fmaxf(c.g, c.b)), mn = fminf(c.r, fminf(c.g, c.b)), d = mx - mn;
    float hue = 0;
    if (d > 0) {
        if (mx == c.r) hue = fmodf((c.g - c.b) / d, 6);
        else if (mx == c.g) hue = (c.b - c.r) / d + 2;
        else hue = (c.r - c.g) / d + 4;
        hue /= 6;
        if (hue < 0) hue += 1;
    }
    *h = hue; *s = mx > 0 ? d / mx : 0; *v = mx;
}

YTMURGB YTMUFromHSV(float h, float s, float v) {
    h = fmodf(h, 1); if (h < 0) h += 1;
    float x = h * 6, f = x - floorf(x), p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    switch ((int)floorf(x) % 6) {
        case 0: return (YTMURGB){v, t, p};
        case 1: return (YTMURGB){q, v, p};
        case 2: return (YTMURGB){p, v, t};
        case 3: return (YTMURGB){p, q, v};
        case 4: return (YTMURGB){t, p, v};
        default: return (YTMURGB){v, p, q};
    }
}

#define BUCKETS 24 // 15 degrees each

BOOL YTMUDominantColor(const uint8_t *rgba, int pixels, YTMURGB *out) {
    if (!rgba || pixels <= 0) return NO;
    double w[BUCKETS] = {0}, r[BUCKETS] = {0}, g[BUCKETS] = {0}, b[BUCKETS] = {0};
    for (int i = 0; i < pixels; i++) {
        const uint8_t *p = rgba + (size_t)i * 4;
        if (p[3] < 128) continue; // see-through edges of a round picture
        YTMURGB c = {p[0] / 255.f, p[1] / 255.f, p[2] / 255.f};
        float h, s, v;
        YTMUToHSV(c, &h, &s, &v);
        if (s < 0.2f || v < 0.2f) continue; // grey, white, black
        int k = (int)(h * BUCKETS) % BUCKETS;
        double weight = s * v; // vivid pixels count more
        w[k] += weight; r[k] += weight * c.r; g[k] += weight * c.g; b[k] += weight * c.b;
    }
    // The strongest hue, with its two neighbours (a colour can sit on a bucket's edge).
    int best = -1; double bestScore = 0;
    for (int k = 0; k < BUCKETS; k++) {
        double score = w[(k + BUCKETS - 1) % BUCKETS] + w[k] + w[(k + 1) % BUCKETS];
        if (score > bestScore) { bestScore = score; best = k; }
    }
    if (best < 0 || bestScore < 0.05 * pixels) return NO; // hardly any colour
    double sw = 0, sr = 0, sg = 0, sb = 0;
    for (int d = -1; d <= 1; d++) {
        int k = (best + d + BUCKETS) % BUCKETS;
        sw += w[k]; sr += r[k]; sg += g[k]; sb += b[k];
    }
    *out = (YTMURGB){(float)(sr / sw), (float)(sg / sw), (float)(sb / sw)};
    return YES;
}

static double Linear(float c) { return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }

double YTMULuminance(YTMURGB c) {
    return 0.2126 * Linear(c.r) + 0.7152 * Linear(c.g) + 0.0722 * Linear(c.b);
}

// YouTube's red: what switches use without an account colour.
static const YTMURGB kYouTubeRed = {0.94f, 0.03f, 0.17f};

// The hue as colourful and bright as it can be while a white knob still stands out on it
// (3:1) and it still shows on black (3:1).
static YTMURGB ControlColor(float h, float s) {
    for (float sat = Clamp(s, 0.5f, 0.85f); sat >= 0.35f; sat -= 0.05f) {
        for (float v = 1.0f; v >= 0.3f; v -= 0.02f) {
            YTMURGB c = YTMUFromHSV(h, sat, v);
            double l = YTMULuminance(c);
            if (l <= 0.28 && l >= 0.12) return c;
            if (l < 0.12) break; // darker only gets darker
        }
    }
    return kYouTubeRed;
}

YTMUTheme YTMUThemeFrom(YTMURGB color, BOOL colorful) {
    if (!colorful) // YouTube Music's own dark greys
        return (YTMUTheme){{0.16f, 0.16f, 0.16f}, {0.09f, 0.09f, 0.09f}, {0.9f, 0.9f, 0.9f}, kYouTubeRed};
    float h, s, v;
    YTMUToHSV(color, &h, &s, &v);
    // Dark enough under white text whatever the picture, never washed-out grey.
    float washS = Clamp(s, 0.35f, 0.75f);
    return (YTMUTheme){
        YTMUFromHSV(h, washS, 0.42f),
        YTMUFromHSV(h, washS, 0.2f),
        YTMUFromHSV(h, Clamp(s, 0.45f, 0.7f), 0.97f),
        ControlColor(h, s),
    };
}

NSArray<NSDictionary *> *YTMUPickedColours(void) {
    return @[@{@"name": @"Red", @"hex": @0xE53935}, @{@"name": @"Orange", @"hex": @0xF4811F}, @{@"name": @"Yellow", @"hex": @0xE8C21A}, @{@"name": @"Green", @"hex": @0x43A047},
             @{@"name": @"Teal", @"hex": @0x12A594}, @{@"name": @"Blue", @"hex": @0x2F7DE1}, @{@"name": @"Purple", @"hex": @0x8250DF}, @{@"name": @"Pink", @"hex": @0xE0439A}];
}
YTMURGB YTMUColourFromHex(unsigned hex) { return (YTMURGB){(hex >> 16 & 255) / 255.f, (hex >> 8 & 255) / 255.f, (hex & 255) / 255.f}; }
