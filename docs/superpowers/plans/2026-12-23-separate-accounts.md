# Separate accounts: implementation plan

> For agentic workers: executed inline (superpowers:executing-plans). Steps use `- [ ]`.

**Goal:** Each YouTube Music account on a phone keeps its own likes, history, listens and
playlists in Musicx, and Musicx switches to the right ones by itself. What it knows about songs
stays shared.

**Architecture:** One new class knows who's signed in and gives every personal store its place on
disk. The first account keeps today's files where they are; every other account gets a folder of
its own. The personal stores become one object per account, so work that started for one account
can only ever write to that account.

**Tech stack:** Objective-C (ARC), Foundation; Logos hooks already in `Source/AIPlaylist.x`.

**Spec:** `docs/superpowers/plans/musicx-backlog.md` §9 (agreed 2026-12-21). Full plan asked for
2026-12-23.

## What's kept where

| Per account | Shared by every account on the phone |
|---|---|
| liked songs and history (`library.plist`), when each like was first seen, unliked songs | song details and what the music model heard (`features.plist`) |
| listens, skips, songs tried out (`listens.json`) | beats and bars for song changes (`beats.plist`) |
| recent requests (`memory.json`) | how fast YouTube starts songs, where it shows the next song |
| their playlists' names (`playlists.plist`), playlists Musicx made | AI keys, model choice and limits (owner's choice) |
| whether the library analysis was started | switches in Your Musicx, the welcome |
| profile picture and the colour taken from it | the test log |
| in memory: the studio's open playlist, picks from the home page, known artists | |

## Global constraints

- iOS 13 and later; never `@available`; no test-only code in the app.
- **Nothing is lost.** No step moves, converts or deletes a file from an older build; the first
  account goes on using them.
- **When it isn't sure who's signed in, it never mixes:** it waits, or keeps the old copy.
- Account ids are stored only as a salted SHA-256 (first 16 hex digits). The test log says only
  "the same account" or "another account" and how it was told, never an id, name or email.
- The sign-in token still goes only to YouTube Music.
- Commits by ShadyArc, no trailers. Commit after each task; push to `main` and the work branch only
  after task 7, since every push to `main` can be built.

## What's known, and what only a phone can show

Known from this repo's code and two public libraries (yt-dlp 2026.12.12, ytmusicapi 1.12.4):
- Web-form replies carry `responseContext.mainAppWebResponseContext.datasyncId`:
  `<channel>||<user>` on a second channel, `<user>||` on the main one. It tells accounts and
  channels apart without a name or email.
- A second channel is chosen with an `X-Goog-PageId` header (yt-dlp) or `context.user.onBehalfOfUser`
  (ytmusicapi). Musicx sends neither today, so on a second channel it probably reads the main
  channel's library.
- The app's token changes from time to time for the same account, so a new token means "check", not "switched".

Not proven until a phone log shows it:
- that the web form gives `datasyncId` when asked with the app's token instead of cookies;
- that the app sends `X-Goog-PageId` for a second channel;
- what the app requests while signed out.

So there are two ways to ask (task 2), and if neither works Musicx stays exactly as it is today
and the log says what the replies had. One build answers all three.

## Files

- Create `Source/AIPlaylist/YTMUAccount.{h,m}`: who's signed in, the places, the list of accounts.
- Modify `Source/AIPlaylist.x`, `YTMUInnerTube.{h,m}`: see every sign-in, ask who it is.
- Modify `YTMUListenLog`, `YTMUTasteMemory`, `YTMULibrary` (all in `Source/AIPlaylist`): one per account.
- Modify `Source/Musicx/MXDreamUI.m`, `MXStudioViewController.m`, `MXSettingsController.m`,
  `MXLibraryViewController.m`, `Source/Musicx.x`: show the right account.
- Tests: a new `account` suite beside the six Linux suites (`itest/`), with a fake YouTube that answers by token.

## Review focus

