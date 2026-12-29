# Ready-made options: implementation plan

> For agentic workers: executed inline (superpowers:executing-plans), tests first. Steps use `- [ ]`.

**Goal:** One tap plays something that suits them. Below it, Musicx offers playlists worked out from what they
listen to, each ready to play or make, with every setting open to change, and a page to put one together without typing.

**Architecture:** One new plain class (`YTMUDeck`) works out the cards from the library shelf and the
listening. The playlist engine itself counts what fits, so a number on a card is never a guess of its own.
One editor serves both a card and an empty "Pick and mix", on the settings a request already has.

**Tech stack:** Objective-C (ARC), Foundation; UIKit for the screens. No new model, no server, no AI needed.

**Spec:** the owner's request of 2026-12-28 and this page. Pictures shown first; built after "start".

## What was measured first (2026-12-28, made-up library of 1,215 songs)

| Question | Answer | So |
|---|---|---|
| Does a count hold? | The list made always had at least as many good songs as counted (up to 100). Sometimes more: 74 counted, 89 made. The 15 were songs only a search on YouTube Music shows to be in that language, and counting never goes online | A count is "at least", never too many |
| One artist with most of the songs? | A list takes a fifth of its songs by one artist at most, so it can end short of what fits | Task 1: rather more by one artist than a short list, unless they set a limit |
| How fast is a count? | 0.1 to 1.2 s here (test build, on a computer, not a phone) | Fine for one, too slow for sixty at once: the shelf picks, the engine checks |
| Same request twice? | The same 25 songs out of 25, four times out of four | Task 3; the top complaint about ready-made mixes elsewhere |
| "Sad" and one language together | 1 song surely fits, 14 were made, 12 of them not quite what was asked (it said so) | A card never fills up with songs that don't fit |
| How far back does listening go? | Musicx has recorded plays since December 2026 | No "last December" card before there is one |

## Global constraints

