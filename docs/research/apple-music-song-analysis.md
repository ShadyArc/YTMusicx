# How Apple Music describes a song, and how it decides two songs fit

Read from Apple's own code on iOS 27.3 (build 24C69, iPhone17,1), the same files as
[apple-music-transitions.md](apple-music-transitions.md): `_SonicKit_MusicKit` (the AutoMix
planner) in the dyld shared cache. Swift type layouts come from the type metadata
(`ipsw swift-dump`), numbers and rules from the disassembly. Nothing of Apple's is copied
into this repo: only field names, rules and numbers.

Evidence tags: **[type]** Swift type metadata, **[code]** read from the machine code (address
given), **[data]** bytes in the binary, **[log]** Apple's own log text, **[inferred]** my reading.

## 1. Where the analysis comes from

Apple's phone does **not** analyse the audio. It downloads the analysis from Apple Music's
catalog servers, per Apple song ID, and keeps a copy.

- [data] Request pieces: `/v1/catalog/`, `extend[audio-analysis]`, `fades,loudnessCurve`,
  `audio-analysis`, `flexml-analysis`.
- [type] `MediaAPI.Attributes` has the cases `audioAnalysis: AudioAnalysisAttributes` and
  `flexmlAnalysis: FlexmlAnalysisAttributes` next to `song`, `album` and the rest: they are
  catalog resources like any other.
- [data] The local cache: table `mapi_transition_info (transition_attributes, audio_analysis,
  flexml_analysis, genres)`, filled with `INSERT … ON CONFLICT DO UPDATE`.
- [code] The parsed form lives in a separate private framework, `MusicKitInternal`
  (`AudioAnalysis`, `AudioAnalysis.Tonality`, `.Tonic`, `.Mode`, `CompositeAttribute`), which the
  planner calls (e.g. 0x2c7a71400, 0x2c7a7a120).

So the values are Apple's server-side measurements. An app outside Apple can't compute them
the same way; it can only get them from Apple Music's catalog (that needs an Apple Music
developer token, and whether this private part is served to other apps is not known).

## 2. What is in it

[type] `MediaAPI.AudioAnalysisAttributes`:

| Field | Shape |
|---|---|
| acousticness, bpm, danceability, energy, melodicness, valence | `Analysis { beginning, ending, main, percentDeviation }` (Double each) |
| key | `Key { beginning, ending, main }`, each a String→String dictionary |
| loudness | `Loudness { beginning, ending, main }`, each a String→Double dictionary |
| loudnessCurve | `SampledValues { samplingFrequency, value: [Double] }` |
| beats | `Beats { barsInMilliseconds, beatsInMilliseconds }` |
| phrases | `[TimeRange { startInMilliseconds, endInMilliseconds }]` |
| vocalActivity | `[VocalActivity { startInMilliseconds, endInMilliseconds, strength, kind }]` |
| fades | `Fades { fadeIn, fadeOut: TimeRange }` |

[type] `MediaAPI.FlexmlAnalysisAttributes`: `arousal`, `valence`, `visualTempo` (sampled
curves), `entryPoints` / `exitPoints` (`PivotPoints { timeInSeconds, gainTimeInSeconds,
gainValue, fadeToBlack }`), `videoEvents` (`Event { timeInSeconds, score }`).

[type] The planner turns these into its own types (`TransitionPlanner.*`):

- `Tonality { tonic, mode }`; tonic is one of 12: A♭ A B♭ B C D♭ D E♭ E F G♭ G (in that enum
  order); mode is `major`, `minor` or `neutral`.
- `TonalityMap`, `AcousticnessMap`, `DanceabilityMap`, `MelodicnessMap`: `{ start?, main, end? }`.
- `Tempo` as `beatsPerMinute` or `beatDuration`; `TimeSignature { beatsPerBar }`.
- `SongStructure`: beat, downbeat, segment and section events, bars, sections, and a
  `BeatStabilityMap` (regions of steady time signature and tempo).
- `VocalActivityMap`: regions with `kind` (singing, speech, rapping) and `strength` (very low,
  low, medium, high, very high).
- `LoudnessMap`: loudness samples over song time.
- `GenreTree`: main genre, ancestors, descendants, "significant" genres.

## 3. When two songs fit together

### 3.1 Keys: a Camelot wheel

[code] `sub_2c7a6ff90` (0x2c7a6ff90) compares two tonalities and returns one of four answers:

| Answer | When |
|---|---|
| 0 identical | same tonic and same mode |
| 1 relative | one major, one minor, at the same place on the wheel (C major and A minor) |
| 2 neighbour | same mode, one step apart on the wheel, with the ends joined (C and G, C and F) |
| 3 incompatible | anything else, and any key whose mode is `neutral` (unless identical) |

[code] The wheel position comes from `sub_2c7a700a0`, which looks the key up in one of two
12-entry tables, [data] at 0x2de418bf0 (major) and 0x2de418bb8 (minor):

- major: C G D A E B F♯ D♭ A♭ E♭ B♭ F
- minor: Am Em Bm F♯m C♯m G♯m D♯m B♭m Fm Cm Gm Dm

Same index means relative keys (C and Am both at 0). [code] `sub_2c7a70134` says two positions
are neighbours when they differ by 1, or are 0 and 11.

