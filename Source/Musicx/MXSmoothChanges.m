#import "MXSmoothChanges.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "MXBeatListener.h"
#import "MXBeatStore.h"
#import "MXBuffers.h"
#import "MXClocks.h"
#import "MXEnding.h"
#import "MXFirstMinute.h"
#import "MXNextSong.h"
#import "MXOpening.h"
#import "MXPrefs.h"
#import "MXProbe.h"
#import "../Headers/YTPlayerViewController.h"
#import "../AIPlaylist/MusicModel/mx_change.h"
#import "../AIPlaylist/MusicModel/mx_fade.h"
#import "../AIPlaylist/MusicModel/mx_loud.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUSongChanges.h"

static const double kKeepSeconds = 80;     // how much of a song's end is kept
static const double kMeasureSeconds = 60;  // how much of it is measured: silence, a fade, an echo
static const int kMeasures = 5;            // a song's end is measured at most this often
static const double kLongestSong = 15 * 60; // longer is likely a podcast or a mix: left alone
static const double kPlanSeconds = 75;     // the change is planned from this long before a song's end
static const double kPlanLatest = 50;      // ...and in a short song from this long before it at the latest
static const double kLookFirst = 10;       // seconds into a song it first looks what the next one is: by then you've chosen this one
static const double kLookSeldom = 10;      // then this often...
static const double kLookEvery = 1.0;      // ...this often once the change is planned...
static const double kLookSoon = 0.25;      // ...and this often once our player has the old one
static const double kLookShare = 0.05;     // of the time, at most, goes into looking
static const int kMostTakes = 2;           // times our player tries to take a song over
static const double kLastMoment = 2.0;     // this far before its end, stop waiting for the ending to load
static const double kSpareEnding = 4.0;    // loaded past where the old song is over, in case the change moves on
static const double kRunUp = 0.35;         // of the ending, from before our player starts
static const double kReadyWait = 1.0;      // how long making the ending's first sound may take
static const double kSyncWait = 1.0;       // ...and getting in step
static const double kSwapSeconds = 0.1;    // the sound moves from YouTube's player to ours
static const double kNewSongWait = 6.0;    // past the lead, how long the next song is waited for at least, also with nothing left of the old one
static const double kLongestChange = 45;    // from when the next song starts, not counting pauses
static const double kLongestPause = 300;    // paused for longer, a change isn't finished any more
static const double kMoveAhead = 0.05;     // a held start can be moved until this long before it
static const double kSkipWait = 1.5;       // past what it usually takes, how long a seek into the next song may take
static const double kSureMix = 0.7;        // this long before it begins, a mix is taken as it is
static const double kSureShort = 0.35;     // ...and a short fade
static const double kSameAgain = 0.25;     // the same song from its start for this long: it's repeated
static const double kLevelLeast = 0.5;     // how loud the next song is where it comes in is told from this much of it at least...
static const double kLevelLatest = 0.3;    // ...this long before it's heard, when no more of it is there by then
static const double kLevelKeep = MX_MOST_SKIPPED + 8; // of a next song's start, kept until that's known
static const double kOwnStop = 0.5;        // stopped while held and started again sooner than this: YouTube did it, not you
static const double kStartShows = 0.05;    // a held start shows once YouTube's clock is this close to it
static const double kAfterPause = 0.5;     // everything has to be back in place this long after a pause
static const double kHearFrom = 35;        // "hear it now" goes this long before a song's end...
static const double kHearBefore = 15;      // ...or this long before its last bar, when that's sooner...
static const double kHearUnknown = 45;     // ...or this long when its ending has to be heard first
static const double kStepSeconds = 0.02;   // fade steps
static const NSUInteger kMaxKept = 4000;   // buffers: about 80 s of opus
static const int kMaxNotes = 1500;         // lines in the test log
enum { kLatencies = 7 };                   // how many recent changes the lead is learned from
static NSString *const kStartsKey = @"MusicxNextSongStarts"; // seconds until the next song started, lately
static NSString *const kSeeksKey = @"MusicxNextSongSeeks";   // ...and until it was there after a seek

typedef NS_ENUM(NSInteger, MXChange) {
    MXChangeNone,     // a song plays
    MXChangeSyncing,  // our player starts on the old song's ending, silent, in step with YouTube's
    MXChangeSwapping, // the old song's sound moves across to our player
    MXChangeHolding,  // it plays there; YouTube's plays on silently until it's time for the next song
    MXChangeLeaving,  // YouTube was told to go on; the next song's start isn't set yet
    MXChangeFading,   // the next song is on its way in, or both play
};

static char kOursKey;
static int sEnabled = -1;            // -1: not read yet
static double sLastVideoFrame = -100; // host time

static double Seconds(CMTime t) { return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN; }

static void Note(NSString *line) {
    static int notes = 0;
    if (notes >= kMaxNotes) return;
    notes++;
    MXProbeNote([@"Smooth change: " stringByAppendingString:line]);
}

#pragma mark - Buffers

static float *LevelsOf(NSData *mono, double rate, int *count) {
    long n = (long)(mono.length / sizeof(float));
    int max = (int)(n / (rate * MX_LEVEL_WINDOW)) + 2;
    float *db = malloc(sizeof(float) * (size_t)max);
    *count = db ? mx_levels(mono.bytes, n, rate, db, max) : 0;
    return db;
}

// How the song ends, on the buffers' clock; -1 where that isn't known.
static mx_song_close CloseOf(NSArray *buffers) {
    mx_song_close close = {-1, -1, -1, -1};
    double rate = 0, start = 0;
    NSData *mono = MXDecodeMono(buffers, NO, &rate, &start);
    if (!mono) return close;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    close = mx_song_close_find(db, count); // all quiet: can't tell silence from a decoder fault
    free(db);
    double *each[] = {&close.sound, &close.fade, &close.echo, &close.hushed};
    for (int i = 0; i < 4; i++) if (*each[i] >= 0) *each[i] += start;
    return close;
}

// How loud they are between those two times on their clock (mx_loud.h); NAN when that can't be told.
static double LevelOf(NSArray *buffers, double from, double to) {
    double rate = 0, start = 0;
    NSData *mono = MXDecodeMono(buffers, NO, &rate, &start);
    if (!mono) return NAN;
    long all = (long)(mono.length / sizeof(float)), first = lround(MAX(0, from - start) * rate), last = MIN(all, lround((to - start) * rate));
    return last > first ? mx_loudness((const float *)mono.bytes + first, last - first, 1, rate) : NAN;
}

// Where the sound starts, on the buffers' clock; NAN if there's none. `decoded`
// says whether they could be decoded at all.
static double SoundStartOf(NSArray *buffers, BOOL *decoded) {
    double rate = 0, start = 0;
    NSData *mono = MXDecodeMono(buffers, NO, &rate, &start);
    *decoded = mono != nil;
    if (!mono) return NAN;
    int count = 0;
    float *db = LevelsOf(mono, rate, &count);
    double at = mx_sound_start(db, count);
    free(db);
    return at >= 0 ? start + at : NAN;
}

#pragma mark - What YouTube loads once it was told to go on

// One run of buffers on one of YouTube's players, loaded after it was told to go
// on: perhaps the next song.
@interface MXSegment : NSObject {
@public
    double first, last;       // its player's clock
    double soundStart;        // its player's clock; NAN until measured, or when silent
    BOOL candidate;           // not just more of what was loaded before
    BOOL measuring, measured;
    CFTimeInterval host;      // when its first buffer came
    NSMutableArray *sound;    // its first buffers, for its start and for how loud it is; nil once that's known
    double levelFrom;         // its player's clock: how loud it is was looked at from here on; NAN: not yet
    double level;             // that (mx_loud.h), at full volume; NAN until it's known
    float volume;             // YouTube's volume it was compared with the old song at
    uint32_t codec;
    MXOpening *opening;       // plays its part of a mix; nil when there's none
}
@end

@implementation MXSegment
@end

#pragma mark - The controller

