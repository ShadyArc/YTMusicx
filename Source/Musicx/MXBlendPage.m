#import "MXStartPages.h"
#import "MXDreamUI.h"
#import "MXChips.h"
#import "MXListViews.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMULibrary.h"
#import "../AIPlaylist/YTMUListenLog.h"

// "Blend artists": a slider for each one's share, artists like them too, and anything else in words.

@interface MXBlendPage () <UITextFieldDelegate>
@end

@implementation MXBlendPage {
    YTMUBlend *_blend;
    NSArray<MXPick *> *_artists; // everyone to pick from; nil until they're counted
    NSArray<UISlider *> *_sliders;
    NSArray<UILabel *> *_percents;
    UITextField *_else;
    YTMUAccountPlace *_place;
}

- (NSString *)title { return @"Blend artists"; }

- (void)viewDidLoad {
    _blend = [YTMUBlend new];
    _place = [YTMUAccount shared].place;
    _else = MXWordsField(@"upbeat, about an hour…");
    _else.accessibilityLabel = @"Anything else?";
    _else.delegate = self;
    [super viewDidLoad];
    self.go.enabled = NO;
    YTMUAccountPlace *place = _place;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMULibrary *library = [place personal:[YTMULibrary class]];
        NSArray *all = MXArtistsToPick([(YTMUListenLog *)[place personal:[YTMUListenLog class]] listening], [library hasSavedCopy] ? [library load:nil] : nil, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            MXBlendPage *me = weakSelf;
            if (!me) return;
            me->_artists = all;
            [me rebuild];
        });
    });
}

- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }

- (void)fill {
    __weak typeof(self) weakSelf = self;
    NSMutableArray *sliders = [NSMutableArray array], *percents = [NSMutableArray array];
    NSArray<NSString *> *names = _blend.artists;
    for (NSUInteger i = 0; i < names.count; i++) {
        MXPicture *face = [[MXPicture alloc] initWithSide:46 round:YES];
        [face showArtist:names[i] song:nil];
        UILabel *name = MXLabel(names[i], 16, UIFontWeightMedium, MXDream.text), *percent = MXLabel(nil, 15, UIFontWeightRegular, MXDream.secondaryText);
        name.numberOfLines = percent.numberOfLines = 1;
        name.isAccessibilityElement = percent.isAccessibilityElement = NO; // the slider says both
        percent.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
        [percent setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [percent setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UISlider *slider = [UISlider new];
        slider.maximumValue = 100;
        slider.minimumTrackTintColor = MXDream.accent;
        slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.18];
        slider.thumbTintColor = [UIColor whiteColor];
        slider.tag = (NSInteger)i;
        slider.accessibilityLabel = names[i];
        [slider addTarget:self action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[name, percent]];
        UIStackView *right = [[UIStackView alloc] initWithArrangedSubviews:@[line, slider]];
        right.axis = UILayoutConstraintAxisVertical;
        right.spacing = 2;
        MXTap *more = MXDots(names[i], ^{ [weakSelf more:i]; });
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[face, right, more]];
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 13;
        [row setCustomSpacing:4 afterView:right];
        UIView *box = MXInset(row, 7, 16, 7);
        [self.stack addArrangedSubview:box];
        [sliders addObject:slider];
        [percents addObject:percent];
    }
    _sliders = sliders;
    _percents = percents;
    [self showShares:nil];

    if (names.count < YTMUBlend.most) {
        MXRow *add = [[MXRow alloc] initWithSymbol:@"plus" title:@"Add an artist" note:nil];
        add.onTap = ^{ [weakSelf add]; };
        [self.stack addArrangedSubview:add];
    }
    if (names.count < 2) [self suggest];
    MXRow *others = [[MXRow alloc] initWithPicture:nil title:@"Artists like them too" note:@"About a third of the songs"];
    others.end = MXSwitch(_blend.others, self, @selector(othersChanged:));
    others.end.accessibilityLabel = @"Artists like them too";
    [self.stack addArrangedSubview:others];
    [self.stack addArrangedSubview:MXInset(MXLabel(@"Anything else?", 14, UIFontWeightRegular, MXDream.secondaryText), 16, 20, 8)];
    [self.stack addArrangedSubview:MXInset(_else, 0, 16, 16)];
}

