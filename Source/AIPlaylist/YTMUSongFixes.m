#import "YTMUSongFixes.h"

NSString *const YTMUFixSpeed = @"speed";
NSString *const YTMUFixKind = @"kind";
NSString *const YTMUFixLanguage = @"lang";
NSString *const YTMUFixFeel = @"feel";
NSString *const YTMUFixYear = @"year";
NSString *const YTMUFixSinger = @"who";

static NSString *const kNone = @"none";

@implementation YTMUSongFeatures (Fixed)

- (NSArray<NSString *> *)kinds { return self.fixed[YTMUFixKind] ?: self.genres; }

- (NSString *)sungIn {
    NSString *said = self.fixed[YTMUFixLanguage] ?: self.language;
    return [said isEqualToString:kNone] ? nil : said;
}

- (NSInteger)cameOut {
    NSNumber *said = self.fixed[YTMUFixYear];
    if (said) return said.integerValue;
    // The store's year can be a later reissue's.
    return self.aiKnown && self.aiYear > 0 ? self.aiYear : self.firstYear;
}

@end

NSDictionary *YTMUFixesWith(NSDictionary *fixes, NSString *what, id value) {
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:fixes ?: @{}];
    [out removeObjectForKey:what];
    if (value) out[what] = value;
    // No words, nobody sings: the one says the other, and neither holds once the other is said to be something.
    NSString *other = [what isEqualToString:YTMUFixLanguage] ? YTMUFixSinger : [what isEqualToString:YTMUFixSinger] ? YTMUFixLanguage : nil;
    if (other && [value isEqual:kNone]) out[other] = kNone;
    else if (other && [out[other] isEqual:kNone]) [out removeObjectForKey:other];
    return out.count ? [NSDictionary dictionaryWithDictionary:out] : nil;
}
