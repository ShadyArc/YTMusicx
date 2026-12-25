#import "YTMUListEdits.h"
#import "YTMUArtistNames.h"
#import "YTMURequestParts.h"

const NSInteger YTMUEditEnd = NSIntegerMax, YTMUEditAnywhere = -1;

@implementation YTMUSongPick
@end

@implementation YTMUListEdit
- (instancetype)init {
    if ((self = [super init])) _to = YTMUEditAnywhere;
    return self;
}
@end

#pragma mark - Words

static NSRegularExpression *Expression(NSString *pattern) {
    static NSMutableDictionary<NSString *, NSRegularExpression *> *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [NSMutableDictionary dictionary]; });
    @synchronized (made) {
        NSRegularExpression *re = made[pattern];
        if (!re) {
            re = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
            made[pattern] = re;
        }
        return re;
    }
}
static NSTextCheckingResult *First(NSString *pattern, NSString *s) {
    return s ? [Expression(pattern) firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] : nil;
}
static BOOL Is(NSString *s, NSString *pattern) { return First(pattern, s) != nil; }
static NSString *Part(NSTextCheckingResult *m, NSUInteger i, NSString *s) {
    return m && [m rangeAtIndex:i].location != NSNotFound ? [s substringWithRange:[m rangeAtIndex:i]] : nil;
}
static NSString *Trimmed(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,;.!?\t\n"]];
}
static NSString *Swapped(NSString *s, NSString *pattern, NSString *by) {
    return [Expression(pattern) stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:by];
}
static NSString *Without(NSString *s, NSString *pattern) { return Trimmed(Swapped(s, pattern, @"")); }

// Songs, as people call them.
#define SONGS @"(?:songs?|tracks?|tunes?|ones?|bangers?|stuff|music)"
#define NUMBER @"(?:(?:songs?|tracks?|numbers?|nr|no\\.?)\\s*)?#?\\s*(\\d{1,3})(?:st|nd|rd|th)?(?:\\s+(?:one|song|track))?"
// What a new instruction starts with.
#define VERBS @"(?:swap|replace|change|switch|trade|exchange|regenerate|refresh|re-?roll|redo|remake|sub|remove|delete|drop|cut|ditch|kick|lose|scrap|skip|bin|trash|toss|get|take|throw|leave|move|put|place|bring|" \
              @"shift|push|drag|bump|pull|send|stick|chuck|play|start|open|begin|end|finish|close|wrap|add|include|insert|mix|sprinkle|slip|squeeze|shuffle|reshuffle|scramble|reverse|flip|sort|order|arrange|rank|organi[sz]e|" \
              @"group|keep|lock|unlock|pin|unpin|freeze|undo|revert|go\\s+back|restore|make|give|find|need|want|turn|don'?t|do\\s+not|only|just)"
#define FILLER @"(?:(?:please|pls|plz|now|also|then|ok(?:ay)?|actually|hey|yo|just|maybe|so|well|and|but|um+|hmm+|oh|oops|wait|no+|nah|nope|sorry|can\\s+(?:you|we|u|i)|could\\s+(?:you|we|u|i)|would\\s+you|will\\s+you|let'?s|" \
               @"let\\s+us|i(?:'?d)?\\s+(?:want|like|need)(?:\\s+you)?\\s+to|i\\s+wanna|go\\s+ahead\\s+and)\\b[\\s,]*)"
#define LIST @"(?:(?:the|this|my)\\s+(?:list|playlist|mix|queue))"

// The words that say which songs, without those around them that don't.
static NSString *Bare(NSString *phrase) {
    NSString *p = Trimmed(phrase), *before = nil;
    while (![before isEqualToString:p]) {
        before = p;
        p = Without(p, @"\\s+(?:please|pls|plz|too|as\\s+well|also|though|now|right\\s+now|instead|alone|as\\s+(?:it\\s+)?is|as\\s+they\\s+are|whatever\\s+happens|no\\s+matter\\s+what|for\\s+(?:me|now)|entirely|completely|altogether|"
                       @"(?:from|in|of|on|to)\\s+(?:here|" LIST @")|to\\s+it|out(?:\\s+of\\s+(?:here|" LIST @"))?)$");
        p = Without(p, @"^(?:all\\s+of\\s+|(?:all|both|every)\\s+(?=(?:the|these|those|my)\\b)|(?:all|both|any|every)\\s+(?=\\S.*" SONGS @"\\b)|(?:the|these|those|my)\\s+)");
    }
    return p;
}

// How many letters two words differ by, at most `most`.
static NSUInteger Apart(NSString *a, NSString *b, NSUInteger most) {
    NSUInteger n = a.length, m = b.length;
    if ((n > m ? n - m : m - n) > most || n > 60 || m > 60) return most + 1;
    NSUInteger row[61];
    for (NSUInteger j = 0; j <= m; j++) row[j] = j;
    for (NSUInteger i = 1; i <= n; i++) {
        NSUInteger corner = row[0];
        row[0] = i;
        for (NSUInteger j = 1; j <= m; j++) {
            NSUInteger up = row[j], same = corner + ([a characterAtIndex:i - 1] != [b characterAtIndex:j - 1]);
            row[j] = MIN(same, MIN(up, row[j - 1]) + 1);
            corner = up;
        }
    }
    return row[m];
}

// The songs with the most of something: {what it's ordered by, the words}.
static NSArray<NSArray<NSString *> *> *Mosts(void) {
    return @[@[@"slow", @"slowest"], @[@"fast", @"fastest|quickest"],
             @[@"calm", @"calmest|softest|quietest|chillest|mellowest|sleepiest|most\\s+(?:boring|chill|relax\\w+|mellow|calm)|least\\s+(?:energetic|intense|hype)"],
             @[@"wild", @"wildest|craziest|loudest|hardest|heaviest|hypest|most\\s+(?:energetic|intense|hype\\w*|upbeat|aggressive|danceable)|least\\s+(?:chill|calm)"],
             @[@"sad", @"saddest|darkest|gloomiest|most\\s+(?:sad|depressing|emotional|melanchol\\w+)|least\\s+happy"], @[@"happy", @"happiest|brightest|most\\s+(?:happy|cheerful|fun|uplifting)|least\\s+sad"],
             @[@"old", @"oldest|earliest"], @[@"new", @"newest|latest|most\\s+recent"], @[@"long", @"longest"], @[@"short", @"shortest"],
             @[@"known", @"biggest|most\\s+(?:popular|famous|known|played)|best\\s+known"], @[@"hidden", @"least\\s+(?:popular|famous|known)|most\\s+(?:obscure|underrated|unknown)"]];
}

#pragma mark - One message

@interface YTMUEditReader : NSObject
@property (nonatomic, strong) NSArray<NSString *> *names, *artists; // of each song, normalized
@property (nonatomic) NSInteger here;
@property (nonatomic, copy) NSDictionary *(^wish)(NSString *phrase);
@property (nonatomic, strong) YTMUSongPick *last; // the songs spoken of last: "it", "them", "the rest"
@property (nonatomic, strong) YTMUSongPick *earlier; // the songs the message before was about
@property (nonatomic) BOOL unsure;                // the last edit was read from "I don't like it"
@end

@implementation YTMUEditReader

- (NSInteger)count { return (NSInteger)self.names.count; }

- (YTMUSongPick *)places:(NSRange)range words:(NSString *)words {
    YTMUSongPick *p = [YTMUSongPick new];
    p.places = [NSIndexSet indexSetWithIndexesInRange:range];
    p.words = words;
    return p;
}

// A song by its number, or a number the list doesn't have (no places then).
- (YTMUSongPick *)song:(NSInteger)n words:(NSString *)words {
    YTMUSongPick *p = [YTMUSongPick new];
    p.places = n >= 0 && n < self.count ? [NSIndexSet indexSetWithIndex:(NSUInteger)n] : [NSIndexSet indexSet];
    p.words = words;
    return p;
}

- (YTMUSongPick *)othersOf:(YTMUSongPick *)pick words:(NSString *)words {
    YTMUSongPick *p = [YTMUSongPick new];
    p.any = @[pick];
    p.others = YES;
    p.words = words;
    return p;
}

