# Musicx setup and Your Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A one-time welcome with the two steps needed for good results (library analysis, AI key), a Your Library screen with live progress and facts, analysis that resumes on its own, and small bubbles in Musicx AI while a step is missing.

**Architecture:** Facts are computed by a pure Foundation class (`YTMULibraryInsights`) from the songs' features, so they can be tested on Linux. `YTMULibrary` gains state (counts without running, recent songs, time left, resume). The key prompt/check flow moves out of Musicx Settings into `MXKeyFlow` so the welcome, settings and Musicx AI share it. Three UI pieces use the existing MXDreamUI kit.

**Tech Stack:** Theos tweak, Objective-C (ARC) and Logos, UIKit, iOS 13+. Linux tests with GNUstep in the scratchpad harness.

**Spec:** `docs/superpowers/specs/2026-12-09-musicx-setup-and-library-design.md`

## Global Constraints

- iOS 13+, never `@available` (link error); no new frameworks.
- Look: `MXDreamBackgroundView`, `MXGlassView`, `MXGradientButton`, `MXGlassButton`, `MXProgressBar`, `MXGradientLabel`, `[MXDream rounded/fixedRounded:]`, `MXDream` colours; dark only.
- Copy says the steps are "needed for good results", never that Musicx AI does nothing without them.
- No popups after the welcome; reminders are small and stay in place.
- Commits by ShadyArc, no trailers; push to `main` and `claude/pensive-noether-i96f7w`.

## Review Focus

- Not signed in, or the library can't be read: Start must end with a clear reason (`problem`), not a spinner forever.
- YouTube Music's own startup screens: the welcome waits for an authorized request and an empty presentation stack; it never presents over another controller.
- Leaving the app mid-analysis: status reads "Paused" and the run resumes when the app is active again (when started and the switch is on).
- Small phones and big numbers: the count wraps instead of being cut; bubbles stack vertically, one per line.
- A key check finishing after its screen closed: the key is still saved and the result shown over whatever is open.

---

### Task 1: Library facts (`YTMULibraryInsights`) and a per-song lookup callback

**Files:**
- Create: `Source/AIPlaylist/YTMULibraryInsights.h`, `Source/AIPlaylist/YTMULibraryInsights.m`
- Modify: `Source/AIPlaylist/YTMUSongFeatures.h`, `Source/AIPlaylist/YTMUSongFeatures.m` (enrich)
- Test: `$SCRATCH/itest/insights_main.m` (GNUstep, with a `YTMUSongFeatures` stub)

**Interfaces (produces):**
```objc
@interface YTMUInsightRow : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSUInteger count;
@property (nonatomic) double share; // of the analyzed songs where this fact is known
@end

@interface YTMULibraryInsights : NSObject
+ (instancetype)insightsFor:(NSArray<YTMUSongFeatures *> *)songs; // uses analyzed songs only
+ (BOOL)isAnalyzed:(YTMUSongFeatures *)f;   // metadata, details and lyrics looked up
@property (nonatomic, readonly) NSUInteger analyzedCount;
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *genres;    // top 5, most first
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *decades;   // oldest first, "1990s"
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *moods;     // always 4, fixed order
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *languages; // top 4
@property (nonatomic, readonly) NSArray<YTMUInsightRow *> *artists;   // top 3 by songs
@property (nonatomic, readonly) NSUInteger artistCount;
@property (nonatomic, readonly) double averageBPM;                    // 0 = unknown
@property (nonatomic, readonly) YTMUSongFeatures *fastest, *slowest, *oldest, *newest;
@property (nonatomic, readonly) double explicitShare;                 // -1 = unknown
@property (nonatomic, readonly) NSUInteger instrumentalCount;
+ (NSString *)genreName:(NSString *)genre;              // display name
+ (NSString *)moodOf:(YTMUSongFeatures *)f;             // one of the four mood names
+ (NSInteger)yearOf:(YTMUSongFeatures *)f;              // AI year, else the album's, 0 = unknown
+ (NSArray<NSString *> *)factsFor:(YTMUSongFeatures *)f; // known ones only, in this order: BPM, genre, year, language, mood
@end
NSTimeInterval YTMUSecondsLeft(NSUInteger doneThisRun, NSTimeInterval elapsed, NSUInteger remaining); // -1 until 10 songs and 10 s
NSString *YTMUTimeLeftText(NSTimeInterval seconds); // nil when < 0
```
Mood names and order: `Happy & upbeat` (energy ≥ 0.55, valence ≥ 0.5), `Dark & intense` (energy ≥ 0.55), `Chill & warm` (valence ≥ 0.5), `Moody & mellow`.
Genre names: rap/hip hop, hip hop, hip-hop, rap, trap, drill → `Hip-Hop/Rap`; dance, electro, edm, electronic, house, techno → `Dance/Electronic`; alternative, indie, alt → `Alternative/Indie`; r&b, rnb → `R&B`; soul & funk, soul, funk → `Soul & Funk`; films/games, soundtrack, film score → `Film & Game Music`; latin music, latin, reggaeton → `Latin`; k-pop → `K-Pop`; indian music, bollywood → `Indian/Bollywood`; otherwise words capitalized. Counted by each song's first genre.

