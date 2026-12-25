#import "MXAITab.h"
#import "MXDreamUI.h"
#import "MXStudioViewController.h"
#import "MXTalk.h"
#import "MXTalkOver.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUReading.h"
#import "../AIPlaylist/YTMUTasteMemory.h"

@interface MXTryPage () <UITextViewDelegate>
@end

@implementation MXTryPage {
    YTMUAccountPlace *_place;
    UIView *_card; // what they say: made once, so the keyboard stays
    UITextView *_field;
    UILabel *_hint;
    MXTap *_mic;
    UIControl *_go;
    NSString *_read; // what the readings are of
    NSArray<YTMUReading *> *_readings;
    BOOL _reading;
    MXTalkOver *_talk;
}

- (NSString *)title { return @"Try it"; }
- (BOOL)titled { return YES; }

- (void)viewDidLoad {
    _place = [YTMUAccount shared].place;
    [self buildCard];
    [super viewDidLoad];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_talk cancel];
    _talk = nil;
}

- (void)buildCard {
    _field = [UITextView new];
    _field.scrollEnabled = NO;
    _field.backgroundColor = [UIColor clearColor];
    _field.font = [MXDream fixedRounded:19 weight:UIFontWeightMedium];
    _field.textColor = MXDream.text;
    _field.tintColor = MXDream.accent;
    _field.keyboardAppearance = UIKeyboardAppearanceDark;
    _field.returnKeyType = UIReturnKeyDone;
    _field.textContainerInset = UIEdgeInsetsZero;
    _field.textContainer.lineFragmentPadding = 0;
    _field.delegate = self;
    _field.accessibilityLabel = @"A request to try";
    _hint = MXLabel(@"Say what you'd ask for", 19, UIFontWeightRegular, MXDream.tertiaryText);
    _hint.font = [MXDream fixedRounded:19 weight:UIFontWeightRegular];
    _hint.isAccessibilityElement = NO;
    _hint.translatesAutoresizingMaskIntoConstraints = NO;
    [_field addSubview:_hint];
    [NSLayoutConstraint activateConstraints:@[
        [_hint.topAnchor constraintEqualToAnchor:_field.topAnchor],
        [_hint.leadingAnchor constraintEqualToAnchor:_field.leadingAnchor],
        [_field.heightAnchor constraintGreaterThanOrEqualToConstant:50],
    ]];
    __weak typeof(self) weakSelf = self;
    _mic = [MXTap new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(@"mic.fill", 18, UIImageSymbolWeightMedium)];
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = MXDream.text;
    [_mic hold:icon top:0 side:0 bottom:0];
    [_mic.widthAnchor constraintEqualToConstant:44].active = YES;
    [_mic.heightAnchor constraintEqualToConstant:44].active = YES;
    _mic.accessibilityLabel = @"Say it";
    _mic.onTap = ^{ [weakSelf talk]; };
    _mic.hidden = ![MXTalk allowedInThisBuild];
    _go = MXButton(@"Read it", nil, YES, 40, ^{ [weakSelf readIt]; });
    [_go setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *foot = [[UIStackView alloc] initWithArrangedSubviews:@[_mic, [UIView new], _go]];
    foot.alignment = UIStackViewAlignmentCenter;
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[_field, foot]];
    in.axis = UILayoutConstraintAxisVertical;
    in.spacing = 8;
    _card = MXInset(MXCard(in), 8, 0, 0);
    [self typed];
}

- (void)typed {
    BOOL any = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    _hint.hidden = _field.text.length > 0;
    _go.enabled = any;
    _go.alpha = any ? 1 : 0.4;
}

- (void)textViewDidChange:(UITextView *)textView { [self typed]; }

- (BOOL)textView:(UITextView *)field shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (![text isEqualToString:@"\n"]) return YES;
    [self readIt];
    return NO;
}

- (void)talk {
    if (_talk || _reading) return;
    __weak typeof(self) weakSelf = self;
    _talk = [MXTalkOver on:self typed:_field.text done:^(NSString *text) {
        MXTryPage *me = weakSelf;
        if (!me) return;
        me->_talk = nil;
        if (!text) return;
        me->_field.text = text;
        [me typed];
        [me readIt];
    }];
}

- (void)readIt {
    NSString *text = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length || _reading) return;
    [_field resignFirstResponder];
    _reading = YES;
    _read = text;
    _readings = nil;
    [self rebuild];
    YTMURules *rules = [_place personal:[YTMURules class]];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<YTMUReading *> *readings = [YTMUReading readingsOf:text rules:rules];
        dispatch_async(dispatch_get_main_queue(), ^{
            MXTryPage *me = weakSelf;
            if (!me) return;
            me->_reading = NO;
            me->_readings = readings;
            [me rebuild];
        });
    });
}

