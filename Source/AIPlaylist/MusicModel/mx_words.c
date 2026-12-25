// See mx_words.h; the file's format is described in tools/wordmodel/export_words.py.
#include "mx_words.h"
#include "mx_math.h"

#include <stdlib.h>

#define HEADER 136
#define MOST_LAYERS 24
#define MOST_HEADS 8
#define MOST_PIECES 100 // characters of a word that's looked up; longer ones count as unknown

typedef struct { const int8_t *rows; const float *scale; } matrix; // outputs x inputs
typedef struct { matrix w; const float *shift; } layer;
typedef struct { const float *scale, *shift; } norm;
// What is read from a text's numbers: a plain matrix (outputs x (dim + 1), the shift last), or
// what known points say, mixed by how near they are.
typedef struct { int outputs, points; float sharp; const float *plain; matrix known; const float *weights, *shift; } reading;
typedef struct { layer query, key, value, out, up, down; norm after_out, after_down; } block;

struct mx_words {
    int count, dim, layers, heads, inner, positions;
    const char **word;  // by number
    int *slot;          // hash table: number + 1, 0 = empty
    uint32_t mask;
    matrix words;
    const float *place; // positions x dim
    norm first;
    block blocks[MOST_LAYERS];
    reading read[MOST_HEADS];
    float *floats;      // the file's floats, copied out so they're aligned and in this machine's order
};

// ---------------------------------------------------------------------------------------
// Loading

typedef struct { const uint8_t *bytes; size_t length, at, copied; float *floats; int bad; } reader;

static uint32_t u32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }

static const uint8_t *take(reader *r, size_t size) {
    size_t padded = (size + 15) & ~(size_t)15;
    if (r->bad || padded > r->length - r->at) { r->bad = 1; return NULL; }
    const uint8_t *p = r->bytes + r->at;
    r->at += padded;
    return p;
}

// Counts only while there's no place for the copies yet.
static const float *take_floats(reader *r, size_t n) {
    const uint8_t *p = take(r, 4 * n);
    if (!p) return NULL;
    float *to = r->floats ? r->floats + r->copied : NULL;
    if (to) for (size_t i = 0; i < n; i++) { uint32_t bits = u32(p + 4 * i); memcpy(to + i, &bits, 4); }
    r->copied += n;
    return to;
}

static matrix take_matrix(reader *r, size_t outputs, size_t inputs) {
    matrix m;
    m.scale = take_floats(r, outputs);
    m.rows = (const int8_t *)take(r, outputs * inputs);
    return m;
}

static layer take_layer(reader *r, int outputs, int inputs) {
    layer l;
    l.w = take_matrix(r, (size_t)outputs, (size_t)inputs);
    l.shift = take_floats(r, (size_t)outputs);
    return l;
}

static norm take_norm(reader *r, int dim) {
    norm n;
    n.scale = take_floats(r, (size_t)dim);
    n.shift = take_floats(r, (size_t)dim);
    return n;
}

static void take_all(reader *r, mx_words *m, size_t from) {
    size_t dim = (size_t)m->dim;
    r->at = from;
    r->copied = 0;
    m->words = take_matrix(r, (size_t)m->count, dim);
    m->place = take_floats(r, (size_t)m->positions * dim);
    m->first = take_norm(r, m->dim);
    for (int i = 0; i < m->layers; i++) {
        block *b = &m->blocks[i];
        b->query = take_layer(r, m->dim, m->dim);
        b->key = take_layer(r, m->dim, m->dim);
        b->value = take_layer(r, m->dim, m->dim);
        b->out = take_layer(r, m->dim, m->dim);
        b->after_out = take_norm(r, m->dim);
        b->up = take_layer(r, m->inner, m->dim);
        b->down = take_layer(r, m->dim, m->inner);
        b->after_down = take_norm(r, m->dim);
    }
    for (int i = 0; i < MOST_HEADS; i++) {
        reading *h = &m->read[i];
        const size_t outputs = (size_t)h->outputs, points = (size_t)h->points;
        if (!outputs) continue;
        if (!points) { h->plain = take_floats(r, outputs * (dim + 1)); continue; }
        h->known = take_matrix(r, points, dim);
        h->weights = take_floats(r, outputs * points);
        h->shift = take_floats(r, outputs);
    }
}