Enrich gains `each:(void (^)(YTMUSongFeatures *f))each`, called after a song this run looked up is recomputed; the old method calls it with nil.

- [ ] **Step 1: Write the failing tests** (`insights_main.m`): `analyzed_only` (an unanalyzed song is ignored), `genre_merge` ("rap/hip hop" + "hip hop" → one `Hip-Hop/Rap` row, count 2), `shares` (3 of 4 pop → 0.75), `decades` (1998, 2012, AI 2015 over album 2021 → `1990s`=1, `2010s`=2), `moods` (four names in order, counts), `tempo` (average of bpm>0; fastest/slowest songs), `languages` (en×2, es → `English` first), `explicit` (1 of 2 known → 0.5; none known → -1), `artists` ("Drake"/"drake" one artist), `facts` (`@[@"84 BPM", @"Hip-Hop/Rap", @"2018", @"English", @"Moody & mellow"]`), `time_left` (`YTMUSecondsLeft(5,20,100)` = -1, `(50,25,100)` = 50; text for 30 → "Less than a minute left", 420 → "About 7 min left", 3900 → "About 1 h 5 min left").
- [ ] **Step 2: Run, expect a link failure** (class missing).
- [ ] **Step 3: Implement** `YTMULibraryInsights.m`; language names via `NSLocale` (en_US display name), falling back to the code in capitals.
- [ ] **Step 4: Run the tests, all pass; run the interpreter, engine and client suites, all pass.**
- [ ] **Step 5: Commit** "Library facts for Your Library".

### Task 2: Library state in `YTMULibrary`

**Files:** Modify `Source/AIPlaylist/YTMULibrary.h`, `Source/AIPlaylist/YTMULibrary.m`

**Interfaces (produces):**
```objc
- (void)refreshCounts;          // background: saved copy + analyzed songs, no network; posts progress
- (BOOL)isComplete;             // total > 0 and every song analyzed
- (BOOL)wasStarted;             // pref YTMUAIPlaylistAnalysisStarted, set by every run
+ (BOOL)autoAnalyze;            // pref YTMUAIPlaylistAutoAnalyze, default YES
+ (void)setAutoAnalyze:(BOOL)on;
- (void)resumeIfWanted;         // started, switch on, not running, app active → analyzeInBackground
- (NSArray<YTMUSongFeatures *> *)recentlyAnalyzed; // newest first, at most 5
- (NSTimeInterval)secondsLeft;  // -1 unknown (YTMUSecondsLeft over this run)
- (NSString *)problem;          // set when a run couldn't read the library, cleared on success
- (YTMULibraryInsights *)insights; // blocking; facts for the library's songs
```
Problem text: "Couldn't read your library. Make sure you're signed in to YouTube Music, then try again."

- [ ] **Step 1: Implement**, wiring `each:` into `analyzeInBackground` for `recentlyAnalyzed`, and counting songs done this run for `secondsLeft`.
- [ ] **Step 2: Verify:** `check.sh Source/AIPlaylist/YTMULibrary.m` prints nothing.
- [ ] **Step 3: Commit** "Library: counts, recent songs, time left, resume".

### Task 3: `MXKeyFlow`, and Musicx Settings using it

**Files:** Create `Source/Musicx/MXKeyFlow.h`, `Source/Musicx/MXKeyFlow.m`; Modify `Source/Musicx/MXSettingsController.m`, `Source/Musicx/MXPrefs.h`

**Interfaces (produces):**
```objc
extern NSString *const MXKeyFlowChangedNotification; // a check started or finished (main thread)
@interface MXKeyFlow : NSObject
+ (NSString *)checkingProvider;
+ (void)askForKey:(NSString *)provider from:(UIViewController *)host text:(NSString *)text; // nil text: the saved key
+ (void)offerGeminiKeyFrom:(UIViewController *)host; // "Get a free key" / "Paste a key" / Cancel
+ (void)openKeyPage;                                  // https://aistudio.google.com/apikey
+ (void)present:(UIViewController *)vc from:(UIViewController *)host; // over the top-most, after a dismissal
@end
```
Behaviour moved as-is from settings (Check and Save, Remove key, results, Try Again, save even if the screen closed). Settings: key rows read `MXKeyFlow.checkingProvider`; reloads on `MXKeyFlowChangedNotification`; library section rows "Your library" (detail: "1,240 of 2,500" / "All 2,500 done" / "Not analyzed") opening `MXLibraryViewController` (Task 4) and switch "Keep analyzing when the app is open"; AI footer without a key: "Needed for good results: a free Gemini key lets Musicx AI understand requests the way you'd say them, and know your songs. Without one, your phone reads requests alone." `MXPrefs.h`: `MXWelcomeShownKey = @"welcomeShown"`.