@implementation MXSmoothChanges {
    // YouTube Music's audio
    NSMapTable *_synchronizerOf; // renderer -> its synchronizer (weak, weak)
    NSMapTable *_wanted;         // renderer -> the volume YouTube set (weak keys)
    NSHashTable *_renderers;     // YouTube's audio renderers (weak)
    NSMapTable *_lastEndOf;      // renderer -> where its last buffer ends, until a flush (weak keys)
    float _gain;                 // on YouTube's audio: 1, or 0 to 1 during a change

    // The song playing, in YouTube's media time unless said
    __weak YTPlayerViewController *_player;
    NSString *_videoId;
    double _offset;              // renderer clock minus media time; NAN until known
    double _songEnd, _soundEnd, _startedAt;
    double _lastNow;             // where it was at the last tick
    double _hushed;              // where next to nothing of it is left to hear; -1: it doesn't end like that
    double _echo;                // where its music stops and only its echo is left; -1: it doesn't end like that
    double _fadeEnd;             // where its music has gone quiet: its sound end, or earlier if it fades out by itself
    BOOL _measuring, _measured, _settled, _armed;
    int _measures;
    double _measuredTo;          // how much was loaded when it was measured, renderer clock
    double _loadedLeft;          // how long before the song's end its ending was loaded; NAN: not yet
    uint32_t _codec;
    CFTimeInterval _lookedAt;    // host time
    double _lookTook;            // seconds
    int _takes;                  // times our player tried to take it over
    BOOL _oldKnown, _nextKnown;  // heard before: their beats are known
    MXHeard _oldBeats, _nextBeats;
    NSString *_nextId;           // the song the app's queue has next; nil: not known
    NSString *_album, *_previousAlbum;
    BOOL _albumQueue;            // the last play command was an album
    NSString *_queueAlbum;       // the album it began with
    double _cut;                 // silence cut, for the test log

    // The song's ending, as YouTube loaded it, on the renderer clock
    __weak AVSampleBufferAudioRenderer *_keptFrom;
    NSMutableArray *_kept;
    double _keepFrom, _keptEnd;

    // How long YouTube took lately
    NSMutableArray *_starts, *_seeks;
    double _lead, _seekLead;     // to go on to the next song; to start again after a seek

    // A change in progress
    MXChange _change;
    CFTimeInterval _changeAt;    // host time the next song came in
    CFTimeInterval _stepAt;      // host time the current step began
    CFTimeInterval _silentAt;    // host time YouTube's player went silent (0: not yet)
    CFTimeInterval _seekAt;      // host time YouTube was told to go on
    MXEnding *_ending;           // plays the old song, and has the plan
    int _syncTries;
    double _syncCorrection;
    NSString *_leavingId;
    double _leavingEnd;          // media time of the song left
    double _leavingSound;        // ...and where its sound ends
    double _leavingOffset;       // its renderer clock minus media time
    __weak AVSampleBufferAudioRenderer *_leaving;
    __weak AVSampleBufferRenderSynchronizer *_leavingSync;
    NSMapTable *_segments;       // renderer -> MXSegment loaded since YouTube was told to go on (weak keys)
    __weak AVSampleBufferRenderSynchronizer *_inSync; // the next song's
    NSString *_expectedId, *_incomingId; // the next song: as planned, as it is
    NSString *_whyShort;         // why it's a short fade, in a few words for the screen; nil: no reason to give
    double _expectedHeard;       // how much of the planned one's start was heard, in seconds

    // YouTube's start of the next song, set to the moment it's due
    BOOL _startSeen;             // YouTube started it
    CFTimeInterval _startSeenAt; // host time
    NSString *_startCall;        // how
    BOOL _fixed;                 // its start was set
    BOOL _soundLooked;           // ...knowing where its sound begins, or that doesn't matter
    BOOL _moveStart;             // it has to be set again
    BOOL _sure;                  // everything about the change is settled
    __weak AVSampleBufferRenderSynchronizer *_heldSync;
    CMTime _heldTime, _heldHost; // its clock reads this at this host time
    double _heldFor;             // seconds
    double _heldLeft, _heldStopped; // stopped while held: how much was left, and when (host time); 0: not stopped
    double _skipTo;              // the next song has to be sought to here first; 0: no need
    CFTimeInterval _skipAt;      // host time that was asked for; 0: not yet
    BOOL _skipOff;               // it didn't work out
    int _heldAgain;              // times YouTube started it again meanwhile
    BOOL _holdsOff;              // YouTube stopped one by itself: not held any more until the app starts again

    // The next song's opening on our player
    MXOpening *_opening;
    __weak AVSampleBufferAudioRenderer *_openingOf; // YouTube's, silent meanwhile
    double _carried;             // 0 to 1: how much of the next song's sound is on our player
    BOOL _inStepOnce, _handedBack, _landed;
    CFTimeInterval _lastStep;    // host time; 0: not started yet

    // Pausing while the next song rises: both songs go on exactly as they were
    double _apart;               // how far our old song's clock is ahead of the next song's; NAN until known
    BOOL _apartSeen;             // ...seen while both ran, not worked out
    mx_keep _endingKeep, _openingKeep;
    CFTimeInterval _pausedAt, _resumedAt, _changeStep; // host time; 0: not
    double _pausedFor, _lastPause; // seconds: in this change, and the last one
    BOOL _pauseNoted;

    dispatch_source_t _timer;
}

+ (instancetype)shared {
    static MXSmoothChanges *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MXSmoothChanges new]; });
    return s;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _synchronizerOf = [NSMapTable weakToWeakObjectsMapTable];
    _wanted = [NSMapTable weakToStrongObjectsMapTable];
    _renderers = [NSHashTable weakObjectsHashTable];
    _lastEndOf = [NSMapTable weakToStrongObjectsMapTable];
    _segments = [NSMapTable weakToStrongObjectsMapTable];
    _kept = [NSMutableArray array];
    _gain = 1;
    _offset = _songEnd = _keepFrom = _measuredTo = _loadedLeft = _apart = NAN;
    _soundEnd = _fadeEnd = _echo = _hushed = -1;
    _keptEnd = -INFINITY;
    _starts = [NSMutableArray array];
    _seeks = [NSMutableArray array];
    for (id value in [[NSUserDefaults standardUserDefaults] arrayForKey:kStartsKey]) if ([value isKindOfClass:[NSNumber class]]) [_starts addObject:value];
    for (id value in [[NSUserDefaults standardUserDefaults] arrayForKey:kSeeksKey]) if ([value isKindOfClass:[NSNumber class]]) [_seeks addObject:value];
    [self updateLead];
    return self;
}

static double LeadFrom(NSArray *latencies) {
    double recent[kLatencies];
    int count = 0;
    for (NSNumber *value in latencies) if (count < kLatencies) recent[count++] = value.doubleValue;
    return mx_handover_lead(recent, count);
}

- (void)updateLead {
    _lead = LeadFrom(_starts);
    _seekLead = LeadFrom(_seeks);
}

- (void)remember:(double)seconds in:(NSMutableArray *)latencies as:(NSString *)key {
    if (!(seconds >= 0 && seconds < 10)) return;
    [latencies addObject:@(seconds)];
    while (latencies.count > kLatencies) [latencies removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:[latencies copy] forKey:key];
    [self updateLead];
}

+ (BOOL)isEnabled {
    if (sEnabled < 0) sEnabled = MXPrefBool(MXSmoothChangesOffKey) ? 0 : 1;
    return sEnabled == 1;
}

+ (void)setEnabled:(BOOL)enabled {
    MXSetPrefBool(MXSmoothChangesOffKey, !enabled);
    sEnabled = enabled ? 1 : 0;
    if (enabled) return;
    [[MXBeatListener shared] forget];
    dispatch_async(dispatch_get_main_queue(), ^{ [[self shared] finish:@"turned off"]; });
}

+ (NSString *)hearNext { return [self isEnabled] ? [[self shared] hearNext] : @"Turn on smooth song changes first."; }

- (NSString *)hearNext {
    YTPlayerViewController *player;
    double to;
    @synchronized (self) {
        player = _player;
        if (!player || !_videoId || !isfinite(_songEnd)) return @"Play a song first, with another one after it.";
        if (_songEnd > kLongestSong) return @"This one is too long to be a song, so it's left alone.";
        if (_change != MXChangeNone) return nil; // it's changing right now
        MXHeard ending = {0};
        BOOL known = [[MXBeatStore shared] heard:&ending edge:MXSongEnding of:_videoId];
        to = _songEnd - (known ? kHearFrom : kHearUnknown);
        // The next song may come in where its beat stops, long before its end.
        if (known && ending.beats.beats) to = fmin(to, fmax(ending.beats.last_bar, _songEnd - MX_BEAT_SECONDS) - kHearBefore);
        if ([YTMUSongChanges shared].length == YTMUMixLong) to -= 5;
    }
    NSString *why = [self leaveAloneBecause];
    if (why) return [NSString stringWithFormat:@"%@: those are left alone.", [[why substringToIndex:1].uppercaseString stringByAppendingString:[why substringFromIndex:1]]];
    if (player.currentVideoMediaTime < to) [player seekToTime:to];
    return nil;
}

+ (BOOL)isOurs:(id)object { return object && objc_getAssociatedObject(object, &kOursKey) != nil; }
+ (void)markOurs:(id)object { objc_setAssociatedObject(object, &kOursKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

#pragma mark Hooks in

+ (void)playerTick:(YTPlayerViewController *)player { if ([self isEnabled]) [[self shared] tick:player]; }

+ (void)renderer:(AVSampleBufferAudioRenderer *)renderer willEnqueue:(CMSampleBufferRef)buffer {
    if ([self isEnabled] && buffer && ![self isOurs:renderer]) [[self shared] renderer:renderer enqueues:buffer];
}

// YouTube's player loads only about 5 s ahead. Near a song's end it's told there's
// room for more, so the whole ending is there in time to be heard and mixed.
+ (BOOL)rendererWantsMore:(AVSampleBufferAudioRenderer *)renderer {
    if (![self isEnabled] || [self isOurs:renderer]) return NO;
    if (CACurrentMediaTime() - sLastVideoFrame < 1.5) return NO; // videos are left alone
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        if (me->_change != MXChangeNone || renderer != me->_keptFrom || !(me->_songEnd <= kLongestSong)) return NO;
        NSNumber *loaded = [me->_lastEndOf objectForKey:renderer];
        AVSampleBufferRenderSynchronizer *sync = [me synchronizerFor:renderer];
        if (!loaded || !sync || !(sync.rate > 0)) return NO;
        return mx_wants_more(Seconds(sync.currentTime), loaded.doubleValue, me->_songEnd + me->_offset) != 0;
    }
}

+ (void)rendererWillFlush:(AVSampleBufferAudioRenderer *)renderer {
    if ([self isOurs:renderer]) return;
    [[self shared] flushed:renderer];
    [[MXBeatListener shared] playerStartsOver:renderer];
}

+ (float)volumeFor:(AVSampleBufferAudioRenderer *)renderer wanted:(float)volume {
    if ([self isOurs:renderer]) return volume;
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        [me->_wanted setObject:@(volume) forKey:renderer];
        [me->_renderers addObject:renderer];
        return volume * me->_gain;
    }
}

+ (void)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer added:(id)renderer {
    if ([self isOurs:synchronizer] || ![renderer isKindOfClass:[AVSampleBufferAudioRenderer class]]) return;
    MXSmoothChanges *me = [self shared];
    @synchronized (me) { [me->_synchronizerOf setObject:synchronizer forKey:renderer]; }
}

+ (void)synchronizerWillChange:(AVSampleBufferRenderSynchronizer *)synchronizer time:(CMTime)time {
    if (![self isOurs:synchronizer]) [[self shared] synchronizer:synchronizer willMoveTo:time];
}

static __thread BOOL sStarting = NO; // our own start of YouTube's player, which goes through the hooks again

static void StartAt(AVSampleBufferRenderSynchronizer *sync, float rate, CMTime time, CMTime host) {
    sStarting = YES;
    ((void (*)(id, SEL, float, CMTime, CMTime))objc_msgSend)(sync, @selector(setRate:time:atHostTime:), rate, time, host);
    sStarting = NO;
}

+ (BOOL)synchronizer:(AVSampleBufferRenderSynchronizer *)synchronizer starts:(float)rate time:(CMTime)time by:(NSString *)call {
    if (sStarting || ![self isEnabled] || [self isOurs:synchronizer] || ![MXOpening isPossible]) return NO;
    CMTime at = kCMTimeInvalid;
    if (![[self shared] synchronizer:synchronizer starts:rate time:&time by:call at:&at]) return NO;
    StartAt(synchronizer, rate, time, at);
    return YES;
}

