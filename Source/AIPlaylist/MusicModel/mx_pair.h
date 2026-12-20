// Whether two songs fit next to each other, by Apple Music's own rules (read from its
// AutoMix planner, docs/research/apple-music-song-analysis.md section 3): keys on a Camelot
// wheel, key ignored when either song has little melody, tempos compared as a ratio with
// double and half speed allowed. Plain C, no state.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// Keys: tonic is a pitch class, 0 = C, 1 = C#/Db ... 11 = B.
enum { MX_MAJOR = 0, MX_MINOR = 1, MX_NEUTRAL = 2 };

typedef enum {
    MX_KEYS_IDENTICAL = 0,    // same tonic and mode
    MX_KEYS_RELATIVE = 1,     // one major, one minor, same place on the wheel (C and Am)
    MX_KEYS_NEIGHBOUR = 2,    // same mode, one step round the circle of fifths (C and G)
    MX_KEYS_INCOMPATIBLE = 3, // anything else; a neutral key fits only itself
    MX_KEYS_UNKNOWN = -1,     // a tonic or mode out of range
} mx_key_relation_t;

mx_key_relation_t mx_key_relation(int tonicA, int modeA, int tonicB, int modeB);

// Whether the key matters for this pair: not when either song has little melody (below
// cutoff), or an impossible value (above 1). A negative value means not known and counts as
// melodic, as Apple's planner does. Apple's own cut-off is 0.25 on its melodicness; ours is
// on our own key clarity, so callers pass theirs.
int mx_keys_matter(double melodyA, double melodyB, double cutoff);

// Apple's "compatible" test: keys fit when they're anything but incompatible, or when the key
// doesn't matter (mx_keys_matter), or when a key isn't known.
int mx_keys_fit(int tonicA, int modeA, double melodyA, int tonicB, int modeB, double melodyB, double cutoff);

// Tempos: the smallest |ln(a * r) - ln(b)| for r = 1/2, 1, 2, or -1 when either isn't a
// positive number. *ratio (may be NULL) gets -1 for half speed, 0 for the same, 1 for double.
double mx_tempo_distance(double bpmA, double bpmB, int *ratio);

#define MX_TEMPO_TOLERANCE 0.16 // Apple's, from the planner's constants

// Within the tolerance; an unknown tempo fits (nothing to compare).
int mx_tempos_fit(double bpmA, double bpmB);

#ifdef __cplusplus
}
#endif