- (YTMUSongPick *)byPlace:(NSString *)p {
    NSInteger n = self.count, here = self.here;
    NSTextCheckingResult *m;
    if ((m = First(@"^(first|1st|second|2nd|last|other)\\s+half(?:\\s+of\\s+.+)?$", p)))
        return Is(Part(m, 1, p), @"^(?:first|1st)$") ? [self places:NSMakeRange(0, (n + 1) / 2) words:p] : [self places:NSMakeRange((n + 1) / 2, n / 2) words:p];
    if (Is(p, @"^middle(?:\\s+(?:part|section|bit|songs?|third))?$")) return [self places:NSMakeRange(n / 3, n - 2 * (n / 3)) words:p];
    NSInteger quarter = MIN(n, MAX(2, n / 4));
    if (Is(p, @"^(?:start|beginning|opening|intro|(?:first|opening)\\s+(?:part|section|bit))$")) return [self places:NSMakeRange(0, quarter) words:p];
    if (Is(p, @"^(?:end|ending|outro|(?:last|final)\\s+(?:part|section|bit))$")) return [self places:NSMakeRange(n - quarter, quarter) words:p];
    if ((m = First(@"^(?:(first|top|opening)|last|bottom|final|closing)\\s+(?:(\\d{1,3})|(few)|(couple)(?:\\s+of)?)(?:\\s+" SONGS @")?$", p))) {
        NSInteger k = MIN(n, Part(m, 3, p) ? 3 : Part(m, 4, p) ? 2 : [Part(m, 2, p) integerValue]);
        return [self places:Part(m, 1, p) ? NSMakeRange(0, k) : NSMakeRange(n - k, k) words:p];
    }
    if (Is(p, @"^(?:first|1st|opening|opener|top)(?:\\s+(?:one|song|track))?$")) return [self song:0 words:p];
    if (Is(p, @"^(?:very\\s+)?(?:last|final|closing|closer|bottom)(?:\\s+(?:one|song|track))?$")) return [self song:n - 1 words:p];
    if ((m = First(@"^(?:(second|2nd)|third|3rd)\\s+(?:to\\s+|from\\s+(?:the\\s+)?)?last(?:\\s+(?:one|song|track))?$", p))) return [self song:n - (Part(m, 1, p) ? 2 : 3) words:p];
    if ((m = First(@"^next\\s+(?:(\\d{1,3})\\s+)?" SONGS @"$", p)) && here >= 0) {
        NSInteger k = MIN(n - here - 1, MAX(1, [Part(m, 1, p) integerValue]));
        return [self places:NSMakeRange(here + 1, MAX(0, k)) words:p];
    }
    if (Is(p, @"^(?:previous|one\\s+before(?:\\s+(?:this|that|it))?)(?:\\s+(?:one|song|track))?$") && here >= 0) return [self song:here - 1 words:p];

    // Numbers: "3", "the 2nd and 5th", "songs 2 to 5".
    static NSArray<NSString *> *kPlaces;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ kPlaces = @[@"first", @"second", @"third", @"fourth", @"fifth", @"sixth", @"seventh", @"eighth", @"ninth", @"tenth", @"eleventh", @"twelfth"]; });
    NSString *d = p;
    for (NSUInteger i = 0; i < kPlaces.count; i++) d = Swapped(d, [NSString stringWithFormat:@"\\b%@\\b", kPlaces[i]], [NSString stringWithFormat:@"%luth", (unsigned long)i + 1]);
    if ((m = First(@"^(?:from\\s+)?" NUMBER @"\\s*(?:-|–|to|through|thru|until|till)\\s*(?:the\\s+)?" NUMBER @"$", d))) {
        NSInteger a = [Part(m, 1, d) integerValue], b = [Part(m, 2, d) integerValue];
        if (a >= 1 && a <= b && a <= n) return [self places:NSMakeRange(a - 1, MIN(b, n) - a + 1) words:p];
    }
    NSMutableIndexSet *some = [NSMutableIndexSet indexSet];
    NSArray *pieces = [Swapped(d, @"\\s*(?:,|&|\\+|\\band\\b)\\s*|(?<=\\d)\\s+(?=\\d)|(?<=\\d(?:st|nd|rd|th))\\s+(?=\\d)", @"|") componentsSeparatedByString:@"|"];
    BOOL all = YES;
    for (NSString *piece in pieces) {
        if (!piece.length) continue;
        m = First(@"^(?:the\\s+)?" NUMBER @"s?$", piece);
        if (!m) { all = NO; break; }
        NSInteger k = [Part(m, 1, piece) integerValue];
        if (k >= 1 && k <= n) [some addIndex:(NSUInteger)k - 1];
    }
    if (all && d.length) {
        YTMUSongPick *pick = [YTMUSongPick new];
        pick.places = some;
        pick.words = Is(p, @"^\\d+$") ? [@"song " stringByAppendingString:p] : p;
        return pick;
    }
    // "Everything after song 10", "the songs before this one", "from 8 on".
    if ((m = First(@"^(?:(?:everything|anything|all|" SONGS @"|it\\s+all)\\s+)?(?:that\\s+(?:come|play|is|are)s?\\s+)?(after|past|below|under|before|above|from)\\s+(.+?)(\\s+on(?:wards?)?)?$", p))) {
        NSString *side = Part(m, 1, p).lowercaseString;
        YTMUSongPick *edge = [self byPlace:Bare(Part(m, 2, p))] ?: [self thisOne:Bare(Part(m, 2, p))] ?: [self byName:Bare(Part(m, 2, p)) loose:NO];
        if (!edge || ([side isEqualToString:@"from"] && !Part(m, 3, p))) return nil;
        if (!edge.places.count) return edge;
        NSInteger from = (NSInteger)edge.places.firstIndex, to = (NSInteger)edge.places.lastIndex;
        if (Is(side, @"before|above")) return [self places:NSMakeRange(0, from) words:p];
        if ([side isEqualToString:@"from"]) return [self places:NSMakeRange(from, n - from) words:p];
        return [self places:NSMakeRange(to + 1, n - to - 1) words:p];
    }
    return nil;
}

- (YTMUSongPick *)thisOne:(NSString *)p {
    if (Is(p, @"^(?:them|these|those|they|both(?:\\s+of\\s+them)?)(?:\\s+(?:ones|songs))?$")) return self.last ?: self.earlier;
    BOOL it = Is(p, @"^(?:it|that|that\\s+(?:one|song|track))$");
    if (it && self.last) return self.last;
    if (it && self.earlier.places.count == 1) return self.earlier;
    if (!it && !Is(p, @"^(?:this(?:\\s+(?:one|song|track))?|(?:current|playing)(?:\\s+(?:one|song|track))?|(?:song|one|track)\\s+(?:that'?s\\s+|that\\s+is\\s+)?(?:playing|on)(?:\\s+(?:right\\s+)?now)?|what'?s\\s+playing(?:\\s+now)?|now\\s+playing)$")) return nil;
    return [self song:self.here words:@"this song"];
}

// Songs by their names, or the names of who sings them. `loose`: part of a name will do, or one with a typo.
- (YTMUSongPick *)byName:(NSString *)phrase loose:(BOOL)loose {
    NSString *said = Without(phrase, @"^(?:(?:song|track|one)\\s+(?:called|named|titled)|(?:song|track)(?=\\s+\\D))\\s+");
    NSString *q = [YTMUArtistNames normalized:said];
    if (q.length < 2) return nil;
    NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
    NSTextCheckingResult *m = First(@"^(.*?)\\s*\\bby\\s+(.+)$", said);
    if (m) {
        NSString *title = [YTMUArtistNames normalized:Without(Part(m, 1, said), @"^" SONGS @"$")], *who = [YTMUArtistNames normalized:Part(m, 2, said)];
        for (NSUInteger i = 0; i < self.names.count; i++)
            if (who.length && [self artist:i is:who] && (!title.length || [self.names[i] isEqualToString:title] || [self.names[i] hasPrefix:[title stringByAppendingString:@" "]])) [found addIndex:i];
        if (found.count) return [self named:found artist:title.length || Is(said, @"^(?:one|song|track)\\b") ? nil : Part(m, 2, said) words:said];
    }
    for (NSUInteger i = 0; i < self.names.count; i++) if ([self.names[i] isEqualToString:q]) [found addIndex:i];
    if (found.count) return [self named:found artist:nil words:said];
    NSString *who = [YTMUArtistNames normalized:Without(said, @"(?:'s)?(?:\\s+" SONGS @")?$")];
    for (NSUInteger i = 0; i < self.names.count; i++) if ([self artist:i is:who]) [found addIndex:i];
    if (found.count) return [self named:found artist:Is(said, @"\\b(?:one|song|track)$") ? nil : who words:who];
    if (!loose || Is(said, @"\\b(?:ones|songs|tracks)$")) return nil;
    NSString *padded = [NSString stringWithFormat:@" %@ ", q];
    if (q.length >= 4) for (NSUInteger i = 0; i < self.names.count; i++)
        if ([[NSString stringWithFormat:@" %@ ", self.names[i]] containsString:padded]) [found addIndex:i];
    if (found.count) return [self named:found artist:nil words:said];
    if (q.length >= 6) for (NSUInteger i = 0; i < self.names.count; i++)
        if (Apart(self.names[i], q, q.length / 6) <= q.length / 6 || Apart(self.artists[i], who, who.length / 6) <= who.length / 6) [found addIndex:i];
    return found.count ? [self named:found artist:nil words:said] : nil;
}

