# How Apple Music moves from one song to the next

Research for backlog item "song transitions" (task 45). Everything below comes
from Apple's own iOS code and data, not from Apple's support pages. Each finding
says how it is known and where, so it can be checked again.

## Where this comes from

- **Firmware:** iOS 27.3 (build 24C69) for iPhone 16 Pro (iPhone17,1), Apple's
  public restore image `iPhone17,1_27.3_24C69_Restore.ipsw`.
- **Code:** the dyld shared cache, from the SystemOS cryptex
  (`141-80797-109.dmg.aea`), read with blacktop's `ipsw` tool.
- **Data:** two files from the main system image, fetched with ranged reads:
  - `/System/Library/PrivateFrameworks/_SonicKit_MusicKit.framework/TransitionStyles.json`
    (293,033 bytes, sha256 `4f3ec260…aa46d83`)
  - `/System/Library/PrivateFrameworks/_SonicKit_MusicKit.framework/DSPGraph.dspg`
    (5,354 bytes, sha256 `c6908d88…f787bfb`)
- The files themselves are Apple's and are not copied into this repo. Only the
  rules and numbers are written down here, so we can build the same behaviour.

How each finding is known:

| Tag | Meaning |
|---|---|
| **[code]** | Read from disassembled machine code. The address is given. |
| **[type]** | From Swift type metadata (type, field and case names). |
| **[data]** | From Apple's style file or audio graph file. |
| **[log]** | From a log message in the code (the message names the rule). |
| **[inferred]** | Our reading. It fits the evidence but is not proven by it. |

Addresses are unslid dyld-shared-cache addresses for this exact build.

## The short version

1. **Consecutive tracks of one album play gapless and never overlap.** This is
   decided per pair of songs, not per queue: track *n* then track *n+1* of the
   same album and disc. That holds inside a playlist too. **[code]**
2. **Everything else may overlap**, unless either item is a video, a media
   clip, or a song in karaoke mode (Apple Music Sing). **[code]**
3. **Overlaps come in three kinds:**
   - Gapless, for the album case.
   - Crossfade: the old user setting, with a fixed length the user picks.
   - Smart ("AutoMix"), planned per song pair by a separate planner. **[type]**
4. The AutoMix planner picks one of 8 algorithms. When it lacks Apple's
   per-song analysis, it falls back to a **2.0 second Fallback Cross-Fade**.
   **[code]**
5. **Fade shapes come from a data file of 24 styles.** The basic crossfade is
   *constant power*: the sum of squared gains stays 1. **[data]**
6. **Overlap is done by AVPlayer itself**, through two private calls:
   - `AVPlayer.supportsAdvanceTimeForOverlappedPlayback`, which lets the player
     overlap two items.
   - `AVPlayerItem.advanceTimeForOverlappedPlayback`, which sets when the next
     item starts.

   Gain ramps use `AVAudioMix`. MediaToolbox knows only two ramp shapes, Linear
   and EqualPower. **[code] [type]**

## 1. Which kind of transition a pair of songs gets

All of this is in MediaPlaybackCore, category `MPAVItem (MFQueuePlayerItem)`.

### `-_isInContiguousAlbumWith:`, at `0x1d0e3d1ac` **[code]**

It returns YES only when all of these hold:

1. Both items are songs, `modelGenericObject.flattenedGenericObject.type == 1`
   (checks at `0x1d0e3d234` and `0x1d0e3d244`).
   - Otherwise it logs "Both items are not songs" (`0x1d120d859`) and returns NO.
2. The albums match:
   `[current.song.album.identifiers mpc_intersectsSet:next.song.album.identifiers ignoringModelKind:YES]`
   (call at `0x1d0e3d40c`).
3. The disc numbers are equal: `next.discNumber == current.discNumber`
   (`0x1d0e3d43c`).
4. The next track directly follows the current one:
   `next.trackNumber == current.trackNumber + 1` (`0x1d0e3d458`–`0x1d0e3d460`).

I resolved each selector stub to its name (for example, `0x1d801f980` →
`mpc_intersectsSet:ignoringModelKind:`).

### `-shouldPerformGaplessTransitionWith:`, at `0x1d0e3cfe4` **[code]**

```
return [self _isInContiguousAlbumWith:next] && self.gaplessParameters != nil
```

The gapless parameters are the encoder priming and padding (`GaplessParameters`:
durationInFrames, encodingDelayInFrames, encodingDrainInFrames,
lastPacketsResync, heuristicInfo). **[type]**

