# Musicx backlog: planned, not built yet

Ideas agreed with the owner, kept here until they're picked to be built. Each one
gets its own design and plan before any code.

**Built:** the music model on the phone (6a), with the right song first (6.1) and
most-played first (7). Plan: `2026-12-09-music-model.md`.

**Built:** section 8, batches 1 and 2 (8.3, 8.9, 8.2, 8.1, 8.6a; 8.5, 8.4, 8.7a, 8.8, 8.10), 8.7b and 8.11, smooth song changes like Apple Music's, rebuilt to hand over in step (confirmed by a phone's test log), then given a slow fade with only a quiet overlap, picked by ear from samples (`docs/research/apple-music-transitions.md`, section 7; on a phone the quiet overlap was still too much, so section 12 replaces it), playing from the studio without saving, with the profile picture in the studio, and the "Your Musicx" page the picture opens, with Listening, AI, Library and Settings tabs (not tried on a phone yet). **Next:** section 12, then 8.6b.

**Checked against the music model:** what's still worth doing on top of it.

| Item | Verdict | Why |
|---|---|---|
| 1. Where songs come from | Keep | Unrelated to sound. New finds can now be listened to before they're added. |
| 2. Top songs as references | Keep, gets better | "Sounds like your top songs" uses the sound fingerprint, not only artist and genre. Build right after the model. |
| 3A. Smarter reading, no key | Keep | The model can only match what the request was understood as. |
| 3B. More from the AI | Keep, smaller | The model describes every song's sound for free, so drop "describe the whole library" (about 63 requests); keep reading requests and putting candidates in order. |
| 3C. Learning from you | Keep | Unrelated to sound. |
| 4. AI usage | Less needed | Far fewer AI requests now. B (a link to AI Studio) is enough; A can wait. |
| 5. 429 errors | Keep, quick | Request reading and naming still use Gemini. |
| 6.1 Right song first | Doing now | The model labels whatever preview it gets. |
| 6.2 Gemini listening | Drop | The model covers the sound, with no key and no limits. |
| 6.2 Measured tempo | Keep, small | Deezer often has no BPM and the model gives no tempo. |
| 6.2 Measured loudness | Drop | The model's energy covers it. |
| 6.3 MusicBrainz year, artist country | Keep | The model can't hear when a song came out. |
| 6.3 YouTube Music mood playlists | As the answer key only | The model gives moods; the playlists measure them (6.5). |
| 6.3 YouTube Music lyrics | Keep | Language and lyric themes, which the model can't hear. |
| 6.3 Last.fm tags | Drop | The model's styles and themes cover them. |
| 6.5 Measure it | Keep | Needed to tune how much the sound counts. |
| 7. Most-played first | Doing now | Listening takes time, so the songs that matter go first. |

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
- **D. Mic button (asked for later, being built):** talk to make or change a playlist. The build adds
  the permission to the app (`tools/ipa/allow-talking.py`, both build files), `Musicx/MXTalk.m` listens
  with iOS's own speech recognition (music paused meanwhile), `YTMUSpoken` turns what was said into a
  request ("wrap music" -> rap, "twenty fifteen" -> 2015). What was heard lands in the text box;
  nothing starts by itself. Left: the button and the listening look on the screens, once shown and
  OK'd, then a try on a phone (how well it hears artist names, and that the music goes on after).

Agreed: A, B and C, built in that order, after the test set (it measures each one). D came later.

## 4. AI usage (owner to choose)

Google doesn't let apps read how much of the free limit is left; only the AI
Studio website shows usage, and limits are per Google project, not per key.

- **A.** An estimate counted on the phone ("about 14 of 20 left today"), per model,
  reset at midnight Pacific; the real limit learned from Google's 429 error.
- **B.** A "See usage on Google" button that opens AI Studio's usage page.
- Or both.

Built with section 14, part 3 (2026-12-25): the AI tab says how many requests it had today, and the
Gemini key's sheet opens Google's usage page. It doesn't estimate how many are left.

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
2. **Listen to each song's preview.** On any connection, analyzed and thrown away, up to
   about 0.5 MB a song (about 1.2 GB once for 2,500 songs, then only new songs).
   - On the phone, no key: the music model in 6a (style, moods, themes,
     danceability, vocals, a sound fingerprint), plus measured tempo and loudness.
   - Dropped (see the table at the top): Gemini listens in batches (about 10 clips a request,
     about 250 requests for 2,500 songs, paced under the free limits, once per song)
     and adds what the model can't hear well: scenes and activities, language, era,
     its own mood words and a few vibe tags.
3. **Free labels.** MusicBrainz (original release year, genre tags, artist
   country); YouTube Music's own Moods & genres playlists (curated mood and genre
   labels, read with the sign-in); YouTube Music's lyrics as a second lyrics source
   (language, themes). Last.fm crowd tags are optional, with the person's own free
   key (non-commercial use).
4. **Combine.** Each field keeps its source and how sure it is; better sources win
   (tempo: Deezer, then measured; original year: MusicBrainz; style and mood: the
   music model, with Gemini's words added where it listened, then lyrics). The
   combined profile becomes the song's description for the similarity search; the
   sound fingerprint is kept for "sounds like" search.
5. **Measure it.** YouTube Music's mood playlists double as an answer key (do songs
   from its "Sad" playlists come out sad?), next to the request test set.

New finds while a playlist is being made: no time to listen to everything, so the
quick sources come first and only the shortlisted songs are listened to.

Not chosen: third-party feature services (ReccoBeats, SoundStat). They're small
services that need Spotify IDs or keys, with unknown limits and lifespan.

Before building: check Deezer's terms on analyzing previews, and that the free
Gemini models on the key accept audio.

