// Opus packets as a CAF file, a form the phone opens like any other sound file (it doesn't open
// WebM, the form YouTube keeps them in; mx_webm.h).
#ifndef MX_CAF_H
#define MX_CAF_H

#include "mx_webm.h"

#ifdef __cplusplus
extern "C" {
#endif

// `packets` lie in `file`. Writes up to `room` bytes to `out` and returns how many the whole file
// takes (`out` may be NULL to ask); 0 when they can't be written: none, or not all equally long.
size_t mx_caf_opus(const uint8_t *file, const mx_webm_packet *packets, int count, int channels, uint8_t *out, size_t room);

#ifdef __cplusplus
}
#endif
#endif
