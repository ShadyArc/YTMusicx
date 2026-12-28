#import "YTMURules.h"
#import "YTMUAIClient.h"
#import "YTMUListenLog.h"
#import "YTMUSongChecks.h"
#import "YTMUSongFixes.h"
#import "YTMUSongLanguage.h"
#import "YTMUTaste.h"
#import "YTMUTextMatching.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

static const double kRuleLean = 0.25;

@interface YTMURule ()
@property (nonatomic, copy, readwrite) NSString *text;
@property (nonatomic, readwrite) BOOL on;
@property (nonatomic, copy) NSString *when;        // only for requests that say this
@property (nonatomic) NSInteger leaning;           // 1 more of it, -1 less, 0 always
@property (nonatomic, strong) YTMUVibeQuery *read; // as a request would have it
@property (nonatomic) BOOL byAI;                   // the phone can't read it by itself
@end
@implementation YTMURule
@end

@interface YTMUOwnWord ()
@property (nonatomic, copy, readwrite) NSString *word, *meaning;
@end
@implementation YTMUOwnWord
@end

@interface YTMURules ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (nonatomic, strong) NSMutableArray<YTMURule *> *all;
@property (nonatomic, strong) NSMutableArray<YTMUOwnWord *> *own;
@end

static NSString *Norm(NSString *s) { return [YTMUVibeInterpreter normalizedName:s ?: @""] ?: @""; }

static NSString *Bare(NSString *s) {
    return Squash([s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n.,!?;:\"'“”‘’"]]);
}

static NSString *Tidied(NSString *s) {
    NSString *b = Bare(s);
    return b.length ? [[b substringToIndex:1].uppercaseString stringByAppendingString:[b substringFromIndex:1]] : @"";
}

@implementation YTMURules

+ (instancetype)shared { return [[YTMUAccount shared].place personal:self]; }

- (instancetype)initWithPlace:(YTMUAccountPlace *)place {
    if ((self = [super init])) {
        _place = place;
        [self load];
    }
    return self;
}

- (YTMUUsual *)usual { return [self.place personal:[YTMUUsual class]]; }

#pragma mark - Kept

- (NSString *)path { return [self.place pathFor:@"rules.json"]; }

- (void)load {
    _all = [NSMutableArray array];
    _own = [NSMutableArray array];
    NSString *path = [self path];
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:[NSDictionary class]]) return;
    for (NSDictionary *d in [json[@"rules"] isKindOfClass:[NSArray class]] ? json[@"rules"] : @[]) {
        if (![d isKindOfClass:[NSDictionary class]] || ![d[@"text"] isKindOfClass:[NSString class]]) continue;
        YTMURule *r = [d[@"read"] isKindOfClass:[NSDictionary class]] ? [YTMURules ruleFrom:d[@"text"] read:[YTMUVibeQuery queryWithDictionary:d[@"read"]]] : [YTMURules read:d[@"text"]];
        if (!r) continue;
        r.on = ![d[@"on"] isKindOfClass:[NSNumber class]] || [d[@"on"] boolValue];
        [_all addObject:r];
    }
    for (NSDictionary *d in [json[@"words"] isKindOfClass:[NSArray class]] ? json[@"words"] : @[]) {
        if (![d isKindOfClass:[NSDictionary class]] || ![d[@"word"] isKindOfClass:[NSString class]] || ![d[@"means"] isKindOfClass:[NSString class]]) continue;
        YTMUOwnWord *w = [YTMUOwnWord new];
        w.word = d[@"word"]; w.meaning = d[@"means"];
        if (Norm(w.word).length && w.meaning.length) [_own addObject:w];
    }
}

