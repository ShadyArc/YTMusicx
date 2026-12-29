#import "YTMUDeck.h"
#import "YTMUAccountPage.h"
#import "YTMUGenreEvidence.h"
#import "YTMUPlaylistEngine.h"
#import "YTMUSongChecks.h"
#import "YTMUSongCopies.h"
#import "YTMUSongFixes.h"
#import "YTMUSongLanguage.h"
#import "YTMUTaste.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

static const NSUInteger kLeast = 12;       // songs that surely fit, for a card
static const NSUInteger kFewArtists = 5;   // to go by, for a card of new songs
static const NSUInteger kThemes = 16;      // kinds and languages looked at
static const double kSame = 0.5;           // songs two cards may share, of all of theirs together
static const double kSameKind = 0.8;       // ...and two kinds: "Electronic" next to "House" says nothing
static const double kApart = 0.1;          // two worlds
static const double kDay = 86400;

#pragma mark - A card

static double Hue(NSString *text) { // the same colour for a kind on every phone
    unsigned long h = 5381;
    for (NSUInteger i = 0; i < text.length; i++) h = h * 33 + [text characterAtIndex:i];
    return (h % 360) / 360.0;
}

static NSString *Upper(NSString *s) { return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : s; }

// The same text for the same settings, whatever order a dictionary has them in.
static NSString *InOrder(id v) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ([v isKindOfClass:[NSDictionary class]]) for (NSString *k in [[v allKeys] sortedArrayUsingSelector:@selector(compare:)]) [parts addObject:[NSString stringWithFormat:@"%@=%@", k, InOrder(v[k])]];
    else if ([v isKindOfClass:[NSArray class]]) for (id x in v) [parts addObject:InOrder(x)];
    else return [v isKindOfClass:[NSNumber class]] ? [NSString stringWithFormat:@"%.4f", [v doubleValue]] : [v description];
    return [NSString stringWithFormat:@"(%@)", [parts componentsJoinedByString:@"|"]];
}

static NSString *Songs(NSUInteger count, NSString *note) {
    NSString *n = YTMUCounted(count, @"song", @"songs");
    return note.length ? [NSString stringWithFormat:@"%@, %@", n, note] : n;
}

@interface YTMUCard ()
@property (nonatomic, copy, readwrite) NSString *key, *note, *words, *icon;
@property (nonatomic, strong, readwrite) YTMUStart *start;
@property (nonatomic, readwrite) NSUInteger count;
@property (nonatomic, readwrite) BOOL fresh;
@property (nonatomic, readwrite) double hue;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *about;
@property (nonatomic, copy) NSDictionary *settings; // over what the words say; all of it when there are none
@end

@implementation YTMUCard

- (YTMUVibeQuery *)query {
    NSUInteger sources = YTMULibrarySourceBoth | (self.fresh ? YTMULibrarySourceEverywhere : 0);
    if (self.start) {
        YTMUVibeQuery *q = [self.start query];
        if (self.start.among) return q; // theirs, with where its songs come from
        q.sources = sources;
        return q;
    }
    if (!self.words) return [YTMUVibeQuery queryWithDictionary:self.settings];
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:self.words sources:sources];
    q.artists = @[]; q.seeds = @[]; q.similarArtists = @[]; // an artist called "Soul" isn't meant
    if (self.settings.count) {
        NSMutableDictionary *all = [[q dictionaryValue] mutableCopy];
        [all addEntriesFromDictionary:self.settings];
        q = [YTMUVibeQuery queryWithDictionary:all];
    }
    q.sources = sources;
    return q;
}

+ (YTMUCard *)cardOf:(YTMUVibeQuery *)query name:(NSString *)name songs:(NSUInteger)count {
    YTMUCard *c = [YTMUCard new];
    c.settings = [query dictionaryValue];
    NSString *says = [query summary];
    NSString *(^clean)(NSString *) = ^NSString *(NSString *s) { return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; };
    name = clean(name).length ? clean(name) : clean(query.prompt).length ? Upper(clean(query.prompt)) : says.length ? Upper(says) : @"My mix";
    c.name = name.length > 60 ? [clean([name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:59].location]) stringByAppendingString:@"…"] : name;
    unsigned long long h = 14695981039346656037ULL; // the same request has the same key
    for (const char *p = InOrder(c.settings).UTF8String; p && *p; p++) h = (h ^ (unsigned char)*p) * 1099511628211ULL;
    c.key = [NSString stringWithFormat:@"own:%016llx", h];
    c.icon = @"slider.horizontal.3"; c.hue = Hue(says.length ? says : c.name); c.about = @[];
    c.count = count; c.note = Songs(count, says);
    c.fresh = query.newAsked && (query.sources & YTMULibrarySourceEverywhere);
    return c;
}

+ (YTMUCard *)cardOfList:(NSString *)title asked:(YTMUVibeQuery *)query songs:(NSArray<YTMUTrack *> *)songs among:(NSArray<YTMUTrack *> *)among {
    BOOL asked = query.said.length || query.summary.length;
    if (!asked && !songs.count) return nil;
    YTMUCard *c = [self cardOf:query name:title songs:songs.count];
    if (!asked) return [c from:[YTMUStart these:songs title:c.name]];
    return among.count ? [c from:[YTMUStart among:among title:c.name asked:query]] : c;
}

- (YTMUCard *)from:(YTMUStart *)start {
    YTMUCard *c = [self called:self.name];
    c.start = start; c.settings = nil;
    c.key = [self.key stringByAppendingFormat:@":%lu", (unsigned long)[[[start.songs ?: start.among valueForKey:@"videoId"] componentsJoinedByString:@","] hash]];
    return c;
}
- (YTMUCard *)lookingLike:(YTMUCard *)card {
    if (!card) return self;
    YTMUCard *c = [self called:self.name];
    c.icon = card.icon; c.hue = card.hue;
    return c;
}
- (YTMUCard *)called:(NSString *)name {
    YTMUCard *c = [YTMUCard new];
    c.key = self.key; c.name = name; c.note = self.note; c.words = self.words; c.icon = self.icon; c.hue = self.hue;
    c.about = self.about; c.count = self.count; c.fresh = self.fresh; c.settings = self.settings; c.start = self.start;
    return c;
}

- (YTMUCard *)counted:(NSUInteger)count {
    YTMUCard *c = [self called:self.name];
    c.count = count;
    NSString *was = Songs(self.count, nil);
    if ([self.note hasPrefix:was]) c.note = [Songs(count, nil) stringByAppendingString:[self.note substringFromIndex:was.length]];
    return c;
}

- (NSDictionary *)dictionaryValue {
    NSMutableDictionary *d = [@{@"key": self.key, @"name": self.name, @"note": self.note, @"icon": self.icon, @"hue": @(self.hue),
                                @"about": self.about, @"count": @(self.count), @"fresh": @(self.fresh)} mutableCopy];
    d[@"words"] = self.words;
    d[@"start"] = self.start.dictionaryValue;
    if (self.settings.count) d[@"settings"] = self.settings;
    return d;
}

+ (YTMUCard *)cardWithDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    for (NSString *k in @[@"key", @"name", @"note", @"icon"]) if (![d[k] isKindOfClass:[NSString class]] || ![d[k] length]) return nil;
    if (d[@"words"] && (![d[@"words"] isKindOfClass:[NSString class]] || ![d[@"words"] length])) return nil;
    YTMUStart *start = d[@"start"] ? [YTMUStart startWithDictionary:d[@"start"]] : nil;
    if (d[@"start"] ? !start : !d[@"words"] && !d[@"settings"]) return nil; // nothing to play
    for (NSString *k in @[@"hue", @"count", @"fresh"]) if (![d[k] isKindOfClass:[NSNumber class]]) return nil;
    if (![d[@"about"] isKindOfClass:[NSArray class]] || (d[@"settings"] && ![d[@"settings"] isKindOfClass:[NSDictionary class]])) return nil;
    for (id a in d[@"about"]) if (![a isKindOfClass:[NSString class]]) return nil;
    YTMUCard *c = [YTMUCard new];
    c.key = d[@"key"]; c.name = d[@"name"]; c.note = d[@"note"]; c.words = d[@"words"]; c.icon = d[@"icon"];
    c.hue = MAX(0, MIN(1, [d[@"hue"] doubleValue])); c.count = [d[@"count"] unsignedIntegerValue]; c.fresh = [d[@"fresh"] boolValue];
    c.about = d[@"about"]; c.settings = d[@"settings"]; c.start = start;
    return c;
}

