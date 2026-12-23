// See mx_beatnet.h; the file's format is described in tools/beatmodel/export_beat.py.
//
// The sound picture goes through a stem and three blocks that each look along the
// frequencies, then along time, then halve the frequencies; then six layers look along
// time only. Values are kept channel last: [frequency][time][channel].
#include "mx_beatnet.h"
#include "mx_math.h"

#include <stdlib.h>

#define HEAD 32         // values per attention head
#define DIM 512         // values per frame in the six layers
#define BLOCKS 3
#define LAYERS 6
#define MOST_HEADS (DIM / HEAD)
#define MOST_WEIGHTS ((size_t)DIM * DIM * 4) // the biggest matrix
#define TOGETHER 1536   // frames x frequencies worked on at once
#define ROWS 128        // rows of an attention map at once
#define FED 512         // frames x frequencies through a feed-forward layer at once
#define TENSORS 135

typedef struct { const uint8_t *half; const float *full; } weights; // one of the two

typedef struct { int dim; weights gamma, qkv, gates, gate_bias, out; } attention;
typedef struct { int dim; weights gamma, in, in_bias, out, out_bias; } feed_forward;
typedef struct { attention across; feed_forward across_ff; attention along; feed_forward along_ff; weights conv, shift; } block;

struct mx_beatnet {
    float *full; // the 32-bit tensors, copied out of the file
    weights mel_scale, mel_shift, stem, stem_shift, linear, linear_bias, gamma, head, head_bias;
    block blocks[BLOCKS];
    attention attention[LAYERS];
    feed_forward feed_forward[LAYERS];
};

// ---------------------------------------------------------------------------------------
// Loading

typedef struct {
    const uint8_t *bytes;
    size_t length, copied;
    uint32_t next, count;
    float *full;
    int bad;
} reader;

static uint32_t u32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }

// The next tensor, which has to be of this type and size. Counts only while there's no
// place for the copies yet.
static weights take(reader *r, int half, size_t n) {
    weights w = {0};
    if (r->bad || r->next >= r->count) { r->bad = 1; return w; }
    const uint8_t *e = r->bytes + 16 + 16 * (size_t)r->next++;
    size_t at = u32(e + 8), size = n * (half ? 2 : 4);
    if (u32(e) != (half ? 1u : 2u) || u32(e + 4) != n || at % 16 || at < 16 + 16 * (size_t)r->count
        || at > r->length || size > r->length - at) { r->bad = 1; return w; }
    if (half) w.half = r->bytes + at;
    else {
        if (r->full) {
            float *to = r->full + r->copied;
            for (size_t i = 0; i < n; i++) {
                uint32_t bits = u32(r->bytes + at + 4 * i);
                memcpy(to + i, &bits, 4);
            }
            w.full = to;
        }
        r->copied += n;
    }
    return w;
}

static attention take_attention(reader *r, int dim) {
    size_t d = (size_t)dim, heads = d / HEAD;
    attention a = {.dim = dim};
    a.gamma = take(r, 0, d);
    a.qkv = take(r, 1, 3 * d * d);
    a.gates = take(r, 0, heads * d);
    a.gate_bias = take(r, 0, heads);
    a.out = take(r, 1, d * d);
    return a;
}

static feed_forward take_feed_forward(reader *r, int dim) {
    size_t d = (size_t)dim;
    feed_forward f = {.dim = dim};
    f.gamma = take(r, 0, d);
    f.in = take(r, 1, 4 * d * d);
    f.in_bias = take(r, 0, 4 * d);
    f.out = take(r, 1, 4 * d * d);
    f.out_bias = take(r, 0, d);
    return f;
}

