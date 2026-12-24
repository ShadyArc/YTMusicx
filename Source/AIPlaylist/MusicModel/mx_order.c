#include "mx_order.h"
#include "mx_change.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static const double kUnknown = 0.3;  // chance of a mix when a speed isn't known
static const int kLongestMoved = 4;  // songs moved together
static const int kMostKicks = 80, kFewestKicks = 2;

double mx_mix_speed(double from, double to) {
    if (!(from > 0) || !(to > 0) || !isfinite(from) || !isfinite(to)) return -1;
    double r = to / from, best = r;
    for (double k = 0.5; k <= 2; k *= 2) if (fabs(log(r * k)) < fabs(log(best))) best = r * k;
    return fabs(best - 1);
}

static double trusted(mx_order_edge e) { return e.trust > 0 ? (e.trust < 1 ? e.trust : 1) : 0; }

double mx_mix_chance(mx_order_edge out, mx_order_edge in) {
    double a = trusted(out), b = trusted(in);
    // No steady beat on one side: no mix, as far as that is sure.
    if (out.bpm == 0 || in.bpm == 0) return kUnknown * (1 - fmax(out.bpm == 0 ? a : 0, in.bpm == 0 ? b : 0));
    double off = mx_mix_speed(out.bpm, in.bpm);
    if (off < 0) return kUnknown;
    double sure = a * b;
    return off <= MX_MIX_SPEED ? sure + (1 - sure) * kUnknown : (1 - sure) * kUnknown;
}

typedef struct { int n; const double *follow, *place; const int *artist; } costs;

static int same(const costs *c, int a, int b) { return c->artist && c->artist[a] >= 0 && c->artist[a] == c->artist[b]; }

// Of places from `lo` to `hi`, with the two before `lo` and the two after `hi`.
static double part(const costs *c, const int *o, int lo, int hi) {
    double sum = 0;
    for (int p = lo; p <= hi + 2 && p < c->n; p++) {
        if (p <= hi) sum += c->place[o[p] * c->n + p];
        if (p <= hi + 1 && p > 0) {
            sum += c->follow[o[p - 1] * c->n + o[p]];
            if (same(c, o[p - 1], o[p])) sum += MX_ORDER_NEXT;
        }
        if (p > 1 && same(c, o[p - 2], o[p])) sum += MX_ORDER_NEAR;
    }
    return sum;
}

double mx_order_cost(int n, const double *follow, const double *place, const int *artist, const int *order) {
    costs c = {n, follow, place, artist};
    return n > 0 ? part(&c, order, 0, n - 1) : 0;
}

// The `length` songs at `from` go to where they start at `to`, turned round or not.
static void moved(const int *o, int from, int length, int to, int turned, int *out) {
    int songs[8];
    for (int i = 0; i < length; i++) songs[i] = o[from + (turned ? length - 1 - i : i)];
    int lo = from < to ? from : to, hi = (from > to ? from : to) + length - 1;
    memcpy(out + lo, o + lo, (size_t)(hi - lo + 1) * sizeof(int));
    if (to > from) memmove(out + from, o + from + length, (size_t)(to - from) * sizeof(int));
    else memmove(out + to + length, o + to, (size_t)(from - to) * sizeof(int));
    memcpy(out + to, songs, (size_t)length * sizeof(int));
}

