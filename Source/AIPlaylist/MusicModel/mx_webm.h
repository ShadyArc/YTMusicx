// Reads the opus packets out of a WebM file, the form YouTube keeps its songs' audio in. Also out
// of just the first part of one, so a song's first minute can be listened to without the rest.
#ifndef MX_WEBM_H
#define MX_WEBM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    size_t at, size; // its bytes in the file
    int frames;      // of sound in it, at 48 kHz
    double start;    // seconds from the first packet's start
} mx_webm_packet;

typedef struct {
    int channels;
    double delay;    // seconds of the decoder's run-up at the beginning
} mx_webm_info;

// The first opus track's packets that are whole within the `length` bytes there are, at most
// `max`, up to the first gap. Returns how many; -1 when it isn't WebM with opus.
int mx_webm_packets(const uint8_t *file, size_t length, mx_webm_packet *out, int max, mx_webm_info *info);

// Where the first whole stretch of sound begins in a part cut out of the middle of a file: put after the
// file's beginning, the packets can be read from there. `length` when there is none.
size_t mx_webm_stretch(const uint8_t *part, size_t length);

#ifdef __cplusplus
}
#endif
#endif
