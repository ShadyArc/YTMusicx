#import "MXTalkOver.h"
#import "MXDreamUI.h"
#import "MXPage.h"
#import "MXTalk.h"
#import "MXTalkCard.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUSpoken.h"

@implementation MXTalkOver {
    __weak UIViewController *_page;
    NSString *_typed;
    void (^_done)(NSString *);
    MXTalk *_talk;
    UIView *_shade;
    MXTalkCard *_card;
}

+ (instancetype)on:(UIViewController *)page typed:(NSString *)typed done:(void (^)(NSString *))done {
    MXTalkOver *o = [self new];
    o->_page = page;
    o->_typed = [typed copy] ?: @"";
    o->_done = [done copy];
    [o start];
    return o;
}

- (void)start {
    [_page.view endEditing:YES];
    MXTalk *talk = _talk = [MXTalk new];
    __weak typeof(self) weakSelf = self;
    // Not before the microphone is really open: iOS may still be asking whether it may.
    talk.onLevel = ^(CGFloat level) { [[weakSelf shown] showLevel:level]; };
    talk.onWords = ^(NSString *text) { [[weakSelf shown] showWords:text]; };
    talk.onEnd = ^(NSString *text, NSString *problem, BOOL inSettings) {
        // After it has put the sound back and is done with itself.
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf endedWith:text problem:problem inSettings:inSettings]; });
    };
    [talk startWithArtists:[MXTalkOver artists]];
}

- (void)endedWith:(NSString *)text problem:(NSString *)problem inSettings:(BOOL)inSettings {
    if (!_talk) return; // cancelled meanwhile
    void (^done)(NSString *) = _done;
    UIViewController *page = _page;
    [self cancel];
    if (problem) [MXTalkOver say:problem inSettings:inSettings on:page];
    else if (!text.length) [MXToast show:@"I didn't hear anything" in:page.view];
    else [MXDream success];
    if (done) done(!problem && text.length ? [YTMUSpoken adding:text to:_typed] : nil);
}

- (void)forget {
    void (^done)(NSString *) = _done;
    [self cancel];
    if (done) done(nil);
}

- (void)cancel {
    [_talk cancel];
    _talk = nil;
    _done = nil;
    _card = nil;
    UIView *shade = _shade;
    _shade = nil;
    shade.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.2 animations:^{ shade.alpha = 0; } completion:^(BOOL done) { [shade removeFromSuperview]; }];
}

- (void)dealloc {
    [_talk cancel];
    [_shade removeFromSuperview];
}

- (MXTalkCard *)shown {
    UIViewController *page = _page;
    if (_card || !_talk || !page) return _card;
    MXTalkCard *card = _card = [[MXTalkCard alloc] initWithTyped:_typed solid:YES];
    __weak typeof(self) weakSelf = self;
    card.onForget = ^{ [weakSelf forget]; };
    card.onDone = ^{ [weakSelf stop]; };
    UIView *shade = _shade = [UIView new];
    shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
    shade.accessibilityViewIsModal = YES;
    MXFill(shade, page.view, 0, 0, 0);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [shade addSubview:card];
    UILayoutGuide *safe = page.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-20];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        wide,
        [card.widthAnchor constraintLessThanOrEqualToConstant:640],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [card.heightAnchor constraintEqualToConstant:164],
    ]];
    [page.view layoutIfNeeded];
    shade.alpha = 0;
    if (![MXDream reduceMotion]) card.transform = CGAffineTransformMakeTranslation(0, 40);
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        shade.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
    return card;
}

- (void)stop {
    [_card showEnding];
    [_talk stop];
}

+ (NSArray<NSString *> *)artists {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (NSArray *a in [[YTMUListenLog shared] topArtists:50]) if ([a.firstObject isKindOfClass:[NSString class]]) [names addObject:a.firstObject];
    NSCountedSet<NSString *> *counts = [NSCountedSet set];
    for (YTMUTrack *t in [YTMULibrary shared].tracks) if (t.artist.length) [counts addObject:t.artist];
    [names addObjectsFromArray:[counts.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger x = [counts countForObject:a], y = [counts countForObject:b];
        return x == y ? [a compare:b] : x > y ? NSOrderedAscending : NSOrderedDescending;
    }]];
    return names.array;
}

+ (void)say:(NSString *)problem inSettings:(BOOL)inSettings on:(UIViewController *)page {
    [MXDream warning];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Can't listen" message:problem preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:inSettings ? @"Not now" : @"OK" style:UIAlertActionStyleCancel handler:nil]];
    if (inSettings) [a addAction:[UIAlertAction actionWithTitle:@"Open Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    }]];
    [page presentViewController:a animated:YES completion:nil];
}

@end
