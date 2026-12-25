#import "MXChips.h"
#import "MXDreamUI.h"
#import "MXListViews.h"

NSString *MXChipSymbol(NSString *kind) {
    static NSDictionary<NSString *, NSString *> *of;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        of = @{@"length": @"clock", @"count": @"music.note.list", @"artist": @"person", @"like": @"waveform", @"parts": @"list.number", @"feel": @"smiley",
               @"energy": @"bolt", @"speed": @"speedometer", @"music": @"guitars", @"about": @"quote.bubble", @"version": @"smallcircle.circle", @"voice": @"mic",
               @"years": @"calendar", @"language": @"globe", @"known": @"star", @"limit": @"person.2", @"no": @"nosign", @"shape": @"waveform.path.ecg",
               @"theirs": @"heart", @"new": @"sparkles", @"word": @"text.quote", @"each": @"timer"};
    });
    return of[kind] ?: @"music.note";
}

static UIView *Inside(NSString *text, NSString *symbol, UIColor *color, UIColor *iconColor) {
    UIImageView *icon = [[UIImageView alloc] initWithImage:symbol ? MXSymbol(symbol, 14, UIImageSymbolWeightMedium) : nil];
    icon.tintColor = iconColor;
    icon.contentMode = UIViewContentModeCenter;
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [icon setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    icon.hidden = !symbol;
    UIStackView *in = [[UIStackView alloc] initWithArrangedSubviews:@[icon, MXLabel(text, 14.5, UIFontWeightSemibold, color)]];
    in.spacing = 7;
    in.alignment = UIStackViewAlignmentCenter;
    return in;
}

MXTap *MXChip(NSString *text, NSString *symbol, BOOL said, void (^tapped)(void)) {
    MXTap *chip = [MXTap new];
    UIColor *color = said ? MXDream.night : MXDream.text;
    chip.backgroundColor = said ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.13];
    chip.layer.cornerRadius = 8;
    [chip hold:Inside(text, symbol, color, color) top:10 side:13 bottom:10];
    chip.accessibilityLabel = text;
    chip.onTap = tapped;
    return chip;
}

UIView *MXQuietChip(NSString *text, NSString *symbol) {
    UIView *chip = [UIView new];
    chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    chip.layer.cornerRadius = 8;
    MXFill(Inside(text, symbol, MXDream.text, MXDream.secondaryText), chip, 9, 12, 9);
    return chip;
}

@interface MXChipSheet () <UITextFieldDelegate>
@end

@implementation MXChipSheet {
    YTMUChip *_chip;
    YTMUChip *(^_pick)(NSDictionary *);
    NSDictionary *(^_typed)(NSString *, YTMUChip *);
    UITextField *_field;
    UILabel *_problem;
    UIStackView *_rows;
}

+ (instancetype)sheetFor:(YTMUChip *)chip pick:(YTMUChip *(^)(NSDictionary *))pick typed:(NSDictionary *(^)(NSString *, YTMUChip *))typed {
    MXChipSheet *sheet = [[self alloc] initWithTitle:nil text:nil];
    sheet->_chip = chip;
    sheet->_pick = [pick copy];
    sheet->_typed = [typed copy];
    [sheet build];
    return sheet;
}

+ (MXSheet *)adding:(NSArray<YTMUChip *> *)chips then:(void (^)(YTMUChip *))then {
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"What else?" text:nil];
    for (YTMUChip *c in chips) [sheet add:c.text note:nil symbol:MXChipSymbol(c.kind) then:^{ then(c); }];
    return sheet;
}