1. The token refreshes in the middle of a song: the play isn't cut in two or counted as a skip. (Task 3)
2. The account switches while the library is being read: that read is thrown away. (Task 4)
3. A second account with about as many likes: the first one's likes aren't marked as unliked. (Task 4)
4. No internet at start: the last account's data shows, and plays go to the right account once it's known. (Task 3)
5. A → B → A quickly: A's newest listens are still there. (Task 3)

---

### Task 1: Who's signed in, and each account's place

**Interfaces, produced:**
```objc
@interface YTMUAccountPlace : NSObject            // one per account, kept while the app runs
@property (nonatomic, readonly) NSString *name;   // "" the first account, "accounts/<16 hex>" others
- (NSString *)pathFor:(NSString *)file;           // nil when signed out: nothing is read or saved
- (NSString *)keyFor:(NSString *)key;             // "MXLikeDates", or "MXLikeDates.<16 hex>"
- (id)personal:(Class)cls;                        // this account's one object of that class
@end
@protocol YTMUPersonal
- (instancetype)initWithPlace:(YTMUAccountPlace *)place;
@optional
- (void)accountLeft;                              // save, stop
@end
@interface YTMUAccount : NSObject
+ (instancetype)shared;                           // initWithFolder: Application Support/YTMUAIPlaylist
- (instancetype)initWithFolder:(NSString *)folder;
@property (readonly) YTMUAccountPlace *place;     // now
@property (readonly) BOOL confirmed;              // this sign-in was checked
@property (readonly) NSUInteger known, switches;  // accounts seen on this phone; switches this run
+ (NSArray<NSString *> *)idsIn:(NSDictionary *)reply;  // "sync:…", "user:…"
- (void)signInChanged;                            // not checked yet
- (BOOL)confirm:(NSArray<NSString *> *)ids;       // YES: another account than before
- (void)cantTell;
- (void)signedOut;
- (NSString *)passWithin:(NSTimeInterval)seconds; // for reads: equal before and after = same account
@end
extern NSString *const YTMUAccountDidChangeNotification; // main thread, after a switch
```
`accounts.plist` (written atomically): `salt`, `last`, `accounts: [{name, ids (hashed), seen}]`.

- [x] **Step 1: failing tests** (`itest/amain.m`)
  - `idsIn:` web reply `"P1||U1"` → `sync:P1||U1`; `"U1||"` → `sync:U1||`; an accounts list with one
    `isSelected` item → that item's `datasyncIdToken`; no id → empty.
  - No account confirmed yet: place `""`, and `pathFor:@"listens.json"` is today's path.
  - First account confirmed → place stays `""`, `confirm:` returns NO, files untouched (same bytes and dates).
  - Second account → `accounts/<16 hex>`, returns YES, `switches` 1; the first again → `""`.
  - A new object on the same folder starts at the last account and knows both.
  - Two channels of one Google account (same user id, different sync id) → two places.
  - The same account by `sync:` first and `user:` later → one place, when one reply had both.
  - `accounts.plist` holds neither id as text.
  - `passWithin:20` offline, or with no sign-in seen, returns nil within 0.1 s.
  - `personal:` gives the same object each time for a place, another one for another place.
- [x] **Step 2:** run, see them fail.
- [x] **Step 3: implement.** Which account a reply means: a `sync:` id decides by itself; a `user:`
  id counts only when the reply has no `sync:`, and is added to an account only if no other has it.
  `passWithin:` returns `name#switches` once confirmed; `cantTell` with no account ever confirmed on
  this phone returns `?#0` (works as today); `cantTell` with known accounts returns nil. It returns nil
  at once, without waiting, when no sign-in was seen or the last check got no answer (offline), so the
  studio is never slower than today. Never called on the main thread.
- [x] **Step 4:** run, all pass; `run_all.sh` gets the suite. Commit.

### Task 2: Notice every sign-in and ask who it is

