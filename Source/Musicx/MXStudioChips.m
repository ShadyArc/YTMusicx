#import "MXStudioPrivate.h"
#import "MXChips.h"
#import "../AIPlaylist/YTMURules.h"
#import "../AIPlaylist/YTMUUsual.h"
#import "../AIPlaylist/YTMUVibeInterpreter.h"

// What's understood while typing: chips under the words, each to change with a tap. Only the phone reads
// here, so it keeps up; the AI, with a key, reads the request once more when the playlist is made.

static NSUInteger Usual(void) { return [YTMUUsual shared].songs ?: 25; }

@implementation MXStudioViewController (Chips)

- (UIView *)buildChips {
    self.chipHead = MXLabel(nil, 16, UIFontWeightSemibold, MXDream.text);
    self.chipHead.accessibilityTraits = UIAccessibilityTraitHeader;
    self.chipHolder = [UIStackView new];
    self.chipHolder.axis = UILayoutConstraintAxisVertical;
    self.chipIdeas = MXLabel(nil, 14, UIFontWeightRegular, MXDream.secondaryText);
    self.chipStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.chipHead, self.chipHolder, self.chipIdeas]];
    self.chipStack.axis = UILayoutConstraintAxisVertical;
    self.chipStack.spacing = 13;
    self.chipStack.hidden = YES;
    return self.chipStack;
}

- (void)buildCreatePill {
    __weak typeof(self) weakSelf = self;
    self.createPill = MXButton(@"Create", @"sparkles", YES, 54, ^{ [weakSelf generate]; });
    self.createPill.accessibilityLabel = @"Create my playlist";
    self.createPill.alpha = 0;
    self.createPill.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.createPill];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.pillBottom = [self.createPill.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
    NSLayoutConstraint *wide = [self.createPill.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-32];
    wide.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        self.pillBottom, wide,
        [self.createPill.widthAnchor constraintLessThanOrEqualToConstant:560],
        [self.createPill.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    ]];
}

#pragma mark - Typing

- (void)textViewDidChange:(UITextView *)textView {
    [self promptChanged];
    [self readSoon];
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (![text isEqualToString:@"\n"]) return YES;
    [self generate];
    return NO;
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    self.choosing = NO;
    [self startTyping];
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    if (!self.choosing) [self stopTyping];
}

- (void)startTyping {
    if (self.typing || self.state != MXStudioStateCompose) return;
    self.typing = YES;
    [self showChips];
    [self layTyping];
}

- (void)stopTyping {
    if (!self.typing) return;
    self.typing = self.choosing = NO;
    [self.promptView resignFirstResponder];
    [self showChips];
    [self layTyping];
}

// While typing only the request and its chips are there, with Create over the keyboard.
- (void)layTyping {
    BOOL on = self.typing;
    self.leftButton.symbol = on ? @"chevron.down" : self.state == MXStudioStateResult ? @"chevron.left" : @"xmark";
    if (on) self.leftButton.accessibilityLabel = @"Done typing";
    else if (self.state == MXStudioStateCompose) self.leftButton.accessibilityLabel = @"Close";
    UIEdgeInsets inset = self.composer.contentInset;
    inset.bottom = self.keyboardLift + (on ? 84 : 0);
    self.composer.contentInset = inset;
    self.composer.verticalScrollIndicatorInsets = inset;
    [self fitPrompt];
    [UIView animateWithDuration:0.28 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UIStackView *v in @[self.headStack, self.restStack]) {
            if (v.hidden != on) v.hidden = on; // set again inside an animation it confuses the stack
            v.alpha = on ? 0 : 1;
        }
        self.createPill.alpha = on ? 1 : 0;
        [self layPrompt];
        self.promptCard.layer.borderColor = [UIColor colorWithWhite:1 alpha:on ? 0.24 : 0.13].CGColor;
        [self.view layoutIfNeeded];
        if (on) self.composer.contentOffset = CGPointMake(0, -self.composer.adjustedContentInset.top);
    } completion:nil];
}

- (BOOL)pill { return !self.typing && !self.talkView && !self.hand.any && !self.promptView.text.length; }

// What's on the prompt: only its line, the words while typing, or the words with the buttons under them.
- (void)layPrompt {
    BOOL pill = self.pill, words = !pill && !self.typing;
    self.pillFace.alpha = pill ? 1 : 0;
    self.placeholderLabel.alpha = pill ? 0 : 1;
    self.createButton.alpha = self.spareButton.alpha = words ? 1 : 0;
    self.micButton.alpha = self.typing ? 0 : 1;
    if (self.micInPill.firstObject.active != pill) {
        [NSLayoutConstraint deactivateConstraints:pill ? self.micByCreate : self.micInPill];
        [NSLayoutConstraint activateConstraints:pill ? self.micInPill : self.micByCreate];
    }
    self.promptCard.layer.cornerRadius = pill ? 27 : 12;
}

// As high as the words while typing; else with room for the buttons under them.
- (void)fitPrompt {
    CGFloat wide = self.promptView.bounds.size.width, high = self.pill ? 54 : 164;
    if (self.typing && wide > 0) high = MAX(88, MIN(210, ceil([self.promptView sizeThatFits:CGSizeMake(wide, CGFLOAT_MAX)].height) + 12));
    CGFloat low = self.pill ? 0 : self.typing ? -4 : -60;
    if (fabs(self.promptHigh.constant - high) > 0.5) self.promptHigh.constant = high;
    if (fabs(self.promptLow.constant - low) > 0.5) self.promptLow.constant = low;
}

