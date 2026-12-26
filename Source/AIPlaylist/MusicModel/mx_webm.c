#include "mx_webm.h"

#include <math.h>
#include <string.h>

// The file is a tree of elements: an id, a length, then its bytes. Those with others inside are
// stepped into, all others stepped over, so lengths that aren't given don't matter.
enum {
    EBML = 0x1A45DFA3, SEGMENT = 0x18538067, INFO = 0x1549A966, SCALE = 0x2AD7B1,
    TRACKS = 0x1654AE6B, TRACK = 0xAE, NUMBER = 0xD7, CODEC = 0x86, DELAY = 0x56AA, AUDIO = 0xE1, CHANNELS = 0x9F,
    CLUSTER = 0x1F43B675, TIME = 0xE7, GROUP = 0xA0, BLOCK = 0xA1, SIMPLE = 0xA3
};

#define GAP 0.005 // seconds; times in the file are whole milliseconds

typedef struct { const uint8_t *file; size_t length, at; } reader;

// A number that says itself how long it is. `whole`: with that mark left in, as ids are written.
// 0 when it isn't all there.
static int number(reader *r, int whole, int longest, uint64_t *out) {
    if (r->at >= r->length || !r->file[r->at]) return 0;
    int size = 1;
    uint8_t first = r->file[r->at];
    while (!(first & (0x80 >> (size - 1)))) size++;
    if (size > longest || r->length - r->at < (size_t)size) return 0;
    uint64_t value = whole ? first : first & (0xFF >> size);
    for (int i = 1; i < size; i++) value = value << 8 | r->file[r->at + (size_t)i];
    r->at += (size_t)size;
    *out = value;
    return 1;
}

static uint64_t plain(const uint8_t *bytes, size_t size) {
    uint64_t value = 0;
    for (size_t i = 0; i < size && i < 8; i++) value = value << 8 | bytes[i];
    return value;
}

// How much sound an opus packet holds, by its first bytes (RFC 6716, section 3.1).
static int frames_in(const uint8_t *packet, size_t size) {
    int kind = packet[0] >> 3, step = kind & 3, each, count = packet[0] & 3;
    if (kind >= 16) each = 120 << step;
    else if (kind >= 12) each = kind & 1 ? 960 : 480;
    else each = step == 3 ? 2880 : 480 << step;
    if (count == 3) count = size > 1 ? packet[1] & 0x3F : 0;
    else count = count ? 2 : 1;
    return each * count;
}

int mx_webm_packets(const uint8_t *file, size_t length, mx_webm_packet *out, int max, mx_webm_info *info) {
    reader r = {file, length, 0};
    uint64_t id, size, scale = 1000000, track = 0, ours = 0, cluster = 0;
    int count = 0, frames = 0;
    double first = 0;
    if (!file || !out || !info || !number(&r, 1, 4, &id) || id != EBML) return -1;
    memset(info, 0, sizeof *info);
    info->channels = 1;
    r.at = 0;
    while (count < max && number(&r, 1, 4, &id) && number(&r, 0, 8, &size)) {
        if (id == SEGMENT || id == INFO || id == TRACKS || id == AUDIO || id == CLUSTER || id == GROUP) continue;
        if (id == TRACK) {
            track = 0;
            continue;
        }
        if (size > r.length - r.at) break; // the file goes on, but not here
        const uint8_t *bytes = file + r.at;
        r.at += (size_t)size;
        if (id == SCALE) scale = plain(bytes, (size_t)size);
        else if (id == NUMBER) track = plain(bytes, (size_t)size);
        else if (id == CODEC && !ours && size == 6 && !memcmp(bytes, "A_OPUS", 6)) ours = track ? track : 1;
        else if (id == DELAY && (!ours || ours == track)) info->delay = (double)plain(bytes, (size_t)size) / 1e9;
        else if (id == CHANNELS && (!ours || ours == track)) info->channels = (int)(plain(bytes, (size_t)size) & 0xFF);
        else if (id == TIME) cluster = plain(bytes, (size_t)size);
        else if (id == SIMPLE || id == BLOCK) {
            reader block = {bytes, (size_t)size, 0};
            uint64_t of;
            if (!ours) return -1;
            if (!number(&block, 0, 8, &of) || of != ours || block.length - block.at < 4) continue;
            const uint8_t *head = bytes + block.at;
            if (head[2] & 0x06) break; // several packets in one block: YouTube doesn't do that
            double time = ((double)cluster + (int16_t)(head[0] << 8 | head[1])) * (double)scale / 1e9, start = (double)frames / 48000;
            mx_webm_packet p = {(size_t)(head + 3 - file), block.length - block.at - 3, 0, start};
            p.frames = frames_in(file + p.at, p.size);
            // The first packet's time is moved by the run-up, so the second one says where the rest belong.
            if (count == 1) first = time - start;
            if (!p.frames || (count > 1 && fabs(time - first - start) > GAP)) break;
            frames += p.frames;
            out[count++] = p;
        }
    }
    return ours ? count : -1;
}

size_t mx_webm_stretch(const uint8_t *part, size_t length) {
    for (size_t i = 0; part && i + 4 <= length; i++) {
        reader r = {part, length, i};
        uint64_t id, size;
        // The same four bytes can turn up in the sound: a stretch goes on with its time.
        if (part[i] == 0x1F && number(&r, 1, 4, &id) && id == CLUSTER && number(&r, 0, 8, &size)
            && number(&r, 1, 4, &id) && id == TIME && number(&r, 0, 8, &size) && size >= 1 && size <= 8) return i;
    }
    return length;
}
