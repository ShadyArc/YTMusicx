#import "MXAITab.h"
#import "MXDreamUI.h"
#import "MXFormSheet.h"
#import "MXKeyFlow.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUAIClient.h"

static YTMURules *Rules(void) { return [[YTMUAccount shared].place personal:[YTMURules class]]; }

static NSString *NameOf(NSString *provider) {
    return [provider isEqualToString:YTMUAIProviderGemini] ? @"Gemini" : [provider isEqualToString:YTMUAIProviderClaude] ? @"Claude" : @"Your phone";
}
static BOOL HasKey(NSString *provider) {
    return [provider isEqualToString:YTMUAIProviderGemini] ? [YTMUAIClient geminiKey].length > 0 : [provider isEqualToString:YTMUAIProviderClaude] ? [YTMUAIClient claudeKey].length > 0 : YES;
}

static UIView *Tight(UIView *v) {
    [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return v;
}

static UIImageView *Icon(NSString *symbol, CGFloat size, UIColor *color) {
    UIImageView *i = [[UIImageView alloc] initWithImage:MXSymbol(symbol, size, UIImageSymbolWeightMedium)];
    i.contentMode = UIViewContentModeCenter;
    i.tintColor = color;
    return (UIImageView *)Tight(i);
}

// A card to tap, with something at its end.
static UIView *Card(NSString *title, NSString *note, UIView *end, void (^tapped)(void)) {
    MXTap *tap = [MXTap new];
    UIStackView *words = [UIStackView new];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 2;
    [words addArrangedSubview:MXLabel(title, 16, UIFontWeightMedium, MXDream.text)];
    if (note.length) [words addArrangedSubview:MXLabel(note, 14, UIFontWeightRegular, MXDream.secondaryText)];
    tap.accessibilityLabel = note.length ? [NSString stringWithFormat:@"%@, %@", title, note] : title;
    tap.accessibilityHint = @"Change or remove it";
    tap.onTap = tapped;
    [tap hold:words top:14 side:0 bottom:14];
    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[tap, Tight(end)]];
    line.spacing = 14;
    line.alignment = UIStackViewAlignmentCenter;
    MXFill(line, card, 0, 16, 0);
    [card.heightAnchor constraintGreaterThanOrEqualToConstant:58].active = YES;
    return MXInset(card, 0, 16, 8);
}

void MXTeachWord(UIViewController *page, YTMUOwnWord *word, void (^saved)(void)) {
    YTMURules *rules = Rules();
    __weak UIViewController *weakPage = page;
    MXFormSheet *sheet = [[MXFormSheet alloc] initWithTitle:@"What does it mean?"
        lines:@[@[@"When I say", word.word ?: @"", @"gym"], @[@"I mean", word.meaning ?: @"", @"fast, 125 to 150 BPM, hip-hop"]]
        help:@"Say it any way you like, or point to a playlist, like “songs like Leg Day”."];
    __block NSString *learned = nil;
    sheet.save = ^NSString *(NSArray<NSString *> *texts) {
        // Without the quotes someone may put around it.
        learned = [texts[0] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \"“”'"]].lowercaseString;
        NSString *why = [rules teach:learned means:texts[1]];
        if (!why && word && ![word.word isEqualToString:learned]) [rules forgetWord:word.word]; // it was renamed
        return why;
    };
    sheet.saved = ^{
        [MXToast show:[NSString stringWithFormat:@"It knows “%@” now", learned] in:weakPage.view];
        if (saved) saved();
    };
    if (word) [[sheet add:@"Forget this word" note:nil symbol:@"trash" then:^{
        [rules forgetWord:word.word];
        [MXToast show:[NSString stringWithFormat:@"“%@” is just a word again", word.word] in:weakPage.view];
        if (saved) saved();
    }] makeRed];
    [sheet showFrom:page];
}

@interface MXAITab ()
@property (nonatomic, copy) NSArray<YTMURule *> *shown; // the rules on the page, by the tag of their switch
@end

@implementation MXAITab {
    __weak MXPage *_page;
    UIStackView *_stack;
}

- (instancetype)initWithPage:(MXPage *)page {
    if ((self = [super init])) _page = page;
    return self;
}

