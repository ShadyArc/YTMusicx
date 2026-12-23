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
   "insignificant loudness". (Too eager in practice: it cut quiet outros you can
   still hear. Section 7 uses 45 dB below the loud part, kept between −62 and
   −50 dBFS.)
5. **Gapless tail:** a 0.3 s equal-power fade at the very end. Apple uses it even
   in its gapless style, to hide clicks.

How this gets applied depends on how YouTube Music plays audio: AVPlayer,
AVSampleBufferAudioRenderer or its own engine. The probe build logs that; the
device test log will tell.

## 7. Built in Musicx: smooth song changes

The device log showed how YouTube Music 9.49 plays a song: its own player (`HAMPlayer`)
hands the compressed audio (opus at 48 kHz, sometimes AAC) to Apple's
`AVSampleBufferAudioRenderer`, one song at a time. There is no AVPlayer to overlap two
prepared items the way Apple does, so the overlap is made another way: the old song's
ending moves to a player of our own, and YouTube goes on to the next song.

**The first version wasn't seamless** (it jumped and dipped). Reading its code against
Apple's showed four faults:

1. YouTube was told to go on while the old song could still be heard, and our player
   only started once YouTube's had stopped: a gap, a 20 ms repeat, and a plain jump when
   YouTube was slow.
2. The old song stayed at full volume until the next one turned up; if that was late,
   its ending ran out abruptly, then the next song faded in from silence.
3. A new player YouTube made for the next song wasn't muted until the fade began, so it
   could start loud, drop to nothing and fade back in.
4. The silence cut was too eager (30 dB below the loud part): it cut quiet outros you
   can hear, up to 12 s of them, which felt like jumping to the end.

**How it works now** (`Source/Musicx/MXSmoothChanges.m`, hooks in `Source/SmoothChanges.x`; the
plan and its sound in `Source/AIPlaylist/MusicModel/mx_change.c`, `mx_ending.c` and `mx_sweep.c`):

1. While a song plays, copies of the audio YouTube loads for its last 55 s are kept. From 50 s
   before the end YouTube's renderer says it has room for more (`isReadyForMoreMediaData`), so
   the whole ending is loaded early enough to be heard and mixed.
2. Once the end is loaded, its last 45 s are decoded. In the last 20 s the end of the sound is
   found, and in all of it the moment the music stops, if only an echo is left after it. The end
   of the sound is the last moment no more than 45 dB below the song's loud part, never louder than -50 dBFS
   (a soft outro stays) and never quieter than -62 dBFS. At most 12 s is cut.
3. **The next song is looked up** (`MXNextSong.m`), once a second in the last 50 s. YouTube Music
   has no documented way to ask, so the app's queue objects are searched for a list of songs with
   the playing one in it. Each place found is checked against what really came next, and only
   trusted while it's right. When the song is in a list more than once, the entry nearest to the
   one that played before is the playing one; that entry is followed when the list changes.
4. **The change is planned** from the beats of both songs, and worked out again until it begins:
   a mix, a short fade, beat to beat over an echo, or only a cut when nothing but silence is left. What they sound like was
   picked by ear (`docs/superpowers/plans/musicx-backlog.md`, section 12).
