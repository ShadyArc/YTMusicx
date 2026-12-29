#import "YTMUChips.h"
#import "YTMULibrary.h"
#import "YTMUTextMatching.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

#pragma mark - Small things

static NSString *Upper(NSString *s) { return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s; }
static BOOL Has(NSArray<NSString *> *names, NSString *name) {
    for (NSString *n in names) if ([n caseInsensitiveCompare:name] == NSOrderedSame) return YES;
    return NO;
}
static NSArray *Flip(NSArray<NSString *> *names, NSString *name) { // in it: out of it, else at its end
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *n in names) if ([n caseInsensitiveCompare:name] != NSOrderedSame) [out addObject:n];
    if (out.count == names.count) [out addObject:name];
    return out;
}
static NSArray *Joined(NSArray<NSString *> *names, NSArray<NSString *> *more) {
    NSMutableArray *out = [names ?: @[] mutableCopy];
    for (NSString *n in more) if (!Has(out, n)) [out addObject:n];
    return out;
}
static BOOL Near(double a, double b) { return fabs(a - b) < 0.02; }
static YTMUVibeQuery *Read(NSString *text) {
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:text sources:YTMULibrarySourceBoth];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    return q;
}
// What a few plain words say, read once: they come up with every letter typed.
static NSDictionary *Plain(NSString *words) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSDictionary *d = [cache objectForKey:words];
    if (!d) {
        d = [[YTMUVibeInterpreter localInterpret:words sources:YTMULibrarySourceBoth] dictionaryValue];
        [cache setObject:d forKey:words];
    }
    return d;
}
static NSDictionary *None(void) {
    static NSDictionary *d; static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [[YTMUVibeQuery defaultQuery] dictionaryValue]; });
    return d;
}

#pragma mark - How it feels

// A word for a feeling that reads as just that feeling.
static NSString *WordFor(NSString *mood) {
    static NSDictionary *words; static dispatch_once_t once;
    dispatch_once(&once, ^{ words = @{@"pumped": @"gym", @"focused": @"focus", @"hype": @"hyped", @"driving": @"driving", @"running": @"running", @"lazy Sunday": @"sunday", @"sunset": @"sunsets", @"beach": @"beach", @"meditative": @"meditation", @"walking": @"walking", @"epic": @"epic"}; });
    return words[mood] ?: mood;
}

// The word they used for it.
static NSString *TheirWord(YTMUVibeQuery *q, NSString *mood) {
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) {
        if ([f.label caseInsensitiveCompare:mood] != NSOrderedSame) continue;
        NSTextCheckingResult *m = FirstMatch(f.pattern, q.prompt);
        if (m) return [q.prompt substringWithRange:m.range].lowercaseString;
    }
    return nil;
}

// How wild, bright and fast some feelings are by themselves.
static YTMUVibeQuery *FeelOf(YTMUVibeQuery *q, NSArray<NSString *> *moods) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *m in moods) [words addObject:TheirWord(q, m) ?: WordFor(m)];
    return [YTMUVibeQuery queryWithDictionary:words.count ? Plain([words componentsJoinedByString:@", "]) : None()];
}

// Other feelings, with what they say about the rest, where the request says nothing else about it.
static NSDictionary *Feel(YTMUVibeQuery *q, NSArray<NSString *> *moods) {
    YTMUVibeQuery *was = FeelOf(q, q.moods), *now = FeelOf(q, moods);
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:moods, @"moods", @(now.valence), @"valence", nil];
    if (q.energy < 0 || Near(q.energy, was.energy)) d[@"energy"] = @(now.energy);
    if (Near(q.minTempo, was.minTempo) && Near(q.maxTempo, was.maxTempo)) { d[@"min_tempo"] = @(now.minTempo); d[@"max_tempo"] = @(now.maxTempo); }
    return d;
}

#pragma mark - Chips

@implementation YTMUChoice {
    YTMUVibeQuery *_query; NSArray *_moods; // what a feeling does to the rest is only worked out when it's tapped
}
@synthesize settings = _settings;
+ (instancetype)text:(NSString *)text on:(BOOL)on settings:(NSDictionary *)settings {
    YTMUChoice *c = [self new];
    c->_text = [text copy]; c->_chosen = on; c->_settings = [settings copy];
    return c;
}
+ (instancetype)text:(NSString *)text on:(BOOL)on moods:(NSArray *)moods in:(YTMUVibeQuery *)query {
    YTMUChoice *c = [self text:text on:on settings:nil];
    c->_moods = [moods copy]; c->_query = query;
    return c;
}
- (NSDictionary *)settings { return _settings ?: (_settings = Feel(_query, _moods)); }
@end

@implementation YTMUChip
+ (instancetype)kind:(NSString *)kind text:(NSString *)text question:(NSString *)question choices:(NSArray *)choices several:(BOOL)several hint:(NSString *)hint without:(NSDictionary *)without {
    YTMUChip *c = [self new];
    c->_kind = [kind copy]; c->_text = [text copy]; c->_question = [question copy]; c->_choices = [choices copy] ?: @[];
    c->_several = several; c->_hint = [hint copy]; c->_without = [without copy];
    return c;
}
@end

@implementation YTMUVibeQuery (Chips)
- (YTMUVibeQuery *)with:(NSDictionary *)settings {
    if (!settings.count) return [self copy];
    NSMutableDictionary *d = [[self dictionaryValue] mutableCopy];
    // What's new counts for the words songs are matched by as well.
    NSMutableArray *more = [NSMutableArray array];
    for (NSString *key in @[@"moods", @"genres", @"styles", @"themes"])
        for (NSString *s in settings[key]) if (!Has(d[key], s) && !Matches(d[@"vibe_text"], Escaped(s))) [more addObject:s];
    [d addEntriesFromDictionary:settings];
    if (more.count) d[@"vibe_text"] = Squash([[more componentsJoinedByString:@" "] stringByAppendingFormat:@" %@", d[@"vibe_text"]]);
    // Asked for now: it isn't to stay out any more; and the other way round.
    for (NSArray<NSString *> *pair in @[@[@"artists", @"exclude_artists"], @[@"genres", @"exclude_genres"], @[@"languages", @"exclude_languages"]]) {
        NSString *last = settings[pair[1]] ? pair[0] : pair[1], *first = settings[pair[1]] ? pair[1] : pair[0];
        if (!settings[first]) continue;
        NSMutableArray *rest = [NSMutableArray array];
        for (NSString *s in d[last]) if (!Has(d[first], s)) [rest addObject:s];
        d[last] = rest;
    }
    return [YTMUVibeQuery queryWithDictionary:d];
}
@end

static NSArray<NSArray *> *Shapes(void) {
    return @[@[@"Peak in the middle", @"peak"], @[@"Build up", @"build"], @[@"Wind down", @"winddown"], @[@"Steady", @"steady"], @[@"Waves", @"waves"]];
}

