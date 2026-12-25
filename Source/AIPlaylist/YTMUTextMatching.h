#import <Foundation/Foundation.h>

// Small helpers for finding phrases in what someone typed. Patterns ignore case.
#define YTMU_HELPER static __attribute__((unused))

YTMU_HELPER NSRegularExpression *Regex(NSString *pattern) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSRegularExpression *re = [cache objectForKey:pattern];
    if (!re) {
        re = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
        if (re) [cache setObject:re forKey:pattern];
    }
    return re;
}

YTMU_HELPER NSArray<NSTextCheckingResult *> *AllMatches(NSString *pattern, NSString *text) {
    if (!text.length) return @[];
    return [Regex(pattern) matchesInString:text options:0 range:NSMakeRange(0, text.length)] ?: @[];
}

YTMU_HELPER NSTextCheckingResult *FirstMatch(NSString *pattern, NSString *text) {
    if (!text.length) return nil;
    return [Regex(pattern) firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
}

YTMU_HELPER BOOL Matches(NSString *text, NSString *pattern) {
    return FirstMatch(pattern, text) != nil;
}

YTMU_HELPER NSString *Group(NSTextCheckingResult *m, NSUInteger i, NSString *text) {
    if (!m || i >= m.numberOfRanges) return nil;
    NSRange r = [m rangeAtIndex:i];
    return r.location == NSNotFound ? nil : [text substringWithRange:r];
}

YTMU_HELPER NSInteger FirstInt(NSString *text, NSString *pattern, NSUInteger group) {
    return [Group(FirstMatch(pattern, text), group, text) integerValue];
}

YTMU_HELPER NSString *Trim(NSString *s) {
    return [s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

YTMU_HELPER NSString *Squash(NSString *s) {
    if (!s.length) return @"";
    return Trim([s stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, s.length)]);
}

// Words to look for as they are, inside a pattern.
YTMU_HELPER NSString *Escaped(NSString *words) {
    return words.length ? [words stringByReplacingOccurrencesOfString:@"([^\\p{L}\\p{M}\\p{N}\\s])" withString:@"\\\\$1" options:NSRegularExpressionSearch range:NSMakeRange(0, words.length)] : @"";
}

// Blanks a range with spaces, keeping the text's length (and later ranges) intact.
YTMU_HELPER void Blank(NSMutableString *s, NSRange r) {
    [s replaceCharactersInRange:r withString:[@"" stringByPaddingToLength:r.length withString:@" " startingAtIndex:0]];
}

// Blanks every match. YES if there was one.
YTMU_HELPER BOOL BlankAll(NSMutableString *s, NSString *pattern) {
    NSArray *found = AllMatches(pattern, [s copy]);
    for (NSTextCheckingResult *m in found) Blank(s, m.range);
    return found.count > 0;
}

YTMU_HELPER void ReplaceAll(NSMutableString *s, NSString *pattern, NSString *(^value)(NSTextCheckingResult *m, NSString *src)) {
    NSString *src = [s copy];
    for (NSTextCheckingResult *m in AllMatches(pattern, src).reverseObjectEnumerator) {
        NSString *v = value(m, src);
        if (v) [s replaceCharactersInRange:m.range withString:v];
    }
}

YTMU_HELPER BOOL HasWord(NSString *text, NSString *word) {
    NSString *pattern = [NSString stringWithFormat:@"(^|[^a-z0-9])%@([^a-z0-9]|$)", [NSRegularExpression escapedPatternForString:word]];
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

// Letters to change, add, drop or swap to get from one word to another; stops counting at `most` + 1.
YTMU_HELPER NSUInteger Apart(NSString *a, NSString *b, NSUInteger most) {
    NSUInteger n = a.length, m = b.length;
    if ((n > m ? n - m : m - n) > most || n > 40 || m > 40) return most + 1;
    NSUInteger d[42][42];
    for (NSUInteger i = 0; i <= n; i++) d[i][0] = i;
    for (NSUInteger j = 0; j <= m; j++) d[0][j] = j;
    for (NSUInteger i = 1; i <= n; i++) {
        unichar x = [a characterAtIndex:i - 1];
        NSUInteger best = NSUIntegerMax;
        for (NSUInteger j = 1; j <= m; j++) {
            unichar y = [b characterAtIndex:j - 1];
            NSUInteger v = MIN(MIN(d[i - 1][j], d[i][j - 1]) + 1, d[i - 1][j - 1] + (x != y));
            if (i > 1 && j > 1 && x == [b characterAtIndex:j - 2] && y == [a characterAtIndex:i - 2]) v = MIN(v, d[i - 2][j - 2] + 1);
            d[i][j] = v;
            best = MIN(best, v);
        }
        if (best > most) return most + 1;
    }
    return d[n][m];
}