- [ ] **Step 1: Implement** (settings references `MXLibraryViewController` after Task 4; until then the row tap is wired in Task 4).
- [ ] **Step 2: Verify** `check.sh` on both files prints nothing.
- [ ] **Step 3: Commit** "Shared key flow".

### Task 4: `MXLibraryViewController`

**Files:** Create `Source/Musicx/MXLibraryViewController.h`, `.m`; Modify `Source/Musicx/MXSettingsController.m` (row opens it)

**Interfaces:** consumes Task 2; produces `@interface MXLibraryViewController : UIViewController` (presented full screen, own close button).

Layout top to bottom: close circle (top left, like Musicx AI); overline "✦  YOUR LIBRARY"; gradient title "Your sound"; count label (`1,240 of 2,500 songs`, grouping separators, wraps); `MXProgressBar` with percent; status line (analyzing + time left / "Paused · it carries on when YouTube Music is open" / "Every song analyzed" / "Not analyzed yet" / the problem); `MXGradientButton` "Analyze my library" when not running and not complete; "JUST ANALYZED" glass card (up to 5 songs: title — artist, then facts joined by " · "); "YOUR SOUND SO FAR" glass cards: genres (bars), decades (bars), mood (four rows with bars), tempo (average, fastest, slowest with song names), languages, and a facts card (explicit share, instrumentals, artist count, most songs by). Cards hide until they have data. Updates on `YTMULibraryProgressNotification`, at most once a second; insights computed off the main thread. `refreshCounts` on appear.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: Verify** `check.sh` prints nothing.
- [ ] **Step 3: Commit** "Your Library screen".

### Task 5: Welcome, shown once, and resuming at app start

**Files:** Create `Source/Musicx/MXWelcomeController.h`, `.m`; Modify `Source/Musicx.x`

Welcome copy: overline "✦  MUSICX AI"; title "Two steps for good playlists"; subtitle "Musicx AI makes playlists from a vibe. These two steps are needed for good results; without them it can only guess." Library card: "Get to know your library" / "Looks up the tempo, genre, mood, year and language of every song you like or play. Without it, Musicx AI only knows song titles. Takes a few minutes with the app open." / Start → live count and bar, "See what it's finding" (opens Task 4) / done "✓ Every song analyzed". Key card: "Add a free AI key" / "Lets Musicx AI understand requests the way you'd say them, and know your songs. Gemini keys are free: sign in at aistudio.google.com, tap Get API key, and copy it." / "Get a free key", "Paste key" (`MXKeyFlow askForKey:`) / done "✓ Gemini key works · <modelName>" (or the key problem). Bottom: "Done" when both done, else "Not now" plus "You can do these later in Musicx AI or Musicx Settings."

Presentation (`Musicx.x`): on `UIApplicationDidBecomeActiveNotification`: after 4 s `[[YTMULibrary shared] resumeIfWanted]`; if `welcomeShown` is off, try every 3 s (at most 10 tries per launch): needs `[YTMUInnerTube hasAuthorization]`, a key window root controller whose top-most controller presents nothing; then present full screen (cross-dissolve) and set `welcomeShown`.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: Verify** `check.sh Source/Musicx/MXWelcomeController.m Source/Musicx.x` prints nothing.
- [ ] **Step 3: Commit** "Welcome on first start".

### Task 6: Bubbles in Musicx AI

**Files:** Modify `Source/Musicx/MXStudioViewController.m`

A vertical stack after the subtitle (custom spacing 14 after it), one capsule per missing step (height 34, glass fill, 1 pt border, coloured 7 pt dot, text 13 semibold, chevron), left aligned:
- library: not started "Library not analyzed · needed for good results"; running "Analyzing your library · 49%"; started, not running "Library 49% analyzed · tap to continue"; tap → present `MXLibraryViewController` (and start it when not started).
- key: none "No AI key · needed for good results" (tap → `offerGeminiKeyFrom:`); problem "AI key not working · tap to fix" (tap → Musicx Settings, as the gear does).
Hidden when nothing is missing. Refreshed on library progress, model change and `MXKeyFlowChangedNotification`, and in `viewWillAppear` (after `refreshCounts`). The footer drops its "Getting to know your library" line.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: Verify** `check.sh` prints nothing.
- [ ] **Step 3: Commit** "Bubbles for missing steps".

### Task 7: Docs, full build, push

- [ ] **Step 1:** README: the welcome, Your Library, bubbles, the switch.
- [ ] **Step 2:** Run all Linux suites; `check.sh` on every changed file; full theos build; `llvm-nm -u … | grep -ci isPlatformVersion` prints 0.
- [ ] **Step 3:** Push to `main` and the work branch, verify with `git ls-remote`.