// Every small change that helps, until none does: songs moved, two swapped, a stretch turned round.
static void settle(const costs *c, int *o, int *try) {
    int n = c->n;
    memcpy(try, o, (size_t)n * sizeof(int));
    for (int better = 1; better;) {
        better = 0;
        for (int length = 1; length <= kLongestMoved && length < n; length++)
            for (int from = 0; from + length <= n; from++)
                for (int to = 0; to + length <= n; to++)
                    for (int turned = 0; turned < (length > 1 ? 2 : 1); turned++) {
                        if (to == from && !turned) continue;
                        int lo = from < to ? from : to, hi = (from > to ? from : to) + length - 1;
                        double was = part(c, o, lo, hi);
                        moved(o, from, length, to, turned, try);
                        if (part(c, try, lo, hi) < was - 1e-9) {
                            memcpy(o + lo, try + lo, (size_t)(hi - lo + 1) * sizeof(int));
                            better = 1;
                        } else memcpy(try + lo, o + lo, (size_t)(hi - lo + 1) * sizeof(int));
                    }
        for (int a = 0; a < n; a++)
            for (int b = a + 1; b < n; b++)
                for (int turn = 0; turn < 2; turn++) {
                    double was = part(c, o, a, b);
                    if (turn) for (int i = a; i <= b; i++) try[i] = o[a + b - i];
                    else { try[a] = o[b]; try[b] = o[a]; }
                    if (part(c, try, a, b) < was - 1e-9) {
                        memcpy(o + a, try + a, (size_t)(b - a + 1) * sizeof(int));
                        better = 1;
                    } else memcpy(try + a, o + a, (size_t)(b - a + 1) * sizeof(int));
                }
    }
}

// One song after another, the cheapest next.
static void greedy(const costs *c, int first, int *o, char *used) {
    int n = c->n;
    memset(used, 0, (size_t)n);
    o[0] = first;
    used[first] = 1;
    for (int p = 1; p < n; p++) {
        int best = -1;
        double least = INFINITY;
        for (int i = 0; i < n; i++) {
            if (used[i]) continue;
            double cost = c->place[i * n + p] + c->follow[o[p - 1] * n + i];
            if (same(c, o[p - 1], i)) cost += MX_ORDER_NEXT;
            if (p > 1 && same(c, o[p - 2], i)) cost += MX_ORDER_NEAR;
            if (best < 0 || cost < least) { least = cost; best = i; }
        }
        o[p] = best;
        used[best] = 1;
    }
}

int mx_order(int n, const double *follow, const double *place, const int *artist, int *order) {
    for (int i = 0; i < n; i++) order[i] = i;
    if (n < 2) return 0;
    costs c = {n, follow, place, artist};
    size_t size = (size_t)n * sizeof(int);
    int *now = malloc(size), *try = malloc(size), *best = malloc(size);
    char *used = malloc((size_t)n);
    if (!now || !try || !best || !used) { free(now); free(try); free(best); free(used); return -1; }

    // The best of a few starts...
    double least = INFINITY;
    int starts = n < 12 ? n : 12;
    for (int s = 0; s < starts; s++) {
        greedy(&c, s * n / starts, now, used);
        double cost = part(&c, now, 0, n - 1);
        if (cost < least) { least = cost; memcpy(best, now, size); }
    }
    settle(&c, best, try);
    least = part(&c, best, 0, n - 1);
    // ...then shaken a little and settled again, many times: small changes alone can get stuck.
    int kicks = 40000 / (n * n);
    kicks = kicks > kMostKicks ? kMostKicks : kicks < kFewestKicks ? kFewestKicks : kicks;
    unsigned seed = 1;
    for (int k = 0; k < kicks && n > 3; k++) {
        int cut[3];
        for (int i = 0; i < 3; i++) { seed = seed * 1103515245u + 12345u; cut[i] = (int)((seed >> 8) % (unsigned)(n + 1)); }
        for (int i = 0; i < 2; i++) for (int j = 0; j < 2 - i; j++) if (cut[j] > cut[j + 1]) { int t = cut[j]; cut[j] = cut[j + 1]; cut[j + 1] = t; }
        // Two stretches next to each other change places.
        int p = 0;
        for (int i = 0; i < cut[0]; i++) now[p++] = best[i];
        for (int i = cut[1]; i < cut[2]; i++) now[p++] = best[i];
        for (int i = cut[0]; i < cut[1]; i++) now[p++] = best[i];
        for (int i = cut[2]; i < n; i++) now[p++] = best[i];
        settle(&c, now, try);
        double cost = part(&c, now, 0, n - 1);
        if (cost < least - 1e-9) { least = cost; memcpy(best, now, size); }
    }
    memcpy(order, best, size);
    free(now); free(try); free(best); free(used);
    return 0;
}
