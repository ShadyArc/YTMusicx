// The order to play songs in, so that as many changes as possible can be mixes, beat to beat
// (mx_change.h says when they can). Plain C, no state.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// A song's beat where it comes in, or where it goes out.
typedef struct {
    double bpm;   // beats a minute; 0: no steady beat there; negative: not known
    double trust; // 0 to 1: how sure that is
} mx_order_edge;

// How much a song's speed has to change to fit the next one's: 0.05 is 5%. Half and double speed
// count as the same, as in mx_change.c. Negative when either isn't known.
double mx_mix_speed(double from, double to);

// 0 to 1: how likely the change from `out` to `in` can be a mix.
double mx_mix_chance(mx_order_edge out, mx_order_edge in);

// Finds the order of n songs that costs least, or close to it. follow[a * n + b]: the cost of b
// right after a. place[a * n + p]: the cost of a at place p. artist: the same number means the same
// artist (negative: not known, never the same), kept apart: MX_ORDER_NEXT for next to each other,
// MX_ORDER_NEAR with one song between. NULL: not looked at. order gets the songs' numbers; the
// same input always gives the same order. 0, or -1 when out of memory (order is then 0, 1, 2...).
#define MX_ORDER_NEXT 5.0
#define MX_ORDER_NEAR 1.0
int mx_order(int n, const double *follow, const double *place, const int *artist, int *order);

double mx_order_cost(int n, const double *follow, const double *place, const int *artist, const int *order);

#ifdef __cplusplus
}
#endif