- (BOOL)artist:(NSUInteger)i is:(NSString *)who {
    return who.length > 1 && [[NSString stringWithFormat:@" %@ ", self.artists[i]] containsString:[NSString stringWithFormat:@" %@ ", who]];
}

- (YTMUSongPick *)named:(NSIndexSet *)places artist:(NSString *)artist words:(NSString *)words {
    YTMUSongPick *p = [YTMUSongPick new];
    p.places = places;
    if (artist.length) p.like = @{@"artists": @[artist]}; // all of theirs, not only these
    p.words = words;
    return p;
}

// What the songs are like: "slow", "Tamil", "explicit", "that I don't know".
- (YTMUSongPick *)byLikeness:(NSString *)p {
    YTMUSongPick *pick = [YTMUSongPick new];
    pick.words = Without(Without(p, @"\\s+" SONGS @"$"), @"^" SONGS @"\\s+(?:that\\s+(?:are|is|sound|feel)\\s+)?(?=\\S)");
    NSTextCheckingResult *m;
    if (Is(p, @"^(?:" SONGS @"\\s+)?(?:(?:that\\s+)?i\\s+)?(?:haven'?t|have\\s+not|didn'?t|not|un)[\\s-]*lock(?:ed)?(?:\\s+" SONGS @")?$")) { pick.locked = pick.others = YES; return pick; }
    if (Is(p, @"^(?:" SONGS @"\\s+)?(?:(?:that\\s+)?i\\s+(?:have\\s+)?)?locked(?:\\s+" SONGS @")?$")) { pick.locked = YES; return pick; }
    if (Is(p, @"\\b(?:duplicat\\w+|doubles|repeat(?:s|ed(?:\\s+" SONGS @")?)|copies)\\b|\\btwice\\b")) { pick.copies = YES; return pick; }
    for (NSArray<NSString *> *most in Mosts()) {
        m = First([NSString stringWithFormat:@"^(?:(\\d{1,3})\\s+)?(?:%@)(?:\\s+(\\d{1,3}))?(?:\\s+%@)?$", most[1], SONGS], p);
        if (!m) continue;
        pick.most = most[0];
        pick.number = [Part(m, 1, p) ?: Part(m, 2, p) integerValue] ?: Is(p, @"\\b(?:ones|songs|tracks)$") ? MAX(2, self.count / 5) : 1;
        if (Part(m, 1, p) || Part(m, 2, p)) pick.number = [Part(m, 1, p) ?: Part(m, 2, p) integerValue];
        return pick;
    }
    NSMutableDictionary *like = [NSMutableDictionary dictionary];
    if (Is(p, @"\\b(?:explicit|dirty|sweary|uncensored)\\b|\\b(?:swear\\w*|curs(?:e|es|ing)|cuss\\w*|bad\\s+words)\\b")) like[@"explicit"] = @(!Is(p, @"\\b(?:no|non|not|without)\\b"));
    else if (Is(p, @"^clean(?:\\s+" SONGS @")?$")) like[@"explicit"] = @NO;
    if ((m = First(@"\\b(?:(longer|over|more|above)|shorter|under|less|below)(?:\\s+than)?\\s+(\\d{1,2})(?:[.:](\\d{1,2}))?\\s*(?:min\\w*|m\\b)", p))) {
        NSString *part = Part(m, 3, p);
        double seconds = [Part(m, 2, p) doubleValue] * 60 + (part.length == 1 ? [part doubleValue] * 6 : [part doubleValue]);
        like[Part(m, 1, p) ? @"longer" : @"shorter"] = @(seconds);
    }
    if (Is(p, @"\\bi(?:'ve)?\\s+(?:don'?t|do\\s+not|haven'?t|have\\s+not|never)\\s+(?:already\\s+|even\\s+)?(?:know|hear\\w*|recogni[sz]e\\w*|listen\\w*|play\\w*)\\b|^(?:new|unknown|unfamiliar)(?:\\s+(?:finds?|to\\s+me|" SONGS @"))$")) like[@"new"] = @YES;
    else if (Is(p, @"\\bi(?:'ve)?\\s+(?:already\\s+|have\\s+(?:already\\s+)?)?(?:know|hear\\w*|listen\\w*|play\\w*)\\b|^(?:familiar|known|liked)(?:\\s+" SONGS @")$")) like[@"known"] = @YES;
    if (!like.count && self.wish) {
        // Kinds joined by "and" are either of them; feelings joined by it are both.
        NSArray<NSString *> *sides = [Swapped(p, @"\\s*(?:,|\\band\\b|&|\\bor\\b)\\s*(?:the\\s+)?", @"|") componentsSeparatedByString:@"|"];
        if (sides.count == 2 && sides[0].length && sides[1].length) {
            NSDictionary *a = self.wish(sides[0]), *b = self.wish(sides[1]);
            BOOL (^kind)(NSDictionary *) = ^BOOL(NSDictionary *d) { return d[@"genres"] || d[@"styles"] || d[@"languages"] || d[@"artists"] || d[@"year_from"] || d[@"year_to"] || d[@"vocals"]; };
            BOOL twice = Is(sides[0], SONGS @"$") && Is(sides[1], SONGS @"$");
            if (a && b && (twice || kind(a) || kind(b))) {
                YTMUSongPick *x = [self byLikeness:sides[0]], *y = [self byLikeness:sides[1]];
                if (x && y) { pick.any = @[x, y]; return pick; }
            }
        }
        NSDictionary *says = self.wish(p);
        if (says) [like addEntriesFromDictionary:says];
    }
    if (!like.count) return nil;
    pick.like = like;
    return pick;
}