+ (void)videoFrameShown { sLastVideoFrame = CACurrentMediaTime(); }

+ (void)playbackStartedFromPlaylist:(NSString *)playlistId {
    MXSmoothChanges *me = [self shared];
    @synchronized (me) {
        // Album playlists on YouTube Music start with OLAK5uy_.
        me->_albumQueue = [playlistId hasPrefix:@"OLAK5uy_"];
        me->_queueAlbum = nil;
    }
}

#pragma mark The song playing

- (AVSampleBufferRenderSynchronizer *)synchronizerFor:(AVSampleBufferAudioRenderer *)renderer {
    return renderer ? [_synchronizerOf objectForKey:renderer] : nil;
}

- (void)tick:(YTPlayerViewController *)player {
    NSString *videoId = [player currentVideoID];
    double now = [player currentVideoMediaTime], total = player.currentVideoTotalMediaTime;
    if (!videoId.length || !isfinite(now)) return;
    NSString *album = now > 5 ? [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPMediaItemPropertyAlbumTitle] : nil;
    NSArray *measure = nil;
    double measureOffset = NAN, measureEnd = NAN;
    AVSampleBufferAudioRenderer *playing = nil; // the player this song surely is on
    double ahead = NAN;
    BOOL arm = NO, early = NO;
    MXChange change;
    @synchronized (self) {
        _player = player;
        // Another song, or the same one over again.
        if (![videoId isEqualToString:_videoId] || (_change == MXChangeNone && now < 2 && _lastNow > now + 10)) [self songStarted:videoId at:now];
        _lastNow = now;
        if ([album isKindOfClass:[NSString class]] && album.length && !_album) _album = album;

        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_keptFrom];
        if (sync && sync.rate > 0 && now > 0.2) { // its time stands still at 0 while a start is held
            double offset = Seconds(sync.currentTime) - now;
            if (_change == MXChangeNone) {
                playing = _keptFrom;
                ahead = offset;
            }
            if (isfinite(offset) && (!isfinite(_offset) || fabs(offset - _offset) > 0.25)) _offset = offset;
        }
        _songEnd = total > 0 && isfinite(total) ? total : NAN;
        _keepFrom = isfinite(_offset) && isfinite(_songEnd) ? _songEnd + _offset - kKeepSeconds : NAN;
        [self dropKeptBefore:_keepFrom];

        if (_change == MXChangeNone && !_settled && _songEnd <= kLongestSong) {
            if (!isfinite(_loadedLeft) && isfinite(_offset) && _keptEnd >= _songEnd + _offset - 0.5) _loadedLeft = _songEnd - now;
            // Measure the silence at the end once YouTube has the end loaded; again if there
            // was sound right up to the last of it and more has come since.
            BOOL wanted = !_measured || (_measures < kMeasures
                && mx_measure_again(_soundEnd > 0 ? _soundEnd + _offset : -1, _measuredTo, _keptEnd));
            if (!_measuring && wanted && now >= _songEnd - kKeepSeconds - 3 && isfinite(_offset)
                && _keptEnd >= _songEnd + _offset - 1.0) {
                _measuring = YES;
                _measures++;
                _measuredTo = _keptEnd;
                double from = _songEnd + _offset - kMeasureSeconds;
                measure = [self keptFrom:from];
                measureOffset = _offset;
                measureEnd = _songEnd;
            }
            arm = now >= fmax(_songEnd - kPlanSeconds, fmin(kLookFirst, _songEnd - kPlanLatest));
            early = !arm && now >= kLookFirst;
        }
        if (arm) _armed = YES;
        change = _change;
    }
    if (measure.count) {
        NSString *song = videoId;
        double offset = measureOffset, songEnd = measureEnd;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            mx_song_close close = CloseOf(measure); // renderer clock
            dispatch_async(dispatch_get_main_queue(), ^{
                @synchronized (self) {
                    if (![song isEqualToString:self->_videoId]) return;
                    self->_measuring = NO;
                    self->_measured = YES;
                    BOOL known = close.sound > 0;
                    self->_soundEnd = known ? close.sound - offset : -1;
                    self->_fadeEnd = known && close.fade > 0 ? close.fade - offset : self->_soundEnd;
                    self->_echo = known && close.echo >= 0 ? close.echo - offset : -1;
                    self->_hushed = known && close.hushed >= 0 ? close.hushed - offset : -1;
                    self->_cut = self->_soundEnd > 0 ? songEnd - self->_soundEnd : 0;
                }
            });
        });
    }
    if (CACurrentMediaTime() - sLastVideoFrame < 1.5) [[MXBeatListener shared] forget]; // videos are left alone
    else if (playing) [[MXBeatListener shared] song:videoId playsOn:playing clockAhead:ahead length:total at:now];
    if (arm || early) [self lookAhead:videoId every:arm ? kLookEvery : kLookSeldom];
    if (arm || change != MXChangeNone) [self startTimer];
}

// What's known about this song's ending and about the next song, looked up again after `every`
// seconds. Main thread.
- (void)lookAhead:(NSString *)videoId every:(double)every {
    CFTimeInterval host = CACurrentMediaTime();
    if (host - _lookedAt < MAX(every, _lookTook / kLookShare)) return;
    _lookedAt = host;
    MXHeard ending = {0}, start = {0};
    [MXNextSong queueMade:_player]; // in case it's the player that holds the queue
    NSString *next = [[MXNextSong shared] after:videoId];
    _lookTook = CACurrentMediaTime() - host;
    @synchronized (self) {
        if (!next && [self isBeforeLeaving]) next = _nextId; // it's being changed, or can't be told: what it was still holds
    }
    BOOL endingKnown = [[MXBeatStore shared] heard:&ending edge:MXSongEnding of:videoId];
    BOOL startKnown = next && [[MXBeatStore shared] heard:&start edge:MXSongStart of:next];
    BOOL fetch = next && !startKnown && host - sLastVideoFrame > 1.5;
    @synchronized (self) {
        if (![videoId isEqualToString:_videoId]) return;
        if (_albumQueue) fetch = NO; // left alone anyway
        _oldKnown = endingKnown;
        _oldBeats = ending;
        _nextKnown = startKnown;
        _nextBeats = start;
        _nextId = next;
        // The same song starts a few hundredths later in one format than in the other.
        if (endingKnown && _codec && ending.codec && ending.codec != _codec) _oldBeats.beats.tight = 0;
    }
    if (fetch) [[MXFirstMinute shared] want:next];
}

- (void)songStarted:(NSString *)videoId at:(double)now {
    if (![videoId isEqualToString:_videoId]) { // on repeat it isn't the next one of its album
        _previousAlbum = _album;
        _album = nil;
    }
    _videoId = videoId;
    _offset = NAN;
    _soundEnd = _fadeEnd = _echo = _hushed = -1;
    _startedAt = now;
    _measuring = _measured = _settled = _armed = NO;
    _measures = 0;
    _measuredTo = _loadedLeft = NAN;
    _cut = _lookedAt = 0;
    _takes = 0;
    _codec = 0;
    _oldKnown = _nextKnown = NO;
    _nextId = nil;
    // What's kept may be this song's already: a new player, a flush or going back clears it, and
    // what's left of the song before goes once this one's length is known (_keepFrom).
}

- (void)clearKept {
    [_kept removeAllObjects];
    _keptEnd = -INFINITY;
}

- (void)dropKeptBefore:(double)from {
    if (!isfinite(from)) return;
    NSUInteger drop = 0;
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (end >= from) break;
        drop++;
    }
    if (drop) [_kept removeObjectsInRange:NSMakeRange(0, drop)];
}

- (NSArray *)keptFrom:(double)from {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (end > from) [out addObject:item];
    }
    return out;
}

- (void)renderer:(AVSampleBufferAudioRenderer *)renderer enqueues:(CMSampleBufferRef)buffer {
    double start, end;
    MXBufferSpan(buffer, &start, &end);
    if (!isfinite(start)) return;
    NSArray *intro = nil;
    MXSegment *measure = nil;
    MXOpening *opening = nil;
    BOOL mute = NO;
    CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
    const AudioStreamBasicDescription *kind = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
    @synchronized (self) {
        [_renderers addObject:renderer];
        // A player YouTube hasn't set the volume of plays at full volume: during a
        // change it gets the gain at once, so the next song can't come in loud.
        mute = _gain < 1 && ![_wanted objectForKey:renderer];
        MXSegment *segment = [_segments objectForKey:renderer];
        if (_change == MXChangeLeaving || (_change == MXChangeFading && segment)) {
            NSNumber *before = [_lastEndOf objectForKey:renderer];
            if (!segment || (_change == MXChangeLeaving && mx_new_timeline(segment->last, start))) {
                BOOL carriesOn = !segment && before && !mx_new_timeline(before.doubleValue, start);
                segment = [MXSegment new];
                segment->first = segment->last = start;
                segment->soundStart = NAN;
                segment->host = CACurrentMediaTime();
                segment->candidate = !carriesOn; // more of what was loaded before isn't the next song
                segment->sound = [NSMutableArray array];
                segment->levelFrom = segment->level = NAN;
                segment->codec = kind ? kind->mFormatID : 0;
                if (segment->candidate && [MXOpening isPossible] && _ending.change.kind == MX_CHANGE_MIX) segment->opening = [MXOpening new];
                [_segments setObject:segment forKey:renderer];
            }
            segment->last = MAX(segment->last, end);
            opening = segment->opening;
            if (segment->candidate && segment->sound && start < segment->first + kLevelKeep) {
                CMSampleBufferRef copy = MXCopyBuffer(buffer);
                if (copy) [segment->sound addObject:(__bridge_transfer id)copy];
                if (!segment->measuring && end >= segment->first + MX_INTRO_SECONDS - 0.001) { // times are rounded
                    segment->measuring = YES;
                    intro = [segment->sound copy];
                    measure = segment;
                }
            }
        }
        [_lastEndOf setObject:@(end) forKey:renderer];
        // Keep the song's ending: copies of what YouTube loads past the keep point.
        if (renderer != _keptFrom) {
            _keptFrom = renderer;
            [self clearKept];
        }
        if (kind) _codec = kind->mFormatID;
        if (!isfinite(_keepFrom) || end >= _keepFrom) {
            CMSampleBufferRef copy = MXCopyBuffer(buffer);
            if (copy) {
                if (start < _keptEnd - 0.5) [self clearKept]; // went back without a flush
                [_kept addObject:(__bridge_transfer id)copy];
                _keptEnd = MAX(_keptEnd, end);
                if (_kept.count > kMaxKept) [_kept removeObjectsInRange:NSMakeRange(0, _kept.count - kMaxKept)];
            }
        }
    }
    if (CACurrentMediaTime() - sLastVideoFrame > 1.5) [[MXBeatListener shared] player:renderer loads:buffer from:start to:end];
    if (mute) [renderer setVolume:1]; // through the hook, which adds the gain
    if (opening) {
        CMSampleBufferRef copy = MXCopyBuffer(buffer);
        if (copy) {
            [opening add:copy];
            CFRelease(copy);
        }
    }
    if (intro.count) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL decoded = NO;
            double at = SoundStartOf(intro, &decoded);
            @synchronized (self) {
                measure->soundStart = at;
                measure->measured = decoded; // undecodable counts as not measured: half a second in
            }
        });
    }
}

