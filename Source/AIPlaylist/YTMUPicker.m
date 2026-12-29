#import "YTMUPicker.h"
#import "YTMUArtistNames.h"
#import "YTMUGenreEvidence.h"
#import "YTMULibrary.h"
#import "YTMUPlaylistEngine.h"
#import "YTMUTextMatching.h"
#import "YTMUUsual.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

static const NSUInteger kFew = 6;       // choices of a kind on the page without lines
static const NSUInteger kMostParts = 8; // as many as a request can have
static const NSUInteger kArtists = 60;  // of theirs to choose from
static const double kFar = 0.45;        // two energies nobody means together

#pragma mark - Small things

static NSString *Upper(NSString *s) { return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s; }
// "Not deep house", but "Not R&B" and "not Tamil".
static NSString *Inside(NSString *s) {
    if (s.length < 2) return s;
    unichar second = [s characterAtIndex:1];
    if ([[NSCharacterSet uppercaseLetterCharacterSet] characterIsMember:second] || !([[NSCharacterSet letterCharacterSet] characterIsMember:second] || second == ' ')) return s;
    for (NSString *name in YTMUVocabulary.languageNames.allValues) if ([s.lowercaseString hasPrefix:name.lowercaseString]) return s;
    return [[s substringToIndex:1].lowercaseString stringByAppendingString:[s substringFromIndex:1]];
}
static BOOL In(NSArray<NSString *> *names, NSString *name) {
    if (name) for (NSString *n in names) if ([n caseInsensitiveCompare:name] == NSOrderedSame) return YES;
    return NO;
}
static NSArray<NSString *> *Less(NSArray<NSString *> *names, NSArray<NSString *> *gone) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *n in names) if (!In(gone, n)) [out addObject:n];
    return out;
}
static NSArray<NSString *> *Plus(NSArray<NSString *> *names, NSArray<NSString *> *more) {
    return [names ?: @[] arrayByAddingObjectsFromArray:Less(more, names)];
}
static NSArray<NSString *> *Flip(NSArray<NSString *> *names, NSString *name) { return In(names, name) ? Less(names, @[name]) : Plus(names, @[name]); }
static BOOL Same(double a, double b) { return fabs(a - b) < 0.02; }
// "Techno", "techno and house", "techno, house and rap".
static NSString *And(NSArray<NSString *> *names) {
    if (names.count < 2) return names.firstObject;
    return [[[names subarrayWithRange:NSMakeRange(0, names.count - 1)] componentsJoinedByString:@", "] stringByAppendingFormat:@" and %@", names.lastObject];
}
static NSString *Many(NSUInteger n) { return n == 1 ? @"1 song" : [NSString stringWithFormat:@"%lu songs", (unsigned long)n]; }
static NSString *Language(NSString *code) { return [YTMUVocabulary.languageNames[code] capitalizedString] ?: code.uppercaseString; }
static YTMUVibeQuery *Read(NSString *text) {
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:text sources:YTMULibrarySourceBoth];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    return q;
}
static NSDictionary *None(void) {
    static NSDictionary *d; static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [[YTMUVibeQuery defaultQuery] dictionaryValue]; });
    return d;
}

#pragma mark - What's on a page

@interface YTMUPick ()
@property (nonatomic, copy, readwrite) NSString *text, *kind;
@property (nonatomic, readwrite) BOOL chosen, counts;
@property (nonatomic, strong, readwrite) YTMUTrack *track;
@property (nonatomic, copy) NSDictionary *settings;    // what the request becomes with it tapped
@property (nonatomic, copy) NSDictionary *(^make)(YTMUVibeQuery *q); // or worked out from the request it's tapped on, where several can be on
@property (nonatomic, copy) NSString *language;        // of a kind that is one language's own: comes and goes with it
@property (nonatomic) NSInteger side, group;           // where it is on its page
@property (nonatomic) BOOL several, drops;             // drops: no longer only from the songs of the card
@end
@implementation YTMUPick
@end

@interface YTMUPickGroup ()
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSArray<YTMUPick *> *picks;
@property (nonatomic, readwrite) BOOL several;
@end
@implementation YTMUPickGroup
+ (YTMUPickGroup *)title:(NSString *)title picks:(NSArray<YTMUPick *> *)picks several:(BOOL)several {
    YTMUPickGroup *g = [self new];
    g.title = title; g.picks = picks; g.several = several;
    return g;
}
@end

@interface YTMUPickSide ()
@property (nonatomic, copy, readwrite) NSString *name, *hint;
@property (nonatomic, copy, readwrite) NSArray<YTMUPickGroup *> *groups;
@property (nonatomic, copy) NSString *kind;
@property (nonatomic) NSInteger number;
@end
@implementation YTMUPickSide
@end

@interface YTMUPickLine ()
@property (nonatomic, copy, readwrite) NSString *kind, *title, *icon, *value;
@property (nonatomic, readwrite) BOOL set, onOff;
@end
@implementation YTMUPickLine
@end

@interface YTMUPickWay ()
@property (nonatomic, copy, readwrite) NSString *text, *brings;
@property (nonatomic, readwrite) NSUInteger songs;
@property (nonatomic, strong, readwrite) YTMUVibeQuery *query;
@property (nonatomic) BOOL drops;
@end
@implementation YTMUPickWay
@end

@implementation YTMUPickFacts
+ (YTMUPickFacts *)of:(YTMUDeckFacts *)facts {
    YTMUPickFacts *f = [YTMUPickFacts new];
    f.kinds = [YTMUDeck kindsOf:facts];
    NSMutableArray *languages = [NSMutableArray array], *decades = [NSMutableArray array];
    for (YTMUShelfRow *r in [facts.shelf rowsBy:YTMUShelfByLanguage]) if ([r.key hasPrefix:@"l:"] && ![r.key isEqualToString:@"l:none"]) [languages addObject:[r.key substringFromIndex:2]];
    for (YTMUShelfRow *r in [facts.shelf rowsBy:YTMUShelfByDecade]) if ([r.key hasPrefix:@"d:"]) [decades addObject:@([r.key substringFromIndex:2].integerValue)];
    f.languages = languages; f.decades = decades;
    NSMutableDictionary<NSString *, NSNumber *> *plays = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, YTMUTrack *> *songs = [NSMutableDictionary dictionary];
    for (YTMUShelfSong *s in facts.shelf.songs) { // most played first
        NSString *by = [s.track.artist componentsSeparatedByString:@" · "].firstObject;
        if (!by.length) continue;
        plays[by] = @(plays[by].doubleValue + s.plays + 1);
        if (!songs[by]) songs[by] = s.track;
    }
    NSArray<NSString *> *names = [plays.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult r = [plays[b] compare:plays[a]];
        return r ? r : [a compare:b];
    }];
    NSMutableArray<YTMUTrack *> *artists = [NSMutableArray array];
    for (NSString *n in names) if (artists.count < kArtists) [artists addObject:songs[n]];
    f.artists = artists;
    return f;
}
@end

#pragma mark - Kinds, in a language or in any

// A kind as it's tapped: "k:techno" in any language, "si/edm" in one.
static NSString *Mark(NSString *kind, NSString *language) { return language ? [NSString stringWithFormat:@"%@/%@", language, kind] : [@"k:" stringByAppendingString:kind]; }
static NSString *KindOf(NSString *mark) { NSRange r = [mark rangeOfString:[mark hasPrefix:@"k:"] ? @":" : @"/"]; return [mark substringFromIndex:NSMaxRange(r)]; }
static NSString *LanguageOf(NSString *mark) { return [mark hasPrefix:@"k:"] ? nil : [mark substringToIndex:[mark rangeOfString:@"/"].location]; }
static NSString *Called(NSString *mark, BOOL inside) { return YTMUKindCalled(mark, inside) ?: inside ? KindOf(mark) : Upper(KindOf(mark)); }

// The marks of some kinds in some languages. Tamil rap is its own thing; techno in English isn't.
static NSArray<NSString *> *Marks(NSArray<NSString *> *kinds, NSArray<NSString *> *languages) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    BOOL plain = !languages.count;
    for (NSString *l in languages) plain = plain || !YTMUHasOwnScene(l);
    for (NSString *k in kinds) {
        if (plain) [out addObject:Mark(k, nil)];
        for (NSString *l in languages) if (YTMUHasOwnScene(l)) [out addObject:Mark(k, l)];
    }
    return out;
}

static NSArray<NSString *> *KindKeys(void) { return @[@"genres", @"styles", @"languages"]; }
static NSArray<NSDictionary *> *Parts(YTMUVibeQuery *q) { return q.stages.count ? q.stages : q.shares.count ? q.shares : nil; }
static BOOL Say(NSArray<NSDictionary *> *parts, NSString *key) { for (NSDictionary *p in parts) if (p[key]) return YES; return NO; }
static NSArray<NSString *> *AllOf(NSArray<NSDictionary *> *parts, NSString *key) {
    NSArray<NSString *> *out = @[];
    for (NSDictionary *p in parts) if ([p[key] isKindOfClass:[NSArray class]]) out = Plus(out, p[key]);
    return out;
}
// What the whole request says of it, or any part.
static NSArray<NSString *> *Anywhere(YTMUVibeQuery *q, NSString *key) { return Plus([q dictionaryValue][key], AllOf(Parts(q), key)); }
static NSArray<NSString *> *KindsOfPart(NSDictionary *part) { return [YTMUChips kindsIn:[YTMUVibeQuery queryWithDictionary:part]]; }

static NSArray<NSString *> *MarksOfPart(YTMUVibeQuery *q, NSDictionary *part) {
    NSArray *languages = part[@"languages"] ?: [q queryForPart:[q own:part among:Parts(q)]].languages;
    return Marks(KindsOfPart(part), languages);
}
static NSArray<NSString *> *MarksIn(YTMUVibeQuery *q) {
    if (!Say(Parts(q), @"genres")) return Marks([YTMUChips kindsIn:q], q.languages);
    NSArray<NSString *> *out = @[];
    for (NSDictionary *p in Parts(q)) out = Plus(out, MarksOfPart(q, p));
    return out;
}

static NSDictionary *PartFor(NSString *mark, NSArray<NSString *> *languages, double share) {
    NSMutableDictionary *p = [[YTMUChips kinds:@[KindOf(mark)]] mutableCopy];
    if (![p[@"styles"] count]) [p removeObjectForKey:@"styles"];
    if (languages.count) p[@"languages"] = languages;
    p[@"share"] = @(share); p[@"text"] = Called(mark, YES);
    return p;
}

// Other parts in place of those there are. What the parts say of kind, language and artist is what the whole list is
// of too while they run side by side, as a typed request reads; one part left is no part.
static NSDictionary *WithParts(YTMUVibeQuery *q, NSArray<NSDictionary *> *parts, BOOL staged) {
    NSArray<NSString *> *lists = [KindKeys() arrayByAddingObject:@"artists"];
    NSDictionary *was = [q dictionaryValue];
    NSArray<NSDictionary *> *old = Parts(q);
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (parts.count == 1) {
        for (NSString *k in YTMUVibeQuery.partKeys) if (parts[0][k]) d[k] = parts[0][k];
        if ([parts[0][@"new"] boolValue]) { d[@"new_asked"] = @YES; d[@"discovery"] = @1; d[@"sources"] = @(q.sources | YTMULibrarySourceEverywhere); }
    }
    for (NSString *k in lists) {
        NSArray *whole = Less(was[k], AllOf(old, k));
        d[k] = d[k] ?: staged || parts.count < 2 ? Plus(whole, d[k]) : Plus(whole, AllOf(parts, k));
    }
    d[@"shares"] = staged || parts.count < 2 ? @[] : parts;
    d[@"stages"] = staged && parts.count > 1 ? parts : @[];
    return d;
}

static NSArray<NSDictionary *> *Shared(NSArray<NSDictionary *> *parts, double (^share)(NSUInteger i)) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < parts.count; i++) { NSMutableDictionary *p = [parts[i] mutableCopy]; p[@"share"] = @(share(i)); [out addObject:p]; }
    return out;
}

