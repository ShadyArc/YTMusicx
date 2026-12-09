// See mx_net.h. The .mxn format (little-endian, written by export_model.py):
//   "MXN1", u32 version (1), u32 value count, u32 node count, u32 input id (0)
//   u32 rank, u32 dims[rank]                 one item of the input
//   u32 output count, u32 ids[], u32 sizes[] floats per item of each output
//   per node: u32 op, u32 input count, u32 inputs[], u32 output, i32 attributes[10]
//   u32 constant count, per constant: u32 id, u32 type (1 = 16-bit, 2 = 32-bit float),
//   u32 rank, u32 dims[rank], the values, zero bytes up to a multiple of 4
// Values are numbered; at run time every value but the constants has the batch first.
#include "mx_net.h"

#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef __APPLE__
#include <Accelerate/Accelerate.h>
#endif

enum {
    OP_UNSQUEEZE = 1, OP_CONV, OP_SIGMOID, OP_MUL, OP_ADD, OP_GLOBAL_AVERAGE_POOL,
    OP_FLATTEN, OP_GEMM, OP_IDENTITY, OP_MATMUL, OP_RELU, OP_SOFTMAX, OP_LAST = OP_SOFTMAX
};

#define MAX_DIMS 6
#define N_ATTRS 10
#define MAX_COUNT ((size_t)1 << 28) // floats in one value
#define MAX_IDS (1 << 20)

typedef struct { int ndim; int dims[MAX_DIMS]; } shape;
typedef struct { float *data; shape sh; } tensor;
typedef struct { int op, n_in, in[3], out, attrs[N_ATTRS]; } node;
typedef struct { int id; tensor t; } constant;

struct mx_net {
    int n_values, n_nodes, n_consts, n_outputs;
    shape input; // one item
    int input_size;
    node *nodes;
    int *outputs, *output_sizes;
    constant *consts;
    int *last_use; // per value: the last node that reads it (or makes it, when none reads it)
};

// ---------------------------------------------------------------------------------------
// Shapes

// Floats in a shape; 0 when a dim is not positive or the total is too big.
static size_t shape_count(const shape *s) {
    size_t c = 1;
    for (int i = 0; i < s->ndim; i++) {
        if (s->dims[i] <= 0 || c > MAX_COUNT / (size_t)s->dims[i]) return 0;
        c *= (size_t)s->dims[i];
    }
    return c;
}

static shape batched(const shape *item, int n) {
    shape s = {item->ndim + 1, {n}};
    for (int i = 0; i < item->ndim; i++) s.dims[i + 1] = item->dims[i];
    return s;
}

static int broadcast_shape(const shape *a, const shape *b, shape *o) {
    int r = a->ndim > b->ndim ? a->ndim : b->ndim;
    o->ndim = r;
    for (int i = 0; i < r; i++) {
        int da = i < r - a->ndim ? 1 : a->dims[i - (r - a->ndim)];
        int db = i < r - b->ndim ? 1 : b->dims[i - (r - b->ndim)];
        if (da != db && da != 1 && db != 1) return -1;
        o->dims[i] = da == 1 ? db : da;
    }
    return 0;
}

static int arity_ok(const node *nd) {
    switch (nd->op) {
        case OP_CONV: case OP_GEMM: return nd->n_in == 2 || nd->n_in == 3;
        case OP_MUL: case OP_ADD: case OP_MATMUL: return nd->n_in == 2;
        default: return nd->n_in == 1;
    }
}