- (void)flushed:(AVSampleBufferAudioRenderer *)renderer {
    BOOL abandon = NO;
    @synchronized (self) {
        [_lastEndOf removeObjectForKey:renderer];
        if (renderer == _keptFrom) [self clearKept];
        if (_change == MXChangeLeaving) [_segments removeObjectForKey:renderer]; // what comes next is new
        abandon = [self isBeforeLeaving] && renderer == _leaving;
    }
    if (abandon) dispatch_async(dispatch_get_main_queue(), ^{ [self abandon:@"YouTube's player started over"]; });
}

// The old song is on its way to our player, or there, and YouTube wasn't told to go on yet.
- (BOOL)isBeforeLeaving { return _change == MXChangeSyncing || _change == MXChangeSwapping || _change == MXChangeHolding; }

- (void)synchronizer:(AVSampleBufferRenderSynchronizer *)sync willMoveTo:(CMTime)time {
    NSString *abandon = nil, *cancel = nil;
    @synchronized (self) {
        double to = Seconds(time), was = Seconds(sync.currentTime);
        BOOL jump = isfinite(to) && isfinite(was) && fabs(to - was) > 0.5;
        if (!jump) return;
        if (sync == _heldSync && fabs(to - Seconds(_heldTime)) < 0.01) return; // its held start, again
        // A seek in the song playing (also one that stops a handover before YouTube
        // moved on): Apple's cold-start rule looks at where it starts again.
        BOOL before = _change == MXChangeNone || [self isBeforeLeaving];
        if (before && sync == [self synchronizerFor:_keptFrom] && isfinite(_offset)) {
            _startedAt = to - _offset;
            _settled = NO;
        }
        if ([self isBeforeLeaving] && sync == _leavingSync) abandon = @"you sought or skipped";
        if (_change == MXChangeFading && sync == _inSync) cancel = @"stopped: you sought or skipped during the fade";
    }
    if (abandon) dispatch_async(dispatch_get_main_queue(), ^{ [self abandon:abandon]; });
    if (cancel) dispatch_async(dispatch_get_main_queue(), ^{ [self finish:cancel]; });
}

// The latest fresh run of buffers for that player. Called locked.
- (MXSegment *)candidateOn:(AVSampleBufferRenderSynchronizer *)sync {
    MXSegment *latest = nil;
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *one = [_segments objectForKey:renderer];
        if (one->candidate && [self synchronizerFor:renderer] == sync && (!latest || one->host > latest->host)) latest = one;
    }
    return latest;
}

// The latest fresh run of buffers on any player. Called locked.
- (MXSegment *)newestOn:(AVSampleBufferAudioRenderer **)on {
    MXSegment *latest = nil;
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *one = [_segments objectForKey:renderer];
        if (one->candidate && (!latest || one->host > latest->host)) { latest = one; *on = renderer; }
    }
    return latest;
}

// YouTube starts the next song the moment it's ready. Its clock is set instead to reach the
// point that should land exactly when it's due. Returns whether to set it: from `time` at the
// host time `at`.
- (BOOL)synchronizer:(AVSampleBufferRenderSynchronizer *)sync starts:(float)rate time:(CMTime *)time by:(NSString *)call at:(CMTime *)at {
    float was = sync.rate;
    CMTime current = sync.currentTime;
    CMTime now = CMClockGetTime(CMClockGetHostTimeClock());
    @synchronized (self) {
        if (_change != MXChangeLeaving && _change != MXChangeFading) return NO;
        if (_fixed && sync == _heldSync) {
            double left = Seconds(_heldHost) - Seconds(now);
            if (!(rate > 0)) { // stopped while it waits: by you, or because it doesn't like to wait
                if (left > 0 && !(_heldLeft > 0)) {
                    _heldLeft = left;
                    _heldStopped = Seconds(now);
                }
                return NO;
            }
            BOOL moved = CMTIME_IS_NUMERIC(*time) && fabs(Seconds(*time) - Seconds(_heldTime)) > 0.01;
            if (_heldLeft > 0) {
                left = _heldLeft;
                _heldLeft = 0;
                if (moved) return NO;
                if (Seconds(now) - _heldStopped < kOwnStop) {
                    _holdsOff = YES;
                    Note(@"YouTube stopped the next song while its start was held: starts aren't held any more until the app starts again");
                    _fixed = _sure = NO; // it starts now: the change is made to fit that
                    _apart = NAN;
                    _apartSeen = NO;
                    [_ending nextStartIsOff];
                    return NO;
                }
                _heldHost = CMTimeAdd(now, CMTimeMakeWithSeconds(left, 1000000000)); // you paused: what was left of the wait
            } else if (moved || !(left > 0)) return NO; // somewhere else, or it has started
            else _heldAgain++;
            *time = _heldTime;
            *at = _heldHost;
            return YES;
        }
        if (_change != MXChangeLeaving || _fixed || !(rate > 0) || (was > 0 && !_skipAt)) return NO;
        CMTime from = CMTIME_IS_NUMERIC(*time) ? *time : current;
        double start = Seconds(from), oldEnd = _leavingEnd + _leavingOffset;
        // The old song's own last moments, on its way out.
        if (sync == _leavingSync && start > oldEnd - 30 && start < oldEnd + 0.3) return NO;
        [self startSeen:call];
        if (!(fabsf(rate - 1) < 0.01f)) return NO;
        return [self setStartOf:sync from:from time:time at:at];
    }
}

// Called locked.
- (void)startSeen:(NSString *)how {
    if (_startSeen) return;
    _startSeen = YES;
    _startSeenAt = CACurrentMediaTime();
    _startCall = how;
    [self remember:_startSeenAt - _seekAt in:_starts as:kStartsKey];
}

// Works out when the next song has to start, from `from` or a little further in, once enough of
// it is loaded. NO if that can't be done (yet). Called locked.
- (BOOL)setStartOf:(AVSampleBufferRenderSynchronizer *)sync from:(CMTime)from time:(CMTime *)time at:(CMTime *)at {
    double start = Seconds(from);
    mx_change change = _ending.change;
    if (_holdsOff || !isfinite(start) || ![MXOpening isPossible]) return NO;
    if (change.skip > 0 && !_skipOff && start < change.skip - 1) { // its part begins further in than that
        _skipTo = change.skip;
        return NO;
    }
    MXSegment *segment = [self candidateOn:sync];
    if (!segment || segment->last - start < MX_LEAST_LOADED) return NO;
    if (change.kind == MX_CHANGE_MIX && _expectedId && segment->codec && _nextBeats.codec && segment->codec != _nextBeats.codec) {
        Note(@"no mix after all: the next song came in another format than the one it was heard in");
        [_ending nextIsOther:&_nextBeats.beats];
    }
    mx_change_start_at set = [_ending nextStartsAt:start loaded:segment->last];
    _heldSync = sync;
    _heldTime = set.from > start + 1e-6 ? CMTimeMakeWithSeconds(set.from, 1000000000) : from;
    _heldHost = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTimeMakeWithSeconds(set.wait, 1000000000));
    _heldFor = set.wait;
    _apart = _ending.now + set.wait + _leavingOffset - set.from;
    _apartSeen = NO;
    if (!_fixed && _skipAt) [self remember:CACurrentMediaTime() - _skipAt in:_seeks as:kSeeksKey];
    _fixed = YES;
    _moveStart = NO;
    *time = _heldTime;
    *at = _heldHost;
    return YES;
}

// The next song turned out to be this one.
- (void)nextIs:(NSString *)videoId {
    NSString *leaving, *expected;
    @synchronized (self) {
        if (_incomingId || !_ending) return;
        _incomingId = videoId;
        leaving = _leavingId;
        expected = _expectedId;
        if ([videoId isEqualToString:leaving]) [self songStarted:videoId at:0]; // on repeat
    }
    [[MXNextSong shared] song:videoId cameAfter:leaving];
    if ([videoId isEqualToString:expected]) return;
    MXHeard start = {0};
    BOOL known = [[MXBeatStore shared] heard:&start edge:MXSongStart of:videoId];
    @synchronized (self) {
        if (_sure || (!expected && !known)) return;
        if (expected) Note(@"another song came than the app's queue said: a short fade into that one");
        [_ending nextIsOther:known ? &start.beats : NULL];
        _skipTo = 0;
        _soundLooked = NO;
        _moveStart = _fixed;
    }
}