- (void)fill:(UIStackView *)stack {
    _stack = stack;
    [self fillStatus];
    [self fillRules];
    [self fillWords];
    [self fillWhich];
    [self fillMay];
    [self fillKeys];
}

- (void)say:(NSString *)text color:(UIColor *)color { [_stack addArrangedSubview:MXInset(MXLabel(text, 13, UIFontWeightRegular, color), 6, 20, 4)]; }

- (MXRow *)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note tap:(void (^)(void))tap {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    [_stack addArrangedSubview:row];
    return row;
}

#pragma mark - The one in use

- (void)fillStatus {
    NSString *provider = [YTMUAIClient provider], *standIn = [YTMUAIClient standIn], *why = [YTMUAIClient whyNotWorking];
    BOOL phone = [provider isEqualToString:YTMUAIProviderDevice], has = HasKey(provider), fine = phone || (has && !why && !standIn);
    __weak typeof(self) weakSelf = self;
    UIImageView *icon = Icon(phone ? @"iphone" : @"sparkles", 20, MXDream.text);
    icon.backgroundColor = MXDream.control;
    icon.layer.cornerRadius = 8;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    [icon.widthAnchor constraintEqualToConstant:46].active = YES;
    [icon.heightAnchor constraintEqualToConstant:46].active = YES;
    UILabel *name = MXLabel(phone ? @"Your phone" : has ? [YTMUAIClient modelName] : NameOf(provider), 17, UIFontWeightBold, MXDream.text);
    UILabel *note = MXLabel(YTMUAINote(provider, has, why, standIn ? NameOf(standIn) : nil, (NSUInteger)MAX(0, [YTMUAIClient requestsTodayFor:provider])),
                            14, UIFontWeightRegular, fine ? MXDream.secondaryText : [UIColor systemOrangeColor]);
    UIStackView *under = [[UIStackView alloc] initWithArrangedSubviews:fine && !phone ? @[Icon(@"checkmark", 12, [UIColor colorWithRed:0.53 green:0.86 blue:0.6 alpha:1]), note] : @[note]];
    under.spacing = 6;
    under.alignment = UIStackViewAlignmentCenter;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[name, under]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 2;
    UIControl *go = MXButton(@"Try it", nil, NO, 40, ^{ [weakSelf tryIt]; });
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[icon, words, Tight(go)]];
    line.spacing = 13;
    line.alignment = UIStackViewAlignmentCenter;
    [_stack addArrangedSubview:MXInset(MXCard(line), 20, 0, 0)];
    if (has && why) [self say:why color:[UIColor systemOrangeColor]];
    if (![YTMUAIClient isConfigured])
        [self say:@"A free Gemini key helps a lot: Musicx then understands requests the way you'd say them, and knows more of your songs." color:MXDream.secondaryText];
}

- (void)tryIt { [_page.navigationController pushViewController:[MXTryPage new] animated:YES]; }

#pragma mark - Always remember

- (void)fillRules {
    __weak typeof(self) weakSelf = self;
    [_stack addArrangedSubview:MXSectionHead(@"Always remember", @"Add", ^{ [weakSelf addRule]; })];
    self.shown = Rules().rules;
    [self.shown enumerateObjectsUsingBlock:^(YTMURule *r, NSUInteger i, BOOL *stop) {
        UISwitch *sw = MXSwitch(r.on, self, @selector(ruleSwitched:));
        sw.tag = (NSInteger)i;
        sw.accessibilityLabel = r.text;
        [self->_stack addArrangedSubview:Card(r.text, nil, sw, ^{ [weakSelf openRule:r]; })];
    }];
    if (!self.shown.count) [self say:@"What every new playlist should follow, like “no songs over 6 minutes” or “start with a song I know”." color:MXDream.secondaryText];
}

- (void)ruleSwitched:(UISwitch *)sw {
    if ((NSUInteger)sw.tag < self.shown.count) [Rules() set:self.shown[(NSUInteger)sw.tag] on:sw.on];
}

- (void)addRule {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Always remember" text:@"It follows these in every playlist, unless you ask for something else."];
    NSSet<NSString *> *have = [NSSet setWithArray:[[Rules().rules valueForKey:@"text"] valueForKey:@"lowercaseString"] ?: @[]];
    __weak typeof(self) weakSelf = self;
    for (NSString *idea in YTMURules.ideas) {
        if ([have containsObject:idea.lowercaseString]) continue;
        [sheet add:idea note:nil symbol:@"plus" then:^{ [weakSelf remember:idea]; }];
    }
    [sheet add:@"Say it yourself…" note:nil symbol:@"text.bubble" then:^{ [weakSelf sayRule:nil]; }];
    [sheet showFrom:_page];
}