// The output shape of a node, or -1 when its inputs don't fit together.
static int infer(const node *nd, const shape *const *in, shape *o) {
    const shape *x = in[0];
    const int *a = nd->attrs;
    switch (nd->op) {
        case OP_UNSQUEEZE: // axes = [1]
            if (x->ndim < 1 || x->ndim >= MAX_DIMS) return -1;
            *o = *x;
            o->ndim = x->ndim + 1;
            o->dims[1] = 1;
            for (int i = 1; i < x->ndim; i++) o->dims[i + 1] = x->dims[i];
            return 0;
        case OP_CONV: {
            const shape *w = in[1];
            int kh = a[0], kw = a[1], g = a[8];
            for (int i = 0; i < 8; i++)
                if (a[i] < (i < 4 ? 1 : 0) || a[i] > 64) return -1;
            if (x->ndim != 4 || w->ndim != 4 || g < 1) return -1;
            int c = x->dims[1], co = w->dims[0];
            if (c % g || co % g || w->dims[1] != c / g || w->dims[2] != kh || w->dims[3] != kw) return -1;
            if (nd->n_in == 3 && shape_count(in[2]) != (size_t)co) return -1;
            int h = x->dims[2] + a[4] + a[6] - kh, wd = x->dims[3] + a[5] + a[7] - kw;
            if (h < 0 || wd < 0) return -1;
            *o = (shape){4, {x->dims[0], co, h / a[2] + 1, wd / a[3] + 1}};
            return 0;
        }
        case OP_SIGMOID: case OP_RELU: case OP_IDENTITY:
            *o = *x;
            return 0;
        case OP_SOFTMAX: // over the last dim
            if (x->ndim < 1) return -1;
            *o = *x;
            return 0;
        case OP_MUL: case OP_ADD:
            return broadcast_shape(x, in[1], o);
        case OP_GLOBAL_AVERAGE_POOL:
            if (x->ndim < 3) return -1;
            *o = *x;
            for (int i = 2; i < x->ndim; i++) o->dims[i] = 1;
            return 0;
        case OP_FLATTEN: { // axis = 1
            if (x->ndim < 1) return -1;
            shape rest = {x->ndim - 1, {0}};
            for (int i = 1; i < x->ndim; i++) rest.dims[i - 1] = x->dims[i];
            size_t n = shape_count(&rest);
            if (!n || n > INT_MAX) return -1;
            *o = (shape){2, {x->dims[0], (int)n}};
            return 0;
        }
        case OP_GEMM: { // alpha = beta = 1, A not transposed; attribute 0 is transB
            const shape *b = in[1];
            if (x->ndim != 2 || b->ndim != 2) return -1;
            int k = a[0] ? b->dims[1] : b->dims[0], m = a[0] ? b->dims[0] : b->dims[1];
            if (k != x->dims[1]) return -1;
            if (nd->n_in == 3) {
                size_t c = shape_count(in[2]);
                if (c != (size_t)m && c != 1) return -1;
            }
            *o = (shape){2, {x->dims[0], m}};
            return 0;
        }
        case OP_MATMUL: { // by a matrix
            const shape *b = in[1];
            if (x->ndim < 2 || b->ndim != 2 || x->dims[x->ndim - 1] != b->dims[0]) return -1;
            *o = *x;
            o->dims[o->ndim - 1] = b->dims[1];
            return 0;
        }
    }
    return -1;
}

// ---------------------------------------------------------------------------------------
// Loading

typedef struct { const uint8_t *p; size_t left; int ok; } reader;

static uint32_t rd32(reader *r) {
    if (!r->ok || r->left < 4) {
        r->ok = 0;
        return 0;
    }
    uint32_t v = (uint32_t)r->p[0] | (uint32_t)r->p[1] << 8 | (uint32_t)r->p[2] << 16 | (uint32_t)r->p[3] << 24;
    r->p += 4;
    r->left -= 4;
    return v;
}

// A number that must be between 0 and limit.
static int rdint(reader *r, int limit) {
    uint32_t v = rd32(r);
    if (v > (uint32_t)limit) r->ok = 0;
    return r->ok ? (int)v : 0;
}

static int rdshape(reader *r, shape *s, int max_rank) {
    s->ndim = rdint(r, max_rank);
    for (int i = 0; i < s->ndim; i++) s->dims[i] = rdint(r, INT_MAX);
    return r->ok ? 0 : -1;
}

