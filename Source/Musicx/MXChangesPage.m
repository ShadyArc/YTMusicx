#import "MXChangesPage.h"
#import "MXDreamUI.h"
#import "MXSmoothChanges.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUSongChanges.h"

@implementation MXChangesPage {
    UILabel *_long;
    NSTimer *_look;
    NSString *_shown; // the last few as they are on the page
}

- (NSString *)title { return @"Song changes"; }
- (BOOL)titled { return YES; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
    // A change heard while the page is open belongs in its list.
    [_look invalidate]; // a swipe back that was let go
    __weak typeof(self) weakSelf = self;
    _look = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) {
        MXChangesPage *me = weakSelf;
        if (me && !me.scroll.isTracking && ![me->_shown isEqualToString:[me lastOnes]]) [me rebuild];
    }];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_look invalidate];
    _look = nil;
}

- (NSString *)lastOnes {
    NSMutableString *all = [NSMutableString string];
    for (YTMUSongChange *c in [YTMUSongChanges shared].last) [all appendFormat:@"%p %@ %@ %d\n", c, c.names, c.how, c.wrong];
    return all;
}

- (void)fill {
    YTMUSongChanges *changes = [YTMUSongChanges shared];
    BOOL on = [MXSmoothChanges isEnabled];
    __weak typeof(self) weakSelf = self;
    MXRow *smooth = [[MXRow alloc] initWithSymbol:@"waveform" title:@"Smooth song changes" note:@"Songs flow into each other"];
    smooth.end = MXSwitch(on, self, @selector(smoothSwitched:));
    [self.stack addArrangedSubview:smooth];

    // Nothing of it counts while they're off.
    UIStackView *rest = [UIStackView new];
    rest.axis = UILayoutConstraintAxisVertical;
    rest.alpha = on ? 1 : 0.35;
    rest.userInteractionEnabled = on;
    rest.accessibilityElementsHidden = !on;
    [self.stack addArrangedSubview:rest];
    [rest addArrangedSubview:MXSectionHead(@"How", nil, nil)];
    void (^always)(BOOL) = ^(BOOL shortOnes) { [YTMUSongChanges shared].alwaysShort = shortOnes; [weakSelf rebuild]; };
    [rest addArrangedSubview:MXRadio(@"On the beat", @"Like a DJ, when two songs match. Others get a short fade", !changes.alwaysShort, ^{ always(NO); })];
    [rest addArrangedSubview:MXRadio(@"Always a short fade", @"No mixing, just a soft hand-over", changes.alwaysShort, ^{ always(YES); })];

    if (!changes.alwaysShort) {
        [rest addArrangedSubview:MXSectionHead(@"How long", nil, nil)];
        MXSegments *length = [[MXSegments alloc] initWithItems:@[@"Short", @"Normal", @"Long"] solid:YES];
        length.selectedIndex = changes.length == YTMUMixShort ? 0 : changes.length == YTMUMixLong ? 2 : 1;
        [length addTarget:self action:@selector(lengthPicked:) forControlEvents:UIControlEventValueChanged];
        [rest addArrangedSubview:MXInset(length, 0, 16, 0)];
        _long = MXLabel(nil, 13, UIFontWeightRegular, MXDream.secondaryText);
        [self showLength];
        [rest addArrangedSubview:MXInset(_long, 9, 20, 0)];
    }
    [rest addArrangedSubview:MXInset(MXButton(@"Hear it with the next song", @"play.fill", NO, 50, ^{
        NSString *why = [MXSmoothChanges hearNext];
        [MXToast show:why ?: @"Going to the end of this song…" in:weakSelf.view];
    }), 16, 16, 10)];
    MXRow *silence = [[MXRow alloc] initWithSymbol:@"speaker.slash" title:@"Cut silence between songs" note:@"Never cuts into the music"];
    silence.end = MXSwitch(!changes.keepsSilence, self, @selector(silenceSwitched:));
    [rest addArrangedSubview:silence];

    _shown = [self lastOnes];
    NSArray<YTMUSongChange *> *last = changes.last;
    if (last.count || changes.wrongPairs) [self.stack addArrangedSubview:MXSectionHead(@"The last few", nil, nil)];
    for (YTMUSongChange *c in last) [self.stack addArrangedSubview:[self rowFor:c]];
    if (changes.wrongPairs) {
        MXRow *forget = [[MXRow alloc] initWithSymbol:@"arrow.counterclockwise" title:@"Forget what sounded wrong"
                                                 note:[YTMUCounted(changes.wrongPairs, @"pair of songs is", @"pairs of songs are") stringByAppendingString:@" treated with care now"]];
        forget.onTap = ^{ [[YTMUSongChanges shared] forgetWrongPairs]; [weakSelf rebuild]; [MXToast show:@"Forgotten" in:weakSelf.view]; };
        [self.stack addArrangedSubview:forget];
    }
    [self.stack addArrangedSubview:MXInset(MXLabel(@"Albums played in order and videos are left alone. A song it has not met uses about 0.5 MB, on Wi-Fi or mobile data.", 13, UIFontWeightRegular, MXDream.secondaryText), 14, 20, 4)];
}

- (UIView *)rowFor:(YTMUSongChange *)c {
    MXRow *row = [[MXRow alloc] initWithSymbol:[c.how hasPrefix:@"On the beat"] ? @"waveform" : @"speaker.1" title:c.names note:c.wrong && c.next.length ? [NSString stringWithFormat:@"%@\n%@", c.how, c.next] : c.how];
    MXTap *wrong = [MXTap new];
    UIImageView *thumb = [[UIImageView alloc] initWithImage:MXSymbol(c.wrong ? @"hand.thumbsdown.fill" : @"hand.thumbsdown", 18, UIImageSymbolWeightRegular)];
    thumb.contentMode = UIViewContentModeCenter;
    thumb.tintColor = MXDream.text;
    [wrong hold:thumb top:0 side:0 bottom:0];
    [wrong.widthAnchor constraintEqualToConstant:44].active = YES;
    [wrong.heightAnchor constraintEqualToConstant:44].active = YES;
    wrong.accessibilityLabel = [@"Sounded wrong: " stringByAppendingString:c.names];
    if (c.wrong) wrong.accessibilityTraits |= UIAccessibilityTraitSelected;
    __weak typeof(self) weakSelf = self;
    wrong.onTap = ^{
        [[YTMUSongChanges shared] set:c wrong:!c.wrong];
        [weakSelf rebuild];
        if (c.wrong && c.next.length) [MXToast show:c.next in:weakSelf.view];
    };
    row.end = wrong;
    return row;
}

- (void)showLength {
    YTMUMixLength length = [YTMUSongChanges shared].length;
    _long.text = [NSString stringWithFormat:@"About %.0f seconds on the beat.%@", [YTMUSongChanges secondsOf:length], length == YTMUMixLong ? @" Better for dance music than for songs with words." : @""];
}

- (void)lengthPicked:(MXSegments *)s {
    [YTMUSongChanges shared].length = s.selectedIndex == 0 ? YTMUMixShort : s.selectedIndex == 2 ? YTMUMixLong : YTMUMixNormal;
    [self showLength];
}

- (void)smoothSwitched:(UISwitch *)sw {
    [MXSmoothChanges setEnabled:sw.on];
    // After the switch has moved over.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf rebuild]; });
}
- (void)silenceSwitched:(UISwitch *)sw { [YTMUSongChanges shared].keepsSilence = !sw.on; }

@end