### `-shouldPerformOverlappingTransitionWith:`, at `0x1d0e3d030` **[code]**

```
if (!os_feature_enabled(MediaPlayer, cross_fade))        return NO;
if (self or next is MPCModelMediaClipAVItem)              return NO;   // class ref 0x1e1ad5830
if (self or next .isConfiguredForVocalAttenuation)        return NO;   // Apple Music Sing
if (self or next .isVideoContent)                         return NO;
return ![self _isInContiguousAlbumWith:next];
```

So the rule people describe as "albums played in order don't crossfade" is, in
the code, a test on **each pair of songs**.

### Other places transitions are switched off **[log]** (MediaPlaybackCore)

- "device does not support transitions"
- "shared listening does not support transitions" (SharePlay)
- "Player does not support transitions"
- "Cannot setup a transition with user set custom start/end times"
- "Skipping transition setup - a seek/jump is in flight"
- "Jump during an ongoing crossfade, cancelling" and "Jump in the new item,
  cancelling crossfade"

## 2. The plain crossfade ("Legacy Crossfade")

- **Settings:** three values are read from the queue or from user defaults:
  `transitionsEnabled`, `transitionStyle` (AutoMix or Crossfade) and
  `crossfadeDuration`. "TransitionStyle and CrossfadeDuration must always be
  from the same source." **[log]**
- **First run:** new installs move the style to AutoMix and leave transitions
  off ("First run, migrating default transition style to AutoMix (transitions
  remain off)"). **[log]**
- **Parameters:** `CrossFadeParameters` holds duration, startTime, endTime,
  startRate, endRate, startVolume, endVolume and overlapStart. A transition
  keeps separate `fadeOutParameters` and `fadeInParameters`. **[type]**
- **Song too short:** no crossfade if the song is shorter than the crossfade
  (`fcmp` at `0x1d10ad8c0`; log "Asset too short for cross-fade with duration"
  at `0x1d10ad9e0`; error case `crossFadeDurationExceedsItemDuration`).
  **[code] [type]**
- **Cold-start margin of 0.1 s:**
  - If playback starts within 0.1 s of where the overlap would begin, the
    crossfade is cancelled. The constant is loaded at `0x1d10ad1a0` from
    `0x1d11cdf08` and equals `0x3fb999999999999a`, which is 0.1.
  - A per-item value replaces it when one is present.
  - Log: "Effective start … within cold-start margin … of overlap start …,
    cancelling crossfade". **[code]**
- **Too late:** if the current time is already past the crossfade start, it is
  skipped (`timePastCrossFadeStart`). **[type] [log]**

## 3. AutoMix: the transition planner

Code: `_SonicKit_MusicKit` (Swift, with function names stripped). It uses
SonicKit, SonicFoundation and SonicAudioUnits.

### What it knows about each song **[type]**

It fetches Apple's own analysis from the Apple Music API
(`extend[audio-analysis]`, `flexml-analysis`) and caches it in SQLite table
`mapi_transition_info`. The analysis holds:

- **Tempo, beats and bars:** bpm, beats and bars in ms.
- **Fades:** fade-in and fade-out time ranges.
- **Key and loudness:** key and loudness at the beginning, ending and main part,
  plus a loudness curve.
- **Structure:** phrases, and vocal activity (kind, strength).
- **Descriptors:** acousticness, danceability, energy, melodicness, valence.
- **Silence and timing:** leading and trailing silence for stereo and spatial
  audio, and `supportsSmartTransitions`.

### The 8 algorithms (`Transition.Algorithm`) **[type]**

Beat-matched Dance, Beat-matched Hip-Hop, Beat-matched Pop, Beat-matched
Filtered Cross-Fade, Smart Cross-Fade, Dead-Air Removal, Soft Skip, Fallback
Cross-Fade.

What the user is told (`SmartTransitionProvided`): metadataMismatchCrossfade,
deadAirRemoval, smartCrossfade, beatMatchedCrossfade, beatMatchedHipHop,
beatMatchedDance, beatMatchedPop.

### Complexity levels, lowest first (`Transition.Complexity`) **[type] [log]**

`fallback` < `crossFade` < `crossFadeWithEffects` < `timeStretchedCrossFadeWithEffects`.
Some cases lower the allowed level:

