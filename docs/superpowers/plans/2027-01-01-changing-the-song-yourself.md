# Changing the song yourself: a smooth change in about a second

> For agentic workers: executed inline (superpowers:executing-plans), tests first. Steps use `- [ ]`.
> Not started. Each part waits for the owner's "start".

**Goal:** When you change the song (next, previous, another song in a list, lock screen, headphones), the old song
glides into the new one. No hard cut, no silence, and no longer than about a second.

**Architecture:** The old song plays on from what YouTube's player has loaded already: Musicx holds back the "stop" for
a moment and turns it down. So nothing has to be started, lined up or prepared, and it works for every way of
changing. Later, the first seconds of the next and previous song are kept ready, so the new one is there at once.

**Tech stack:** Objective-C (ARC), AVFoundation; the planning in plain C (`MusicModel/mx_change`), like the other changes.

**Spec:** the owner's request of 2027-01-01 and this page.

## Today

- Changing the song yourself is a hard cut. Musicx only mixes when a song ends by itself; a tap during such a mix stops it.
- The change at a song's end can't simply be reused: our player takes about 0.9 to 1.6 s to get in step with
  YouTube's before it may take the sound over. That's planned ahead at a song's end. After a tap it's far too late.

## What was measured first (2027-01-01)

| Question | Answer | So |
|---|---|---|
| How soon does YouTube start the next song once told to go on? (122 changes in the owner's logs) | Half the time within 0.5 s, 9 in 10 within 1.0 s, the slowest 4.6 s | About half a second has to be filled by the old song |
| Does the next song get a player of its own? (138 changes) | Always | The old one can play on beside it |
| How much of the old song is loaded already? | Usually 4 to 5 s, at least 3.4 s at a song's end | More than enough for a second |
| Is the beat known in the middle of a song? Only the first and last minute are listened to. (12 songs, 5 places each) | Yes: where the beat is clear, 47 of 48 places were within 0.011 s, the other 0.022 s, going by the better of the two ends. One song changes its speed halfway, so which end counts must be worked out | A change can land on the beat anywhere in a song |
| How long does it take to get a song's first seconds ourselves? (65 songs) | About 0.8 s for a whole minute | Only useful when done before the tap |

Logs don't show taps at all, so three things aren't known. Part 1 finds them out:
when exactly YouTube stops the old song (at the tap, or once the new one is there), with which calls, and
whether a change by hand also gets a new player.

## What others do

- **SimpMusic** (version of 2027-01-01): nothing. Its crossfade only runs near a song's end. Next, previous and a
  tapped song end a running crossfade and start the new song with a plain cut, on Android and on iPhone. What it does do is keep
  the coming songs loaded, so the cut is quick. That's the same idea as part 3. (Read only; no code taken.)
- **Apple Music**: its code names a "Soft Skip", probably this. What it does couldn't be read. Known from its
  other changes: fades keep the loudness even, and even a change without a mix has a 0.3 s tail.

## How it sounds

Time counts from the tap.

| | Next and previous, kept ready (part 3) | Any other song, or not ready yet (part 2) |
|---|---|---|
| At once | The old song starts to go down, so the tap is felt | The same |
| Then | The new song comes in on the old one's next beat, at most 0.5 s later. Without a clear beat: right away | The old song plays on quietly until YouTube starts the new one, usually about 0.5 s |
| Over | The old song is gone 0.3 to 0.5 s after that | The same |
| **All of it** | **about 0.5 to 1 s** | **about 1 s** |

- The new song starts at its first sound. Only silence is skipped, never music: you picked it, so you hear its start.
- The two together never sound louder than one song. A loud song after a quiet one comes in lower and is up within a second or two.
- Slow connection: the old song goes on getting quieter for at most 3 s, then it's over. No loop, no endless wait.
- No echo or other effect unless the owner picks it by ear: the same effect on every tap gets old fast.

## Ways it can go wrong

| What | What happens |
|---|---|
| Tapping next several times fast | Each tap replaces the one before. The song that is heard fades once; songs in between are never heard |
| Previous | Back to the song's start counts as a seek: short fade to the start. To the song before: as above |
| Changing while paused | No change sound; nothing may be heard from the old song |
| Pause or a phone call during the change | Both stop at once. The old song never comes back |
| Dragging the progress bar | Not a change; left as it is |
| A tap while two songs are being mixed | The one heard most is the old one; it fades out and the other stops |
| Music videos, podcasts, songs over 15 minutes | Left alone |
| Albums | Smooth too: you chose to leave the song. Songs following by themselves stay untouched |
| The queue's last song, a song that can't be played | The old song fades out instead of being cut |
| Casting to a TV or speaker | Left alone: the sound isn't made on the phone. AirPlay and Bluetooth work as usual |
| A skip ends up looking like a listened song | It still counts as a skip, as now. Tested |
| The screen | Shows the new song at once, as now. Nothing waits for the sound |
| YouTube's player waits for the stop that's held back | It's told "done" at once. If the new song starts later than without Musicx, holding back is switched off and the log says so |
| iOS before 14.5 | Part 2 works; part 3 needs the exact start it brings |
| "Smooth song changes" off | This is off too |

## Global constraints

- iOS 13 and later; never `@available`; no test-only code in the app.
- Never makes the new song start later than today. That is checked on the phone by the log.
- Any connection. Kept ready: about 5 s of two songs, roughly 0.2 MB a song change, in memory only.
- The log holds no ids, links or account details; song names only when "Learn from how I listen" is on.
- New sounds and new screens are shown to the owner first. Commits by ShadyArc, no trailers.

## Part 1: find out and choose by ear

- [ ] Test log: with milliseconds, each way of changing (button, lock screen, list, previous), every call to YouTube's
      players after it, when the old sound ends and the new one starts. At most 60 changes a log. Nothing else changes in the app.
- [ ] Samples from the owner's songs, left in the middle as with a real tap, with the real wait of 0.5 s:
      A a plain short fade, B on the beat, C the old one going dull as it fades (needs part 3's player), each for
      two beat songs, two calm songs and a loud one after a quiet one. And today's hard cut, to compare.
- [ ] The owner: one test build, about ten changes by hand in different ways, the log; and which samples are good.

## Part 2: every change you make is smooth

- [ ] `mx_change`: plan for a change by hand: how the old one goes down, when the new one may come in, the level, the 3 s limit. C tests first.
- [ ] The simulated phone learns a change by hand, the way part 1 showed it. Every row of the table above is a test that fails first.
- [ ] Hold back the stop of the old player and fade it; let the new one in. Uses what part 1 found.
- [ ] Settings > Song changes, and the ask box: "When you change the song": Smooth or Straight away. Picture first. In the backup.
- [ ] All checks, guide, push. Then the owner's log: is the start never later than before?

## Part 3: next and previous at once, on the beat

Only if part 2's half second is still felt.

- [ ] `MXFirstMinute` keeps the first 5 s of the next and previous song, in the quality that plays. Queue changes swap them.
- [ ] `MXOpening` plays that start right away; YouTube's player starts silently at the place ours has reached and takes over.
- [ ] Land on the old song's next beat: beat line for the middle of a song, from whichever end fits there.
- [ ] All checks, guide, push, log.