- (void)save {
    NSString *path = [self path];
    if (!path) return; // signed out
    NSMutableArray *rules = [NSMutableArray array], *words = [NSMutableArray array];
    for (YTMURule *r in self.all) {
        NSMutableDictionary *d = [@{@"text": r.text, @"on": @(r.on)} mutableCopy];
        if (r.byAI) d[@"read"] = [r.read dictionaryValue];
        [rules addObject:d];
    }
    for (YTMUOwnWord *w in self.own) [words addObject:@{@"word": w.word, @"means": w.meaning}];
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"rules": rules, @"words": words} options:0 error:nil];
    [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

#pragma mark - Reading a rule

// "Keep it clean when I say family": what it's about, and the word it waits for.
static NSString *WithoutCondition(NSString *text, NSString **when) {
    NSString *ask = @"(?:i\\s+(?:say|ask\\s+for|type|want|mention|write)|it'?s\\s+(?:for\\s+)?|it\\s+is\\s+(?:for\\s+)?|it\\s+says|the\\s+request\\s+(?:says|has)|i'?m\\s+(?:at\\s+|in\\s+)?)";
    NSString *lists = @"(?:playlists?|mix(?:es)?|lists?|requests?)";
    NSArray *ways = @[ // pattern, group of the word
        @[[NSString stringWithFormat:@"^(?:when(?:ever)?|if|every\\s+time|any\\s?time)\\s+%@\\s*(.+?)\\s*(?:,|:|\\bthen\\b)\\s*", ask], @1],
        @[[NSString stringWithFormat:@"^(?:when(?:ever)?|if)\\s+%@\\s*(\\S+(?:\\s+(?:songs?|music|%@))?)\\s+", ask, lists], @1],
        @[[NSString stringWithFormat:@"^(?:for|in)\\s+(?:my\\s+|the\\s+)?(.+?)\\s+%@\\s*,?\\s+", lists], @1],
        @[[NSString stringWithFormat:@"[\\s,]+(?:when(?:ever)?|if|every\\s+time|any\\s?time)\\s+%@\\s*(.+)$", ask], @1],
        @[[NSString stringWithFormat:@"[\\s,]+(?:for|in|on)\\s+(?:my\\s+|the\\s+)?(\\S+(?:\\s+\\S+)?)\\s+%@$", lists], @1],
        @[@"[\\s,]+((?:in\\s+the\\s+(?:mornings?|afternoons?|evenings?)|(?:late\\s+)?at\\s+night|during\\s+the\\s+day))$", @1]];
    for (NSArray *w in ways) {
        NSTextCheckingResult *m = FirstMatch(w[0], text);
        if (!m) continue;
        NSString *word = Bare(Group(m, [w[1] unsignedIntegerValue], text));
        NSString *left = Bare([text stringByReplacingCharactersInRange:m.range withString:@" "]);
        // "No songs in long mixes" with nothing else to it, "in every playlist".
        if (!word.length || Matches(word, @"^(?:every|all|any|each|my|new)(?:\\s+new)?$")) return left;
        *when = [word stringByReplacingOccurrencesOfString:@"\\s+(?:songs?|music|playlists?|mix(?:es)?)$" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, word.length)];
        return left;
    }
    return text;
}

// Whether there's something in it a song or a list can be held to.
static BOOL SaysMusic(YTMUVibeQuery *q) {
    return q.artists.count || q.genres.count || q.styles.count || q.languages.count || q.versions.count || q.themes.count || q.yearFrom || q.yearTo
        || ![q.vocals isEqualToString:@"any"] || q.energy >= 0 || q.valence >= 0 || q.popularity.length;
}

static BOOL RulesOut(YTMUVibeQuery *q) {
    return q.excludeArtists.count || q.excludeGenres.count || q.excludeLanguages.count || q.excludeTerms.count || !q.allowExplicit || q.minValence >= 0 || q.maxEnergy >= 0
        || q.maxSeconds || q.minSeconds || q.perArtist || q.startKnown || q.minTempo || q.maxTempo;
}