static void take_all(reader *r, mx_beatnet *net) {
    r->next = 0;
    r->copied = 0;
    net->mel_scale = take(r, 0, MX_BEAT_BANDS);
    net->mel_shift = take(r, 0, MX_BEAT_BANDS);
    net->stem = take(r, 1, 32 * 12);
    net->stem_shift = take(r, 0, 32);
    for (int i = 0; i < BLOCKS; i++) {
        int d = 32 << i;
        block *b = &net->blocks[i];
        b->across = take_attention(r, d);
        b->across_ff = take_feed_forward(r, d);
        b->along = take_attention(r, d);
        b->along_ff = take_feed_forward(r, d);
        b->conv = take(r, 1, (size_t)(2 * d) * (size_t)(6 * d));
        b->shift = take(r, 0, (size_t)(2 * d));
    }
    net->linear = take(r, 1, (size_t)DIM * 1024);
    net->linear_bias = take(r, 0, DIM);
    for (int i = 0; i < LAYERS; i++) {
        net->attention[i] = take_attention(r, DIM);
        net->feed_forward[i] = take_feed_forward(r, DIM);
    }
    net->gamma = take(r, 0, DIM);
    net->head = take(r, 0, 2 * DIM);
    net->head_bias = take(r, 0, 2);
}

mx_beatnet *mx_beatnet_load(const void *bytes, size_t length) {
    const uint8_t *p = bytes;
    if (!p || length < 16 + 16 * TENSORS || memcmp(p, "MXB1", 4) || u32(p + 4) != 1 || u32(p + 8) != TENSORS) return NULL;
    mx_beatnet *net = calloc(1, sizeof *net);
    if (!net) return NULL;
    reader r = {.bytes = p, .length = length, .count = TENSORS};
    take_all(&r, net);
    if (!r.bad && r.next == TENSORS) r.full = net->full = malloc(sizeof(float) * r.copied);
    if (r.full) take_all(&r, net);
    if (r.bad || !r.full) {
        mx_beatnet_free(net);
        return NULL;
    }
    return net;
}

void mx_beatnet_free(mx_beatnet *net) {
    if (!net) return;
    free(net->full);
    free(net);
}

// ---------------------------------------------------------------------------------------
// Running

typedef struct {
    float *weights[2];  // the matrices in use, as 32-bit floats
    float *norm, *qkv, *gates, *heads, *map, *inner, *patch;
    float *cosines, *sines; // [position][HEAD / 2]
} space;

static const float *unpack(space *s, int which, weights w, size_t n) {
    if (w.full) return w.full;
    mx_halves(w.half, s->weights[which], n);
    return s->weights[which];
}

// Every row scaled to the same length, then by gamma.
static void rms_norm(const float *x, int rows, int d, const float *gamma, float *out) {
    for (int i = 0; i < rows; i++, x += d, out += d) {
        float lanes[8] = {0}, sum = 0;
        for (int j = 0; j < d; j += 8) for (int l = 0; l < 8; l++) lanes[l] += x[j + l] * x[j + l]; // d is a multiple of 32
        for (int l = 0; l < 8; l++) sum += lanes[l];
        float length = sqrtf(sum), k = sqrtf((float)d) / (length > 1e-12f ? length : 1e-12f);
        for (int j = 0; j < d; j++) out[j] = x[j] * k * gamma[j];
    }
}

// Turns each pair of values by an angle that grows with the position.
static void rotate(const space *s, float *x, int n, int stride) {
    for (int i = 0; i < n; i++, x += stride) {
        const float *c = s->cosines + (size_t)i * (HEAD / 2), *z = s->sines + (size_t)i * (HEAD / 2);
        for (int j = 0; j < HEAD / 2; j++) {
            float a = x[2 * j], b = x[2 * j + 1];
            x[2 * j] = a * c[j] - b * z[j];
            x[2 * j + 1] = b * c[j] + a * z[j];
        }
    }
}