// Until the next song's start is set for good: finds out which song it is, seeks into it when
// its part begins further in, and sets its start again when more is known about it.
- (void)bringIn:(YTPlayerViewController *)player song:(NSString *)videoId mediaTime:(double)mediaTime host:(CFTimeInterval)host {
    BOOL other, start = NO;
    double skip = 0;
    @synchronized (self) {
        if (_sure || !_ending) return;
        BOOL same = [videoId isEqualToString:_leavingId];
        other = videoId.length && !_incomingId && (!same || (_startSeen && host - _startSeenAt > kSameAgain && mediaTime < _leavingEnd - 10));
    }
    if (other) [self nextIs:videoId];
    AVSampleBufferRenderSynchronizer *sync = nil;
    CMTime time = kCMTimeInvalid, at = kCMTimeInvalid;
    NSString *note = nil;
    MXOpening *gone = nil;
    @synchronized (self) {
        AVSampleBufferAudioRenderer *on = nil;
        MXSegment *segment = [self newestOn:&on];
        sync = [self synchronizerFor:on];
        double clock = sync.rate > 0 ? MXClockNow(sync) : NAN;
        mx_change change = _ending.change;
        double now = _ending.now;
        if (isfinite(clock)) [self startSeen:@"seen running"];

        if (_skipTo > 0 && !_skipAt && !_fixed) {
            if (_incomingId) { // not before: it would be the old song that's sought
                _skipAt = host;
                skip = _skipTo;
            } else if (host - _startSeenAt > kSkipWait) _skipOff = YES;
        }
        if (_skipAt && !_fixed && !_skipOff && host - _skipAt > _seekLead + kSkipWait) _skipOff = YES;
        if (_skipOff && change.skip > 0 && !_fixed && !(segment && segment->last > change.skip + MX_LEAST_LOADED)) {
            note = @"the next song couldn't be started further in: it plays from its first bar";
            [_ending nextIsOther:_nextKnown ? &_nextBeats.beats : NULL];
            change = _ending.change;
        }

        BOOL looked = segment && (segment->measured || isfinite(segment->soundStart));
        double sound = looked ? mx_arrival_target(segment->first, segment->soundStart, segment->measured) : NAN;
        if (!_fixed && isfinite(clock) && !skip) {
            if (_holdsOff || ![MXOpening isPossible]) {
                // Its start can't be set: the change is made to fit it, once it's known where it begins.
                if ((looked || isfinite(change.enter)) && _ending.synchronizer.rate > 0) {
                    if (looked) [_ending nextSoundsFrom:sound];
                    [_ending nextArrivedAt:clock];
                    _fixed = _sure = YES;
                    _heldSync = nil;
                    _heldLeft = 0;
                    if (_ending.change.kind != MX_CHANGE_MIX) { // it doesn't come in on our player any more
                        gone = _opening;
                        _opening = nil;
                        _carried = 0;
                    }
                }
            } else start = [self setStartOf:sync from:CMTimeMakeWithSeconds(clock, 1000000000) time:&time at:&at];
        } else if (!segment && _incomingId && mediaTime >= 0.2 && host - _seekAt > 0.3 && (!_skipAt || _skipOff)) {
            // It plays, but its buffers weren't seen: by the time YouTube shows for it. Not while
            // a seek into it loads: that time is where it's going then, before anything plays.
            sync = [self synchronizerFor:_keptFrom];
            [_ending nextArrivedAt:mediaTime];
            _fixed = _sure = YES;
            note = [@"the next song was found by its time; " stringByAppendingString:[self segmentsForLog]];
        } else if (_fixed) {
            if (looked && !_soundLooked) {
                _soundLooked = YES;
                if ([_ending nextSoundsFrom:sound]) _moveStart = YES;
                change = _ending.change;
            }
            double left = Seconds(_heldHost) - Seconds(CMClockGetTime(CMClockGetHostTimeClock()));
            if (_moveStart && !(_heldLeft > 0) && isfinite(clock) && now < change.land - 2 * kMoveAhead && !(left > 0 && left <= kMoveAhead))
                start = [self setStartOf:sync from:left > 0 ? _heldTime : CMTimeMakeWithSeconds(clock, 1000000000) time:&time at:&at];
            // Nothing moves any more once all is known, or there's no time left for it.
            if (!_moveStart && change.kind == MX_CHANGE_MIX) _sure = _incomingId != nil || now > change.land - kSureMix;
            else if (!_moveStart) _sure = (_soundLooked && _incomingId) || now > change.land - kSureShort;
            if (now >= change.land - 2 * kMoveAhead) _sure = YES;
        }
        if (_sure && _ending.change.kind == MX_CHANGE_MIX) {
            _opening = segment ? segment->opening : nil;
            _openingOf = on;
        }
        if (_fixed && _change == MXChangeLeaving) {
            _change = MXChangeFading;
            _changeAt = CACurrentMediaTime();
            _pausedFor = 0;
            _inSync = sync;
        }
        if (_sure) note = [note ? [note stringByAppendingString:@"; "] : @"" stringByAppendingString:[self arrivalForLog:segment on:on]];
    }
    if (start) {
        StartAt(sync, 1, time, at);
        // Set outside the lock, so you may have paused in that very moment: then it stays paused.
        BOOL stopped;
        @synchronized (self) { stopped = _heldLeft > 0; }
        if (stopped) sync.rate = 0;
    }
    if (skip > 0) [player seekToTime:skip];
    [gone stop];
    if (note) Note(note);
}

// Before the next song is heard: finds out how loud it is where it comes in, as soon as enough of it is
// loaded, and has that compared with the old song's last seconds. Again when it comes in somewhere else
// after all, or when YouTube sets another volume.
- (void)hearHowLoud {
    MXSegment *segment;
    MXEnding *ending;
    NSArray *sound = nil;
    double from, to, level;
    float volume;
    @synchronized (self) {
        AVSampleBufferAudioRenderer *on = nil;
        segment = [self newestOn:&on];
        ending = _ending;
        if (!segment || !ending || _landed) return;
        mx_change change = ending.change;
        double heard = change.land - (change.from < change.enter ? change.enter - change.from : 0), left = heard - ending.now;
        from = change.enter;
        to = MIN(segment->last, from + MX_MATCH_SECONDS);
        if (change.kind < MX_CHANGE_SHORT || !isfinite(from) || from < segment->first - 0.1 || !(left > 0)) return;
        NSNumber *wanted = [_wanted objectForKey:on];
        volume = wanted ? wanted.floatValue : 1;
        level = segment->level;
        if (fabs(segment->levelFrom - from) < MX_START_SOON) {
            if (!isfinite(level) || volume == segment->volume) return; // being looked at, or done
        } else {
            if (to - from < MX_MATCH_SECONDS && !(to - from >= kLevelLeast && left < kLevelLatest)) return;
            segment->levelFrom = from;
            segment->level = NAN;
            sound = [segment->sound copy];
        }
        segment->volume = volume;
    }
    void (^compare)(double) = ^(double level) {
        double next = level + 20 * log10(MAX(volume, 1e-4));
        [ending nextIsAsLoudAs:next from:from done:^(double old, NSString *before, mx_change change) {
            if (!isfinite(next - old)) { Note(@"how loud the two songs are couldn't be told: the next one comes in as it is"); return; }
            NSString *much = fabs(next - old) < 0.5 ? @"as loud as" : [NSString stringWithFormat:@"%.1f dB %@ than", fabs(next - old), next > old ? @"louder" : @"quieter"];
            Note([NSString stringWithFormat:@"the next song is %@ the old one just before it (%.1f after %.1f, YouTube's volume %.2f): %@", much, next, old, volume,
                  change.kind == MX_CHANGE_MIX ? @"it rises over the mix" : change.match < 0
                  ? [NSString stringWithFormat:@"it lands %.1f dB lower and is at its own volume again %.1f s later", -change.match, change.rise] : @"it comes in at its own volume"]);
            Note([@"the old one over its last 20 s: " stringByAppendingString:before]);
        }];
    };
    if (!sound) { compare(level); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double heard = LevelOf(sound, from, to);
        @synchronized (self) {
            if (fabs(segment->levelFrom - from) >= MX_START_SOON) return; // looked at from somewhere else since
            segment->level = heard;
        }
        compare(heard);
    });
}

#pragma mark Deciding

- (void)startTimer {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(kStepSeconds * NSEC_PER_SEC), NSEC_PER_MSEC * 5);
    __weak MXSmoothChanges *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf step]; });
    dispatch_resume(_timer);
}

- (void)stopTimer {
    if (!_timer) return;
    dispatch_source_cancel(_timer);
    _timer = nil;
}

- (void)step {
    if (![MXSmoothChanges isEnabled]) { [self finish:@"turned off"]; [self stopTimer]; return; }
    MXChange change;
    @synchronized (self) { change = _change; }
    switch (change) {
        case MXChangeNone: [self stepPlaying]; break;
        case MXChangeSyncing: [self stepSyncing]; break;
        case MXChangeSwapping: [self stepSwapping]; break;
        case MXChangeHolding: [self stepHolding]; break;
        case MXChangeLeaving:
        case MXChangeFading: [self stepChanging]; break;
    }
}

// Why this song is left alone, or nil.
- (NSString *)leaveAloneBecause {
    if (CACurrentMediaTime() - sLastVideoFrame < 1.5) return @"a video is showing";
    NSString *album = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPMediaItemPropertyAlbumTitle];
    if (![album isKindOfClass:[NSString class]] || !album.length) album = nil;
    @synchronized (self) {
        if (_albumQueue) {
            if (!_queueAlbum) _queueAlbum = album;
            if (!album || !_queueAlbum || [album isEqualToString:_queueAlbum]) return @"an album played in order";
            _albumQueue = NO; // the album is over: YouTube went on to other music
        }
        if (album && [album isEqualToString:_previousAlbum]) return @"songs of one album in a row";
    }
    return nil;
}

// Called locked.
- (mx_change_facts)factsAt:(double)now {
    mx_change_facts facts = {
        .now = now, .started = _startedAt, .song_end = _songEnd <= kLongestSong ? _songEnd : 0,
        .sound_end = _soundEnd, .loud_end = _fadeEnd, .echo = _echo, .hushed = _hushed,
        .old = _oldKnown ? &_oldBeats.beats : NULL, .next = _nextKnown ? &_nextBeats.beats : NULL,
        .lead = _lead, .seek = _seekLead, .exact = [MXOpening isPossible] && !_holdsOff,
    };
    [[YTMUSongChanges shared] choose:&facts from:_change == MXChangeNone ? _videoId : _leavingId to:_nextId];
    return facts;
}

