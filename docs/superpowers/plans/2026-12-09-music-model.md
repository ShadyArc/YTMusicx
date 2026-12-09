# Music model on the phone: implementation plan

> For agentic workers: executed inline (superpowers:executing-plans). Steps use `- [ ]`.

**Goal:** Listen to each song's 30-second Deezer preview on the phone with MTG's
Discogs-EffNet and its add-on heads, keep sound labels and a sound fingerprint for
every song, and use them when matching requests.

**Architecture:** Two small portable C parts (the mel front-end and a network
runner), checked on Linux against Essentia and onnxruntime, so the phone runs
exactly what was tested. Objective-C glue decodes previews, downloads them on
Wi-Fi, stores the results with the song's other details and feeds them to the
playlist engine.

**Tech stack:** C99, Objective-C (ARC), Accelerate (BLAS, vForce) and AVFoundation
on iOS; Python with Essentia 2.1-beta6, onnx and onnxruntime for the reference
outputs and the model export.

**Spec:** `docs/superpowers/plans/musicx-backlog.md` §6a, with §6.1 (the right
song first) and §7 (most-played first). The owner said: "go ahead with this.
download thing is fine".

## Global constraints

- iOS 13 and later; never `@available`; ARC in `.m` files; C files build on Linux too.
- The model is CC BY-NC-SA 4.0 (MTG, Universitat Pompeu Fabra): credit it in the
  bundle and the README; the converted files keep that license.
- Previews are downloaded on Wi-Fi only (no cellular, no Low Data Mode) and deleted
  right after they're analyzed.
- Saved song details keep loading: no `kFeatureVersion` bump, new keys are optional.
- Commits by ShadyArc, no trailers; push to main and the work branch.

## Verified facts (Essentia 2.1-beta6, checked here)

- Audio: 16 kHz mono. Frames: `ceil(n/256) + 1` for n > 0; frame i covers samples
  `[256i − 256, 256i + 256)`, zero outside the clip.
- Per frame: symmetric Hann `0.5 − 0.5·cos(2πk/511)`, 512-point FFT, power
  spectrum, Slaney mel, 96 bands from 0 to 8000 Hz with unit-area triangles (an exact
  502-weight table generated from Essentia), then `log10(1 + 10000·x)`. Matches
  Essentia's TensorflowInputMusiCNN to within 5e-7.
- Patches: 128 frames every 62 frames, a partial last patch is dropped. 30 s gives
  1,876 frames and 29 patches.
- `discogs-effnet-bsdynamic-1.onnx`: input `[n,128,96]`, outputs `activations [n,400]`
  (sigmoid, the Discogs styles) and `embeddings [n,1280]`. Ops: Unsqueeze, Conv
  (groups, 3×3 and 5×5, strides 1 and 2, symmetric pads), Sigmoid, Mul (also
  `[n,c,1,1]` times `[n,c,h,w]`), GlobalAveragePool, Add, Flatten, Gemm (transB),
  Identity. 4.5M parameters.
- Heads (ONNX): MatMul, Add, Relu, MatMul, Add, then Softmax, Sigmoid or nothing; input
  `[n,1280]`.
- Heads used, with their reported scores: happy 0.87, sad 0.90, relaxed 0.91,
  aggressive 0.98, party 0.93, acoustic 0.95, electronic 0.93, danceable 0.97, voice
  0.96, female/male 0.86, engagement (r 0.73), approachability (r 0.85),
  mood/theme 56 tags (ROC-AUC 0.76), instruments 40 tags (ROC-AUC 0.78); styles
  from the network itself (ROC-AUC 0.95).

## Rulings

- R1. The network runs in our own C code, not Core ML: Core ML can't run on this
  Linux machine, so a converted model couldn't be checked before it reaches the
  phone, while the C runner is compared with onnxruntime here. It also runs on iOS 13.
  BLAS and vForce from Accelerate do the heavy maths on the phone.
- R2. The model ships inside the tweak's bundle as 16-bit weights (about 14 MB),
  so there's no download on first use.
- R3. Full 30-second previews (the owner is fine with the data); Wi-Fi only; a
  "Listen to songs" switch in settings, on by default.
