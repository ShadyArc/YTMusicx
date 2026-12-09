// Runs the music model's networks (Discogs-EffNet and its heads, converted from MTG's
// ONNX files by tools/musicmodel/export_model.py into .mxn files). Plain C, checked
// against onnxruntime; on Apple platforms the matrix maths goes through Accelerate.
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mx_net mx_net;

// Reads a .mxn file's bytes (they can be freed afterwards). NULL when the bytes
// aren't a whole, valid .mxn file.
mx_net *mx_net_load(const void *bytes, size_t length);
void mx_net_free(mx_net *net);

int mx_net_input_size(const mx_net *net);         // floats per item
int mx_net_output_count(const mx_net *net);
int mx_net_output_size(const mx_net *net, int i); // floats per item

// Runs n items (n * input_size floats, item after item). outputs[i] receives
// n * output_size(i) floats. Returns 0, or a negative number on an error (out of
// memory, or a file whose shapes don't fit together). Safe to call from several
// threads at once on the same net.
int mx_net_run(const mx_net *net, const float *input, int n, float *const *outputs);

#ifdef __cplusplus
}
#endif