static float half_to_float(uint16_t h) {
    uint32_t sign = (uint32_t)(h & 0x8000) << 16, exp = (h >> 10) & 0x1f, mant = h & 0x3ff, bits;
    if (exp == 0 && mant == 0) {
        bits = sign;
    } else if (exp == 0) { // subnormal
        exp = 127 - 15 + 1;
        while (!(mant & 0x400)) {
            mant <<= 1;
            exp--;
        }
        bits = sign | exp << 23 | (mant & 0x3ff) << 13;
    } else if (exp == 31) {
        bits = sign | 0x7f800000 | mant << 13;
    } else {
        bits = sign | (exp - 15 + 127) << 23 | mant << 13;
    }
    float f;
    memcpy(&f, &bits, sizeof f);
    return f;
}

static int read_constant(reader *r, constant *c, int n_values) {
    c->id = rdint(r, n_values - 1);
    uint32_t type = rd32(r);
    if (rdshape(r, &c->t.sh, MAX_DIMS) || c->id == 0 || (type != 1 && type != 2)) return -1;
    size_t n = shape_count(&c->t.sh), width = type == 1 ? 2 : 4, bytes = n * width;
    if (!n || r->left < bytes + (4 - bytes % 4) % 4) return -1;
    c->t.data = malloc(n * sizeof(float));
    if (!c->t.data) return -1;
    if (type == 2) {
        for (size_t i = 0; i < n; i++) {
            uint32_t bits = (uint32_t)r->p[4 * i] | (uint32_t)r->p[4 * i + 1] << 8 |
                            (uint32_t)r->p[4 * i + 2] << 16 | (uint32_t)r->p[4 * i + 3] << 24;
            memcpy(&c->t.data[i], &bits, sizeof bits);
        }
    } else {
        for (size_t i = 0; i < n; i++) c->t.data[i] = half_to_float((uint16_t)(r->p[2 * i] | r->p[2 * i + 1] << 8));
    }
    bytes += (4 - bytes % 4) % 4;
    r->p += bytes;
    r->left -= bytes;
    return 0;
}

// Walks the nodes once with a batch of 2: every input is made before it is read, every
// value is made once, the shapes fit, and the outputs have the sizes the file states.
// Also notes where each value is last read, so a run can free it there.
static int check(mx_net *net) {
    int ok = 0;
    shape *sh = calloc((size_t)net->n_values, sizeof *sh);
    char *ready = calloc((size_t)net->n_values, 1);
    net->last_use = malloc((size_t)net->n_values * sizeof *net->last_use);
    if (!sh || !ready || !net->last_use) goto done;
    for (int v = 0; v < net->n_values; v++) net->last_use[v] = -1;
    sh[0] = batched(&net->input, 2);
    ready[0] = 1;
    for (int k = 0; k < net->n_consts; k++) {
        int id = net->consts[k].id;
        if (ready[id]) goto done;
        sh[id] = net->consts[k].t.sh;
        ready[id] = 1;
    }
    for (int i = 0; i < net->n_nodes; i++) {
        const node *nd = &net->nodes[i];
        const shape *in[3] = {NULL, NULL, NULL};
        if (nd->op < 1 || nd->op > OP_LAST || !arity_ok(nd) || ready[nd->out]) goto done;
        for (int j = 0; j < nd->n_in; j++) {
            if (!ready[nd->in[j]]) goto done;
            in[j] = &sh[nd->in[j]];
            net->last_use[nd->in[j]] = i;
        }
        if (infer(nd, in, &sh[nd->out]) || !shape_count(&sh[nd->out])) goto done;
        ready[nd->out] = 1;
        net->last_use[nd->out] = i;
    }
    for (int o = 0; o < net->n_outputs; o++) {
        int id = net->outputs[o];
        if (!ready[id] || shape_count(&sh[id]) != 2 * (size_t)net->output_sizes[o]) goto done;
        net->last_use[id] = INT_MAX;
    }
    ok = 1;
done:
    free(sh);
    free(ready);
    return ok;
}

