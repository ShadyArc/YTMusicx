# Musicx: setup on first start, and a Your Library screen

Approved in conversation on 2026-12-09, with these changes from the owner:
match the current Musicx look, say plainly that the two steps are needed for
good results, and always show small bubbles in Musicx AI while a step is
missing.

## Why

Musicx AI gives clearly worse playlists unless two things are done, and most
people never find them in settings:

- **The library analyzed.** Without it, a playlist only looks up the likeliest
  songs while it's made (about 100 songs, 16 seconds), so mood, tempo, genre,
  era and language for every other song are guesses from its title.
- **An AI key.** Without one, requests are read by rules on the phone: loose,
  spoken-style sentences are often misread, and songs aren't described by an AI.

So the app should ask on first start, say these are needed for good results,
and keep small, always-visible reminders in Musicx AI until both are done. The
analysis should be worth watching: the full count, time left, and facts about
the library as it's analyzed.

## Goals

- First start: one welcome page with the two steps, each doable right there.
- Copy says the steps are needed for good results (true, see above), without
  claiming Musicx AI does nothing without them.
- A Your Library screen: "1,240 of 2,500 songs", a progress bar with percent,
  time left, the songs just analyzed, and live facts ("your sound so far").
- Once started, the analysis picks up again whenever the app is open, until
  every song is done (a switch in Musicx Settings turns that off).
- Musicx AI: small bubbles under the title while the library isn't analyzed,
  no key is added, or the key isn't working. Tapping one fixes it.
- Settings: the library row shows the whole count and opens Your Library.

## Non-goals / anti-goals

- No popups after the welcome. Reminders are small and stay in place.
- The welcome never blocks YouTube Music's own screens (sign-in and so on).
- No new services or data leaving the phone beyond what the analysis already
  does (Deezer, LRCLIB lookups).
- Not a carousel of pages: one page, both steps visible at once.

## Constraints

- Theos tweak, Objective-C/Logos, iOS 13+, no `@available` (link error).
- The Musicx look: `MXDreamBackgroundView` sky, `MXGlassView` panels,
  `MXGradientButton`, `MXGlassButton` capsules, `MXProgressBar`, rounded fonts,
  pastel gradient titles, `MXDream` colours. Dark only.
- The analysis stops when the app leaves the screen (existing behaviour).
- The library needs YouTube Music sign-in (the tweak reads it with the app's
  own authorization).

## Approaches considered

1. **Full-screen welcome page + Your Library screen + bubbles** (picked). Can't
   be missed, can do both steps in place, and the reminders stay small.
2. A plain alert at start: easy to dismiss without reading, can't hold the key
   steps or the progress.
3. Setup only inside Musicx AI: people who never open it never see it.

## Design

### Welcome (once)

- `MXWelcomeController`, full screen over YouTube Music, cross-dissolve.
- Shown once per install of this build (Musicx pref `welcomeShown`), when:
  YouTube Music has sent an authorized request (signed in, main UI up), a
  couple of seconds have passed, and nothing else is presented. Otherwise it
  tries again a little later; it gives up for this launch after a few tries.
- Layout, one scrolling page:
  - overline "✦  MUSICX AI", gradient title "Two steps for good playlists",
    subtitle: Musicx AI makes playlists from a vibe; these two steps are
    needed for good results, without them it can only guess.
  - Step card "Get to know your library": what it does and why, about how long
    with the app open; button Start; then live "Analyzing · 120 of 2,500" with
    a bar and "See what it's finding"; done: "✓ Every song analyzed".
  - Step card "Add a free AI key": why; how (aistudio.google.com, Get API key,
    copy); buttons "Get a free key" (opens the site) and "Paste key" (the
    existing Check and Save flow); done: "✓ Gemini key works · <model>".
  - Bottom: "Done" when both are done, else "Not now" with a line saying where
    to find these later.

### Your Library screen

- `MXLibraryViewController`, full screen, close button top left (like Musicx AI).
- Count "1,240 of 2,500 songs" (wraps, never cut), `MXProgressBar` with
  percent, status: analyzing with time left / paused (continues when the app
  is open) / done / not started; Start button when not running and not done.
- "Just analyzed": the last few songs with small facts (BPM, genre, year,
  language, mood), newest first.
- "Your sound so far" cards, from analyzed songs only: top genres with bars;
  decades; mood split (happy & upbeat, dark & intense, chill & warm, moody &
  mellow); tempo (average, fastest, slowest song); languages; explicit share,
  instrumentals; artists (how many, most songs).
- Updates live, at most about once a second.

### Analysis (YTMULibrary)

- Counts are known without running (saved copy + songs already analyzed), so
  bubbles and screens can show them at any time.
- Per-song callback from the lookups, for "Just analyzed".
- Time left from the rate of this run.
- Pref `analysisStarted` (set by Start, or any run); switch `autoAnalyze`
  (default on). When the app becomes active and both are set, the analysis
  starts again a few seconds later.
- Insights computed by a separate, testable `YTMULibraryInsights` from the
  songs' features.

### Musicx AI bubbles

- Under the subtitle, above the prompt: one small capsule per missing step,
  each with a coloured dot and a chevron:
  - library: "Library not analyzed · needed for good results" /
    "Analyzing your library · 49%" / "Library 49% analyzed · tap to continue";
  - key: "No AI key · needed for good results" / "AI key not working · tap to fix".
- Tap: library → Your Library; key → get-or-paste choice (or Settings when the
  key isn't working). Hidden when nothing is missing. The old "Getting to know
  your library" footer line goes (the bubble replaces it).

### Settings

- "Your library" section: a row "Your library" with the whole count or "Done",
  opening Your Library; a switch "Keep analyzing when the app is open".
- AI footer when no key: says a key is needed for good results.

## Left to the builder

- Exact copy within the above, spacing, animation details, bubble wording
  lengths on small phones, how many "Just analyzed" rows, retry timings.
- Genre names for display (merge Deezer's and the AI's names).