static NSDictionary *Songs(NSUInteger n) { return @{@"minutes": @0, @"count": @(n), @"count_said": @YES, @"everything": @NO}; }
static NSDictionary *AllThatFit(void) { return @{@"minutes": @0, @"count_said": @NO, @"everything": @YES}; }

static NSDictionary *Minutes(NSInteger minutes) {
    NSDictionary *d = Plain([NSString stringWithFormat:@"%ld minutes of music", (long)minutes]);
    return @{@"minutes": @(minutes), @"count": d[@"count"], @"count_said": d[@"count_said"], @"everything": @NO};
}

static NSString *Long(NSInteger minutes) {
    if (minutes < 60) return [NSString stringWithFormat:@"%ld min", (long)minutes];
    if (minutes % 30) return [NSString stringWithFormat:@"%ld h %ld min", (long)minutes / 60, (long)minutes % 60];
    return minutes == 60 ? @"1 hour" : [NSString stringWithFormat:@"%g hours", minutes / 60.0];
}

static YTMUChip *LengthChip(YTMUVibeQuery *q, NSUInteger usual, BOOL add) {
    BOOL all = !q.minutes && q.everything, songs = !q.minutes && !all && (q.countSaid || q.count != usual);
    if (!add && !q.minutes && !songs && !all) return nil;
    NSMutableArray<NSNumber *> *minutes = [@[@30, @45, @60, @120] mutableCopy];
    if (q.minutes && ![minutes containsObject:@(q.minutes)]) { [minutes addObject:@(q.minutes)]; [minutes sortUsingSelector:@selector(compare:)]; }
    NSMutableArray<NSNumber *> *counts = [@[@25, @50, @100] mutableCopy];
    if (songs && ![counts containsObject:@(q.count)]) { [counts addObject:@(q.count)]; [counts sortUsingSelector:@selector(compare:)]; }
    NSMutableArray *choices = [NSMutableArray array];
    for (NSNumber *m in minutes) [choices addObject:[YTMUChoice text:Long(m.integerValue) on:q.minutes == m.integerValue settings:Minutes(m.integerValue)]];
    NSString *(^many)(NSUInteger) = ^NSString *(NSUInteger n) { return n == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)n]; };
    for (NSNumber *n in counts) [choices addObject:[YTMUChoice text:many(n.unsignedIntegerValue) on:songs && q.count == n.unsignedIntegerValue settings:Songs(n.unsignedIntegerValue)]];
    [choices addObject:[YTMUChoice text:@"All that fit" on:all settings:AllThatFit()]];
    return [YTMUChip kind:songs || all ? @"count" : @"length" text:add ? @"Length" : all ? @"All that fit" : songs ? many(q.count) : Long(q.minutes) question:@"How long?" choices:choices several:NO
                     hint:@"Another length, like 90 minutes or 40 songs" without:add ? nil : @{@"minutes": @0, @"count": @(usual), @"count_said": @NO, @"everything": @NO}];
}

static YTMUChip *FeelChip(YTMUVibeQuery *q, BOOL add) {
    if (!add && !q.moods.count) return nil;
    NSMutableArray *choices = [NSMutableArray array], *names = [NSMutableArray array], *labels = [q.moods ?: @[] mutableCopy];
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) if (!Has(labels, f.label)) [labels addObject:f.label.lowercaseString];
    for (NSString *mood in labels) {
        BOOL on = Has(q.moods, mood);
        NSString *theirs = on ? TheirWord(q, mood) : nil;
        NSString *name = Upper(theirs ?: [mood isEqualToString:@"pumped"] ? @"gym" : [mood isEqualToString:@"lazy sunday"] ? @"lazy Sunday" : mood);
        if (on) [names addObject:name];
        [choices addObject:[YTMUChoice text:name on:on moods:Flip(q.moods, mood) in:q]];
    }
    NSString *text = [[names subarrayWithRange:NSMakeRange(0, MIN(3, names.count))] componentsJoinedByString:@", "].lowercaseString;
    return [YTMUChip kind:@"feel" text:add ? @"Feeling" : Upper(text) question:@"How should it feel?" choices:choices several:YES hint:@"In your own words" without:add ? nil : Feel(q, @[])];
}

static YTMUChip *EnergyChip(YTMUVibeQuery *q, BOOL add) {
    static NSArray *levels; static dispatch_once_t once;
    dispatch_once(&once, ^{ levels = @[@[@"Very calm", @0.1], @[@"Low energy", @0.3], @[@"Medium energy", @0.5], @[@"Lively", @0.7], @[@"High energy", @0.9]]; });
    YTMUVibeQuery *feel = FeelOf(q, q.moods);
    BOOL own = q.energy >= 0 && !q.stages.count && !Near(q.energy, feel.energy);
    if (!add && !own) return nil;
    NSUInteger at = q.energy >= 0 ? MIN(4, (NSUInteger)(q.energy * 5)) : NSNotFound;
    NSMutableArray *choices = [NSMutableArray array];
    for (NSUInteger i = 0; i < levels.count; i++) {
        double e = [levels[i][1] doubleValue];
        NSMutableDictionary *d = [@{@"energy": levels[i][1]} mutableCopy];
        if (q.maxEnergy < e) d[@"max_energy"] = @-1;                                                    // a limit against it
        if (Near(q.minTempo, feel.minTempo) && Near(q.maxTempo, feel.maxTempo)) { d[@"min_tempo"] = @0; d[@"max_tempo"] = @0; } // the speed they didn't ask for
        [choices addObject:[YTMUChoice text:levels[i][0] on:i == at settings:d]];
    }
    return [YTMUChip kind:@"energy" text:add ? @"Energy" : levels[at][0] question:@"How much energy?" choices:choices several:NO hint:nil without:add ? nil : @{@"energy": @(feel.energy)}];
}

static YTMUChip *SpeedChip(YTMUVibeQuery *q, BOOL add) {
    YTMUVibeQuery *feel = FeelOf(q, q.moods);
    BOOL own = (q.minTempo > 0 || q.maxTempo > 0) && !(Near(q.minTempo, feel.minTempo) && Near(q.maxTempo, feel.maxTempo));
    if (!add && !own) return nil;
    NSString *(^name)(double, double) = ^NSString *(double lo, double hi) {
        return lo > 0 && hi > 0 ? [NSString stringWithFormat:@"%.0f–%.0f BPM", lo, hi] : hi > 0 ? [NSString stringWithFormat:@"Up to %.0f BPM", hi] : [NSString stringWithFormat:@"%.0f+ BPM", lo];
    };
    NSArray *ranges = @[@[@0, @90], @[@90, @110], @[@110, @130], @[@130, @150], @[@150, @0]];
    NSMutableArray *choices = [NSMutableArray array];
    BOOL there = NO;
    for (NSArray<NSNumber *> *r in ranges) {
        BOOL on = own && Near(q.minTempo, r[0].doubleValue) && Near(q.maxTempo, r[1].doubleValue);
        there = there || on;
        [choices addObject:[YTMUChoice text:name(r[0].doubleValue, r[1].doubleValue) on:on settings:@{@"min_tempo": r[0], @"max_tempo": r[1]}]];
    }
    NSString *text = name(q.minTempo, q.maxTempo);
    if (own && !there) [choices insertObject:[YTMUChoice text:text on:YES settings:@{@"min_tempo": @(q.minTempo), @"max_tempo": @(q.maxTempo)}] atIndex:0];
    return [YTMUChip kind:@"speed" text:add ? @"Speed" : text question:@"How fast?" choices:choices several:NO hint:@"Another speed, like 100 to 120 bpm" without:add ? nil : @{@"min_tempo": @(feel.minTempo), @"max_tempo": @(feel.maxTempo)}];
}

