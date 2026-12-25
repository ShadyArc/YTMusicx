#ifndef MX_STYLES_H
#define MX_STYLES_H
#include <stddef.h>
#include <stdint.h>

// Where each of the music model's styles comes for a song, from the fingerprint saved with it:
// 0 is the style it sounds most like. styles.mxs holds the model's own last layer, so songs heard
// before this existed needn't be heard again.
//
// The file: "MXS1", int32 styles, int32 size of a fingerprint, then per style a float scale and a
// float bias, then per style its weights as signed bytes. Little-endian.

// Styles in the file; 0 when it isn't a whole one.
int mx_styles_count(const void *file, size_t length);

// `places` gets one place per style. 0 when it worked, -1 for a broken file or an empty fingerprint.
int mx_styles_places(const void *file, size_t length, const int8_t *fingerprint, uint16_t *places);

#endif