@end

@interface YTMUCardRow ()
@property (nonatomic, copy, readwrite) NSString *key, *name;
@property (nonatomic, copy, readwrite) NSArray<YTMUCard *> *cards;
@end
@implementation YTMUCardRow
+ (YTMUCardRow *)row:(NSString *)key name:(NSString *)name cards:(NSArray<YTMUCard *> *)cards {
    YTMUCardRow *r = [YTMUCardRow new];
    r.key = key; r.name = name; r.cards = cards;
    return r;
}
@end

@implementation YTMUDeckFacts
@end

#pragma mark - What a song is

static BOOL Has(NSString *pattern, NSString *text) {
    static NSCache<NSString *, NSRegularExpression *> *made; static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [NSCache new]; });
    NSRegularExpression *re = [made objectForKey:pattern] ?: [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    if (!re) return NO;
    [made setObject:re forKey:pattern];
    return [re numberOfMatchesInString:text options:0 range:NSMakeRange(0, text.length)] > 0;
}

// The kinds a store's name or a heard style stands for: "k:techno", "k:deep house". A library has a
// few hundred different ones, so each is looked at once.
static NSArray<NSString *> *KindsOfName(NSString *name, BOOL heard, NSMutableDictionary<NSString *, NSArray<NSString *> *> *known) {
    NSString *key = [heard ? @"~" : @"" stringByAppendingString:name];
    NSArray<NSString *> *kinds = known[key];
    if (kinds) return kinds;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *g in YTMUVocabulary.genres) {
        if ([g isEqualToString:@"hip hop"]) continue; // as rap
        if ((heard ? YTMUSoundSays(@[name], g) : YTMUStoreSays(@[name], g)) == YTMUSaysYes) [out addObject:[@"k:" stringByAppendingString:g]];
    }
    // Only styles it's heard as by name: "melodic techno" is told from songs heard as progressive house,
    // which is good enough for someone asking for it, and too little to say that's what they play.
    NSString *style = [name componentsSeparatedByString:@" / "].lastObject;
    if (heard) for (YTMUStyle *s in YTMUVocabulary.styles) if (Has([NSString stringWithFormat:@"^(?:%@)$", s.pattern], style) && Has(s.heard, name)) [out addObject:[@"k:" stringByAppendingString:s.name]];
    known[key] = out;
    return out;
}

// All a song is, as marks: "k:techno", "l:ta", "ta/rap", "f:calm", "d:1990", "v:beat"…
static NSSet<NSString *> *MarksOf(YTMUShelfSong *song, NSMutableDictionary *known) {
    YTMUSongFeatures *f = song.features;
    NSMutableSet<NSString *> *marks = [NSMutableSet set];
    if (!f) return marks;
    for (NSString *p in song.places) if ([p hasPrefix:@"l:"] || [p hasPrefix:@"d:"] || [p hasPrefix:@"f:"] || [p hasPrefix:@"w:"]) [marks addObject:p];
    NSMutableSet<NSString *> *kinds = [NSMutableSet set];
    NSArray<NSString *> *said = f.fixed[YTMUFixKind];
    for (NSString *n in said ?: f.genres) [kinds addObjectsFromArray:KindsOfName(n.lowercaseString, NO, known)];
    NSArray<NSString *> *heard = f.sound ? [f.sound genreWords] : f.aiGenres;
    if (!said) for (NSString *n in heard) [kinds addObjectsFromArray:KindsOfName(n.lowercaseString, f.sound != nil, known)];
    // The first name it goes by: "Techno" for a song heard as techno, with a little tech house in it.
    NSMutableSet<NSString *> *first = [NSMutableSet set];
    if ((said ?: f.genres).count) [first addObjectsFromArray:KindsOfName((said ?: f.genres)[0].lowercaseString, NO, known)];
    if (!said && heard.count) [first addObjectsFromArray:KindsOfName(heard[0].lowercaseString, f.sound != nil, known)];
    for (NSString *k in first) [marks addObject:[@"first " stringByAppendingString:[k substringFromIndex:2]]];
    if ([kinds containsObject:@"k:house"] || [kinds containsObject:@"k:trance"]) [kinds addObject:@"k:techno~"]; // what people call techno
    // Someone asking for rap doesn't mean Tamil rap: that's a kind of its own. A remix without words is still Sinhala.
    NSString *lang = YTMULanguageHeard(f);
    if (YTMUHasOwnScene(lang)) {
        for (NSString *k in kinds) {
            NSString *kind = [k substringFromIndex:2];
            NSArray<NSString *> *scene = YTMUSceneLanguages(kind);
            if (scene && ![scene containsObject:lang]) continue; // nothing in Tamil is Bollywood
            if (![kind isEqualToString:@"edm"] && YTMUIsClubMusic(@[[YTMUVocabulary styleNamed:kind].genre ?: [kind stringByReplacingOccurrencesOfString:@"~" withString:@""]])) continue; // all of it is its dance music
            [marks addObject:[NSString stringWithFormat:@"%@/%@", lang, kind]];
        }
    } else [marks unionSet:kinds];
    NSInteger silent = YTMUInstrumental(f);
    if (silent == 1) [marks addObject:@"v:none"];
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    for (NSString *v in @[@"beat", @"sung"]) { q.vocals = v; if (YTMUCheckSinging(f, q, NULL) == YTMUFitYes) [marks addObject:[@"v:" stringByAppendingString:v]]; }
    return marks;
}

#pragma mark - Kinds and languages

// A kind of music or a language they have songs of.
@interface YTMUDeckTheme : NSObject
@property (nonatomic, copy) NSString *mark;
@property (nonatomic, copy) NSString *name, *inside; // "Techno", and in the middle of a name: "techno"
@property (nonatomic, copy) NSString *asked, *bare;  // "techno songs", "techno"
@property (nonatomic) BOOL language, club;
@property (nonatomic) BOOL wide;                     // has kinds with better names in it: "Dance", "Pop", a language
@property (nonatomic, strong) NSIndexSet *own, *songs; // songs: what asking for it brings, "techno" house and trance too
@property (nonatomic) double taste;                  // 0-1, of what they play
@property (nonatomic) double naming;                 // 0-1, of that, what goes by this name first
@property (nonatomic) double energy;                 // of its songs, in the middle
@property (nonatomic, copy) NSString *icon;
@property (nonatomic) double hue;
@end
@implementation YTMUDeckTheme
@end