// The songs a phrase means, nil when it doesn't mean songs.
- (YTMUSongPick *)pick:(NSString *)phrase {
    YTMUSongPick *p = [self byName:Trimmed(phrase) loose:NO];
    if (p) return p;
    NSString *t = Bare(phrase);
    if (!t.length) return nil;
    NSTextCheckingResult *m;
    if ((m = First(@"^(?:everything|every\\s+song|anything|all|all\\s+(?:of\\s+)?(?:it|them|songs?)|(?:whole|entire)\\s+(?:thing|list|playlist|mix)|the\\s+rest|" SONGS @")\\s+(?:except|but|besides|apart\\s+from|other\\s+than|excluding)(?:\\s+for)?\\s+(.+)$", t)) ||
        (m = First(@"^(?:everything|anything|" SONGS @")\\s+(?:that|which)?\\s*(?:aren'?t|isn'?t|are\\s+not|is\\s+not|'s\\s+not)\\s+(.+)$", t)) || (m = First(@"^(?:non|not)[\\s-]+(.+)$", t))) {
        YTMUSongPick *kept = [self pick:Part(m, 1, t)];
        return kept ? [self othersOf:kept words:t] : nil;
    }
    if (Is(t, @"^(?:rest(?:\\s+of\\s+.+)?|others?|other\\s+" SONGS @"|everything\\s+else|remaining(?:\\s+" SONGS @")?|all\\s+(?:the\\s+)?others?)$")) {
        if (self.last ?: self.earlier) return [self othersOf:self.last ?: self.earlier words:@"the rest"];
        YTMUSongPick *locked = [YTMUSongPick new];
        locked.locked = locked.others = YES;
        locked.words = @"the rest";
        return locked;
    }
    if (Is(t, @"^(?:everything|every\\s+song|all(?:\\s+of\\s+(?:it|them))?|songs|all\\s+songs|(?:whole|entire|full)\\s+(?:thing|list|playlist|mix)|(?:it|them)\\s+all|list|playlist)$")) return [self places:NSMakeRange(0, self.count) words:@"all songs"];
    if ((p = [self thisOne:t]) || (p = [self byPlace:t]) || (p = [self byName:t loose:NO])) return p;
    if ((m = First(@"^(?:\\d{1,3}\\s+)(.+" SONGS @")$", t)) && (p = [self byName:Part(m, 1, t) loose:NO])) return p; // "the two Iris Low songs"
    if ((p = [self byLikeness:Without(t, @"^\\d{1,2}\\s+(?=\\S+\\s+(?:ones|songs|tracks)$)(?!.*est\\b)")])) return p;
    if ((p = [self byName:t loose:YES])) return p;
    // Several, each its own way: "velvet rain and the 5th one".
    NSArray<NSString *> *pieces = [Swapped(t, @"\\s*(?:,\\s*(?:and\\s+)?|\\band\\b|&)\\s*", @"|") componentsSeparatedByString:@"|"];
    if (pieces.count < 2) return nil;
    NSMutableArray *any = [NSMutableArray array];
    for (NSString *piece in pieces) {
        YTMUSongPick *one = piece.length ? [self pick:piece] : nil;
        if (!one) return nil;
        [any addObject:one];
    }
    p = [YTMUSongPick new];
    p.any = any;
    p.words = t;
    return p;
}

- (YTMUListEdit *)edit:(YTMUEditAct)act songs:(YTMUSongPick *)songs {
    YTMUListEdit *e = [YTMUListEdit new];
    e.act = act;
    e.songs = songs;
    if (songs) self.last = songs;
    self.unsure = NO;
    return e;
}

#pragma mark - Where to

#define PLACE_END @"(?:(?:right\\s+)?(?:up\\s+|down\\s+|back\\s+|all\\s+the\\s+way\\s+)?(?:at|to|in|on|as|for|into)\\s+(?:the\\s+)?(?:very\\s+)?(?:(top|start|beginning|front|opening|opener|first(?:\\s+(?:place|spot|one|song))?)|end|bottom|back|last(?:\\s+(?:place|spot|one|song))?|closer|closing))$"

// Reads where songs should go off the end of a clause; what's left of it, nil when it doesn't say.
- (NSString *)takePlace:(NSString *)c into:(YTMUListEdit *)e bare:(BOOL)bare {
    NSTextCheckingResult *m;
    NSString *(^before)(NSTextCheckingResult *) = ^NSString *(NSTextCheckingResult *found) { return Trimmed([c substringToIndex:found.range.location]); };
    if ((m = First(@"\\s+" PLACE_END, c))) { e.to = Part(m, 1, c) ? 0 : YTMUEditEnd; return before(m); }
    if ((m = First(@"\\s+(?:to|should|must|has\\s+to|needs?\\s+to|can|could)\\s+(?:be|go|come|play)\\s+(?:the\\s+)?(?:very\\s+)?(?:(first|opener|opening)|last|final|closer|closing|(?:number\\s+|no\\.?\\s*|#)(\\d{1,3})|(\\d{1,3})(?:st|nd|rd|th))(?:\\s+(?:one|song|track))?$", c))) {
        NSInteger n = [Part(m, 2, c) ?: Part(m, 3, c) integerValue];
        e.to = n ? MAX(0, n - 1) : Part(m, 1, c) ? 0 : YTMUEditEnd;
        return before(m);
    }
    if ((m = First(@"\\s+(?:to|at|in|as|into)\\s+(?:the\\s+)?(?:(?:number|no\\.?|place|position|spot|slot|song|track|#)\\s*)?#?(\\d{1,3})(?:st|nd|rd|th)?(?:\\s+(?:place|position|spot|slot))?$", c))) { e.to = MAX(0, [Part(m, 1, c) integerValue] - 1); return before(m); }
    if ((m = First(@"\\s+(?:in\\s+)?between\\s+(.+?)\\s+(?:and|&)\\s+(.+)$", c))) {
        YTMUSongPick *a = [self pick:Part(m, 1, c)];
        if (a.places.count) { e.beside = a; return before(m); }
    }
    if ((m = First(@"\\s+(?:(?:to\\s+)?(?:play|come|go|be)\\s+)?(?:right\\s+|straight\\s+|directly\\s+|just\\s+)?(?:(after|behind|below|under|following)|before|above|in\\s+front\\s+of|ahead\\s+of)\\s+(.+)$", c))) {
        YTMUSongPick *a = [self pick:Part(m, 2, c)];
        if (a && (a.places || a.most)) { e.beside = a; e.before = !Part(m, 1, c); return before(m); }
    }
    if ((m = First(@"\\s+(?:(?:to\\s+)?(?:play|be|come|go)\\s+)?(?:up\\s+)?next$", c)) && self.here >= 0) { e.beside = [self song:self.here words:@"this song"]; return before(m); }
    if (!bare) return nil;
    if ((m = First(@"\\s+(?:(?:to\\s+)?(?:play|be|come|go)\\s+)?(?:(first|up\\s+top)|last)$", c))) { e.to = Part(m, 1, c) ? 0 : YTMUEditEnd; return before(m); }
    if ((m = First(@"\\s+(?:further\\s+)?(?:(up|higher|earlier)|down|lower|later)(?:\\s+(?:by\\s+)?(?:(\\d{1,2})|one|a\\s+(?:bit|little)|a\\s+(?:place|spot))(?:\\s+(?:places?|spots?|songs?|positions?))?)?$", c))) {
        NSInteger n = [Part(m, 2, c) integerValue] ?: Is(c, @"\\ba\\s+(?:bit|little)\\b") ? 2 : 1;
        if (Part(m, 2, c)) n = [Part(m, 2, c) integerValue];
        e.by = Part(m, 1, c) ? -n : n;
        return before(m);
    }
    return nil;
}

#pragma mark - What else

// What should come in: "something faster", "Tamil songs", "paper planes by nova kay". NO when it says nothing.
- (BOOL)read:(NSString *)phrase as:(YTMUListEdit *)e counted:(BOOL)counted {
    NSString *p = Bare(phrase);
    if (!p.length || Is(p, @"^(?:(?:something|anything|some|a|an|one|another|other|any)\\s+)?(?:(?:else|different|new|others?|another|better|random)(?:\\s+" SONGS @")?|" SONGS @")$")) return YES;
    if (Is(p, @"^" SONGS @"$")) return YES;
    NSInteger energy = 0, valence = 0;
    NSString *kind = Without(p, @"^(?:(?:something|anything|some|an?|one|more|other|another)\\s+)+(?:else\\s+)?(?:that'?s\\s+|that\\s+is\\s+)?");
    if ([YTMUListEdits shiftIn:p energy:&energy valence:&valence]) { e.energy = energy; e.valence = valence; return YES; }
    BOOL songs = counted || ![kind isEqualToString:p] || Is(p, @"\\b" SONGS @"\\b(?!\\s+(?:called|named)\\b)");
    BOOL by = Is(kind, @"^(?!" SONGS @"\\b)\\S.*\\bby\\s+\\S") && !Is(kind, @"\\b" SONGS @"\\s+by\\b");
    YTMUSongPick *like = by ? nil : [self byLikeness:kind];
    BOOL feeling = like.like && !like.like[@"genres"] && !like.like[@"styles"] && !like.like[@"languages"] && !like.like[@"artists"] && !like.like[@"year_from"] && !like.like[@"year_to"] && !like.like[@"vocals"] && !like.like[@"new"] && !like.like[@"known"] && !like.like[@"explicit"];
    if (like.like && (songs || !feeling)) { e.with = like.like; return YES; }
    if (like.most) return NO;
    // "Songs my mum would like", "something for the dog": a wish nobody here understood, not a name.
    if (Is(p, @"^(?:" SONGS @"\\s+(?!(?:called|named|titled)\\b|\\S+\\s+by\\s)\\S|(?:some|any)thing\\b(?!.*\\bby\\s))")) return NO;
    e.named = Without(p, @"^(?:the\\s+)?(?:song|track)\\s+(?:(?:called|named|titled)\\s+)?(?=\\S)");
    return YES;
}

