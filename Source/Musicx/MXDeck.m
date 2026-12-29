#import "MXDeck.h"
#import "MXDreamUI.h"
#import "MXPage.h"
#import "MXPlayer.h"
#import "MXProbe.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMURules.h"
#import "../AIPlaylist/YTMUTaste.h"
#import "../AIPlaylist/YTMUUsual.h"

NSString *const MXDeckDidChangeNotification = @"MXDeckDidChangeNotification";

static const NSUInteger kMostQueued = 50; // songs YouTube's temporary list can hold

static NSTimeInterval Now(void) { return [NSDate date].timeIntervalSince1970; }

@interface MXDeck ()
@property (nonatomic, weak) YTMUAccountPlace *place;
@property (nonatomic, strong, readwrite) YTMUPickFacts *facts;
@property (nonatomic, readwrite) BOOL reading, working, noMusic;
@property (nonatomic, copy, readwrite) NSString *problem;
@property (nonatomic) BOOL again;                          // asked for while it was working
@property (nonatomic, strong) dispatch_queue_t queue;      // where it counts
@property (nonatomic, strong) YTMUPlaylistEngine *engine;  // only there
@property (nonatomic, copy) NSString *engineState, *state; // what it was made from; what's so now. Only there
@end

@implementation MXDeck

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        _queue = dispatch_queue_create("musicx.deck.count", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    }
    return self;
}

- (void)accountLeft { dispatch_async(self.queue, ^{ self.engine = nil; }); }

- (YTMUCards *)cards { return [self.place personal:[YTMUCards class]]; }

- (void)tell { [[NSNotificationCenter defaultCenter] postNotificationName:MXDeckDidChangeNotification object:self]; }

#pragma mark - What they come from

static NSString *StampOf(YTMUAccountPlace *place, NSString *file) {
    NSString *path = [place pathFor:file];
    NSDictionary *a = path ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] : nil;
    return [NSString stringWithFormat:@"%.0f-%llu", a.fileModificationDate.timeIntervalSince1970, a.fileSize];
}

// All that changes the cards, in a few words: another one means they're worked out again.
static NSString *StateOf(YTMUAccountPlace *place, NSArray<YTMUTrack *> *tracks) {
    YTMUFeatureStore *store = [YTMUFeatureStore shared];
    YTMUUsual *usual = [place personal:[YTMUUsual class]];
    NSUInteger liked = 0, known = 0, heard = 0, fixed = 0;
    for (YTMUTrack *t in tracks) {
        YTMUSongFeatures *f = [store featuresFor:t.videoId];
        liked += [t.source isEqualToString:@"liked"];
        known += [YTMULibraryInsights isAnalyzed:f];
        heard += f.soundDone;
        if (f.fixed) fixed = fixed * 31 + f.fixed.description.hash;
    }
    return [NSString stringWithFormat:@"%lu/%lu known %lu heard %lu fixed %lu learns %d taste %@ rules %@ usual %ld %ld %d %d", (unsigned long)liked, (unsigned long)tracks.count,
            (unsigned long)(known / 25), (unsigned long)(heard / 25), (unsigned long)fixed, [YTMUListenLog isEnabled], StampOf(place, @"taste.json"), StampOf(place, @"rules.json"),
            (long)usual.songs, (long)usual.perArtist, usual.clean, usual.anyVersion];
}

static void Fill(YTMUDeckFacts *said, YTMUAccountPlace *place, NSArray<YTMUTrack *> *tracks) {
    YTMUFeatureStore *store = [YTMUFeatureStore shared];
    YTMUListenLog *log = [place personal:[YTMUListenLog class]];
    BOOL learns = [YTMUListenLog isEnabled];
    NSTimeInterval now = Now();
    said.now = said.now ?: now;
    said.library = tracks;
    said.shelf = [YTMUShelf shelfOf:tracks song:^YTMUSongFeatures *(NSString *vid) { return [store featuresFor:vid]; }
                              stats:^YTMUListenStats *(NSString *vid) { return [log statsFor:vid]; }
                             picked:^BOOL(YTMUTrack *t) { return [store isPicked:t]; }
                          canListen:[YTMUFeatureStore canListen] now:now];
    said.listening = learns ? [log listening] : nil;
    if (learns) {
        NSMutableDictionary<NSString *, YTMUListenStats *> *listens = [NSMutableDictionary dictionary];
        for (YTMUTrack *t in tracks) if (t.videoId) listens[t.videoId] = [log statsFor:t.videoId];
        said.listens = listens;
    }
    said.taste = [place personal:[YTMUTaste class]];
    said.allLikes = [YTMULibrary allLikesIn:tracks];
}