+ (YTMURule *)ruleFrom:(NSString *)text read:(YTMUVibeQuery *)ready {
    YTMURule *r = [YTMURule new];
    r.text = Tidied(text); r.on = YES;
    NSString *when = nil, *bare = Bare([Bare(text) stringByReplacingOccurrencesOfString:@"’" withString:@"'"]);
    bare = WithoutCondition(bare, &when);
    r.when = when;
    bare = Bare([bare stringByReplacingOccurrencesOfString:@"^(?:please|always|remember(?:\\s+(?:to|that))?|from\\s+now\\s+on|make\\s+sure(?:\\s+(?:that|to))?|i\\s+(?:always\\s+)?(?:want|like)|in\\s+every\\s+playlist|and|to|,|\\s)+\\s+" withString:@""
                                                   options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, bare.length)]);
    // "Never play" is "no" to a request.
    bare = [bare stringByReplacingOccurrencesOfString:@"^never\\s+(?:ever\\s+)?(?:play|add|use|include|pick|give\\s+me|put\\s+in)\\s+(?:me\\s+|any\\s+)?" withString:@"no " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, bare.length)];
    NSTextCheckingResult *lean = FirstMatch(@"^(?!(?:mostly|mainly)\\s+(?:the\\s+)?(?:beats?|instrumentals?)\\b)(?:(more|mostly|mainly|prefer(?:ably)?|rather|favou?r|lean\\s+(?:towards?|to)|a\\s+bit\\s+more|some\\s+more)|(less|fewer|not\\s+(?:so|too)\\s+(?:much|many)|a\\s+bit\\s+less))\\s+", bare);
    if (lean) {
        r.leaning = Group(lean, 1, bare) ? 1 : -1;
        bare = [bare substringFromIndex:NSMaxRange(lean.range)];
        // Less singing is more of what's mostly beat.
        if (r.leaning < 0 && Matches(bare, @"^(?:the\\s+)?(?:singing|words|lyrics|vocals)$")) { r.leaning = 1; bare = @"mostly beat"; }
    }
    if (ready) { r.read = ready; r.byAI = YES; return r; }
    if (!bare.length) return nil;
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:bare sources:YTMULibrarySourceBoth];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    q.excludeTerms = [YTMUTaste checkable:q.excludeTerms];
    r.read = q;
    return r;
}

// nil when it says nothing Musicx can follow.
+ (YTMURule *)read:(NSString *)words {
    YTMURule *r = [self ruleFrom:words read:nil];
    if (!r) return nil;
    YTMUVibeQuery *q = r.read;
    if (r.leaning) return q.genres.count || q.languages.count || q.artists.count || q.styles.count || ![q.vocals isEqualToString:@"any"] || q.energy >= 0 || q.valence >= 0 ? r : nil;
    // A feel by itself ("make it good") is only a rule when it waits for a word; the kind of music always is.
    BOOL kind = q.artists.count || q.genres.count || q.styles.count || q.languages.count || q.yearFrom || q.yearTo || ![q.vocals isEqualToString:@"any"];
    return RulesOut(q) || kind || (r.when.length && SaysMusic(q)) ? r : nil;
}

+ (NSArray<NSString *> *)ideas {
    return @[@"No remixes or sped-up versions", @"Start with a song I know", @"No songs over 6 minutes", @"More women singing",
             @"At most 2 songs by the same artist", @"Keep it clean when I say family"];
}

- (NSArray<YTMURule *> *)rules { @synchronized (self) { return [self.all copy]; } }

- (NSString *)remember:(NSString *)words {
    NSString *text = Tidied(words);
    if (!text.length) return @"Say what to always remember, like “no songs over 6 minutes”.";
    @synchronized (self) {
        for (YTMURule *r in self.all) if ([Norm(r.text) isEqualToString:Norm(text)]) { r.on = YES; [self save]; return nil; }
    }
    YTMURule *rule = [YTMURules read:text];
    if (!rule && [YTMUAIClient isConfigured]) {
        BOOL ai = NO;
        YTMUVibeQuery *q = [YTMUVibeInterpreter interpret:text sources:YTMULibrarySourceBoth usedAI:&ai];
        if (ai && q && (RulesOut(q) || SaysMusic(q))) rule = [YTMURules ruleFrom:text read:q];
    }
    if (!rule) return [NSString stringWithFormat:@"Musicx can't check “%@” on a song. Try an artist, a kind of music, a language, how long songs may be, or how many by one artist.", text];
    @synchronized (self) {
        [self.all addObject:rule];
        [self save];
    }
    return nil;
}

