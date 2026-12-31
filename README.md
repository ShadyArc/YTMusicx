<h1 align="center">YTMusicX</h1>

<p align="center">
  <b>YouTube Music on iPhone, with playlists made for you and song changes mixed like a DJ would.</b>
</p>

<p align="center">
  <a href="#what-it-does">What it does</a> ·
  <a href="docs/GUIDE.md">The full guide</a> ·
  <a href="#build-it-yourself">Build it</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#credits">Credits</a>
</p>

<p align="center">
  <img src="Resources/musicx.webp" width="800" alt="Three Musicx screens: the start screen with Play now and ready-made cards, a card with everything in it that can be changed, and the songs that fit it.">
</p>

<p align="center"><sub>Drawn previews with made-up songs, not screenshots.</sub></p>

YTMusicX is a tweak for the YouTube Music app. It adds **Musicx**: a playlist maker that knows what you listen to, a page about your own music, and smooth song changes. It works on your phone, without an account of its own and without a subscription. It's built on [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) and [MaxMusic](https://github.com/Mark02-2012/MaxMusic), so what those add is in here too.

## What it does

### Play something right away

**Play now** starts your songs for this time of day in one tap. Under it are cards made from what you play and like: your kinds of music, two of them in one mix, songs you loved and lost, something for the gym or the drive. Tap ▶ on a card to hear it. Nothing is saved unless you want it.

### Make any playlist

- **Say it or type it**, the way you'd tell a friend: "45 min gym mix, start slow, go crazy in the middle", "one song per artist", "underrated 90s R&B", "deep house but no vocals".
- **Or only tap.** Pick the kind, feel, singing, years, language, speed and length, and see how many of your songs fit as you go.
- **Or start from something:** the song that's playing, a playlist you have, up to six artists, or a mix in parts with a warm-up, a peak and a cool-down.
- **What you ask for is what you get.** Every song is checked against every part of the request. When too few fit, the list is shorter and says so, instead of being filled with songs that don't.
- **Change anything after:** swap, keep, remove, drag, undo, or say "swap the slow ones" or "make it 1 hour". Then play it or save it to your library.

### Smooth song changes

Songs with a steady beat and about the same speed are mixed on the beat, so there's no gap and no jump. Other pairs get a short fade. Playlists are put in an order that mixes well. Albums play as they were made.

### Your Musicx

Your profile picture opens a page about your music: what you listened to and for how long, your taste (which you can change), a map of how your songs feel, details you can correct, rules for every new playlist, and a backup of all of it. Every account on the phone has its own.

### From YTMusicUltimate and MaxMusic

No ads, background playback, downloads with their own tab and offline playlists, SponsorBlock, a true-black theme, playback speed, seek buttons, lyrics you can select, a volume bar, and switches to hide tabs and buttons you don't use. These have their own settings in the account menu, apart from Musicx.

**[Read the full guide](docs/GUIDE.md)** for everything Musicx does and how it works.

## First steps

1. Open YouTube Music, sign in, and tap ✨ in the top bar.
2. Let Musicx look through your library. A big one takes about 10 to 15 minutes, once.
3. Optional: add a free [Gemini key](https://aistudio.google.com) or a Claude key under **Your Musicx > AI**, for better understanding of loosely worded requests. Without one, your phone reads them by itself.

Musicx works before all that's done, but it has to guess more.

## Build it yourself

You need a decrypted YouTube Music `.ipa` and a **direct** download link to it. This repo doesn't contain the app. For Dropbox, change `dl=0` at the end of the link to `dl=1`.

**With Codemagic**

1. Add this repo (or your fork) as an app in [Codemagic](https://codemagic.io).
2. Under **Environment variables**, add `IPA_URL` with your link, in a group named `ipa_settings`.
3. Start the **Musicx IPA** workflow. The finished app is under the build's **Artifacts**.

**With GitHub Actions**

1. Fork this repo. In **Settings > Actions > General**, allow workflows to read and write.
2. Under **Actions**, open **Build and Release YTMusicUltimate and MaxMusic**, tap **Run workflow**, paste your link and pick any [extra tweaks](#extra-tweaks).
3. The finished app is a draft under your fork's **Releases**.

Then install the `.ipa` with the sideloading app you use.

If a build fails, the link is almost always why: it has to download the `.ipa` file itself, not open a page about it, and the app has to be decrypted.

### What you need

- iOS 13 or later. Mixing songs on the beat needs iOS 14.5.
- Room for the models that ship inside: about 90 MB.

### Extra tweaks

The GitHub Actions build can put these in as well. They're off unless you tick them.

| Tweak | What it adds | By |
|---|---|---|
| [Return YouTube Music Dislikes](https://github.com/PoomSmart/Return-YouTube-Music-Dislikes) ([the version used](https://github.com/Mark02-2012/RYMD-MaxMusic)) | Dislike counts | PoomSmart, Mark02-2012 |
| [YTMABConfig](https://github.com/PoomSmart/YTMABConfig) | YouTube Music's hidden test switches | PoomSmart |
| [YouMusicPiP](https://github.com/PoomSmart/YouMusicPiP) | Picture in picture for videos | PoomSmart |
| [VolumeBoostYT](https://github.com/VasirakCalgux/VolumeBoostYT) | Louder than the normal maximum, with gestures | VasirakCalgux |
| [Last.fm Scrobbler](https://github.com/ImMALWARE/ios-yt-music-last.fm) | Sends what you play to Last.fm | ImMALWARE |

## Privacy

There's no Musicx server. What you listen to, your taste and your playlists' history stay on your phone.

To know your songs, Musicx looks them up by title and artist at Deezer, LRCLIB and MusicBrainz, and searches YouTube Music. Two things send more, and only if you use them:

- **An AI key** sends your requests and song titles to Google or Anthropic. On Gemini's free tier, Google may use them to improve its products. The key itself is kept in the iOS Keychain.
- **The microphone** uses Apple's speech recognition, which may send what you say to Apple.

**Listen privately** learns nothing while it's on, and **Forget something** takes back a day, an artist, a song or everything.

## Something not working?

Tell us in [Issues](https://github.com/ShadyArc/YTMusicx/issues): what you did, what happened, and your iOS and YouTube Music versions. The test log helps too, but read it before you post it, because it has the names of songs you played.

## Credits

- [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) by [dayanch96](https://github.com/dayanch96) and [ginsu](https://github.com/ginsudev), which all of this stands on
- [MaxMusic](https://github.com/Mark02-2012/MaxMusic) by [Mark02-2012](https://github.com/Mark02-2012), the fork this one started from; its downloads tab, offline playlists and player are credited there to Ilhamaji
- The makers of the [extra tweaks](#extra-tweaks), and [PoomSmart](https://github.com/PoomSmart) for the YouTube headers

The models inside:

- **Discogs-EffNet** and its classifiers, by the [Music Technology Group](https://essentia.upf.edu/models/), Universitat Pompeu Fabra: [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/), so not for commercial use
- **[Beat This!](https://github.com/CPJKU/beat_this)** by Francesco Foscarin, Jan Schlüter and Gerhard Widmer, JKU Linz: MIT
- **[GTE-small](https://huggingface.co/thenlper/gte-small)** by Alibaba DAMO Academy: MIT

The guide says more about [what each one does and the data behind it](docs/GUIDE.md#the-music-model).

## License

[GPL-3.0](LICENSE). The models keep their own licenses, listed above.

YTMusicX is an independent project. It isn't made, approved or supported by Google or YouTube. YouTube and YouTube Music are trademarks of Google LLC, and the other names belong to their owners.
