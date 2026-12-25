// Reads what a request feels like: a small language model (gte-small, Alibaba DAMO Academy,
// MIT license) turns words into 384 numbers, and small readers on top say what they mean.
// Built by tools/wordmodel/export_words.py. Plain C, checked against the original model.
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MX_WORDS_MOST 64 // word pieces read of a text, its begin and end marks included

typedef struct mx_words mx_words;

// The bytes of words.mxw, which have to stay where they are (map the file) until it's freed.
// NULL when they aren't a whole, valid file.
mx_words *mx_words_load(const void *bytes, size_t length);
void mx_words_free(mx_words *words);

int mx_words_dim(const mx_words *words);

// The text's word pieces (lowercase it and take its accents off first). Returns how many.
int mx_words_tokens(const mx_words *words, const char *utf8, int *ids, int max);

// The text as mx_words_dim numbers, of length 1. 0, or negative when out of memory. About 25
// million sums a word piece; safe to call from several threads at once.
int mx_words_embed(const mx_words *words, const char *utf8, float *out);

// What reader `head` says of those numbers: mx_words_outputs values (0: no such reader).
int mx_words_outputs(const mx_words *words, int head);
void mx_words_read(const mx_words *words, int head, const float *embedding, float *out);

#ifdef __cplusplus
}
#endif