static NSArray *ShapeChoices(YTMUVibeQuery *q) {
    NSMutableArray *choices = [NSMutableArray array];
    for (NSArray *s in Shapes()) [choices addObject:[YTMUChoice text:s[0] on:!q.stages.count && [q.arc isEqualToString:s[1]] settings:@{@"arc": s[1], @"stages": @[]}]];
    return choices;
}

static YTMUChip *ShapeChip(YTMUVibeQuery *q, BOOL add) {
    if (q.stages.count) return nil; // said part by part, see PartsChip
    NSString *text = nil;
    for (NSArray *s in Shapes()) if ([q.arc isEqualToString:s[1]] && ![s[1] isEqualToString:@"steady"]) text = s[0];
    if (!add && !text) return nil;
    return [YTMUChip kind:@"shape" text:add ? @"How it moves" : text question:@"How should it move?" choices:ShapeChoices(q) several:NO hint:nil without:add ? nil : @{@"arc": @"steady"}];
}

static NSString *PartName(NSDictionary *p) {
    if (p[@"new"]) return @"new";
    if (p[@"known"]) return @"yours";
    NSArray<NSString *> *languages = p[@"languages"];
    NSString *text = Squash(p[@"text"]);
    for (NSString *code in languages) {
        NSString *name = YTMUVocabulary.languageNames[code];
        if (name) text = [text stringByReplacingOccurrencesOfString:name withString:name.capitalizedString options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    }
    return text;
}

static NSArray<YTMUChip *> *PartsChips(YTMUVibeQuery *q) {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUPoint *p in q.points) {
        if (![p.kind isEqualToString:@"parts"]) continue;
        if (!p.without[@"shares"]) { // one after the other
            [out addObject:[YTMUChip kind:@"parts" text:p.text question:@"How should it move?" choices:ShapeChoices(q) several:NO hint:nil without:p.without]];
            continue;
        }
        NSMutableArray *names = [NSMutableArray array], *choices = [NSMutableArray array];
        BOOL two = q.shares.count == 2;
        double first = [q.shares[0][@"share"] doubleValue];
        for (NSDictionary *s in q.shares) {
            double share = [s[@"share"] doubleValue];
            [names addObject:[NSString stringWithFormat:@"%@ %@", two && fabs(share - 0.5) < 0.01 ? (names.count ? @"half" : @"Half") : [NSString stringWithFormat:@"%.0f%%", share * 100], PartName(s)]];
        }
        if (two) {
            NSArray *(^split)(double) = ^NSArray *(double a) {
                NSMutableDictionary *x = [q.shares[0] mutableCopy], *y = [q.shares[1] mutableCopy];
                x[@"share"] = @(a); y[@"share"] = @(1 - a);
                return @[x, y];
            };
            [choices addObject:[YTMUChoice text:@"Half each" on:fabs(first - 0.5) < 0.01 settings:@{@"shares": split(0.5)}]];
            [choices addObject:[YTMUChoice text:[@"More " stringByAppendingString:PartName(q.shares[0])] on:first > 0.51 settings:@{@"shares": split(0.7)}]];
            [choices addObject:[YTMUChoice text:[@"More " stringByAppendingString:PartName(q.shares[1])] on:first < 0.49 settings:@{@"shares": split(0.3)}]];
        }
        [out addObject:[YTMUChip kind:@"parts" text:[names componentsJoinedByString:@", "] question:@"How much of each?" choices:choices several:NO hint:nil without:p.without]];
    }
    return out;
}

// The genres as they're written.
static NSString *KindName(NSString *kind) {
    static NSDictionary *odd; static dispatch_once_t once;
    dispatch_once(&once, ^{ odd = @{@"edm": @"EDM", @"r&b": @"R&B", @"k-pop": @"K-pop", @"j-pop": @"J-pop", @"idm": @"IDM", @"uk garage": @"UK garage", @"mpb": @"MPB"}; });
    return odd[kind] ?: Upper(kind);
}

static NSDictionary *KindsOf(NSArray<NSString *> *kinds) {
    NSMutableArray *genres = [NSMutableArray array], *styles = [NSMutableArray array];
    for (NSString *k in kinds) {
        YTMUStyle *s = [YTMUVocabulary styleNamed:k];
        if (s) [styles addObject:k];
        NSString *g = s ? s.genre : k;
        if (!Has(genres, g)) [genres addObject:g];
    }
    return @{@"genres": genres, @"styles": styles};
}

// Its styles, and the genres that aren't only there because of one.
static NSArray<NSString *> *KindsIn(YTMUVibeQuery *q) {
    NSMutableArray *kinds = [q.styles ?: @[] mutableCopy];
    for (NSString *g in q.genres) {
        BOOL only = NO;
        for (NSString *s in q.styles) only = only || [[YTMUVocabulary styleNamed:s].genre isEqualToString:g];
        if (!only) [kinds addObject:g];
    }
    return kinds;
}

static BOOL InParts(YTMUVibeQuery *q, NSString *key) {
    for (NSDictionary *p in q.shares) if (p[key]) return YES;
    return NO;
}