**Consumes:** task 1. **Produces:** `+[YTMUInnerTube noteRequest:]`, `+[YTMUInnerTube checkAccount]`;
every request Musicx sends carries the same `X-Goog-PageId` as the app's own (when it has one).

- [x] **Step 1: failing tests** (fake YouTube)
  - A request to `/youtubei/v1/browse` with token A → asked once who it is; token A again → not asked.
  - Token A2, same account → asked, `confirm:` returns NO, no notification.
  - Token B → `confirmed` is NO until the answer, then B's place and one notification.
  - A token seen only on `/account/accounts_list` while browse uses A → stays A (the account
    switcher may ask for each account in turn). With no token known yet, it's used, as today.
  - Page id added to the same token → another account; Musicx's next request carries the header.
  - Web menu without an id, accounts list with one → confirmed by the list. Neither → `cantTell`.
  - No answer (offline) → asked again after 5, 20 and 60 s, and at the next new sign-in.
  - The answer for A arrives after B's token was seen → ignored.
- [x] **Step 2:** run, see them fail.
- [x] **Step 3: implement.** The hook in `AIPlaylist.x` reads a request 0.3 s after its first header is set
  (then the token and page id are both there), once per request. Personal requests are `browse`,
  `next`, `player`, `search`, `music/get_queue` and `like/`. Asking: `account/account_menu` in the web form
  (its answer also has the picture's link), then `account/accounts_list` in the app's form.
  Web cookies, when there's no token, count as a sign-in of their own.
- [x] **Step 4: test log lines:** `Account: the same (told by: web menu; page id: no)`,
  `Account: another one, 2 known on this phone`, `Account: can't tell. Web menu had: <keys>; list had:
  <keys>`, `Account: signed out`. When it can't tell, also the names of the app's classes with
  "Identity" or "AccountManager" in them, once: the next way to try.
- [x] **Step 5:** all pass; compile check for iOS. Commit.

### Task 3: Listens and recent requests per account

- [x] **Step 1: failing tests** (listen log suite, two places)
  - A's listens, artists and stats don't show in B, and are back unchanged after A → B → A.
  - A play that starts while the account isn't confirmed is kept for the last account, marked `w`. Confirmed
    as the same → the mark goes. Confirmed as another → the play and its title move to that account.
  - Token refresh in the middle of a song → one play, right length, not a skip.
  - A real switch in the middle of a song → it's finished for the old account; dropped if it would
    count as a skip.
  - Recent requests: B's list is empty, A's is unchanged.
  - Older `listens.json` and `memory.json` load as before.
- [x] **Step 2:** run, see them fail.
- [x] **Step 3: implement.** `+shared` becomes `[[YTMUAccount shared].place personal:self]`; paths from
  the place; `accountLeft` finishes the song and saves. "Learn from how I listen" stays one switch for the phone.
- [x] **Step 4:** all pass. Commit.

### Task 4: Library, likes and playlists per account

- [x] **Step 1: failing tests** (real `YTMULibrary` and `YTMUInnerTube`, fake YouTube, UIKit stand-ins)
  - A has 100 likes, B has 100 others: after A → B → A, A has no unliked songs and its like dates are unchanged.
  - Token changes A → B halfway through a read: nothing is saved to either, the error says so, and the
    next read is B's.
  - Token refresh halfway through a read, same account: the read is kept.
  - B's first read doesn't touch A's `library.plist` (same bytes).
  - Songs both have are already analyzed for B: `analyzedCount` starts above 0 with no lookups.
  - An analysis running for A stops at the switch and carries on when A is back.
  - Playlist names: a playlist made for A isn't skipped in B, and the reverse.
  - Can't tell, no account ever confirmed: reads work as today. Can't tell with known accounts: the old copy is kept.
- [x] **Step 2:** run, see them fail.
- [x] **Step 3: implement.** One library per place. Every read of likes, history and playlists takes a
  pass first (up to 20 s) and again after; different or nil → thrown away. Inside an account's
  objects, others are found through `self.place`, never `+shared`. Keys through `keyFor:`: `MXLikeDates`,
  `MXUnlikedSongs`, `MXMadePlaylistIds`, `MXPreviewPlaylistId`, `YTMUAIPlaylistAnalysisStarted`. Off-screen
  handling only acts for the account signed in. A new account's analysis starts the way the first one
  did (its button, or after a first playlist), not by itself.
- [x] **Step 4:** all pass. Commit.

### Task 5: The screens follow the account

- [x] **Step 1: failing tests** for what isn't UIKit: `picksForYou` asked again after a switch;
  `learnArtistsFrom:` is empty after a switch; the settings text for one and for several accounts.
- [x] **Step 2: implement**, on `YTMUAccountDidChangeNotification`:
  - Studio: stops a playlist being made, closes the open or kept one (`sKept`), goes back to the request box,
    and says "You switched accounts, so this now follows this account's music." A request being typed stays.
    A playlist being saved during the switch is noted for the account it was made with.
  - Your Musicx and Your library: refresh. With more than one account known, the Listening tab adds
    "Each account on this phone has its own.", and both clear dialogs say "for this account".
  - Picture and colour: `look.plist` and `photo.jpg` in the account's place (the first account keeps
    today's). A known account's show at once. A new one starts neutral, then uses the link from the
    answer that told who it is; the top bar is read only when there's no link, 5 s or more after the
    switch, since it can still show the old picture. The "once a launch" menu read starts over.
- [x] **Step 3:** compile check; tests pass. Commit.

### Task 6: Signed out

- [x] **Step 1: failing tests:** 3 personal requests in a row without a sign-in → signed out; fewer, or one
  with a sign-in between → not. Signed out: no listens or library shown, nothing recorded or
  saved, song changes still work. Signed in again as A → A's data, nothing lost.
- [x] **Step 2: implement** with a place whose `pathFor:` is nil. The studio says "Sign in to YouTube
  Music to use your own music."
- [x] **Step 3:** all pass. Commit.

### Task 7: All checks, docs, push

- [x] Every Linux suite, the C tests, the simulated phone (song changes must not differ), iOS compile
  check, full build with no warnings, scan for private details.
- [x] README: accounts under "Your Musicx". Backlog §9: built, and what's still to be seen on a phone.
- [x] Push to `main` and the work branch.

## On the phone (about 5 minutes, two accounts)

1. **Before updating, switch to your main account.** What Musicx learned so far goes to the first account it sees.
2. Install, open, play a song for a minute. Your Musicx shows the same numbers as before.
3. Switch to the second account. Picture and colour change, listens are 0, the library isn't read yet.
4. Play two songs, then make a playlist.
5. Switch back. The first account's numbers are as they were.
6. Share the test log.

If you use a second channel on the same Google account, do steps 3 to 5 with it too.

## Built differently from the plan

- A place reads and saves its settings itself (`settingFor:`, `setSetting:for:`) instead of giving out keys.
- Sign-ins checked in this run are remembered in memory (never saved), so an app that uses two tokens for
  one account in turn isn't asked about each time.
- The colour is a setting of the account's place, not a `look.plist`; only `photo.jpg` is a file.
- Signed out is told by page requests only (`browse`): songs may be asked for without a sign-in.
- A request is read again when it's signed later than its first header.
- A playlist asked for while the sign-in is still being checked waits up to 5 s, then is made for whoever it is.
- The screens themselves are only compiled; their wording and decisions are tested.

## Limits

- Listens from two accounts that are already mixed can't be separated. They stay with the first account; clearing the
  listening log starts it fresh. Likes and history fix themselves at the next read.
- "In the account" means on this phone: nothing follows an account to another phone, and deleting the app deletes it all.
- A song change isn't affected by a switch: the beats are shared.
- Left out: a button to delete other accounts' data, and separate settings or AI keys per account.