// The kinds as a list that can be asked for together, "techno and house" or "Tamil rap and film": nil when one goes with
// a language another doesn't.
static NSDictionary *Together(NSArray<NSString *> *marks, NSArray<NSString *> *plain) {
    NSMutableDictionary<NSString *, NSMutableSet *> *of = [NSMutableDictionary dictionary];
    NSArray<NSString *> *kinds = @[], *languages = @[];
    for (NSString *m in marks) {
        NSString *k = KindOf(m), *l = LanguageOf(m);
        if (!of[k]) of[k] = [NSMutableSet set];
        [of[k] addObject:l ?: @""];
        kinds = Plus(kinds, @[k]);
        if (l) languages = Plus(languages, @[l]);
    }
    for (NSString *k in of) if (![of[k] isEqual:of[kinds[0]]]) return nil;
    BOOL any = [of[kinds.firstObject ?: @""] containsObject:@""];
    if (any && languages.count && !plain.count) return nil; // Sinhala dance, and dance in any
    NSMutableDictionary *d = [[YTMUChips kinds:kinds] mutableCopy];
    d[@"languages"] = any ? Plus(plain, languages) : languages;
    return d;
}

static NSDictionary *ToggleKind(YTMUVibeQuery *q, NSString *mark) {
    NSArray<NSDictionary *> *parts = Parts(q);
    if (Say(parts, @"genres")) {
        NSMutableArray<NSDictionary *> *now = [NSMutableArray array];
        BOOL there = NO;
        for (NSDictionary *p in parts) {
            if (![MarksOfPart(q, p) containsObject:mark]) { [now addObject:p]; continue; }
            there = YES;
            NSArray<NSString *> *left = Less(KindsOfPart(p), @[KindOf(mark)]);
            if (!left.count) continue;
            NSMutableDictionary *less = [p mutableCopy], *kinds = [[YTMUChips kinds:left] mutableCopy];
            [less addEntriesFromDictionary:kinds];
            if (![kinds[@"styles"] count]) [less removeObjectForKey:@"styles"];
            NSMutableArray *names = [NSMutableArray array];
            for (NSString *m in Marks(left, p[@"languages"])) [names addObject:Called(m, YES)];
            less[@"text"] = And(names);
            [now addObject:less];
        }
        if (!there) {
            if (parts.count >= kMostParts) return @{};
            [now addObject:PartFor(mark, LanguageOf(mark) ? @[LanguageOf(mark)] : nil, 1.0 / parts.count)];
        }
        return WithParts(q, now, q.stages.count > 0);
    }
    NSArray<NSString *> *kinds = [YTMUChips kindsIn:q], *marks = Marks(kinds, q.languages);
    NSMutableArray<NSString *> *plain = [NSMutableArray array];
    for (NSString *l in q.languages) if (!YTMUHasOwnScene(l)) [plain addObject:l];
    if (!kinds.count) { // what they said of the language holds for a kind in any
        NSMutableDictionary *d = [[YTMUChips kinds:@[KindOf(mark)]] mutableCopy];
        if (LanguageOf(mark)) d[@"languages"] = @[LanguageOf(mark)];
        return d;
    }
    NSArray<NSString *> *now = Flip(marks, mark);
    if (!now.count) {
        NSMutableDictionary *d = [[YTMUChips kinds:@[]] mutableCopy];
        if (LanguageOf(mark)) d[@"languages"] = @[];
        return d;
    }
    NSDictionary *together = Together(now, plain);
    if (together) return together;
    if (now.count > kMostParts) return @{};
    NSMutableArray<NSDictionary *> *shares = [NSMutableArray array];
    for (NSString *m in now) [shares addObject:PartFor(m, LanguageOf(m) ? @[LanguageOf(m)] : plain, 1.0 / now.count)];
    NSMutableDictionary *d = [WithParts(q, shares, NO) mutableCopy];
    for (NSString *k in KindKeys()) d[k] = AllOf(shares, k);
    return d;
}

// A language or an artist: one more part, when that's what the parts are; else of the whole list.
static NSDictionary *Toggle(YTMUVibeQuery *q, NSString *key, NSString *value, NSString *text) {
    NSArray<NSDictionary *> *parts = Parts(q);
    if (!Say(parts, key)) return @{key: Flip([q dictionaryValue][key], value)};
    BOOL ofThese = YES;
    for (NSDictionary *p in parts) ofThese = ofThese && p[key] && !p[@"genres"];
    if (ofThese) {
        NSMutableArray<NSDictionary *> *now = [NSMutableArray array];
        for (NSDictionary *p in parts) {
            if (!In(p[key], value)) { [now addObject:p]; continue; }
            if ([p[key] count] < 2) continue;
            NSMutableDictionary *less = [p mutableCopy]; less[key] = Less(p[key], @[value]);
            [now addObject:less];
        }
        if (!In(AllOf(parts, key), value)) {
            if (parts.count >= kMostParts) return @{};
            [now addObject:@{key: @[value], @"text": text, @"share": @(1.0 / parts.count)}];
        }
        return WithParts(q, now, q.stages.count > 0);
    }
    // Other parts, some with one of their own: it goes for all of them now.
    BOOL there = In(AllOf(parts, key), value);
    NSMutableArray<NSDictionary *> *now = [NSMutableArray array];
    for (NSDictionary *p in parts) {
        NSMutableDictionary *less = [p mutableCopy]; [less removeObjectForKey:key];
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *k in KindsOfPart(p)) [names addObject:Called(Mark(k, nil), YES)];
        if ([key isEqualToString:@"languages"] && names.count) less[@"text"] = And(names);
        BOOL says = NO; for (NSString *k in YTMUVibeQuery.partKeys) says = says || less[k];
        if (says || less[@"new"] || less[@"known"]) [now addObject:less];
    }
    NSMutableDictionary *d = [WithParts(q, now, q.stages.count > 0) mutableCopy];
    d[key] = Plus(Less([q dictionaryValue][key], AllOf(parts, key)), there ? @[] : @[value]);
    return d;
}

#pragma mark - What can't go together

// The last tap wins. `d`: the request as it's going to be, `new`: the settings it brings.
static void Agree(NSMutableDictionary *d, NSDictionary *was, NSDictionary *new) {
    BOOL (^brings)(NSString *) = ^BOOL(NSString *k) { return new[k] && ![new[k] isEqual:was[k]]; };
    double (^energyOf)(NSString *, NSString *) = ^double(NSString *mood, NSString *key) {
        return [[YTMUChips feelings:@[mood] in:[YTMUVibeQuery defaultQuery]][key] doubleValue];
    };
    // Kinds in and out: a style goes with its genre.
    if (brings(@"exclude_genres") || brings(@"exclude_terms")) {
        NSMutableArray *gone = [NSMutableArray array];
        for (NSString *s in d[@"styles"]) if (In(d[@"exclude_terms"], s) || In(d[@"exclude_genres"], [YTMUVocabulary styleNamed:s].genre)) [gone addObject:s];
        NSArray *kinds = Less(Less([YTMUChips kindsIn:[YTMUVibeQuery queryWithDictionary:d]], gone), d[@"exclude_genres"]);
        if (gone.count) [d addEntriesFromDictionary:[YTMUChips kinds:kinds]];
        NSMutableArray *versions = [NSMutableArray array];
        for (NSString *v in d[@"versions"]) if (In(d[@"exclude_terms"], v)) [versions addObject:v];
        if (versions.count) d[@"versions"] = Less(d[@"versions"], versions);
        NSMutableArray *themes = [NSMutableArray array];
        for (NSString *t in d[@"themes"]) if (In(d[@"exclude_terms"], [@"about:" stringByAppendingString:t])) [themes addObject:t];
        if (themes.count) d[@"themes"] = Less(d[@"themes"], themes);
    } else {
        NSMutableArray *in = [NSMutableArray arrayWithArray:d[@"styles"]];
        [in addObjectsFromArray:d[@"versions"]];
        for (NSString *t in d[@"themes"]) [in addObject:[@"about:" stringByAppendingString:t]];
        d[@"exclude_terms"] = Less(d[@"exclude_terms"], in);
    }
    // Parts with what's to stay out now.
    for (NSString *side in @[@"shares", @"stages"]) {
        if (![d[side] count] || !(brings(@"exclude_genres") || brings(@"exclude_languages") || brings(@"exclude_artists") || brings(@"exclude_terms"))) continue;
        NSMutableArray<NSDictionary *> *left = [NSMutableArray array];
        for (NSDictionary *p in d[side]) {
            BOOL out = NO;
            for (NSString *g in p[@"genres"]) out = out || In(d[@"exclude_genres"], g);
            for (NSString *s in p[@"styles"]) out = out || In(d[@"exclude_terms"], s);
            for (NSString *l in p[@"languages"]) out = out || In(d[@"exclude_languages"], l);
            for (NSString *a in p[@"artists"]) out = out || In(d[@"exclude_artists"], a);
            if (!out) [left addObject:p];
        }
        if (left.count < [d[side] count]) [d addEntriesFromDictionary:WithParts([YTMUVibeQuery queryWithDictionary:d], left, [side isEqualToString:@"stages"])];
    }
    // How it feels. What's said of the energy by itself holds next to a feeling, unless they're worlds apart.
    double least = [d[@"min_valence"] doubleValue], most = [d[@"max_energy"] doubleValue], energy = [d[@"energy"] doubleValue];
    if (brings(@"min_valence") || brings(@"max_energy") || (brings(@"energy") && !brings(@"moods"))) {
        NSMutableArray *gone = [NSMutableArray array];
        for (NSString *m in d[@"moods"]) {
            double happy = energyOf(m, @"valence"), wild = energyOf(m, @"energy");
            if ((least >= 0 && happy >= 0 && happy < least) || (most >= 0 && wild > most + 0.05) || (brings(@"energy") && energy >= 0 && wild >= 0 && fabs(wild - energy) > kFar)) [gone addObject:m];
        }
        if (gone.count) {
            NSDictionary *feel = [YTMUChips feelings:Less(d[@"moods"], gone) in:[YTMUVibeQuery queryWithDictionary:d]];
            [d addEntriesFromDictionary:feel];
            if (brings(@"energy")) d[@"energy"] = @(energy);
        }
        energy = [d[@"energy"] doubleValue];
        if (brings(@"max_energy") && most >= 0 && energy > most) d[@"energy"] = @-1;
    }
    if (brings(@"moods")) {
        NSDictionary *feel = [YTMUChips feelings:d[@"moods"] in:[YTMUVibeQuery defaultQuery]];
        double wild = [feel[@"energy"] ?: @-1 doubleValue], happy = [feel[@"valence"] doubleValue];
        if (wild >= 0 && energy >= 0 && fabs(wild - energy) > kFar) { d[@"energy"] = @(wild); energy = wild; }
        if (least >= 0 && happy >= 0 && happy < least) d[@"min_valence"] = @-1;
    }
    if ((brings(@"moods") || brings(@"energy")) && most >= 0 && energy > most) d[@"max_energy"] = @-1;
    // All that fit: of theirs, new ones have no end.
    BOOL fresh = ([d[@"sources"] unsignedIntegerValue] & YTMULibrarySourceEverywhere) && [d[@"discovery"] doubleValue] > 0;
    if ([d[@"everything"] boolValue] && fresh) {
        if (brings(@"everything")) { d[@"sources"] = @([d[@"sources"] unsignedIntegerValue] & ~YTMULibrarySourceEverywhere); d[@"discovery"] = @0; d[@"new_asked"] = @NO; }
        else { d[@"everything"] = @NO; d[@"count_said"] = @NO; }
        fresh = !brings(@"everything");
    }
    // Starts with one they know: then they can't all be new.
    if ([d[@"start_known"] boolValue] && fresh && [d[@"discovery"] doubleValue] > 0.99) { if (brings(@"start_known")) d[@"discovery"] = @0.75; else d[@"start_known"] = @NO; }
}

#pragma mark - Values

// What the request says, one piece at a time: line, side, words.
@interface YTMUPickWord : NSObject
@property (nonatomic, copy) NSString *kind, *text;
@property (nonatomic) NSInteger side;
@end
@implementation YTMUPickWord
@end