static YTMUChip *MusicChip(YTMUVibeQuery *q, BOOL add) {
    NSArray<NSString *> *kinds = KindsIn(q);
    if ((!add && !kinds.count) || InParts(q, @"genres")) return nil;
    NSMutableArray *all = [kinds mutableCopy], *choices = [NSMutableArray array], *names = [NSMutableArray array];
    for (NSString *g in [YTMUVocabulary.genres.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (!Has(all, g) && ![g isEqualToString:@"hip hop"]) [all addObject:g]; // as rap
    for (NSString *k in all) [choices addObject:[YTMUChoice text:KindName(k) on:Has(kinds, k) settings:KindsOf(Flip(kinds, k))]];
    for (NSString *k in kinds) [names addObject:KindName(k)];
    return [YTMUChip kind:@"music" text:add ? @"Kind of music" : [names componentsJoinedByString:@", "] question:@"What kind of music?" choices:choices several:YES hint:@"Another kind, like soft rock" without:add ? nil : KindsOf(@[])];
}

static NSString *LanguageName(NSString *code) { return [YTMUVocabulary.languageNames[code] capitalizedString] ?: code.uppercaseString; }

static YTMUChip *LanguageChip(YTMUVibeQuery *q, BOOL add) {
    if ((!add && !q.languages.count) || InParts(q, @"languages")) return nil;
    NSMutableArray *all = [q.languages ?: @[] mutableCopy], *choices = [NSMutableArray array], *names = [NSMutableArray array];
    for (NSString *code in q.languages) [names addObject:LanguageName(code)];
    for (NSString *code in [YTMUVocabulary.languageNames keysSortedByValueUsingSelector:@selector(compare:)]) if (!Has(all, code)) [all addObject:code];
    for (NSString *code in all) [choices addObject:[YTMUChoice text:LanguageName(code) on:Has(q.languages, code) settings:@{@"languages": Flip(q.languages, code)}]];
    return [YTMUChip kind:@"language" text:add ? @"Language" : [names componentsJoinedByString:@", "] question:@"In which language?" choices:choices several:YES hint:nil without:add ? nil : @{@"languages": @[]}];
}

static YTMUChip *YearsChip(YTMUVibeQuery *q, BOOL add) {
    BOOL own = q.yearFrom || q.yearTo;
    if (!add && !own) return nil;
    NSString *text = nil;
    for (YTMUPoint *p in q.points) if ([p.kind isEqualToString:@"years"]) text = p.text;
    NSMutableArray *choices = [NSMutableArray array];
    BOOL there = NO;
    for (NSInteger y = 2020; y >= 1950; y -= 10) {
        BOOL on = q.yearFrom == y && q.yearTo == y + 9;
        there = there || on;
        [choices addObject:[YTMUChoice text:[NSString stringWithFormat:@"%lds", (long)y] on:on settings:@{@"year_from": @(y), @"year_to": @(y + 9)}]];
    }
    if (own && !there) [choices insertObject:[YTMUChoice text:text on:YES settings:@{@"year_from": @(q.yearFrom), @"year_to": @(q.yearTo)}] atIndex:0];
    return [YTMUChip kind:@"years" text:add ? @"Years" : text question:@"From when?" choices:choices several:NO hint:@"Other years, like 1995 to 2005" without:add ? nil : @{@"year_from": @0, @"year_to": @0}];
}

static YTMUChip *VoiceChip(YTMUVibeQuery *q, BOOL add) {
    BOOL own = q.vocals.length && ![q.vocals isEqualToString:@"any"];
    if (!add && !own) return nil;
    NSMutableArray *choices = [NSMutableArray array];
    for (NSArray *v in @[@[@"Women", @"female"], @[@"Men", @"male"], @[@"To sing along to", @"sung"], @[@"Mostly beat", @"beat"], @[@"No singing", @"instrumental"]]) [choices addObject:[YTMUChoice text:v[0] on:own && [q.vocals isEqualToString:v[1]] settings:@{@"vocals": v[1]}]];
    NSString *text = @{@"instrumental": @"No singing", @"beat": @"Mostly beat", @"sung": @"To sing along to"}[q.vocals] ?: [Upper(q.vocals) stringByAppendingString:@" vocals"];
    return [YTMUChip kind:@"voice" text:add ? @"Voice" : text question:@"Who should sing, and how much?" choices:choices several:NO hint:nil without:add ? nil : @{@"vocals": @"any"}];
}

static YTMUChip *KnownChip(YTMUVibeQuery *q, BOOL add) {
    if (!add && !q.popularity.length) return nil;
    BOOL hits = [q.popularity isEqualToString:@"hits"], hidden = [q.popularity isEqualToString:@"hidden"];
    return [YTMUChip kind:@"known" text:add ? @"Hits or hidden gems" : hits ? @"Well known" : @"Little known" question:@"How well known?"
                  choices:@[[YTMUChoice text:@"Hits" on:hits settings:@{@"popularity": @"hits"}], [YTMUChoice text:@"Hidden gems" on:hidden settings:@{@"popularity": @"hidden"}]] several:NO hint:nil without:add ? nil : @{@"popularity": @""}];
}

static YTMUChip *NewChip(YTMUVibeQuery *q, BOOL add) {
    if ((!add && !q.newAsked) || InParts(q, @"new")) return nil;
    NSMutableArray *choices = [NSMutableArray array];
    BOOL found = NO;
    for (NSArray *n in @[@[@"A few", @0.25], @[@"Half", @0.5], @[@"Most of them", @0.75], @[@"All of them", @1]]) {
        BOOL on = q.newAsked && !found && fabs(q.discovery - [n[1] doubleValue]) < 0.13;
        found = found || on;
        [choices addObject:[YTMUChoice text:n[0] on:on settings:@{@"discovery": n[1], @"new_asked": @YES, @"favorites": @NO, @"forgotten": @NO, @"sources": @(q.sources | YTMULibrarySourceEverywhere)}]];
    }
    return [YTMUChip kind:@"new" text:add ? @"New songs" : @"New to you" question:@"How many you don't know yet?" choices:choices several:NO hint:nil without:add ? nil : @{@"discovery": @0.4, @"new_asked": @NO}];
}

static YTMUChip *LimitChip(YTMUVibeQuery *q, BOOL add) {
    if (!add && q.perArtist <= 0) return nil;
    NSMutableArray<NSNumber *> *numbers = [@[@1, @2, @3, @5] mutableCopy];
    if (q.perArtist > 0 && ![numbers containsObject:@(q.perArtist)]) { [numbers addObject:@(q.perArtist)]; [numbers sortUsingSelector:@selector(compare:)]; }
    NSMutableArray *choices = [NSMutableArray array];
    for (NSNumber *n in numbers) [choices addObject:[YTMUChoice text:n.stringValue on:q.perArtist == n.integerValue settings:@{@"per_artist": n}]];
    return [YTMUChip kind:@"limit" text:add ? @"Songs per artist" : q.perArtist == 1 ? @"One per artist" : [NSString stringWithFormat:@"%ld per artist", (long)q.perArtist]
                 question:@"How many songs by one artist, at most?" choices:choices several:NO hint:nil without:add ? nil : @{@"per_artist": @0}];
}

static YTMUChip *EachChip(YTMUVibeQuery *q, BOOL add) {
    BOOL own = q.maxSeconds > 0 || q.minSeconds > 0;
    if (!add && !own) return nil;
    NSMutableArray *choices = [NSMutableArray array];
    BOOL there = NO;
    for (NSArray<NSNumber *> *r in @[@[@0, @180], @[@0, @240], @[@0, @300], @[@0, @360], @[@300, @0]]) {
        BOOL on = own && q.minSeconds == r[0].integerValue && q.maxSeconds == r[1].integerValue;
        there = there || on;
        [choices addObject:[YTMUChoice text:r[1].integerValue ? [NSString stringWithFormat:@"Up to %ld min", (long)r[1].integerValue / 60] : [NSString stringWithFormat:@"%ld min or longer", (long)r[0].integerValue / 60]
                                         on:on settings:@{@"min_seconds": r[0], @"max_seconds": r[1]}]];
    }
    if (own && !there) [choices insertObject:[YTMUChoice text:Upper(q.eachText) on:YES settings:@{@"min_seconds": @(q.minSeconds), @"max_seconds": @(q.maxSeconds)}] atIndex:0];
    return [YTMUChip kind:@"each" text:add ? @"Each song's length" : Upper(q.eachText) question:@"How long can each song be?" choices:choices several:NO hint:nil without:add ? nil : @{@"min_seconds": @0, @"max_seconds": @0}];
}

static YTMUChip *VersionChip(YTMUVibeQuery *q, BOOL add) {
    if (!add && !q.versions.count) return nil;
    NSDictionary *names = @{@"remix": @"Remixes", @"live": @"Live", @"acoustic": @"Acoustic", @"cover": @"Covers", @"sped up": @"Sped up", @"slowed": @"Slowed", @"lofi": @"Lofi", @"piano": @"Piano", @"unplugged": @"Unplugged", @"demo": @"Demos"};
    NSMutableArray *all = [q.versions ?: @[] mutableCopy], *choices = [NSMutableArray array], *on = [NSMutableArray array];
    for (NSString *v in @[@"remix", @"live", @"acoustic", @"cover", @"sped up", @"slowed", @"lofi", @"piano", @"unplugged", @"demo"]) if (!Has(all, v)) [all addObject:v];
    for (NSString *v in all) [choices addObject:[YTMUChoice text:names[v] ?: Upper(v) on:Has(q.versions, v) settings:@{@"versions": Flip(q.versions, v)}]];
    for (NSString *v in q.versions) [on addObject:[names[v] ?: v lowercaseString]];
    return [YTMUChip kind:@"version" text:add ? @"Versions" : [@"Only " stringByAppendingString:[on componentsJoinedByString:@", "]] question:@"Only which versions?" choices:choices several:YES hint:nil without:add ? nil : @{@"versions": @[]}];
}

// Names they said, each to tap off, and room for another.
static YTMUChip *NamesChip(YTMUVibeQuery *q, BOOL add, NSString *kind, NSString *key, NSArray<NSString *> *names, NSString *before, NSString *question, NSString *hint, NSString *title) {
    if ((!add && !names.count) || InParts(q, key)) return nil;
    NSMutableArray *choices = [NSMutableArray array];
    for (NSString *n in names) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:Flip(names, n) forKey:key];
        if ([key isEqualToString:@"seeds"] && names.count == 1) d[@"similar_artists"] = @[];
        [choices addObject:[YTMUChoice text:[key isEqualToString:@"themes"] ? Upper(n) : n on:YES settings:d]];
    }
    NSDictionary *none = [key isEqualToString:@"seeds"] ? @{key: @[], @"similar_artists": @[]} : @{key: @[]};
    return [YTMUChip kind:kind text:add ? title : [before stringByAppendingString:[names componentsJoinedByString:@", "]] question:question choices:choices several:YES hint:hint without:add ? nil : none];
}
static YTMUChip *ArtistChip(YTMUVibeQuery *q, BOOL add) { return NamesChip(q, add, @"artist", @"artists", q.artists, @"By ", @"By whom?", q.artists.count ? @"Another artist" : @"An artist", @"An artist"); }
static YTMUChip *LikeChip(YTMUVibeQuery *q, BOOL add) { return NamesChip(q, add, @"like", @"seeds", q.seeds, @"Like ", @"Like which song or artist?", q.seeds.count ? @"Another song or artist" : @"A song or an artist", @"Like a song or artist"); }
static YTMUChip *AboutChip(YTMUVibeQuery *q, BOOL add) { return NamesChip(q, add, @"about", @"themes", q.themes, @"About ", @"About what?", @"Like summer, home or missing someone", @"What it's about"); }