- **Not subscription songs:** if neither item is an Apple Music subscription
  song (library uploads, purchases), only `fallback` is allowed.
- **Spatial audio without an edit list:** capped at `crossFadeWithEffects`.
- **Spatial timing not trusted:** only beat-matched or fallback transitions, or
  only fallback.
- **Timing problems** (`TimingAccuracy.SongIssues`): fewer complexities allowed,
  or none at all.
- **FlexML analysis has events after the song ends:** only non-beat-matched
  transitions.

### When a style is "not applicable" **[log]**

Genres not compatible (a `GenreFilter` with allow and deny lists over a genre
tree); tempos or time signatures not compatible; tonalities clash and the music
is melodic; acousticness significant; danceability insignificant; vocals would
clash; wrong placement (early-to-early or late-to-early).

### How it chooses **[log]**

1. Prefer beat-matched results.
2. Otherwise prefer non-beat-matched results.
3. Otherwise use fallback results.

Among the preferred results it takes a weighted random pick by score. The random
generator is seeded (`SeededRandomIndexGenerator` with a `DJB2HashCalculator`).
**[inferred]** The seed comes from the song pair, so the same pair gets the same
transition every time.

### Numbers found in the planner code **[code]**

| Rule | Value | Where |
|---|---|---|
| Fallback Cross-Fade length | **2.0 s** | `fmov d0,#2.0` / `fcmp` at `0x2c7a9b550`, again at `0x2c7a9b014`; logged value `0x4000000000000000` |
| A song counts as short below | **60 s** | `0x2c7a72328` (`0x404e000000000000`) |
| Longest transition for a short song | **2.0 s** | `0x2c7a724e0`, logged at `0x2c7a72534` |
| Song time that must stay free of fades (incoming + outgoing ≤ length − 30) | **30 s** | `fmov d0,#-30; fadd` at `0x2c7a723f8`; logged `0x403e000000000000` |
| Average loudness at or below this counts as insignificant | **−30** (dB) | `0x2c7a60ce4` |
| Outgoing loudness at or below this counts as insignificant | **−15** (dB) | `0x2c7a811cc` |
| Duration mismatch that counts as significant | **2.0 s** | `0x2c7a99644`, and `0x2c7a77078` for "High confidence: delta < 2.0" |

### Dead-Air Removal **[type] [log]**

It works from Apple's measured leading and trailing silence (per song, stereo
and spatial). The log names "Outgoing non-silent duration", "Non-silent start
time" and "duration excluding trailing silence". In other words, the outgoing
song ends where its sound ends and the next song starts where its sound starts.

## 4. The fade shapes (Apple's style file) **[data]**

Each style lists gain and effect ramps for the outgoing song and the incoming
song, placed on the transition as a fraction from 0 to 1, plus an offset in
seconds. The curves are `linear`, `logarithmic`, `ease-in-p` and `ease-out-p`,
with p = 0.5, 2 or 4. In the Swift types these appear as
`AutomationCurve.easedIn/easedOut(squareRoot|square|fourthPower)`.

The styles that need no beat analysis:

| ID | Name | Outgoing gain | Incoming gain |
|---|---|---|---|
| 0 | Gapless | 1 → 0 over the **last 0.3 s**, ease-in-0.5 | full volume from the start |
| 1 | constant-power cross-fade | 1 → 0 across the whole span, ease-in-0.5 | 0 → 1 across the whole span, ease-out-0.5 |
| 2 | constant-power long fade-out short fade-in | 1 → 0 across the whole span, ease-in-0.5 | 0 → 1 in the **last 25 %** only, ease-out-0.5 |
| 22 | splice | (no ramps: a straight cut) | |
| 3 | overlap | (no ramps: both play at full volume) | |
| 4 | Ease-in Ring-out | (lets the old song ring out) | 0 → 1 over the **first 2 s**, ease-out-0.5 |

The rest (5–20, 33, 44) are beat-matched DJ styles with time-stretching
(rate up to 2×), low-pass and high-pass sweeps, delay and reverb. Their audio
graph (`DSPGraph.dspg`, "SmartTransitions") runs: gain → RemixFX → filter →
high-pass → low-pass. From there one path goes to the mixer, and a send path
goes delay → reverb → high-pass → low-pass → mixer.

**[inferred] Curve formula:**

- `ease-out-p` means progress `t^p`.
- `ease-in-p` means progress `1 − (1 − t)^p`.

