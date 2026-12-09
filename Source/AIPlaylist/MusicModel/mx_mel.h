// The sound picture the music model listens to: the same log-compressed mel bands as
// Essentia's TensorflowInputMusiCNN (checked against it to within 1e-4).
// Plain C, so it runs and is tested on any machine.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

#define MX_SAMPLE_RATE 16000
#define MX_FRAME 512       // samples per frame
#define MX_HOP 256         // samples between frames
#define MX_BANDS 96        // mel bands per frame
#define MX_PATCH 128       // frames the model looks at at once (about 2 s)
#define MX_PATCH_HOP 62    // frames between patches (about 1 s)

// Frames for n samples of 16 kHz mono: ceil(n / 256) + 1, the first one centered on
// the first sample (as Essentia's FrameCutter). 0 when n <= 0.
int mx_frame_count(int n_samples);

// 128-frame patches every 62 frames; a partial last patch is dropped.
int mx_patch_count(int n_frames);

// Writes min(mx_frame_count(n), max_frames) frames of MX_BANDS values each (frame
// after frame) to out and returns how many. pcm is 16 kHz mono.
int mx_mel(const float *pcm, int n_samples, float *out, int max_frames);

#ifdef __cplusplus
}
#endif