static YTMUDeckTheme *ThemeFor(NSString *mark) {
    static NSDictionary<NSString *, NSArray *> *own; static dispatch_once_t once;
    // name, inside a name, what one types for it, hue; for those that aren't simply their own word.
    dispatch_once(&once, ^{
        own = @{@"rap": @[@"Hip-hop", @"hip-hop", @"rap", @0.08], @"edm": @[@"Dance", @"dance", @"edm", @0.88], @"r&b": @[@"R&B", @"R&B", @"r&b", @0.94], @"k-pop": @[@"K-pop", @"K-pop", @"k-pop", @0.91],
                @"j-pop": @[@"J-pop", @"J-pop", @"j-pop", @0.97], @"idm": @[@"IDM", @"IDM", @"idm", @0.5], @"uk garage": @[@"UK garage", @"UK garage", @"uk garage", @0.6], @"mpb": @[@"MPB", @"MPB", @"mpb", @0.3],
                @"soundtrack": @[@"Film music", @"film music", @"soundtracks", @0.12], @"house": @[@"House", @"house", @"house music", @0.72], @"techno": @[@"Techno", @"techno", @"techno", @0.76], @"trance": @[@"Trance", @"trance", @"trance", @0.64],
                @"country": @[@"Country", @"country", @"country music", @0.1], @"trap": @[@"Trap", @"trap", @"trap music", @0.02], @"drill": @[@"Drill", @"drill", @"drill music", @0.99], @"electronic": @[@"Electronic", @"electronic", @"electronic music", @0.68],
                @"rock": @[@"Rock", @"rock", @"rock", @0.01], @"pop": @[@"Pop", @"pop", @"pop", @0.9], @"soul": @[@"Soul", @"soul", @"soul music", @0.05], @"latin": @[@"Latin", @"Latin", @"latin music", @0.04], @"bollywood": @[@"Bollywood", @"Bollywood", @"bollywood", @0.95],
                @"punjabi": @[@"Bhangra", @"bhangra", @"bhangra", @0.13], @"dub": @[@"Dub", @"dub", @"dub music", @0.36], @"swing": @[@"Swing", @"swing", @"swing music", @0.1], @"jungle": @[@"Jungle", @"jungle", @"jungle music", @0.34],
                @"gothic": @[@"Goth", @"goth", @"gothic rock", @0.78], @"hardcore techno": @[@"Hardcore techno", @"hardcore techno", @"gabber", @0.98], @"classical": @[@"Classical", @"classical", @"classical music", @0.14], @"ambient": @[@"Ambient", @"ambient", @"ambient music", @0.52], @"lofi": @[@"Lo-fi", @"lo-fi", @"lofi", @0.58]};
    });
    YTMUDeckTheme *t = [YTMUDeckTheme new];
    t.mark = mark;
    if ([mark hasPrefix:@"l:"]) {
        NSString *lang = [YTMUVibeInterpreter languageName:[mark substringFromIndex:2]];
        if (!lang.length) return nil;
        t.language = t.wide = YES;
        t.name = t.inside = lang.capitalizedString; t.bare = lang.lowercaseString; t.asked = [t.bare stringByAppendingString:@" songs"];
        t.icon = @"globe"; t.hue = Hue(lang);
        return t;
    }
    NSString *lang = nil, *kind = [mark substringFromIndex:2];
    if (![mark hasPrefix:@"k:"]) {
        NSRange slash = [mark rangeOfString:@"/"];
        lang = [YTMUVibeInterpreter languageName:[mark substringToIndex:slash.location]];
        kind = [mark substringFromIndex:NSMaxRange(slash)];
        if (!lang.length) return nil;
    }
    NSArray *o = own[kind] ?: @[Upper(kind), kind, kind, @(Hue(kind))];
    t.club = YTMUIsClubMusic(@[[YTMUVocabulary styleNamed:kind].genre ?: kind]);
    t.wide = [@[@"edm", @"electronic", @"pop"] containsObject:kind];
    t.name = o[0]; t.inside = o[1]; t.bare = t.asked = o[2]; t.hue = [o[3] doubleValue];
    t.icon = t.club ? @"waveform.path" : [kind isEqualToString:@"soundtrack"] ? @"film" : [kind isEqualToString:@"rap"] ? @"mic" : @"music.note";
    if (lang) {
        if (!YTMUSceneLanguages(kind)) t.name = t.inside = [NSString stringWithFormat:@"%@ %@", lang.capitalizedString, [kind isEqualToString:@"soundtrack"] ? @"film" : t.inside]; // "K-pop" says it all
        t.bare = t.asked = [NSString stringWithFormat:@"%@ %@", lang.lowercaseString, t.asked];
        t.hue = fmod(t.hue + Hue(lang), 1);
    }
    return t;
}

NSString *YTMUKindCalled(NSString *mark, BOOL inside) {
    YTMUDeckTheme *t = ThemeFor(mark);
    return inside ? t.inside : t.name;
}

#pragma mark - The ways to split one

static const char *const kBeat = "%@, mostly beat";
typedef struct { const char *mark, *asks, *name, *alone, *note, *icon; double hue, liking; } Flavour;
// mark; what one types, %@ the kind (its bare word where it's %#); a card's name of a kind, and without one; the note.
static const Flavour kFlavours[] = {
    {"f:calm", "calm %@", "Soft %@", "Quiet hours", "calm", "moon.stars", 0.58, 1.1},
    {"f:happy", "happy %@", "Sunny %@", "Good mood", "happy", "sun.max", 0.13, 1.1},
    {"f:wild", "high energy %@", "%^, full power", "Full power", "full of energy", "bolt", 0.04, 1},
    {"f:sad", "sad %@", "%^ for a heavy heart", "Heavy heart", "sad", "cloud.rain", 0.6, 0.9},
    {"v:beat", kBeat, "%^, hardly a word", "Hardly a word", "mostly beat", "waveform", 0.8, 1.3},
    {"v:sung", "%# sing-alongs", "Sing along: %@", "Sing along", "to sing along to", "music.mic", 0.92, 0.9},
    {"v:none", "instrumental %@", "%^ without words", "No words", "no singing", "waveform.path.ecg", 0.5, 1},
    {"w:female", "%@ sung by women", "%^, her voice", "Her voice", "sung by women", "person.crop.circle", 0.9, 1},
};

static NSString *Fill(const char *with, YTMUDeckTheme *theme, BOOL typed) {
    NSString *s = @(with);
    s = [s stringByReplacingOccurrencesOfString:@"%#" withString:theme ? theme.bare : @""];
    s = [s stringByReplacingOccurrencesOfString:@"%^" withString:theme.name ?: @""];
    s = [s stringByReplacingOccurrencesOfString:@"%@" withString:!typed ? theme.inside ?: @"" : theme ? theme.asked : @"songs"];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static NSString *DecadeName(NSInteger decade) { return decade < 2000 ? [NSString stringWithFormat:@"%lds", (long)decade % 100] : [NSString stringWithFormat:@"%lds", (long)decade]; }

// A card that could be: checked with the engine only when its turn comes.
@interface YTMUDeckIdea : NSObject
@property (nonatomic, strong) YTMUCard *card;
@property (nonatomic, strong) YTMUDeckTheme *theme;
@property (nonatomic, copy) NSString *way; // the flavour's mark
@property (nonatomic) double score;
@end
@implementation YTMUDeckIdea
@end

#pragma mark - The deck

@interface YTMUDeck ()
@property (nonatomic, strong) YTMUDeckFacts *facts;
@property (nonatomic, copy) YTMUFitting *(^fits)(YTMUVibeQuery *);
@property (nonatomic, copy) NSArray<YTMUShelfSong *> *songs;
@property (nonatomic, copy) NSArray<NSSet<NSString *> *> *marks; // of each song
@property (nonatomic, strong) NSData *weights;                   // of each song: how much they play it
@property (nonatomic, copy) NSDictionary<NSString *, NSIndexSet *> *with; // mark -> songs
@property (nonatomic, copy) NSArray<YTMUDeckTheme *> *themes;    // most played first
// "Deep house", by its sound: right about half the time, as measured, so they're never counted, only
// offered to look for.
@property (nonatomic, copy) NSArray<YTMUDeckTheme *> *styles;
@property (nonatomic, strong) NSMutableArray<NSSet<NSString *> *> *taken; // songs of the cards so far
@property (nonatomic, strong) NSMutableSet<NSString *> *names, *keys;
@property (nonatomic, strong) YTMURecordings *playable;          // see mayPlay:
@property (nonatomic) double all;
@property (nonatomic) NSUInteger least; // songs of a kind, for it to be one of theirs
@end

@implementation YTMUDeck

+ (NSArray<NSString *> *)kindsOf:(YTMUDeckFacts *)facts {
    YTMUDeck *d = [YTMUDeck new];
    d.facts = facts; d.least = 3;
    [d look];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (YTMUDeckTheme *t in [d.themes arrayByAddingObjectsFromArray:d.styles]) if (!t.language) [out addObject:t.mark];
    return out;
}

+ (NSArray<YTMUCardRow *> *)rowsFrom:(YTMUDeckFacts *)facts fits:(YTMUFitting *(^)(YTMUVibeQuery *))fits {
    YTMUDeck *d = [YTMUDeck new];
    d.facts = facts; d.fits = fits; d.least = kLeast;
    d.taken = [NSMutableArray array]; d.names = [NSMutableSet set]; d.keys = [NSMutableSet set];
    [d look];
    BOOL some = d.songs.count >= kLeast;
    NSMutableArray<YTMUCardRow *> *rows = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSArray<YTMUCard *> *) = ^(NSString *key, NSString *name, NSArray<YTMUCard *> *cards) {
        if (!cards.count) return;
        YTMUCardRow *r = [YTMUCardRow new];
        r.key = key; r.name = name; r.cards = cards;
        [rows addObject:r];
    };
    if (some) {
        add(@"you", @"Made for you", [d madeForYou]);
        add(@"worlds", @"Two of your worlds", [d worlds]);
        add(@"kinds", @"Your kinds", [d kinds]);
        add(@"back", @"Looking back", [d lookingBack]);
        add(@"further", @"One step further", [d further]);
    }
    add(@"doing", @"What are you doing?", [d doing]);
    return rows;
}