// The ones they play most, a tap away while there's nobody to blend yet.
- (void)suggest {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (MXPick *p in _artists) {
        if (chips.count >= 8 || !p.note) break; // those without a note were never played
        NSString *name = p.title;
        if (![_blend.artists containsObject:name]) [chips addObject:MXChip(name, @"plus", NO, ^{ [weakSelf put:@[name]]; })];
    }
    if (!chips.count) return;
    [self.stack addArrangedSubview:MXInset(MXLabel(@"You play these a lot", 14, UIFontWeightRegular, MXDream.secondaryText), 8, 20, 8)];
    [self.stack addArrangedSubview:MXInset([[MXFlow alloc] initWithViews:chips], 0, 16, 14)];
}

- (void)showShares:(UISlider *)held {
    for (NSUInteger i = 0; i < _sliders.count; i++) {
        NSInteger percent = [_blend percentOf:i];
        if (_sliders[i] != held) _sliders[i].value = percent;
        _sliders[i].accessibilityValue = _percents[i].text = [NSString stringWithFormat:@"%ld%%", (long)percent];
        _sliders[i].enabled = _sliders.count > 1; // alone it's all theirs
    }
}

- (void)slid:(UISlider *)slider {
    [_blend set:lround(slider.value) at:(NSUInteger)slider.tag];
    [self showShares:slider.tracking ? slider : nil];
}

- (void)othersChanged:(UISwitch *)sw { _blend.others = sw.on; }

- (void)changed {
    self.go.enabled = _blend.artists.count > 0;
    [self rebuild];
}

- (void)put:(NSArray<NSString *> *)names {
    for (NSString *n in names) [_blend add:n];
    [self changed];
}

- (void)add {
    [self.view endEditing:YES];
    NSMutableArray *left = [NSMutableArray array];
    for (MXPick *p in _artists) if (![_blend.artists containsObject:p.title]) [left addObject:p];
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Add artists" groups:@[@[@"", left]]];
    page.hint = @"Search or type an artist";
    page.typed = YES;
    page.doneTitle = ^NSString *(NSUInteger count) { return count < 2 ? @"Add" : [NSString stringWithFormat:@"Add %lu artists", (unsigned long)count]; };
    __weak typeof(self) weakSelf = self;
    page.onDone = ^(NSArray<MXPick *> *picks) {
        [weakSelf put:[picks valueForKey:@"title"]];
        [weakSelf.navigationController popToViewController:weakSelf animated:YES];
    };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)more:(NSUInteger)i {
    if (i >= _blend.artists.count) return;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:_blend.artists[i] text:nil];
    __weak typeof(self) weakSelf = self;
    [sheet add:@"Same for everyone" note:nil symbol:@"equal" then:^{ [weakSelf even]; }];
    [[sheet add:@"Take out of the blend" note:nil symbol:@"minus.circle" then:^{ [weakSelf takeOut:i]; }] makeRed];
    [sheet showFrom:self];
}

- (void)takeOut:(NSUInteger)i {
    [_blend remove:i];
    [self changed];
}

- (void)even {
    YTMUBlend *even = [YTMUBlend new];
    for (NSString *n in _blend.artists) [even add:n];
    even.others = _blend.others;
    _blend = even;
    [self changed];
}

- (void)make {
    if (!_blend.artists.count) return;
    [self.view endEditing:YES];
    YTMUBlend *blend = _blend;
    NSString *words = [_else.text copy];
    [MXStudioViewController make:[YTMUStart made:blend.title reads:^YTMUVibeQuery *(NSUInteger sources, BOOL *usedAI) {
        return [blend over:MXReadWords(words, sources, usedAI)];
    }] from:self];
}

@end