static uint32_t hash(const char *s, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++) h = (h ^ (uint8_t)s[i]) * 16777619u;
    return h;
}

static int find(const mx_words *m, const char *s, size_t n) {
    for (uint32_t i = hash(s, n) & m->mask;; i = (i + 1) & m->mask) {
        int id = m->slot[i] - 1;
        if (id < 0) return -1;
        if (!strncmp(m->word[id], s, n) && !m->word[id][n]) return id;
    }
}

mx_words *mx_words_load(const void *bytes, size_t length) {
    const uint8_t *p = bytes;
    if (!p || length < HEADER || memcmp(p, "MXW1", 4) || u32(p + 4) != 1) return NULL;
    uint32_t v[7], used = u32(p + 32), text = u32(p + 68);
    for (int i = 0; i < 6; i++) v[i] = u32(p + 8 + 4 * i);
    if (v[0] < 200 || v[0] > 1u << 18 || v[1] < 32 || v[1] > 2048 || !v[2] || v[2] > MOST_LAYERS || !v[3] || v[1] % v[3]
        || !v[4] || v[4] > 8192 || v[5] < MX_WORDS_MOST || v[5] > 4096 || !used || used > MOST_HEADS
        || text > length - HEADER || !text || p[HEADER + text - 1]) return NULL;
    mx_words *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->count = (int)v[0]; m->dim = (int)v[1]; m->layers = (int)v[2]; m->heads = (int)v[3]; m->inner = (int)v[4]; m->positions = (int)v[5];
    reader r = {.bytes = p, .length = length};
    for (uint32_t i = 0; i < MOST_HEADS; i++) {
        uint32_t outputs = u32(p + 36 + 4 * i), points = u32(p + 72 + 4 * i), bits = u32(p + 104 + 4 * i);
        if (outputs > 4096 || points > 1u << 16 || (i < used) != (outputs > 0)) { r.bad = 1; break; }
        m->read[i].outputs = (int)outputs;
        m->read[i].points = (int)points;
        memcpy(&m->read[i].sharp, &bits, 4);
    }
    size_t from = (HEADER + (size_t)text + 15) & ~(size_t)15;
    if (from > length) r.bad = 1;
    if (!r.bad) take_all(&r, m, from);
    if (!r.bad && r.at == length) {
        r.floats = m->floats = malloc(sizeof(float) * r.copied);
        if (m->floats) take_all(&r, m, from); else r.bad = 1;
    } else r.bad = 1;

    uint32_t slots = 1;
    while (slots < 2 * v[0]) slots *= 2;
    m->mask = slots - 1;
    m->word = malloc(sizeof(char *) * v[0]);
    m->slot = calloc(slots, sizeof(int));
    if (!m->word || !m->slot) r.bad = 1;
    const char *at = (const char *)p + HEADER, *end = at + text;
    for (int i = 0; i < m->count && !r.bad; i++) {
        if (at >= end) { r.bad = 1; break; }
        size_t n = strlen(at); // the last word is ended too, checked above
        uint32_t h = hash(at, n) & m->mask;
        while (m->slot[h]) h = (h + 1) & m->mask;
        m->slot[h] = i + 1;
        m->word[i] = at;
        at += n + 1;
    }
    if (r.bad || at != end || find(m, "[CLS]", 5) < 0 || find(m, "[SEP]", 5) < 0 || find(m, "[UNK]", 5) < 0) { mx_words_free(m); return NULL; }
    return m;
}

void mx_words_free(mx_words *m) {
    if (!m) return;
    free(m->floats);
    free(m->word);
    free(m->slot);
    free(m);
}

int mx_words_dim(const mx_words *m) { return m->dim; }

// ---------------------------------------------------------------------------------------
// Splitting text

// The next character, and how many bytes it takes. Broken text counts as spaces.
static uint32_t next_char(const uint8_t *s, int *size) {
    uint32_t c = s[0];
    int more = c < 0x80 ? 0 : c >> 5 == 6 ? 1 : c >> 4 == 14 ? 2 : c >> 3 == 30 ? 3 : -1;
    *size = 1;
    if (more <= 0) return more ? ' ' : c;
    c &= 0x3fu >> more;
    for (int i = 1; i <= more; i++) {
        if (s[i] >> 6 != 2) return ' ';
        c = c << 6 | (s[i] & 0x3f);
    }
    *size = more + 1;
    return c;
}