// Whether a list would have it at all: nothing about it is set to Never, by its artist or its kind too, no
// rule of theirs is against it, and it isn't resting after a skip. The engine's word, so the cards count right.
- (BOOL)mayPlay:(YTMUTrack *)song {
    if (!self.playable) {
        YTMUVibeQuery *any = [YTMUVibeQuery defaultQuery];
        any.prompt = any.vibeText = @"";
        any.perArtist = YTMUMostSongs; // how many by one artist is for lists that are picked
        YTMUFitting *f = self.fits(any);
        self.playable = [YTMURecordings with:[f.sure ?: @[] arrayByAddingObjectsFromArray:f.unheard ?: @[]]];
    }
    return [self.playable find:[YTMURecording of:song]] != nil;
}

#pragma mark What they have

static NSIndexSet *Both(NSIndexSet *a, NSIndexSet *b) {
    if (!a || !b) return a ?: b ?: [NSIndexSet indexSet];
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    [a enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if ([b containsIndex:i]) [out addIndex:i]; }];
    return out;
}
static double Shared(NSIndexSet *a, NSIndexSet *b) { // 0-1: songs of both, of all of theirs
    NSUInteger both = Both(a, b).count, either = a.count + b.count - both;
    return either ? (double)both / either : 0;
}

// Those that say something of their own: not "Electronic" next to "House" with the same
// songs, or "Tamil" next to "Tamil film".
static NSArray<YTMUDeckTheme *> *Different(NSArray<YTMUDeckTheme *> *themes) {
    NSMutableArray<YTMUDeckTheme *> *out = [NSMutableArray array];
    for (YTMUDeckTheme *t in themes) {
        NSUInteger same = [out indexOfObjectPassingTest:^BOOL(YTMUDeckTheme *o, NSUInteger i, BOOL *stop) { return Shared(t.own, o.own) > kSameKind; }];
        if (same == NSNotFound) [out addObject:t];
        else if (out[same].wide && (!t.wide || out[same].language)) out[same] = t;
    }
    return out;
}

// By how much they play it, and how much of that goes by this name first. English is what most songs are in.
static NSArray<YTMUDeckTheme *> *MostFirst(NSArray<YTMUDeckTheme *> *themes) {
    return [themes sortedArrayUsingComparator:^NSComparisonResult(YTMUDeckTheme *a, YTMUDeckTheme *b) {
        double x = a.taste * (0.8 + 0.2 * a.naming) * ([a.mark isEqualToString:@"l:en"] ? 0.3 : 1), y = b.taste * (0.8 + 0.2 * b.naming) * ([b.mark isEqualToString:@"l:en"] ? 0.3 : 1);
        return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : [a.mark compare:b.mark];
    }];
}

- (void)look {
    NSArray<YTMUShelfSong *> *songs = self.facts.shelf.songs ?: @[];
    NSMutableDictionary *known = [NSMutableDictionary dictionary];
    NSMutableArray *marks = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableIndexSet *> *with = [NSMutableDictionary dictionary];
    NSMutableData *weights = [NSMutableData dataWithLength:songs.count * sizeof(double)];
    double *w = weights.mutableBytes, all = 0;
    BOOL leans = self.facts.taste.leaningKeys.count > 0;
    for (NSUInteger i = 0; i < songs.count; i++) {
        YTMUShelfSong *s = songs[i];
        NSSet<NSString *> *m = MarksOf(s, known);
        [marks addObject:m];
        for (NSString *k in m) { if (!with[k]) with[k] = [NSMutableIndexSet indexSet]; [with[k] addIndex:i]; }
        YTMUListenStats *l = s.track.videoId ? self.facts.listens[s.track.videoId] : nil;
        w[i] = log2(2 + s.plays) * (l.lastFull > self.facts.now - 30 * kDay || s.track.replayRank ? 2 : 1);
        // What they turned down a little counts for less, and what's never to be played for nothing.
        if (leans && s.features) for (NSString *k in [YTMUTasteFacts kindsOf:s.features]) {
            YTMULeaning l = [self.facts.taste leaningOf:k];
            w[i] *= l == YTMULeaningNever ? 0 : l == YTMULeaningLess ? 0.3 : l == YTMULeaningMore ? 1.5 : 1;
        }
        all += w[i];
    }
    self.songs = songs; self.marks = marks; self.weights = weights; self.with = with; self.all = all;

    NSMutableArray<YTMUDeckTheme *> *themes = [NSMutableArray array], *styles = [NSMutableArray array];
    for (NSString *k in with) {
        if (![k hasPrefix:@"k:"] && ![k hasPrefix:@"l:"] && [k rangeOfString:@"/"].location == NSNotFound) continue;
        if (with[k].count < self.least || [k isEqualToString:@"l:none"] || [k hasSuffix:@"~"]) continue;
        // Everything's in English for most: only worth saying next to another language.
        if ([k isEqualToString:@"l:en"] && with[k].count > songs.count * 0.6) continue;
        YTMUDeckTheme *t = ThemeFor(k);
        if (!t) continue;
        t.songs = t.own = with[k];
        if ([k isEqualToString:@"k:techno"] && with[@"k:techno~"]) { // asked for by itself it's house and trance too
            NSMutableIndexSet *broad = [t.songs mutableCopy];
            [broad addIndexes:with[@"k:techno~"]];
            t.songs = broad;
        }
        t.taste = [self tasteFor:t.songs];
        t.naming = t.language || t.taste <= 0 ? 1 : [self tasteFor:Both(t.songs, with[[@"first " stringByAppendingString:[k componentsSeparatedByString:[k hasPrefix:@"k:"] ? @":" : @"/"].lastObject]] ?: [NSIndexSet indexSet])] / t.taste;
        t.energy = [self energyOf:t.songs];
        BOOL style = [YTMUVocabulary styleNamed:[k componentsSeparatedByString:[k hasPrefix:@"k:"] ? @":" : @"/"].lastObject] != nil;
        if (t.taste > 0) [style ? styles : themes addObject:t];
    }
    self.themes = MostFirst(Different(MostFirst(themes))); self.styles = MostFirst(Different(MostFirst(styles)));
}

- (double)tasteFor:(NSIndexSet *)songs {
    const double *w = self.weights.bytes;
    __block double sum = 0;
    [songs enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { sum += w[i]; }];
    return self.all > 0 ? sum / self.all : 0;
}

- (double)energyOf:(NSIndexSet *)songs {
    __block double sum = 0; __block NSUInteger n = 0;
    [songs enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (self.songs[i].felt) { sum += self.songs[i].energy; n++; } }];
    return n ? sum / n : 0.5;
}