mx_net *mx_net_load(const void *bytes, size_t length) {
    if (!bytes || length < 8 || memcmp(bytes, "MXN1", 4) != 0) return NULL;
    reader r = {(const uint8_t *)bytes + 4, length - 4, 1};
    mx_net *net = calloc(1, sizeof *net);
    if (!net) return NULL;
    if (rd32(&r) != 1) goto fail; // version
    net->n_values = rdint(&r, MAX_IDS);
    net->n_nodes = rdint(&r, MAX_IDS);
    if (rd32(&r) != 0 || net->n_values < 1 || rdshape(&r, &net->input, MAX_DIMS - 1) || net->input.ndim < 1) goto fail;
    size_t input_size = shape_count(&net->input);
    net->input_size = (int)input_size;
    net->n_outputs = rdint(&r, 64);
    if (!r.ok || !input_size || net->n_outputs < 1) goto fail;
    net->outputs = calloc((size_t)net->n_outputs, sizeof(int));
    net->output_sizes = calloc((size_t)net->n_outputs, sizeof(int));
    net->nodes = calloc((size_t)net->n_nodes + 1, sizeof(node));
    if (!net->outputs || !net->output_sizes || !net->nodes) goto fail;
    for (int o = 0; o < net->n_outputs; o++) net->outputs[o] = rdint(&r, net->n_values - 1);
    for (int o = 0; o < net->n_outputs; o++) net->output_sizes[o] = rdint(&r, (int)MAX_COUNT);
    for (int i = 0; i < net->n_nodes && r.ok; i++) {
        node *nd = &net->nodes[i];
        nd->op = rdint(&r, OP_LAST);
        nd->n_in = rdint(&r, 3);
        for (int j = 0; j < nd->n_in; j++) nd->in[j] = rdint(&r, net->n_values - 1);
        nd->out = rdint(&r, net->n_values - 1);
        for (int j = 0; j < N_ATTRS; j++) nd->attrs[j] = (int)(int32_t)rd32(&r);
    }
    net->n_consts = rdint(&r, net->n_values);
    if (!r.ok) goto fail;
    net->consts = calloc((size_t)net->n_consts + 1, sizeof(constant));
    if (!net->consts) goto fail;
    for (int k = 0; k < net->n_consts; k++)
        if (read_constant(&r, &net->consts[k], net->n_values)) goto fail;
    if (!r.ok || r.left != 0 || !check(net)) goto fail;
    return net;
fail:
    mx_net_free(net);
    return NULL;
}

void mx_net_free(mx_net *net) {
    if (!net) return;
    if (net->consts)
        for (int k = 0; k < net->n_consts; k++) free(net->consts[k].t.data);
    free(net->consts);
    free(net->nodes);
    free(net->outputs);
    free(net->output_sizes);
    free(net->last_use);
    free(net);
}

int mx_net_input_size(const mx_net *net) { return net ? net->input_size : 0; }
int mx_net_output_count(const mx_net *net) { return net ? net->n_outputs : 0; }
int mx_net_output_size(const mx_net *net, int i) {
    return net && i >= 0 && i < net->n_outputs ? net->output_sizes[i] : 0;
}

// ---------------------------------------------------------------------------------------
// The maths

// C[M x N] += A[M x K] * B, where B is K x N, or N x K when trans_b. Row-major.
static void gemm_acc(int m, int n, int k, const float *a, const float *b, int trans_b, float *c) {
#ifdef __APPLE__
    cblas_sgemm(CblasRowMajor, CblasNoTrans, trans_b ? CblasTrans : CblasNoTrans, m, n, k, 1.0f, a, k, b,
                trans_b ? k : n, 1.0f, c, n);
#else
    for (int i = 0; i < m; i++) {
        const float *ar = a + (size_t)i * k;
        float *cr = c + (size_t)i * n;
        if (trans_b) {
            for (int j = 0; j < n; j++) {
                const float *br = b + (size_t)j * k;
                float s = 0;
                for (int p = 0; p < k; p++) s += ar[p] * br[p];
                cr[j] += s;
            }
        } else {
            for (int p = 0; p < k; p++) {
                const float v = ar[p], *br = b + (size_t)p * n;
                for (int j = 0; j < n; j++) cr[j] += v * br[j];
            }
        }
    }
#endif
}