@implementation YTMUChips

+ (NSArray<YTMUChip *> *)in:(YTMUVibeQuery *)q usual:(NSUInteger)usual {
    NSMutableArray<YTMUChip *> *out = [NSMutableArray array];
    void (^put)(YTMUChip *) = ^(YTMUChip *c) { if (c) [out addObject:c]; };
    put(LengthChip(q, usual, NO)); put(FeelChip(q, NO)); put(EnergyChip(q, NO)); put(SpeedChip(q, NO)); put(ShapeChip(q, NO));
    [out addObjectsFromArray:PartsChips(q)];
    put(ArtistChip(q, NO)); put(LikeChip(q, NO)); put(MusicChip(q, NO)); put(LanguageChip(q, NO)); put(YearsChip(q, NO)); put(VoiceChip(q, NO));
    put(AboutChip(q, NO)); put(VersionChip(q, NO)); put(NewChip(q, NO)); put(KnownChip(q, NO)); put(LimitChip(q, NO)); put(EachChip(q, NO));
    // The rest is there or it isn't.
    for (YTMUPoint *p in q.points) {
        BOOL yes = [p.kind isEqualToString:@"no"] || [p.kind isEqualToString:@"theirs"] || p.without[@"only_that"] || p.without[@"start_known"];
        if (yes) put([YTMUChip kind:p.kind text:p.text question:p.text choices:@[] several:NO hint:nil without:p.without]);
    }
    return out;
}

+ (NSArray<YTMUChip *> *)toAddTo:(YTMUVibeQuery *)q usual:(NSUInteger)usual {
    NSMutableArray<YTMUChip *> *out = [NSMutableArray array];
    NSSet *there = [NSSet setWithArray:[[self in:q usual:usual] valueForKey:@"kind"]];
    void (^put)(YTMUChip *) = ^(YTMUChip *c) {
        BOOL length = [c.kind isEqualToString:@"length"] || [c.kind isEqualToString:@"count"];
        if (c && ![there containsObject:c.kind] && !(length && ([there containsObject:@"length"] || [there containsObject:@"count"]))) [out addObject:c];
    };
    put(LengthChip(q, usual, YES)); put(FeelChip(q, YES)); put(MusicChip(q, YES)); put(LanguageChip(q, YES)); put(ArtistChip(q, YES)); put(LikeChip(q, YES));
    put(YearsChip(q, YES)); put(VoiceChip(q, YES));
    if (!q.stages.count) put(EnergyChip(q, YES));
    put(ShapeChip(q, YES)); put(NewChip(q, YES)); put(KnownChip(q, YES)); put(LimitChip(q, YES)); put(AboutChip(q, YES)); put(SpeedChip(q, YES)); put(EachChip(q, YES)); put(VersionChip(q, YES));
    [out addObject:[YTMUChip kind:@"no" text:@"Leave something out" question:@"Leave what out?" choices:@[] several:NO hint:@"Like remixes, sad songs or an artist" without:nil]];
    return out;
}

#pragma mark - Typed