### 6a. The music model on the phone (being built; the license is fine for personal use)

**The model.** MTG's Discogs-EffNet, from the Essentia models (CC BY-NC-SA 4.0:
free for non-commercial use with credit; a converted copy keeps that license). It's
an EfficientNet-B0 trained to name 400 Discogs styles. Its inner layer is a
1,280-number sound fingerprint, and small add-on heads read that fingerprint:

- style: the 400 Discogs styles (keep the top few for each song);
- mood and theme: the 56 MTG-Jamendo tags (calm, dark, energetic, romantic…);
- yes/no moods: happy, sad, relaxed, aggressive, party;
- danceable, sung or instrumental, acoustic or electronic, main instruments.

**How it runs, for each song.**

1. Take the 30-second Deezer preview of the right song. Layer 1's length check
   comes first: the model labels whatever preview it's given.
2. Decode it to 16 kHz mono.
3. Make the mel picture exactly as Essentia does: 512-sample frames every 256
   samples, 96 mel bands, Essentia's log scaling, and patches of 128 frames (about
   2 s) every 62 frames (about 1 s), so about 29 patches for 30 s. This is our own
   code (Accelerate), copied from Essentia's source: only the network converts to
   Core ML.
4. Core ML runs the model on the patches. Average them, run the heads, and save the
   labels and the fingerprint (8-bit, about 1.3 KB) with the song. Throw the audio
   away. Redo a song only when the model changes.

**Matching with it.** Gemini turns the request into the model's own words (styles,
moods, themes, danceable, sung or instrumental), each with a weight. A song scores
by how well its labels line up, plus how close its fingerprint is to the reference
songs (your top songs from section 2, songs named in the request), plus the
listening-based ranking. Labels are soft weights, never hard filters.

**Tempo needs no model.** In one outside test, a plain method (Percival's) did
about as well as Essentia's tempo model (86% against 85% within 2% of the real
BPM). Measure it with plain code where Deezer has no BPM.