- (void)remember:(NSString *)text {
    YTMURules *rules = Rules();
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *why = [rules remember:text];
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf changed:why ?: @"In every new playlist from now on"]; });
    });
}

- (void)changed:(NSString *)toast {
    MXPage *page = _page;
    [page rebuild];
    if (toast) [MXToast show:toast in:page.view];
}

// A new one, or other words for one there is.
- (void)sayRule:(YTMURule *)rule {
    YTMURules *rules = Rules();
    MXFormSheet *sheet = [[MXFormSheet alloc] initWithTitle:@"Always remember" lines:@[@[@"", rule.text ?: @"", @"No songs over 6 minutes"]]
                                                       help:@"How long songs may be, how many by one artist, a kind of music, a language, who sings, how it starts. “When I say family, keep it clean” works too."];
    sheet.save = ^NSString *(NSArray<NSString *> *texts) {
        if (rule && [texts[0] isEqualToString:rule.text]) return nil;
        if (rule) [rules forget:rule]; // first, so the new one isn't one it has
        NSString *why = [rules remember:texts[0]];
        if (why && rule) [rules putBack:rule];
        return why;
    };
    __weak typeof(self) weakSelf = self;
    sheet.saved = ^{ [weakSelf changed:@"In every new playlist from now on"]; };
    [sheet showFrom:_page];
}

- (void)openRule:(YTMURule *)rule {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:rule.text text:nil];
    __weak typeof(self) weakSelf = self;
    [sheet add:@"Change it" note:nil symbol:@"pencil" then:^{ [weakSelf sayRule:rule]; }];
    [[sheet add:@"Remove it" note:rule.on ? @"To pause it, use its switch" : nil symbol:@"trash" then:^{
        [Rules() forget:rule];
        [weakSelf changed:@"Not remembered any more"];
    }] makeRed];
    [sheet showFrom:_page];
}

#pragma mark - Their own words

- (void)fillWords {
    __weak typeof(self) weakSelf = self;
    void (^open)(YTMUOwnWord *) = ^(YTMUOwnWord *w) {
        MXAITab *me = weakSelf;
        if (me) MXTeachWord(me->_page, w, ^{ [weakSelf changed:nil]; });
    };
    [_stack addArrangedSubview:MXSectionHead(@"Your own words", @"Add", ^{ open(nil); })];
    NSArray<YTMUOwnWord *> *words = Rules().words;
    for (YTMUOwnWord *w in words)
        [_stack addArrangedSubview:Card([NSString stringWithFormat:@"“%@”", w.word], w.meaning, Icon(@"pencil", 18, MXDream.text), ^{ open(w); })];
    if (!words.count) [self say:@"What you mean when you say “gym”, or “amma songs”. Musicx then reads it that way in every request." color:MXDream.secondaryText];
}

#pragma mark - Which AI

- (void)fillWhich {
    [_stack addArrangedSubview:MXSectionHead(@"Which AI?", nil, nil)];
    NSString *current = [YTMUAIClient provider];
    __weak typeof(self) weakSelf = self;
    for (NSArray<NSString *> *o in @[@[YTMUAIProviderGemini, @"Gemini", @"Free. Best for most people"],
                                     @[YTMUAIProviderClaude, @"Claude", @"Paid, with your own key"],
                                     @[YTMUAIProviderDevice, @"Phone only", @"Private. Understands less"]]) {
        BOOL on = [current isEqualToString:o[0]];
        MXRow *row = [[MXRow alloc] initWithSymbol:on ? @"largecircle.fill.circle" : @"circle" title:o[1] note:o[2]];
        for (UIView *v in row.subviews.firstObject.subviews) if (on && v.isAccessibilityElement) v.accessibilityTraits |= UIAccessibilityTraitSelected;
        NSString *provider = o[0];
        row.onTap = ^{ [weakSelf use:provider]; };
        [_stack addArrangedSubview:row];
    }
    if (![YTMUAIClient isConfigured]) return;
    BOOL gemini = [current isEqualToString:YTMUAIProviderGemini];
    if (!gemini) {
        NSString *model = nil;
        for (NSDictionary *m in [YTMUAIClient availableModels]) if ([m[@"id"] isEqualToString:[YTMUAIClient model]]) model = m[@"title"];
        [self line:@"slider.horizontal.3" title:@"Claude model" note:model tap:^{ [weakSelf pickModel]; }];
    }
    NSString *other = gemini ? YTMUAIProviderClaude : YTMUAIProviderGemini;
    [self line:@"hourglass" title:gemini ? @"When the free limit runs out" : @"When Claude has no answer"
          note:[YTMUAIClient otherTakesOver] && HasKey(other) ? [NameOf(other) stringByAppendingString:@" takes over"] : @"Your phone takes over" tap:^{ [weakSelf pickStandIn]; }];
}