- (YTMUPlaylistEngine *)engineOf:(NSArray<YTMUTrack *> *)tracks {
    if (self.place != [YTMUAccount shared].place) return nil; // its taste and rules are those of who's signed in
    YTMUPlaylistEngine *engine = [[YTMUPlaylistEngine alloc] initWithLibrary:tracks];
    engine.playlistLabels = [(YTMULibrary *)[self.place personal:[YTMULibrary class]] playlistLabels];
    return engine;
}

#pragma mark - Working them out

- (void)refresh {
    if (!self.place.name) return; // nobody is signed in
    if (self.working || self.reading) { self.again = YES; return; }
    YTMULibrary *library = [self.place personal:[YTMULibrary class]];
    if (![library hasSavedCopy]) { [self read:library]; return; }
    [self work:library];
}

// Only the first time: from then on there's a copy on the phone.
- (void)read:(YTMULibrary *)library {
    self.reading = YES;
    self.problem = nil;
    [self tell];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [[YTMUAccount shared] passWithin:5]; // whose music it is comes first
        NSError *error = nil;
        MXDeck *deck = weakSelf;
        NSArray *tracks = deck && deck.place == [YTMUAccount shared].place ? [library load:&error] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            MXDeck *s = weakSelf;
            s.reading = NO;
            s.problem = tracks ? nil : error.localizedDescription ?: @"Your songs couldn't be read just now.";
            if (tracks) [s work:library]; else [s tell];
        });
    });
}

- (void)work:(YTMULibrary *)library {
    self.working = YES;
    self.again = NO;
    YTMUAccountPlace *place = self.place;
    YTMUCards *cards = self.cards;
    BOOL waiting = !cards.rows; // they look at an empty place
    if (waiting) [self tell];
    dispatch_async(dispatch_get_global_queue(waiting ? QOS_CLASS_USER_INITIATED : QOS_CLASS_UTILITY, 0), ^{
        CFTimeInterval began = CACurrentMediaTime();
        NSArray<YTMUTrack *> *tracks = [library knownTracks] ?: @[];
        NSString *state = StateOf(place, tracks);
        __block BOOL same = NO;
        dispatch_sync(self.queue, ^{
            same = [state isEqualToString:self.state];
            self.state = state;
        });
        YTMUPickFacts *picks = nil;
        BOOL due = tracks.count && [cards isDue:state at:Now()];
        if (tracks.count && (due || !same || !self.facts)) {
            // The one that counts gets ready first: a tap on Play now shouldn't wait for all this.
            dispatch_async(self.queue, ^{ [[self counting] whatFits:[YTMUVibeQuery defaultQuery]]; });
            YTMUDeckFacts *facts = [YTMUDeckFacts new];
            Fill(facts, place, tracks);
            picks = [YTMUPickFacts of:facts];
            YTMUPlaylistEngine *engine = due ? [self engineOf:tracks] : nil;
            if (engine) {
                __block NSUInteger counts = 0;
                YTMUFitting *(^fits)(YTMUVibeQuery *) = ^YTMUFitting *(YTMUVibeQuery *q) { @autoreleasepool { counts++; return [engine whatFits:q]; } };
                [cards workOut:state at:Now() from:^NSArray<YTMUCardRow *> *(YTMUDeckFacts *said) {
                    said.shelf = facts.shelf; said.library = facts.library; said.listening = facts.listening;
                    said.listens = facts.listens; said.taste = facts.taste; said.allLikes = facts.allLikes;
                    return [YTMUDeck rowsFrom:said fits:fits];
                } fits:fits];
                [self note:cards took:CACurrentMediaTime() - began counts:counts of:tracks.count];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.working = NO;
            self.noMusic = !tracks.count;
            if (picks) self.facts = picks;
            [self tell];
            if (self.again) [self refresh];
        });
    });
}

- (void)note:(YTMUCards *)cards took:(CFTimeInterval)took counts:(NSUInteger)counts of:(NSUInteger)songs {
    BOOL names = [YTMUListenLog isRecording];
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (YTMUCardRow *r in cards.rows) {
        NSMutableArray<NSString *> *in = [NSMutableArray array];
        for (YTMUCard *c in r.cards) [in addObject:names ? [NSString stringWithFormat:@"%@ (%lu)", c.name, (unsigned long)c.count] : @(c.count).stringValue];
        [all addObject:[NSString stringWithFormat:@"%@: %@", r.key, [in componentsJoinedByString:@", "]]];
    }
    MXProbeNote([NSString stringWithFormat:@"Cards: worked out from %lu songs in %.1f s, %lu counts%@. %@", (unsigned long)songs, took, (unsigned long)counts,
                 cards.newerWait ? @", shown the next time" : @"", [all componentsJoinedByString:@" · "]]);
}

