#include "mx_pair.h"
#include <math.h>

// The circle of fifths as Apple's planner lays it out: the same index is a major key and its
// relative minor (C and Am at 0). Pitch classes, 0 = C.
static const int kMajorWheel[12] = {0, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10, 5};  // C G D A E B F# Db Ab Eb Bb F
static const int kMinorWheel[12] = {9, 4, 11, 6, 1, 8, 3, 10, 5, 0, 7, 2};  // Am Em Bm F#m C#m G#m D#m Bbm Fm Cm Gm Dm

static int WheelPlace(int tonic, int mode) {
    const int *wheel = mode == MX_MAJOR ? kMajorWheel : mode == MX_MINOR ? kMinorWheel : 0;
    if (!wheel) return -1;
    for (int i = 0; i < 12; i++) if (wheel[i] == tonic) return i;
    return -1;
}

mx_key_relation_t mx_key_relation(int tonicA, int modeA, int tonicB, int modeB) {
    if (tonicA < 0 || tonicA > 11 || tonicB < 0 || tonicB > 11) return MX_KEYS_UNKNOWN;
    if (modeA < MX_MAJOR || modeA > MX_NEUTRAL || modeB < MX_MAJOR || modeB > MX_NEUTRAL) return MX_KEYS_UNKNOWN;
    if (tonicA == tonicB && modeA == modeB) return MX_KEYS_IDENTICAL;
    int a = WheelPlace(tonicA, modeA), b = WheelPlace(tonicB, modeB);
    if (a < 0 || b < 0) return MX_KEYS_INCOMPATIBLE; // neutral
    if (modeA != modeB) return a == b ? MX_KEYS_RELATIVE : MX_KEYS_INCOMPATIBLE;
    int lo = a < b ? a : b, hi = a < b ? b : a;
    if ((lo == 0 && hi == 11) || hi == lo + 1) return MX_KEYS_NEIGHBOUR;
    return MX_KEYS_INCOMPATIBLE;
}

int mx_keys_matter(double melodyA, double melodyB, double cutoff) {
    if (melodyA > 1 || melodyB > 1) return 0;
    if (melodyA >= 0 && melodyA < cutoff) return 0;
    if (melodyB >= 0 && melodyB < cutoff) return 0;
    return 1;
}

int mx_keys_fit(int tonicA, int modeA, double melodyA, int tonicB, int modeB, double melodyB, double cutoff) {
    mx_key_relation_t r = mx_key_relation(tonicA, modeA, tonicB, modeB);
    if (r != MX_KEYS_INCOMPATIBLE) return 1; // fits, or a key not known
    return !mx_keys_matter(melodyA, melodyB, cutoff);
}

double mx_tempo_distance(double bpmA, double bpmB, int *ratio) {
    if (!(bpmA > 0) || !(bpmB > 0) || !isfinite(bpmA) || !isfinite(bpmB)) return -1;
    double best = -1; int which = 0;
    for (int r = -1; r <= 1; r++) {
        double d = fabs(log(bpmA * pow(2.0, r)) - log(bpmB));
        if (best < 0 || d < best) { best = d; which = r; }
    }
    if (ratio) *ratio = which;
    return best;
}

int mx_tempos_fit(double bpmA, double bpmB) {
    double d = mx_tempo_distance(bpmA, bpmB, 0);
    return d < 0 || d <= MX_TEMPO_TOLERANCE;
}