@interface YTMUPickState : NSObject
@property (nonatomic, strong) YTMUVibeQuery *query;
@property (nonatomic, copy) NSArray<YTMUTrack *> *songs;
@end
@implementation YTMUPickState
@end

@interface YTMUPicker ()
@property (nonatomic, strong, readwrite) YTMUVibeQuery *query;
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *songs;
@property (nonatomic, strong) YTMUPickState *first;
@property (nonatomic, copy) NSArray<YTMUPickState *> *past;
@property (nonatomic) NSUInteger usual;
@property (nonatomic) BOOL usualClean, usualPlain, usualAny;
@property (nonatomic) NSInteger usualPerArtist;
@end

static NSArray<NSArray *> *VersionNames(void) {
    return @[@[@"remix", @"Remixes"], @[@"live", @"Live"], @[@"acoustic", @"Acoustic"], @[@"cover", @"Covers"], @[@"sped up", @"Sped up"], @[@"slowed", @"Slowed"], @[@"lofi", @"Lofi"], @[@"piano", @"Piano"], @[@"unplugged", @"Unplugged"], @[@"demo", @"Demos"]];
}
static NSArray<NSArray *> *VersionsWith(NSArray<NSString *> *more) { // and others they typed
    NSMutableArray<NSArray *> *all = [VersionNames() mutableCopy];
    for (NSString *v in more) {
        BOOL there = NO;
        for (NSArray *n in all) there = there || [n[0] isEqualToString:v];
        if (!there) [all addObject:@[v, Upper(v)]];
    }
    return all;
}
static NSString *VersionName(NSString *v) { for (NSArray *n in VersionNames()) if ([n[0] isEqualToString:v]) return n[1]; return Upper(v); }

static NSString *MoodName(NSString *mood) {
    NSDictionary *names = @{@"pumped": @"Gym", @"hype": @"Wild", @"focused": @"Focus", @"sleepy": @"Sleep", @"meditative": @"Meditation", @"lazy sunday": @"Lazy Sunday"};
    return names[mood.lowercaseString] ?: Upper(mood);
}
static NSArray<NSArray *> *MoodGroups(void) {
    return @[@[@"Mood", @[@"calm", @"happy", @"sad", @"romantic", @"dark", @"hype", @"chill", @"energetic", @"upbeat", @"relaxed", @"mellow", @"moody", @"melancholic", @"heartbroken", @"angry", @"nostalgic", @"dreamy", @"sexy", @"fun", @"feel-good", @"uplifting", @"epic", @"slow", @"cozy", @"lazy"]],
             @[@"For", @[@"pumped", @"party", @"driving", @"focused", @"sleepy", @"running", @"walking", @"road trip", @"dance", @"club", @"slow dance", @"dinner", @"café", @"meditative"]],
             @[@"Like", @[@"morning", @"late night", @"lazy sunday", @"rainy", @"sunny", @"summer", @"autumn", @"beach", @"sunset"]]];
}
static NSArray<NSString *> *Themes(void) { return @[@"love", @"heartbreak", @"summer", @"friends", @"home", @"family", @"dreams", @"rain", @"money", @"night", @"god", @"christmas"]; }

@implementation YTMUPicker

+ (YTMUPicker *)with:(YTMUVibeQuery *)query songs:(NSArray<YTMUTrack *> *)songs facts:(YTMUPickFacts *)facts usual:(YTMUUsual *)usual {
    YTMUPicker *p = [YTMUPicker new];
    p.usual = usual.songs > 0 ? (NSUInteger)usual.songs : 25;
    p.usualClean = usual.clean; p.usualPlain = usual.plainOrder; p.usualAny = usual.anyVersion; p.usualPerArtist = usual.perArtist;
    YTMUVibeQuery *q = query ? [query copy] : [YTMUVibeQuery defaultQuery];
    if (!query) q.prompt = q.vibeText = @"";
    if (songs.count) { q.everything = !q.countSaid && q.minutes <= 0; q.count = MIN(YTMUMostSongs, songs.count); }
    if (!q.countSaid && !q.minutes && !q.everything) q.count = p.usual;
    p.query = q; p.songs = songs.count ? songs : nil; p.facts = facts; p.past = @[];
    p.first = [p state];
    return p;
}

- (id)copyWithZone:(NSZone *)zone {
    YTMUPicker *p = [[[self class] allocWithZone:zone] init];
    p.usual = self.usual; p.usualClean = self.usualClean; p.usualPlain = self.usualPlain; p.usualAny = self.usualAny; p.usualPerArtist = self.usualPerArtist;
    p.query = [self.query copy]; p.songs = self.songs; p.facts = self.facts; p.past = self.past; p.first = self.first;
    return p;
}

- (YTMUPickState *)state {
    YTMUPickState *s = [YTMUPickState new];
    s.query = self.query; s.songs = self.songs;
    return s;
}
- (void)be:(YTMUPickState *)s { self.query = s.query; self.songs = s.songs; }

- (BOOL)canUndo { return self.past.count > 0; }
- (BOOL)changed { return self.songs.count != self.first.songs.count || ![[self.query dictionaryValue] isEqual:[self.first.query dictionaryValue]]; }
- (void)undo {
    if (!self.past.count) return;
    [self be:self.past.lastObject];
    self.past = [self.past subarrayWithRange:NSMakeRange(0, self.past.count - 1)];
}
- (void)asItWas {
    if (!self.changed) return;
    self.past = [self.past arrayByAddingObject:[self state]];
    [self be:self.first];
}

#pragma mark Changing it

- (YTMUVibeQuery *)query:(YTMUVibeQuery *)q with:(NSDictionary *)settings { return [self query:q with:settings words:YES]; }
// words: takes what goes out of the words they typed as well. Reads those again and again: not for a page full of numbers.
- (YTMUVibeQuery *)query:(YTMUVibeQuery *)q with:(NSDictionary *)settings words:(BOOL)words {
    NSDictionary *was = [q dictionaryValue];
    NSMutableDictionary *d = [[(words ? [YTMUChips change:q with:settings] : [q with:settings]) dictionaryValue] mutableCopy];
    Agree(d, was, settings);
    d[@"typed"] = @"";
    // How many there usually are, when nothing's said of it.
    if (![d[@"count_said"] boolValue] && ![d[@"everything"] boolValue] && [d[@"minutes"] integerValue] <= 0) d[@"count"] = @(self.usual);
    return [YTMUVibeQuery queryWithDictionary:d];
}

// One change. What it can't go with, but for its own place on the page, is off: said by name.
- (NSString *)become:(YTMUVibeQuery *)now drop:(BOOL)drop from:(NSString *)kind side:(NSInteger)side language:(NSString *)language {
    if (!drop && [[now dictionaryValue] isEqual:[self.query dictionaryValue]]) return nil;
    NSArray<YTMUPickWord *> *was = [self words];
    self.past = [self.past arrayByAddingObject:[self state]];
    self.query = now;
    if (drop) self.songs = nil;
    NSMutableSet *are = [NSMutableSet set];
    for (YTMUPickWord *w in [self words]) [are addObject:[w.kind stringByAppendingString:w.text]];
    NSMutableArray<NSString *> *gone = [NSMutableArray array];
    for (YTMUPickWord *w in was) {
        if (([w.kind isEqualToString:kind] && w.side == side) || [are containsObject:[w.kind stringByAppendingString:w.text]]) continue;
        if (language && [w.kind isEqualToString:@"language"] && [w.text isEqualToString:Language(language)]) continue; // came with the kind
        if ([w.kind isEqualToString:@"parts"] && [@[@"music", @"language", @"artist"] containsObject:kind]) continue;   // they're these
        [gone addObject:[NSString stringWithFormat:@"“%@”", w.text]];
    }
    return gone.count ? [NSString stringWithFormat:gone.count == 1 ? @"%@ is off now" : @"%@ are off now", And(gone)] : nil;
}

- (NSDictionary *)settingsOf:(YTMUPick *)pick in:(YTMUVibeQuery *)q { return (pick.make ? pick.make(q) : pick.settings) ?: @{}; }

- (NSString *)tap:(YTMUPick *)pick {
    if (!pick) return nil;
    return [self become:[self query:self.query with:[self settingsOf:pick in:self.query]] drop:pick.drops from:pick.kind side:pick.side language:pick.language];
}

- (NSArray<NSString *> *)settle:(NSString *)key { return Plus(self.query.settled, @[key]); }

- (NSString *)flip:(NSString *)kind {
    BOOL on = ![self line:kind].set;
    NSDictionary *d = [kind isEqualToString:@"explicit"] ? @{@"allow_explicit": @(on), @"settled": self.usualClean ? [self settle:@"allow_explicit"] : self.query.settled ?: @[]}
        : [kind isEqualToString:@"mix"] ? @{@"plain_order": @(!on), @"settled": self.usualPlain ? [self settle:@"plain_order"] : self.query.settled ?: @[]}
        : [kind isEqualToString:@"anyversion"] ? @{@"any_version": @(on), @"settled": self.usualAny ? [self settle:@"any_version"] : self.query.settled ?: @[]}
        : [kind isEqualToString:@"start"] ? @{@"start_known": @(on)} : [kind isEqualToString:@"only"] ? @{@"only_that": @(on)} : nil;
    return d ? [self become:[self query:self.query with:d] drop:NO from:kind side:0 language:nil] : nil;
}

- (void)now:(YTMUVibeQuery *)query { [self become:query drop:NO from:@"songs" side:0 language:nil]; }

- (void)leave:(NSArray<NSString *> *)videoIds {
    YTMUVibeQuery *q = [self.query copy];
    q.leftOut = videoIds;
    [self now:q];
}

- (void)leaveOut:(NSString *)videoId {
    if (!videoId.length) return;
    NSMutableArray<NSString *> *out = [self.query.leftOut ?: @[] mutableCopy];
    if ([out containsObject:videoId]) [out removeObject:videoId]; else [out addObject:videoId];
    [self leave:out];
}

- (void)allBack { [self leave:@[]]; }

- (void)goOnWith:(YTMUVibeQuery *)query { if (query) [self now:[query copy]]; }

- (NSDictionary *)without:(NSString *)kind in:(YTMUVibeQuery *)q {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    void (^none)(NSArray<NSString *> *) = ^(NSArray<NSString *> *keys) { for (NSString *k in keys) d[k] = None()[k]; };
    NSArray<NSDictionary *> *parts = Parts(q);
    NSArray *(^terms)(BOOL (^)(NSString *)) = ^NSArray *(BOOL (^mine)(NSString *)) {
        NSMutableArray *left = [NSMutableArray array];
        for (NSString *t in q.excludeTerms) if (!mine(t)) [left addObject:t];
        return left;
    };
    if ([kind isEqualToString:@"music"]) {
        if (Say(parts, @"genres")) [d addEntriesFromDictionary:WithParts(q, @[], NO)];
        none(@[@"genres", @"styles", @"exclude_genres"]);
        d[@"exclude_terms"] = terms(^BOOL(NSString *t) { return [YTMUVocabulary styleNamed:t] != nil; });
    } else if ([kind isEqualToString:@"language"]) {
        if (Say(parts, @"languages")) [d addEntriesFromDictionary:Say(parts, @"genres") ? Toggle(q, @"languages", AllOf(parts, @"languages")[0], @"") : WithParts(q, @[], NO)];
        none(@[@"languages", @"exclude_languages"]);
    } else if ([kind isEqualToString:@"artist"]) {
        if (Say(parts, @"artists")) [d addEntriesFromDictionary:WithParts(q, @[], NO)];
        none(@[@"artists", @"seeds", @"similar_artists", @"exclude_artists"]);
    } else if ([kind isEqualToString:@"feel"]) none(@[@"moods", @"energy", @"valence", @"min_valence", @"max_energy", @"min_tempo", @"max_tempo"]);
    else if ([kind isEqualToString:@"voice"]) none(@[@"vocals"]);
    else if ([kind isEqualToString:@"songs"]) { none(@[@"discovery", @"new_asked", @"favorites", @"forgotten"]); d[@"left_out"] = @[]; d[@"sources"] = @(YTMULibrarySourceBoth); }
    else if ([kind isEqualToString:@"length"]) { none(@[@"minutes", @"count_said", @"everything"]); d[@"count"] = @(self.usual); }
    else if ([kind isEqualToString:@"limit"]) { none(@[@"per_artist"]); d[@"settled"] = Less(q.settled, @[@"per_artist"]); }
    else if ([kind isEqualToString:@"years"]) none(@[@"year_from", @"year_to"]);
    else if ([kind isEqualToString:@"speed"]) d[@"min_tempo"] = d[@"max_tempo"] = @0;
    else if ([kind isEqualToString:@"each"]) none(@[@"min_seconds", @"max_seconds"]);
    else if ([kind isEqualToString:@"known"]) none(@[@"popularity"]);
    else if ([kind isEqualToString:@"version"]) { none(@[@"versions"]); d[@"exclude_terms"] = terms(^BOOL(NSString *t) { return ![t hasPrefix:@"about:"] && ![YTMUVocabulary styleNamed:t]; }); }
    else if ([kind isEqualToString:@"about"]) { none(@[@"themes"]); d[@"exclude_terms"] = terms(^BOOL(NSString *t) { return [t hasPrefix:@"about:"]; }); }
    else if ([kind isEqualToString:@"shape"]) none(@[@"arc", @"stages"]);
    else if ([kind isEqualToString:@"parts"]) {
        YTMUPick *flat = [self partPicks:q].firstObject;
        return flat && [flat.text isEqualToString:@"As they come"] ? flat.settings : WithParts(q, @[], NO);
    }
    return d;
}