- (void)newOnes {
    YTMUCards *cards = self.cards;
    BOOL there = cards.newerWait;
    [cards newOnes:Now()];
    [self tell];
    if (!there) [self refresh];
}

#pragma mark - Counting

// Only on its queue.
- (YTMUPlaylistEngine *)counting {
    if (self.engine && [self.engineState isEqualToString:self.state ?: @""]) return self.engine;
    YTMULibrary *library = [self.place personal:[YTMULibrary class]];
    NSArray<YTMUTrack *> *tracks = [library hasSavedCopy] ? [library knownTracks] : nil;
    self.engine = tracks.count ? [self engineOf:tracks] : nil;
    self.engineState = self.state ?: @"";
    return self.engine;
}

- (void)ask:(id (^)(YTMUPlaylistEngine *engine))work then:(void (^)(id found))then {
    dispatch_async(self.queue, ^{
        id found = nil;
        @autoreleasepool {
            YTMUPlaylistEngine *engine = [self counting];
            engine.only = nil; engine.givenBefore = nil;
            found = engine ? work(engine) : nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (then) then(found); });
    });
}

- (void)count:(YTMUVibeQuery *)query among:(NSArray<YTMUTrack *> *)songs still:(BOOL (^)(void))still then:(void (^)(YTMUFitting *fitting))then {
    YTMUVibeQuery *q = [query copy];
    [self ask:^id(YTMUPlaylistEngine *engine) {
        if (still && !still()) return nil;
        engine.only = songs;
        return [engine whatFits:q];
    } then:^(YTMUFitting *f) { if (f && (!still || still())) then(f); }];
}

#pragma mark - Playing one

- (void)songsOf:(YTMUCard *)card then:(void (^)(NSArray<YTMUTrack *> *songs))then {
    NSString *key = card ? card.key : @"now";
    YTMUCards *cards = self.cards;
    YTMUVibeQuery *q = [card query];
    YTMUUsual *usual = [self.place personal:[YTMUUsual class]];
    NSUInteger count = usual.songs > 0 ? (NSUInteger)usual.songs : 25;
    if (q.everything) count = kMostQueued;
    else if (q.minutes > 0) count = (NSUInteger)ceil(q.minutes / 3.5);
    else if (q.countSaid && q.count > 0) count = (NSUInteger)q.count;
    count = MAX(1, MIN(kMostQueued, count));
    CFTimeInterval began = CACurrentMediaTime();
    [self ask:^id(YTMUPlaylistEngine *engine) {
        engine.givenBefore = [cards given:key];
        if (!card) return [engine somethingNow:count];
        if (card.start.songs) {
            NSArray<YTMUTrack *> *all = [engine quickOrder:card.start.songs];
            return all.count > kMostQueued ? [all subarrayWithRange:NSMakeRange(0, kMostQueued)] : all;
        }
        engine.only = card.start.among;
        return [engine quick:q count:count];
    } then:^(NSArray<YTMUTrack *> *songs) {
        if (songs.count) {
            [cards gave:[songs valueForKey:@"videoId"] for:key];
            [cards tapped:card];
        }
        MXProbeNote([NSString stringWithFormat:@"Cards: %@ picked %lu songs in %.2f s", !card ? @"Play now" : [YTMUListenLog isRecording] ? [NSString stringWithFormat:@"▶ on “%@”", card.name] : @"▶ on a card",
                     (unsigned long)songs.count, CACurrentMediaTime() - began]);
        then(songs);
    }];
}

- (YTMUStart *)startOf:(YTMUCard *)card {
    YTMUStart *start = card.start;
    if (start) { // its own: this one is marked as the card's
        NSDictionary *d = start.dictionaryValue;
        start = (d ? [YTMUStart startWithDictionary:d] : nil) ?: start;
    } else start = [YTMUStart made:card.name reads:^YTMUVibeQuery *(NSUInteger sources, BOOL *usedAI) {
        if (usedAI) *usedAI = NO;
        return [card query];
    }];
    start.title = card.name;
    start.card = card.key;
    return start;
}

@end

#pragma mark - What's said under the player

static UIView *sBar;
static NSUInteger sBarTurn;