- (YTMUListEdit *)adding:(NSString *)phrase place:(YTMUListEdit *)place {
    YTMUListEdit *e = place;
    e.act = YTMUEditAdd;
    e.count = 1;
    NSString *p = Without(phrase, @"\\s+(?:please|too|as\\s+well|also|(?:to|in|into)\\s+(?:it|here|" LIST @"))$");
    NSTextCheckingResult *m = First(@"^(?:(\\d{1,3})|(?!a\\s+(?:couple|bunch|few|lot)\\b)(another|one|an?|something)|(a\\s+couple(?:\\s+of)?)|(a\\s+(?:bunch|lot)(?:\\s+of)?|lots(?:\\s+of)?|plenty(?:\\s+of)?)|some|several|a\\s+few|(more))\\b\\s*((?:more|other|extra|additional|else)\\b)?\\s*(.*)$", p);
    if (!m) {
        // Without a number: a song by its name, or a kind of song.
        if (![self read:p as:e counted:NO] || (!e.named && !e.with && !e.energy && !e.valence)) return nil;
        if (!e.named) e.count = 3;
        return e;
    }
    NSString *what = Part(m, 7, p) ?: @"";
    if (Part(m, 1, p)) e.count = [Part(m, 1, p) integerValue];
    else if (Part(m, 3, p)) e.count = 2;
    else if (Part(m, 4, p)) e.count = 5;
    else if (!Part(m, 2, p)) e.count = 3;
    if (Is(what, @"^(?:brand\\s+)?new\\s+" SONGS @"$")) { e.with = @{@"new": @YES}; return e; } // songs they don't know, not just others
    if (!what.length || Is(what, @"^" SONGS @"$")) {
        if (Part(m, 5, p) && !Part(m, 1, p)) return nil; // "add more songs": how long the list is, not which songs
        return e;
    }
    if (![self read:what as:e counted:YES]) return nil;
    if (e.named) {
        if (Part(m, 1, p) && [what containsString:@"by"]) return nil;
        if (Is(p, @"^something\\b") && ![what containsString:@" by "]) return nil;
        e.named = Is(p, @"^(?:some|something|more|several)\\b") ? what : p; // "a thousand years" is a name
        e.count = 1;
    }
    return e;
}

#pragma mark - A clause