This is the only reading under which style 1 really is constant power: outgoing
√(1−t), incoming √t, so out² + in² = 1. Also, MediaToolbox's only non-linear
ramp is named `EqualPower` (`kFigPlaybackItemAudioCurveVolumeRampStyle_EqualPower`).

## 5. Not confirmed

- **Which style each algorithm uses.** For example, whether Fallback Cross-Fade
  uses style 1 or style 2. That list is built inside stripped Swift code through
  outlined helpers, and I could not read it out.
- **What Soft Skip does.** It is probably the transition used when you tap
  Next. Only its name was found.
- **The exact easing formula.** The reading above is inferred, not read from
  code.

## 6. What this means for YouTube Music

YouTube Music has no Apple analysis (beats, sections, loudness maps), so the
beat-matched styles are out of reach. These parts carry over as they are:

1. **The pair rule:**
   - Consecutive album tracks (same album, same disc, track + 1) get no overlap.
   - Videos get no overlap.
   - Everything else may overlap.
2. **Fallback Cross-Fade:** 2.0 s with constant-power (√) curves.
3. **Short songs and timing:**
   - Never crossfade a song shorter than the fade.
   - For songs under 60 s, cap the fade at 2 s.
   - Keep 30 s of every song free of fades.
   - Cancel the fade if playback starts within 0.1 s of the fade start, or after
     the user seeks or skips.
4. **Dead-Air Removal:** cut the outgoing song where its sound ends and start
   the next where its sound starts. Without Apple's measured silence, we must
   measure it ourselves. A sensible threshold is the planner's −30 dB
   "insignificant loudness".
5. **Gapless tail:** a 0.3 s equal-power fade at the very end. Apple uses it even
   in its gapless style, to hide clicks.

How this gets applied depends on how YouTube Music plays audio: AVPlayer,
AVSampleBufferAudioRenderer or its own engine. The probe build logs that; the
device test log will tell.

## 7. Built in Musicx: smooth song changes

The device log showed how YouTube Music 9.49 plays a song: its own player (`HAMPlayer`)
hands the compressed audio (opus at 48 kHz, sometimes AAC) to Apple's
`AVSampleBufferAudioRenderer`, one song at a time. There is no AVPlayer to overlap two
items the way Apple does, so the overlap is made another way.

**How it works** (`Source/Musicx/MXSmoothChanges.m`, hooks in `Source/SmoothChanges.x`,
rules in `Source/AIPlaylist/MusicModel/mx_fade.c`):

1. While a song plays, copies of the audio YouTube loads for its last 22 s are kept.
2. Once the end is loaded, the last 20 s are decoded and the end of the sound found:
   the last moment that is no more than 30 dB below the song's loud part (and above
   -60 dBFS). At most 12 s of silence is cut.
3. At the fade point (sound end minus the fade), YouTube is sent to the end of the song,
   so it goes on to the next one exactly as if the song had ended (repeat, autoplay and
   the end of the queue behave as usual). The moment its player stops, the kept ending
   carries on from that point on a renderer of our own.
4. The next song stays silent until its own sound starts (silence under -50 dBFS at its
   start is covered by the old ending), then the two cross-fade: old √(1 − t), new √t,
   over the fade length.

**Apple's rules kept:** the 2.0 s Fallback Cross-Fade with constant power; 30 s of every
song free of fades (so songs under 34 s get a shorter fade, under 31 s none); no fade
when playback started within 0.1 s of the fade point or after it; the fade stops at once
if you seek or skip during it; a song paused at the fade point waits. Videos (video
frames shown in the last 1.5 s) are left alone.

**Albums:** YouTube Music doesn't give track numbers here, so Apple's "same album, next
track" test is approximated: a queue started from an album playlist (`OLAK5uy_…`) is
left alone until the album title changes, and so is any song whose album is the same as
the song before it.

**Not tried on a phone yet.** Each step writes a line to the test log ("Smooth change:
…"): when YouTube left the song, how long the next song took to start, where its sound
began, and why a song was left alone. Things the log will settle:

- whether seeking to the end makes YouTube go on at once (if it takes longer than 1 s,
  nothing is changed for that song);
- the gap before the next song starts, which may call for starting the fade earlier;
- whether decoding opus works in the app, needed for the silence cut;
- whether YouTube sets the album title on the lock screen, which the album rule uses.

If anything goes wrong, YouTube's own volume is always restored within 15 s, and the
switch in Musicx Settings turns it all off.