[log] The planner uses the answer two ways: some styles need the keys to be **identical**
("Tonalities not identical"), others only **compatible**, meaning anything but answer 3
([code] 0x2c7a8ed84: `cmp w19, #3`). In both, a song pair that fails is still let through when
**melodicness is insignificant**.

### 3.2 Melodicness gate

[code] `sub_2c7a7d0fc`: a song's melodicness is insignificant when its `main` value is **below
0.25** (or above 1, an impossible value). Unknown counts as significant. [code] `sub_2c7a7cf14`
asks for both songs: insignificant if **either** song is. So: when one of the two songs has
little melody, the key doesn't matter.

### 3.3 Danceability and acousticness

[code] 0x2c7a7ceac: danceability is significant when `main` is **0.3 or more** (and at most 1);
unknown counts as significant. [data] 0.3 at 0x2c7b0d588.

[code] 0x2c7a7cb30: acousticness is significant when `main` is **0.85 or more**; unknown counts
as not significant. [data] 0.85 at 0x2c7b0d580.

[log] Beat-matched styles are "Not applicable" when danceability is insignificant or
acousticness significant: DJ-style mixing is kept for danceable, non-acoustic songs.

### 3.4 Tempo

[code] `sub_2c7a6638c` (0x2c7a6638c): both tempos are turned into beats per minute (60 / beat
length when stored as a beat length), the outgoing one scaled by ½, 1 or 2
(`TempoBinaryScaleFactor`, `TempoBinaryRatio` 1:2, 1:1, 2:1), and the two are compatible when
`|ln(a) − ln(b)|` is within a tolerance. [code] `sub_2c7a89190` passes the tolerance from
[data] 0x2c7b0df18: **0.16**, so tempos fit when they are within about 17% of each other, or
of double or half the other. (A 75.0 sits next to it at 0x2c7b0df20; its use was not traced.)

[type] The answer is `TempoRelationship.compatible(identical | similar, ratio)` or
`.incompatible`.

## 4. What this means for Musicx

| Apple's measure | What Musicx has |
|---|---|
| energy, valence, danceability, acousticness | the music model's moods (aggressive, party, relaxed, happy, sad, danceable, acoustic) |
| vocal activity | the model's "voice" head, lyrics lookup |
| bpm | Deezer's BPM (often missing) |
| loudness | Deezer's gain |
| genres | Deezer genres, the model's 400 Discogs styles |
| key, melodicness | **none until now**: measured from the preview since this change (see below) |
| beats, bars, phrases, fades, loudness curve | none (whole-song analysis; a preview is 30 s) |

What Musicx takes from this:

- **Apple's rules, as they are:** the Camelot answers and tables (3.1), the tempo ratio test
  with double and half time and the 0.16 tolerance (3.4), and "key doesn't matter when either
  song has little melody" (3.2). Used when ordering a playlist so songs next to each other fit.
- **Our own measurements in place of Apple's server values:** the key and how clearly the music
  sits in it, worked out from the preview the music model already listens to (chroma and the
  Krumhansl–Kessler key profiles). "Key clarity" stands in for melodicness, so its cut-off is
  ours, not Apple's 0.25.

### 4.1 How the playlist order uses it

`sequence:` in `YTMUPlaylistEngine.m` picks each next song by lowest cost. Tempo and key now
use the rules above in place of the old "BPM difference over 40":

| Pair | Cost |
|---|---|
| tempo within 0.16 (half and double speed count) | 0 to 0.3, growing with the gap |
| tempo outside 0.16 | 0.6 |
| tempo unknown on either side | 0 |
| same key | 0 |
| relative key, or one step round the wheel | 0.1 |
| either key unknown | 0.1 |
| any other key, with both keys clear (clarity ≥ 0.5) | 0.5 |
| any other key, with either key unclear | 0.1 (key doesn't matter, as in 3.2) |

Energy along the arc and "no artist twice in a row" are unchanged.

### 4.2 The key on the phone

`MusicModel/mx_key.c` works on the same 16 kHz preview the model hears: 4096-sample Hann frames
with a 2048 hop; spectral peaks within 40 dB of the frame's top, C3 to C8; one peak per
semitone, folded into 12 pitch classes; correlation against the Krumhansl–Kessler profiles.
Clarity = correlation × how far the quietest pitch class sits below the loudest (plain noise
about 0.2, clear chords 0.85 and up). It is saved with the song's labels as `k: [tonic, mode,
clarity]`; `[-1, -1, 0]` means "listened, no key to hear". Songs the model heard before this
change get their key on the next library analysis (up to 3 tries each), without being counted
as heard twice.

### 4.3 Not done, and not tested

- **Apple's own values** for a song would need the Apple Music API, which needs a developer
  token from a paid Apple Developer account. Whether `extend[audio-analysis]` is served to
  third-party tokens was not checked. Deezer already gives the ISRC to look a song up by.
- **Not tried on a phone:** how often the key is right on real songs (tested only on made-up
  chord progressions and noise), and the key top-up on a library that was already analysed.
- Danceability and acousticness gates (3.3) are not used: the model's own mood scores already
  drive matching, and Apple uses these for transitions, not for choosing songs.