// out[oy][ox] += sum of k[ky][kx] * in[oy*sh - pt + ky][ox*sw - pl + kx], zero outside in.
static void conv_plane(const float *in, int h, int w, const float *k, int kh, int kw, int sh, int sw, int pt,
                       int pl, float *out, int ho, int wo) {
    for (int oy = 0; oy < ho; oy++) {
        float *orow = out + (size_t)oy * wo;
        for (int ky = 0; ky < kh; ky++) {
            int iy = oy * sh - pt + ky;
            if (iy < 0 || iy >= h) continue;
            const float *irow = in + (size_t)iy * w;
            for (int kx = 0; kx < kw; kx++) {
                // The ox whose ix = ox*sw - pl + kx falls inside the row.
                int d = kx - pl, last = w - 1 - d;
                int lo = d < 0 ? (-d + sw - 1) / sw : 0, hi = last < 0 ? 0 : last / sw + 1;
                if (hi > wo) hi = wo;
                const float v = k[ky * kw + kx];
                if (sw == 1) {
                    for (int ox = lo; ox < hi; ox++) orow[ox] += v * irow[ox + d];
                } else {
                    for (int ox = lo; ox < hi; ox++) orow[ox] += v * irow[ox * sw + d];
                }
            }
        }
    }
}

static void conv(const tensor *x, const tensor *w, const tensor *bias, const int *a, tensor *y) {
    int n = x->sh.dims[0], c = x->sh.dims[1], h = x->sh.dims[2], wd = x->sh.dims[3];
    int co = y->sh.dims[1], ho = y->sh.dims[2], wo = y->sh.dims[3], g = a[8];
    size_t in_hw = (size_t)h * wd, out_hw = (size_t)ho * wo;
    for (size_t p = 0; p < (size_t)n * co; p++) { // every output starts at its bias
        float v = bias ? bias->data[p % co] : 0, *o = y->data + p * out_hw;
        for (size_t i = 0; i < out_hw; i++) o[i] = v;
    }
    int pointwise = a[0] == 1 && a[1] == 1 && a[2] == 1 && a[3] == 1 && !a[4] && !a[5] && !a[6] && !a[7] && g == 1;
    if (pointwise && in_hw == 1) { // a whole batch of vectors at once: [n x c] * [co x c]^T
        gemm_acc(n, co, c, x->data, w->data, 1, y->data);
        return;
    }
    if (pointwise) { // per item: [co x c] * [c x hw]
        for (int i = 0; i < n; i++)
            gemm_acc(co, (int)in_hw, c, w->data, x->data + (size_t)i * c * in_hw, 0, y->data + (size_t)i * co * out_hw);
        return;
    }
    int cg = c / g, cog = co / g;
    for (int i = 0; i < n; i++)
        for (int oc = 0; oc < co; oc++) {
            float *o = y->data + ((size_t)i * co + oc) * out_hw;
            for (int j = 0; j < cg; j++)
                conv_plane(x->data + ((size_t)i * c + (size_t)(oc / cog) * cg + j) * in_hw, h, wd,
                           w->data + ((size_t)oc * cg + j) * a[0] * a[1], a[0], a[1], a[2], a[3], a[4], a[5], o, ho, wo);
        }
}

static void sigmoid(const float *x, float *y, size_t n) {
#ifdef __APPLE__
    float t[1024];
    for (size_t off = 0; off < n; off += 1024) {
        int m = (int)(n - off < 1024 ? n - off : 1024);
        for (int i = 0; i < m; i++) t[i] = -x[off + i];
        vvexpf(y + off, t, &m);
        for (int i = 0; i < m; i++) y[off + i] = 1.0f / (1.0f + y[off + i]);
    }
#else
    for (size_t i = 0; i < n; i++) y[i] = 1.0f / (1.0f + expf(-x[i]));
#endif
}