- (NSInteger)year { return [[NSCalendar currentCalendar] component:NSCalendarUnitYear fromDate:[NSDate dateWithTimeIntervalSince1970:self.facts.now]]; }

#pragma mark Putting cards on the page

- (BOOL)may:(YTMUCard *)card { return card.name.length && ![self.facts.hidden containsObject:card.key] && ![self.keys containsObject:card.key] && ![self.names containsObject:card.name.lowercaseString]; }

static NSSet<NSString *> *IdsOf(NSArray<YTMUTrack *> *songs) {
    NSMutableSet *ids = [NSMutableSet set];
    for (YTMUTrack *t in songs) if (t.videoId) [ids addObject:t.videoId];
    return ids;
}

// More than this share of them the same songs as one of the others.
static BOOL AsOneOf(NSArray<NSSet<NSString *> *> *others, NSSet<NSString *> *ids, double share) {
    for (NSSet *other in others) {
        NSUInteger both = 0;
        for (NSString *v in ids) if ([other containsObject:v]) both++;
        if (both > share * (ids.count + other.count - both)) return YES;
    }
    return NO;
}

- (BOOL)isNew:(NSArray<YTMUTrack *> *)songs { return !AsOneOf(self.taken, IdsOf(songs), kSame); }

- (void)put:(YTMUCard *)card songs:(NSArray<YTMUTrack *> *)songs {
    [self.names addObject:card.name.lowercaseString];
    [self.keys addObject:card.key];
    if (songs) [self.taken addObject:IdsOf(songs)];
}

- (YTMUCard *)card:(NSString *)name words:(NSString *)words icon:(NSString *)icon hue:(double)hue about:(NSArray<NSString *> *)about {
    YTMUCard *c = [YTMUCard new];
    c.name = name; c.words = words; c.key = [@"w:" stringByAppendingString:words]; c.icon = icon; c.hue = hue; c.about = about;
    return c;
}

- (YTMUCard *)card:(NSString *)name start:(YTMUStart *)start key:(NSString *)key note:(NSString *)note icon:(NSString *)icon hue:(double)hue about:(NSArray<NSString *> *)about {
    YTMUCard *c = [YTMUCard new];
    c.name = name; c.start = start; c.key = [@"s:" stringByAppendingString:key]; c.icon = icon; c.hue = hue; c.about = about;
    c.count = start.songs.count; c.note = Songs(c.count, note);
    return c;
}

// How much they'd want this one, by what they did with it and others like it.
- (double)standing:(YTMUCard *)card {
    double s = 1;
    if ([self.facts.before containsObject:card.key]) s *= 0.12;
    double taps = self.facts.taps[card.key].doubleValue, showings = self.facts.showings[card.key].doubleValue;
    s *= 1 + 0.15 * MIN(6, taps);
    if (showings >= 10 && !taps) s *= 0.3;
    for (NSArray<NSString *> *l in self.facts.less) for (NSString *mark in l) if (![mark isEqualToString:@"mix"] && [card.about containsObject:mark]) { s *= 0.4; break; }
    return s;
}

#pragma mark Made for you

- (NSArray<YTMUDeckIdea *> *)ideas {
    NSMutableArray<YTMUDeckIdea *> *out = [NSMutableArray array];
    double (^scored)(NSIndexSet *, double, YTMUCard *) = ^double(NSIndexSet *songs, double liking, YTMUCard *card) {
        return pow([self tasteFor:songs], 0.7) * liking * [self standing:card];
    };
    void (^add)(YTMUCard *, YTMUDeckTheme *, NSString *, double) = ^(YTMUCard *card, YTMUDeckTheme *theme, NSString *way, double score) {
        YTMUDeckIdea *i = [YTMUDeckIdea new];
        i.card = card; i.theme = theme; i.way = way; i.score = score;
        [out addObject:i];
    };
    NSInteger year = [self year];
    NSUInteger n = MIN(kThemes, self.themes.count);
    for (NSUInteger t = 0; t <= n; t++) {
        YTMUDeckTheme *theme = t < n ? self.themes[t] : nil; // the last round: all their music
        BOOL club = NO;
        if (theme) {
            // "Sinhala club": what a language's dance tracks with few words are.
            club = theme.club && [theme.mark rangeOfString:@"/"].location != NSNotFound && Both(theme.songs, self.with[@"v:beat"]).count >= MAX(kLeast, theme.songs.count * 0.6);
            YTMUCard *c = [self card:club ? [[theme.name componentsSeparatedByString:@" "].firstObject stringByAppendingString:@" club"] : [NSString stringWithFormat:theme.language || [theme.mark hasSuffix:@"/soundtrack"] ? @"Your %@ songs" : @"Your %@", theme.inside]
                               words:club ? Fill(kBeat, theme, YES) : theme.asked icon:club ? @"waveform" : theme.icon hue:theme.hue about:club ? @[theme.mark, @"v:beat"] : @[theme.mark]];
            c.note = club ? @"mostly beat" : nil;
            // "Dance" has all of techno in it, and English is what most songs are in: the narrower name says more.
            double says = [theme.mark isEqualToString:@"l:en"] ? 0.3 : theme.language ? 0.7 : club ? 1.3 : theme.wide ? 0.5 : 1;
            add(c, theme, club ? @"v:beat" : nil, scored(theme.songs, says * (0.8 + 0.2 * theme.naming), c));
            if (says == 0.3) continue;
        }
        double whole = theme ? theme.songs.count : self.songs.count;
        NSMutableArray<NSArray *> *ways = [NSMutableArray array]; // mark, card, liking
        for (size_t k = 0; k < sizeof kFlavours / sizeof *kFlavours; k++) {
            const Flavour *f = &kFlavours[k];
            NSString *mark = @(f->mark);
            // Every club track is one to dance to, and hardly any song of a language is without words.
            if ([mark isEqualToString:@"v:beat"] && club) continue; // that's it already
            if ([mark isEqualToString:@"v:none"] && (theme.language || [theme.mark hasPrefix:@"l:"])) continue;
            NSString *name = theme ? Fill(f->name, theme, NO) : @(f->alone), *note = @(f->note);
            const char *asks = f->asks;
            BOOL dark = [mark isEqualToString:@"f:sad"] && theme.club;
            if (dark) { name = [@"Dark " stringByAppendingString:theme.inside]; note = @"dark"; asks = "dark %@"; }
            YTMUCard *c = [self card:name words:Fill(asks, theme, YES) icon:@(f->icon) hue:theme ? theme.hue : f->hue about:theme ? @[theme.mark, mark] : @[mark]];
            c.note = note;
            [ways addObject:@[mark, c, @(f->liking)]];
        }
        for (NSString *mark in self.with) {
            // The last twenty years are most people's whole library.
            if (![mark hasPrefix:@"d:"] || !theme || [mark substringFromIndex:2].integerValue + 20 > year) continue;
            NSString *decade = DecadeName([mark substringFromIndex:2].integerValue);
            YTMUCard *c = [self card:[NSString stringWithFormat:@"%@ %@", decade, theme.inside] words:[NSString stringWithFormat:@"%@ %@", decade, theme.asked] icon:@"clock.arrow.circlepath" hue:theme.hue about:@[theme.mark, mark]];
            c.note = [@"from the " stringByAppendingString:decade];
            [ways addObject:@[mark, c, @0.8]];
        }
        for (NSArray *way in ways) {
            NSIndexSet *these = Both(theme.songs, self.with[way[0]] ?: [NSIndexSet indexSet]);
            if (these.count < kLeast) continue;
            // More of it than in the rest of their music is what makes it theirs; all of it says nothing.
            double share = these.count / whole, usual = (double)self.with[way[0]].count / self.songs.count, liking = [way[2] doubleValue];
            if (share > 0.85) continue;
            if (theme) liking *= MAX(0.6, MIN(1.2, share / usual)) * (share > 0.6 ? 0.6 : 0.9);
            add(way[1], theme, way[0], scored(these, liking * (theme ? 1 : 0.4), way[1]));
        }
    }
    return out;
}