#pragma mark - Reading

- (void)readSoon {
    NSUInteger mine = ++self.readings;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.readings == mine) [weakSelf readNow];
    });
}

- (void)readNow {
    NSUInteger mine = ++self.readings, sources = [self selectedSources];
    // “Songs like this one” is about the song that's playing.
    NSString *text = [YTMUStart words:[self.promptView.text copy] ?: @"" playing:[self playingSong] about:NULL];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMURules *rules = [YTMURules shared];
        YTMUVibeQuery *read = rules ? [rules read:text sources:sources] : [YTMUVibeInterpreter localInterpret:text sources:sources];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXStudioViewController *s = weakSelf;
            if (!s || s.readings != mine) return; // they typed on
            s.reading = read;
            [s showChips];
        });
    });
}

#pragma mark - Chips

- (YTMUVibeQuery *)understood { return self.reading ? [self.hand on:self.reading] : nil; }

// The chip of a kind as it is now, or the one to add it with.
- (YTMUChip *)chipOf:(NSString *)kind text:(NSString *)text {
    YTMUVibeQuery *q = [self understood];
    if (!q) return nil;
    YTMUChip *same = nil;
    for (YTMUChip *c in [YTMUChips in:q usual:Usual()]) {
        if (![c.kind isEqualToString:kind]) continue;
        if (!text || [c.text isEqualToString:text]) return c;
        same = same ?: c;
    }
    if (same) return same;
    for (YTMUChip *c in [YTMUChips toAddTo:q usual:Usual()]) if ([c.kind isEqualToString:kind]) return c;
    return nil;
}

- (void)showChips {
    YTMUVibeQuery *q = [self understood];
    BOOL words = [self.promptView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    NSArray<YTMUChip *> *chips = q && (words || self.hand.any) ? [YTMUChips in:q usual:Usual()] : @[];
    BOOL shown = q && (self.typing || words || self.hand.any);
    if (self.chipStack.hidden != !shown) self.chipStack.hidden = !shown;
    if (self.sourceTop.hidden != !shown) self.sourceTop.hidden = !shown;
    if (self.sourceLow.hidden != shown) self.sourceLow.hidden = shown; // once is enough
    if (!shown) { self.chipsShown = nil; return; }
    self.chipHead.text = chips.count ? @"What I got from that" : words ? @"Tell me more, or pick something" : @"Say it your way, or pick something";
    NSString *also = [YTMUChips alsoSay:q];
    self.chipIdeas.text = also ? [NSString stringWithFormat:@"You could %@say: %@", chips.count ? @"also " : @"", also] : nil;
    self.chipIdeas.hidden = !also;
    [self promptChanged]; // a chip is enough to create one

    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (YTMUChip *c in chips) [all addObject:[NSString stringWithFormat:@"%@ %@", c.kind, c.text]];
    NSString *now = [all componentsJoinedByString:@"\n"];
    if ([self.chipsShown isEqualToString:now]) return; // they stay under the finger
    self.chipsShown = now;
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (YTMUChip *c in chips) {
        NSString *kind = c.kind, *text = c.text;
        MXTap *chip = MXChip(text, MXChipSymbol(kind), YES, ^{ [weakSelf open:[weakSelf chipOf:kind text:text]]; });
        chip.accessibilityHint = @"Double tap to change it";
        [views addObject:chip];
    }
    [views addObject:MXChip(@"Add", @"plus", NO, ^{ [weakSelf addChip]; })];
    for (UIView *v in [self.chipHolder.arrangedSubviews copy]) [v removeFromSuperview];
    MXFlow *flow = [[MXFlow alloc] initWithViews:views];
    [self.chipHolder addArrangedSubview:flow];
    flow.alpha = 0;
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ flow.alpha = 1; } completion:nil];
}

// The keyboard makes room for a sheet; what's typed and its chips stay where they are.
- (void)makeRoom {
    [MXDream tap];
    self.choosing = self.typing;
    [self.promptView resignFirstResponder];
}

- (void)open:(YTMUChip *)chip {
    if (!chip) return;
    [self makeRoom];
    __weak typeof(self) weakSelf = self;
    [[MXChipSheet sheetFor:chip pick:^YTMUChip *(NSDictionary *settings) {
        MXStudioViewController *s = weakSelf;
        if (!s.reading) return nil;
        if (settings.count) [s.hand set:settings reading:s.reading];
        [s showChips];
        return [s chipOf:chip.kind text:nil];
    } typed:^NSDictionary *(NSString *text, YTMUChip *now) {
        YTMUVibeQuery *q = [weakSelf understood];
        return q ? [YTMUChips typed:text for:now in:q] : nil;
    }] showFrom:self];
}

- (void)addChip {
    YTMUVibeQuery *q = [self understood];
    if (!q) return;
    [self makeRoom];
    __weak typeof(self) weakSelf = self;
    [[MXChipSheet adding:[YTMUChips toAddTo:q usual:Usual()] then:^(YTMUChip *chip) { [weakSelf open:chip]; }] showFrom:self];
}

@end