- (void)take:(NSString *)text {
    _field.text = text;
    [self typed];
    [self readIt];
}

static NSString *SymbolFor(NSString *kind) {
    static NSDictionary<NSString *, NSString *> *of;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        of = @{@"length": @"clock", @"count": @"music.note.list", @"artist": @"person", @"like": @"waveform", @"parts": @"list.number", @"feel": @"smiley",
               @"energy": @"bolt", @"speed": @"speedometer", @"music": @"guitars", @"about": @"quote.bubble", @"version": @"smallcircle.circle", @"voice": @"mic",
               @"years": @"calendar", @"language": @"globe", @"known": @"star", @"limit": @"person.2", @"no": @"nosign", @"shape": @"chart.bar",
               @"theirs": @"heart", @"new": @"sparkles", @"word": @"text.quote"};
    });
    return of[kind] ?: @"music.note";
}

- (UIView *)chipFor:(YTMUPoint *)p {
    UIImageView *icon = [[UIImageView alloc] initWithImage:MXSymbol(SymbolFor(p.kind), 13, UIImageSymbolWeightMedium)];
    icon.tintColor = MXDream.secondaryText;
    icon.contentMode = UIViewContentModeCenter;
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [icon setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[icon, MXLabel(p.text, 14, UIFontWeightSemibold, MXDream.text)]];
    in.spacing = 7;
    in.alignment = UIStackViewAlignmentCenter;
    UIView *chip = [UIView new];
    chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    chip.layer.cornerRadius = 8;
    MXFill(in, chip, 9, 12, 9);
    return chip;
}

- (void)fill {
    [self.stack addArrangedSubview:_card];
    __weak typeof(self) weakSelf = self;
    if (!_read) {
        [self.stack addArrangedSubview:MXInset(MXLabel(@"See how Musicx understands a request. It makes no playlist.", 14, UIFontWeightRegular, MXDream.secondaryText), 12, 20, 0)];
        NSMutableOrderedSet<NSString *> *last = [NSMutableOrderedSet orderedSet];
        for (NSDictionary *s in [(YTMUTasteMemory *)[_place personal:[YTMUTasteMemory class]] sessions].reverseObjectEnumerator)
            if ([s[@"prompt"] isKindOfClass:[NSString class]] && [s[@"prompt"] length] && last.count < 4) [last addObject:s[@"prompt"]];
        NSArray<NSString *> *these = last.count ? last.array : @[@"An hour of calm music for studying, no singing", @"30 happy songs from the 2000s, 2 per artist"];
        [self.stack addArrangedSubview:MXSectionHead(last.count ? @"You asked for" : @"For example", nil, nil)];
        for (NSString *text in these) {
            MXRow *row = [[MXRow alloc] initWithSymbol:@"text.bubble" title:text note:nil];
            row.onTap = ^{ [weakSelf take:text]; };
            [self.stack addArrangedSubview:row];
        }
        return;
    }
    if (_reading) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.color = MXDream.secondaryText;
        [spinner startAnimating];
        [self.stack addArrangedSubview:MXInset(spinner, 30, 0, 0)];
        return;
    }
    for (YTMUReading *r in _readings) {
        [self.stack addArrangedSubview:MXSectionHead(r.name, nil, nil)];
        NSMutableArray<UIView *> *chips = [NSMutableArray array];
        for (YTMUPoint *p in r.points) [chips addObject:[self chipFor:p]];
        if (chips.count) [self.stack addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:chips], 0, 16, 0)];
        NSString *note = r.problem ?: r.missed ? [NSString stringWithFormat:@"Missed “%@”", r.missed]
                       : chips.count ? @"Got all of it" : @"Nothing it can use. Try a feeling, a kind of music, an artist or a language.";
        [self.stack addArrangedSubview:MXInset(MXLabel(note, 13, UIFontWeightRegular, r.problem || r.missed ? MXDream.text : MXDream.secondaryText), 9, 20, 0)];
    }
    MXRow *teach = [[MXRow alloc] initWithSymbol:@"text.quote" title:@"It got a word wrong" note:@"Teach it what you mean"];
    [teach showArrow];
    teach.onTap = ^{ MXTeachWord(weakSelf, nil, ^{ [weakSelf readIt]; }); }; // read again with it
    [self.stack addArrangedSubview:MXInset(teach, 20, 0, 0)];
    NSString *request = _read;
    MXRow *make = [[MXRow alloc] initWithSymbol:@"music.note.list" title:@"Make this playlist" note:nil];
    [make showArrow];
    make.onTap = ^{ [MXStudioViewController makeFor:request from:weakSelf]; };
    [self.stack addArrangedSubview:make];
}

@end