// The best of them, each unlike those before it. "picked" gets them added.
- (NSArray<YTMUCard *> *)pick:(NSUInteger)count from:(NSArray<YTMUDeckIdea *> *)ideas after:(NSMutableArray<YTMUDeckIdea *> *)picked {
    NSMutableArray<YTMUDeckIdea *> *left = [ideas mutableCopy];
    [left removeObjectsInArray:picked];
    NSUInteger before = picked.count;
    for (NSUInteger tries = 0; picked.count < before + count && left.count && tries < 14; tries++) {
        YTMUDeckIdea *best = nil; double most = -1;
        for (YTMUDeckIdea *i in left) {
            double s = i.score;
            // What they play most opens the row; after it, something more telling than another whole kind.
            if (!i.way) s *= picked.count ? 0.45 : 1.6;
            for (YTMUDeckIdea *p in picked) {
                if (p.theme && i.theme) s *= MAX(0.15, 1 - Shared(p.theme.songs, i.theme.songs)); // another of their worlds first
                if (!p.theme && !i.theme) s *= 0.4;
                if (p.way && [p.way isEqualToString:i.way]) s *= 0.3;
            }
            if (s > most) { most = s; best = i; }
        }
        [left removeObject:best];
        if (![self may:best.card]) { tries--; continue; }
        YTMUFitting *f = self.fits([best.card query]);
        if (f.sure.count < kLeast || ![self isNew:f.sure]) continue;
        best.card.count = f.sure.count;
        best.card.note = Songs(f.sure.count, best.way ? best.card.note : nil);
        [self put:best.card songs:f.sure];
        [picked addObject:best];
    }
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    for (YTMUDeckIdea *i in [picked subarrayWithRange:NSMakeRange(before, picked.count - before)]) [cards addObject:i.card];
    return cards;
}

// What they mostly play in one part of the day.
- (YTMUDeckIdea *)partOfDayBesides:(NSArray<YTMUDeckIdea *> *)picked {
    if (!self.facts.listening) return nil;
    NSInteger now = YTMUDayPartAt(self.facts.now);
    NSMutableDictionary<NSString *, NSNumber *> *place = [NSMutableDictionary dictionary];
    [self.songs enumerateObjectsUsingBlock:^(YTMUShelfSong *s, NSUInteger i, BOOL *stop) { if (s.track.videoId) place[s.track.videoId] = @(i); }];
    for (int i = 0; i < 8; i++) { // this one first, and first those of a kind that isn't there yet
        YTMUDayPart part = (now + i) % 4;
        NSString *when = @[@"nights", @"mornings", @"afternoons", @"evenings"][(NSUInteger)part];
        if ([self.facts.before containsObject:[@"s:part " stringByAppendingString:when]]) continue;
        NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
        NSMutableIndexSet *at = [NSMutableIndexSet indexSet];
        for (YTMUTrack *t in [self.facts.listening songsMostlyIn:part limit:50]) {
            YTMUShelfSong *s = [self.facts.shelf songFor:t.videoId];
            if (!s || ![self mayPlay:s.track]) continue;
            [songs addObject:s.track]; [at addIndex:place[s.track.videoId].unsignedIntegerValue];
        }
        if (songs.count < kLeast) continue;
        YTMUDeckTheme *theme = nil; // the closest name for nearly all of them
        for (YTMUDeckTheme *t in self.themes) if (Both(at, t.songs).count >= songs.count * 0.9 && (!theme || t.songs.count < theme.songs.count)) theme = t;
        if (theme) {
            NSMutableArray *rest = [NSMutableArray array];
            for (YTMUTrack *t in songs) if ([theme.songs containsIndex:place[t.videoId].unsignedIntegerValue]) [rest addObject:t];
            if (rest.count >= kLeast) songs = rest; else theme = nil;
        }
        BOOL there = NO;
        for (YTMUDeckIdea *p in picked) if (theme && p.theme && Both(theme.songs, p.theme.songs).count > theme.songs.count / 2) there = YES;
        if ((i < 4 && there) || ![self isNew:songs]) continue;
        NSString *name = theme ? [NSString stringWithFormat:@"%@ %@", theme.name, when] : [@"Your " stringByAppendingString:when];
        YTMUCard *c = [self card:name start:[YTMUStart these:songs title:theme ? name : [@"My " stringByAppendingString:when]] key:[@"part " stringByAppendingString:when]
                            note:@[@"what you play at night", @"what you play in the morning", @"what you play in the afternoon", @"what you play in the evening"][(NSUInteger)part]
                            icon:@[@"moon", @"sunrise", @"sun.max", @"sunset"][(NSUInteger)part] hue:[@[@0.68, @0.1, @0.55, @0.03][(NSUInteger)part] doubleValue] about:theme ? @[theme.mark] : @[]];
        if (![self may:c]) continue;
        [self put:c songs:songs];
        YTMUDeckIdea *idea = [YTMUDeckIdea new];
        idea.card = c; idea.theme = theme; idea.way = @"part";
        return idea;
    }
    return nil;
}

// Kinds that have hardly a song in common, the most played first.
- (NSArray<YTMUDeckTheme *> *)worldsApart:(NSUInteger)count {
    NSMutableArray<YTMUDeckTheme *> *out = [NSMutableArray array];
    for (YTMUDeckTheme *t in self.themes) {
        BOOL apart = YES;
        for (YTMUDeckTheme *o in out) if (Shared(t.songs, o.songs) > kApart) { apart = NO; break; }
        if (apart) [out addObject:t];
        if (out.count == count) break;
    }
    return out;
}

- (YTMUCard *)mix:(YTMUCard *)card note:(NSString *)note {
    if (![self may:card]) return nil;
    YTMUFitting *f = self.fits([card query]);
    if (f.sure.count < kLeast || f.most < kLeast) return nil;
    card.count = f.most;
    card.note = note;
    [self put:card songs:nil];
    return card;
}

// Four kinds far apart, a quarter each, or three; others when they've asked for new ones.
- (YTMUCard *)everything {
    NSArray<YTMUDeckTheme *> *kinds = [self worldsApart:5];
    for (NSUInteger n = 4, tries = 0; n > 2; n--) for (unsigned some = 0; some < 1u << kinds.count && tries < 6; some++) {
        if (__builtin_popcount(some) != (int)n) continue; // the kinds they like most first
        NSMutableArray<YTMUDeckTheme *> *k = [NSMutableArray array];
        for (NSUInteger i = 0; i < kinds.count; i++) if (some >> i & 1) [k addObject:kinds[i]];
        NSString *much = n == 4 ? @"a quarter " : @"a third ";
        NSArray<NSString *> *inside = [[k subarrayWithRange:NSMakeRange(1, n - 1)] valueForKey:@"inside"];
        YTMUCard *c = [self card:@"A bit of everything" words:[much stringByAppendingString:[[k valueForKey:@"asked"] componentsJoinedByString:[@", " stringByAppendingString:much]]]
                            icon:@"shuffle" hue:0.47 about:[@[@"mix"] arrayByAddingObjectsFromArray:[k valueForKey:@"mark"]]];
        if ([self.facts.before containsObject:c.key]) continue;
        tries++;
        NSString *most = [[@[k[0].name] arrayByAddingObjectsFromArray:[inside subarrayWithRange:NSMakeRange(0, n - 2)]] componentsJoinedByString:@", "];
        if ((c = [self mix:c note:[NSString stringWithFormat:@"%@ and %@", most, inside.lastObject]])) return c;
    }
    return nil;
}