5. **In step, then swapped.** Our player (`MXEnding.m`) starts on the old song's ending, silent,
   timed so that its first buffer plays the moment YouTube's clock reaches it
   (`setRate:time:atHostTime:` against YouTube's timebase, iOS 14.5 and later). Both clocks are
   read at one host time; if they're more than 10 ms apart it starts again a little later, moved
   by how far off it was (3 tries in all; on the last, up to 30 ms apart still goes ahead). Then
   the sound moves across over 0.1 s. Both play the same sound in step, so their gains add up and
   the moment can't be heard.
6. **YouTube is told to go on**, by a seek to the end of the song on its silent player, so it goes
   on exactly as if the song had ended (repeat, autoplay and the end of the queue behave as usual).
   That happens as early as YouTube needs: by the time it took lately (the middle of the last 7
   changes, plus 0.2 s, between 0.4 and 4 s; 1.5 s until there are any), and 1.2 s to spare.
7. **The next song's start is held** until the exact moment that puts its beat where the plan says.
   When its part begins further in than 3 s, it's sought there first. While that loads, YouTube
   already gives the time it's going to, so its time says nothing until sound is there. If it
   isn't ready in time, the
   change moves on by whole bars or beats while the old song plays on; that's decided before the old
   song's sound is made, 0.4 s ahead, so nothing ever has to be taken back.
8. **When things aren't as planned:** another song than expected gets a short fade into that one; a
   seek that doesn't work makes the song start from its first bar; and if YouTube doesn't let its
   start be held, the change is made to fit the moment it started by itself.
9. Pausing during the change pauses both songs, and they go on exactly as far apart as they were.
   Headphones plugged in or out make a player drop what it had: the old song's sound is made again
   from there.

**In a simulated phone** (YouTube's player, its slowness and its quirks as the logs showed them),
two of the pairs picked by ear were played through all of this. What came out matches the samples:
the same level in every second and 0.0 ms apart. The first ten mixes on a phone each landed within
0.1 ms of their moment. Beat to beat over an echo has been on a phone three times: two landed within
0.1 ms, one came in a second late (a start that hadn't taken effect yet looked like a pause; fixed since).

What follows is how it got here; the fades in it are replaced by the mix and the short fade.

**The fade isn't Apple's, on purpose.** Two phone logs and four samples led here:

- Apple's curve, √(1 − t) and √t over 2 s, felt like a jump: the new song is at -10 dB
  after 0.2 s, and the old one falls from -10 dB to nothing in its last 0.2 s. So the fades
  are slow at both ends: the point t moves as 3t² − 2t³ along a quarter circle.
- With that curve as a 6 s constant-power cross-fade, the jump was gone but it sounded
  messy. The log showed it running as planned (6 of 6). The cause was the overlap itself:
  both songs above -20 dB for 4.2 s, above -10 dB for 2.5 s. Apple can overlap songs like
  that because it matches their beats and keys first; YouTube Music has no such data.
- No overlap at all left a silence (-18 dB). In the version picked by ear, the old song sinks
  over 4 s and the new one starts 1.75 s later: they cross at -10.5 dB each, the dip is
  7.5 dB, and both are above -20 dB for 1 s.
- On a song that fades out by itself, that would still leave 2 to 7 s near silence, so there
  its fade ends earlier (point 6). By calculation, a fade-out of 4 to 9 dB a second then
  dips to -17 to -12 dB, for about a second at most.
- YouTube's player normally holds only about 4.7 s of audio ahead. In the last 25 s of a song (50 by now)
  its renderer says it has room for more until the ending is loaded
  (`isReadyForMoreMediaData`). The second log confirms YouTube then loads it early: all of it
  8 to 25 s before the end.
- The end of the sound was measured with the last second not loaded yet, so up to a
  second of music could count as silence. It's now measured again when more comes.
- The listening log is told that a song left early ended by itself, so it isn't taken for
  a skip or for you scrubbing.

**Apple's rules kept:** no change when playback started right at the end of the sound; the change
stops at once if you seek or skip during it; a song paused at that point waits. Songs under a
minute are never mixed. Videos (video frames shown in the last 1.5 s) are left alone. When only
silence is left at the end, the song is skipped past with no fade, like Dead-Air Removal.

**Albums:** YouTube Music doesn't give track numbers here, so Apple's "same album, next
track" test is approximated: a queue started from an album playlist (`OLAK5uy_…`) is
left alone until the album title changes, and so is any song whose album is the same as
the song before it.

**The quiet overlap was still too much on a phone.** The next song came in up to 0.9 s from
where it was planned, almost half a beat off in the pair that was tried, with both basses
playing. A beat-matched mix replaces it (`docs/superpowers/plans/musicx-backlog.md`,
section 12). Its first step was tried on a phone (below), and put right after it:

- **YouTube's start is held.** The next song is asked for 0.4 s sooner than it needs. When
  YouTube starts its player, the start is set to an exact moment instead
  (`setRate:time:atHostTime:`), so the song's sound begins right when it's due. It's held
  1.5 s at most. YouTube has only 1 s of the song loaded then, so where its sound begins is
  found a moment later, and the start is moved to fit while it's still ahead. If YouTube
  stops the player by itself meanwhile (it starts it again within half a second), nothing is
  held until the app starts again; if you paused, what was left of the wait is kept.
- **The next song's bass is held back while it rises.** YouTube's own sound can only be made
  louder or quieter. So its first seconds are decoded and filtered (24 dB per octave, from
  1,600 down to 25 Hz over the rise), and play on a player of our own, in step with
  YouTube's silent one. Two seconds after the rise the filter has blended out and both sound
  the same, so the sound moves back to YouTube's over 0.1 s. If anything goes wrong, it
  moves back at once and the change goes on as before.
- **After a pause both songs go on exactly as they were.** Our players start again timed
  against YouTube's clock, are checked, and set right if they're more than 10 ms off for
  0.1 s (3 tries, then up to 30 ms is good enough). A pause doesn't count towards the
  longest a change may take (20 s); paused for over 5 minutes, the change ends.
- Both need iOS 14.5. In a simulated player the next song's sound lands on its moment, and the
  quieter of the two basses is always at least 31 dB down (9 before).

**What the phone log of that first step showed** (four changes):

- Holding works: YouTube started the next song 0.9 to 1.0 s early every time, was held, and
  never objected. Our player took the sound over and gave it back 0.0 ms apart.
- The sound was still 243 to 303 ms late. YouTube starts a song with 1.0 s of it loaded, but
  where its sound begins was only measured at 2.5 s, so the song's own quiet start wasn't
  counted. The measurement was ready about 60 ms after YouTube's start, long before the held
  start came. Now the start is moved then.
- While a start is held, a player's `currentTime` stands still at the start instead of
  counting up to it. So the fade was planned about half a second early and the bass came back
  late. The clock is now worked out from the player's timebase, which does count.
- In two of the four, our players didn't fit YouTube's any more part-way through (21 ms apart
  in one; the other ended without a word). Both look like a pause, after which nothing was
  lined up again; the log didn't record pauses. It does now, and says so when YouTube changes
  its player.
- The fixes pass in the simulated player, changed to behave like that phone.

**The next phone log** (six changes, iOS 26, YouTube Music 9.49) confirmed them: every next song
landed 0.0 ms from its moment, every bass was handed back 0.0 ms apart, and after a pause both
songs were in place. Once our player couldn't be started in step, so that song came in without
its bass held back; why isn't known. Going back to the song before wasn't seen as a skip, so the
change ran on; fixed since.

**Finding the beats** (`MXBeatListener`, `MusicModel/mx_beats.h`). The buffers YouTube loads are
copied as they pass, for a song's first and last 59.5 s only, decoded, brought to 22,050 Hz mono
and run through Beat This! on the phone. What is kept per song and end (`MXBeatStore`): the beat
line (one exact time and the tempo), how steady it is, the first and last bar, where the song
gets loud, and where its music ends. No audio is kept.

- The phone's players start each song at -0.0 s, so a buffer's time is the time in the song. Songs
  where that isn't so are left alone, and the log says it.
- The network's beats slide by about 40 ms where the drums stop, which bent the line at the end
  of two songs while they still looked steady. The line now follows clear drum hits in stretches
  of 5 s, and `tight` says how well those agree: under 0.7 the line shouldn't be used.
- At least 30 s of a start or an ending is needed when it's heard as it plays. More of it heard
  later replaces it.
- A next song that never played here is heard from a downloaded copy of its first minute
  (`MXFirstMinute`): 20 s of it go through the network, and all of it when those don't settle the
  line or the bar (`mx_song_start_find`). YouTube's player is asked for the copy the way it runs
  in visionOS's browser, without the account: of the ways that need no token, the only one with
  opus, by [yt-dlp's guide](https://github.com/yt-dlp/yt-dlp/wiki/PO-Token-Guide) of July 2026. The
  audio is the opus YouTube's own player plays, so its times are the same; it isn't used when
  the player plays AAC.
- An AAC copy of a song can start 23 to 48 ms later than the opus one, so the format is kept too.

Each change writes lines to the test log ("Smooth change: …"). The log names the songs (title and
artist, from "Now playing: …" on, known from the library or the lock screen) unless "Learn from how I listen" is off; it holds no ids. Each
new build starts a new log; when one gets too long, its oldest lines go:

- the plan: a mix, a short fade and why not a mix, or beat to beat and where the old beat stops; where in the song, where it lands, how far
  into the next song, when YouTube is told, the silence cut, how far ahead YouTube had loaded, and
  how long before the end all of it was;
- how far apart the two players were when they were checked, and on which try;
- which place in the queue named the next song, and whether it was right; when the playing song is
  in there more than once, where, which one it was taken for, and the numbers the queue's objects
  hold (one may be the app's own place in it);
- how the next song came in: how YouTube started it and how long that took, whether it was sought
  into, how long its start was held, on the same player or a new one, and where its sound starts;
- how many milliseconds from its moment it landed;
- in a mix, when our player took the next song over and gave it back, how far apart the two were,
  how the decoding went, or why the bass wasn't held back;
- after a pause: how long it was, and how far both songs are from their place;
- why a song was left alone, or why a change stopped;
- when another song is put next, or the next one is heard in the meantime: the new plan;
- for each start or ending listened to ("Beats: …"): the tempo, the bar, how sure it is, how
  long decoding and finding took, and how far off a quick listen before it was;
- for each first minute asked for ("First minute: …"): how long it took and its size, or why
  YouTube didn't give it.

What the log settled: the two players line up (timed start); YouTube takes about 1 to
1.6 s to go on, mostly on a new player; and it loads the ending early when asked. If the players can't be lined up, the song ends by itself as it would without
Musicx: no jump, no fade. YouTube's own volume is always restored within 45 s, and the
switch in Your Musicx (Settings) turns it all off.