- (NSArray<YTMUListEdit *> *)read:(NSString *)clause {
    NSTextCheckingResult *m;
    NSString *whole = Without(clause, @"[\\s,]+(?:please|pls|plz|thanks|thank\\s+you|thx|ty)$"), *c = Without(whole, @"^" FILLER @"+");
    if (!c.length) c = whole;
    YTMUListEdit *e = [YTMUListEdit new];

    if (Is(c, @"^(?:undo\\b.*|revert(?:\\s+(?:it|that))?|go\\s+back(?:\\s+.*)?|(?:put|bring|take|change|give)\\s+(?:me\\s+)?(?:it|them|that|those|the\\s+(?:song|songs|one|ones))\\s+back(?:\\s+(?:in|to\\s+how\\s+it\\s+was))?|"
              @"(?:put|bring|give)\\s+(?:me\\s+)?back\\s+(?:the\\s+|that\\s+)?(?:last|old|previous|other|song|one|it).*|back\\s+to\\s+(?:how\\s+it\\s+was|before|the\\s+(?:last|previous|old|other)\\b.*)|restore\\b.*|never\\s?mind|nvm|cancel\\s+(?:that|it)|"
              @"(?:i\\s+)?(?:liked|preferred)\\s+(?:it|the\\s+(?:old|last|previous)\\s+(?:one|version|list)|how\\s+it\\s+was)(?:\\s+(?:better|more))?(?:\\s+before)?|(?:it|that)\\s+was\\s+better(?:\\s+before)?)$")) return @[[self edit:YTMUEditUndo songs:nil]];
    if (Is(c, @"^redo(?:\\s+that)?$")) return @[[self edit:YTMUEditRedo songs:nil]];

    NSString *order = [self orderIn:c];
    if (order) { e = [self edit:YTMUEditOrder songs:nil]; e.order = order; return @[e]; }

    // "Less rap", "too much Drake": fewer of them, not none. How the list feels ("less sad") isn't about songs.
    if ((m = First(@"^(?:(?:a\\s+(?:bit|little)\\s+|way\\s+|much\\s+|make\\s+it\\s+)?(?:less|fewer)|not\\s+(?:so|as|too|that)\\s+(?:much|many)|(?:there(?:'s|\\s+is|\\s+are)\\s+|it(?:'s|\\s+has)\\s+)?(?:way\\s+|far\\s+|a\\s+(?:bit|little)\\s+)?too\\s+(?:much|many))\\s+(.+)$", c))) {
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        for (NSString *k in @[@"genres", @"styles", @"languages", @"artists", @"vocals", @"explicit"]) if (p.like[k] && !p.others) {
            p.half = YES;
            return @[[self edit:YTMUEditSwap songs:p]];
        }
        return nil;
    }

    // Two songs change places.
    if ((m = First(@"^(?:swap|switch|trade|exchange|flip)\\s+(?:(?:the\\s+)?(?:places?|positions?|spots?)\\s+(?:of|for|between)\\s+)?(.+?)\\s+(?:and|with|for|&)\\s+(.+?)(?:\\s+around)?$", c))) {
        YTMUSongPick *a = [self pick:Part(m, 1, c)], *b = Is(Part(m, 2, c), VERBS @"\\b") ? nil : [self pick:Part(m, 2, c)];
        if (a.places.count == 1 && b.places.count == 1 && !a.like && !b.like && ![a.places isEqualToIndexSet:b.places]) {
            YTMUSongPick *both = [YTMUSongPick new];
            both.any = @[a, b];
            both.words = [NSString stringWithFormat:@"%@ and %@", a.words, b.words];
            return @[[self edit:YTMUEditTrade songs:both]];
        }
    }

    // "Start with", "end with" a song of the list.
    if ((m = First(@"^(?:(start|open|begin|kick\\s+(?:it\\s+)?off)|end|finish|close|wrap)(?:\\s+(?:it|things|this|the\\s+(?:list|playlist|mix)))?(?:\\s+(?:out|off|up))?\\s+(?:with|on)\\s+(.+)$", c))) {
        NSString *what = Part(m, 2, c);
        NSInteger to = Part(m, 1, c) ? 0 : YTMUEditEnd;
        YTMUSongPick *p = Is(what, @"^(?:something|some|a|an|\\d+\\s+\\S+\\s+songs)\\b") ? nil : [self pick:what];
        if (p && (p.places || p.most || Is(what, @"\\b(?:ones?|songs?|tracks?)$"))) { e = [self edit:YTMUEditMove songs:p]; e.to = to; return @[e]; }
        return nil;
    }

    // "Put the Tamil ones together".
    if ((m = First(@"^(?:move|put|place|bring|push|keep|have|play|group|i\\s+want|want)\\s+(.+?)\\s+(?:together|next\\s+to\\s+each\\s+other|side\\s+by\\s+side|back\\s+to\\s+back)$", c))) {
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        if (p) return @[[self edit:YTMUEditGather songs:p]];
    }
    // "Make Pulse the opener".
    if ((m = First(@"^(?:make|have|use|let)\\s+(.+?)\\s+(?:be\\s+|as\\s+)?(?:the\\s+)?(?:(opener|opening(?:\\s+(?:one|song|track))?|first(?:\\s+(?:one|song|track))?|intro)|closer|closing(?:\\s+(?:one|song|track))?|last(?:\\s+(?:one|song|track))?|outro)$", c))) {
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        if (p.places.count) { e = [self edit:YTMUEditMove songs:p]; e.to = Part(m, 2, c) ? 0 : YTMUEditEnd; return @[e]; }
    }
    // "No more slow songs": others for them. A kind ("no more rap") is about the whole list, and what comes later.
    if ((m = First(@"^no\\s+(?:more\\s+)?(\\S.*\\s" SONGS @")$", whole))) {
        YTMUSongPick *p = [self pick:Part(m, 1, whole)];
        BOOL kind = NO;
        for (NSString *k in @[@"genres", @"styles", @"languages", @"artists", @"vocals", @"explicit", @"year_from", @"year_to", @"new", @"known"]) if (p.like[k]) kind = YES;
        if (p && (p.like || p.most) && !kind) return @[[self edit:YTMUEditSwap songs:p]];
        return nil;
    }
    // "One more Tamil song", "2 more by Drake".
    if ((m = First(@"^((?:one|\\d{1,2}|a\\s+few|a\\s+couple(?:\\s+of)?)\\s+more\\s+\\S.*)$", c)) && !Is(c, @"\\bmore\\s+" SONGS @"$")) {
        YTMUListEdit *added = [self adding:Part(m, 1, c) place:e];
        if (added) return @[added];
        e = [YTMUListEdit new];
    }
    // "Something else for number 6", "find me a calmer one for the 3rd".
    if ((m = First(@"^(?:(?:get|give|find|pick|show|choose)\\s+(?:me\\s+)?)?((?:something|anything|another|an?)\\b.*?)\\s+(?:for|as|in\\s+place\\s+of)\\s+(.+)$", c))) {
        YTMUSongPick *p = [self byPlace:Bare(Part(m, 2, c))];
        if (p.places.count) {
            e = [self edit:YTMUEditSwap songs:p];
            return [self read:Part(m, 1, c) as:e counted:NO] ? @[e] : nil;
        }
    }

    NSString *left = nil;
    // New songs with a place: "put something chill between 5 and 6", "add 2 rap songs at the start".
    if ((m = First(@"^(?:add|include|insert|(?:throw|put|mix|sprinkle|slip|squeeze|work|add|drop|chuck|toss|sneak|pop)\\s+in)\\s+(.+)$", c)) ||
        (m = First(@"^(?:put|place|play|stick|have|need|want|i\\s+(?:need|want)|give\\s+me|get\\s+me|find\\s+me)\\s+((?:something|some|an?|another|one\\s+more|(?:\\d{1,2}|a\\s+few|a\\s+couple(?:\\s+of)?|several)\\s+(?:more\\b|\\S.*\\b(?:songs|ones|tracks)\\b)).*)$", c))) {
        NSString *what = Part(m, 1, c);
        if (!Is(what, @"\\binstead\\b")) {
            left = [self takePlace:what into:e bare:NO];
            YTMUSongPick *before = self.last;
            YTMUListEdit *added = [self adding:left ?: what place:e];
            if (added) { self.last = before; self.unsure = NO; return @[added]; }
            if (Is(c, @"^(?:add|include|insert)\\b")) return nil;
            e = [YTMUListEdit new];
        }
    }

    // Songs of the list go somewhere else in it.
    if ((m = First(@"^(?:move|put|place|bring|shift|push|drag|bump|pull|send|stick|have|play|slide|i\\s+want|want)\\s+(.+)$", c)) ||
        (m = First(@"^(.+\\s+(?:first|last|next))$", c)) || (m = First(@"^(.+\\s+(?:should|must|has\\s+to|needs?\\s+to|can|could)\\s+(?:be|go|come|play)\\s+.+)$", c))) {
        NSString *what = Part(m, 1, c);
        if ((m = First(@"^(.+?)\\s+(?:together|next\\s+to\\s+each\\s+other|side\\s+by\\s+side|back\\s+to\\s+back)$", what))) {
            YTMUSongPick *p = [self pick:Part(m, 1, what)];
            if (p) return @[[self edit:YTMUEditGather songs:p]];
        }
        YTMUSongPick *last = self.last;
        left = [self takePlace:what into:e bare:YES];
        self.last = last;
        YTMUSongPick *p = left ? [self pick:left] : nil;
        if (p) { self.last = p; self.unsure = NO; e.act = YTMUEditMove; e.songs = p; return @[e]; }
        e = [YTMUListEdit new];
    }

    // Which ones stay.
    if ((m = First(@"^(?:(?:only|just)\\s+(?:keep|leave)|(?:keep|leave)\\s+(?:only|just))\\s+(.+)$", Without(whole, @"^(?:(?:please|now|ok|then|and|but|can\\s+you|could\\s+you)\\b[\\s,]*)+")))) {
        YTMUSongPick *p = [self pick:Part(m, 1, m.numberOfRanges ? Without(whole, @"^(?:(?:please|now|ok|then|and|but|can\\s+you|could\\s+you)\\b[\\s,]*)+") : whole)];
        return p ? @[[self edit:YTMUEditRemove songs:[self othersOf:p words:[NSString stringWithFormat:@"everything but %@", p.words]]]] : nil;
    }
    if ((m = First(@"^(?:unlock|unpin|unfreeze|release)\\s+(.+)$", c))) {
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        return p ? @[[self edit:YTMUEditUnlock songs:p]] : nil;
    }
    if ((m = First(@"^(?:keep|leave|save|hold\\s+on\\s+to|lock(?:\\s+in)?|pin|freeze|(?:don'?t|do\\s+not|never)\\s+(?:touch|change|remove|swap|move|replace|delete|skip|lose))\\s+(.+)$", c)) || (m = First(@"^i\\s+(?:really\\s+)?(?:love|like)\\s+((?:this|that|it|the|number|song|\\d).*)$", c))) {
        YTMUSongPick *p = [self pick:Without(Part(m, 1, c), @"^my\\s+(?:faves?|favs?|favou?rites?)\\s*[,:]?\\s+(?=(?:(?:songs?|numbers?)\\s+|#)?\\d)")];
        return p ? @[[self edit:YTMUEditLock songs:p]] : nil;
    }

    // Others in their place.
    if ((m = First(@"^(?:give\\s+me\\s+|find\\s+(?:me\\s+)?|put\\s+|play\\s+|i\\s+want\\s+)?(.+?)\\s+instead\\s+of\\s+(.+)$", c)) || (m = First(@"^instead\\s+of\\s+()(.+?)\\s+(?:give\\s+me|put|play|use|i\\s+want|find)\\s+(.+)$", c))) {
        NSString *what = m.numberOfRanges > 3 ? Part(m, 3, c) : Part(m, 1, c);
        YTMUSongPick *p = [self pick:Part(m, 2, c)];
        if (p) { e = [self edit:YTMUEditSwap songs:p]; return [self read:what as:e counted:NO] ? @[e] : nil; }
    }
    if ((m = First(@"^(?:swap(?:\\s+out)?|replace|change(?:\\s+(?:up|out))?|switch(?:\\s+(?:out|up))?|sub(?:\\s+out)?|exchange|regenerate|refresh|re-?roll|redo|remake|re-?make)\\s+(.+)$", c))) {
        NSString *what = Part(m, 1, c);
        for (NSTextCheckingResult *cut in [Expression(@"\\s+(?:with|for|to|into|by)\\s+") matchesInString:what options:0 range:NSMakeRange(0, what.length)]) {
            NSString *a = [what substringToIndex:cut.range.location], *b = [what substringFromIndex:NSMaxRange(cut.range)];
            if (Is(a, @"\\d(?:st|nd|rd|th)?$") && Is(b, @"^(?:the\\s+|number\\s+)?\\d{1,3}(?:st|nd|rd|th)?$") && Is(what, @"\\bto\\b")) continue; // "songs 3 to 5"
            if (Is(a, @"^(?:it|this|the\\s+(?:list|playlist|whole\\s+\\w+)|everything)$") && !self.last && !(self.earlier && Is(c, @"^(?:swap|replace|switch|sub|exchange)\\b"))) return nil; // "change it to 90s"
            YTMUSongPick *p = [self pick:a];
            if (!p) continue;
            e = [self edit:YTMUEditSwap songs:p];
            if ([self read:b as:e counted:NO]) return @[e];
        }
        YTMUSongPick *p = [self pick:what];
        return p ? @[[self edit:YTMUEditSwap songs:p]] : nil;
    }
    if ((self.last ?: self.earlier) && Is(c, @"^(?:give\\s+me\\s+|find\\s+(?:me\\s+)?|i\\s+want\\s+)?(?:something|anything|another(?:\\s+(?:one|song))?)(?:\\s+(?:else|different|better))?(?:\\s+instead)?$")) {
        return @[[self edit:YTMUEditSwap songs:self.last ?: self.earlier]];
    }

    // Out.
    if ((m = First(@"^(?:remove|delete|drop|cut(?:\\s+out)?|ditch|lose|scrap|skip|bin|trash|toss(?:\\s+out)?|erase|get\\s+rid\\s+of|(?:take|throw|kick|leave|get)\\s+(?:out|away|off))\\s+(.+)$", c)) ||
        (m = First(@"^(?:take|throw|kick|get|cut|leave)\\s+(.+?)\\s+(?:out|away|off)(?:\\s+(?:of\\s+)?(?:here|" LIST @"))?$", c))) {
        if (Is(Part(m, 1, c), @"^(?:\\d{1,3}|a\\s+(?:couple|few)(?:\\s+of)?|some)\\s+(?:songs|tracks|tunes)$")) return nil; // how many, not which
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        return p ? @[[self edit:YTMUEditRemove songs:p]] : nil;
    }
    // Only said not to be liked: out, unless the next words say what to do with it.
    if ((m = First(@"^(?:i\\s+(?:really\\s+)?(?:don'?t|do\\s+not|didn'?t)\\s+(?:really\\s+)?(?:like|love|want|need)|i\\s+(?:really\\s+)?(?:hate|dislike|can'?t\\s+stand)|(?:i'?m\\s+)?(?:not\\s+(?:really\\s+)?feeling|(?:so\\s+)?(?:sick|tired|bored)\\s+of)|not)\\s+(.+?)(?:\\s+(?:anymore|at\\s+all|tbh))?$", c)) ||
        (m = First(@"^(.+?)(?:\\s+(?:is|are|was|sounds?)|'s)\\s+(?:(?:so|such|a|really|kinda|kind\\s+of|pretty|just|too)\\s+)*(?:trash|garbage|rubbish|bad|awful|terrible|horrible|boring|annoying|ass|mid|wack|overplayed|cringe|not\\s+(?:it|good|great)|skip)$", c))) {
        YTMUSongPick *p = [self pick:Part(m, 1, c)];
        if (p && (p.places.count || p.places || Is(Part(m, 1, c), SONGS @"$"))) {
            e = [self edit:YTMUEditRemove songs:p];
            self.unsure = YES;
            return @[e];
        }
        return nil;
    }
    return [self shifted:c];
}