**Data use.** The model is one fixed download, or it ships inside the tweak. The
previews grow with the library: about 0.5 MB a song, once (about 250 MB for 500
songs), on any connection (owner's choice, 2026-12-25), with nothing kept; after that only new songs. To keep it down:

- show the estimate and ask before the first run; a switch turns listening off;
- most-played songs first (section 7), so stopping early still covers what matters;
- stop each download after 10–15 seconds of audio (a third to half the data), once
  the test shows the labels hold up against the full 30 seconds;
- maybe: analyze songs while they play in the app, with no extra download, if the
  tweak can reach YouTube Music's audio (to check).

**Known limits.**

- The 56 mood and theme tags are the weakest part: the 2019 benchmark's baseline
  scored 0.725 ROC-AUC, where 0.5 is guessing. The yes/no heads are stronger
  (MusiCNN "happy": 0.84 accuracy; sung or instrumental: 0.98).
- It learned from the Discogs and Jamendo catalogs, so styles that are rare there
  get rougher labels.
- A song with no Deezer preview gets no sound labels and keeps the text sources.

**First step when picked: a small test before any app work.**

- Convert the model with coremltools into a format the oldest supported iOS can
  run (the newer format needs iOS 15).
- Compare the phone's numbers with Python Essentia on about 10 previews: the same
  top labels, and scores close.
- Time it on the phone and note the size (estimated around 20 MB). Then choose
  between shipping it with the tweak and downloading it on first use.
- The model files are on essentia.upf.edu, which this cloud session can't reach
  yet. Allow that host when the test starts.
- If the EffNet versions of the yes/no heads are missing, run MusiCNN next to it
  (about 790k parameters, same mel front-end).

**Later, only if the labels fall short.** MAEST (MTG's transformer: the best open
tagging results in its paper, but bigger), or models that match words to sound
directly (the CLAP family, from 27M parameters, and CLaMP 3), whose text side is
large.

## 7. Analyze the most-played songs first (proposed)

The analysis reads the history (up to 500 different songs, repeats counted as
plays) but looks songs up in list order: liked songs, then history newest first.
Order it by how much each song is really played (real listens, then history
counts, then liked), so the songs that matter most are done first and, if a free
limit runs out, the listening in 6.2 has covered them.

## 8. Facts over word matching: making it practically useful (agreed 2026-12-11)

The owner's ranked list. Items 1, 2, 3, 6 and 10 are agreed as proposed; 4, 5, 7,
8 and 9 were changed after the owner's comments. Every item uses things that were
measured or done (sound, plays, skips, YouTube's own picks), not word matches.

**8.1 Hear new songs before adding them.** New songs are listened to by the music
model before they can join, and earn their place by how well they fit. No fixed 40%
share of new songs: if few new ones fit, fewer go in.

**8.2 Better sources of new songs.** Discover Mix and My Supermix, found on the home
page by title the way Replay Mix is. Radio results get votes: a song that several
radios agree on ranks higher.

**8.3 Mood requests follow the measured sound.** For "sad", "energetic" and the like,
the sound the model heard decides. Text similarity only breaks ties. Gemini's guess
counts only for songs the model hasn't heard.

**8.4 A skip means "not now", not "never".**
- A skipped new song rests a few weeks, then can come back.
- Count the days a song was skipped, not each skip.
- An early skip of a song never heard before counts least.
- Skips fade over months; a full listen cancels earlier skips.
- Learning which *sounds* you skip only starts once it holds across many songs.
- Some "second chance" picks, marked as such in the why-line (8.10).
- Only a thumbs-down means never (if the tweak can see it).

**8.5 Play from the studio.**
- Tap a song in a made playlist to play it (`ytm_playVideoWithID`).
- A Play button plays the playlist without saving it. Musicx's screens close first (a
  play command sent from them doesn't reach the player), the song is started from the
  app's main screen and checked; the rest is queued with a temporary, unsaved YouTube
  list (`watch_videos`, `TLGG…`). If the player isn't on the song after 5 seconds, the
  song's music.youtube.com link is handed to the app, then the song alone is tried.
  The "Musicx preview" playlist older versions made is removed.
- Plays started from the studio count as "trying out": not a "no", and they don't
  boost taste the way normal listening does. A scorecard shows them separately.

**8.6 Songs the model can't hear.** (a) Show how many songs it can't hear on the
Library screen. (b) Later: use YouTube Music's own audio for songs Deezer doesn't
have (decoding not checked yet).

**8.7 Learn from everything played.** The play log already records plays from
anywhere in the app. (a) The model listens to every song you play, newest first.
(b) Later: time of day, and your own playlists as labels. Other devices are covered
by history and Replay Mix.

**8.8 Dated likes.** Liked songs come newest first; use that order. Guard against
the list being sorted A–Z. Track first-seen dates and unlikes across refreshes.

**8.9 One version per song.** Merge only true copies: the same song with packaging
words removed ("Official Video/Audio", "Lyrics", "Visualizer", "Remastered"), plus
YouTube's song/video link (to check). Keep one per playlist: the most played, else
the audio version. Plays of merged copies add up. Remix, live, acoustic, sped-up,
slowed, cover and instrumental versions stay separate, and may be in one list (owner, 2026-12-28).
What must never happen is the same recording twice. Until then two uploads counted as one only when their titles
came down to the same name. Now each title is read for the songs, people, film and version it may name
(`YTMURecording`), so "Song" by its singer, "Singer - Song | Official Music Video | Label" on the label's channel and
"Film - Song Video | Singer" are one. A label's upload also counts as the singer's ("songs by …", "without …"), and of a
new song the audio is used, not its video. The same goes for "never play this", a song's fixed details and the picked copy.

**8.10 A why-line per song.** One short line saying why it was picked.

**8.11 Songs that fit next to each other (built).** Key measured from the preview, and
Apple Music's own pairing rules for key and tempo when ordering a playlist. Details and
evidence: `docs/research/apple-music-song-analysis.md`.

**Order.** Batch 1: 8.3, 8.9, 8.2, 8.1, 8.6a. Batch 2: 8.5, 8.4, 8.7a, 8.8, 8.10.
Batch 3: 8.6b, 8.7b.

**Batch 2 notes.**
- 8.4: thumbs-down is not done. The tweak doesn't read a song's like status, so it
  can't tell a thumbs-down yet. Nothing learns which *sounds* get skipped yet either,
  so the "holds across many songs" rule has nothing to guard. Numbers chosen: skips
  fade by half every 60 days; a song rests up to 21 days (a week or so after one
  skip on first hearing); one second chance per 15 songs.
- 8.5: the first version didn't play on a phone (the command went to the studio
  screen) and saved a preview playlist. Now not tried on a phone: whether YouTube
  Music plays a temporary `TLGG…` list, and whether the link route starts a song.
  The test log says which way started it ("Studio play: …").
- 8.8: the A–Z guard needs at least 10 liked songs. Unlikes are only noted when the
  liked list read looks complete. A like counts 0.3 + 0.2 × how new it is; an unlike
  counts −0.3, halving every 90 days.

## 9. Keep what Musicx learns per account (built 2026-12-23; a phone log showed a channel switch noticed, then undone by the app's second copy of each request, whose body can't be read; fixed, not yet seen on a phone)

**Built by the plan in** `docs/superpowers/plans/2026-12-23-separate-accounts.md`. A phone test log
still has to show that YouTube says who's signed in when asked with the app's token, that the app
sends a page id for a second channel, and that signing out is noticed. If YouTube doesn't say, one
account works as before and the log tells what came back. It goes by the notes below, and adds: the
first account keeps today's files where they are, so nothing is moved; and the picture, its
colour, like dates and unliked songs are per account too.

A phone can have more than one YouTube Music account, each with its own history,
liked songs and taste. Today Musicx keeps one set of data for the whole phone, so
two accounts would mix.

**Per account** (switches when the signed-in account changes):
- which songs are in your library and how far the analysis got (`library.plist`);
- listens, skips, likes and unlikes (`listens.json`), taste memory (`memory.json`);
- saved Musicx playlists (`playlists.plist`), the "Tried out" scorecard, and the
  counts on the Your Musicx page.

**Shared on the phone** (facts about a song, or about the phone, not about you):
- song details and what the music model heard (`features.plist`, `labels.json`):
  a song sounds the same for everyone, so a second account reuses them as a cache
  and doesn't analyze those songs again;
- how long YouTube takes to change songs (`MusicxSmoothLatency`, smooth song
  changes): that's the app and the phone, the same for every account;
- switches like smooth song changes on or off.

**Notes.**
- "In the account" means kept apart on the phone per account. Google gives no place
  to store app data in the account itself, so it doesn't follow you to another phone.
- Needs a reliable way to tell which account is signed in. Musicx reads the account's
  own id inside the app, on the phone, and files the data under a scrambled form of it
  (a hash). The id, name and email never go in the test log, which only says the
  account changed.
- Data saved before this belongs to whichever account is signed in the first time
  the new build starts.
- Signed out: Musicx shows nothing personal and learns nothing.
- AI keys: one for the phone, shared by every account (owner's choice).

## 10. Ship the shared data inside the app (agreed 2026-12-21, not now)

The shared part of section 9 (facts about songs and about YouTube Music, nothing about
you) goes into the app itself, so a fresh install works well from the first minute,
even after the app was deleted.

**What's shipped:**
- song details and what the music model heard (`features.plist`, `labels.json`), as a
  starting file the app copies into its cache on first start; songs already learned on
  the phone keep the phone's version;
- the smooth-song-change lead: a starting value taken from real test logs in place of
  the fixed 1.5 s, which the phone then keeps learning from.

**How it gets into the repo:** the phone's data never reaches GitHub by itself. Your
Musicx gets an "Export song details" button that saves only the shared file (no
history, likes, playlists or account); the owner adds it to the repo (or sends it to
be added), and every build after includes it.

**Notes.**
- Each entry carries the music model's version, so a newer model can redo old songs.
- Size to check before shipping (a few MB for a few thousand songs is fine).
- The repo is public: the shipped file has no names of people or accounts, but the list
  of songs in it hints at what the owner listens to. Owner to choose: ship all of it,
  or only songs that more than one account (or a wider song list) also has.

## 11. Learning from everyone who uses the app (agreed 2026-12-21, not now)

Every phone running Musicx sends what it learned that's about songs, not about the
person, to one shared place. Each build then ships the combined set (section 10), so
every install starts knowing more songs, and the more people use it, the more it knows.

**What's sent:** for each song the music model heard: its YouTube id, the measured
details and labels, and the model's version. Plus the song-change timing number, with
the phone model and YouTube Music version. Nothing else: no account, name, email, play
counts, likes, skips, times or order.

**Where it goes:** not GitHub directly: a GitHub key inside the app could be pulled out
and misused by anyone. A small free service that only accepts new entries
(for example a Supabase table anyone can add to but not read or change, or a
Cloudflare Worker). The owner downloads the combined set before a build.

**Better still, a live shared lookup:** before listening to a song itself, the app asks
the shared place whether it's already known; if so it uses that at once (no wait, no
battery). Builds still ship a snapshot for first start and offline.

**Who uses it:** only the owner and friends (owner, 2026-12-21). So no checks against
fake data and no limits per phone: every result sent is taken. Only broken values
(not numbers, a different model version) are dropped. If the app is ever shared wider,
add the checks back (a song counts once two phones agree; a limit per phone).

**Must have:**
- Asked once, with sharing already ticked, and a switch in Your Musicx; nothing is
  sent before the question has been answered.
- Check the music model's license allows sharing its results within the group
  (section 6a noted it's fine for personal use).

**Chosen by the owner (2026-12-21):**
- Service: Supabase.
- The live shared lookup: yes, plus the snapshot shipped in each build.
- The question defaults to yes (sharing is on unless the person says no).

## 12. Beat-matched song changes (agreed 2026-12-22, being built)

Changing the song yourself has its own plan: [a smooth change in about a second](2027-01-01-changing-the-song-yourself.md) (not started).

The quiet overlap (`docs/research/apple-music-transitions.md`, section 7) was tried on a
phone: still too much overlap. The cause was measured: the next song came in almost half
a beat off, close to the worst spot. Samples made from real songs led to this, picked by ear.

**The mix, when both songs have a steady beat and their speeds are within 6%** (half and
double speed count as the same):
- 8 seconds, really 4 bars (16 beats) at the next song's speed, starting on a bar line of
  both songs and ending at the last bar line before the old song's loud part ends.
- The old song's speed eases to the next song's over the 8 beats before the mix, by
  resampling (its pitch moves with it: at most a semitone, usually far less).
- Volume: the old song follows cos(t·π/2), the next one sin(t·π/2), t from 0 to 1.
- Filters, both 24 dB per octave: a low-pass on the old song from 20,000 to 200 Hz, a
  high-pass on the next one from 2,000 to 20 Hz. The cutoff is start × 0.01^g with
  g = 1 / (1 + e^(−6(t − 0.5))). So the two basses are never loud together.
- After the mix the high-pass blends out, so the next song plays untouched.

**A long quiet opening** (four bars in a row only come within 4 dB of the song's usual
level later on, at most 45 s in): the next song starts partway in, so that point lands
exactly where the old song ends. For the other two kinds of change, one bar's break doesn't make an
opening quiet: 3 of 4 bars at that level are enough, so the next song starts from there. A mix
goes by the four bars in a row, as picked. Never more than 13 s of music are left out (after a
phone test on 2026-12-23, where a song with a beat from the start came in 28 s late): when that
point is further in, the song plays from its first bar. Silence before the music doesn't count and
is always skipped.

**Beat to beat, when the old song's beat stops and a long echo is all that's left** (over 15 s of
quiet end; agreed 2026-12-23, picked by ear from four samples): the next song's first bar lands,
at full volume, on the bar line where the beat stops, and the echo fades under it over 8 s,
cos(t·π/2). The speeds don't have to match, since the old beat is over. Both songs need a sure beat.
It counts as an echo when everything after some moment is 12 dB or more below the loud part, the 2 s
before it are within 8 dB of the loud part, it lasts 4 s or more, never comes up again by more than
4 dB, and gets at least 6 dB quieter. Any other quiet end over 15 s is played, as before.

**Everything else gets a short fade:** the next song's first bar lands on the old song's
last bar line, at full volume. The old one eases down 2 dB over the 4 beats before it, its bass
goes in the last half beat, and it trails off under the next song over 2.5 s. (4 dB and a whole
beat dipped about 7 dB on two or three of four pairs; this was tuned on real songs.)

**Finding the beats:** Beat This! (CPJKU, MIT licence), its full model (78 MB). The small
one (8 MB) found the beats too, but got the bar wrong at the end of one song. Beats come
from the model; the exact line is fitted to them and tuned on the drum hits (1.5 to 9 kHz),
never on the kick's low boom, which sits up to 80 ms late.

**Left out:** a trained DJ model (DJtransGAN). With the same beat matching, the filters
above measured equal or better, and saved about 70 MB. Their idea came from how other
players describe their crossfades; no code is copied.

**How often:** of 56 pairs from eight very different songs, 8 were close enough in speed.
Similar songs next to each other in a playlist would raise that a lot.

**Steps:**
1. Test build: the next song's opening plays on our own player with its bass held back,
   then moves to YouTube's; and YouTube's start is held to an exact moment. The test log
   says how exact.
   **Tried on a phone:** holding the start and holding back the bass both work, with our
   player 0.0 ms from YouTube's. The sound was 243 to 303 ms late and pausing during a change
   put the songs out of place. Both fixed, and **confirmed on the phone**: six of six next songs
   landed 0.0 ms from their moment. Still today's fades, not the mix. A next song with over a
   second of silence at its start still comes in late: step 3 has to start inside it, which it
   can once songs are analysed beforehand.
2. The beat finder on the phone. **Built and confirmed on a phone.** It listens along while a
   song plays and keeps the beats and bars of its first and last minute (`MXBeatListener`,
   `MXBeatStore`; details in the research notes, section 7). It adds about 40 MB to the app.
   - Checked on a computer: the same beats and bars as the original model on 16 clips from
     eight songs, and bar lines within 3 ms of it through the whole chain, on both ends of
     four of them.
   - On the phone (three songs): the same tempo as on the computer for the two it could be
     compared with, within 0.003 beats a minute. For the two songs heard at both ends, the
     start's bar line and the ending's, found apart, are a whole number of bars from each
     other within 1 ms. A minute of a song takes 7 to 8 s to hear, once per end.
   - A song's start is known once a minute of it has loaded, its ending once it has played to
     the end. So the first time a song plays, nothing is known about it yet.
   - Step 3 may use a line only when it's steady and `tight` is 0.7 or more, and has to mind
     that the same song starts 23 to 48 ms later in AAC than in opus.
   - Found on the way: the player's `playerResponse` is empty in YouTube Music 9.49, in every
     test log so far. The listening log reads song titles from it (`ListeningLog.x`), so songs
     missing from YouTube Music's history likely stay without a name there. Not fixed yet; the
     test log now takes names from the library and the lock screen.
3. The mix and the short fade. **Built and tried on a phone, two bugs fixed since** (research
   notes, section 7).
   - On the phone (2026-12-23): 10 mixes, each landed within 0.1 ms of its moment, also with
     starts held for up to 1.9 s and seeks to 7.6 s into the next song. The owner: most
     changes were okay.
   - Fixed: a song that's in the queue twice had an unknown next song, so always a short fade.
     Now the copy nearest to the song that played before is taken for the playing one, and
     followed when the queue changes. That it was in there twice fits the log, but the log
     didn't say so; now it does, with the numbers the queue has.
   - Fixed: after a seek of 13 s or more into the next song it came in 140 to 230 ms early (3 of
     3). While a seek loads, YouTube gives the time it's going to, which was taken for playing.
   - Both fixes are tested in the simulated phone only, until the next phone log.
   - Checked on a computer, in a simulated phone: two of the picked samples' pairs, played
     through the app's own code, come out like the samples: the same level each second, 0.0 ms
     apart. Next songs land 0.0 ms from their moment, also when YouTube is slow, when it goes on
     to another song than expected, and after pauses.
   - A mix needs both songs heard before, and the next song known in time (below). The app
     has no documented way to ask for it, so Musicx looks through the queue and only trusts the
     places that turned out right (`MXNextSong`): on the phone one place, right 18 of 18 times.
   - **Songs added at the last moment (owner's wish, 2026-12-23). Built and seen
     working on a phone.** Our player now takes the old song over about 20 s before its last bar line, and the
     change is planned again whenever the next song changes, until YouTube is told to go on.
     Before the old song's end, for a next song heard before: the full mix until 13 to 15.5 s, a
     shorter one (3 bars, then 2) until 9 to 13 s, then the short fade. It was 17 s. Most of what's
     left is the mix itself (8 s) and what comes after the last bar line (1.5 to 3.5 s).
   - A next song never heard: `MXFirstMinute` gets its first minute as the smallest good opus copy
     and the beat finder listens to 20 s of it (`mx_song_start_find`), instead of never mixing it
     the first time. On the phone that took 2 to 3.5 s, and about 5 s when the whole minute had to
     be listened to.
   - Checked on a computer: on 39 stretches of eight songs, 20 s gave the same line as the whole
     minute within 2 ms, and on their starts within 4. The bar was wrong in 2, both unsure of
     it, so the whole minute is listened to when under 90% of the bar starts agree. A 48 kbit/s copy
     gives the same beats within 5 ms. Once the song plays, its whole minute replaces that, and
     the test log says how far off the quick listen was.
   - YouTube gave the copy 6 of 6 times on the phone, about 0.5 MB each. If it says no, the first
     change is a short fade, as before. It's fetched on any connection: Wi-Fi, mobile data and Low
     Data Mode (owner's choice, 2026-12-23). The music model's previews too, since 2026-12-25.
   - Owner to choose: repeating the old song's last bars under the mix would allow it until about
     6 to 7 s before the end, but the repeat may be heard. Samples made; built only if it's liked.
   - **Beat to beat over an echo, and openings with a break in them. Built and seen on a phone
     2026-12-23:** chosen 3 of 3 times it should be, and two landed within 0.1 ms. The first came in a
     second late, by the fault below. It's only for songs that end in a long echo of their own (owner's
     wish: it would get repetitive otherwise); Musicx adds no echo to any song. A phone log and a recording showed one change where a 16 s echo played
     out nearly alone, then the next song came in 6.5 s into its opening, right before the words.
     Two causes: a quiet end over 15 s was always played, and one bar's break made the whole opening
     count as quiet. That pair, played through the app's own code, now matches the picked
     sample: the same level each second, at most 0.2 ms apart. The three pairs checked before
     come out exactly as they did.
   - The echo check on a computer: on the ends of ten real songs it found the one long echo, and one
     of 4 s, too short to change anything. It turned down all 25 made-up quiet ends that aren't
     echoes. Of ten made-up 20 s fade-outs it takes one for an echo: that one
     runs into a break, so its beat does stop there.
   - **Long echoes that come and go (owner's report, 2026-12-26; not yet heard on a phone).** A song whose
     music stops 36 s before its end had its next song wait 27 s, until almost nothing was left. Single
     repeats in that echo came up again by more than 4 dB, so it passed for quiet music. A long one is now
     also judged in stretches of 4 s, and has to fall 15 dB in all. That pair, played through the app's own
     code, now lands on the bar line where the beat stops and keeps an even level throughout. Two songs that
     can't go beat to beat (no sure beat, or a pair that sounded wrong) get their short fade two bars into
     the echo, instead of at the very end. The ending is loaded and heard from 75 s before the end, not 50 s,
     so an echo this long is known in time. A quiet part that holds its level and only then fades is played.
   - Openings the older version saved as quiet are listened to once more.
   - Fixed: in any kind of change, now and then, the old song could jump about a second ahead, so the
     next one came in that much late. YouTube starts the next song on a thread of its own, and a check
     in the moment before that start took effect saw a paused song, then put the old one in step
     with a clock that wasn't set yet. Found by a "pause of 0.0 s" in the log; the size of the error
     (977 ms) fits that. Now nothing is concluded until the start shows. Tested in the simulated phone
     with starts that take 10 to 600 ms to show; not yet seen on a phone.
   - The test log stopped after 160 lines about song changes, about two hours of listening. Now 1,500.
   - **A loud song after a quiet ending (owner's report, 2026-12-28; not yet heard on a phone).** In a short fade
     the next song came in at full volume however quiet the old one was by then. Over all 182 pairs of 14 real
     songs, as loud as YouTube plays them, loud into loud differs by 3 dB at most, but out of soft endings the next
     one was 7 to 20 dB louder. Now both are measured (`mx_loud`, ITU-R BS.1770): the old one's last 3 s before the
     landing and the next one's first 3 s from it, with YouTube's volumes. The next one lands 1 dB above the old one,
     12 dB below its own volume at most, and rises evenly, 1.5 dB a second, to its own volume on a bar line of its own.
     A difference under 3 dB is left alone, so 133 of the 182 pairs change as they did. A mix rises by itself. The log tells both
     levels and the old song's last 20 s, 5 by 5.
   - **A slow next song (from the same log).** The next song took about 13 s to start, and the old one was cut off
     8 s early: silence. Now the old one plays to its own end, however long the next one takes.
4. Similar songs next to each other in playlists.

   - **More hidden cases (owner's wish, 2026-12-26; not yet heard on a phone).** 254 endings (14 real, 240 made
     from real songs) and 62 openings went through the app's own measuring and planning. Songs that waited over
     5 s in near-silence before the next one: 108 before, 27 now; what's left is soft music (24 dB or less below the
     loud part), which is played, and songs that come back loud at the end. The real endings change as they did. Found and fixed:
     silence over 12 s was only partly cut, over 20 s not at all; a click or last hit after 8 s of silence kept all of
     it; long fade-outs and ends next to silence (26 dB below the loud part for 4 s or more) were waited out; a song
     without a beat played all of its silent opening (now up to where it begins). Silence is told from a quiet opening: over 13 s of
     quiet music is never skipped.

## 13. The playlist maker, as far as it can go (agreed 2026-12-23, being built)

The owner picked all of this, in this order. Each part is pushed when it's done.

1. **New look, pictures first.** A tappable mockup of the new screens was made and shown; 3 and 4 are
   built to match it.
2. **An order made for mixing (built 2026-12-24, not yet seen on a phone).**
   - A song's speed is measured by the beat finder on 20 seconds of its 30-second preview. On 12 real
     songs that was within 0.3 beats a minute of the full song's start and ending, but for songs that
     change speed or start without a beat; those are known once they've been played (`MXBeatStore`).
     How well the drums agree (`tight`) can't be relied on in so short a clip, so it isn't used.
   - New songs are heard and measured from one download. Songs heard by an earlier build get only
     their speed, in a round of its own after the listening, with its own count on the screen. A
     playlist being made measures its own songs first, for 8 seconds at most.
   - `mx_order` finds the order (greedy starts, small changes until none helps, then shaken a few
     times): as good as trying every order for 8 songs, about 0.3 s for 100 on the build machine.
     `YTMUMixing` says how likely a change can be a mix. On the real speeds in the owner's logs,
     the changes that can be mixes went from 52% to 74%.
   - A song that breaks the mix makes way for one nearly chosen, worth at most 0.15 of score a change.
   - The test log says how many changes of each playlist can likely be mixes.
   - **Shuffle:** the app shuffles its queue itself, on the phone (`YTQueueShuffleController`). What
     that class can do wasn't known, so Musicx leaves it alone. A log from 9.49.2 (2026-12-28) lists it:
     `YTQueueShuffleController` holds `_shuffledIndices` (a changeable array) and can say which place an
     entry has in it (`shuffledIndexForQueueItemAtUnshuffledIndex:` and back) or shuffle anew
     (`localShuffleWithShuffleMode:nowPlayingIndex:completion:`; also by the server). Nothing sets an order of ours,
     and nothing says who else keeps those places. `YTQueueItemsController` can move one entry
     (`moveQueueItemAtIndex:toIndex:`) and writes a shuffle back (`performShuffleWritebackWithShuffledIndices:`).
     Shuffle was off in that log. **Open:** a log with shuffle on, to see which of these the app itself uses; until
     then a shuffled queue stays as the app shuffled it. The list of methods is out of the test log again.
3. **Understanding normal talk, shown as chips (built 2026-12-25, not yet seen on a phone).**
   - `YTMUChips` says what a request was read as, one chip for each thing, with what each can be changed
     to. What's changed on a chip is kept apart from the words (`YTMUByHand`), so typing on doesn't lose
     it, and it goes before what the words, the rules and the usual say.
   - While typing only the phone reads (about 30 ms, off the main thread); an AI reads once, on Create.
   - Screen: `MXStudioChips`, with the chips and their sheets in `MXChips`.
4. **Full control of the list (built 2026-12-25, not yet seen on a phone).**
   - The engine makes every change (`YTMUPlaylistEngine`: do, choose, add, move, pin, flow, change, remake,
     moreLike, lessLike, without) and keeps the last 50 to undo, redo or go back to.
   - All work on a list runs on one queue, one after another. The screen shows an `MXShownList`, taken
     when a change is done, and never reads the engine itself.
   - Screens: `MXStudioList` (the playlist, its sheets), `MXListEdit` (drag, several at once),
     `MXAddSongs` (songs that fit, search, a link), and their parts in `MXListViews`.
   - **To check on a phone:** the typing screen with the keyboard, dragging, the sheets on a small screen.
5. **More ways to start (built 2026-12-25, not yet seen on a phone).**
   - `YTMUStart` is what a playlist can be made from; `YTMUMixes` holds the blend of artists and the mix
     in parts, `YTMUFromPlaylist` what's wrong in a playlist and what a longer or cleaner one starts with.
     The engine makes them all with `make:for:progress:` and tells which songs are surely in (`soFar`).
   - Blends and parts are read once the library's artists are known, so their names are understood.
   - Screens: `MXStudioStart` (the start screen's switches, tiles and ideas), `MXFromPage`, `MXBlendPage`,
     `MXPartsPage` in the frame of `MXStartPages`, and `MXMaking` while a playlist is made.
   - **To check on a phone:** dragging parts, the sliders, the songs dropping in, playlists of hundreds of
     songs, and saving a very long copy (all its songs go in one request).
6. **Keep going after saving (built 2026-12-26, not yet seen on a phone).** One it didn't make is never
   changed without asking first.
   - `YTMUMadeLists` remembers, for each account, what every saved playlist was asked for, its songs, locks
     and cover. `YTMUPlaylistUpdate` brings one in the library to a list with few requests: new songs go in
     first, others go out last, and it reads it again until it's right.
   - Before an update the playlist is read as it is there, so changes made elsewhere are never lost silently.
   - A long playlist is opened whole or not at all.
   - Screens: `MXStudioSave` (Save, Saved, Update, copy, another), the shelf in `MXStudioStart`, `MXMadePage`.
   - **To check on a phone:** that YouTube Music takes the changes (`browse/edit_playlist` was never tried on a
     real account), an update of a playlist of hundreds of songs, the shelf, the sheets.
7. **Better matching for energy and mood (built 2026-12-26, not yet seen on a phone).**
   - The model's yes/no moods agree poorly with people: on 767 pop songs people rated (PMEmo) 0.50 for energy
     and 0.27 for mood, on 1,298 others (DEAM) 0.67 and 0.50. Both are now read from the saved fingerprint
     (`mx_feel`, `feelings.mxf`, made by `tools/musicmodel/train_feelings.py`): 0.82 and 0.76, 0.80 and 0.72,
     on songs left out of the learning. On a collection it wasn't taught, 0.60 to 0.68 and 0.50 to 0.60.
   - A quarter of the moods still counts: that holds up best on music unlike what it was taught.
   - Nothing has to be heard again. Without a fingerprint, or without the file, the moods decide as before.
   - Songs are ranked by how likely they are to be in the range asked for, given how far off hearing usually
     is (`YTMUFeelingCloseness`), so one that only just fits comes after one that surely does.
   - In the made-up world, now with hearing as inexact as measured: every part at least 90% right went from
     246 to 332 of 421 requests, and from 50 to 66 of 104 kept apart.
   - Tried and not used: a model that reads mood words straight to sound. The word table did better on songs
     people described (73% against 70%), and both together no better.
   - **To check on a phone:** whether the mood map and the feel of songs look right, above all for Tamil,
     Hindi and Sinhala songs: the rated songs are nearly all Western.

**Broad and narrow kinds of music (owner's report and wish, 2026-12-26; not yet tried on a phone).** "Techno" also
gave Sinhala dance songs, and it shouldn't take listing every kind. Cause: with no language asked, no language was looked at, and stores
file any dance song under "dance"; in a made-up library half of a techno list was Sinhala and Tamil. Now club kinds leave those out unless
the language is asked for, and other kinds put them after the rest. A broad word brings what goes with it (`genresWith:`), the
named kind first; styles and "only …" stay narrow. Nine more styles are known (melodic and hard techno, slap house, …). Known gap: a song whose
language can't be told (no lyrics found, title in English letters) can still slip in.

**Dance tracks with a few words (owner's correction, 2026-12-26; not yet tried on a phone).** The rule above also shut out DJ remixes of Sinhala
and Tamil songs, which are dance music with a line or two of the song. `YTMUIsClubTrack` lets those in: heard as club music, voice under 0.7
(measured on the owner's own files: remixes 0.01 to 0.66, sung songs 0.73 and up). A song not heard yet is listened to before it is turned away.
"Song DJ Remix", mashups and bootlegs now count as remixes without brackets too. New remixes (not theirs yet) still need "remixes" in the request or the setting.

**Ready-made options (owner's wish, 2026-12-26; built 2026-12-29, not yet tried on a phone).** Play now, cards made from what they listen to, every setting open to change,
and Pick and mix without typing: `2026-12-28-ready-made-options.md`.

## 14. Your Musicx, as far as it can go (pictures approved 2026-12-25, being built)

Four parts, in this order, each pushed when its checks pass.

1. **New look, Listening, taste, privacy and the microphone (built 2026-12-25, not yet seen on a phone).**
   - `YTMUListening` works out hours, bars, artists and songs per week, month and all time from the
     listening log. `YTMUTaste` keeps what someone set themselves (less, normal, more, never) apart
     from what Musicx works out; new playlists follow both. `YTMUStart` is what a playlist can be
     made from without words: what they play, an artist, a blend, a song.
   - A thing said for **Never play** is refused, with why, when it can't be told from other wishes.
   - Listening privately and forgetting also hold for the test log and for YouTube Music's history
     as Musicx reads it.
   - The pages share one kit: `MXPage` (page, rows, bars, sheets, picking from a list) and
     `MXPictures`. The listening look is `MXTalkCard`, around `MXTalk`.
   - **To check on a phone:** iOS's two permission questions, the music pausing and going on, how
     well songs and artists are understood, and all the new pages.
2. **Library (built 2026-12-25, not yet seen on a phone).**
   - `YTMUShelf` sorts what they have into places (a genre, a decade, a corner of the map, details
     missing); any of them can be put together. It is worked out from what's on the phone, off the
     main thread, and again every few seconds while songs are analyzed.
   - `YTMUSongFixes`: what someone corrects is kept in a file of its own (`fixes.plist`), by
     recording, so it holds for every copy and no lookup or AI answer replaces it. It is shared by
     the accounts on a phone, like all song details.
   - `YTMUSongCard` is what the page of one song says. A song with no details yet is looked up when
     its page opens.
   - Pausing the analysis is kept per account; playing again while it's still stopping starts it
     again after.
   - The old "Your library" screen and the facts only it showed are gone.
   - **To check on a phone:** all the new pages, and the title that appears in the bar on scrolling.
3. **Ask box and AI (built 2026-12-25, not yet seen on a phone).**
   - `YTMUAsk` answers questions and makes changes from plain words, several at once, each with its
     own undo. What can't be taken back is asked first. `MXAskHands` is what it can do in the app;
     `MXAskPage` is the page and the box on every other one.
   - `YTMURules` keeps the rules to always remember and the owner's own words, per account. A rule is
     only taken when it is understood; a request that says otherwise goes before it.
   - `YTMUReading` is what Try it shows. `-[YTMUVibeQuery points]` is a request as short pieces, and
     can serve the chips of section 13.
   - A key added only for "when it can't answer" doesn't become the AI in use.
   - Talking over a page (`MXTalkOver`) is now one thing, shared with changing a playlist.
   - Not understood yet, and said so: "is this song Tamil", "play the song I played most this week",
     "which songs did I add last month".
   - **To check on a phone:** all of the new pages, the keyboard and the microphone on them.
4. **Settings (built 2026-12-25, not yet seen on a phone).**
   - `YTMUSongChanges`: how long, on the beat or not, silence, the last few changes, and pairs that
     sounded wrong. The planner (`mx_change`) takes them as facts, so it stays testable by itself.
   - `YTMUUsual`: how new playlists start out, per account. A request goes before the rules, the
     rules before this.
   - `YTMUBackup` makes and reads the file; `MXBackups` is the pickers, the share sheet and the
     weekly one. One brought back is put aside first and takes its place in `+load`, before
     anything has read the old files; each step can be interrupted.
   - The weekly backup goes to a folder the owner picks, not the app's own, which iOS deletes with
     the app.
   - `MXSettingsTab`, `MXChangesPage`, `MXNewPlaylistsPage`, `MXKeyPage`, and the first steps in
     the new look.
   - **To check on a phone:** whether iOS's file and folder pickers open in a sideloaded app, a
     backup brought back after closing the app, the colour following the songs, and every new page.
5. **Missing details and wrong languages (owner's report, 2026-12-26; built, not yet seen on a phone).**
   - Missing: a song's kind and sound came from Deezer only, which lacks many Sinhala songs, remixes and
     uploads, or has them under another name. Now it's looked for under every artist and, for an upload, both
     ways round; and what Deezer lacks is heard from the middle of YouTube's own copy (`YTMUSongAudio`; the
     phone can't open WebM, so `mx_caf` puts its sound in a file it can). The kind then comes from what was heard.
   - Wrong language: the library, the song page, the ask box and the taste page believed the phone's language
     reader, which takes Tamil or Sinhala in English letters for Indonesian or Finnish. All of them now use the
     same check as playlists (`YTMUSongLanguage`), with small words of ten more languages. Lyrics could also be
     another artist's song of the same name; the artist and the length must fit now.
   - Songs saved before are looked up once more by themselves (`looked` in the saved file). What was heard stays.
   - YouTube is asked for one song at a time, and after three refusals in a row not for an hour.

6. **More hidden cases in names and languages (2026-12-26).** 81 made-up titles against what a service might
   answer: 43 of the first 73 came out right before, now all but four that are right for words (a remix has the
   same words). Found and fixed: a title that only starts the same, another part, another language's version and another remix
   were taken for the song; uploads with "Full Video Song" and film names weren't found; "Birthday" was cut out of titles ("hd").
   Karaoke and instrumentals no longer get the sung one's words. A title that says its language ("Tamil Version")
   settles it, and short words no longer pass with whatever the phone's reader guessed. Every saved song's match is checked once more; another
   song's details and sound are thrown away and found again.