static int is_space(uint32_t c) {
    return c <= ' ' || c == 0x7f || (c >= 0x80 && c <= 0xa0) || (c >= 0x2000 && c <= 0x200f) || (c >= 0x2028 && c <= 0x202f)
        || c == 0x205f || (c >= 0x2060 && c <= 0x206f) || c == 0x3000 || c == 0xfeff || c == 0xfffd;
}

// A piece of its own: punctuation, and Chinese characters.
static int stands_alone(uint32_t c) {
    return (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126)
        || c == 0xa1 || c == 0xa7 || c == 0xab || c == 0xb6 || c == 0xb7 || c == 0xbb || c == 0xbf
        || (c >= 0x2010 && c <= 0x2027) || (c >= 0x2030 && c <= 0x205e && c != 0x2044 && c != 0x2052)
        || (c >= 0x3001 && c <= 0x3003) || (c >= 0x3008 && c <= 0x3011)
        || (c >= 0x3400 && c <= 0x4dbf) || (c >= 0x4e00 && c <= 0x9fff) || (c >= 0xf900 && c <= 0xfaff) || (c >= 0x20000 && c <= 0x2fa1f);
}

// One word as the longest pieces there are. Returns how many ids were added.
static int split_word(const mx_words *m, const char *s, size_t n, int characters, int *ids, int room) {
    int added = 0, whole = characters <= MOST_PIECES;
    char piece[4 * MOST_PIECES + 3] = "##";
    for (size_t from = 0; from < n && whole;) {
        size_t end = n;
        int id = -1;
        for (; end > from; end--) {
            if (end < n && ((uint8_t)s[end] >> 6) == 2) continue; // inside a character
            memcpy(piece + 2, s + from, end - from);
            id = from ? find(m, piece, end - from + 2) : find(m, piece + 2, end - from);
            if (id >= 0) break;
        }
        if (id < 0) { whole = 0; break; }
        if (added < room) ids[added] = id;
        added++;
        from = end;
    }
    if (whole) return added < room ? added : room;
    if (room > 0) ids[0] = find(m, "[UNK]", 5);
    return room > 0;
}

int mx_words_tokens(const mx_words *m, const char *utf8, int *ids, int max) {
    if (max < 2) return 0;
    int n = 0;
    ids[n++] = find(m, "[CLS]", 5);
    const uint8_t *s = (const uint8_t *)utf8;
    while (*s && n < max - 1) {
        int size;
        uint32_t c = next_char(s, &size);
        if (is_space(c)) { s += size; continue; }
        const uint8_t *from = s;
        int characters = 1;
        s += size;
        if (!stands_alone(c)) {
            while (*s) {
                c = next_char(s, &size);
                if (is_space(c) || stands_alone(c)) break;
                s += size;
                characters++;
            }
        }
        n += split_word(m, (const char *)from, (size_t)(s - from), characters, ids + n, max - 1 - n);
    }
    ids[n++] = find(m, "[SEP]", 5);
    return n;
}

// ---------------------------------------------------------------------------------------
// The network

// out[n x outputs] = in[n x inputs] through the layer. `wide` holds the weights as floats.
static void through(const layer *l, int n, int inputs, int outputs, const float *in, float *wide, float *out) {
    for (int o = 0; o < outputs; o++) {
        const int8_t *row = l->w.rows + (size_t)o * (size_t)inputs;
        float *to = wide + (size_t)o * (size_t)inputs, k = l->w.scale[o];
        for (int i = 0; i < inputs; i++) to[i] = k * row[i];
    }
    mx_mul(n, outputs, inputs, 1, in, inputs, wide, inputs, 1, 0, out, outputs);
    for (int i = 0; i < n; i++) for (int o = 0; o < outputs; o++) out[i * outputs + o] += l->shift[o];
}