- R4. Heads run on every patch and the outputs are averaged (Essentia's usual way).
  The fingerprint is the average embedding, L2-normalized and stored as 8-bit (1,280
  bytes a song).
- R5. Gemini listening is dropped: the model covers the sound.
- R6. Library listening is done most-played first; songs found while a playlist is
  being made are listened to only when shortlisted, inside the existing time limit.
- R7. Sound labels are soft weights in the score, never hard filters, except that
  voice/instrumental and singer gender fill in when the lyrics and MusicBrainz
  lookups found nothing.

## Review focus

1. A song whose preview can't be had (no preview, expired link, not audio, decode
   error) gets no sound labels after 3 tries and never holds up its other lookups.
2. On cellular or Low Data Mode nothing is downloaded; listening carries on later on Wi-Fi.
3. A clip under 2 seconds (fewer than 128 frames) gives no patches: done, no labels, no crash.
4. Song details saved by earlier builds still load, and saving keeps every old key.
5. Memory: patches go through the network 8 at a time; the model is freed when the
   listening stops.

---

### Task 1: Mel front-end in C

**Files:** create `Source/AIPlaylist/MusicModel/mx_mel.h`, `mx_mel.c`, generated
`mx_mel_table.h`; create `tools/musicmodel/export_model.py` (table part); tests
in the scratchpad (`mtest/`).

**Interfaces (produces):**
```c
int mx_frame_count(int n_samples);               // ceil(n/256)+1, 0 for n <= 0
int mx_patch_count(int n_frames);                // 0 when n_frames < 128
int mx_mel(const float *pcm, int n, float *out, int max_frames); // frames x 96, returns frames written
```

- [ ] Write `mel_test.c`: compares `mx_mel` with Essentia's frames (FrameCutter +
  TensorflowInputMusiCNN) on noise, tones, silence, clips of 1, 255, 257, 16000 and
  480000 samples; max abs difference < 1e-4; checks frame and patch counts. Run: fails
  (no `mx_mel.c`).
- [ ] Implement (radix-2 FFT, table from the generator); run: passes.
- [ ] Commit.

### Task 2: Model export and C runner

**Files:** `tools/musicmodel/export_model.py` (ONNX to `.mxn`); create
`Source/AIPlaylist/MusicModel/mx_net.h`, `mx_net.c`; bundle files under
`layout/Library/Application Support/YTMusicUltimate.bundle/MusicModel/`:
`effnet.mxn`, `heads.mxn`, `labels.json`, `LICENSE.txt`.

**Interfaces (produces):**
```c
typedef struct mx_net mx_net;
mx_net *mx_net_load(const void *bytes, size_t len);        // NULL on a bad file
void mx_net_free(mx_net *net);
int mx_net_input_size(const mx_net *net);                  // floats per item
int mx_net_output_count(const mx_net *net);
int mx_net_output_size(const mx_net *net, int i);          // floats per item
int mx_net_run(mx_net *net, const float *in, int n, float *const *outs); // 0 = ok
```
`.mxn` format: magic `MXN1`, little-endian u32 header (values, nodes, input, outputs),
nodes (op, inputs, output, 10 int attributes), then constants (value id, f16/f32,
rank, dims, data). `heads.mxn` holds all heads as one program with one output each;
`labels.json` names the outputs, their classes and which class is the positive one.

- [ ] Write `net_test.c`: random inputs through `effnet.mxn` and `heads.mxn`, compared
  with onnxruntime on the original ONNX files (same weights rounded to 16-bit, so
  the reference uses the rounded weights too); max abs difference < 2e-3 on
  activations and heads, cosine > 0.9999 on embeddings; a truncated file loads as NULL.
  Run: fails.
- [ ] Implement exporter and runner; run: passes. Commit.

### Task 3: Sound labels end to end in C

**Files:** `Source/AIPlaylist/MusicModel/mx_listen.h`, `mx_listen.c`.

**Interfaces (produces):**
```c
typedef struct { int patches; float styles[400]; float heads[MX_HEAD_FLOATS]; float fingerprint[1280]; } mx_result;
int mx_listen(mx_net *effnet, mx_net *heads, const float *pcm16k, int n, mx_result *out); // 0 ok, 1 too short, <0 error
```
- [ ] Test: 10 s of generated audio through `mx_listen` against the Python reference
  pipeline (Essentia features, onnxruntime, averaged); short clip returns 1. Run: fails.