static NSDictionary *Only(NSDictionary *d, NSArray<NSString *> *keys) { // those that say something
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in keys) if (![d[k] isEqual:None()[k]]) out[k] = d[k];
    return out;
}

+ (NSDictionary *)typed:(NSString *)typed for:(YTMUChip *)chip in:(YTMUVibeQuery *)q {
    NSString *text = Squash(typed ?: @""), *kind = chip.kind;
    if (!text.length) return nil;
    YTMUVibeQuery *r = nil;
    if ([kind isEqualToString:@"length"] || [kind isEqualToString:@"count"]) {
        r = Read(Matches(text, @"^\\d+$") ? [text stringByAppendingString:@" songs"] : text);
        return r.minutes > 0 ? Minutes(r.minutes) : r.countSaid ? Songs(r.count) : r.everything || Matches(text, @"^(?:all|everything)\\b") ? AllThatFit() : nil;
    }
    if ([kind isEqualToString:@"artist"]) {
        r = Read([@"songs by " stringByAppendingString:text]);
        return @{@"artists": Joined(q.artists, r.artists.count ? r.artists : @[text])};
    }
    if ([kind isEqualToString:@"like"]) {
        r = Read([@"songs like " stringByAppendingString:text]);
        return @{@"seeds": Joined(q.seeds, r.seeds.count ? r.seeds : @[text]), @"similar_artists": Joined(q.similarArtists, r.similarArtists)};
    }
    if ([kind isEqualToString:@"about"]) {
        NSString *what = [text stringByReplacingOccurrencesOfString:@"about " withString:@"" options:NSCaseInsensitiveSearch | NSAnchoredSearch range:NSMakeRange(0, text.length)];
        r = Read([@"songs about " stringByAppendingString:what]);
        return @{@"themes": Joined(q.themes, r.themes.count ? r.themes : @[what.lowercaseString])};
    }
    if ([kind isEqualToString:@"no"]) {
        r = Read(Matches(text, @"^(?:no|not|without|never|nothing)\\b") ? text : [@"no " stringByAppendingString:text]);
        NSDictionary *d = [r dictionaryValue], *has = [q dictionaryValue];
        NSMutableDictionary *out = [Only(d, @[@"min_valence", @"max_energy", @"allow_explicit"]) mutableCopy];
        for (NSString *k in @[@"exclude_genres", @"exclude_artists", @"exclude_languages", @"exclude_terms"]) if ([d[k] count]) out[k] = Joined(has[k], d[k]);
        return out.count ? out : nil;
    }
    r = Read(text);
    NSDictionary *d = [r dictionaryValue];
    if ([kind isEqualToString:@"feel"]) return r.moods.count ? Feel(q, Joined(q.moods, r.moods)) : nil;
    if ([kind isEqualToString:@"music"]) { NSArray *kinds = KindsIn(r); 
        if (kinds.count) return KindsOf(Joined(KindsIn(q), kinds));
        // "kuthu" is a kind of music to them, and a feeling here; "tamil" a language.
        for (YTMUFeelingWord *f in YTMUVocabulary.feelings) if (Matches(text, f.pattern)) return Feel(q, Joined(q.moods, r.moods));
        return r.languages.count ? @{@"languages": Joined(q.languages, r.languages)} : nil;
    }
    if ([kind isEqualToString:@"years"]) return r.yearFrom || r.yearTo ? @{@"year_from": d[@"year_from"], @"year_to": d[@"year_to"]} : nil;
    if ([kind isEqualToString:@"speed"]) {
        if (!r.minTempo && !r.maxTempo && !Matches(text, @"bpm")) d = [Read([text stringByAppendingString:@" bpm"]) dictionaryValue];
        return Only(d, @[@"min_tempo", @"max_tempo"]).count ? @{@"min_tempo": d[@"min_tempo"], @"max_tempo": d[@"max_tempo"]} : nil;
    }
    return nil;
}

#pragma mark - The words of a setting

// What names stand for: taken out whole.
static NSArray<NSString *> *NameKeys(void) { return @[@"artists", @"seeds", @"exclude_artists"]; }

// The text without the words that make it say what `settings` changes. A word that says something else too stays.
static NSString *Without(NSString *text, NSDictionary *settings) {
    if (!text.length || !settings.count) return text ?: @"";
    NSMutableDictionary *read = [[Read(text) dictionaryValue] mutableCopy];
    // What goes, and what may change with it.
    NSMutableSet *keys = [NSMutableSet set], *may = [NSMutableSet setWithObjects:@"prompt", @"vibe_text", @"typed", @"similar_artists", @"count_said", @"discovery", @"sources", @"new_asked", @"only_that", nil];
    NSMutableDictionary<NSString *, NSArray *> *gone = [NSMutableDictionary dictionary];
    for (NSString *k in settings) {
        [may addObject:k];
        id was = read[k], now = settings[k];
        if ([was isEqual:now] || [was isEqual:None()[k]]) continue;
        if ([was isKindOfClass:NSArray.class] && ![k isEqualToString:@"shares"] && ![k isEqualToString:@"stages"]) {
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *s in was) if (!Has(now, s)) [out addObject:s];
            if (!out.count) continue;
            gone[k] = out;
        }
        [keys addObject:k];
    }
    // How wild, bright and fast it is goes with the feelings; those that stay keep their words.
    if (settings[@"moods"]) { for (NSString *k in @[@"energy", @"valence", @"min_tempo", @"max_tempo"]) { [may addObject:k]; [keys removeObject:k]; } }
    if (!keys.count) return text;
    if ([keys containsObject:@"minutes"]) [may addObject:@"count"];
    if ([keys containsObject:@"genres"] || [keys containsObject:@"styles"]) [may addObjectsFromArray:@[@"genres", @"styles"]];
    if ([keys containsObject:@"arc"] || [keys containsObject:@"stages"]) [may addObjectsFromArray:@[@"arc", @"stages"]];
    if ([keys containsObject:@"artists"] || [keys containsObject:@"seeds"]) [may addObjectsFromArray:@[@"artists", @"seeds"]];
    NSMutableString *t = [text mutableCopy];
    for (NSString *k in NameKeys()) for (NSString *name in gone[k]) {
        NSString *lead = [k isEqualToString:@"exclude_artists"] ? @"(?:(?:and|but|or|,)\\s*)?(?:no|not|without|never|except|nothing\\s+(?:by|from))" : @"(?:(?:and|,)\\s*)?(?:songs?\\s+like|by|from|like|and|similar\\s+to|with|of)";
        NSString *pattern = [NSString stringWithFormat:@"(?:(?<![\\p{L}\\p{N}])%@\\s+)?(?<![\\p{L}\\p{N}])%@(?:'s)?(?![\\p{L}\\p{N}])", lead, Escaped(name)];
        for (NSTextCheckingResult *m in AllMatches(pattern, t).reverseObjectEnumerator) [t replaceCharactersInRange:m.range withString:@" "];
    }
    read = [[Read(t) dictionaryValue] mutableCopy];
    BOOL (^says)(NSDictionary *, NSString *) = ^BOOL(NSDictionary *d, NSString *k) { // still what's to go
        if (!gone[k]) return [d[k] isEqual:read[k]] && ![d[k] isEqual:None()[k]];
        for (NSString *s in gone[k]) if (Has(d[k], s)) return YES;
        return NO;
    };
    NSArray<NSTextCheckingResult *> *words = AllMatches(@"[\\p{L}\\p{M}\\p{N}&][\\p{L}\\p{M}\\p{N}'’&-]*", t);
    if (words.count > 60) return Squash(t);
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    for (NSTextCheckingResult *w in words) {
        NSDictionary *d = [Read([t stringByReplacingCharactersInRange:w.range withString:@" "]) dictionaryValue];
        BOOL one = NO, other = NO;
        for (NSString *k in keys) one = one || (says(read, k) && !says(d, k));
        for (NSString *k in gone) for (NSString *s in one ? read[k] : @[]) other = other || (!Has(gone[k], s) && !Has(d[k], s));
        if (one) for (NSString *k in read) other = other || (![may containsObject:k] && ![read[k] isEqual:d[k]] && ![read[k] isEqual:None()[k]]);
        if (one && !other) [out addObject:[NSValue valueWithRange:w.range]];
    }
    for (NSValue *v in out.reverseObjectEnumerator) [t replaceCharactersInRange:v.rangeValue withString:@" "];
    return Squash(t);
}

