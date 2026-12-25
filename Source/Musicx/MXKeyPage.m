#import "MXKeyPage.h"
#import "MXDreamUI.h"
#import "MXKeyFlow.h"
#import "../AIPlaylist/YTMUAIClient.h"

@implementation MXKeyPage

- (NSString *)title { return @"Gemini key"; }
- (BOOL)titled { return YES; }
- (BOOL)asks { return NO; }

- (void)viewDidLoad {
    [super viewDidLoad];
    if (self.navigationController.viewControllers.firstObject == self) { // opened by itself
        UIBarButtonItem *x = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"] style:UIBarButtonItemStylePlain target:self action:@selector(leave)];
        x.accessibilityLabel = @"Close";
        x.tintColor = MXDream.text;
        self.navigationItem.leftBarButtonItem = x;
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuild) name:MXKeyFlowChangedNotification object:nil];
}

- (void)leave {
    if (self.navigationController.viewControllers.firstObject == self) [self dismissViewControllerAnimated:YES completion:nil];
    else [self.navigationController popViewControllerAnimated:YES];
}

static UIView *Step(NSUInteger n, NSString *text, NSString *strong) {
    UILabel *number = MXLabel([NSString stringWithFormat:@"%lu", (unsigned long)n], 14, UIFontWeightBold, MXDream.text);
    number.textAlignment = NSTextAlignmentCenter;
    number.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    number.layer.cornerRadius = 15;
    number.clipsToBounds = YES;
    [number.widthAnchor constraintEqualToConstant:30].active = YES;
    [number.heightAnchor constraintEqualToConstant:30].active = YES;
    [number setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *words = MXLabel(text, 16, UIFontWeightRegular, MXDream.text);
    if (strong) {
        NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName: words.font}];
        [s addAttribute:NSFontAttributeName value:[MXDream rounded:16 weight:UIFontWeightBold] range:[text rangeOfString:strong]];
        words.attributedText = s;
    }
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[number, words]];
    line.spacing = 16;
    line.alignment = UIStackViewAlignmentCenter;
    return MXInset(line, 10, 20, 10);
}

- (void)fill {
    UIStackView *s = self.stack;
    BOOL checking = [[MXKeyFlow checkingProvider] isEqualToString:YTMUAIProviderGemini];
    NSString *problem = [YTMUAIClient geminiKey].length ? [YTMUAIClient keyProblemFor:YTMUAIProviderGemini] : nil;
    BOOL works = [YTMUAIClient geminiKey].length && !problem && !checking;
    UILabel *big = MXLabel(works ? @"Your key works" : @"Free, and no card needed", 27, UIFontWeightHeavy, MXDream.text);
    big.accessibilityTraits = UIAccessibilityTraitHeader;
    [s addArrangedSubview:MXInset(big, 12, 20, 14)];
    __weak typeof(self) weakSelf = self;
    if (works) {
        [s addArrangedSubview:MXInset(MXLabel(@"Musicx understands you now when you talk normally, and learns more about your songs.", 16, UIFontWeightRegular, MXDream.secondaryText), 0, 20, 4)];
        [s addArrangedSubview:MXInset(MXButton(@"Done", nil, YES, 50, ^{ [weakSelf leave]; }), 18, 16, 0)];
        return;
    }
    [s addArrangedSubview:Step(1, @"Sign in with any Google account", nil)];
    [s addArrangedSubview:Step(2, @"Tap Get API key, then copy it", @"Get API key")];
    [s addArrangedSubview:Step(3, @"Come back here and paste it", nil)];
    if (problem) [s addArrangedSubview:MXInset(MXLabel(problem, 14, UIFontWeightRegular, [UIColor systemOrangeColor]), 10, 20, 0)];
    if (checking) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [spinner startAnimating];
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, MXLabel(@"Checking your key with Google…", 15, UIFontWeightRegular, MXDream.secondaryText)]];
        line.spacing = 12;
        [s addArrangedSubview:MXInset(line, 24, 20, 14)];
    } else {
        [s addArrangedSubview:MXInset(MXButton(@"Open Google AI Studio", @"arrow.up.right.square", YES, 50, ^{ [MXKeyFlow openKeyPage]; }), 18, 16, 10)];
        [s addArrangedSubview:MXInset(MXButton(@"Paste my key", @"doc.on.clipboard", NO, 50, ^{ [MXKeyFlow askForKey:YTMUAIProviderGemini from:weakSelf text:nil]; }), 0, 16, 0)];
    }
    [s addArrangedSubview:MXInset(MXLabel(@"The key is checked before it's saved, and stays in this phone's Keychain. Each Gemini model has a small free limit a day; when one runs out, the next takes over. On the free tier, Google may use what is sent to improve its products.",
                                          13, UIFontWeightRegular, MXDream.secondaryText), 18, 20, 4)];
}

@end