// Why these two songs get a short fade, for the test log. Called locked.
- (NSString *)whyNoMix {
    _whyShort = [[YTMUSongChanges shared] whyNoMixFrom:_change == MXChangeNone ? _videoId : _leavingId to:_nextId];
    if (_whyShort) return [NSString stringWithFormat:@"chosen (%@)", _whyShort];
    _whyShort = @"this iPhone can't time a mix";
    if (![MXOpening isPossible]) return @"this iOS can't start a song at an exact moment";
    if (_holdsOff) return @"starts aren't held any more";
    _whyShort = @"the next song wasn't known in time";
    if (!_nextId) return @"which song comes next isn't known";
    _whyShort = @"new to Musicx";
    if (!_oldKnown) return @"this song's ending wasn't heard before";
    if (!_nextKnown) return @"the next song wasn't heard before";
    const mx_song_beats *a = &_oldBeats.beats, *b = &_nextBeats.beats;
    _whyShort = @"no steady beat";
    if (!a->beats || !b->beats) return @"one of them has no beat to go by";
    if (a->steady < MX_MIX_STEADY || b->steady < MX_MIX_STEADY || a->tight < MX_MIX_TIGHT || b->tight < MX_MIX_TIGHT)
        return [NSString stringWithFormat:@"the beat isn't sure enough (steady %.0f%% and %.0f%%, drums agree %.0f%% and %.0f%%)",
                a->steady * 100, b->steady * 100, a->tight * 100, b->tight * 100];
    double most = MX_MIX_SPEED, speed = a->period / b->period, apart = MIN(MIN(fabs(speed - 1), fabs(speed * 2 - 1)), fabs(speed / 2 - 1));
    _whyShort = @"speeds too far apart";
    if (apart > most) return [NSString stringWithFormat:@"their speeds don't match: %.1f and %.1f beats a minute", 60 / a->period, 60 / b->period];
    double quiet = (_soundEnd > 0 ? _soundEnd : _songEnd) - a->last_bar;
    _whyShort = @"a long quiet ending";
    if (quiet > MX_MOST_CUT && _echo < 0 && _hushed < 0) return [NSString stringWithFormat:@"its quiet end of %.0f s is played", quiet];
    _whyShort = @"no time for a mix";
    return @"there wasn't the room for a mix";
}

// Called locked.
- (NSString *)planForLog:(mx_change)plan at:(double)now {
    NSString *kind = plan.kind == MX_CHANGE_MIX
        ? [NSString stringWithFormat:@"a mix of %.1f s, the old song's speed changed by %+.1f%%", plan.length, (plan.speed - 1) * 100]
        : plan.echo ? [NSString stringWithFormat:@"beat to beat: its beat stops at %.2f, its echo fades under the next song", _echo]
        : [NSString stringWithFormat:@"a short fade: %@", [self whyNoMix]];
    return [NSString stringWithFormat:@"%@; at %.1f of %.1f s, it lands at %.2f, %@ into the next song; YouTube is told at %.1f (lead %.2f s)", kind, now, _songEnd, plan.land,
            isfinite(plan.enter) ? [NSString stringWithFormat:@"%.2f s", plan.enter] : @"where its sound starts", plan.go, _lead];
}

- (void)stepPlaying {
    YTPlayerViewController *player;
    mx_change plan;
    double now, songEnd;
    NSString *videoId;
    BOOL alone, silence;
    @synchronized (self) {
        if (!_armed || _settled) { _armed = NO; [self stopTimer]; return; }
        player = _player;
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:_keptFrom];
        // Only while it plays: never start a change while you've paused.
        if (!sync || !(sync.rate > 0) || !isfinite(_offset)) return;
        now = Seconds(sync.currentTime) - _offset;
        songEnd = _songEnd;
        videoId = _videoId;
        mx_change_facts facts = [self factsAt:now];
        alone = facts.alone;
        silence = facts.keep_silence;
        plan = mx_change_plan(&facts);
    }
    if (plan.kind == MX_CHANGE_NONE) {
        if (now > songEnd - kLastMoment) [self settle:alone ? @"you said it sounded wrong between these two" : silence ? @"the silence at its end is played, as chosen"
                                              : @"playback started right by the end, or there was no time left"];
        return;
    }
    if (now < MIN(plan.take, plan.early)) return;
    if (plan.kind != MX_CHANGE_JUMP) {
        [self takeOver:plan at:now player:player];
        return;
    }
    NSString *why = [self leaveAloneBecause];
    [self settle:why];
    if (why) return;
    Note([NSString stringWithFormat:@"cut %.1f s of silence at the end, no fade", songEnd - now]);
    [[YTMUListenLog shared] songEndingByItself:videoId];
    [player seekToTime:songEnd]; // only silence is left: YouTube goes on as if it had ended
}

- (void)settle:(NSString *)why {
    @synchronized (self) {
        if (why && !_settled) Note([NSString stringWithFormat:@"none: %@", why]);
        _settled = YES;
        _armed = NO;
    }
}

// The old song's ending, as YouTube loaded it, from the buffer that `from` is in up to
// the song's end (YouTube may have the next song after it). Called locked.
- (NSArray *)endingFrom:(double)from {
    NSMutableArray *out = [NSMutableArray array];
    double songEnd = _songEnd + _offset;
    for (id item in _kept) {
        double start, end;
        MXBufferSpan((__bridge CMSampleBufferRef)item, &start, &end);
        if (!out.count && end <= from) continue;
        if (start >= songEnd + 0.3) break;
        [out addObject:item];
    }
    return out;
}

// Like Apple's player handing over between two prepared items: our player starts
// on the old song's ending, silent and in step with YouTube's; the sound moves
// across; only then is YouTube told to go on, where nobody can hear it.
- (void)takeOver:(mx_change)plan at:(double)now player:(YTPlayerViewController *)player {
    NSString *why = [self leaveAloneBecause];
    if (why) { [self settle:why]; return; }
    NSString *line;
    @synchronized (self) {
        AVSampleBufferRenderSynchronizer *leavingSync = [self synchronizerFor:_keptFrom];
        double clock = now + _offset, end = mx_change_song_time(&plan, plan.land + plan.length);
        double needed = MIN(end + kSpareEnding, _songEnd - 0.3), ahead = _keptEnd - clock, first = NAN, ignored;
        if (now < plan.take) needed = _songEnd - 0.3; // there's time for that, and the plan may still change
        BOOL loaded = _keptEnd - _offset >= needed;
        NSArray *ending = loaded ? [self endingFrom:clock - kRunUp] : nil;
        if (ending.count) MXBufferSpan((__bridge CMSampleBufferRef)ending.firstObject, &first, &ignored);
        // Our player needs all of it: from just before now to where the old song is over.
        if (!player || !leavingSync || !loaded || !(first <= clock)) {
            if (player && now < _songEnd - kLastMoment) return; // still time for YouTube to load it
            _settled = YES;
            _armed = NO;
            Note([NSString stringWithFormat:@"none: the song's ending wasn't loaded in time (%.1f s ahead)", ahead]);
            return;
        }
        NSNumber *wanted = [_wanted objectForKey:_keptFrom];
        [self forgetStart];
        _ending = [[MXEnding alloc] initWithBuffers:ending clockAhead:_offset now:now volume:wanted ? wanted.floatValue : 1 change:plan];
        _syncTries = 0;
        _syncCorrection = 0;
        _settled = YES;
        _armed = NO;
        _change = MXChangeSyncing;
        _stepAt = CACurrentMediaTime();
        _silentAt = 0;
        _leaving = _keptFrom;
        _leavingSync = leavingSync;
        _leavingId = _videoId;
        _leavingEnd = _songEnd;
        _leavingSound = _soundEnd > 0 ? _soundEnd : _songEnd;
        _leavingOffset = _offset;
        _expectedId = _nextId;
        _expectedHeard = _nextKnown ? _nextBeats.seconds : 0;
        _takes++;
        [_segments removeAllObjects];
        _inSync = nil;
        _incomingId = nil;
        NSString *name = MXProbeNameOf(_leavingId), *next = _nextId ? MXProbeNameOf(_nextId) : nil;
        line = [NSString stringWithFormat:@"%@%@%@; silence at the end %.1f s, loaded %.1f s ahead, all of it %.1f s before the end",
                name ? [NSString stringWithFormat:@"from %@ ", name] : @"", next ? [NSString stringWithFormat:@"to %@: ", next] : name ? @": " : @"",
                [self planForLog:plan at:now], _cut, ahead, _loadedLeft];
    }
    Note(line);
    [self startTimer];
}

// Called locked.
- (void)forgetStart {
    _startSeen = _inStepOnce = _handedBack = _landed = _pauseNoted = NO;
    _fixed = _soundLooked = _moveStart = _sure = _skipOff = NO;
    _startCall = nil;
    _heldSync = nil;
    _heldFor = _heldLeft = _carried = _lastStep = _skipTo = _skipAt = _startSeenAt = 0;
    _pausedAt = _resumedAt = _changeStep = _pausedFor = _lastPause = 0;
    _endingKeep = _openingKeep = (mx_keep){0};
    _apart = NAN;
    _apartSeen = NO;
    _heldAgain = 0;
    _opening = nil;
    _openingOf = nil;
    _expectedId = nil;
}

- (BOOL)stillOn:(NSString *)videoId {
    NSString *now = nil;
    @try { now = [_player currentVideoID]; } @catch (__unused NSException *e) {}
    return !now.length || [now isEqualToString:videoId];
}

// Whether the old song still plays as it did when our player took it on. If not, the change
// is off, and says so.
- (BOOL)leavingStillPlays {
    AVSampleBufferRenderSynchronizer *theirs;
    NSString *leavingId, *trouble;
    @synchronized (self) {
        theirs = _leavingSync;
        leavingId = _leavingId;
        trouble = _ending.trouble;
    }
    NSString *why = trouble ?: ![self stillOn:leavingId] ? @"you skipped" : !theirs ? @"YouTube's player is gone" : nil;
    if (why) [self abandon:why];
    return !why;
}

// Our player plays silently: once it's underway, check it's in step with YouTube's; if not,
// set it right.
- (void)stepSyncing {
    if (![self leavingStillPlays]) return;
    MXEnding *ending;
    AVSampleBufferRenderSynchronizer *theirs;
    CFTimeInterval since;
    int tries;
    double correction;
    @synchronized (self) {
        ending = _ending;
        theirs = _leavingSync;
        since = CACurrentMediaTime() - _stepAt;
        tries = _syncTries;
        correction = _syncCorrection;
    }
    if (!(theirs.rate > 0)) { [self abandon:@"you paused"]; return; }
    double off = NAN;
    if (tries) {
        if (!ending.isUnderway) {
            if (since > kSyncWait) [self abandon:@"our player didn't start"];
            return;
        }
        off = [ending offFrom:theirs];
        // In step; or close enough after every try (a 0.1 s swap that far apart is barely heard).
        if (fabs(off) <= MX_SYNC_TOLERANCE || (tries >= MX_SYNC_TRIES && fabs(off) <= MX_SYNC_LAST_CHANCE)) {
            @synchronized (self) {
                _change = MXChangeSwapping;
                _stepAt = CACurrentMediaTime();
            }
            Note([NSString stringWithFormat:@"in step with YouTube's player: %.1f ms apart (try %d)", off * 1000, tries]);
            return;
        }
        if (tries >= MX_SYNC_TRIES || !isfinite(off) || fabs(off) > 0.5) {
            [self abandon:[NSString stringWithFormat:@"our player wasn't in step (%.0f ms apart after %d tries)", off * 1000, tries]];
            return;
        }
        correction += off;
    } else if (!ending.isReady) {
        if (since > kReadyWait) [self abandon:@"the old song's sound wasn't ready in time"];
        return;
    }
    if (![ending startWith:theirs correction:correction]) { [self abandon:@"our player couldn't be started in step"]; return; }
    @synchronized (self) {
        _syncTries++;
        _syncCorrection = correction;
        _stepAt = CACurrentMediaTime();
    }
}