// Strides of s inside o's (broadcast) shape, 0 along the dims s is repeated over.
static void strides_in(const shape *s, const shape *o, long *st) {
    long run = 1;
    for (int i = o->ndim - 1; i >= 0; i--) {
        int d = i - (o->ndim - s->ndim);
        st[i] = d < 0 || s->dims[d] == 1 ? 0 : run;
        if (d >= 0) run *= s->dims[d];
    }
}

static void binary_row(int op, const float *a, long ia, const float *b, long ib, float *y, long n) {
    if (op == OP_MUL) {
        if (ia == 1 && ib == 1) for (long j = 0; j < n; j++) y[j] = a[j] * b[j];
        else if (ia == 0 && ib == 1) for (long j = 0; j < n; j++) y[j] = a[0] * b[j];
        else if (ia == 1 && ib == 0) for (long j = 0; j < n; j++) y[j] = a[j] * b[0];
        else for (long j = 0; j < n; j++) y[j] = a[j * ia] * b[j * ib];
    } else {
        if (ia == 1 && ib == 1) for (long j = 0; j < n; j++) y[j] = a[j] + b[j];
        else if (ia == 0 && ib == 1) for (long j = 0; j < n; j++) y[j] = a[0] + b[j];
        else if (ia == 1 && ib == 0) for (long j = 0; j < n; j++) y[j] = a[j] + b[0];
        else for (long j = 0; j < n; j++) y[j] = a[j * ia] + b[j * ib];
    }
}

// Mul or Add with broadcasting. Dims along which both inputs step evenly are merged, so
// same-shape inputs are one long row and a per-channel scale is one row per channel.
static void binary(int op, const tensor *a, const tensor *b, tensor *y) {
    long ta[MAX_DIMS], tb[MAX_DIMS], size[MAX_DIMS], sa[MAX_DIMS], sb[MAX_DIMS], idx[MAX_DIMS] = {0};
    strides_in(&a->sh, &y->sh, ta);
    strides_in(&b->sh, &y->sh, tb);
    int k = 0;
    for (int i = 0; i < y->sh.ndim; i++) {
        long n = y->sh.dims[i];
        if (n == 1) continue;
        if (k > 0 && sa[k - 1] == ta[i] * n && sb[k - 1] == tb[i] * n) {
            size[k - 1] *= n;
            sa[k - 1] = ta[i];
            sb[k - 1] = tb[i];
        } else {
            size[k] = n;
            sa[k] = ta[i];
            sb[k] = tb[i];
            k++;
        }
    }
    long inner = k ? size[k - 1] : 1, ia = k ? sa[k - 1] : 0, ib = k ? sb[k - 1] : 0, outer = 1, oa = 0, ob = 0;
    for (int i = 0; i < k - 1; i++) outer *= size[i];
    float *yp = y->data;
    for (long o = 0; o < outer; o++, yp += inner) {
        binary_row(op, a->data + oa, ia, b->data + ob, ib, yp, inner);
        for (int d = k - 2; d >= 0; d--) {
            oa += sa[d];
            ob += sb[d];
            if (++idx[d] < size[d]) break;
            oa -= sa[d] * size[d];
            ob -= sb[d] * size[d];
            idx[d] = 0;
        }
    }
}