+ (YTMUVibeQuery *)change:(YTMUVibeQuery *)query with:(NSDictionary *)settings {
    NSDictionary *was = [query dictionaryValue];
    NSMutableDictionary *new = [NSMutableDictionary dictionary];
    for (NSString *k in settings) if (![was[k] isEqual:settings[k]]) new[k] = settings[k];
    if (!new.count) return [query copy];
    NSMutableDictionary *d = [was mutableCopy];
    d[@"typed"] = query.said ?: @"";
    d[@"prompt"] = Without(query.prompt, new);
    // Its own feelings are named in front of what it's matched by, whatever word they came from.
    for (NSString *m in was[@"moods"]) if (new[@"moods"] && !Has(new[@"moods"], m))
        d[@"vibe_text"] = Squash([d[@"vibe_text"] stringByReplacingOccurrencesOfString:m withString:@" " options:NSCaseInsensitiveSearch range:NSMakeRange(0, [d[@"vibe_text"] length])]);
    d[@"vibe_text"] = Without(d[@"vibe_text"], new);
    return [[YTMUVibeQuery queryWithDictionary:d] with:new];
}

+ (NSString *)alsoSay:(YTMUVibeQuery *)q {
    // The kind of chip each is, so none says again what's there.
    NSArray<NSArray<NSString *> *> *all = @[@[@"no", @"no remixes"], @[@"years", @"only 2020s"], @[@"voice", @"female vocals"], @[@"length", @"45 minutes"], @[@"limit", @"2 per artist"],
                                            @[@"shape", @"build up slowly"], @[@"language", @"in English"], @[@"feel", @"happy"], @[@"music", @"pop"]];
    NSArray<NSString *> *there = [[self in:q usual:q.count] valueForKey:@"kind"];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSArray<NSString *> *one in all) {
        BOOL said = [there containsObject:one[0]];
        if ([one[0] isEqualToString:@"length"]) said = said || q.countSaid || q.everything;
        if ([one[0] isEqualToString:@"language"] || [one[0] isEqualToString:@"music"] || [one[0] isEqualToString:@"feel"]) said = said || [there containsObject:@"parts"];
        if ([one[0] isEqualToString:@"shape"]) said = said || q.stages.count;
        if (!said) [out addObject:one[1]];
        if (out.count == 3) break;
    }
    return out.count ? [out componentsJoinedByString:@", "] : nil;
}

+ (NSArray<NSArray<NSString *> *> *)quickChangesFor:(YTMUVibeQuery *)q songs:(NSUInteger)songs seconds:(NSTimeInterval)seconds {
    double minutes = seconds / 60;
    NSString *length = minutes < 25 ? @"30 min" : minutes < 54 ? @"1 hour" : minutes < 110 ? @"2 hours" : @"1 hour";
    BOOL calm = q.energy >= 0 && q.energy < 0.45;
    return @[calm ? @[@"Swap the loud ones", @"swap the loud ones"] : @[@"Swap the slow ones", @"swap the slow ones"], @[[@"Make it " stringByAppendingString:length], [@"make it " stringByAppendingString:length]],
             @[@"More new songs", @"more new songs"], @[@"More upbeat", @"more upbeat"], @[@"Calmer", @"calmer"], @[@"Happier", @"happier"], @[@"Moodier", @"moodier"]];
}

+ (NSString *)lineFor:(YTMUVibeQuery *)q songs:(NSUInteger)songs seconds:(NSTimeInterval)seconds {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithObject:songs == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)songs]];
    long minutes = lround(seconds / 60);
    if (minutes >= 60) [out addObject:minutes % 60 ? [NSString stringWithFormat:@"%ld h %ld min", minutes / 60, minutes % 60] : [NSString stringWithFormat:@"%ld h", minutes / 60]];
    else if (minutes) [out addObject:[NSString stringWithFormat:@"%ld min", minutes]];
    for (YTMUChip *c in [self in:q usual:q.count]) if (![@[@"length", @"count"] containsObject:c.kind]) [out addObject:c.text];
    return [out componentsJoinedByString:@" · "];
}

+ (NSString *)lengthOf:(NSInteger)minutes { return Long(minutes); }