- (NSString *)clear:(NSString *)kind { return [self become:[self query:self.query with:[self without:kind in:self.query]] drop:NO from:kind side:0 language:nil]; }

- (NSString *)take:(YTMUPickWay *)way { return way ? [self become:way.query drop:way.drops from:nil side:0 language:nil] ? nil : nil : nil; }

#pragma mark Its words

- (NSArray<YTMUPickWord *> *)words {
    YTMUVibeQuery *q = self.query;
    NSMutableArray<YTMUPickWord *> *out = [NSMutableArray array];
    void (^add)(NSString *, NSInteger, NSString *) = ^(NSString *kind, NSInteger side, NSString *text) {
        if (!text.length) return;
        YTMUPickWord *w = [YTMUPickWord new];
        w.kind = kind; w.side = side; w.text = text;
        [out addObject:w];
    };
    for (NSString *m in MarksIn(q)) add(@"music", 0, Called(m, NO));
    for (NSString *g in q.excludeGenres) add(@"music", 1, [@"Not " stringByAppendingString:Inside(Called(Mark(g, nil), YES))]);
    for (NSString *m in q.moods) add(@"feel", 0, Upper([YTMUChips word:m in:q]) ?: MoodName(m));
    YTMUChip *energy = [YTMUChips chip:@"energy" in:q usual:self.usual];
    if (energy.without) add(@"feel", 0, energy.text);
    if (q.minValence >= 0) add(@"feel", 1, @"Not sad");
    if (q.maxEnergy >= 0) add(@"feel", 1, @"Not loud");
    YTMUChip *voice = [YTMUChips chip:@"voice" in:q usual:self.usual];
    if (voice.without) for (YTMUChoice *c in voice.choices) if (c.chosen) add(@"voice", 0, c.text);
    for (NSString *l in Anywhere(q, @"languages")) add(@"language", 0, Language(l));
    for (NSString *l in q.excludeLanguages) add(@"language", 1, [@"Not " stringByAppendingString:Language(l)]);
    if (self.songs) add(@"songs", 0, self.songs.count == 1 ? @"This song" : [NSString stringWithFormat:@"These %lu songs", (unsigned long)self.songs.count]);
    else if ((q.sources & YTMULibrarySourceBoth) == YTMULibrarySourceLiked) add(@"songs", 0, @"Only liked");
    else if ((q.sources & YTMULibrarySourceBoth) == YTMULibrarySourceHistory) add(@"songs", 0, @"Only played");
    if (q.favorites) add(@"songs", 0, @"My favourites");
    if (q.forgotten) add(@"songs", 0, @"Not played lately");
    if (self.fresh) {
        double n = q.discovery;
        add(@"songs", 0, !q.newAsked ? @"Some new" : n > 0.99 ? @"All new" : Same(n, 0.5) ? @"Half new" : Same(n, 0.75) ? @"Mostly new" : [NSString stringWithFormat:@"%.0f%% new", n * 100]);
    }
    if (q.leftOut.count) add(@"songs", 0, [NSString stringWithFormat:@"%lu left out", (unsigned long)q.leftOut.count]);
    if (q.minutes > 0) add(@"length", 0, [YTMUChips lengthOf:q.minutes]);
    else if (q.everything) add(@"length", 0, @"All that fit");
    else if (q.countSaid) add(@"length", 0, Many(q.count));
    for (NSString *a in Anywhere(q, @"artists")) add(@"artist", 0, a);
    for (NSString *a in q.seeds) add(@"artist", 1, [@"Like " stringByAppendingString:a]);
    for (NSString *a in q.excludeArtists) add(@"artist", 2, [@"Not " stringByAppendingString:[self spelled:a]]);
    if (q.perArtist > 0) add(@"limit", 0, [NSString stringWithFormat:@"At most %ld", (long)q.perArtist]);
    else if ([q.settled containsObject:@"per_artist"]) add(@"limit", 0, @"Any number");
    YTMUChip *(^chip)(NSString *) = ^YTMUChip *(NSString *kind) { YTMUChip *c = [YTMUChips chip:kind in:q usual:self.usual]; return c.without ? c : nil; };
    add(@"years", 0, chip(@"years").text); add(@"speed", 0, chip(@"speed").text);
    if (q.versions.count) {
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *v in q.versions) [names addObject:VersionName(v).lowercaseString];
        add(@"version", 0, [@"Only " stringByAppendingString:And(names)]);
    }
    for (NSString *t in q.excludeTerms) {
        if ([t hasPrefix:@"about:"]) add(@"about", 1, [@"Not about " stringByAppendingString:[t substringFromIndex:6]]);
        else if ([YTMUVocabulary styleNamed:t]) add(@"music", 1, [@"Not " stringByAppendingString:Inside(Called(Mark(t, nil), YES))]);
        else add(@"version", 1, [@"No " stringByAppendingString:VersionName(t).lowercaseString]);
    }
    if (q.popularity.length) add(@"known", 0, [q.popularity isEqualToString:@"hits"] ? @"Hits" : @"Hidden gems");
    for (NSString *t in q.themes) add(@"about", 0, Upper(t));
    if (!q.stages.count) add(@"shape", 0, chip(@"shape").text);
    add(@"parts", 0, [self partsText]);
    add(@"each", 0, chip(@"each").text);
    return out;
}

// An artist read in small letters, as their music has the name.
- (NSString *)spelled:(NSString *)artist {
    if (![artist isEqualToString:artist.lowercaseString]) return artist;
    for (YTMUTrack *t in self.facts.artists) { NSString *by = [t.artist componentsSeparatedByString:@" · "].firstObject; if ([by.lowercaseString isEqualToString:artist]) return by; }
    return [YTMUArtistNames artistNamed:artist loosely:NO] ?: artist.capitalizedString;
}

- (BOOL)fresh { return (self.query.sources & YTMULibrarySourceEverywhere) && self.query.discovery > 0; }

- (NSString *)partsText {
    YTMUVibeQuery *q = self.query;
    if (q.shares.count) return Upper([YTMUChips chip:@"parts" in:q usual:self.usual].text);
    if (!q.stages.count) return nil;
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *p in q.stages) [names addObject:[YTMUChips nameOfPart:p]];
    return Upper([names componentsJoinedByString:@", then "]);
}

- (NSString *)says {
    NSMutableDictionary<NSString *, NSMutableArray *> *by = [NSMutableDictionary dictionary];
    for (YTMUPickWord *w in [self words]) {
        NSString *k = w.side ? [w.kind stringByAppendingFormat:@"%ld", (long)w.side] : w.kind;
        if (!by[k]) by[k] = [NSMutableArray array];
        [by[k] addObject:w.text];
    }
    NSString *kinds = And(by[@"music"]);
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *s) { if (s.length) [out addObject:s]; };
    add(kinds);
    BOOL said = kinds.length > 0; // in the kinds' names
    for (NSString *l in by[@"language"]) said = said && [kinds rangeOfString:l].location != NSNotFound;
    if (!said) add(And(by[@"language"]));
    for (NSString *k in @[@"feel", @"voice", @"years", @"speed", @"version", @"known"]) for (NSString *t in by[k]) add(Inside(t));
    if (by[@"about"]) add([@"about " stringByAppendingString:And([by[@"about"] valueForKey:@"lowercaseString"])]);
    if (by[@"artist"]) add([@"by " stringByAppendingString:And(by[@"artist"])]);
    for (NSString *t in by[@"artist1"]) add(Inside(t));
    for (NSString *t in by[@"songs"]) if ([@[@"My favourites", @"Not played lately"] containsObject:t]) add(Inside(t));
    for (NSString *k in @[@"music1", @"feel1", @"language1", @"artist2", @"version1", @"about1"]) for (NSString *t in by[k]) add(Inside(t));
    return out.count ? Upper([out componentsJoinedByString:@", "]) : nil;
}

#pragma mark Lines

- (NSArray<NSArray<YTMUPickLine *> *> *)lines {
    static NSArray<NSArray *> *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        // section, kind, title, icon, when it says nothing
        all = @[@[@0, @"music", @"Kind", @"music.note", @"Any"], @[@0, @"feel", @"Feel", @"smiley", @"Any"], @[@0, @"voice", @"Singing", @"music.mic", @"Any"], @[@0, @"language", @"Language", @"globe", @"Any"],
                @[@0, @"parts", @"How much of each", @"chart.pie", @"As they come"], @[@0, @"songs", @"Songs", @"music.note.list", @"Only mine"], @[@0, @"length", @"Length", @"clock", @""],
                @[@1, @"artist", @"Artists", @"person.2", @"Anyone"], @[@1, @"limit", @"Songs per artist", @"person.crop.square", @"Any"], @[@1, @"years", @"Years", @"calendar", @"Any"], @[@1, @"speed", @"Speed", @"metronome", @"Any"],
                @[@1, @"version", @"Versions", @"square.on.square", @"Any"], @[@1, @"known", @"Hits or hidden", @"star", @"Any"], @[@1, @"about", @"What it's about", @"text.bubble", @"Anything"],
                @[@1, @"shape", @"How it moves", @"waveform.path", @"Steady"], @[@1, @"each", @"Each song's length", @"timer", @"Any"],
                @[@2, @"explicit", @"Explicit songs", @"e.square"], @[@2, @"start", @"Start with one I know", @"play.circle"], @[@2, @"mix", @"In an order that mixes well", @"arrow.right.arrow.left"],
                @[@2, @"anyversion", @"Remixes and live among new songs", @"shuffle"], @[@2, @"only", @"Shorter, but only what surely fits", @"checkmark.seal"]];
    });
    NSMutableDictionary<NSString *, NSMutableArray *> *by = [NSMutableDictionary dictionary];
    for (YTMUPickWord *w in [self words]) { if (!by[w.kind]) by[w.kind] = [NSMutableArray array]; [by[w.kind] addObject:w]; }
    NSDictionary *on = @{@"explicit": @(self.query.allowExplicit && !(self.usualClean && ![self.query.settled containsObject:@"allow_explicit"])), @"start": @(self.query.startKnown), @"only": @(self.query.onlyThat),
                         @"mix": @(!self.query.plainOrder && !(self.usualPlain && ![self.query.settled containsObject:@"plain_order"])),
                         @"anyversion": @(self.query.anyVersion || (self.usualAny && ![self.query.settled containsObject:@"any_version"]))};
    NSArray<NSMutableArray *> *out = @[[NSMutableArray array], [NSMutableArray array], [NSMutableArray array]];
    for (NSArray *a in all) {
        NSString *kind = a[1];
        if ([kind isEqualToString:@"anyversion"] && (!self.fresh || self.query.versions.count)) continue;
        if ([kind isEqualToString:@"parts"] && [self partsOf:self.query].count < 2) continue;
        YTMUPickLine *l = [YTMUPickLine new];
        l.kind = kind; l.title = a[2]; l.icon = a[3]; l.onOff = a.count == 4;
        if (l.onOff) { l.set = [on[kind] boolValue]; l.value = l.set ? @"On" : @"Off"; }
        else {
            NSMutableArray<NSString *> *texts = [NSMutableArray array];
            for (YTMUPickWord *w in by[kind]) [texts addObject:texts.count ? Inside(w.text) : w.text];
            l.set = texts.count > 0;
            l.value = l.set ? [texts componentsJoinedByString:@", "] : [kind isEqualToString:@"length"] ? Many(self.usual)
                : [kind isEqualToString:@"limit"] && self.usualPerArtist > 0 ? [NSString stringWithFormat:@"At most %ld", (long)self.usualPerArtist] : a[4];
        }
        [out[[a[0] integerValue]] addObject:l];
    }
    return out;
}