- [ ] Implement (8 patches at a time); run: passes. Commit.

### Task 4: Labels in Objective-C, stored with the song

**Files:** create `Source/AIPlaylist/YTMUSoundLabels.h/.m` (pure Foundation: the
labels object, its dictionary form, mood targets and scores); create
`Source/AIPlaylist/YTMUSoundModel.h/.m` (bundle loading, MP3 decode, resample,
`mx_listen`); modify `YTMUSongFeatures.h/.m` (`sound` property, saved under `snd`).

**Interfaces (produces):**
```objc
@interface YTMUSoundLabels : NSObject
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *moods; // happy sad relaxed aggressive party acoustic electronic danceable voice female engagement approachability
@property (nonatomic, copy) NSArray<NSString *> *styles;      // top 5 Discogs styles, best first
@property (nonatomic, copy) NSArray<NSNumber *> *styleScores;
@property (nonatomic, copy) NSData *themes;                   // 56 bytes, 0-255
@property (nonatomic, copy) NSData *instruments;              // 40 bytes, 0-255
@property (nonatomic, copy) NSData *fingerprint;              // 1280 int8, L2-normalized x127
- (NSDictionary *)dictionaryValue; + (instancetype)labelsWithDictionary:(NSDictionary *)d;
- (double)theme:(NSString *)name;                             // 0-1, -1 unknown name
- (double)similarityTo:(YTMUSoundLabels *)other;              // fingerprint cosine
@end
@interface YTMUSoundModel : NSObject
+ (instancetype)shared; - (BOOL)isAvailable;
- (YTMUSoundLabels *)labelsForAudioFile:(NSURL *)url;         // nil when undecodable or too short
- (void)unload;
@end
```
- [ ] GNUstep tests: dictionary round trip; old saved songs without `snd` load;
  `theme:` by name. Run: fails; implement; passes. iOS compile check of
  `YTMUSoundModel.m`. Commit.

### Task 5: The right song on Deezer

**Files:** modify `YTMUInnerTube.h/.m` (track `duration` from "3:45" texts, saved as
`dur`), `YTMUSongFeatures.h/.m` (`+pickDeezerHit:title:artist:duration:`, keep
`duration`, `previewURL` (not saved), `rank`, `isrc`).

- [ ] Engine-suite tests for the pick: exact title beats prefix; a live/remix/sped-up
  version is refused unless asked; a length off by more than max(10 s, 8%) is refused;
  no length known keeps today's behavior. Run: fails; implement; passes. Commit.

### Task 6: Listening during the analysis

**Files:** modify `YTMUSongFeatures.h/.m` (`YTMULookupSound`, `soundDone`,
`soundTries`, Wi-Fi-only download, at most 2 at once), `YTMULibrary.h/.m`
(most-played order, `listenedCount`), `MXPrefs.h` (`MXListenKey`),
`YTMUPlaylistEngine.m` (`lookupsNeeded` adds sound for shortlisted songs).

- [ ] Engine-suite tests: most-played ordering (listens, then history plays, then
  liked); `NeedsLookup` with sound; 3 failed tries end the retries. Run: fails;
  implement; passes; iOS compile check. Commit.

### Task 7: Matching with the sound

**Files:** modify `YTMUSoundLabels.m` (mood targets table), `YTMUSongFeatures.m`
(energy and valence from the labels), `YTMUPlaylistEngine.m` (sound score, styles in
genre matching, vocals fallback, "sounds like" seeds).

- [ ] Engine-suite tests: a sad request ranks a sad-sounding song over a happy one
  with the same text; "chill" prefers relaxed over aggressive; "lofi" matches a song
  whose top style is lo-fi; "songs like X" prefers the closest fingerprint; a song
  with no labels scores as before. Run: fails; implement; passes. Commit.

### Task 8: Screens and wording

**Files:** modify `MXSettingsController.m` (the switch and its note),
`MXLibraryViewController.m` (listening line, a YOUR SOUND card), `YTMULibraryInsights`
(sound rows), `README.md` (credit and a short explanation).

- [ ] Insights tests for the sound rows; run: fails; implement; passes; iOS compile
  checks; README. Commit.

### Task 9: Check and ship

- [ ] Full Linux suites, C tests, iOS compile checks of every touched file, a
  whole-change self-review, fixes with tests, commit, push to main and the work branch.