+ (YTMUChip *)chip:(NSString *)kind in:(YTMUVibeQuery *)q usual:(NSUInteger)usual {
    typedef YTMUChip *(*Make)(YTMUVibeQuery *, BOOL);
    static const struct { const char *kind; Make make; } all[] = {
        {"feel", FeelChip}, {"energy", EnergyChip}, {"speed", SpeedChip}, {"shape", ShapeChip}, {"music", MusicChip}, {"language", LanguageChip}, {"years", YearsChip},
        {"voice", VoiceChip}, {"known", KnownChip}, {"new", NewChip}, {"limit", LimitChip}, {"each", EachChip}, {"version", VersionChip}, {"artist", ArtistChip}, {"like", LikeChip}, {"about", AboutChip},
    };
    if ([kind isEqualToString:@"length"]) return LengthChip(q, usual, NO) ?: LengthChip(q, usual, YES);
    if ([kind isEqualToString:@"parts"]) return PartsChips(q).firstObject;
    if ([kind isEqualToString:@"no"]) return [self toAddTo:q usual:usual].lastObject;
    for (NSUInteger i = 0; i < sizeof all / sizeof *all; i++) if ([kind isEqualToString:@(all[i].kind)]) return all[i].make(q, NO) ?: all[i].make(q, YES);
    return nil;
}
+ (NSDictionary *)minutes:(NSInteger)minutes { return Minutes(minutes); }
+ (NSDictionary *)songs:(NSUInteger)count { return count ? Songs(count) : AllThatFit(); }
+ (NSDictionary *)kinds:(NSArray<NSString *> *)kinds { return KindsOf(kinds); }
+ (NSArray<NSString *> *)kindsIn:(YTMUVibeQuery *)query { return KindsIn(query); }
+ (NSDictionary *)feelings:(NSArray<NSString *> *)moods in:(YTMUVibeQuery *)query { return Feel(query, moods); }
+ (NSString *)word:(NSString *)mood in:(YTMUVibeQuery *)query { return TheirWord(query, mood); }
+ (NSString *)nameOfPart:(NSDictionary *)part { return PartName(part); }
+ (NSString *)whatChanged:(YTMUVibeQuery *)old to:(YTMUVibeQuery *)now {
    NSArray<YTMUChip *> *a = [self in:old usual:old.count], *b = [self in:now usual:old.count];
    if (old.countSaid || old.everything) a = [self in:old usual:25];
    NSMutableArray *out = [NSMutableArray array], *left = [NSMutableArray array];
    NSSet *had = [NSSet setWithArray:[a valueForKey:@"text"]], *has = [NSSet setWithArray:[b valueForKey:@"text"]];
    NSMutableSet *kinds = [NSMutableSet set];
    for (YTMUChip *c in b) if (![had containsObject:c.text]) {
        [out addObject:out.count ? [[c.text substringToIndex:1].lowercaseString stringByAppendingString:[c.text substringFromIndex:1]] : c.text];
        [kinds addObject:[c.kind isEqualToString:@"count"] ? @"length" : c.kind];
    }
    for (YTMUChip *c in a) if (![has containsObject:c.text] && ![kinds containsObject:[c.kind isEqualToString:@"count"] ? @"length" : c.kind]) [left addObject:[NSString stringWithFormat:@"without “%@”", c.text]];
    [out addObjectsFromArray:left];
    return out.count ? [out componentsJoinedByString:@", "] : nil;
}

@end

#pragma mark - By hand

// Settings that belong together: words about one of them are about all.
static NSArray<NSArray<NSString *> *> *Units(void) {
    return @[@[@"minutes", @"count", @"count_said"], @[@"year_from", @"year_to"], @[@"min_tempo", @"max_tempo"], @[@"min_seconds", @"max_seconds"], @[@"arc", @"stages"], @[@"discovery", @"new_asked", @"sources", @"favorites", @"forgotten"]];
}
static NSArray<NSString *> *UnitOf(NSString *key) {
    for (NSArray *u in Units()) if ([u containsObject:key]) return u;
    return @[key];
}

@implementation YTMUByHand {
    NSMutableDictionary<NSString *, NSArray *> *_values;  // key -> what the words said then, what they chose
    NSMutableDictionary<NSString *, NSMutableArray *> *_more, *_less; // of lists: what's put in and taken out
}

- (instancetype)init {
    if ((self = [super init])) [self clear];
    return self;
}
- (id)copyWithZone:(NSZone *)zone { // the lists in it are replaced, never changed
    YTMUByHand *c = [[[self class] allocWithZone:zone] init];
    [c->_values setDictionary:_values]; [c->_more setDictionary:_more]; [c->_less setDictionary:_less];
    return c;
}
- (void)clear { _values = [NSMutableDictionary dictionary]; _more = [NSMutableDictionary dictionary]; _less = [NSMutableDictionary dictionary]; }
- (BOOL)any { return _values.count || _more.count || _less.count; }

- (void)set:(NSDictionary *)settings reading:(YTMUVibeQuery *)read {
    NSDictionary *said = [read dictionaryValue], *now = [[self over:read] dictionaryValue];
    for (NSString *k in settings) {
        id v = settings[k];
        if (![v isKindOfClass:NSArray.class] || [k isEqualToString:@"shares"] || [k isEqualToString:@"stages"]) {
            if ([v isEqual:now[k]]) continue;
            if ([v isEqual:said[k]]) [_values removeObjectForKey:k]; else _values[k] = @[said[k], v];
            continue;
        }
        NSMutableArray *more = [NSMutableArray array], *less = [NSMutableArray array];
        for (NSString *s in v) if (!Has(said[k], s)) [more addObject:s];
        for (NSString *s in said[k]) if (!Has(v, s)) [less addObject:s];
        [_more removeObjectForKey:k]; [_less removeObjectForKey:k];
        if (more.count) _more[k] = more;
        if (less.count) _less[k] = less;
    }
}

- (YTMUVibeQuery *)on:(YTMUVibeQuery *)read {
    NSDictionary *said = [read dictionaryValue];
    for (NSString *k in _values.allKeys) {
        if (!_values[k]) continue;
        BOOL other = NO; // the words say something else about it now
        for (NSString *u in UnitOf(k)) other = other || (_values[u] && ![_values[u][0] isEqual:said[u]]);
        if (other) for (NSString *u in UnitOf(k)) [_values removeObjectForKey:u];
    }
    return [self over:read];
}

- (YTMUVibeQuery *)over:(YTMUVibeQuery *)read {
    if (!self.any) return read;
    NSDictionary *said = [read dictionaryValue];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *k in [NSSet setWithArray:[_more.allKeys arrayByAddingObjectsFromArray:_less.allKeys]]) {
        NSMutableArray *all = [NSMutableArray array];
        for (NSString *s in said[k]) if (!Has(_less[k], s)) [all addObject:s];
        d[k] = Joined(all, _more[k]);
    }
    if (d[@"moods"]) [d addEntriesFromDictionary:Feel(read, d[@"moods"])];
    for (NSString *k in _values) if (![k isEqualToString:@"valence"] || !d[@"moods"]) d[k] = _values[k][1];
    return [read with:d];
}

- (NSString *)wordsOf:(NSString *)request {
    if (!self.any) return request ?: @"";
    YTMUVibeQuery *read = Read(request);
    NSDictionary *was = [read dictionaryValue], *now = [[self over:read] dictionaryValue];
    NSMutableDictionary *new = [NSMutableDictionary dictionary];
    for (NSString *k in now) if (![@[@"prompt", @"vibe_text", @"typed"] containsObject:k] && ![now[k] isEqual:was[k]]) new[k] = now[k];
    return Without(request, new);
}

@end

NSString *YTMUAgo(NSDate *then, NSDate *now) {
    long s = (long)[now timeIntervalSinceDate:then];
    if (s < 60) return @"Just now";
    if (s < 3600) return [NSString stringWithFormat:@"%ld min ago", s / 60];
    if (s < 86400) return [NSString stringWithFormat:@"%ld h ago", s / 3600];
    return s < 2 * 86400 ? @"Yesterday" : [NSString stringWithFormat:@"%ld days ago", s / 86400];
}