static void level(const norm *k, int n, int dim, float *x) {
    for (int i = 0; i < n; i++, x += dim) {
        float mean = 0, spread = 0;
        for (int d = 0; d < dim; d++) mean += x[d];
        mean /= (float)dim;
        for (int d = 0; d < dim; d++) spread += (x[d] - mean) * (x[d] - mean);
        const float by = 1 / sqrtf(spread / (float)dim + 1e-12f);
        for (int d = 0; d < dim; d++) x[d] = (x[d] - mean) * by * k->scale[d] + k->shift[d];
    }
}

int mx_words_embed(const mx_words *m, const char *utf8, float *out) {
    int ids[MX_WORDS_MOST];
    const int n = mx_words_tokens(m, utf8, ids, MX_WORDS_MOST), dim = m->dim, head = dim / m->heads, wider = m->inner > dim ? m->inner : dim;
    const size_t values = (size_t)n * (size_t)dim;
    float *room = malloc(sizeof(float) * (5 * values + (size_t)n * (size_t)m->inner + (size_t)n * (size_t)n + (size_t)wider * (size_t)dim));
    if (!room) return -1;
    float *x = room, *q = x + values, *k = q + values, *v = k + values, *y = v + values, *up = y + values,
          *look = up + (size_t)n * (size_t)m->inner, *wide = look + (size_t)n * (size_t)n;
    for (int i = 0; i < n; i++) {
        const int8_t *word = m->words.rows + (size_t)ids[i] * (size_t)dim;
        for (int d = 0; d < dim; d++) x[i * dim + d] = m->words.scale[ids[i]] * word[d] + m->place[i * dim + d];
    }
    level(&m->first, n, dim, x);
    for (int l = 0; l < m->layers; l++) {
        const block *b = &m->blocks[l];
        through(&b->query, n, dim, dim, x, wide, q);
        through(&b->key, n, dim, dim, x, wide, k);
        through(&b->value, n, dim, dim, x, wide, v);
        for (int h = 0; h < m->heads; h++) {
            const int at = h * head;
            mx_mul(n, n, head, 1 / sqrtf((float)head), q + at, dim, k + at, dim, 1, 0, look, n);
            for (int i = 0; i < n; i++) mx_softmax(look + i * n, n);
            mx_mul(n, head, n, 1, look, n, v + at, dim, 0, 0, y + at, dim);
        }
        through(&b->out, n, dim, dim, y, wide, q);
        for (size_t i = 0; i < values; i++) x[i] += q[i];
        level(&b->after_out, n, dim, x);
        through(&b->up, n, dim, m->inner, x, wide, up);
        mx_gelu(up, (size_t)n * (size_t)m->inner);
        through(&b->down, n, m->inner, dim, up, wide, q);
        for (size_t i = 0; i < values; i++) x[i] += q[i];
        level(&b->after_down, n, dim, x);
    }
    double length = 0;
    for (int d = 0; d < dim; d++) {
        float sum = 0;
        for (int i = 0; i < n; i++) sum += x[i * dim + d];
        out[d] = sum;
        length += (double)sum * sum;
    }
    const float by = length > 0 ? (float)(1 / sqrt(length)) : 0;
    for (int d = 0; d < dim; d++) out[d] *= by;
    free(room);
    return 0;
}

int mx_words_outputs(const mx_words *m, int head) { return head >= 0 && head < MOST_HEADS ? m->read[head].outputs : 0; }

void mx_words_read(const mx_words *m, int head, const float *embedding, float *out) {
    const int n = mx_words_outputs(m, head), dim = m->dim;
    if (!n) return;
    const reading *h = &m->read[head];
    for (int o = 0; o < n && h->plain; o++) {
        const float *row = h->plain + (size_t)o * (size_t)(dim + 1);
        float sum = row[dim];
        for (int d = 0; d < dim; d++) sum += row[d] * embedding[d];
        out[o] = sum;
    }
    if (h->plain) return;
    for (int o = 0; o < n; o++) out[o] = h->shift[o];
    for (int i = 0; i < h->points; i++) {
        const int8_t *row = h->known.rows + (size_t)i * (size_t)dim;
        float same = 0;
        for (int d = 0; d < dim; d++) same += (float)row[d] * embedding[d];
        const float near = expf(h->sharp * (same * h->known.scale[i] - 1));
        for (int o = 0; o < n; o++) out[o] += near * h->weights[(size_t)o * (size_t)h->points + (size_t)i];
    }
}