- (YTMUPickLine *)line:(NSString *)kind {
    for (NSArray<YTMUPickLine *> *section in self.lines) for (YTMUPickLine *l in section) if ([l.kind isEqualToString:kind]) return l;
    return nil;
}

#pragma mark Pages

static YTMUPick *Pick(NSString *kind, NSString *text, BOOL on, NSDictionary *settings) {
    YTMUPick *p = [YTMUPick new];
    p.kind = kind; p.text = text; p.chosen = on; p.settings = settings;
    return p;
}
static YTMUPick *PickOf(NSString *kind, NSString *text, BOOL on, NSDictionary *(^make)(YTMUVibeQuery *q)) {
    YTMUPick *p = Pick(kind, text, on, nil);
    p.make = make;
    return p;
}
// One more in a list of the request, or one less.
static YTMUPick *Listed(NSString *kind, NSString *text, NSArray<NSString *> *on, NSString *key, NSString *value) {
    return PickOf(kind, text, In(on, value), ^NSDictionary *(YTMUVibeQuery *q) { return @{key: Flip([q dictionaryValue][key], value)}; });
}

// The choices of a chip of which one can be on, "Any" before them.
- (YTMUPickGroup *)group:(NSString *)title chip:(NSString *)chip kind:(NSString *)kind any:(NSString *)any counts:(BOOL)counts {
    YTMUChip *c = [YTMUChips chip:chip in:self.query usual:self.usual];
    NSMutableArray<YTMUPick *> *picks = [NSMutableArray array];
    BOOL on = NO;
    for (YTMUChoice *x in c.choices) {
        BOOL chosen = x.chosen && (c.without || [chip isEqualToString:@"shape"]);
        on = on || chosen;
        [picks addObject:Pick(kind, x.text, chosen, chosen && c.without ? c.without : x.settings)];
    }
    if (any) [picks insertObject:Pick(kind, any, !on, c.without ?: @{}) atIndex:0];
    for (YTMUPick *p in picks) p.counts = counts;
    return [YTMUPickGroup title:title picks:picks several:NO];
}

- (YTMUPickSide *)side:(NSString *)name number:(NSInteger)n of:(NSString *)kind groups:(NSArray<YTMUPickGroup *> *)groups hint:(NSString *)hint {
    YTMUPickSide *s = [YTMUPickSide new];
    s.name = name; s.number = n; s.kind = kind; s.hint = hint;
    NSMutableArray<YTMUPickGroup *> *some = [NSMutableArray array];
    for (YTMUPickGroup *g in groups) if (g.picks.count) [some addObject:g];
    for (NSUInteger i = 0; i < some.count; i++) for (YTMUPick *p in some[i].picks) { p.side = n; p.group = (NSInteger)i; p.several = some[i].several; }
    if (some.count == 2 && [some[0].title isEqualToString:@"Everything else"]) some[0].title = nil;
    if (some.count == 1 && [some[0].title isEqualToString:@"Everything else"]) some[0].title = nil;
    s.groups = some;
    return s;
}

- (NSArray<YTMUPickSide *> *)kindSides {
    YTMUVibeQuery *q = self.query;
    NSArray<NSString *> *on = MarksIn(q), *yours = self.facts.kinds ?: @[];
    // What's on is always there to take off, wherever it came from.
    NSMutableArray<NSString *> *first = [yours mutableCopy];
    if (yours.count) for (NSString *m in on) if (![first containsObject:m]) [first addObject:m];
    NSMutableArray<NSString *> *rest = [NSMutableArray array], *all = [NSMutableArray array];
    for (NSString *g in YTMUVocabulary.genres) if (![g isEqualToString:@"hip hop"]) [all addObject:g];
    for (YTMUStyle *s in YTMUVocabulary.styles) if (![all containsObject:s.name]) [all addObject:s.name];
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    for (NSString *k in all) names[k] = Called(Mark(k, nil), NO);
    [all sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [names[a] caseInsensitiveCompare:names[b]]; }];
    for (NSString *k in all) if (![first containsObject:Mark(k, nil)]) [rest addObject:Mark(k, nil)];
    if (!yours.count) for (NSString *m in on) if (![rest containsObject:m]) [rest insertObject:m atIndex:0];
    NSArray<YTMUPick *> *(^picks)(NSArray<NSString *> *) = ^NSArray<YTMUPick *> *(NSArray<NSString *> *marks) {
        NSMutableArray<YTMUPick *> *out = [NSMutableArray array];
        for (NSString *m in marks) { YTMUPick *p = PickOf(@"music", Called(m, NO), [on containsObject:m], ^NSDictionary *(YTMUVibeQuery *was) { return ToggleKind(was, m); }); p.language = LanguageOf(m); p.counts = YES; [out addObject:p]; }
        return out;
    };
    NSArray<YTMUPick *> *(^outs)(NSArray<NSString *> *) = ^NSArray<YTMUPick *> *(NSArray<NSString *> *marks) {
        NSMutableArray<YTMUPick *> *out = [NSMutableArray array];
        for (NSString *m in marks) {
            if (LanguageOf(m)) continue; // "no Sinhala dance" can't be asked for yet
            NSString *k = KindOf(m), *key = [YTMUVocabulary styleNamed:k] ? @"exclude_terms" : @"exclude_genres";
            [out addObject:Listed(@"music", names[k] ?: Called(m, NO), [key isEqualToString:@"exclude_terms"] ? q.excludeTerms : q.excludeGenres, key, k)];
        }
        return out;
    };
    return @[[self side:@"Put in" number:0 of:@"music" groups:@[[YTMUPickGroup title:@"Yours" picks:yours.count ? picks(first) : @[] several:YES], [YTMUPickGroup title:@"Everything else" picks:picks(rest) several:YES]] hint:@"Another kind, like soft rock"],
             [self side:@"Leave out" number:1 of:@"music" groups:@[[YTMUPickGroup title:@"Yours" picks:yours.count ? outs(first) : @[] several:YES], [YTMUPickGroup title:@"Everything else" picks:outs(rest) several:YES]] hint:@"Another kind, like drill"]];
}

- (NSArray<YTMUPickSide *> *)feelSides {
    YTMUVibeQuery *q = self.query;
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    for (NSString *m in q.moods) if (!In(labels, m)) [labels addObject:m];
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) if (!In(labels, f.label)) [labels addObject:f.label.lowercaseString];
    NSMutableArray<YTMUPickGroup *> *groups = [NSMutableArray array];
    YTMUPickGroup *energy = [self group:@"Energy" chip:@"energy" kind:@"feel" any:@"Any energy" counts:YES];
    YTMUPick *(^mood)(NSString *) = ^YTMUPick *(NSString *m) {
        NSString *theirs = In(q.moods, m) ? Upper([YTMUChips word:m in:q]) : nil;
        if (In([energy.picks valueForKey:@"text"], theirs)) theirs = nil; // "high energy" is a level here
        YTMUPick *p = PickOf(@"feel", theirs ?: MoodName(m), In(q.moods, m), ^NSDictionary *(YTMUVibeQuery *was) { return [YTMUChips feelings:Flip(was.moods, m) in:was]; });
        p.counts = YES;
        return p;
    };
    for (NSArray *g in MoodGroups()) {
        NSMutableArray<YTMUPick *> *picks = [NSMutableArray array];
        for (NSString *m in g[1]) if (In(labels, m)) { [picks addObject:mood(m)]; [labels removeObject:Less(labels, Less(labels, @[m]))[0]]; }
        [groups addObject:[YTMUPickGroup title:g[0] picks:picks several:YES]];
    }
    NSMutableArray<YTMUPick *> *more = [groups[0].picks mutableCopy];
    for (NSString *m in labels) [more addObject:mood(m)];
    groups[0].picks = more;
    if (!q.stages.count) [groups insertObject:energy atIndex:1];
    static NSDictionary *not; static dispatch_once_t once;
    dispatch_once(&once, ^{ not = @{@"min_valence": @(Read(@"nothing sad").minValence), @"max_energy": @(Read(@"nothing too loud").maxEnergy)}; });
    YTMUPick *(^out)(NSString *, NSString *, BOOL) = ^YTMUPick *(NSString *name, NSString *key, BOOL on) {
        return PickOf(@"feel", name, on, ^NSDictionary *(YTMUVibeQuery *was) { return @{key: [[was dictionaryValue][key] doubleValue] >= 0 ? @-1 : not[key]}; });
    };
    YTMUPick *sad = out(@"Sad songs", @"min_valence", q.minValence >= 0), *loud = out(@"Loud and wild ones", @"max_energy", q.maxEnergy >= 0);
    return @[[self side:@"Put in" number:0 of:@"feel" groups:groups hint:@"In your own words"],
             [self side:@"Leave out" number:1 of:@"feel" groups:@[[YTMUPickGroup title:nil picks:@[sad, loud] several:YES]] hint:@"Something else, like slow ones"]];
}

- (NSArray<YTMUPickSide *> *)languageSides {
    YTMUVibeQuery *q = self.query;
    NSArray<NSString *> *on = Anywhere(q, @"languages");
    NSArray<NSString *> *all = [YTMUVocabulary.languageNames keysSortedByValueUsingSelector:@selector(compare:)];
    NSMutableArray<YTMUPickSide *> *sides = [NSMutableArray array];
    for (NSInteger n = 0; n < 2; n++) {
        NSArray<NSString *> *chosen = n ? q.excludeLanguages : on, *yours = self.facts.languages ?: @[];
        if (yours.count) yours = Plus(yours, chosen);
        NSArray<YTMUPick *> *(^picks)(NSArray<NSString *> *) = ^NSArray<YTMUPick *> *(NSArray<NSString *> *codes) {
            NSMutableArray<YTMUPick *> *out = [NSMutableArray array];
            for (NSString *l in codes) {
                YTMUPick *p = n ? Listed(@"language", Language(l), chosen, @"exclude_languages", l) : PickOf(@"language", Language(l), In(chosen, l), ^NSDictionary *(YTMUVibeQuery *was) { return Toggle(was, @"languages", l, Language(l)); });
                p.counts = !n;
                [out addObject:p];
            }
            return out;
        };
        [sides addObject:[self side:n ? @"Leave out" : @"Only" number:n of:@"language" groups:@[[YTMUPickGroup title:@"Yours" picks:picks(yours) several:YES], [YTMUPickGroup title:@"Everything else" picks:picks(Less(all, yours)) several:YES]] hint:@"Another language"]];
    }
    return sides;
}

