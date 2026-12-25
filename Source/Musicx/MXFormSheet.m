#import "MXFormSheet.h"
#import "MXDreamUI.h"

@interface MXFormSheet () <UITextViewDelegate>
@end

@implementation MXFormSheet {
    NSArray<UITextView *> *_fields;
    NSArray<UILabel *> *_hints;
    NSString *_helpText;
    UILabel *_help;
    MXGradientButton *_go;
    BOOL _shown;
}

- (instancetype)initWithTitle:(NSString *)title lines:(NSArray<NSArray<NSString *> *> *)lines help:(NSString *)help {
    if ((self = [super initWithTitle:title text:nil])) {
        NSMutableArray *fields = [NSMutableArray array], *hints = [NSMutableArray array];
        UIStackView *in = [UIStackView new];
        in.axis = UILayoutConstraintAxisVertical;
        for (NSArray<NSString *> *l in lines) {
            if (l[0].length) {
                UILabel *name = MXLabel(l[0], 13, UIFontWeightRegular, MXDream.secondaryText);
                [in addArrangedSubview:MXInset(name, fields.count ? 8 : 0, 0, 0)];
            }
            UITextView *field = [UITextView new];
            field.scrollEnabled = NO; // as high as what's in it
            field.backgroundColor = [UIColor clearColor];
            field.font = [MXDream fixedRounded:18 weight:UIFontWeightMedium];
            field.textColor = MXDream.text;
            field.tintColor = MXDream.accent;
            field.keyboardAppearance = UIKeyboardAppearanceDark;
            field.textContainerInset = UIEdgeInsetsMake(5, 0, 5, 0);
            field.textContainer.lineFragmentPadding = 0;
            field.text = l[1];
            field.returnKeyType = fields.count + 1 < lines.count ? UIReturnKeyNext : UIReturnKeyDone;
            field.accessibilityLabel = l[0].length ? l[0] : title;
            field.delegate = self;
            UILabel *hint = MXLabel(l[2], 18, UIFontWeightRegular, MXDream.tertiaryText);
            hint.font = [MXDream fixedRounded:18 weight:UIFontWeightRegular];
            hint.isAccessibilityElement = NO;
            hint.hidden = field.text.length > 0;
            hint.translatesAutoresizingMaskIntoConstraints = NO;
            [field addSubview:hint];
            [NSLayoutConstraint activateConstraints:@[
                [hint.topAnchor constraintEqualToAnchor:field.topAnchor constant:5],
                [hint.leadingAnchor constraintEqualToAnchor:field.leadingAnchor],
                [hint.widthAnchor constraintLessThanOrEqualToAnchor:field.widthAnchor],
                [field.heightAnchor constraintGreaterThanOrEqualToAnchor:hint.heightAnchor constant:10],
            ]];
            [in addArrangedSubview:field];
            [fields addObject:field];
            [hints addObject:hint];
        }
        _fields = fields;
        _hints = hints;
        _helpText = [help copy];
        [self addView:MXInset(MXCard(in), 6, 0, 0)];
        _help = MXLabel(help, 13, UIFontWeightRegular, MXDream.secondaryText);
        [self addView:MXInset(_help, 8, 20, 14)];
        _go = [[MXGradientButton alloc] initWithTitle:@"Save" symbol:nil height:50];
        [_go addTarget:self action:@selector(saveIt) forControlEvents:UIControlEventTouchUpInside];
        [self addView:MXInset(_go, 0, 16, 8)];
        __weak typeof(self) weakSelf = self;
        [self addView:MXInset(MXButton(@"Cancel", nil, NO, 50, ^{ [weakSelf closeThen:nil]; }), 0, 16, 4)];
    }
    return self;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_shown) return;
    _shown = YES;
    UITextView *first = _fields.firstObject;
    for (UITextView *f in _fields) if (!f.text.length) { first = f; break; }
    if (first.text.length) first = _fields.lastObject; // to change what it means
    [first becomeFirstResponder];
}

- (void)textViewDidChange:(UITextView *)field {
    NSUInteger i = [_fields indexOfObject:field];
    if (i != NSNotFound) _hints[i].hidden = field.text.length > 0;
    _help.text = _helpText;
    _help.textColor = MXDream.secondaryText;
}

- (BOOL)textView:(UITextView *)field shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (![text isEqualToString:@"\n"]) return YES;
    NSUInteger next = [_fields indexOfObject:field] + 1;
    if (next < _fields.count) [_fields[next] becomeFirstResponder]; else [self saveIt];
    return NO;
}

- (void)saveIt {
    if (_go.loading) return;
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (UITextView *f in _fields) {
        NSString *t = [f.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!t.length) { [f becomeFirstResponder]; [MXDream warning]; return; }
        [texts addObject:t];
    }
    NSString *(^save)(NSArray<NSString *> *) = self.save;
    _go.loading = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *why = save ? save(texts) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf savedWith:why]; });
    });
}

- (void)savedWith:(NSString *)why {
    _go.loading = NO;
    if (!why) {
        [MXDream success];
        [self.view endEditing:YES];
        [self closeThen:self.saved];
        return;
    }
    [MXDream warning];
    _help.text = why;
    _help.textColor = [UIColor systemOrangeColor];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, why);
}

@end