- (void)use:(NSString *)provider {
    if (!HasKey(provider)) { [MXKeyFlow askForKey:provider from:_page text:nil]; return; }
    [YTMUAIClient setProvider:provider];
    [_page rebuild];
}

- (void)pickModel {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Claude model" text:nil];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *m in [YTMUAIClient availableModels]) {
        NSString *model = m[@"id"];
        NSString *note = [model containsString:@"opus"] ? @"Best answers, costs the most" : [model containsString:@"sonnet"] ? @"Good answers for less" : [model containsString:@"haiku"] ? @"Fastest and cheapest" : nil;
        [sheet choose:m[@"title"] note:note symbol:nil chosen:[model isEqualToString:[YTMUAIClient model]] then:^{
            [YTMUAIClient setModel:model];
            [weakSelf changed:nil];
        }];
    }
    [sheet showFrom:_page];
}

- (void)pickStandIn {
    BOOL gemini = [[YTMUAIClient provider] isEqualToString:YTMUAIProviderGemini];
    NSString *other = gemini ? YTMUAIProviderClaude : YTMUAIProviderGemini, *name = NameOf(other);
    BOOL has = HasKey(other), takes = [YTMUAIClient otherTakesOver] && has;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"When it can't answer" text:gemini ? @"First the other free Gemini models are tried, one by one." : nil];
    __weak typeof(self) weakSelf = self;
    [sheet choose:@"Your phone takes over" note:@"Right away, so you never wait" symbol:@"iphone" chosen:!takes then:^{
        [YTMUAIClient setOtherTakesOver:NO];
        [weakSelf changed:nil];
    }];
    NSString *note = has ? (gemini ? @"Paid, with your own key" : @"Free") : gemini ? @"Needs a Claude key, paid" : @"Needs a free Gemini key";
    [sheet choose:[NSString stringWithFormat:@"Use %@ instead", name] note:note symbol:@"sparkles" chosen:takes then:^{
        MXAITab *me = weakSelf;
        if (!me) return;
        if (!has) { [MXKeyFlow askForStandInKey:other from:me->_page]; return; }
        [YTMUAIClient setOtherTakesOver:YES];
        [me changed:nil];
    }];
    [sheet showFrom:_page];
}

#pragma mark - What it may do

- (void)fillMay {
    if (![YTMUAIClient isConfigured]) return;
    [_stack addArrangedSubview:MXSectionHead(@"What it may do", nil, nil)];
    MXRow *songs = [[MXRow alloc] initWithSymbol:@"tag" title:@"Describe my songs" note:@"Sends titles and artists, nothing else"];
    songs.end = MXSwitch([YTMUAIClient mayDescribeSongs], self, @selector(describeSwitched:));
    [_stack addArrangedSubview:songs];
    MXRow *names = [[MXRow alloc] initWithSymbol:@"pencil" title:@"Name my playlists" note:@"Sends the songs in the playlist"];
    names.end = MXSwitch([YTMUAIClient mayNamePlaylists], self, @selector(nameSwitched:));
    [_stack addArrangedSubview:names];
}

- (void)describeSwitched:(UISwitch *)sw { [YTMUAIClient setMayDescribeSongs:sw.on]; }
- (void)nameSwitched:(UISwitch *)sw { [YTMUAIClient setMayNamePlaylists:sw.on]; }

#pragma mark - Keys