static UIWindow *KeyWindow(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) return w;
    return [UIApplication sharedApplication].windows.firstObject;
}

@interface MXPlayingBar : UIView
@end
@implementation MXPlayingBar
- (void)drag:(UIPanGestureRecognizer *)pan {
    CGFloat y = [pan translationInView:self].y;
    if (pan.state == UIGestureRecognizerStateChanged) { self.transform = CGAffineTransformMakeTranslation(0, y > 0 ? y : y / 6); return; }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;
    if (y > 28 || [pan velocityInView:self].y > 400) { MXHidePlaying(); return; }
    [UIView animateWithDuration:0.25 animations:^{ self.transform = CGAffineTransformIdentity; }];
}
- (BOOL)accessibilityPerformEscape { MXHidePlaying(); return YES; }
@end

void MXHidePlaying(void) {
    UIView *bar = sBar;
    sBar = nil;
    if (!bar) return;
    bar.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{
        bar.alpha = 0;
        bar.transform = CGAffineTransformMakeTranslation(0, 40);
    } completion:^(BOOL done) { [bar removeFromSuperview]; }];
}

void MXSayPlaying(NSString *what, void (^see)(void)) {
    UIWindow *window = KeyWindow();
    if (!window || !what.length) return;
    [sBar removeFromSuperview];
    MXPlayingBar *bar = [MXPlayingBar new];
    bar.backgroundColor = MXDream.dusk;
    bar.layer.cornerRadius = 16;
    bar.layer.cornerCurve = kCACornerCurveContinuous;
    bar.layer.borderWidth = 1;
    bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.1].CGColor;
    bar.layer.shadowOpacity = 0.45;
    bar.layer.shadowRadius = 16;
    bar.layer.shadowOffset = CGSizeMake(0, 6);
    bar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UILabel *title = MXLabel(what, 15, UIFontWeightBold, MXDream.text), *note = MXLabel(@"Nothing saved", 13.5, UIFontWeightRegular, MXDream.secondaryText);
    title.numberOfLines = 2;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[title, note]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 1;
    texts.isAccessibilityElement = YES;
    texts.accessibilityLabel = [NSString stringWithFormat:@"%@. Nothing saved", what];
    UILabel *name = MXLabel(@"See list", 14.5, UIFontWeightSemibold, MXDream.night);
    name.numberOfLines = 1;
    MXTap *button = [MXTap new];
    [button hold:name top:12 side:16 bottom:12];
    button.backgroundColor = [UIColor whiteColor];
    button.layer.cornerRadius = 21;
    button.accessibilityLabel = @"See list";
    button.accessibilityHint = @"To change it or keep it as a playlist";
    button.onTap = ^{ [MXDream tap]; MXHidePlaying(); if (see) see(); };
    [button setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [button setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [name setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[texts, button]];
    line.alignment = UIStackViewAlignmentCenter;
    line.spacing = 12;
    MXFill(line, bar, 11, 14, 11);
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [window addSubview:bar];
    UILayoutGuide *safe = window.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [bar.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-28];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [bar.widthAnchor constraintLessThanOrEqualToConstant:520],
        [bar.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-14],
    ]];
    [bar addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:bar action:@selector(drag:)]];
    sBar = bar;
    NSUInteger turn = ++sBarTurn;
    bar.alpha = 0;
    bar.transform = CGAffineTransformMakeTranslation(0, 40);
    [UIView animateWithDuration:0.45 delay:0.3 usingSpringWithDamping:0.85 initialSpringVelocity:0.2 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        bar.alpha = 1;
        bar.transform = CGAffineTransformIdentity;
    } completion:nil];
    BOOL spoken = UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning();
    if (spoken) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [NSString stringWithFormat:@"%@. Nothing saved. See list is at the bottom.", what]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((spoken ? 40 : 10) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (turn == sBarTurn && sBar == bar) MXHidePlaying();
    });
}

void MXPlayAtOnce(NSArray<YTMUTrack *> *songs, NSString *what, YTMUStart *list) {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (YTMUTrack *t in songs) if (t.videoId.length) [ids addObject:t.videoId];
    if (!ids.count) return;
    MXHidePlaying();
    YTMUAccountPlace *place = [YTMUAccount shared].place;
    [MXPlayer closeMusicxScreens:^{
        [MXPlayer playIds:ids from:0 savedPlaylist:nil done:^(BOOL started) {
            if (!started) return;
            MXSayPlaying(what, ^{
                if (list && place == [YTMUAccount shared].place) [MXStudioViewController make:list from:[MXPlayer topScreen]];
            });
        }];
    }];
}