- (NSArray<YTMUPickSide *> *)songSides {
    YTMUVibeQuery *q = self.query;
    NSUInteger from = self.songs ? 0 : q.sources & YTMULibrarySourceBoth, more = q.sources & YTMULibrarySourceEverywhere;
    NSMutableArray<YTMUPick *> *which = [NSMutableArray array];
    if (self.songs) [which addObject:Pick(@"songs", self.songs.count == 1 ? @"This song" : [NSString stringWithFormat:@"These %lu songs", (unsigned long)self.songs.count], YES, @{})];
    for (NSArray *a in @[@[@"Liked and played", @(YTMULibrarySourceBoth)], @[@"Only liked", @(YTMULibrarySourceLiked)], @[@"Only played", @(YTMULibrarySourceHistory)]]) {
        NSUInteger s = [a[1] unsignedIntegerValue];
        YTMUPick *p = Pick(@"songs", a[0], from == s, @{@"sources": @((from == s ? YTMULibrarySourceBoth : s) | more)});
        p.drops = self.songs != nil; p.counts = YES;
        [which addObject:p];
    }
    NSDictionary *mineOnly = @{@"sources": @(q.sources & ~YTMULibrarySourceEverywhere), @"discovery": @0, @"new_asked": @NO};
    NSMutableArray<YTMUPick *> *news = [NSMutableArray arrayWithObject:Pick(@"songs", @"None", !self.fresh, mineOnly)];
    BOOL found = NO;
    for (NSArray *a in @[@[@"Some", @0.4], @[@"Half", @0.5], @[@"Most", @0.75], @[@"All of them", @1]]) {
        BOOL some = news.count == 1, on = self.fresh && !found && (some ? !q.newAsked : q.newAsked && Same(q.discovery, [a[1] doubleValue]));
        found = found || on;
        NSMutableDictionary *d = [@{@"discovery": a[1], @"new_asked": @(!some), @"sources": @(q.sources | YTMULibrarySourceEverywhere)} mutableCopy];
        if (!some) { d[@"favorites"] = @NO; d[@"forgotten"] = @NO; }
        [news addObject:Pick(@"songs", a[0], on, on ? mineOnly : d)];
    }
    NSMutableArray<YTMUPick *> *mine = [NSMutableArray array];
    BOOL some = q.favorites || q.forgotten;
    for (NSArray *a in @[@[@"Any", @"", @(!some)], @[@"My favourites", @"favorites", @(q.favorites)], @[@"Not played lately", @"forgotten", @(q.forgotten)]]) {
        NSMutableDictionary *d = [@{@"favorites": @NO, @"forgotten": @NO} mutableCopy];
        if ([a[1] length] && ![a[2] boolValue]) { [d addEntriesFromDictionary:mineOnly]; d[a[1]] = @YES; }
        YTMUPick *p = Pick(@"songs", a[0], [a[2] boolValue], d); p.counts = YES;
        [mine addObject:p];
    }
    return @[[self side:@"Songs" number:0 of:@"songs" groups:@[[YTMUPickGroup title:@"From" picks:which several:NO], [YTMUPickGroup title:@"New to you" picks:news several:NO], [YTMUPickGroup title:@"Of mine" picks:mine several:NO]] hint:@"Something else, like 30% new"]];
}

- (NSArray<YTMUPickSide *> *)lengthSides {
    YTMUVibeQuery *q = self.query;
    NSDictionary *none = [self without:@"length" in:q];
    NSMutableArray<YTMUPick *> *times = [NSMutableArray array], *counts = [NSMutableArray array];
    NSMutableArray<NSNumber *> *minutes = [@[@30, @45, @60, @90, @120, @180, @480] mutableCopy], *songs = [@[@10, @25, @50, @100, @200] mutableCopy];
    if (q.minutes > 0 && ![minutes containsObject:@(q.minutes)]) { [minutes addObject:@(q.minutes)]; [minutes sortUsingSelector:@selector(compare:)]; }
    BOOL counted = q.minutes <= 0 && !q.everything;
    NSUInteger n = q.countSaid ? q.count : self.usual;
    if (counted && ![songs containsObject:@(n)]) { [songs addObject:@(n)]; [songs sortUsingSelector:@selector(compare:)]; }
    for (NSNumber *m in minutes) {
        BOOL on = q.minutes == m.integerValue;
        [times addObject:Pick(@"length", m.integerValue == 480 ? @"All night" : [YTMUChips lengthOf:m.integerValue], on, on ? none : [YTMUChips minutes:m.integerValue])];
    }
    for (NSNumber *c in songs) {
        BOOL on = counted && c.unsignedIntegerValue == n;
        [counts addObject:Pick(@"length", Many(c.unsignedIntegerValue), on, on ? none : c.unsignedIntegerValue == self.usual ? none : [YTMUChips songs:c.unsignedIntegerValue])];
    }
    [counts addObject:Pick(@"length", @"All that fit", q.minutes <= 0 && q.everything, q.everything ? none : [YTMUChips songs:0])];
    return @[[self side:@"Length" number:0 of:@"length" groups:@[[YTMUPickGroup title:@"Time" picks:times several:NO], [YTMUPickGroup title:@"Songs" picks:counts several:NO]] hint:@"Another length, like 75 minutes or 40 songs"]];
}

- (NSArray<YTMUPickSide *> *)artistSides {
    YTMUVibeQuery *q = self.query;
    NSMutableArray<YTMUPickSide *> *sides = [NSMutableArray array];
    NSArray<NSArray *> *all = @[@[@"Only", @"artists", Anywhere(q, @"artists"), @"Another artist"], @[@"Like", @"seeds", q.seeds ?: @[], @"A song or an artist"], @[@"Leave out", @"exclude_artists", q.excludeArtists ?: @[], @"Another artist"]];
    for (NSUInteger n = 0; n < all.count; n++) {
        NSString *key = all[n][1];
        NSArray<NSString *> *on = all[n][2];
        NSMutableArray<YTMUPick *> *picks = [NSMutableArray array];
        NSMutableArray<NSString *> *there = [NSMutableArray array];
        void (^add)(NSString *, YTMUTrack *) = ^(NSString *name, YTMUTrack *song) {
            if (!name.length || In(there, name)) return;
            [there addObject:name];
            YTMUPick *p = PickOf(@"artist", name, In(on, name), ^NSDictionary *(YTMUVibeQuery *was) {
                NSMutableDictionary *d = [n ? @{key: Flip([was dictionaryValue][key], name)} : Toggle(was, key, name, name) mutableCopy];
                if (n == 1 && ![d[key] count]) d[@"similar_artists"] = @[];
                return d;
            });
            p.track = song; p.counts = n == 0;
            [picks addObject:p];
        };
        NSMutableDictionary<NSString *, YTMUTrack *> *songs = [NSMutableDictionary dictionary];
        for (YTMUTrack *t in self.facts.artists) { NSString *by = [t.artist componentsSeparatedByString:@" · "].firstObject; if (by.length) songs[by.lowercaseString] = t; }
        for (NSString *name in on) if (!songs[name.lowercaseString]) add([self spelled:name], nil);
        for (YTMUTrack *t in self.facts.artists) add([t.artist componentsSeparatedByString:@" · "].firstObject, t);
        [sides addObject:[self side:all[n][0] number:(NSInteger)n of:@"artist" groups:@[[YTMUPickGroup title:@"Yours" picks:picks several:YES]] hint:all[n][3]]];
    }
    return sides;
}

- (NSArray<YTMUPickSide *> *)limitSides {
    NSInteger now = self.query.perArtist > 0 ? self.query.perArtist : [self.query.settled containsObject:@"per_artist"] ? 0 : self.usualPerArtist;
    NSMutableArray<NSNumber *> *numbers = [@[@1, @2, @3, @5, @10] mutableCopy];
    if (now > 0 && ![numbers containsObject:@(now)]) { [numbers addObject:@(now)]; [numbers sortUsingSelector:@selector(compare:)]; }
    NSDictionary *any = self.usualPerArtist > 0 ? @{@"per_artist": @0, @"settled": [self settle:@"per_artist"]} : @{@"per_artist": @0};
    NSMutableArray<YTMUPick *> *picks = [NSMutableArray arrayWithObject:Pick(@"limit", @"Any number", now == 0, any)];
    for (NSNumber *n in numbers) {
        BOOL on = now == n.integerValue;
        [picks addObject:Pick(@"limit", n.stringValue, on, on ? any : @{@"per_artist": n, @"settled": Less(self.query.settled, @[@"per_artist"])})];
    }
    for (YTMUPick *p in picks) p.counts = YES;
    return @[[self side:@"At most" number:0 of:@"limit" groups:@[[YTMUPickGroup title:nil picks:picks several:NO]] hint:@"Another number"]];
}

- (NSArray<YTMUPickSide *> *)versionSides {
    YTMUVibeQuery *q = self.query;
    NSMutableArray<YTMUPick *> *in = [NSMutableArray array], *out = [NSMutableArray array];
    NSMutableArray<NSString *> *not = [NSMutableArray array];
    for (NSString *t in q.excludeTerms) if (![t hasPrefix:@"about:"] && ![YTMUVocabulary styleNamed:t]) [not addObject:t];
    for (NSArray *v in VersionsWith(q.versions)) { YTMUPick *p = Listed(@"version", v[1], q.versions, @"versions", v[0]); p.counts = YES; [in addObject:p]; }
    for (NSArray *v in VersionsWith(not)) [out addObject:Listed(@"version", v[1], q.excludeTerms, @"exclude_terms", v[0])];
    return @[[self side:@"Only" number:0 of:@"version" groups:@[[YTMUPickGroup title:nil picks:in several:YES]] hint:@"Another version, like karaoke"],
             [self side:@"Leave out" number:1 of:@"version" groups:@[[YTMUPickGroup title:nil picks:out several:YES]] hint:@"Something in the title, like karaoke"]];
}

- (NSArray<YTMUPickSide *> *)aboutSides {
    YTMUVibeQuery *q = self.query;
    NSMutableArray<NSString *> *not = [NSMutableArray array];
    for (NSString *t in q.excludeTerms) if ([t hasPrefix:@"about:"]) [not addObject:[t substringFromIndex:6]];
    NSMutableArray<YTMUPick *> *in = [NSMutableArray array], *out = [NSMutableArray array];
    for (NSString *t in Plus(Less(q.themes, Themes()), Themes())) [in addObject:Listed(@"about", Upper(t), q.themes, @"themes", t)];
    for (NSString *t in Plus(Less(not, Themes()), Themes())) [out addObject:Listed(@"about", Upper(t), q.excludeTerms, @"exclude_terms", [@"about:" stringByAppendingString:t])];
    return @[[self side:@"About" number:0 of:@"about" groups:@[[YTMUPickGroup title:nil picks:in several:YES]] hint:@"Something else, like the sea"],
             [self side:@"Not about" number:1 of:@"about" groups:@[[YTMUPickGroup title:nil picks:out several:YES]] hint:@"Something else, like the sea"]];
}

// The parts there are, or would be: each kind of a list that has two or more.
- (NSArray<NSDictionary *> *)partsOf:(YTMUVibeQuery *)q {
    if (Parts(q)) return Parts(q);
    NSArray<NSString *> *marks = MarksIn(q);
    if (marks.count < 2 || marks.count > kMostParts) return nil;
    NSMutableArray<NSString *> *plain = [NSMutableArray array];
    for (NSString *l in q.languages) if (!YTMUHasOwnScene(l)) [plain addObject:l];
    BOOL one = q.languages.count == 1; // said of the whole list
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *m in marks) [out addObject:PartFor(m, one ? nil : LanguageOf(m) ? @[LanguageOf(m)] : plain, 1.0 / marks.count)];
    return out;
}