- (NSArray<YTMUCard *> *)madeForYou {
    NSArray<YTMUDeckIdea *> *ideas = [self ideas];
    NSMutableArray<YTMUDeckIdea *> *picked = [NSMutableArray array];
    NSMutableArray<YTMUCard *> *cards = [[self pick:1 from:ideas after:picked] mutableCopy];
    YTMUDeckIdea *part = [self partOfDayBesides:picked];
    if (part) { [picked addObject:part]; [cards addObject:part.card]; }
    YTMUCard *everything = [self everything];
    NSUInteger room = 6 - cards.count - (everything != nil);
    [cards addObjectsFromArray:[self pick:room from:ideas after:picked]];
    if (everything) [cards addObject:everything];
    return cards;
}

#pragma mark Two worlds

- (NSArray<YTMUCard *> *)worlds {
    NSArray<YTMUDeckTheme *> *kinds = [self worldsApart:5];
    NSMutableArray<NSArray *> *pairs = [NSMutableArray array]; // score, one, other
    for (NSUInteger i = 0; i < kinds.count; i++) for (NSUInteger j = i + 1; j < kinds.count; j++) [pairs addObject:@[@(kinds[i].taste * kinds[j].taste), kinds[i], kinds[j]]];
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    NSMutableArray<NSArray *> *made = [NSMutableArray array]; // score, card, note, pair
    for (NSArray *p in pairs) for (int half = 0; half < 2; half++) {
        YTMUDeckTheme *a = p[1], *b = p[2];
        if (a.energy > b.energy) { a = p[2]; b = p[1]; } // from the calmer one to the wilder one
        if (!half && b.energy - a.energy < 0.08) continue; // it wouldn't go anywhere
        YTMUCard *c = half
            ? [self card:[NSString stringWithFormat:@"%@ × %@", a.name, b.name] words:[NSString stringWithFormat:@"half %@, half %@", a.asked, b.asked] icon:@"circle.lefthalf.fill" hue:b.hue about:@[@"mix", a.mark, b.mark]]
            : [self card:[NSString stringWithFormat:@"%@ into %@", a.name, b.inside] words:[NSString stringWithFormat:@"%@ first, then %@", a.asked, b.asked] icon:@"arrow.right.circle" hue:a.hue about:@[@"mix", a.mark, b.mark]];
        [made addObject:@[@([p[0] doubleValue] * [self standing:c]), c, half ? @"Half and half" : [NSString stringWithFormat:@"Starts with %@, ends with %@", a.inside, b.inside], p]];
    }
    NSMutableArray<NSArray *> *used = [NSMutableArray array];
    for (NSUInteger tries = 0; cards.count < 3 && made.count && tries < 6; tries++) {
        BOOL half = cards.count == 1; // the second one, when there's a choice
        NSArray *best = nil; double most = -1;
        for (NSArray *m in made) {
            YTMUCard *c = m[1];
            double s = [m[0] doubleValue] * ([[c.words substringToIndex:5] isEqualToString:@"half "] == half ? 1 : 0.2);
            for (NSArray *u in used) for (int i = 1; i < 3; i++) if ([u containsObject:m[3][i]]) s *= 0.5;
            if (s > most) { most = s; best = m; }
        }
        [made removeObject:best];
        YTMUCard *c = [self mix:best[1] note:best[2]];
        if (!c) continue;
        [cards addObject:c]; [used addObject:best[3]];
        for (NSArray *m in [made copy]) if (m[3] == best[3]) [made removeObject:m]; // one card for two kinds
    }
    return cards;
}

#pragma mark Your kinds

- (NSArray<YTMUCard *> *)kinds {
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    NSMutableArray<NSSet<NSString *> *> *theirs = [NSMutableArray array];
    for (YTMUDeckTheme *t in self.themes) {
        if (cards.count == kThemes) break;
        YTMUCard *c = [self card:t.name words:t.language ? t.asked : [@"only " stringByAppendingString:t.asked] icon:t.icon hue:t.hue about:@[t.mark]];
        c.key = [@"kind:" stringByAppendingString:t.mark];
        if (![self may:c]) continue;
        YTMUFitting *f = self.fits([c query]);
        if (f.sure.count < kLeast || AsOneOf(theirs, IdsOf(f.sure), kSameKind)) continue;
        [theirs addObject:IdsOf(f.sure)];
        c.count = f.sure.count; c.note = Songs(c.count, nil);
        [self put:c songs:nil];
        [cards addObject:c];
    }
    NSUInteger more = 0;
    for (YTMUDeckTheme *t in self.styles) {
        if (more == 6) break;
        YTMUCard *c = [self card:t.name words:t.asked icon:t.icon hue:t.hue about:@[t.mark]];
        c.key = [@"kind:" stringByAppendingString:t.mark];
        if (![self may:c]) continue;
        c.fresh = YES; c.note = @"Yours and new ones";
        [self put:c songs:nil];
        [cards addObject:c]; more++;
    }
    return cards;
}

#pragma mark Looking back

- (NSArray<YTMUCard *> *)lookingBack {
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    NSArray<YTMUTrack *> *(^theirs)(NSArray<YTMUTrack *> *) = ^NSArray *(NSArray<YTMUTrack *> *songs) { // as they have them, without those never to be played
        NSMutableArray *out = [NSMutableArray array];
        for (YTMUTrack *t in songs) {
            YTMUTrack *own = [self.facts.shelf songFor:t.videoId].track;
            if (own && ![out containsObject:own] && [self mayPlay:own]) [out addObject:own];
        }
        return out;
    };
    void (^these)(NSString *, NSString *, NSArray<YTMUTrack *> *, NSString *, NSString *, double) = ^(NSString *name, NSString *key, NSArray<YTMUTrack *> *songs, NSString *note, NSString *icon, double hue) {
        songs = theirs(songs);
        if (songs.count < kLeast || cards.count == 5) return;
        YTMUCard *c = [self card:name start:[YTMUStart these:songs title:name] key:key note:note icon:icon hue:hue about:@[]];
        if (![self may:c]) return;
        [self put:c songs:nil];
        [cards addObject:c];
    };

    NSMutableArray<YTMUTrack *> *often = [NSMutableArray array];
    for (YTMUTrack *t in [self.facts.listening songsSince:self.facts.now - 28 * kDay by:nil limit:30]) if (t.playCount >= 3) [often addObject:t];
    if (often.count < kLeast) { // what YouTube Music says they play most lately
        [often removeAllObjects];
        for (YTMUShelfSong *s in self.songs) if (s.track.replayRank) [often addObject:s.track];
        [often sortUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) { return a.replayRank < b.replayRank ? NSOrderedAscending : a.replayRank > b.replayRank ? NSOrderedDescending : NSOrderedSame; }];
        if (often.count > 30) [often removeObjectsInRange:NSMakeRange(30, often.count - 30)];
    }
    these(@"On repeat", @"repeat", often, @"your most played lately", @"repeat", 0.35);

    YTMUStart *month = nil, *new_ = nil;
    for (YTMUStart *s in [YTMUStart startsFrom:self.facts.listening library:self.facts.library ?: @[] now:self.facts.now]) {
        if (s.kind == YTMUStartMonth) month = s; else if (s.kind == YTMUStartNew) new_ = s;
        if (s.kind != YTMUStartForgotten || !self.facts.listening) continue; // when they played it last isn't known then
        YTMUCard *c = [self card:@"Loved, then lost" start:s key:@"forgotten" note:nil icon:@"heart" hue:0.96 about:@[]];
        if (![self may:c]) continue;
        YTMUFitting *f = self.fits([c query]);
        if (f.sure.count < kLeast) continue;
        c.count = f.sure.count; c.note = Songs(c.count, @"not played in months");
        [self put:c songs:nil];
        [cards addObject:c];
    }

    // The years behind them, by how much of them they play.
    NSInteger year = [self year];
    NSMutableArray<YTMUDeckIdea *> *decades = [NSMutableArray array];
    for (NSString *mark in self.with) {
        NSInteger from = [mark hasPrefix:@"d:"] ? [mark substringFromIndex:2].integerValue : 0;
        if (!from || from + 10 > year || self.with[mark].count < kLeast) continue;
        NSString *name = DecadeName(from);
        YTMUDeckIdea *i = [YTMUDeckIdea new];
        i.card = [self card:[@"Back to the " stringByAppendingString:name] words:[name stringByAppendingString:@" songs"] icon:@"clock.arrow.circlepath" hue:fmod(0.05 + (from % 100) / 100.0, 1) about:@[mark]];
        i.way = mark; i.card.note = nil;
        i.score = [self tasteFor:self.with[mark]] * (from + 20 > year ? 0.4 : 1) * [self standing:i.card]; // the last ones are most people's whole library
        [decades addObject:i];
    }
    NSArray *years = [self pick:MIN((NSUInteger)2, 5 - cards.count) from:decades after:[NSMutableArray array]];
    for (YTMUCard *c in years) c.note = Songs(c.count, nil);
    [cards addObjectsFromArray:years];

    if (month.songs) these(month.name, @"month", month.songs, @"what you played", @"calendar", 0.55);
    if (new_.songs) these(@"New to you", @"new", new_.songs, @"found this month", @"sparkles", 0.15);

    NSMutableArray<YTMUTrack *> *liked = [NSMutableArray array];
    for (YTMUShelfSong *s in self.songs) if (s.track.likedRank) [liked addObject:s.track];
    if (liked.count >= 60) {
        [liked sortUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) { return a.likedRank < b.likedRank ? NSOrderedAscending : a.likedRank > b.likedRank ? NSOrderedDescending : NSOrderedSame; }];
        these(@"Just liked", @"just liked", [liked subarrayWithRange:NSMakeRange(0, 30)], @"your latest likes", @"hand.thumbsup", 0.6);
        if (self.facts.allLikes) these(@"Where it began", @"first likes", [[[liked subarrayWithRange:NSMakeRange(liked.count - 30, 30)] reverseObjectEnumerator] allObjects], @"the first you liked", @"flag", 0.3);
    }
    return cards;
}