// x: [batches][n][dim]. Every one of a batch's n looks at the other n.
static void attend(space *s, const attention *a, float *x, int batches, int n) {
    int d = a->dim, heads = d / HEAD, group = TOGETHER / n > 1 ? TOGETHER / n : 1;
    const float *qkv = unpack(s, 0, a->qkv, 3 * (size_t)d * (size_t)d), *out = unpack(s, 1, a->out, (size_t)d * (size_t)d);
    const float scale = 1.0f / sqrtf((float)HEAD);
    for (int b = 0; b < batches; b += group) {
        int g = batches - b < group ? batches - b : group, rows = g * n;
        float *xb = x + (size_t)b * (size_t)n * (size_t)d;
        rms_norm(xb, rows, d, a->gamma.full, s->norm);
        mx_mul(rows, 3 * d, d, 1, s->norm, d, qkv, d, 1, 0, s->qkv, 3 * d);
        mx_mul(rows, heads, d, 1, s->norm, d, a->gates.full, d, 1, 0, s->gates, heads);
        for (int i = 0; i < g; i++) {
            for (int h = 0; h < heads; h++) {
                float *q = s->qkv + (size_t)i * (size_t)n * 3 * (size_t)d + h * HEAD, *k = q + d, *v = k + d;
                float *o = s->heads + (size_t)i * (size_t)n * (size_t)d + h * HEAD;
                rotate(s, q, n, 3 * d);
                rotate(s, k, n, 3 * d);
                for (int at = 0; at < n; at += ROWS) {
                    int m = n - at < ROWS ? n - at : ROWS;
                    mx_mul(m, n, HEAD, scale, q + (size_t)at * 3 * (size_t)d, 3 * d, k, 3 * d, 1, 0, s->map, n);
                    for (int row = 0; row < m; row++) mx_softmax(s->map + (size_t)row * (size_t)n, n);
                    mx_mul(m, HEAD, n, 1, s->map, n, v, 3 * d, 0, 0, o + (size_t)at * (size_t)d, d);
                }
                const float *gate = s->gates + (size_t)i * (size_t)n * (size_t)heads + h;
                for (int t = 0; t < n; t++) {
                    float open = 1.0f / (1.0f + mx_exp(-(gate[(size_t)t * (size_t)heads] + a->gate_bias.full[h])));
                    for (int j = 0; j < HEAD; j++) o[(size_t)t * (size_t)d + j] *= open;
                }
            }
        }
        mx_mul(rows, d, d, 1, s->heads, d, out, d, 1, 1, xb, d);
    }
}

static void add_to_rows(float *x, int rows, int d, const float *bias) {
    for (int i = 0; i < rows; i++, x += d) for (int j = 0; j < d; j++) x[j] += bias[j];
}

static void feed(space *s, const feed_forward *f, float *x, int rows) {
    int d = f->dim;
    const float *in = unpack(s, 0, f->in, 4 * (size_t)d * (size_t)d), *out = unpack(s, 1, f->out, 4 * (size_t)d * (size_t)d);
    for (int at = 0; at < rows; at += FED) {
        int m = rows - at < FED ? rows - at : FED;
        float *xb = x + (size_t)at * (size_t)d;
        rms_norm(xb, m, d, f->gamma.full, s->norm);
        mx_mul(m, 4 * d, d, 1, s->norm, d, in, d, 1, 0, s->inner, 4 * d);
        add_to_rows(s->inner, m, 4 * d, f->in_bias.full);
        mx_gelu(s->inner, (size_t)m * 4 * (size_t)d);
        mx_mul(m, d, 4 * d, 1, s->inner, 4 * d, out, 4 * d, 1, 1, xb, d);
        add_to_rows(xb, m, d, f->out_bias.full);
    }
}

// Looks at `high` frequencies and 3 moments at a time, `high` frequencies apart: x is
// [frequencies][n][in], out [frequencies / high][n][channels].
static void convolve(space *s, const float *x, int frequencies, int n, int in, int high, const float *w, const float *shift,
                     int channels, float *out) {
    int patch = high * 3 * in;
    for (int f = 0; f < frequencies / high; f++) {
        for (int t = 0; t < n; t++) {
            float *p = s->patch + (size_t)t * (size_t)patch;
            for (int h = 0; h < high; h++) {
                const float *row = x + (size_t)(f * high + h) * (size_t)n * (size_t)in;
                for (int k = -1; k <= 1; k++, p += in) {
                    if (t + k < 0 || t + k >= n) memset(p, 0, sizeof(float) * (size_t)in);
                    else memcpy(p, row + (size_t)(t + k) * (size_t)in, sizeof(float) * (size_t)in);
                }
            }
        }
        float *o = out + (size_t)f * (size_t)n * (size_t)channels;
        mx_mul(n, channels, patch, 1, s->patch, patch, w, patch, 1, 0, o, channels);
        add_to_rows(o, n, channels, shift);
        mx_gelu(o, (size_t)n * (size_t)channels);
    }
}

// [a][b][d] to [b][a][d]
static void swap_axes(const float *x, int a, int b, int d, float *out) {
    for (int i = 0; i < a; i++)
        for (int j = 0; j < b; j++)
            memcpy(out + ((size_t)j * (size_t)a + (size_t)i) * (size_t)d, x + ((size_t)i * (size_t)b + (size_t)j) * (size_t)d,
                   sizeof(float) * (size_t)d);
}

