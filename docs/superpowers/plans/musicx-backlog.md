# Musicx backlog: planned, not built yet

Ideas agreed with the owner, kept here until they're picked to be built. Each one
gets its own design and plan before any code.

## 1. Choose exactly where songs come from (agreed)

Today the studio has one picker: Liked / History / Both / Everywhere, and
Everywhere always mixes in your liked songs and history too.

Instead, three separate choices that can be combined, at least one on:

- **♥ Liked**: your liked songs
- **↺ History**: songs you've played
- **✦ New songs**: songs from outside your liked songs and history (all of YouTube Music)

So: only Liked, only History, only New, Liked + History, Liked + New, History + New, or all three.

- When creating a playlist the choice is clearly shown and easy to change
  (three toggle chips, each with a short caption that says what the mix will be,
  e.g. "Only new songs, none you've heard" or "Your liked songs plus about 40% new").
- **New only** must mean no songs from the liked songs or history at all. Today
  Everywhere always includes them, so the engine needs a mode with no library songs.
- With New plus Liked or History, keep about 40% new (more when they ask for new music).
- The code already treats sources as flags (`YTMULibrarySourceLiked`, `History`,
  `Everywhere`), so the combinations map onto it. The saved choice
  (`MXStudioSourceKey`, an index into the old picker) is carried over: Liked → Liked,
  History → History, Both → Liked + History, Everywhere → all three.
- Requests that name a source ("only new stuff", "from my likes") keep winning
  over the chips, as "only my songs" and "look everywhere" do today.

## 2. Your top songs as references (agreed)

YouTube Music's history lists a song again each time it's played (checked by
the owner), so how often a song appears really is how often it was played.

- Build a "top songs" list from: real listens in the listening log (finished,
  not skipped, someone present), play counts from history (up to the 500 most
  recent plays), and liked songs.
- With **New songs** on, also start YouTube Music radios from the top songs that
  fit the request, so new finds lean toward what they actually love, not only
  toward the request's best matches.
- For vague requests ("something good", "my vibe", "my favourites"), lean on the
  top songs.
- Since repeats in history are real plays, history play counts can get more
  weight than now (today they're a weak signal next to the listening log).

## 3. Understanding natural, spoken requests (agreed: A, B and C)

Start with a test set of about 100 real-world requests and the reading each
should get, run with the Linux tests, so every change is measured.

- **A. Smarter reading on the phone, no key needed:** about 300 slang, activity
  and time phrases ("bangers", "in my feels", "throwbacks", "lowkey"); artist names
  spelled the way they sound ("juice world" → Juice WRLD, "the weekend" → The
  Weeknd); lengths of time ("30 minute run" → song count); "but" and "not" ("sad but
  not slow"); an editable "Understood as" row of chips.
- **B. More from the AI, with a key:** themes, activities and "lately" in what it
  reads; it puts real candidates in order (it still can't add songs); it describes
  the whole library in the background (about 63 requests for 2,500 songs on the
  lighter model, stopping at its free limit).
- **C. Learning from you, on the phone only:** refinements, swaps and saves teach
  it what words mean to this person; their own playlist names become tags.
- **D. Mic button (not chosen for now):** needs checking that the speech permission can be added in a
  sideloaded build. Keyboard dictation already works.

Agreed: A, B and C, built in that order, after the test set (it measures each one). D stays out for now.

## 4. AI usage (owner to choose)

Google doesn't let apps read how much of the free limit is left; only the AI
Studio website shows usage, and limits are per Google project, not per key.

- **A.** An estimate counted on the phone ("about 14 of 20 left today"), per model,
  reset at midnight Pacific; the real limit learned from Google's 429 error.
- **B.** A "See usage on Google" button that opens AI Studio's usage page.
- Or both.

## 5. Look into 429 errors (to check)

The owner's AI Studio page showed 429 Too Many Requests on a week with only 31
requests: most likely the per-minute limit, from song-description batches sent
at the same time. Check how Musicx treats a per-minute 429 (it must not count as
the daily limit running out) and space the batches out.

Also seen there: requests went to Gemini 3.8 Flash and 3.5 Flash Lite, not Gemini
4 Hydrogen. Check whether the key's model list includes Hydrogen.

## 6. Song details good enough to match on (proposed, owner to pick)

Matching is only as good as what's known about each song. Today: a Deezer text
search with no length check (a remix or live version can be matched), genres
from the album only, BPM often missing, a release year that can be a reissue's,
and mood guessed from lyrics and loudness. Spotify's audio features have been
closed to new apps since November 2024 and AcousticBrainz is gone, so the sound
itself has to be analyzed.

Plan, in layers:

1. **The right song first.** Compare the length (YouTube Music shows it) and clean
   titles ("feat.", "Remastered", "Official Video") before accepting a match. Keep
   the ISRC, Deezer's popularity rank (for "hits" vs "deep cuts") and the
   30-second preview link from the same Deezer reply.
2. **Listen to each song's preview.** Wi-Fi only, analyzed and thrown away, up to
   about 0.5 MB a song.
   - On the phone, no key: measured tempo, energy, brightness, major/minor.
   - With a key: Gemini listens in batches (about 10 clips a request, about 250
     requests for 2,500 songs, paced under the free limits, once per song) and fills
     a profile: mood words, energy, positivity, danceability, instruments, vocals
     (none/female/male/group), language, sub-genre, era, scenes and activities, a
     few vibe tags.
3. **Free labels.** MusicBrainz (original release year, genre tags, artist
   country); YouTube Music's own Moods & genres playlists (curated mood and genre
   labels, read with the sign-in); YouTube Music's lyrics as a second lyrics source
   (language, themes). Last.fm crowd tags are optional, with the person's own free
   key (non-commercial use).
4. **Combine.** Each field keeps its source and how sure it is; better sources win
   (tempo: Deezer, then measured; original year: MusicBrainz; mood: listening, then
   measured, then lyrics). The combined profile becomes the song's description for
   the similarity search.
5. **Measure it.** YouTube Music's mood playlists double as an answer key (do songs
   from its "Sad" playlists come out sad?), next to the request test set.

New finds while a playlist is being made: no time to listen to everything, so the
quick sources come first and only the shortlisted songs are listened to.

Later, bigger: an on-device music model for key-free mood and genre (the MTG
Essentia models are CC BY-NC-SA 4.0, non-commercial), or a small text-to-audio
model (CLAP family; sizes from 27M parameters; license to check).

Not chosen: third-party feature services (ReccoBeats, SoundStat). They're small
services that need Spotify IDs or keys, with unknown limits and lifespan.

Before building: check Deezer's terms on analyzing previews, and that the free
Gemini models on the key accept audio.

## 7. Analyze the most-played songs first (proposed)

The analysis reads the history (up to 500 different songs, repeats counted as
plays) but looks songs up in list order: liked songs, then history newest first.
Order it by how much each song is really played (real listens, then history
counts, then liked), so the songs that matter most are done first and, if a free
limit runs out, the listening in 6.2 has covered them.
