#ifndef MX_FEEL_H
#define MX_FEEL_H
#include <stddef.h>
#include <stdint.h>

// How a song feels (0 calm to 1 wild, 0 sad to 1 happy), from the fingerprint saved with it, so
// songs heard before this existed needn't be heard again. feelings.mxf was learned from songs
// people rated; tools/musicmodel/train_feelings.py says which and how well it does.
//
// The file: "MXF1", int32 size of a fingerprint, then for energy and for mood a float bias, what
// the model's yes/no moods count for and their typical value, and a float weight per value of the
// fingerprint at length 1. Little-endian.

// `moods` is energy and mood as the yes/no moods have them, -1 for none. 0 when it worked, with
// both in `feel`; -1 for a broken file or an empty fingerprint, leaving `feel` as it was.
int mx_feel(const void *file, size_t length, const int8_t *fingerprint, const float moods[2], float feel[2]);

#endif