- (void)fillKeys {
    [_stack addArrangedSubview:MXSectionHead(@"Keys", nil, nil)];
    [self keyLine:YTMUAIProviderGemini];
    [self keyLine:YTMUAIProviderClaude];
    NSString *note = @"Keys stay in this phone's Keychain. The AI never picks songs: they all come from your music and YouTube Music, so none are made up.";
    if (HasKey(YTMUAIProviderGemini)) note = [note stringByAppendingString:@" On Gemini's free tier, Google may use what's sent to improve its products."];
    [self say:note color:MXDream.secondaryText];
}

// Checking, not working, added or not.
- (void)keyLine:(NSString *)provider {
    BOOL saved = HasKey(provider), checking = [[MXKeyFlow checkingProvider] isEqualToString:provider], broken = saved && [YTMUAIClient keyProblemFor:provider];
    __weak typeof(self) weakSelf = self;
    MXRow *row = [self line:@"key" title:[NameOf(provider) stringByAppendingString:@" key"] note:checking ? @"Checking…" : broken ? @"Not working" : saved ? @"Added" : @"Not added" tap:^{
        if (![[MXKeyFlow checkingProvider] isEqualToString:provider]) [weakSelf openKey:provider];
    }];
    if (checking) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        row.end = spinner;
    } else if (broken) {
        row.noteLabel.textColor = [UIColor systemOrangeColor];
    }
}

- (void)openKey:(NSString *)provider {
    BOOL gemini = [provider isEqualToString:YTMUAIProviderGemini], saved = HasKey(provider);
    MXPage *page = _page;
    __weak MXPage *weakPage = page;
    NSString *title = [NameOf(provider) stringByAppendingString:@" key"], *text;
    NSString *problem = saved ? [YTMUAIClient keyProblemFor:provider] : nil;
    if (problem) text = problem;
    else if (saved) {
        NSInteger today = [YTMUAIClient requestsTodayFor:provider];
        BOOL used = [[YTMUAIClient provider] isEqualToString:provider] && ![YTMUAIClient standIn];
        text = used ? [NSString stringWithFormat:@"Your key works. Musicx uses %@.", [YTMUAIClient modelName]] : @"Your key is added.";
        if (today > 0) text = [text stringByAppendingFormat:@" %@ today.", YTMUCounted((NSUInteger)today, @"request", @"requests")];
        if (!gemini) text = [text stringByAppendingString:@" Anthropic charges your account for what Musicx asks."];
    } else text = gemini ? @"Free, with a Google account. No card needed. The key is checked before it is saved."
                         : @"Paid: Anthropic charges your account for what Musicx asks. The key is checked before it is saved.";
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:title text:text];
    __weak MXSheet *weakSheet = sheet;
    if (!saved) {
        [sheet addView:MXInset(MXButton(@"Paste my key", @"doc.on.clipboard", YES, 50, ^{
            [weakSheet closeThen:^{ [MXKeyFlow askForKey:provider from:weakPage text:nil]; }];
        }), 8, 16, 6)];
        if (gemini) [sheet add:@"How to get a key" note:@"Opens Google AI Studio. Sign in, tap Get API key, copy it" symbol:@"safari" then:^{ [MXKeyFlow openKeyPage]; }];
        [sheet showFrom:page];
        return;
    }
    [sheet add:@"Paste another key" note:nil symbol:@"doc.on.clipboard" then:^{ [MXKeyFlow askForKey:provider from:weakPage text:@""]; }];
    if (gemini) {
        [sheet add:@"See your usage" note:@"Google shows how much of the free limit is left" symbol:@"chart.bar" then:^{
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://aistudio.google.com/usage"] options:@{} completionHandler:nil];
        }];
        [sheet add:@"How to get a key" note:@"Opens Google AI Studio" symbol:@"safari" then:^{ [MXKeyFlow openKeyPage]; }];
    }
    BOOL inUse = [[YTMUAIClient provider] isEqualToString:provider];
    [[sheet add:@"Remove the key" note:inUse ? @"Your phone does it alone then" : nil symbol:@"trash" then:^{
        [MXKeyFlow removeKey:provider];
        [MXToast show:@"The key is removed" in:weakPage.view];
    }] makeRed];
    [sheet showFrom:page];
}

@end
