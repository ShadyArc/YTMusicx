#include "mx_caf.h"

#include <string.h>

#define RUN_UP 312 // frames the decoder needs to get going, which aren't heard

typedef struct { uint8_t *out; size_t room, at; } writer;

static void put(writer *w, const void *bytes, size_t size) {
    if (w->out && w->at <= w->room && size <= w->room - w->at) memcpy(w->out + w->at, bytes, size);
    w->at += size;
}

static void number(writer *w, uint64_t value, int bytes) {
    uint8_t b[8];
    for (int i = 0; i < bytes; i++) b[i] = (uint8_t)(value >> (8 * (bytes - 1 - i)));
    put(w, b, (size_t)bytes);
}

// Seven bits at a time, all but the last marked.
static int length_of(size_t value) { int n = 1; while (value >>= 7) n++; return n; }
static void length(writer *w, size_t value) {
    for (int i = length_of(value) - 1; i >= 0; i--) number(w, (value >> (7 * i) & 0x7F) | (i ? 0x80 : 0), 1);
}

size_t mx_caf_opus(const uint8_t *file, const mx_webm_packet *packets, int count, int channels, uint8_t *out, size_t room) {
    if (!file || !packets || count < 1 || channels < 1 || channels > 2 || packets[0].frames <= RUN_UP) return 0;
    size_t sound = 0, table = 24;
    for (int i = 0; i < count; i++) {
        if (packets[i].frames != packets[0].frames) return 0;
        sound += packets[i].size;
        table += (size_t)length_of(packets[i].size);
    }
    writer w = {out, room, 0};
    const double rate = 48000;
    uint64_t bits;
    memcpy(&bits, &rate, sizeof bits);
    put(&w, "caff", 4); number(&w, 1, 2); number(&w, 0, 2);
    put(&w, "desc", 4); number(&w, 32, 8);
    number(&w, bits, 8); put(&w, "opus", 4); number(&w, 0, 4); number(&w, 0, 4);
    number(&w, (uint64_t)packets[0].frames, 4); number(&w, (uint64_t)channels, 4); number(&w, 0, 4);
    put(&w, "pakt", 4); number(&w, table, 8);
    number(&w, (uint64_t)count, 8); number(&w, (uint64_t)count * (uint64_t)packets[0].frames - RUN_UP, 8);
    number(&w, RUN_UP, 4); number(&w, 0, 4);
    for (int i = 0; i < count; i++) length(&w, packets[i].size);
    put(&w, "data", 4); number(&w, sound + 4, 8); number(&w, 0, 4);
    for (int i = 0; i < count; i++) put(&w, file + packets[i].at, packets[i].size);
    return w.at;
}
