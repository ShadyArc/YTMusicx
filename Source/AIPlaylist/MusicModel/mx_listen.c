// See mx_listen.h.
#include "mx_listen.h"

#include <stdlib.h>
#include <string.h>

#define MAX_HEADS 32

static int nets_fit(const mx_net *effnet, const mx_net *heads) {
    if (!effnet || !heads || mx_net_input_size(effnet) != MX_PATCH * MX_BANDS || mx_net_output_count(effnet) != 2 ||
        mx_net_output_size(effnet, 0) != MX_STYLES || mx_net_output_size(effnet, 1) != MX_EMBED ||
        mx_net_input_size(heads) != MX_EMBED || mx_net_output_count(heads) > MAX_HEADS)
        return 0;
    int total = 0;
    for (int i = 0; i < mx_net_output_count(heads); i++) total += mx_net_output_size(heads, i);
    return total == MX_HEAD_FLOATS;
}

int mx_listen(const mx_net *effnet, const mx_net *heads, const float *pcm16k, int n, mx_result *out) {
    if (!out) return -1;
    memset(out, 0, sizeof *out);
    if (!nets_fit(effnet, heads)) return -1;
    if (n <= 0) return 1;
    if (!pcm16k) return -1;
    int frames = mx_frame_count(n), patches = mx_patch_count(frames);
    if (patches == 0) return 1;

    int rc = 0, n_heads = mx_net_output_count(heads);
    float *mel = malloc((size_t)frames * MX_BANDS * sizeof(float));
    float *batch = malloc((size_t)MX_BATCH * MX_PATCH * MX_BANDS * sizeof(float));
    float *act = malloc((size_t)MX_BATCH * MX_STYLES * sizeof(float));
    float *emb = malloc((size_t)MX_BATCH * MX_EMBED * sizeof(float));
    float *head_out = malloc((size_t)MX_BATCH * MX_HEAD_FLOATS * sizeof(float));
    if (!mel || !batch || !act || !emb || !head_out) {
        rc = -3;
        goto done;
    }
    if (mx_mel(pcm16k, n, mel, frames) != frames) {
        rc = -2;
        goto done;
    }
    // Head i writes its batch of outputs at head_out + MX_BATCH * (sizes of heads before i).
    float *houts[MAX_HEADS];
    for (int i = 0, off = 0; i < n_heads; off += mx_net_output_size(heads, i), i++) houts[i] = head_out + MX_BATCH * off;
    float *eouts[2] = {act, emb};

    for (int p0 = 0; p0 < patches; p0 += MX_BATCH) {
        int b = patches - p0 < MX_BATCH ? patches - p0 : MX_BATCH;
        for (int j = 0; j < b; j++)
            memcpy(batch + (size_t)j * MX_PATCH * MX_BANDS, mel + (size_t)(p0 + j) * MX_PATCH_HOP * MX_BANDS,
                   (size_t)MX_PATCH * MX_BANDS * sizeof(float));
        if (mx_net_run(effnet, batch, b, eouts) || mx_net_run(heads, emb, b, houts)) {
            rc = -2;
            goto done;
        }
        for (int j = 0; j < b; j++) {
            for (int k = 0; k < MX_STYLES; k++) out->styles[k] += act[j * MX_STYLES + k];
            for (int k = 0; k < MX_EMBED; k++) out->fingerprint[k] += emb[j * MX_EMBED + k];
            for (int i = 0, off = 0; i < n_heads; i++) {
                int size = mx_net_output_size(heads, i);
                for (int k = 0; k < size; k++) out->heads[off + k] += houts[i][j * size + k];
                off += size;
            }
        }
    }
    for (int k = 0; k < MX_STYLES; k++) out->styles[k] /= (float)patches;
    for (int k = 0; k < MX_HEAD_FLOATS; k++) out->heads[k] /= (float)patches;
    for (int k = 0; k < MX_EMBED; k++) out->fingerprint[k] /= (float)patches;
    out->patches = patches;
done:
    if (rc) memset(out, 0, sizeof *out);
    free(mel);
    free(batch);
    free(act);
    free(emb);
    free(head_out);
    return rc;
}