// "Make the second half calmer", "more energy in the first half", "the start is too slow".
- (NSArray<YTMUListEdit *> *)shifted:(NSString *)c {
    NSInteger energy = 0, valence = 0;
    NSTextCheckingResult *m = First(@"^(.+?)\\s+(?:in|for|at|on|to|towards?|during|near)\\s+(.+)$", c);
    NSString *how = Part(m, 1, c), *where = Part(m, 2, c);
    if (!m || ![YTMUListEdits shiftIn:how energy:&energy valence:&valence]) {
        m = First(@"^(?:(?:make|have|keep|let|i\\s+want|want)\\s+)?(.+?)\\s+(?:(?:should|could|can|must|needs?\\s+to|has\\s+to|to)\\s+be\\s+|(?:be|is|are|needs?|feels?|sounds?|gets?|has)\\s+)?((?:(?:a\\s+(?:bit|little|lot)|much|way|slightly|even|more|less|too|so|not\\s+enough)\\b.*)|\\S+)$", c);
        where = Part(m, 1, c);
        if (!m || ![YTMUListEdits shiftIn:Part(m, 2, c) energy:&energy valence:&valence]) return nil;
    }
    where = Bare(where);
    YTMUSongPick *p = Is(where, @"^(?:this|it|that|they)$") ? nil : [self byPlace:where] ?: [self byName:where loose:NO];
    if (!p.places.count) return nil;
    YTMUListEdit *e = [self edit:YTMUEditSwap songs:p];
    e.energy = energy;
    e.valence = valence;
    return @[e];
}

- (NSString *)orderIn:(NSString *)c {
    if (Is(c, @"^(?:shuffle|reshuffle|randomi[sz]e|scramble)\\b|^mix\\s+(?:it|them|things|" LIST @"|the\\s+(?:songs|order))\\s+up\\b|^mix\\s+up\\s+(?:the\\s+)?(?:order|songs|list|playlist)\\b|\\brandom\\s+order\\b")) return @"shuffle";
    if (Is(c, @"^(?:reverse|flip)(?:\\s+(?:it|them|the\\s+(?:order|songs)|" LIST @"|everything)(?:\\s+(?:around|over))?)?$|^turn\\s+(?:it|" LIST @")\\s+(?:around|upside\\s+down)$|\\bbackwards$")) return @"reverse";
    if (Is(c, @"\\bby\\s+(?:the\\s+)?(?:artist|singer|band)s?\\b|\\bsame\\s+artists?\\s+together\\b") && Is(c, @"^(?:group|sort|order|arrange|organi[sz]e|put|keep)\\b")) return @"artist";
    if (Is(c, @"\\b(?:flow|transition|mix|blend)s?\\s+(?:\\w+\\s+)?(?:better|nicely|smooth(?:er|ly)?|well)\\b|^(?:make\\s+it\\s+)?smoother$|\\b(?:best|better|good|right)\\s+order\\b|^(?:fix|change|redo)\\s+(?:up\\s+)?the\\s+order$|\\border\\b.*\\b(?:for|to)\\s+mix|^(?:sort|order|arrange|organi[sz]e)\\s+(?:it|them|" LIST @"|the\\s+songs)$")) return @"flow";
    // "It should get faster as it goes".
    NSTextCheckingResult *grows = First(@"\\b(?:gets?|getting|goes|going|go|grows?|becomes?|starts?\\s+getting)\\s+(?:slowly\\s+|gradually\\s+|steadily\\s+|more\\s+and\\s+)?(?:(faster|quicker)|(slower)|(louder|harder|wilder|crazier|heavier|livelier|more\\s+(?:energetic|intense|hype|upbeat))|(?:calmer|softer|chiller|quieter|more\\s+(?:chill|calm|relaxed|mellow)))\\s+"
                                        @"(?:and\\s+\\S+\\s+)?(?:as\\s+(?:it|we|i|you|time)\\s+(?:goes?|plays?|progress\\w*)(?:\\s+(?:on|along))?|over\\s+time|toward?s?\\s+the\\s+end|(?:song\\s+)?by\\s+song|each\\s+song|with\\s+(?:each|every)\\s+song)$", c);
    if (grows) return Part(grows, 1, c) ? @"slow" : Part(grows, 2, c) ? @"fast" : Part(grows, 3, c) ? @"calm" : @"wild";
    BOOL sorting = Is(c, @"^(?:sort|order|arrange|rank|organi[sz]e|line\\s+up|list|put\\s+(?:it|them|the\\s+songs|" LIST @")\\s+in)\\b");
    static NSArray<NSArray<NSString *> *> *kinds;
    static dispatch_once_t once;
    // What comes first, the words for it, and the words for "by" it.
    dispatch_once(&once, ^{ kinds = @[
        @[@"slow", @"slow(?:est|er)?", @"tempo|bpm|speed"], @[@"fast", @"fast(?:est|er)?|quick(?:est)?", @""],
        @[@"calm", @"calm(?:est)?|chill(?:est)?|soft(?:est)?|relax\\w+|mellow(?:est)?|quiet(?:est)?|low\\s+energy|least\\s+energy", @"energy|intensity"],
        @[@"wild", @"wild(?:est)?|craz(?:y|iest)|loud(?:est)?|hype(?:st)?|energetic|high\\s+energy|most\\s+(?:energy|energetic|intense|upbeat)|hard(?:est)?|intense", @""],
        @[@"sad", @"sad(?:dest)?|dark(?:est)?", @"mood"], @[@"happy", @"happ(?:y|iest)|bright(?:est)?", @""],
        @[@"old", @"old(?:est)?|earliest", @"(?:release\\s+)?(?:year|date|age|decade|release)"], @[@"new", @"new(?:est)?|latest|most\\s+recent", @""],
        @[@"title", @"a", @"title|name|alphabet\\w*"], @[@"long", @"long(?:est)?", @""], @[@"short", @"short(?:est)?", @"length|duration"],
        @[@"known", @"(?:most\\s+)?(?:popular|famous|known)|biggest", @"popularity"], @[@"hidden", @"least\\s+(?:popular|known|famous)|underrated", @""]]; });
    for (NSArray<NSString *> *k in kinds)
        if (Is(c, [NSString stringWithFormat:@"^(?:.*\\b(?:from|with|in|by|,)\\s*|(?:sort|order|arrange|rank|organi[sz]e)\\s+(?:it\\s+|them\\s+)?)?(?:the\\s+)?(?:%@)(?:\\s+%@)?\\s+(?:to\\s+(?:the\\s+)?\\S+|first)(?:\\s+%@)?$", k[1], SONGS, SONGS]) &&
            !Is(c, @"\\bstart\\w*\\b|\\bbegin\\b")) return k[0];
    if (sorting && Is(c, @"\\balphabetical(?:ly)?\\b")) return @"title";
    if (sorting) for (NSArray<NSString *> *k in kinds) if (k[2].length && Is(c, [NSString stringWithFormat:@"\\bby\\s+(?:the\\s+|their\\s+)?(?:%@)\\b", k[2]])) return k[0];
    return nil;
}
@end