- (void)build {
    __weak typeof(self) weakSelf = self;
    UILabel *title = MXLabel(_chip.question, 18, UIFontWeightBold, MXDream.text);
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[title]];
    head.alignment = UIStackViewAlignmentCenter;
    if (_chip.several) { // stays open while they pick
        MXTap *done = [MXTap new];
        UILabel *name = MXLabel(@"Done", 16, UIFontWeightSemibold, MXDream.text);
        name.numberOfLines = 1;
        [done hold:name top:12 side:8 bottom:12];
        done.accessibilityLabel = @"Done";
        done.onTap = ^{ [weakSelf closeThen:nil]; };
        [done setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [head addArrangedSubview:done];
    }
    [self addView:MXInset(head, _chip.several ? 0 : 6, _chip.several ? 12 : 20, 4)];
    if (_chip.several) head.layoutMargins = UIEdgeInsetsMake(0, 8, 0, 0), head.layoutMarginsRelativeArrangement = YES;
    if (_chip.hint) {
        _field = MXSearchField(_chip.hint);
        _field.leftView = nil;
        _field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 44)];
        _field.leftViewMode = UITextFieldViewModeAlways;
        _field.returnKeyType = UIReturnKeyDone;
        _field.adjustsFontSizeToFitWidth = YES;
        _field.minimumFontSize = 12;
        _field.delegate = self;
        [_field addTarget:self action:@selector(typing) forControlEvents:UIControlEventEditingChanged];
        [self addView:MXInset(_field, 6, 16, 6)];
        _problem = MXLabel(nil, 13.5, UIFontWeightRegular, MXDream.secondaryText);
        _problem.hidden = YES;
        UIStackView *box = [[UIStackView alloc] initWithArrangedSubviews:@[_problem]];
        [self addView:MXInset(box, 0, 20, 0)];
    }
    _rows = [UIStackView new];
    _rows.axis = UILayoutConstraintAxisVertical;
    [self addView:_rows];
    [self fill];
    if (!_chip.without) return;
    [self add:@"Take it out" note:nil symbol:@"xmark" then:^{ [weakSelf chose:nil]; }];
}

// Those that are on come first in a long list; a few stay in their order.
- (NSArray<YTMUChoice *> *)shown {
    NSString *typed = [_field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSStringCompareOptions loose = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSMutableArray<YTMUChoice *> *first = [NSMutableArray array], *rest = [NSMutableArray array];
    for (YTMUChoice *c in _chip.choices) {
        if (typed.length && [c.text rangeOfString:typed options:loose].location == NSNotFound) continue;
        BOOL up = typed.length ? [c.text rangeOfString:typed options:loose | NSAnchoredSearch].location != NSNotFound : c.chosen && _chip.choices.count > 12;
        [up ? first : rest addObject:c];
    }
    return [first arrayByAddingObjectsFromArray:rest];
}

- (void)fill {
    for (UIView *v in [_rows.arrangedSubviews copy]) [v removeFromSuperview];
    __weak typeof(self) weakSelf = self;
    BOOL shapes = [_chip.kind isEqualToString:@"shape"];
    for (YTMUChoice *c in [self shown]) {
        NSString *arc = shapes && [c.settings[@"arc"] isKindOfClass:[NSString class]] ? c.settings[@"arc"] : nil;
        MXRow *row = [[MXRow alloc] initWithPicture:arc ? MXShapeIcon(arc) : nil title:c.text note:nil];
        if (c.chosen) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:MXSymbol(@"checkmark", 16, UIImageSymbolWeightSemibold)];
            tick.tintColor = MXDream.text;
            tick.isAccessibilityElement = YES;
            tick.accessibilityLabel = @"In use";
            row.end = tick;
        }
        row.onTap = ^{ [weakSelf tapped:c]; };
        [_rows addArrangedSubview:row];
    }
}

- (void)tapped:(YTMUChoice *)c {
    if (_chip.several) { [self use:c.settings]; return; }
    __weak typeof(self) weakSelf = self;
    [self closeThen:^{ [weakSelf chose:c.settings]; }];
}

- (void)chose:(NSDictionary *)settings { if (_pick) _pick(settings ?: _chip.without ?: @{}); }

// One of several: it stays open, showing what's on now.
- (void)use:(NSDictionary *)settings {
    _chip = (_pick ? _pick(settings) : nil) ?: _chip;
    _field.text = nil;
    [self fill];
}

- (void)typing {
    _problem.hidden = YES;
    [self fill];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSString *text = [field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length) { [field resignFirstResponder]; return NO; }
    // One of those shown, by its name; else in their words.
    NSDictionary *settings = nil;
    for (YTMUChoice *c in _chip.choices) if ([c.text caseInsensitiveCompare:text] == NSOrderedSame) settings = c.chosen ? @{} : c.settings;
    if (!settings && _typed) settings = _typed(text, _chip);
    if (!settings) {
        [MXDream warning];
        _problem.text = [NSString stringWithFormat:@"I don't know what “%@” is here. Try it in other words.", text];
        _problem.hidden = NO;
        return NO;
    }
    [MXDream select];
    if (_chip.several) { if (settings.count) [self use:settings]; else { field.text = nil; [self fill]; } return NO; }
    [field resignFirstResponder];
    __weak typeof(self) weakSelf = self;
    [self closeThen:^{ [weakSelf chose:settings]; }];
    return NO;
}

@end