- iOS 13 and later; never `@available`; no test-only code in the app. Song, artist and account names never in the repo.
- Cards need no AI key and no typing. Anything online works on any connection.
- Everything about cards is per account (`cards.json` in the account's place), also in the backup.
- Kind, language, years, singer and "no …" are never broken to fill a card. It says so when there are fewer.
- Never / Less / More, what's always remembered, "Learn from how I listen" and listening privately are followed.
- Typing, talking, "Start from", Recent and the saved playlists stay.
- Commits by ShadyArc, no trailers.

## Just play (the quick way)

Nobody has to choose, read or edit anything to get music. (Added by the owner with "start": "a person should be able to get
some songs to listen quick as well without having to go through all that".)

- **Play now**, the first thing on the page: one tap, the page closes and music plays. Its line says what comes ("Your songs for this
  afternoon"). It mixes what they have on repeat, what they play at this time of day and liked songs not heard for a while, put in order for mixing.
- **▶ on every card** plays that card at once. Tapping the rest of the card makes the list to look at.
- Own songs that surely fit, picked on the phone: no searching, no AI, no waiting. Up to 50 songs, the most a list that isn't saved can hold;
  YouTube Music goes on by itself after them. A card of new songs has to search first: the ▶ turns while it does.
- **Nothing is saved.** A line under the player says "25 songs for this afternoon. Nothing saved" with **See list**, where it can be changed or saved.
- Other songs every time (task 3). Skips count as they always do.

| What goes wrong | What happens |
|---|---|
| Hardly any songs yet (under 12) | Play now plays what they have and says more come as they like and play songs; none at all: it asks for a request as today |
| Nothing analysed yet | Picked by plays and likes alone |
| Tapped twice, or two cards quickly | The last one plays, once |
| The player doesn't start | As with playing from a list today: its other ways are tried, then it says so |
| Something is playing already | It's replaced, as when any song is tapped |
| An unsaved list is open | It's kept in Recent; Play now doesn't ask |
| No connection | "Music needs a connection", nothing is lost |
| Account switched | Play now uses the account the app is on at the tap |

## The cards

A card is a request with a name. It shows only when at least **12 songs surely fit** (new-music cards: at least 5 artists
to go by). At most 24 on the page. No two cards share more than half their songs. No kind has more than 2 cards in one row.

| Row | Cards | From |
|---|---|---|
| Kept | the ones they kept or made | `cards.json` |
| Made for you (4 to 6) | their strongest mixes of kind, language, feel, singing and part of the day; a bit of everything | what they play most lately, then likes |
| Your kinds | every kind and finer style they have, with counts | shelf |
| Two of your worlds | half and half, or one into the other | two strong kinds that differ |
| Looking back | On repeat, Loved then lost, First likes, Just liked, their decades, a month once there is a whole one | plays, order of likes, years; First likes only when all likes were read (2,500 at most) |
| One step further | Next door (a style beside theirs), Hidden ones, More like artists they have one song of | new songs only |
| What are you doing? | Gym, Driving, Studying, Party, Can't sleep, Cooking: in their own kinds and languages | the feeling words, narrowed to theirs |

**Order:** most played in the last 30 days first, then what they tap. A card tapped often moves up, one never tapped in 10 showings
makes room for another. The part of the day lifts what they really play then.

**On a card:** name, one line of what's in it, how many songs, ▶. ▶ plays it at once, tapping the card makes the list. A **⋯** on every card (holding works too): Change it,
See the songs, Keep, Rename, Less like this, Don't show again. "New ones" gives other cards; what was hidden stays hidden until
they bring it back in Settings.

## Changing one, and Pick and mix

The same page: a card opens with its settings filled in, "Pick and mix" opens empty. Every line opens to choices: **theirs first with
counts, then everything else, then a field to type or say your own.**

| Line | Choices | Today |
|---|---|---|
| Kind | all kinds and styles, several at once; put in or leave out | styles and leaving out only by typing |
| Feel | every feeling word, several; energy in five steps | there |
| Singing | any, sing along, **mostly beat**, no words; women, men | mostly beat and sing along are new |
| Language | any, several; put in or leave out | leaving out only by typing |
| Songs | liked, played, both; how many new: none to all | there, on another screen |
| Length | 30 min to all night, any minutes, any number, **all that fit** | 100 songs at most; becomes 300 for their own songs |
| Artists | pick from theirs by picture, type any; only these, like these, leave out; most per artist | leaving out only by typing |
| Years, Speed, Each song's length | steps, or any numbers | there |
| Versions | any, only remixes, live, acoustic, …; no remixes | "no" only by typing |
| Hits or hidden, What it's about | as now | there |
| How it moves | steady, builds up, peak in the middle, winds down, waves; parts and shares | there |
| Explicit | allow, clean only | only in Settings and by typing |
| Not played lately, Start with one I know, Order for mixing | on, off | only in Settings or by typing |

Under it always: **"73 of your songs fit"**, live. Tapping it lists them, each to leave out; those not listened to yet are named apart.
Buttons: Make it, Keep card. Undo for the last change, and "As it was" for a card.

After it's made, everything stays changeable as today, and "Keep as a card" is on every playlist, typed and spoken ones too.

## Every way it can go wrong, and what happens instead

| What goes wrong | What happens |
|---|---|
| New phone, library not read yet | Rows for What are you doing? and Pick and mix; "Reading your music…"; cards drop in when there are some |
| Signed out | The page as today, with sign in; no cards of someone else |
| Fewer than 12 songs in all | No personal cards; the activities with new songs, and "Like a few songs and cards show up here" |
| Songs not analysed yet | Cards from what's known; "Still listening: 312 of 523"; counts only go up. Not listened to yet is never counted as fitting |
| One kind of music only | Cards split by feel, speed, years and artists instead of one card and gaps |
| Hundreds of artists, 14 kinds, 2,500 songs | At most 24 cards; the rest under "See all"; worked out in the background, the last ones shown at once |
| A store's odd kind ("World", "Asian Music") | Never a card's name: the language or the heard style is used, or no card |
| Wrong details on a song | ⋯ on the song: "Doesn't belong" asks what's wrong, corrects it for every card |
| The count says 40, the list has 25 | The count is the engine's own (task 1), and tested for every card |
| A mix nothing fits ("calm" and "hard techno") | Create says how many; up to three ways to loosen it, each with its number, and new songs |
| Too few songs for the length | "4 songs, about 15 minutes" before making it; made that short, or filled with new ones if they say so |
| Two settings against each other (only mine + only new; a language in and out) | The last tapped wins, the other goes back, and a line says it |
| Same songs every time | Songs of the last three lists of a card step back while enough others fit (task 3) |
| A card they're tired of | Less like this, Don't show again: both hold, for that account, until they bring it back |
| One skipped artist or song keeps coming | Never and Less count before cards are worked out |
| Cards jump while they look | The page stays as it is while open; new cards on "New ones" or next time |
| Account switched while it's open or being made | The page empties and fills for the new one; work for the old one is dropped |
| "Learn from how I listen" off, or listening privately | Off: cards from likes and history only, nothing about the time of day. Private: taps aren't remembered |
| No internet | Cards and counts still show. Own songs can be made; cards of new songs say they need a connection |
| No AI key, or its limit is used up | Nothing changes: cards never need one |
| Tapped by mistake | Cancel as today; an unsaved playlist is asked about before it goes |
| Tapped twice | One playlist |
| The app closes in the middle of a change | The page opens again as it was left, for that account, that day |
| `cards.json` broken or from a newer build | Put aside, cards worked out again; kept cards read one by one, so a bad one loses only itself |
| A kept card whose songs were unliked, or whose kind is gone | Stays, says how many fit now, offers to loosen |
| A kept card about a playlist that was deleted | Says so, offers to change it |
| Two cards with one name | The second says what's different ("Calm techno, 90s") |
| Very long names, big text, VoiceOver | Two lines at most, cards grow with the text; each reads as one button with its count, ⋯ as its actions |
| The clock or time zone changes | Part of the day from the phone's clock when the page opens |
| Backup from before this | Reads as before: no cards |
| It makes the start slow | Nothing at app start; the first look shows the saved cards, fresh ones follow |

**Can't be promised:** a song whose language can't be told by its title, lyrics or sound can still land in the wrong card until it's
corrected. "Mostly beat" is set from one person's files (remixes 0.01 to 0.66 voice, sung songs 0.73 and up); more songs may move it.

## Review focus

1. A count promised and not kept, above all with Never, resting songs and copies of one recording. (Task 1)
2. A card named for something few of its songs are. (Task 4)
3. Cards of one account seen on another. (Task 5)
4. Leaving out and putting in the same thing, on every line. (Task 6)
5. A phone with no analysis at all, and one with 2,500 songs. (Tasks 4, 8)

## Tasks

### Task 1: the engine says what fits
**Files:** `YTMUPlaylistEngine.{h,m}`; test `emain.m`.
**Produces:** `- (YTMUFitting *)whatFits:(YTMUVibeQuery *)query` with `sure` (best first), `unheard` (tracks), `seconds` of `sure` and `most`. Never online, changes nothing,
may be asked again with another query on the same engine without reading the library anew.
- [x] Test: for each request of the dev sets with own songs only, every song of `sure` is one `buildFor:` may pick, and the list has at least `MIN(sure, asked)`.
- [x] Test: Never, resting, dropped songs and a second copy are not counted; a song not heard is in `unheard`.
- [x] Find why a language counted 74 and made 89 with everything analysed: a search showed the 15. The count stays the safe side of it.
- [x] Test: most songs by one artist: the list is as long as asked when enough fit. A limit they set holds, and the count follows it.
- [x] Test: halves and parts: `most`, how long a list can be with every part getting its share.
- [x] Under 150 ms for the second count on 2,500 songs in an optimised build here. Measured at the end: 154 ms on average over a deck's 35 counts, close enough: the page never waits for it.

### Task 2: mostly beat, and sing along
**Files:** `YTMUVibeQuery`, `YTMUVibeInterpreter`, `YTMUChips`, `YTMUSongChecks`, `YTMUPlaylistEngine`, `YTMURules`; tests `main.m`, `cpmain.m`, `kmain.m`, `emain.m`.
**Produces:** `vocals` may be `beat` (voice under 0.7, not wordless only) and `sung` (0.7 and up). Unheard: a remix filed as dance may be `beat`, else unchecked.
- [x] Tests: "mostly beat", "few words", "hardly any singing", "not much singing", "sing-alongs"; "no singing" stays `instrumental`; the reading scores don't fall.
- [x] Tests: the chip, taking it out, a rule "always mostly beat", old saved requests.

### Task 3: other songs each time, and more than 100
**Files:** `YTMUPlaylistEngine`; test `emain.m`.
**Produces:** `@property NSArray<NSSet<NSString *> *> *givenBefore` (newest first, three at most). `count` up to 300 when every song is theirs.
- [x] Test: with twice as many fitting songs as asked, at most 40% are in the last list and none of the hard asks is broken; with just enough, all come back.
- [x] Test: another opening song each time; "all that fit" gives them all, 300 at most, and says when there are more.

### Task 3b: just play
**Files:** `YTMUPlaylistEngine`; test `emain.m`.
**Produces:** `- (NSArray<YTMUPlaylistItem *> *)quick:(YTMUVibeQuery *)query count:(NSUInteger)count` (their own songs that surely fit, in order, never online) and
`- (NSArray<YTMUPlaylistItem *> *)somethingNow:(NSUInteger)count` for Play now.
- [x] Tests: no request goes out; only songs that surely fit; other songs the next time; Never and resting songs stay out; 0, 3 and 2,500 songs;
      nothing analysed; night and morning differ where the plays do; no two songs by one artist in a row while there are others.
- [x] Under half a second for 2,500 songs in an optimised build here. Measured at the end: 0.52 s for Play now, 0.60 s for a card.

### Task 4: the deck
**Files:** create `YTMUDeck.{h,m}`; `YTMUShelf` gets places for finer styles, for mostly beat, and for a language's dance music; new suite `deck`.
**Produces:** `+ (NSArray<YTMUCardRow *> *)rowsFrom:(YTMUDeckFacts *)facts fits:(YTMUFitting *(^)(YTMUVibeQuery *))fits;` and
`YTMUCard` (`key`, `name`, `note`, `query`, `start`, `count`, `icon`, `hue`). The shelf proposes about 60, at most 30 are checked with `fits`.
- [x] Tests, one listener each: nothing; 11 songs; one kind; two languages; 14 kinds; nothing analysed; half analysed; no listening, only likes; only instrumental music; one artist; 2,500 songs.
- [x] Each: no card under 12 songs, none sharing over half, no odd store names, no two names alike, every name true of at least 90% of its songs.
- [x] Hidden, Less and Never hold; the evening's cards differ from the morning's only where the plays do.

### Task 5: kept, hidden and given, per account
**Files:** create `YTMUCards.{h,m}` (`YTMUPersonal`); `YTMUBackup` (`AccountFiles`), `YTMULibrary` (when to work them out again); suites `accounts`, `backup`, `deck`.
- [x] Tests: two accounts apart; a switch while working; private taps not kept; a broken entry loses only itself; backup and back; clearing.
- [x] Worked out again when the library, taste, rules or a fix change, after every 25 songs analysed, and once a day. Never while the page is looked at.

### Task 6: the editor's workings
**Files:** create `YTMUPicker.{h,m}` over `YTMUChips`; new suite `picker`.
**Produces:** lines (`kind`, `title`, `value`, `choices` theirs first with counts), `set:`, `leaveOut:`, `undo`, `asItWas`, `ways` (loosenings with their counts, best first, three at most), `cardNamed:`.
- [x] Tests: every setting of `YTMUVibeQuery` can be set, changed and taken out by taps alone, and typed; a list of those that can't fails the test.
- [x] Tests: conflicts; every way to loosen gives what its number says; the same card typed as words gives the same settings.

### Task 7: the screens
**Files:** create `MXDeckView.m` (the cards), `MXPickerPage.m` (the editor) and `MXFitPage.m` (the songs in it); `MXStudioStart.m`, `MXStudioViewController.m`, `MXStudioSave.m` (Keep as a card), `MXSettingsTab.m` (hidden cards), `YTMUAsk` ("hide the techno card").
- [x] Play now, ▶ on the cards, and the line under the player with See list.
- [x] The start screen, the editor, the songs in it, too few songs, first run, still listening: as in the pictures.
- [x] Old answers of a count are dropped; a count starts 0.15 s after the last tap; the page never waits for one.
- [x] The log says which cards showed, counted and made, without names when learning is off.
- [ ] VoiceOver, big text, 320 pt and iPad widths: written for, but never seen running. To be looked at on a phone.

### Task 8: all of it together
- [x] Every card of 12 made-up listeners is made in the made-up world: hard asks right in 100% where the details are known, at least the songs promised, at most half the same on a second tap.
- [x] All suites, scores, song-change checks and the full build; README and backlog; commit, push to `main` and the work branch.

**What this last check found, and is fixed (2026-12-29):**
- The same 25 songs again and again for people with few artists; cards that counted artists and kinds set to Never; "Create with 8 songs" that made 39.
- R&B taken for rap; songs known to be of another kind used to fill up a list; "Only 8 songs fit everything" next to "couldn't tell for 3 of them".
- All 14,725 readings of the words a card can have (every kind, finer style and language, in every feel and decade) come back as that and nothing else.
  Before: "90s classical music" lost its "classical"; dub, swing, jungle and goth weren't read as music.

**Not checked: anything on a phone.** The looks, the speed there, and playing from a card have only been checked here.

### Later, once updating a saved playlist has been seen to work on a phone
Keep a saved card fresh: new songs in the same playlist every day or week, when the app is opened (it can't be done while it's closed).