// The same sound plays on both, in step: it moves across to ours over 0.1 s, so
// the moment can't be heard.
- (void)stepSwapping {
    if (![self leavingStillPlays]) return;
    MXEnding *ending;
    AVSampleBufferRenderSynchronizer *theirs;
    CFTimeInterval host = CACurrentMediaTime();
    double f, youtube, ours;
    @synchronized (self) {
        ending = _ending;
        theirs = _leavingSync;
        f = (host - _stepAt) / kSwapSeconds;
    }
    if (!(theirs.rate > 0)) { [self abandon:@"you paused"]; return; }
    mx_change change = ending.change;
    // Later than this ours doesn't sound the same any more.
    double latest = change.kind == MX_CHANGE_MIX ? (change.speed != 1 ? change.ease : change.land) : change.down;
    if (f <= 0.2 && ending.now > latest - kSwapSeconds) { [self abandon:@"our player was ready too late"]; return; }
    mx_swap_gains(f, 1, &youtube, &ours);
    @synchronized (self) { _gain = (float)youtube; }
    [ending setShare:ours];
    [self applyGain];
    if (f < 1) return;
    @synchronized (self) {
        // One more step at silence, so YouTube's player is quiet before it moves.
        if (!_silentAt) { _silentAt = host; return; }
        _change = MXChangeHolding;
        _stepAt = host;
        _gain = 0;
    }
}

// Another song may be put next, or the next one's beat found, while the old one plays its last:
// the change is planned again for that.
- (void)lookAgain:(MXEnding *)ending every:(double)every {
    NSString *leavingId, *line;
    @synchronized (self) { leavingId = _leavingId; }
    [self lookAhead:leavingId every:every];
    @synchronized (self) {
        double heard = _nextKnown ? _nextBeats.seconds : 0;
        BOOL other = _nextId && ![_nextId isEqualToString:_expectedId];
        if (_change != MXChangeHolding || !_nextId || (!other && heard == _expectedHeard)) return;
        _expectedId = _nextId;
        _expectedHeard = heard;
        [ending planAgain:[self factsAt:ending.now]];
        NSString *name = MXProbeNameOf(_nextId);
        line = [NSString stringWithFormat:@"%@%@: %@", other ? @"another song is next now" : @"the next song was heard in the meantime", name ? [@", " stringByAppendingString:name] : @"",
                [self planForLog:ending.change at:ending.now]];
    }
    Note(line);
}

// The old song plays on ours. YouTube's goes along silently, and is told to go on just in time
// for the next song.
- (void)stepHolding {
    if (![self leavingStillPlays]) return;
    MXEnding *ending;
    AVSampleBufferRenderSynchronizer *theirs;
    YTPlayerViewController *player;
    NSString *leavingId;
    double songEnd;
    CFTimeInterval host = CACurrentMediaTime();
    @synchronized (self) {
        ending = _ending;
        theirs = _leavingSync;
        player = _player;
        leavingId = _leavingId;
        songEnd = _leavingEnd;
        [self notePause:!(theirs.rate > 0) host:host];
        if (theirs.rate > 0) _resumedAt = 0;
    }
    if (!(theirs.rate > 0)) { [ending setPaused:YES]; return; }
    if (!(ending.synchronizer.rate > 0) && ![ending startWith:theirs correction:0]) [ending setPaused:NO];
    [self lookAgain:ending every:kLookSoon];
    if (!player || ending.now < ending.change.go) return;
    [self lookAgain:ending every:0]; // from here on it's up to YouTube which song comes
    if (ending.now < ending.change.go) return;
    @synchronized (self) {
        if (_change != MXChangeHolding) return;
        _change = MXChangeLeaving;
        _seekAt = _stepAt = host;
        _pausedFor = 0;
    }
    [[YTMUListenLog shared] songEndingByItself:leavingId];
    [player seekToTime:songEnd]; // YouTube goes on as if the song had ended
}

// The old song plays on ours with its part of the change; the next song comes in on
// YouTube's, or on ours for a mix.
- (void)stepChanging {
    MXEnding *ending;
    YTPlayerViewController *player = _player;
    CFTimeInterval host = CACurrentMediaTime();
    NSString *videoId = nil, *why = nil;
    double mediaTime = NAN, in = 0, now;
    BOOL done = NO, paused = NO, shows;
    MXChange step;
    @try {
        videoId = [player currentVideoID];
        mediaTime = [player currentVideoMediaTime];
    } @catch (__unused NSException *e) {}
    [self bringIn:player song:videoId mediaTime:mediaTime host:host];
    [self hearHowLoud];
    mx_change change;
    @synchronized (self) {
        ending = _ending;
        shows = [self startShows:host];
        BOOL playing = _change != MXChangeFading || !_inSync || (shows ? _inSync.rate > 0 : !_pausedAt);
        [self notePause:!playing host:host];
        paused = !playing;
        // Its start has gone by, and it runs: nothing moves any more.
        if (_sure && _change == MXChangeFading && playing && !(_heldLeft > 0) && (!_heldSync || Seconds(_heldHost) < host)) [ending settle];
        change = ending.change;
        now = ending.now;
        in = mx_change_next_gain(&change, now + kStepSeconds); // its sound mustn't lose its very start
        // While the old song has sound left it goes on: it's never cut off with nothing to follow it.
        if (_change == MXChangeLeaving && host - _seekAt > _lead + _seekLead + kNewSongWait && mx_change_song_time(&change, now) >= _leavingSound) why = @"ended: the next song didn't start";
        // Also back to the song before.
        if (_change == MXChangeFading && _incomingId && videoId.length && ![videoId isEqualToString:_incomingId]) why = @"stopped: you skipped during the change";
        if (_change == MXChangeFading && host - _changeAt - _pausedFor > kLongestChange) why = @"ended: took too long";
        if (_pausedAt && host - _pausedAt > kLongestPause) why = @"ended: paused for long";
        if (ending.trouble) why = [@"ended: " stringByAppendingString:ending.trouble];
        done = why != nil;
        step = _change;
        // With our player in it, stepOpening works out YouTube's part.
        if (!done && !(step == MXChangeFading && _opening && _inSync)) _gain = (float)in;
    }
    if (!done && step == MXChangeFading) {
        if (paused || shows) [self stepEnding:ending host:host paused:paused];
        if (shows) [self checkLanding:ending change:change host:host];
        BOOL ours = [self stepOpening:change in:in host:host paused:paused || !shows];
        done = !ours && in >= 1 && mx_change_old_over(&change, now);
    }
    if (done) { [self finish:why]; return; }
    [self applyGain];
}

// YouTube starts the next song on a thread of its own, and a start takes a moment to show: the
// player says it runs before its clock does. Until then it neither plays nor stands still, and
// its clock says nothing. Called locked.
- (BOOL)startShows:(CFTimeInterval)host {
    if (!_fixed || !_inSync || _inSync != _heldSync || _heldLeft > 0) return YES;
    double left = Seconds(_heldHost) - host;
    return !(left > 0) || (_inSync.rate > 0 && fabs(MXClockNow(_inSync) - Seconds(_heldTime) + left) < kStartShows);
}

// Keeps count of pauses, so they don't count as part of the change. Called locked.
- (void)notePause:(BOOL)paused host:(CFTimeInterval)host {
    if (paused) {
        if (!_pausedAt) _pausedAt = host;
        else _pausedFor += host - _changeStep;
    } else if (_pausedAt) {
        _lastPause = host - _pausedAt;
        _pausedAt = 0;
        _resumedAt = host;
        _pauseNoted = NO;
        _endingKeep = _openingKeep = (mx_keep){0};
    }
    _changeStep = host;
}

// The old song pauses with the next one, and goes on exactly as far from it as it was:
// two players started again one after the other can be a quarter of a second off.
- (void)stepEnding:(MXEnding *)ending host:(CFTimeInterval)host paused:(BOOL)paused {
    if (paused) { [ending setPaused:YES]; return; }
    AVSampleBufferRenderSynchronizer *theirs;
    double apart, off;
    mx_keep_action action = MX_KEEP_FINE;
    BOOL running = ending.synchronizer.rate > 0;
    NSString *note = nil;
    @synchronized (self) {
        theirs = _inSync;
        off = running && theirs.rate > 0 ? [ending offFrom:theirs] : NAN;
        if (!_apartSeen && isfinite(off)) {
            _apart = off;
            _apartSeen = YES;
        }
        apart = _apart;
        // Not known when YouTube stopped it before it ran: the old song goes on from where it is.
        if (!running && !isfinite(apart)) apart = Seconds(ending.synchronizer.currentTime) - MXClockNow(theirs) - MX_START_AHEAD;
        if (_resumedAt && running && isfinite(apart)) action = mx_keep_step(&_endingKeep, off - apart, host);
        if (_resumedAt && !_pauseNoted && host - _resumedAt > kAfterPause) {
            _pauseNoted = YES;
            note = [NSString stringWithFormat:@"went on after a pause of %.1f s: the old song %.1f ms from its place%@", _lastPause, (off - apart) * 1000,
                    _opening && !_handedBack ? [NSString stringWithFormat:@", our player for the next one %.1f ms", [_opening offFrom:theirs] * 1000] : @""];
        }
    }
    if ((!running || action == MX_KEEP_ALIGN) && !MXFollowClock(ending.synchronizer, theirs, apart, kCMTimeInvalid)) [ending setPaused:NO];
    if (note) Note(note);
}