static void run(const mx_beatnet *net, space *s, const float *mel, int n, float *x, float *y, float *beat, float *downbeat) {
    int f = MX_BEAT_BANDS;
    for (int i = 0; i < f; i++)
        for (int t = 0; t < n; t++)
            y[(size_t)i * (size_t)n + (size_t)t] = mel[(size_t)t * MX_BEAT_BANDS + (size_t)i] * net->mel_scale.full[i] + net->mel_shift.full[i];
    convolve(s, y, f, n, 1, 4, unpack(s, 0, net->stem, 32 * 12), net->stem_shift.full, 32, x);
    f /= 4;
    for (int i = 0; i < BLOCKS; i++) {
        const block *b = &net->blocks[i];
        int d = 32 << i;
        swap_axes(x, f, n, d, y);
        attend(s, &b->across, y, n, f);
        feed(s, &b->across_ff, y, n * f);
        swap_axes(y, n, f, d, x);
        attend(s, &b->along, x, f, n);
        feed(s, &b->along_ff, x, n * f);
        convolve(s, x, f, n, d, 2, unpack(s, 0, b->conv, 12 * (size_t)d * (size_t)d), b->shift.full, 2 * d, y);
        f /= 2;
        float *swap = x; x = y; y = swap;
    }
    swap_axes(x, f, n, 256, y); // every frame's 4 x 256 values side by side
    mx_mul(n, DIM, 1024, 1, y, 1024, unpack(s, 0, net->linear, (size_t)DIM * 1024), 1024, 1, 0, x, DIM);
    add_to_rows(x, n, DIM, net->linear_bias.full);
    for (int i = 0; i < LAYERS; i++) {
        attend(s, &net->attention[i], x, 1, n);
        feed(s, &net->feed_forward[i], x, n);
    }
    rms_norm(x, n, DIM, net->gamma.full, y);
    mx_mul(n, 2, DIM, 1, y, DIM, net->head.full, DIM, 1, 0, x, 2);
    for (int t = 0; t < n; t++) {
        downbeat[t] = x[2 * t + 1] + net->head_bias.full[1];
        beat[t] = x[2 * t] + net->head_bias.full[0] + downbeat[t]; // the first beat of a bar is a beat too
    }
}

int mx_beatnet_run(const mx_beatnet *net, const float *mel, int frames, float *beat, float *downbeat) {
    if (!net || !mel || !beat || !downbeat || frames < 1 || frames > MX_BEAT_CHUNK) return -1;
    const size_t n = (size_t)frames, rows = TOGETHER; // never fewer than the frames
    const size_t sizes[] = {
        MOST_WEIGHTS, MOST_WEIGHTS, rows * DIM, rows * 3 * DIM, rows * MOST_HEADS, rows * DIM, ROWS * (size_t)MX_BEAT_CHUNK,
        (size_t)FED * 4 * DIM, n * 768, MX_BEAT_CHUNK * (HEAD / 2), MX_BEAT_CHUNK * (HEAD / 2), n * 1024, n * 1024,
    };
    enum { PARTS = sizeof sizes / sizeof *sizes };
    size_t total = 0;
    for (int i = 0; i < PARTS; i++) total += (sizes[i] + 15) / 16 * 16;
    float *all = malloc(sizeof(float) * total), *part[PARTS], *p = all;
    if (!all) return -2;
    for (int i = 0; i < PARTS; i++) {
        part[i] = p;
        p += (sizes[i] + 15) / 16 * 16;
    }
    space s = {{part[0], part[1]}, part[2], part[3], part[4], part[5], part[6], part[7], part[8], part[9], part[10]};
    for (int i = 0; i < MX_BEAT_CHUNK; i++)
        for (int j = 0; j < HEAD / 2; j++) {
            double angle = i / pow(10000.0, 2.0 * j / HEAD);
            s.cosines[i * (HEAD / 2) + j] = (float)cos(angle);
            s.sines[i * (HEAD / 2) + j] = (float)sin(angle);
        }
    run(net, &s, mel, frames, part[11], part[12], beat, downbeat);
    free(all);
    return 0;
}