- (void)set:(YTMURule *)rule on:(BOOL)on { @synchronized (self) { rule.on = on; [self save]; } }
- (void)putBack:(YTMURule *)rule { @synchronized (self) { if (rule && ![self.all containsObject:rule]) { [self.all addObject:rule]; [self save]; } } }
- (void)forget:(YTMURule *)rule { @synchronized (self) { [self.all removeObject:rule]; [self save]; } }

#pragma mark - Their own words

- (NSArray<YTMUOwnWord *> *)words { @synchronized (self) { return [self.own copy]; } }

static NSString *Pattern(NSString *word) {
    NSString *w = [[Escaped(Squash(word)) componentsSeparatedByString:@" "] componentsJoinedByString:@"\\s+"];
    return [NSString stringWithFormat:@"(?<![\\p{L}\\p{M}\\p{N}])%@(?![\\p{L}\\p{M}\\p{N}])", w];
}

- (NSString *)teach:(NSString *)said means:(NSString *)meaning {
    NSString *word = Bare(said).lowercaseString, *means = Bare(meaning);
    NSString *n = Norm(word);
    if (!n.length) return @"Which word should it learn? Say it like “gym means fast songs”.";
    if (n.length < 2 || [n componentsSeparatedByString:@" "].count > 5) return @"Pick a word or a few, like “gym” or “amma songs”.";
    if (Matches(n, @"^(?:(?:songs?|music|playlists?|mix|tracks?|play|make|the|my|a|an|and|or|for|with|no|not|only|from|by|like|new|some|more|less)\\s*)+$"))
        return [NSString stringWithFormat:@"“%@” is in nearly every request. Pick a word only you use that way.", word];
    if (!means.length) return [NSString stringWithFormat:@"What should “%@” mean? Try “fast, 125 to 150 BPM, kuthu”.", word];
    if ([Norm(means) isEqualToString:n]) return [NSString stringWithFormat:@"That says “%@” means “%@”. Say it in other words.", word, word];
    if (![YTMUAIClient isConfigured] && ![self understands:means]) return [NSString stringWithFormat:@"Your phone doesn't understand “%@”. Name a kind of music, an artist, a language, a speed, or one of your playlists.", means];
    @synchronized (self) {
        YTMUOwnWord *w = nil;
        for (YTMUOwnWord *o in self.own) if ([Norm(o.word) isEqualToString:n]) w = o;
        if (!w) { w = [YTMUOwnWord new]; w.word = word; [self.own addObject:w]; }
        w.meaning = means;
        [self save];
    }
    return nil;
}

- (BOOL)understands:(NSString *)meaning {
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:[self meant:meaning] sources:YTMULibrarySourceBoth];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    return q.seeds.count || q.favorites || q.forgotten || q.minutes || q.shares.count || q.stages.count || SaysMusic(q) || RulesOut(q);
}

- (void)forgetWord:(NSString *)word {
    @synchronized (self) {
        for (YTMUOwnWord *w in [self.own copy]) if ([Norm(w.word) isEqualToString:Norm(word)]) [self.own removeObject:w];
        [self save];
    }
}