// How the next song came in, for the test log. Called locked.
- (NSString *)arrivalForLog:(MXSegment *)segment on:(AVSampleBufferAudioRenderer *)renderer {
    mx_change change = _ending.change;
    NSMutableString *line = [NSMutableString string];
    NSString *name = _incomingId ? MXProbeNameOf(_incomingId) : nil;
    [line appendFormat:@"next song%@: YouTube started it (%@) %.2f s after it was told", name ? [NSString stringWithFormat:@", %@,", name] : @"", _startCall ?: @"not seen", _startSeen ? _startSeenAt - _seekAt : NAN];
    if (_skipAt) [line appendFormat:@", sought to %.1f s%@", _skipTo, _skipOff ? @" (in vain)" : @""];
    if (_heldSync) [line appendFormat:@", its start held for %.2f s from %.2f s", _heldFor, Seconds(_heldTime)];
    else [line appendString:@", its start as it was"];
    if (_heldAgain) [line appendFormat:@", started %d more times", _heldAgain];
    if (segment) [line appendFormat:@"; %@ player, %.1f s of it loaded, its sound %@", renderer == _leaving ? @"same" : @"new", segment->last - segment->first,
                  isfinite(segment->soundStart) ? [NSString stringWithFormat:@"%.2f s in", segment->soundStart - segment->first] : @"not measured"];
    [line appendFormat:@"; %@, %.2f s of it lands at %.2f%@", change.kind == MX_CHANGE_MIX ? [NSString stringWithFormat:@"a mix of %.1f s", change.length] : change.echo ? @"beat to beat" : @"a short fade",
     change.enter, change.land, _incomingId ? @"" : @" (which song it is wasn't confirmed yet)"];
    return line;
}

// What YouTube loaded since it was told to go on, for the test log. Called locked.
- (NSString *)segmentsForLog {
    NSMutableArray *parts = [NSMutableArray array];
    for (AVSampleBufferAudioRenderer *renderer in _segments) {
        MXSegment *s = [_segments objectForKey:renderer];
        AVSampleBufferRenderSynchronizer *sync = [self synchronizerFor:renderer];
        [parts addObject:[NSString stringWithFormat:@"%@ player %.1f to %.1f s%@, %@", renderer == _leaving ? @"old" : @"new", s->first, s->last,
                          s->candidate ? @"" : @" (carrying on)", !sync ? @"no clock" : sync.rate > 0
                          ? [NSString stringWithFormat:@"at %.1f s", Seconds(sync.currentTime)] : @"stopped"]];
    }
    return parts.count ? [@"loaded since: " stringByAppendingString:[parts componentsJoinedByString:@" and "]] : @"nothing loaded since";
}

// Once: how far from its moment the next song really landed.
- (void)checkLanding:(MXEnding *)ending change:(mx_change)change host:(CFTimeInterval)host {
    double off;
    @synchronized (self) {
        AVSampleBufferRenderSynchronizer *theirs = _inSync;
        if (_landed || !_sure || !theirs || !isfinite(change.enter) || !(theirs.rate > 0) || MXClockNow(theirs) < change.enter + 0.1) return;
        if (_resumedAt && host - _resumedAt < kAfterPause) return; // still going back to its place
        _landed = YES;
        for (AVSampleBufferAudioRenderer *renderer in _segments) ((MXSegment *)[_segments objectForKey:renderer])->sound = nil; // done with
        // Where the old song was when that point of the new one was heard, against where it should have been.
        off = [ending offFrom:theirs] - _leavingOffset + change.enter - change.land;
    }
    Note([NSString stringWithFormat:@"the next song landed %.1f ms %@ its moment", fabs(off) * 1000, off < 0 ? @"before" : @"after"]);
}

// The next song's part of a mix, on our player: takes the sound over while the song is still
// silent, and gives it back to YouTube's once both sound the same. Leaves YouTube's part of
// the volume `in` in _gain. YES while our player has a part in it.
- (BOOL)stepOpening:(mx_change)change in:(double)in host:(CFTimeInterval)host paused:(BOOL)paused {
    MXOpening *opening;
    AVSampleBufferRenderSynchronizer *theirs;
    double carried;
    BOOL gone;
    float base;
    BOOL handedBack, inStepOnce, start = NO;
    CFTimeInterval passed;
    @synchronized (self) {
        opening = _opening;
        theirs = _inSync;
        if (!opening) return NO;
        gone = !theirs;
        if (gone) _opening = nil;
        start = !_lastStep && !paused; // it can't be put in step with a player that stands still
        passed = _lastStep ? host - _lastStep : 0;
        if (_lastStep || start) _lastStep = host;
        carried = _carried;
        handedBack = _handedBack;
        inStepOnce = _inStepOnce;
        NSNumber *wanted = _openingOf ? [_wanted objectForKey:_openingOf] : nil;
        base = wanted ? wanted.floatValue : 1;
    }
    if (gone) { // nothing left to be in step with, and its new player has the sound already
        [opening stop];
        Note(@"its bass isn't held back any more: YouTube changed its player");
        return NO;
    }
    double clock = MXClockNow(theirs);
    if (start) [opening startWith:theirs mix:change];
    if (paused) {
        [opening pause];
        @synchronized (self) { _gain = (float)((1 - carried) * in); }
        return YES;
    }
    NSString *note = nil, *trouble = nil;
    double off = NAN;
    if (opening.state == MXOpeningFailed) trouble = opening.trouble ?: @"it failed";
    else if (opening.state == MXOpeningPlaying && !handedBack) {
        if (!opening.isUnderway) [opening alignWith:theirs];
        else off = [opening offFrom:theirs];
        if (clock > change.enter + 0.2 && ![opening hasSoundAt:clock + 0.05]) trouble = @"it ran out of sound";
    }
    BOOL inStep = isfinite(off) && fabs(off) <= MX_SYNC_TOLERANCE;
    mx_keep_action keep = MX_KEEP_FINE;
    BOOL whole = [opening isWholeAt:clock];
    @synchronized (self) {
        if (opening.isUnderway && !handedBack) keep = mx_keep_step(&_openingKeep, off, host);
        if (keep == MX_KEEP_GIVE_UP) trouble = trouble ?: [NSString stringWithFormat:@"it wasn't in step (%.0f ms apart)", off * 1000];
        // Never took over in the time it had: the song goes on as it is.
        if (!inStepOnce && !trouble && clock > change.enter + change.length / 2) trouble = @"it wasn't ready in time";
    }
    if (keep == MX_KEEP_ALIGN) [opening alignWith:theirs];
    if (!handedBack && (trouble || whole)) {
        handedBack = YES;
        note = trouble ? [NSString stringWithFormat:@"its bass isn't held back%@: %@", inStepOnce ? @" any more" : @"", trouble]
                       : [NSString stringWithFormat:@"its bass is back, %.1f s after it landed: back on YouTube's player, %.1f ms apart (%@)",
                          clock - change.enter, off * 1000, opening.facts];
    } else if (!handedBack && inStep && !inStepOnce) {
        inStepOnce = YES;
        note = [NSString stringWithFormat:@"its bass is held back: on our player %.2f s %@ it landed, %.1f ms apart (%@)",
                fabs(clock - change.enter), clock < change.enter ? @"before" : @"after", off * 1000, opening.facts];
    }
    double move = passed / kSwapSeconds;
    if (handedBack) carried = MAX(0, carried - move);
    else if (inStepOnce) carried = MIN(1, carried + move);
    // The same sound on both, in step: the two parts add up. Ours rises by itself.
    @synchronized (self) {
        _carried = carried;
        _handedBack = handedBack;
        _inStepOnce = inStepOnce;
        _gain = (float)((1 - carried) * in);
    }
    [opening setVolume:(float)(base * carried)];
    if (note) Note(note);
    if (handedBack && carried <= 0) {
        [opening stop];
        @synchronized (self) { _opening = nil; }
        return NO;
    }
    return YES;
}

// Sets every YouTube renderer's volume again, through the hook that adds the gain.
- (void)applyGain {
    NSMutableArray *renderers = [NSMutableArray array];
    NSMutableArray *volumes = [NSMutableArray array];
    @synchronized (self) {
        for (AVSampleBufferAudioRenderer *r in _renderers) {
            NSNumber *wanted = [_wanted objectForKey:r];
            [renderers addObject:r];
            [volumes addObject:wanted ?: @1];
        }
    }
    for (NSUInteger i = 0; i < renderers.count; i++) [renderers[i] setVolume:[volumes[i] floatValue]];
}

// Before YouTube was told to go on: back to how it was. There may be time to try again;
// otherwise this song ends by itself.
- (void)abandon:(NSString *)why {
    @synchronized (self) {
        if (![self isBeforeLeaving]) return;
    }
    [self finish:[@"none: " stringByAppendingString:why]];
    @synchronized (self) { if (_takes < kMostTakes) _settled = NO; }
}

// For the last few changes in Your Musicx. Called locked.
- (void)remember:(mx_change)change to:(NSString *)next {
    YTMUChangeKind how = change.kind == MX_CHANGE_MIX ? YTMUChangeMix : change.echo ? YTMUChangeEcho : YTMUChangeFade;
    [[YTMUSongChanges shared] changedFrom:_leavingId named:MXProbeTitleOf(_leavingId) to:next named:MXProbeTitleOf(next)
                                      how:how seconds:change.length why:how == YTMUChangeFade ? _whyShort : nil];
}

- (void)finish:(NSString *)why {
    MXEnding *ending;
    NSMutableArray *openings = [NSMutableArray array];
    @synchronized (self) {
        if (_change == MXChangeNone && _gain == 1) return;
        if (why) Note(why);
        else if (_change == MXChangeFading) {
            Note(@"done");
            [self remember:_ending.change to:_incomingId ?: _expectedId];
        }
        ending = _ending;
        _ending = nil;
        _change = MXChangeNone;
        _gain = 1;
        if (_opening) [openings addObject:_opening];
        for (AVSampleBufferAudioRenderer *renderer in _segments) {
            MXOpening *opening = ((MXSegment *)[_segments objectForKey:renderer])->opening;
            if (opening) [openings addObject:opening];
        }
        [_segments removeAllObjects];
        _inSync = nil;
        _incomingId = nil;
        [self forgetStart];
    }
    [ending stop];
    [openings makeObjectsPerformSelector:@selector(stop)];
    [self applyGain];
}

@end