@implementation YTMUListEdits

+ (BOOL)shiftIn:(NSString *)phrase energy:(NSInteger *)energy valence:(NSInteger *)valence {
    static NSString *const kUp = @"\\b(?:(?:too|so)\\s+(?:slow|boring|calm|chill|sleepy|mellow|soft|quiet|laid\\s+back|low)|(?:more|not\\s+enough)\\s+(?:energy|energetic|upbeat|hype|intense|danceable|lively|powerful)|less\\s+(?:chill|slow|calm|mellow|boring|sleepy|soft)|"
        @"faster|livelier|louder|harder|wilder|crazier|heavier|peppier|punchier|(?:turn|pick|amp|speed|spice|hype|pump)\\s+(?:it|things|this)\\s+up|pick\\s+up\\s+the\\s+pace|pump\\s+it)\\b";
    static NSString *const kDown = @"\\b(?:(?:too|so)\\s+(?:fast|intense|loud|hyped?|wild|crazy|aggressive|energetic|hard|heavy)|too\\s+much(?:\\s+energy)?$|calmer|slower|chiller|softer|mellower|quieter|gentler|more\\s+(?:relax(?:ed|ing)|chill|calm|mellow|laid\\s+back|soothing|gentle)|"
        @"less\\s+(?:energetic|energy|intense|upbeat|hype|loud|crazy|aggressive|wild)|(?:tone|turn|slow|calm)\\s+(?:it|this|things)\\s+down|chill\\s+(?:it|this)\\s+out)\\b";
    static NSString *const kBright = @"\\b(?:happier|brighter|more\\s+(?:positive|cheerful|happy|uplifting|joyful|fun)|less\\s+(?:sad|depressing|dark|moody|gloomy)|too\\s+(?:sad|depressing|dark|gloomy|moody|emotional)|cheer\\s+(?:it|this)\\s+up)\\b";
    static NSString *const kDark = @"\\b(?:sadder|moodier|darker|gloomier|more\\s+(?:emotional|melanchol\\w+|sad|moody|heartbreak\\w*)|too\\s+(?:happy|cheerful|cheesy)|less\\s+(?:happy|cheerful|cheesy))\\b";
    NSInteger e = Is(phrase, kUp) ? 1 : Is(phrase, kDown) ? -1 : 0, v = Is(phrase, kBright) ? 1 : Is(phrase, kDark) ? -1 : 0;
    if (energy) *energy = e;
    if (valence) *valence = v;
    return e || v;
}

// One instruction each: cut where a new one starts, so "3, 5 and 7" stays whole.
+ (NSArray<NSString *> *)clausesOf:(NSString *)text {
    static NSString *const kCut = @"\\s*(?:[;.!?]+(?=\\s|$)|,|\\b(?:and|but|then|also|plus)\\b)(?:\\s*(?:,|\\b(?:and|but|then|also)\\b))*\\s+(?=" FILLER @"*(?:" VERBS @"\\b|something\\s+(?:else|different)|another\\s+(?:one|song)\\b|(?:i|i'm|it's|nah|no|not)\\b|the\\s+rest\\b))"
                                  @"|(?<!don't)(?<!dont)(?<!not)(?<!never)\\s+(?=(?:get\\s+rid\\s+of|(?:swap|change|replace|remove|skip|delete)\\s+(?:it|that)\\b))";
    NSString *cut = [Expression(kCut) stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"\n"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *c in [cut componentsSeparatedByString:@"\n"]) if (Trimmed(c).length) [out addObject:Trimmed(c)];
    return out;
}

+ (NSArray<YTMUListEdit *> *)editsIn:(NSString *)text titles:(NSArray<NSString *> *)titles here:(NSInteger)here last:(NSIndexSet *)last
                                wish:(NSDictionary *(^)(NSString *))wish rest:(NSString **)rest {
    YTMUEditReader *r = [YTMUEditReader new];
    NSMutableArray *names = [NSMutableArray array], *artists = [NSMutableArray array];
    for (NSString *t in titles) {
        NSRange dash = [t rangeOfString:@" — " options:NSBackwardsSearch];
        NSString *name = dash.location == NSNotFound ? t : [t substringToIndex:dash.location];
        NSString *plain = Without(name, @"\\s*[(\\[].*$");
        [names addObject:[YTMUArtistNames normalized:plain.length ? plain : name] ?: @""];
        [artists addObject:dash.location == NSNotFound ? @"" : [YTMUArtistNames normalized:[t substringFromIndex:NSMaxRange(dash)]] ?: @""];
    }
    r.names = names; r.artists = artists; r.here = here; r.wish = wish;
    if (last.count) {
        r.earlier = [YTMUSongPick new];
        r.earlier.places = last;
        r.earlier.words = last.count == 1 ? @"that song" : @"those songs";
    }
    NSString *t = [YTMURequestParts digitized:[[text ?: @"" stringByReplacingOccurrencesOfString:@"’" withString:@"'"] lowercaseString]];

    NSMutableArray<YTMUListEdit *> *out = [NSMutableArray array];
    NSMutableArray<NSString *> *left = [NSMutableArray array];
    NSArray<NSString *> *clauses = [self clausesOf:Trimmed(t)];
    for (NSUInteger n = 0; n < clauses.count; n++) {
        NSString *clause = clauses[n];
        YTMUListEdit *disliked = r.unsure ? out.lastObject : nil;
        YTMUSongPick *about = r.last;
        NSArray<YTMUListEdit *> *found = [r read:clause];
        if (!found.count) { [left addObject:clause]; continue; }
        // "I'm not feeling the last one, change it": one change, not two.
        if (disliked && found.firstObject.songs == about) [out removeObject:disliked];
        [out addObjectsFromArray:found];
        YTMUListEdit *back = found.firstObject;
        if (back.act == YTMUEditUndo || back.act == YTMUEditRedo) {
            // "Undo that and make it 90s": the rest is about the list as it was.
            back.then = [[clauses subarrayWithRange:NSMakeRange(n + 1, clauses.count - n - 1)] componentsJoinedByString:@", "];
            break;
        }
    }
    // "Keep the first 5 and change the rest", "redo it all but keep 1 and 2": what stays only says which ones change.
    for (YTMUListEdit *keep in [out copy]) {
        if (keep.act != YTMUEditLock) continue;
        for (YTMUListEdit *e in out) {
            if (e.act != YTMUEditSwap && e.act != YTMUEditRemove) continue;
            BOOL all = e.songs.places.count == titles.count && !e.songs.any;
            if (all) e.songs = [r othersOf:keep.songs words:@"the rest"];
            if (all || (e.songs.others && e.songs.any.firstObject == keep.songs) || keep.songs.places.count == titles.count) { [out removeObject:keep]; break; }
        }
    }
    if (rest) *rest = [left componentsJoinedByString:@", "];
    return out;
}
@end