// As they come, or shared out.
- (NSArray<YTMUPick *> *)partPicks:(YTMUVibeQuery *)q {
    NSArray<NSDictionary *> *parts = [self partsOf:q];
    BOOL flat = !Parts(q), staged = q.stages.count > 0;
    if (parts.count < 2) return @[];
    NSMutableArray<YTMUPick *> *picks = [NSMutableArray array];
    BOOL kinds = YES; NSArray<NSString *> *marks = @[];
    for (NSDictionary *p in parts) {
        for (NSString *k in YTMUVibeQuery.partKeys) if (p[k] && ![KindKeys() containsObject:k]) kinds = NO;
        if (!p[@"genres"] || p[@"new"] || p[@"known"]) kinds = NO;
        if (kinds) marks = Plus(marks, flat ? @[] : MarksOfPart(q, p));
    }
    NSMutableArray<NSString *> *plain = [NSMutableArray array];
    for (NSString *l in Anywhere(q, @"languages")) if (!YTMUHasOwnScene(l)) [plain addObject:l];
    NSDictionary *together = flat ? @{} : kinds ? Together(marks, plain) : nil;
    if (together) {
        NSMutableDictionary *d = [together mutableCopy];
        if (!flat) { d[@"shares"] = @[]; d[@"stages"] = @[]; }
        [picks addObject:Pick(@"parts", @"As they come", flat, d)];
    }
    double most = 0, sum = 0; NSUInteger biggest = 0;
    for (NSUInteger i = 0; i < parts.count; i++) { double s = [parts[i][@"share"] doubleValue]; sum += s; if (s > most + 0.01) { most = s; biggest = i; } }
    double n = parts.count;
    BOOL same = !flat && most < sum / n + 0.02;
    [picks addObject:Pick(@"parts", @"The same of each", same, WithParts(q, Shared(parts, ^double(NSUInteger i) { return 1 / n; }), staged))];
    for (NSUInteger i = 0; i < parts.count; i++) {
        double big = parts.count == 2 ? 0.7 : 0.5;
        [picks addObject:Pick(@"parts", [@"More " stringByAppendingString:[YTMUChips nameOfPart:parts[i]]], !flat && !same && biggest == i,
                              WithParts(q, Shared(parts, ^double(NSUInteger j) { return i == j ? big : (1 - big) / (n - 1); }), staged))];
    }
    return picks;
}

- (NSArray<YTMUPickSide *> *)partSides {
    YTMUVibeQuery *q = self.query;
    NSArray<NSDictionary *> *parts = [self partsOf:q];
    if (parts.count < 2) return @[];
    BOOL staged = q.stages.count > 0;
    NSMutableArray<YTMUPick *> *order = [NSMutableArray arrayWithObject:Pick(@"parts", @"Mixed together", !staged, staged ? WithParts(q, parts, NO) : @{})];
    for (NSArray<NSDictionary *> *way in @[parts, parts.reverseObjectEnumerator.allObjects]) {
        NSMutableArray *names = [NSMutableArray array];
        for (NSDictionary *p in way) [names addObject:[YTMUChips nameOfPart:p]];
        [order addObject:Pick(@"parts", Upper([names componentsJoinedByString:@", then "]), staged && way == parts, WithParts(q, way, YES))];
    }
    return @[[self side:@"Parts" number:0 of:@"parts" groups:@[[YTMUPickGroup title:@"How much" picks:[self partPicks:q] several:NO], [YTMUPickGroup title:@"In what order" picks:order several:NO]] hint:nil]];
}

- (NSArray<YTMUPickSide *> *)sidesOf:(NSString *)kind {
    if ([kind isEqualToString:@"music"]) return [self kindSides];
    if ([kind isEqualToString:@"feel"]) return [self feelSides];
    if ([kind isEqualToString:@"language"]) return [self languageSides];
    if ([kind isEqualToString:@"songs"]) return [self songSides];
    if ([kind isEqualToString:@"length"]) return [self lengthSides];
    if ([kind isEqualToString:@"artist"]) return [self artistSides];
    if ([kind isEqualToString:@"limit"]) return [self limitSides];
    if ([kind isEqualToString:@"version"]) return [self versionSides];
    if ([kind isEqualToString:@"about"]) return [self aboutSides];
    if ([kind isEqualToString:@"parts"]) return [self partSides];
    YTMUPickLine *l = [self line:kind];
    if (!l || l.onOff) return @[];
    NSDictionary *hints = @{@"years": @"Other years, like 1995 to 2005", @"speed": @"Another speed, like 100 to 120", @"each": @"Another length, like under 7 minutes"};
    BOOL counts = ![kind isEqualToString:@"shape"];
    return @[[self side:l.title number:0 of:kind groups:@[[self group:nil chip:kind kind:kind any:[kind isEqualToString:@"shape"] ? nil : @"Any" counts:counts]] hint:hints[kind]]];
}

- (YTMUPickGroup *)few:(NSString *)kind {
    YTMUPickSide *side = [self sidesOf:kind].firstObject;
    NSArray<NSString *> *want = @{@"feel": @[@"Calm", @"Happy", @"Dark", @"Wild"], @"voice": @[@"Any", @"Mostly beat", @"No singing", @"To sing along to"], @"length": @[@"30 min", @"1 hour", @"2 hours", @"All night"]}[kind];
    if ([kind isEqualToString:@"songs"]) {
        for (YTMUPickGroup *g in side.groups) if ([g.title isEqualToString:@"New to you"]) return g;
        return nil;
    }
    NSMutableArray<YTMUPick *> *picks = [NSMutableArray array], *others = [NSMutableArray array];
    if ([kind isEqualToString:@"feel"]) { YTMUPick *any = Pick(kind, @"Any", ![self line:kind].set, [self without:kind in:self.query]); any.counts = YES; [picks addObject:any]; }
    for (YTMUPickGroup *g in side.groups) for (YTMUPick *p in g.picks) if (want ? [want containsObject:p.text] : YES) [picks addObject:p]; else if (p.chosen && ![p.text hasPrefix:@"Any"] && !([kind isEqualToString:@"length"] && !self.query.countSaid && !self.query.everything)) [others addObject:p];
    if (want) [picks sortUsingComparator:^NSComparisonResult(YTMUPick *a, YTMUPick *b) {
        NSUInteger x = [want indexOfObject:a.text], y = [want indexOfObject:b.text]; // "Any" of the feel isn't one of them: it stays first
        return x == NSNotFound ? (y == NSNotFound ? NSOrderedSame : NSOrderedAscending) : y == NSNotFound ? NSOrderedDescending : [@(x) compare:@(y)];
    }];
    else { // the first ones, and those that are on
        NSMutableArray<YTMUPick *> *first = [NSMutableArray array];
        for (NSUInteger i = 0; i < picks.count; i++) if (i < kFew || picks[i].chosen) [first addObject:picks[i]];
        picks = first;
    }
    [picks addObjectsFromArray:others];
    return [YTMUPickGroup title:nil picks:picks several:side.groups.firstObject.several];
}

- (NSUInteger)moreThanFew:(NSString *)kind {
    NSUInteger all = 0;
    YTMUPickSide *side = [self sidesOf:kind].firstObject;
    BOOL yours = [side.groups.firstObject.title isEqualToString:@"Yours"];
    for (YTMUPickGroup *g in yours ? @[side.groups.firstObject] : side.groups) all += g.picks.count;
    NSUInteger few = [self few:kind].picks.count;
    return all > few ? all - few : 0;
}

#pragma mark Typed

- (BOOL)type:(NSString *)typed in:(YTMUPickSide *)side said:(NSString **)said {
    NSString *text = Squash(typed ?: @""), *kind = side.kind;
    if (said) *said = nil;
    if (!text.length || !side.hint) return NO;
    YTMUVibeQuery *q = self.query;
    NSDictionary *(^chip)(NSString *) = ^NSDictionary *(NSString *k) { return [YTMUChips typed:text for:[YTMUChips chip:k in:q usual:self.usual] in:q]; };
    NSDictionary *(^some)(NSDictionary *) = ^NSDictionary *(NSDictionary *d) { // says something new
        BOOL more = NO;
        for (NSString *k in d) more = more || ![d[k] isEqual:[q dictionaryValue][k]];
        return more ? d : nil;
    };
    NSDictionary *d = nil;
    YTMUVibeQuery *now = nil;
    if ([kind isEqualToString:@"music"] && !side.number) {
        YTMUVibeQuery *r = Read(text);
        NSArray<NSString *> *kinds = [YTMUChips kindsIn:r];
        NSString *said = Squash(text.lowercaseString);
        for (NSString *k in kinds) if ([k isEqualToString:said]) { kinds = @[k]; break; } // "techno" typed here is that one
        now = q;
        for (NSString *m in Marks(kinds, r.languages)) if (![MarksIn(now) containsObject:m]) now = [self query:now with:ToggleKind(now, m)];
        if (now == q) { now = nil; if (!kinds.count) d = chip(@"music"); }
    } else if ([kind isEqualToString:@"feel"] && !side.number) {
        d = chip(@"feel");
        if (!d) { YTMUVibeQuery *r = Read(text); if (r.energy >= 0) d = @{@"energy": @(r.energy)}; }
    } else if ([kind isEqualToString:@"language"]) {
        YTMUVibeQuery *r = Read(text);
        if (side.number && r.languages.count) d = @{@"exclude_languages": Plus(q.excludeLanguages, r.languages)};
        else if (!side.number) { now = q; for (NSString *l in r.languages) if (!In(Anywhere(now, @"languages"), l)) now = [self query:now with:Toggle(now, @"languages", l, Language(l))]; if (now == q) now = nil; }
    } else if ([kind isEqualToString:@"artist"]) {
        if (side.number == 1) d = chip(@"like");
        else {
            NSArray<NSString *> *names = [YTMUChips typed:text for:[YTMUChips chip:@"artist" in:[YTMUVibeQuery defaultQuery] usual:self.usual] in:[YTMUVibeQuery defaultQuery]][@"artists"];
            if (side.number) d = @{@"exclude_artists": Plus(q.excludeArtists, names)};
            else { now = q; for (NSString *n in names) if (!In(Anywhere(now, @"artists"), n)) now = [self query:now with:Toggle(now, @"artists", n, n)]; if (now == q) now = nil; }
        }
    } else if ([kind isEqualToString:@"about"]) {
        d = [YTMUChips typed:text for:[YTMUChips chip:@"about" in:[YTMUVibeQuery defaultQuery] usual:self.usual] in:[YTMUVibeQuery defaultQuery]];
        NSMutableArray *terms = [NSMutableArray array];
        for (NSString *t in d[@"themes"]) [terms addObject:[@"about:" stringByAppendingString:t]];
        d = side.number ? @{@"exclude_terms": Plus(q.excludeTerms, terms)} : @{@"themes": Plus(q.themes, d[@"themes"])};
    } else if ([kind isEqualToString:@"version"]) {
        YTMUVibeQuery *r = Read([side.number ? @"no " : @"only " stringByAppendingString:text]);
        NSArray<NSString *> *names = side.number ? r.excludeTerms : r.versions.count ? r.versions : Read([NSString stringWithFormat:@"only %@ versions", text]).versions;
        if (!names.count && side.number && Matches(text, @"^[\\p{L}\\p{N}' -]{3,30}$")) names = @[text.lowercaseString];
        if (names.count) d = side.number ? @{@"exclude_terms": Plus(q.excludeTerms, names)} : @{@"versions": Plus(q.versions, names)};
    } else if ([kind isEqualToString:@"limit"]) {
        NSTextCheckingResult *m = FirstMatch(@"\\b(\\d{1,3})\\b", text);
        NSInteger n = m ? [text substringWithRange:[m rangeAtIndex:1]].integerValue : Read([text stringByAppendingString:@" songs per artist"]).perArtist;
        if (n > 0 && n <= 100) d = @{@"per_artist": @(n)};
    } else if ([kind isEqualToString:@"each"]) {
        NSString *length = Matches(text, @"^\\d+$") ? [NSString stringWithFormat:@"up to %@ minutes", text] : text;
        YTMUVibeQuery *r = nil;
        for (NSString *form in @[@"songs %@ each", @"each song %@", @"songs %@"]) { r = Read([NSString stringWithFormat:form, length]); if (r.minSeconds || r.maxSeconds) break; }
        if (r.minSeconds || r.maxSeconds) d = @{@"min_seconds": @(r.minSeconds), @"max_seconds": @(r.maxSeconds)};
    } else if ([kind isEqualToString:@"songs"]) {
        YTMUVibeQuery *r = [YTMUVibeInterpreter localInterpret:text sources:YTMULibrarySourceBoth | YTMULibrarySourceEverywhere];
        NSTextCheckingResult *m = FirstMatch(@"(\\d{1,3})\\s*(?:%|percent)", text);
        double share = m ? MIN(1, [text substringWithRange:[m rangeAtIndex:1]].doubleValue / 100) : r.newAsked ? r.discovery : -1;
        if (m && Matches(text, @"\\b(?:mine|old|know|known|liked)\\b")) share = 1 - share;
        if (share > 0) d = @{@"discovery": @(share), @"new_asked": @YES, @"sources": @(q.sources | YTMULibrarySourceEverywhere), @"favorites": @NO, @"forgotten": @NO};
        else if (r.favorites || r.forgotten || share == 0) d = @{@"favorites": @(r.favorites), @"forgotten": @(r.forgotten), @"discovery": @0, @"new_asked": @NO, @"sources": @(q.sources & ~YTMULibrarySourceEverywhere)};
    } else if (side.number) d = chip(@"no");
    else d = chip(kind);
    d = some(d);
    if (!now && d) now = [self query:q with:d];
    if (!now) return NO;
    NSString *also = [self become:now drop:NO from:kind side:side.number language:nil];
    if (said) *said = also;
    return YES;
}