#pragma mark One step further

- (NSArray<YTMUCard *> *)further {
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    BOOL (^put)(YTMUCard *) = ^BOOL(YTMUCard *c) {
        if (![self may:c]) return NO;
        c.fresh = YES;
        [self put:c songs:nil];
        [cards addObject:c];
        return YES;
    };
    // The artists they play most, and how many songs of each they have.
    NSMutableDictionary<NSString *, NSNumber *> *plays = [NSMutableDictionary dictionary], *songs = [NSMutableDictionary dictionary];
    const double *w = self.weights.bytes;
    [self.songs enumerateObjectsUsingBlock:^(YTMUShelfSong *s, NSUInteger i, BOOL *stop) {
        NSString *by = [s.track.artist componentsSeparatedByString:@" · "].firstObject;
        if (!by.length || w[i] <= 0 || ![self mayPlay:s.track]) return;
        plays[by] = @(plays[by].doubleValue + w[i]); songs[by] = @(songs[by].intValue + 1);
    }];
    NSArray<NSString *> *artists = [plays.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult r = [plays[b] compare:plays[a]];
        return r == NSOrderedSame ? [a compare:b] : r;
    }];

    // A style next to one of theirs, of which they have hardly a song.
    NSMutableArray<YTMUDeckIdea *> *doors = [NSMutableArray array];
    for (YTMUDeckTheme *t in [self.themes arrayByAddingObjectsFromArray:self.styles]) {
        if (![t.mark hasPrefix:@"k:"]) continue;
        NSString *kind = [t.mark substringFromIndex:2], *genre = [YTMUVocabulary styleNamed:kind].genre ?: kind;
        NSMutableArray<NSString *> *beside = [NSMutableArray array];
        for (YTMUStyle *s in YTMUVocabulary.styles) if ([s.genre isEqualToString:genre] && ![s.name isEqualToString:kind]) [beside addObject:s.name];
        if (genre == kind) [beside addObjectsFromArray:[YTMUVocabulary genresWith:kind]];
        [beside enumerateObjectsUsingBlock:^(NSString *b, NSUInteger i, BOOL *stop) {
            if (self.with[[@"k:" stringByAppendingString:b]].count >= 3) return;
            YTMUDeckTheme *next = ThemeFor([@"k:" stringByAppendingString:b]);
            YTMUDeckIdea *d = [YTMUDeckIdea new];
            d.theme = t;
            d.card = [self card:[@"Next door: " stringByAppendingString:next.inside] words:[next.asked stringByAppendingString:@" i've never heard"] icon:@"arrow.up.right" hue:next.hue about:@[next.mark]];
            d.card.note = [NSString stringWithFormat:@"Beside your %@, new to you", t.inside];
            d.score = t.taste * [self standing:d.card] / (1 + 0.1 * i);
            [doors addObject:d];
        }];
    }
    [doors sortUsingComparator:^NSComparisonResult(YTMUDeckIdea *a, YTMUDeckIdea *b) { return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : [a.card.key compare:b.card.key]; }];
    for (YTMUDeckIdea *d in doors) if (put(d.card)) break;

    if (artists.count >= kFewArtists) {
        YTMUCard *c = [self card:@"Hidden ones" words:@"hidden gems by artists i play" icon:@"eye" hue:0.45 about:@[]];
        c.settings = @{@"artists": [artists subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, artists.count))], @"popularity": @"hidden", @"discovery": @1, @"new_asked": @YES};
        c.note = self.facts.listening ? @"Little-known songs by artists you play" : @"Little-known songs by artists you like";
        put(c);
    }
    NSMutableArray<NSString *> *once = [NSMutableArray array];
    for (NSString *a in artists) if (songs[a].intValue == 1 && once.count < 10) [once addObject:a];
    if (once.count >= kFewArtists) {
        YTMUCard *c = [self card:@"There's more" words:@"more by artists i have one song of" icon:@"plus.circle" hue:0.38 about:@[]];
        c.settings = @{@"artists": once, @"discovery": @1, @"new_asked": @YES};
        c.note = @"By artists you have one song of";
        put(c);
    }
    for (NSString *a in artists) {
        if (songs[a].intValue < 2) continue;
        YTMUCard *c = [self card:[@"Like " stringByAppendingString:a] start:[YTMUStart alike:a] key:[@"alike " stringByAppendingString:a] note:nil icon:@"person.2" hue:Hue(a) about:@[]];
        c.note = @"Other artists, yours and new ones";
        if ([self.facts.before containsObject:c.key]) continue;
        if (put(c)) break;
    }
    return cards;
}

#pragma mark What are you doing?

- (NSArray<YTMUCard *> *)doing {
    static const struct { const char *name, *words, *icon; double hue; const char *order; } kDoing[] = { // order: its place at night, in the morning, afternoon, evening
        {"Gym", "workout songs", "flame", 0.02, "5124"}, {"Driving", "songs for driving", "car", 0.55, "3231"}, {"Studying", "music for studying", "book", 0.62, "2313"},
        {"Party", "party songs", "star", 0.85, "4642"}, {"Can't sleep", "music to fall asleep to", "moon.zzz", 0.7, "1566"}, {"Cooking", "songs for cooking", "timer", 0.09, "6455"}};
    NSInteger part = YTMUDayPartAt(self.facts.now);
    NSMutableArray<YTMUCard *> *cards = [NSMutableArray array];
    for (char place = '1'; place <= '6'; place++) for (int i = 0; i < 6; i++) {
        if (kDoing[i].order[part] != place) continue;
        YTMUCard *c = [self card:@(kDoing[i].name) words:@(kDoing[i].words) icon:@(kDoing[i].icon) hue:kDoing[i].hue about:@[]];
        c.key = [@"doing:" stringByAppendingString:c.name.lowercaseString];
        if (![self may:c]) continue;
        NSUInteger own = self.songs.count >= kLeast ? self.fits([c query]).sure.count : 0;
        c.fresh = own < kLeast;
        c.count = c.fresh ? 0 : own;
        c.note = c.fresh ? @"With new songs" : Songs(own, nil);
        [self put:c songs:nil];
        [cards addObject:c];
    }
    return cards;
}

@end