+ (BOOL)readWord:(NSString **)word means:(NSString **)meaning in:(NSString *)sentence {
    NSString *s = [Squash([sentence stringByReplacingOccurrencesOfString:@"’" withString:@"'"]) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .,!?;:"]];
    s = [s stringByReplacingOccurrencesOfString:@"^(?:(?:please|and|teach\\s+(?:it|you|musicx)|remember|learn|know)\\s+(?:that\\s+)?)+" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    NSString *w = @"[\"“”']?([^\"“”,]{2,40}?)[\"“”']?";
    for (NSString *p in @[[NSString stringWithFormat:@"^(?:when(?:ever)?|if)\\s+i\\s+(?:say|type|write|ask\\s+for)\\s+%@\\s*,?\\s+(?:i\\s+mean|it\\s+means|that\\s+means|i'm\\s+talking\\s+about)\\s+(.+)$", w],
                          [NSString stringWithFormat:@"^(?:by|with)\\s+%@\\s*,?\\s+i\\s+mean\\s+(.+)$", w],
                          [NSString stringWithFormat:@"^%@\\s+(?:means|is\\s+short\\s+for|stands\\s+for|should\\s+mean)\\s+(.+)$", w],
                          @"^[\"“]([^\"“”]{2,40})[\"”]\\s+(?:is|are|=)\\s+(.+)$"]) {
        NSTextCheckingResult *m = FirstMatch(p, s);
        if (!m) continue;
        if (word) *word = Bare(Group(m, 1, s)).lowercaseString;
        if (meaning) *meaning = Bare(Group(m, 2, s));
        return YES;
    }
    return NO;
}

// Longest first: "amma songs" before "amma".
- (NSArray<YTMUOwnWord *> *)wordsByLength {
    return [self.words sortedArrayUsingComparator:^NSComparisonResult(YTMUOwnWord *a, YTMUOwnWord *b) { return a.word.length < b.word.length ? NSOrderedDescending : a.word.length > b.word.length ? NSOrderedAscending : NSOrderedSame; }];
}

- (NSString *)spell:(NSString *)text inPlace:(BOOL)inPlace {
    NSString *out = text ?: @"";
    NSMutableArray<YTMUOwnWord *> *left = [[self wordsByLength] mutableCopy];
    // A meaning may use another of their words: each counts once, so two that mean each other end.
    for (BOOL again = left.count > 0; again;) {
        again = NO;
        for (YTMUOwnWord *w in [left copy]) {
            NSString *p = Pattern(w.word);
            NSTextCheckingResult *m = FirstMatch(p, out);
            if (!m) continue;
            [left removeObject:w];
            NSString *before = [out substringToIndex:m.range.location];
            if (Matches(before, @"\\b(?:no|not|without|never|except|but|nothing|than|don'?t\\s+(?:want|play|add)|like)\\s+(?:any\\s+|the\\s+|my\\s+)*$")) continue;
            if (inPlace) out = [out stringByReplacingCharactersInRange:m.range withString:w.meaning];
            else {
                NSString *gone = [NSString stringWithFormat:@"(?:\\b(?:for|at|in|to)\\s+(?:the\\s+|my\\s+|a\\s+)?|\\b(?:my|the)\\s+)?%@", p];
                // "20 amma songs" is still 20 songs.
                NSString *kind = Group(FirstMatch(@"\\s(?:songs?|music|tracks?|mix|playlist)$", w.word), 0, w.word);
                NSString *rest = Squash([out stringByReplacingCharactersInRange:FirstMatch(gone, out).range withString:kind.length ? kind : @" "]);
                rest = [rest stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,;"]];
                out = rest.length ? [NSString stringWithFormat:@"%@, %@", rest, w.meaning] : w.meaning;
            }
            again = YES;
            break;
        }
    }
    return out;
}

- (NSString *)meant:(NSString *)request { return [self spell:request inPlace:NO]; }
- (NSString *)changed:(NSString *)change { return [self spell:change inPlace:YES]; }

- (YTMUVibeQuery *)interpret:(NSString *)request sources:(NSUInteger)sources usedAI:(BOOL *)usedAI {
    NSString *meant = [self meant:request];
    YTMUVibeQuery *q = [YTMUVibeInterpreter interpret:meant sources:sources usedAI:usedAI];
    if (![meant isEqualToString:request ?: @""]) q.typed = request;
    [self.usual fill:q];
    return q;
}

- (YTMUVibeQuery *)read:(NSString *)request sources:(NSUInteger)sources {
    NSString *meant = [self meant:request] ?: @"";
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:meant sources:sources];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    if (![meant isEqualToString:request ?: @""]) q.typed = request;
    [self.usual fill:q];
    return q;
}

- (YTMUVibeQuery *)interpret:(NSString *)request byHand:(YTMUByHand *)hand sources:(NSUInteger)sources usedAI:(BOOL *)usedAI {
    if (!hand.any) return [self interpret:request sources:sources usedAI:usedAI];
    if (usedAI) *usedAI = NO;
    NSString *words = [hand wordsOf:[self meant:request] ?: @""];
    YTMUVibeQuery *q = words.length ? [YTMUVibeInterpreter interpret:words sources:sources usedAI:usedAI] : [YTMUVibeInterpreter localInterpret:@"" sources:sources];
    q.typed = request;
    [self.usual fill:q];
    return q;
}

- (YTMUVibeQuery *)settle:(YTMUVibeQuery *)query byHand:(YTMUByHand *)hand sources:(NSUInteger)sources {
    if (!hand.any) return query;
    YTMUVibeQuery *q = [hand over:query];
    if (query.newAsked && !q.newAsked) { // the words brought songs from everywhere in: back to what they picked
        BOOL only = sources == YTMULibrarySourceEverywhere;
        q.sources = only ? sources | YTMULibrarySourceBoth : sources;
        q.discovery = only ? 1 : sources & YTMULibrarySourceEverywhere ? self.usual.newShare : 0;
        q.newAsked = only;
    }
    if (!q.said.length) { // only chips: those are what they said
        NSMutableArray *all = [NSMutableArray array];
        for (YTMUChip *c in [YTMUChips in:q usual:self.usual.songs]) [all addObject:all.count ? [[c.text substringToIndex:1].lowercaseString stringByAppendingString:[c.text substringFromIndex:1]] : c.text];
        q.typed = [all componentsJoinedByString:@", "];
    }
    return q;
}

#pragma mark - For the engine

static BOOL Says(YTMUVibeQuery *q, NSString *word) {
    NSString *text = [NSString stringWithFormat:@"%@ %@", q.typed ?: @"", q.prompt ?: @""];
    if (Matches(text, Pattern(word))) return YES;
    NSString *one = word.length > 3 && [word hasSuffix:@"s"] ? [word substringToIndex:word.length - 1] : [word stringByAppendingString:@"s"];
    return Matches(text, Pattern(one));
}

// Whether a rule waits for something this request doesn't say. "At night" is also now, when it names no time.
static BOOL Applies(YTMURule *r, YTMUVibeQuery *q) {
    if (!r.on) return NO;
    if (!r.when.length || Says(q, r.when)) return YES;
    NSInteger part = [YTMUVibeInterpreter dayPartIn:r.when], asked = [YTMUVibeInterpreter dayPartIn:q.prompt];
    return part >= 0 && part == (asked >= 0 ? asked : (NSInteger)YTMUDayPartAt([[NSDate date] timeIntervalSince1970]));
}

// It names whose songs it wants, or which to be like: what kind they are follows from that.
static BOOL NamesMusic(YTMUVibeQuery *q) { return q.artists.count || q.seeds.count || q.favorites || q.forgotten; }

- (YTMUVibeQuery *)followedBy:(YTMUVibeQuery *)query {
    if (!query) return nil;
    NSArray<YTMURule *> *rules = self.rules;
    YTMUVibeQuery *q = [query copy];
    BOOL open = !NamesMusic(query), sizes = query.maxSeconds || query.minSeconds;
    for (YTMURule *r in rules) {
        if (r.leaning || !Applies(r, query)) continue;
        YTMUVibeQuery *a = r.read;
        [YTMUTaste rule:a outOf:q asked:query];
        if (a.maxSeconds && !sizes) q.maxSeconds = q.maxSeconds ? MIN(q.maxSeconds, a.maxSeconds) : a.maxSeconds;
        if (a.minSeconds && !sizes) q.minSeconds = MAX(q.minSeconds, a.minSeconds);
        if (a.perArtist && !query.perArtist && !query.artists.count) q.perArtist = q.perArtist ? MIN(q.perArtist, a.perArtist) : a.perArtist;
        if (a.startKnown && !(query.newAsked && query.discovery >= 0.95)) q.startKnown = YES;
        if (a.energy >= 0 && query.energy < 0 && query.maxEnergy < 0 && open && !query.moods.count) { q.energy = a.energy; q.moods = a.moods; }
        if (a.valence >= 0 && query.valence < 0 && open && !query.moods.count) q.valence = a.valence;
        if ((a.minTempo || a.maxTempo) && !query.minTempo && !query.maxTempo && query.energy < 0) { q.minTempo = a.minTempo; q.maxTempo = a.maxTempo; }
        if (!open) continue;
        if (a.languages.count && !query.languages.count) q.languages = a.languages;
        if ((a.genres.count || a.styles.count) && !query.genres.count && !query.styles.count) { q.genres = a.genres; q.styles = a.styles; }
        if (a.artists.count) q.artists = a.artists;
        if (![a.vocals isEqualToString:@"any"] && [query.vocals isEqualToString:@"any"]) q.vocals = a.vocals;
        if ((a.yearFrom || a.yearTo) && !query.yearFrom && !query.yearTo) { q.yearFrom = a.yearFrom; q.yearTo = a.yearTo; }
        if (a.versions.count && !query.versions.count) q.versions = a.versions;
        if (a.themes.count && !query.themes.count) q.themes = a.themes;
        if (a.popularity.length && !query.popularity.length) q.popularity = a.popularity;
    }
    [self.usual rule:q asked:query];
    return q;
}

- (NSArray<YTMURule *> *)leaningFor:(YTMUVibeQuery *)query {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMURule *r in self.rules) if (r.leaning && Applies(r, query)) [out addObject:r];
    return out;
}

+ (BOOL)leanOnSinger:(NSArray<YTMURule *> *)rules {
    for (YTMURule *r in rules) if ([r.read.vocals isEqualToString:@"female"] || [r.read.vocals isEqualToString:@"male"]) return YES;
    return NO;
}

+ (double)leanOf:(YTMUSongFeatures *)f artist:(NSString *)artist by:(NSArray<YTMURule *> *)rules for:(YTMUVibeQuery *)q {
    double sum = 0;
    for (YTMURule *r in rules) {
        YTMUVibeQuery *a = r.read;
        BOOL is = NO;
        if (![a.vocals isEqualToString:@"any"] && [q.vocals isEqualToString:@"any"])
            is = is || ([a.vocals isEqualToString:@"instrumental"] ? YTMUInstrumental(f) == 1 : [a.vocals isEqualToString:@"beat"] || [a.vocals isEqualToString:@"sung"] ? f.sound && !YTMUCheckSinging(f, a, NULL) : [YTMUSinger(f) isEqualToString:a.vocals]);
        if (!q.genres.count && !q.styles.count) for (NSString *g in a.genres) is = is || YTMUGenreMatches(f.kinds, g);
        NSString *lang = YTMULanguageHeard(f);
        if (!q.languages.count) for (NSString *l in a.languages) is = is || [lang isEqualToString:l];
        if (!q.artists.count) for (NSString *name in a.artists) is = is || [Norm(name) isEqualToString:Norm(artist)];
        if (a.energy >= 0 && q.energy < 0 && !a.genres.count) is = is || ABS(YTMUEnergyOf(f) - a.energy) < 0.2;
        if (is) sum += r.leaning * kRuleLean;
    }
    return MAX(-0.3, MIN(0.3, sum));
}

@end