static void execute(const node *nd, const tensor *const *in, tensor *y) {
    const tensor *x = in[0];
    size_t n = shape_count(&y->sh);
    switch (nd->op) {
        case OP_UNSQUEEZE: case OP_FLATTEN: case OP_IDENTITY:
            memcpy(y->data, x->data, n * sizeof(float));
            break;
        case OP_CONV:
            conv(x, in[1], nd->n_in == 3 ? in[2] : NULL, nd->attrs, y);
            break;
        case OP_SIGMOID:
            sigmoid(x->data, y->data, n);
            break;
        case OP_RELU:
            for (size_t i = 0; i < n; i++) y->data[i] = x->data[i] > 0 ? x->data[i] : 0;
            break;
        case OP_MUL: case OP_ADD:
            binary(nd->op, x, in[1], y);
            break;
        case OP_GLOBAL_AVERAGE_POOL: {
            size_t per = shape_count(&x->sh) / n;
            for (size_t i = 0; i < n; i++) {
                float s = 0;
                for (size_t j = 0; j < per; j++) s += x->data[i * per + j];
                y->data[i] = s / (float)per;
            }
            break;
        }
        case OP_SOFTMAX: {
            size_t len = (size_t)x->sh.dims[x->sh.ndim - 1];
            for (size_t r = 0; r < n / len; r++) {
                const float *xr = x->data + r * len;
                float *yr = y->data + r * len, top = xr[0], s = 0;
                for (size_t j = 1; j < len; j++) top = xr[j] > top ? xr[j] : top;
                for (size_t j = 0; j < len; j++) s += yr[j] = expf(xr[j] - top);
                for (size_t j = 0; j < len; j++) yr[j] /= s;
            }
            break;
        }
        case OP_GEMM: {
            int rows = x->sh.dims[0], k = x->sh.dims[1], m = y->sh.dims[1];
            const tensor *c = nd->n_in == 3 ? in[2] : NULL;
            size_t cn = c ? shape_count(&c->sh) : 0; // m values, or one for every column
            for (size_t i = 0; i < n; i++) y->data[i] = cn == 1 ? c->data[0] : cn ? c->data[i % m] : 0;
            gemm_acc(rows, m, k, x->data, in[1]->data, nd->attrs[0], y->data);
            break;
        }
        case OP_MATMUL: {
            int k = in[1]->sh.dims[0], m = in[1]->sh.dims[1];
            memset(y->data, 0, n * sizeof(float));
            gemm_acc((int)(n / m), m, k, x->data, in[1]->data, 0, y->data);
            break;
        }
    }
}

// ---------------------------------------------------------------------------------------
// Running

int mx_net_run(const mx_net *net, const float *input, int n, float *const *outputs) {
    if (!net || n < 0) return -1;
    if (n == 0) return 0;
    if (!input || !outputs) return -1;
    int rc = 0;
    tensor *vals = calloc((size_t)net->n_values, sizeof *vals);
    char *owned = calloc((size_t)net->n_values, 1);
    if (!vals || !owned) {
        rc = -3;
        goto done;
    }
    // Neither the input nor the constants are written to.
    vals[0] = (tensor){(float *)input, batched(&net->input, n)};
    for (int k = 0; k < net->n_consts; k++) vals[net->consts[k].id] = net->consts[k].t;
    for (int i = 0; i < net->n_nodes; i++) {
        const node *nd = &net->nodes[i];
        const tensor *in[3] = {NULL, NULL, NULL};
        const shape *ins[3] = {NULL, NULL, NULL};
        for (int j = 0; j < nd->n_in; j++) {
            in[j] = &vals[nd->in[j]];
            ins[j] = &in[j]->sh;
            if (!in[j]->data) {
                rc = -2;
                goto done;
            }
        }
        tensor *y = &vals[nd->out];
        size_t count;
        if (infer(nd, ins, &y->sh) || !(count = shape_count(&y->sh))) {
            rc = -2;
            goto done;
        }
        if (!(y->data = malloc(count * sizeof(float)))) {
            rc = -3;
            goto done;
        }
        owned[nd->out] = 1;
        execute(nd, in, y);
        // Free what nothing later reads.
        for (int j = 0; j <= nd->n_in; j++) {
            int v = j < nd->n_in ? nd->in[j] : nd->out;
            if (owned[v] && net->last_use[v] == i) {
                free(vals[v].data);
                vals[v].data = NULL;
                owned[v] = 0;
            }
        }
    }
    for (int o = 0; o < net->n_outputs; o++) {
        const tensor *t = &vals[net->outputs[o]];
        size_t count = (size_t)n * (size_t)net->output_sizes[o];
        if (!t->data || shape_count(&t->sh) != count || !outputs[o]) {
            rc = -2;
            goto done;
        }
        memcpy(outputs[o], t->data, count * sizeof(float));
    }
done:
    if (vals && owned)
        for (int v = 0; v < net->n_values; v++)
            if (owned[v]) free(vals[v].data);
    free(vals);
    free(owned);
    return rc;
}