#pragma mark How many fit

- (YTMUVibeQuery *)queryWith:(YTMUPick *)pick {
    if (!pick.several) return [self query:self.query with:[self settingsOf:pick in:self.query] words:NO];
    // Alone on its line: what else is on there is off.
    YTMUVibeQuery *q = [self query:self.query with:[self without:pick.kind in:self.query] words:NO];
    if (pick.language && [q.languages isEqual:@[pick.language]]) q.languages = @[];
    return [self query:q with:[self settingsOf:pick in:q] words:NO];
}

- (NSTimeInterval)lengthOf:(YTMUFitting *)f { return f.sure.count ? f.seconds * f.most / f.sure.count : 0; }
- (NSUInteger)wanted { return self.query.everything && self.query.minutes <= 0 ? 1 : self.query.count; }
- (BOOL)enough:(YTMUFitting *)f { return self.query.minutes > 0 ? [self lengthOf:f] >= self.query.minutes * 60 * 0.9 : f.most >= self.wanted; }

- (BOOL)isShort:(YTMUFitting *)f { return f && f.counted && !self.fresh && ![self enough:f]; }

- (NSString *)titleFor:(YTMUFitting *)f {
    if (!f) return nil;
    if (self.fresh && self.query.newAsked && self.query.discovery > 0.99) return @"All new to you";
    if (!f.counted) return @"Picked by how close they come";
    NSUInteger n = f.sure.count;
    if (!n) return @"None of your songs fit";
    return [NSString stringWithFormat:n == 1 ? @"%@%lu of your songs fits" : @"%@%lu of your songs fit", [self isShort:f] ? @"Only " : @"", (unsigned long)n];
}

- (NSString *)noteFor:(YTMUFitting *)f {
    if (!f) return nil;
    if (self.fresh && self.query.newAsked && self.query.discovery > 0.99) return @"Found when it's made.";
    if (f.counted && f.unheard.count && (!f.sure.count || [self isShort:f])) return [NSString stringWithFormat:@"%lu more might: Musicx hasn't listened to them yet.", (unsigned long)f.unheard.count];
    if (f.counted && self.fresh) return f.sure.count ? @"The rest will be new to you." : @"All of it will be new to you.";
    if ([self isShort:f] && f.sure.count) {
        if (self.query.minutes > 0) return [NSString stringWithFormat:@"That's about %@, not %@.", [self lengthOf:f] < 3570 ? [NSString stringWithFormat:@"%ld minutes", MAX(1, lround([self lengthOf:f] / 60))] : [YTMUChips lengthOf:lround([self lengthOf:f] / 60)], [YTMUChips lengthOf:self.query.minutes]];
        return [NSString stringWithFormat:@"You asked for %lu.", (unsigned long)self.wanted];
    }
    return self.says;
}

- (NSArray<YTMUPickWay *> *)waysFrom:(YTMUFitting *)now fits:(YTMUFitting *(^)(YTMUVibeQuery *))fits {
    YTMUVibeQuery *q = self.query;
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *by = [NSMutableDictionary dictionary];
    for (YTMUPickWord *w in [self words]) { NSString *k = w.side ? [w.kind stringByAppendingString:@"-"] : w.kind; if (!by[k]) by[k] = [NSMutableArray array]; [by[k] addObject:Inside(w.text)]; }
    // Smallest first: how much of what they asked for goes with it.
    NSMutableArray<YTMUPickWay *> *all = [NSMutableArray array];
    void (^way)(NSString *, NSDictionary *) = ^(NSString *text, NSDictionary *settings) {
        YTMUPickWay *w = [YTMUPickWay new];
        w.text = text; w.query = [self query:q with:settings];
        [all addObject:w];
    };
    if (q.perArtist > 0) way(@"Any number by one artist", @{@"per_artist": @0});
    if (by[@"each"]) way(@"Songs of any length", [self without:@"each" in:q]);
    if (by[@"feel-"]) way([And(by[@"feel-"]) isEqualToString:@"not sad"] ? @"Sad ones too" : @"Loud ones too", @{@"min_valence": @-1, @"max_energy": @-1});
    if (!q.allowExplicit) way(@"Explicit ones too", @{@"allow_explicit": @YES});
    if (by[@"known"]) way(@"Well known or not", [self without:@"known" in:q]);
    if (by[@"voice"]) way([NSString stringWithFormat:@"Any singing, not just %@", And(by[@"voice"])], [self without:@"voice" in:q]);
    if (by[@"speed"]) way(@"At any speed", [self without:@"speed" in:q]);
    if (by[@"feel"]) way([NSString stringWithFormat:@"Any feel, not just %@", And(by[@"feel"])], @{@"moods": @[], @"energy": @-1, @"valence": @-1, @"min_tempo": @0, @"max_tempo": @0});
    if (by[@"years"]) way(@"From any year", [self without:@"years" in:q]);
    if (by[@"version"]) way(@"Any version", @{@"versions": @[]});
    if (by[@"about"]) way(@"About anything", @{@"themes": @[]});
    if (q.favorites || q.forgotten) way(q.favorites ? @"Not only my favourites" : @"Also what I played lately", @{@"favorites": @NO, @"forgotten": @NO});
    if (!self.songs && (q.sources & YTMULibrarySourceBoth) != YTMULibrarySourceBoth) way(q.sources & YTMULibrarySourceLiked ? @"Also what I played, not only liked" : @"Also what I liked", @{@"sources": @(q.sources | YTMULibrarySourceBoth)});
    if (by[@"language"]) way(@"In any language", @{@"languages": @[]});
    NSArray<NSString *> *kinds = [YTMUChips kindsIn:q];
    YTMUStyle *style = kinds.count == 1 ? [YTMUVocabulary styleNamed:kinds[0]] : nil;
    if (style && !Parts(q)) way([NSString stringWithFormat:@"All %@, not just %@", Called(Mark(style.genre, nil), YES), Called(Mark(style.name, nil), YES)], [YTMUChips kinds:@[style.genre]]);
    if (by[@"artist"]) way(@"By anyone", @{@"artists": @[]});
    if (by[@"music"] && !Parts(q)) way([NSString stringWithFormat:@"Other kinds too, not just %@", And(by[@"music"])], @{@"genres": @[], @"styles": @[]});
    if (Parts(q) && !self.songs) { NSDictionary *d = [self partPicks:q].firstObject.settings; if ([[self partPicks:q].firstObject.text isEqualToString:@"As they come"]) way(@"However much of each there is", d); }
    if (self.songs) { way(@"From all my songs, not only these", @{}); all.lastObject.drops = YES; }

    NSMutableDictionary<NSString *, NSNumber *> *lasting = [NSMutableDictionary dictionary]; // seconds, by the way's place
    void (^count)(YTMUPickWay *) = ^(YTMUPickWay *w) {
        YTMUFitting *f = fits(w.query);
        w.songs = f.sure.count;
        if (w.query.minutes > 0 ? [self lengthOf:f] >= w.query.minutes * 60 * 0.9 : f.most >= self.wanted) lasting[[NSString stringWithFormat:@"%p", w]] = @YES;
        w.brings = Many(w.songs);
    };
    for (YTMUPickWay *w in all) if (!w.drops) count(w); // from all: only the app can count that, with another engine
    BOOL (^enough)(YTMUPickWay *) = ^BOOL(YTMUPickWay *w) { return lasting[[NSString stringWithFormat:@"%p", w]] != nil; };
    NSUInteger best = 0; BOOL some = NO;
    for (YTMUPickWay *w in all) { best = MAX(best, w.songs); some = some || enough(w); }
    if (!some && all.count > 1) { // nothing by itself: the two that bring the most, and the two that take the least away
        NSArray<YTMUPickWay *> *most = [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTMUPickWay *a, YTMUPickWay *b) { return [@(b.songs) compare:@(a.songs)]; }];
        NSMutableArray<NSArray<YTMUPickWay *> *> *pairs = [NSMutableArray array];
        for (NSUInteger i = 0; i < MIN((NSUInteger)4, most.count); i++) for (NSUInteger j = i + 1; j < MIN((NSUInteger)4, most.count); j++) [pairs addObject:[all indexOfObjectIdenticalTo:most[i]] < [all indexOfObjectIdenticalTo:most[j]] ? @[most[i], most[j]] : @[most[j], most[i]]];
        for (NSArray<YTMUPickWay *> *two in pairs) {
            if (two[0].drops || two[1].drops) continue;
            NSMutableDictionary *d = [NSMutableDictionary dictionary];
            for (YTMUPickWay *w in two) { NSDictionary *x = [w.query dictionaryValue]; for (NSString *k in x) if (![@[@"prompt", @"vibe_text", @"typed"] containsObject:k] && ![x[k] isEqual:[q dictionaryValue][k]]) d[k] = x[k]; }
            way([NSString stringWithFormat:@"%@, and %@", two[0].text, Inside(two[1].text)], d);
            count(all.lastObject);
        }
    }
    // The smallest that are enough, else those that bring the most.
    NSArray<YTMUPickWay *> *sorted = [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTMUPickWay *a, YTMUPickWay *b) {
        BOOL x = enough(a), y = enough(b);
        return x != y ? (x ? NSOrderedAscending : NSOrderedDescending) : x ? NSOrderedSame : [@(b.songs) compare:@(a.songs)];
    }];
    NSMutableArray<YTMUPickWay *> *out = [NSMutableArray array];
    for (YTMUPickWay *w in sorted) {
        if (out.count == 3) break;
        if (!w.drops && w.songs < MAX(now.sure.count + 2, now.sure.count * 1.2)) continue; // hardly worth it
        if (w.drops) w.brings = @"";
        [out addObject:w];
    }
    if (!self.fresh) {
        YTMUPickWay *w = [YTMUPickWay new];
        w.text = now.sure.count ? @"Add new songs like these" : @"Find new songs for it";
        w.query = [self query:q with:@{@"sources": @(q.sources | YTMULibrarySourceEverywhere), @"discovery": @0.5, @"new_asked": @YES, @"favorites": @NO, @"forgotten": @NO}];
        w.brings = w.query.minutes > 0 ? [YTMUChips lengthOf:w.query.minutes] : Many(w.query.count);
        [out addObject:w];
    }
    return out;
}

#pragma mark Making and keeping it

- (NSString *)nameFor:(NSString *)name { return Squash(name ?: @"").length ? Squash(name) : self.says ?: @"My mix"; }

- (YTMUStart *)startNamed:(NSString *)name { return [self startNamed:name fitting:nil]; }

- (YTMUStart *)startNamed:(NSString *)name fitting:(YTMUFitting *)f {
    YTMUVibeQuery *q = [self.query copy];
    if (self.songs && !self.changed) return [YTMUStart these:self.songs title:[self nameFor:name]];
    BOOL short_ = f.most && [self isShort:f];
    if (short_) { q.count = f.most; q.countSaid = YES; q.minutes = 0; }
    YTMUStart *s = self.songs ? [YTMUStart among:self.songs title:[self nameFor:name] asked:q] : [YTMUStart made:[self nameFor:name] reads:^YTMUVibeQuery *(NSUInteger sources, BOOL *usedAI) {
        if (usedAI) *usedAI = NO;
        return [q copy];
    }];
    s.sure = short_;
    return s;
}

- (YTMUCard *)cardNamed:(NSString *)name songs:(NSUInteger)count {
    YTMUCard *c = [YTMUCard cardOf:self.query name:[self nameFor:name] songs:count];
    return self.songs ? [c from:[self startNamed:name]] : c;
}

@end
