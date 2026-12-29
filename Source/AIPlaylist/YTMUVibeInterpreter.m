#import "YTMUVibeInterpreter.h"
#import "YTMUListEdits.h"
#import "YTMUAIClient.h"
#import "YTMUSongFeatures.h"
#import "YTMUInnerTube.h"
#import "YTMUArtistNames.h"
#import "YTMURequestParts.h"
#import "YTMUTextMatching.h"
#import "YTMUVocabulary.h"
#import "YTMUWordModel.h"

@implementation YTMURefinement
@end


#pragma mark - Helpers

// "My top songs", "my favs", "fav songs", "most played", "on repeat", "songs I play the most":
// their own favourites. ("Top 10 hits of 2012" and "best rap songs" aren't: they aren't theirs.)
static BOOL MeansFavorites(NSString *t) {
    return Matches(t, @"\\bmy (all[- ]time )?(top|fav|fave|favs|faves|favorite|favourite|favorites|favourites|most[- ]played|most listened|best|go[- ]to|bangers|jams)\\b"
                      @"|\\b(fav|fave|favs|faves|favorite|favourite|favorites|favourites) (songs|tracks|music)\\b"
                      @"|\\bmost[- ](played|listened)\\b|\\bon repeat\\b"
                      @"|\\bi (play|listen to|love|replay)( the)? most\\b|\\btop (songs|tracks) of mine\\b");
}

static NSString *GenreIn(NSString *phrase) {
    return [YTMUVocabulary genresAskedIn:phrase rest:NULL].firstObject;
}

// The languages a text names, in its order.
static NSArray<NSString *> *LanguagesIn(NSString *text) {
    NSMutableArray<NSArray *> *found = [NSMutableArray array];
    for (NSString *name in YTMUVocabulary.languages) {
        NSTextCheckingResult *m = FirstMatch([NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", [NSRegularExpression escapedPatternForString:name]], text);
        if (m) [found addObject:@[@(m.range.location), YTMUVocabulary.languages[name]]];
    }
    [found sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { NSComparisonResult c = [a[0] compare:b[0]]; return c ?: [a[1] compare:b[1]]; }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *f in found) if (![out containsObject:f[1]]) [out addObject:f[1]];
    return out;
}

static NSString *LanguageIn(NSString *phrase) {
    return LanguagesIn(phrase).firstObject;
}

static NSArray *Add(NSArray *arr, NSString *v) {
    if (!v.length || [arr containsObject:v]) return arr ?: @[];
    return [(arr ?: @[]) arrayByAddingObject:v];
}
static NSArray *Remove(NSArray *arr, NSString *v) {
    NSMutableArray *m = [arr ?: @[] mutableCopy]; if (v) [m removeObject:v]; return m;
}
static NSArray *Union(NSArray *a, NSArray *b) {
    NSArray *out = a ?: @[];
    for (NSString *x in b) out = Add(out, x);
    return out;
}
static double Clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

static NSInteger ThisYear(void) {
    return [[NSCalendar currentCalendar] component:NSCalendarUnitYear fromDate:[NSDate date]];
}

#pragma mark - Names

static NSString *NormName(NSString *s) { return [YTMUArtistNames normalized:s]; }
static BOOL OccursIn(NSString *name, NSString *text) { return [YTMUArtistNames name:name occursIn:text]; }
static BOOL IsPlainPhrase(NSString *norm) { return [YTMUArtistNames isPlain:norm]; }

// The artist a phrase names. `names`: normalized name -> how to write it (the artists of the
// playlist being changed, and the stand-ins of YTMUArtistNames). Nil for plain words.
static NSString *ArtistNamed(NSString *phrase, NSDictionary<NSString *, NSString *> *names) {
    NSString *n = NormName(phrase);
    if (n.length < 2) return nil;
    if (names[n]) return names[n];
    if (IsPlainPhrase(n)) return nil;
    if (names.count) {
        NSString *hit = names[[@"the " stringByAppendingString:n]];
        if (hit) return hit;
        // "swift" for Taylor Swift
        if (n.length >= 4) for (NSString *key in names) if (OccursIn(n, key)) return names[key];
    }
    return [YTMUArtistNames artistNamed:phrase loosely:YES];
}

static NSDictionary<NSString *, NSString *> *ArtistsFromTitles(NSArray<NSString *> *titles) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *title in titles) {
        NSRange r = [title rangeOfString:@" — " options:NSBackwardsSearch];
        if (r.location == NSNotFound) continue;
        NSString *primary = [[[title substringFromIndex:NSMaxRange(r)] componentsSeparatedByString:@" · "] firstObject];
        for (NSString *p in [YTMUArtistNames partsOf:primary]) {
            NSString *n = NormName(p);
            if (n.length >= 2 && !out[n]) out[n] = p;
        }
    }
    return out;
}

static NSArray *AddName(NSArray *arr, NSString *name) {
    NSString *n = NormName(name);
    if (!n.length) return arr ?: @[];
    for (NSString *a in arr) if ([NormName(a) isEqualToString:n]) return arr;
    return [(arr ?: @[]) arrayByAddingObject:Trim(name)];
}

static NSArray *RemoveName(NSArray *arr, NSString *name) {
    NSString *n = NormName(name);
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *a in arr) {
        NSString *an = NormName(a);
        if (![an isEqualToString:n] && !(n.length >= 4 && OccursIn(n, an))) [out addObject:a];
    }
    return out;
}

static NSArray *UnionNames(NSArray *a, NSArray *b) {
    NSArray *out = a ?: @[];
    for (NSString *x in b) out = AddName(out, x);
    return out;
}

static BOOL IsExcluded(YTMUVibeQuery *q, NSString *artist) {
    NSString *n = NormName(artist);
    for (NSString *a in q.excludeArtists) { NSString *an = NormName(a); if ([an isEqualToString:n] || OccursIn(an, n)) return YES; }
    for (NSString *t in q.excludeTerms) if (OccursIn(NormName(t), n)) return YES;
    return NO;
}

static void ExcludeArtist(YTMUVibeQuery *q, NSString *artist) {
    NSString *n = NormName(artist);
    q.excludeArtists = AddName(q.excludeArtists, artist.lowercaseString);
    q.artists = RemoveName(q.artists, artist);
    q.similarArtists = RemoveName(q.similarArtists, artist);
    NSMutableArray *seeds = [NSMutableArray array];
    for (NSString *s in q.seeds) if (!OccursIn(n, NormName(s))) [seeds addObject:s];
    q.seeds = seeds;
}

// The text with the given names taken out ("twenty one pilots" isn't a song count).
static NSString *TextWithout(NSString *text, NSArray<NSString *> *names) {
    NSString *out = text ?: @"";
    for (NSString *name in names) {
        if (!name.length || !out.length) continue;
        NSString *p = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", [NSRegularExpression escapedPatternForString:Trim(name)]];
        out = [out stringByReplacingOccurrencesOfString:p withString:@" " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, out.length)];
    }
    return out;
}

// "juice wrld, drake and adele" -> its parts.
static NSArray<NSString *> *SplitList(NSString *phrase) {
    if (!phrase.length) return @[];
    NSString *s = [phrase stringByReplacingOccurrencesOfString:@"\\s*(?:,|\\band\\b|\\bor\\b|\\bnor\\b|\\bplus\\b)\\s*" withString:@"\x01"
                                                       options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, phrase.length)];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByString:@"\x01"]) { NSString *x = Trim(p); if (x.length) [out addObject:x]; }
    return out.count > 6 ? [out subarrayWithRange:NSMakeRange(0, 6)] : out;
}

// Names in a list, keeping a known name whole ("Florence and the Machine").
static NSArray<NSString *> *NamesIn(NSString *phrase, NSDictionary *playlist) {
    NSString *p = Trim(phrase);
    if (!p.length) return @[];
    if (ArtistNamed(p, playlist)) return @[p];
    return SplitList(p);
}

#pragma mark - Numbers and eras

// Songs asked for; 0 when the request gives no number of them.
// "10 songs", "10 classical english tracks", "a playlist of 10", "top 20", "a few songs".
static NSInteger CountIn(NSString *text) {
    NSString *t = [YTMURequestParts digitized:text];
    NSString *noun = @"(?:songs?|tracks?|tunes|bangers|hits|jams|pieces|numbers|records|bops|anthems|classics|ones|ballads|love\\s+songs)";
    NSArray<NSString *> *patterns = @[
        @"\\b(\\d{1,3})\\s*-\\s*(?:songs?|tracks?)\\b",
        [NSString stringWithFormat:@"(?<!last )(?<!first )\\b(\\d{1,3})\\s+(?:(?!(?:hours?|hrs?|minutes?|mins?|seconds?|secs?|bpm|years?|percent|times?|to|or|and)\\b)[\\p{L}\\p{M}\\p{N}&'’\\-]+\\s+){0,5}?%@\\b", noun],
        @"\\b(\\d{1,3})(?:songs?|tracks?)\\b",
        @"\\b(?:playlist|mix|list|set|selection|compilation|queue)\\s+(?:of|with)\\s+(?:about\\s+|around\\s+|like\\s+|exactly\\s+|only\\s+|just\\s+|maybe\\s+|roughly\\s+|some\\s+|approximately\\s+)?(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|hours?|hrs?|minutes?|mins?|years?|artists?|albums?|genres?))",
        @"\\b(?:top|best|greatest)\\s+(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|years?|hours?|minutes?|artists?|albums?|genres?|singers?|bands?))",
        @"\\b(\\d{1,3})\\s+of\\s+(?:them|those|these)\\b",
        [NSString stringWithFormat:@"\\b(\\d{1,3})\\s+of\\s+(?!\\d)(?:[^\\s,;]+\\s+){1,4}?%@\\b", noun],
        @"\\b(\\d{1,3})\\s+of\\s+zq[a-z]{2}\\b"]; // "5 of drake's hits", the artist as its stand-in
    for (NSString *p in patterns) {
        for (NSTextCheckingResult *m in AllMatches(p, t)) {
            NSInteger n = [Group(m, 1, t) integerValue];
            if (n >= 1) return MIN((NSInteger)YTMUMostSongs, n);
        }
    }
    // "Tamil and Sinhala songs, 30"
    NSInteger last = FirstInt(t, @"[,;.!:–—-]\\s*(?:(?:like|about|around|maybe|just|only)\\s+)?(\\d{1,3})(?:\\s*(?:please|max|total|or\\s+so|of\\s+them))?\\s*$", 1);
    if (last >= 3) return MIN((NSInteger)YTMUMostSongs, last);
    if (Matches(t, @"^\\s*(?:just\\s+|only\\s+|give\\s+me\\s+|i\\s+want\\s+)?(?:a\\s+)?(?:few|handful\\s+of)\\s+(?:[\\p{L}'-]+\\s+){0,3}(?:songs|tracks)\\b")) return 6;
    if (Matches(t, @"\\b(?:short|quick|small|mini|tiny|little)\\s+(?:[\\p{L}'-]+\\s+){0,2}(?:playlist|mix|list|set)\\b")) return 12;
    if (Matches(t, @"\\b(?:long|huge|massive|big|giant|endless)\\s+(?:[\\p{L}'-]+\\s+){0,2}(?:playlist|mix|list|set)\\b")) return 50;
    return 0;
}

// "All my techno songs", "everything I like by her", "every Tamil song I have": as many as there are.
static BOOL WantsEverything(NSString *t) {
    NSString *mine = @"(?:i(?:'ve|\\s+have|\\s+ever|\\s+already)?\\s+(?:have|like[ds]?|love[ds]?|got|own|saved|know|listen(?:ed)?\\s+to|play(?:ed)?)|in\\s+my\\s+(?:library|likes|liked\\s+songs|history)|(?:from|of)\\s+my\\s+(?:library|likes|liked\\s+songs|history))\\b";
    NSString *songs = @"(?:songs?|tracks?|tunes|music|stuff|bangers|hits|ones)";
    return Matches(t, [NSString stringWithFormat:@"^\\W*(?:(?:please|just|give\\s+me|play(?:\\s+me)?|make(?:\\s+me)?(?:\\s+a\\s+(?:playlist|mix|list)\\s+(?:of|with))?|put|i\\s+want|a\\s+(?:playlist|mix|list)\\s+(?:of|with))\\s+)*(?:"
                                                @"all\\s+(?:of\\s+)?my\\s+(?!friends?|day|life|exes|time)(?:[^\\s,;]+\\s+){0,4}?%@\\b"
                                                @"|(?:all(?:\\s+of)?(?:\\s+the)?|every(?:\\s+single)?)\\s+(?:[^\\s,;]+\\s+){0,4}?%@\\s+(?:(?:that|which)\\s+)?(?:by\\s+(?:[^\\s,;]+\\s+){1,3}?)?%@"
                                                @"|everything\\s+(?:(?:that|which)\\s+)?(?:(?:[^\\s,;]+\\s+){1,3}?)?%@)", songs, songs, mine, mine]);
}

// Songs that fill a length, at about 16 an hour.
static NSInteger CountFor(NSInteger minutes) {
    if (minutes <= 0) return 0;
    return MAX(1, MIN((NSInteger)YTMUMostSongs, (NSInteger)lround(minutes >= 60 ? minutes / 60.0 * 16 : minutes / 3.5)));
}

// "make it 10", "cut it to 15": a count while changing a playlist.
static NSInteger RefineCountIn(NSString *text) {
    NSString *t = [YTMURequestParts digitized:text];
    return MIN((NSInteger)YTMUMostSongs, FirstInt(t, @"\\b(?:make\\s+(?:it|that|this)|(?:un)?till?\\s+(?:it'?s|it\\s+(?:is|has)|there'?s|there\\s+are|(?:we|i)\\s+have)|only|just|cut\\s+(?:it\\s+)?(?:down\\s+)?to|trim\\s+(?:it\\s+)?(?:down\\s+)?to|limit\\s+(?:it\\s+)?to|down\\s+to|up\\s+to|reduce\\s+(?:it\\s+)?to|shorten\\s+(?:it\\s+)?to|extend\\s+(?:it\\s+)?to|expand\\s+(?:it\\s+)?to|bring\\s+it\\s+(?:up|down)\\s+to|increase\\s+(?:it\\s+)?to|i\\s+want|give\\s+me)\\s+(\\d{1,3})\\b(?!\\s*(?:s\\b|'s|bpm|%|st\\b|nd\\b|rd\\b|th\\b|years?|hours?|hrs?|minutes?|mins?))", 1));
}

static BOOL HasCountCue(NSString *t) {
    return Matches([YTMURequestParts digitized:t], @"\\b\\d{1,3}\\b|\\b(?:hours?|minutes?|mins?|hrs?|short|long|quick|brief|few|couple|handful|lots|marathon)\\b");
}

static NSInteger DecadeStart(NSString *d) {
    NSInteger v = d.integerValue;
    if (d.length >= 4) return v;
    return v <= 20 ? 2000 + v : 1900 + v;   // "00s" 2000, "10s" 2010, "20s" 2020, "90s" 1990
}

static void DecadeSpan(NSInteger start, NSString *part, NSInteger *from, NSInteger *to) {
    NSString *p = part.lowercaseString;
    if ([p isEqualToString:@"early"]) { *from = start; *to = start + 3; }
    else if ([p hasPrefix:@"mid"]) { *from = start + 3; *to = start + 6; }
    else if ([p isEqualToString:@"late"]) { *from = start + 6; *to = start + 9; }
    else { *from = start; *to = start + 9; }
}

// Release years a request names. "2000s", "early 90s", "eighties", "from 2005"
// (that year), "2000-2010", "since 2015", "before 2000", "90s and 2000s".
static BOOL EraIn(NSString *text, NSInteger *outFrom, NSInteger *outTo) {
    NSMutableString *t = [text.lowercaseString ?: @"" mutableCopy];
    NSInteger now = ThisYear();
    NSInteger hullFrom = NSIntegerMax, hullTo = 0, openFrom = 0, openTo = NSIntegerMax;
    NSString *part = @"(?:(early|mid|late)[\\s-]+(?:the\\s+)?)?";
    NSString *decade = @"((?:19|20)\\d0|\\d0)'?s\\b";
    NSString *year = @"((?:19|20)\\d{2})\\b(?!s|'s)";

    // "since the 90s", "before the 2000s", "from the 80s onwards"
    NSString *openDecade = [NSString stringWithFormat:@"\\b(since|after|from|post|starting(?:\\s+from)?|before|pre|until|till|up\\s+to|through)\\s+(?:the\\s+)?%@\\b%@(\\s+(?:onwards?|on|and\\s+(?:later|after|up|newer|beyond)|forward))?", part, decade];
    for (NSTextCheckingResult *m in AllMatches(openDecade, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger f, e; DecadeSpan(DecadeStart(Group(m, 3, t)), Group(m, 2, t), &f, &e);
        BOOL onward = Group(m, 4, t) != nil;
        if ([word hasPrefix:@"since"] || [word hasPrefix:@"starting"] || ([word isEqualToString:@"from"] && onward)) openFrom = MAX(openFrom, f);
        else if ([word isEqualToString:@"after"] || [word isEqualToString:@"post"]) openFrom = MAX(openFrom, e + 1);
        else if ([word isEqualToString:@"before"] || [word isEqualToString:@"pre"]) openTo = MIN(openTo, f - 1);
        else if ([word isEqualToString:@"from"]) { hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e); }
        else openTo = MIN(openTo, e);
        Blank(t, m.range);
    }
    // "2010 to now"
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s*(?:-|–|—|to|till|until|through)\\s*(?:now|today|present|date|the\\s+present)\\b", t).reverseObjectEnumerator) {
        openFrom = MAX(openFrom, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    // "2000-2010", "between 1995 and 2005", "1999 to 2004"
    for (NSTextCheckingResult *m in AllMatches(@"\\b(?:from\\s+|between\\s+)?((?:19|20)\\d{2})\\s*(?:-|–|—|to|and|through|thru|till|until)\\s*((?:19|20)\\d{2}|\\d{2})\\b(?!s|'s)", t).reverseObjectEnumerator) {
        NSInteger a = [Group(m, 1, t) integerValue];
        NSString *bs = Group(m, 2, t);
        NSInteger b = bs.length == 2 ? (a / 100) * 100 + bs.integerValue : bs.integerValue;
        if (bs.length == 2 && b < a) b += 100;
        hullFrom = MIN(hullFrom, MIN(a, b)); hullTo = MAX(hullTo, MAX(a, b));
        Blank(t, m.range);
    }
    // "since 2015", "after 2010", "from 2005 onwards"; "from 2005" alone is that year.
    NSString *openYear = [NSString stringWithFormat:@"\\b(since|after|post|from|starting(?:\\s+from)?|newer\\s+than|later\\s+than|released\\s+after)\\s+%@(\\s*(?:\\+|onwards?\\b|and\\s+(?:later|after|up|newer|beyond)\\b|on\\b|forward\\b))?", year];
    for (NSTextCheckingResult *m in AllMatches(openYear, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger y = [Group(m, 2, t) integerValue];
        if ([word hasPrefix:@"since"] || [word hasPrefix:@"starting"]) openFrom = MAX(openFrom, y);
        else if ([word isEqualToString:@"from"]) {
            if (Group(m, 3, t)) openFrom = MAX(openFrom, y);
            else { hullFrom = MIN(hullFrom, y); hullTo = MAX(hullTo, y); }
        } else openFrom = MAX(openFrom, y + 1);
        Blank(t, m.range);
    }
    NSString *closeYear = [NSString stringWithFormat:@"\\b(before|pre|until|till|up\\s+to|through|older\\s+than|earlier\\s+than|released\\s+before)\\s+%@", year];
    for (NSTextCheckingResult *m in AllMatches(closeYear, t).reverseObjectEnumerator) {
        NSString *word = Group(m, 1, t).lowercaseString;
        NSInteger y = [Group(m, 2, t) integerValue];
        BOOL exclusive = [word isEqualToString:@"before"] || [word isEqualToString:@"pre"] || [word hasPrefix:@"older"] || [word hasPrefix:@"earlier"] || [word hasPrefix:@"released"];
        openTo = MIN(openTo, exclusive ? y - 1 : y);
        Blank(t, m.range);
    }
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s*(?:\\+|onwards?\\b|and\\s+(?:later|after|up|newer|beyond)\\b)", t).reverseObjectEnumerator) {
        openFrom = MAX(openFrom, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\s+(?:and\\s+)?(?:before|earlier|older)\\b", t).reverseObjectEnumerator) {
        openTo = MIN(openTo, [Group(m, 1, t) integerValue]); Blank(t, m.range);
    }
    // Decades: "2000s", "the 90s", "early 2010s", "mid-80s".
    for (NSTextCheckingResult *m in AllMatches([NSString stringWithFormat:@"\\b%@%@", part, decade], t).reverseObjectEnumerator) {
        NSInteger f, e; DecadeSpan(DecadeStart(Group(m, 2, t)), Group(m, 1, t), &f, &e);
        hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e);
        Blank(t, m.range);
    }
    NSDictionary *words = @{@"fifties": @1950, @"sixties": @1960, @"seventies": @1970, @"eighties": @1980, @"nineties": @1990,
                            @"noughties": @2000, @"aughts": @2000, @"two thousands": @2000, @"twenty tens": @2010};
    for (NSTextCheckingResult *m in AllMatches([NSString stringWithFormat:@"\\b%@(fifties|sixties|seventies|eighties|nineties|noughties|aughts|two\\s+thousands|twenty\\s+tens)\\b", part], t).reverseObjectEnumerator) {
        NSString *w = Squash(Group(m, 2, t).lowercaseString);
        NSInteger f, e; DecadeSpan([words[w] integerValue], Group(m, 1, t), &f, &e);
        if (f) { hullFrom = MIN(hullFrom, f); hullTo = MAX(hullTo, e); }
        Blank(t, m.range);
    }
    if (Matches(t, @"\\by2k\\b")) { hullFrom = MIN(hullFrom, 1998); hullTo = MAX(hullTo, 2003); }
    // A year on its own: "hits of 2005", "2012 songs".
    for (NSTextCheckingResult *m in AllMatches(@"\\b((?:19|20)\\d{2})\\b(?!s\\b|'s|\\s*(?:bpm|%|songs?|tracks?)\\b)", t)) {
        NSInteger y = [Group(m, 1, t) integerValue];
        if (y < 1900 || y > now + 1) continue;
        hullFrom = MIN(hullFrom, y); hullTo = MAX(hullTo, y);
    }

    BOOL hull = hullFrom != NSIntegerMax;
    if (!hull && !openFrom && openTo == NSIntegerMax) return NO;
    NSInteger from = hull ? hullFrom : 0, to = hull ? hullTo : 0;
    if (openFrom) from = MAX(from, openFrom);
    if (openTo != NSIntegerMax) to = to ? MIN(to, openTo) : openTo;
    if (from && to && from > to) {
        if (hull) { from = hullFrom; to = hullTo; }
        else { NSInteger x = from; from = to; to = x; }
    }
    if (from && from > now + 1) from = now;
    *outFrom = MAX(0, from); *outTo = MAX(0, to);
    return *outFrom || *outTo;
}

// Years from an era, or from "latest" / "throwback" words. YES if any applied.
static BOOL ApplyEra(YTMUVibeQuery *q, NSString *t) {
    NSInteger from = 0, to = 0, now = ThisYear();
    if (EraIn(t, &from, &to)) { q.yearFrom = from; q.yearTo = to; return YES; }
    if (Matches(t, @"\\bthis\\s+year\\b")) { q.yearFrom = now; q.yearTo = 0; return YES; }
    if (Matches(t, @"\\blast\\s+year\\b")) { q.yearFrom = now - 1; q.yearTo = now - 1; return YES; }
    // "new tamil songs", "new drake": lately released, not unheard.
    if (Matches(t, @"\\bdiscover|\\bintroduce\\b|\\bnever\\s+heard\\b")) return NO;
    if (Matches(t, @"\\b(?:new|recent)\\s+zq[a-z]{2}\\b") || (Matches(t, @"\\bnew\\s+\\S+") && (LanguageIn(Group(FirstMatch(@"\\bnew\\s+(\\S+)", t), 1, t)) || GenreIn(Group(FirstMatch(@"\\bnew\\s+(\\S+)", t), 1, t))))) {
        q.yearFrom = now - 2; q.yearTo = 0; return YES;
    }
    if (Matches(t, @"\\b(?:latest|newest|new\\s+releases?|recent\\s+(?:hits|releases?)|recently\\s+released|brand\\s+new|current\\s+hits)\\b")) {
        q.yearFrom = now - 2; q.yearTo = 0; return YES;
    }
    if (Matches(t, @"\\b(?:oldies|old\\s+school|throwbacks?|retro|vintage|golden\\s+(?:era|oldies|age))\\b")) { q.yearFrom = 0; q.yearTo = now - 15; return YES; }
    // "Old hindi songs", "old rock"; not "my old favourites" or "10 year old".
    for (NSTextCheckingResult *m in AllMatches(@"(?<!\\bmy )(?<!\\bsame )(?<!\\bours? )(?<!year )(?<!years )(?<!yr )(?<!yrs )(?<!yo )(?<![\\p{L}\\p{N}-])old(?:er)?\\s+((?:[\\p{L}\\p{N}&'-]+\\s+){0,2}?(?:songs?|music|hits|tracks|tunes|stuff|melod(?:y|ies)|numbers|ballads|classics|ones)\\b|[\\p{L}&'-]+)", t)) {
        NSString *what = Group(m, 1, t);
        if (Matches(what, @"(?:songs?|music|hits|tracks|tunes|stuff|melod(?:y|ies)|numbers|ballads|classics|ones)$") || LanguageIn(what) || GenreIn(what)) { q.yearFrom = 0; q.yearTo = now - 20; return YES; }
    }
    return NO;
}

static BOOL HasEraCue(NSString *t) {
    return Matches(t, @"\\b(?:\\d0'?s|(?:19|20)\\d{2}|fifties|sixties|seventies|eighties|nineties|noughties|aughts|y2k|era|decade|century|old|older|oldies|retro|vintage|throwbacks?|classics?|latest|newest|recent|new\\s+releases?|this\\s+year|last\\s+year|childhood|nostalgi\\w*|golden)\\b");
}

static BOOL HasLanguageCue(NSString *t) {
    return LanguageIn(t) != nil || Matches(t, @"\\b(?:languages?|lyrics\\s+in|sung\\s+in|desi|latin[oa]?|j-?pop|c-?pop|anime|afro\\w*|arab\\w*|regional|local|native|mother\\s+tongue|foreign|indian|international)\\b");
}

#pragma mark - Vocals, tempo and the rest

#define SUNG @"(?:words?|lyrics?|vocals?|singing|voices?)"

// "Hardly any singing", "with a few words", "not just singing": all of them mostly beat, and said that way
// before "not" and "less" are read as something to leave out. Lower case, without the names in it.
static NSString *HowMuchSinging(NSString *t) {
    static NSString *const kLittle =
        @"\\b(?:"
        @"(?:a\\s+)?(?:only\\s+|just\\s+)?(?:a\\s+)?(?:very\\s+)?(?:few|little|small|minimal|sparse|occasional|tiny)\\s+(?:(?:bits?|amounts?|parts?)\\s+of\\s+)?" SUNG
        @"|(?:hardly|barely|scarcely)\\s+(?:any\\s+)?(?:of\\s+the\\s+)?" SUNG
        @"|(?:almost|nearly|practically|next\\s+to|close\\s+to)\\s+(?:no|without(?:\\s+any)?)\\s+" SUNG
        @"|(?:less|fewer)\\s+" SUNG
        @"|(?:(?:should|do|does|is|are|did|would)n'?t|not|no|without)\\s+(?:(?:be|have|want|need|like)\\s+)?(?:(?:too|so|that|very)\\s+)?(?:much|many|a\\s+lot\\s+of|lots\\s+of|all|just|only|full\\s+of)\\s+(?:the\\s+)?" SUNG
        @"|(?:more|rather)\\s+(?:the\\s+)?(?:beats?|music|bass|rhythm|dancing)\\s+(?:than|over)\\s+(?:the\\s+)?" SUNG
        @"|(?:mostly|mainly|largely)\\s+(?:the\\s+)?(?:beats?|instrumentals?)"
        @"|(?:just|only|all\\s+about)\\s+the\\s+beats?"
        @")\\b(?!\\s+about\\b)";
    return [t stringByReplacingOccurrencesOfString:kLittle withString:@"mostly beat" options:NSRegularExpressionSearch range:NSMakeRange(0, t.length)];
}

// "Female vocals", "mostly beat", in a sentence.
static NSString *SingingText(NSString *vocals) {
    return @{@"instrumental": @"instrumental", @"beat": @"mostly beat", @"sung": @"songs to sing along to"}[vocals] ?: [vocals stringByAppendingString:@" vocals"];
}

static BOOL ApplyVocals(YTMUVibeQuery *q, NSString *t) {
    if (Matches(t, @"\\bmostly\\s+beat\\b")) { q.vocals = @"beat"; return YES; }
    if (Matches(t, @"\\binstrumentals?\\b|\\bno\\s+(?:vocals|lyrics|singing|words)\\b|\\bwithout\\s+(?:vocals|lyrics|singing|words)\\b|\\b(?:nobody|no\\s+one|no-one)\\s+(?:sings|singing)\\b|\\bwordless\\b")) { q.vocals = @"instrumental"; return YES; }
    if (Matches(t, @"\\b(?:female|women'?s?|woman|girls?|lady|ladies)\\s+(?:vocals?|vocalists?|singers?|voices?|artists?|rappers?|singing|led|fronted|bands?|groups?)\\b|\\b(?:sung\\s+)?by\\s+(?:only\\s+)?(?:women|an?\\s+(?:woman|girl|lady|female)|girls(?!\\s+(?:aloud|generation))|ladies|females?)\\b|\\bdivas?\\b")) { q.vocals = @"female"; return YES; }
    if (Matches(t, @"\\b(?:male|men'?s?|man|guys?|boys?)\\s+(?:vocals?|vocalists?|singers?|voices?|artists?|rappers?|singing|bands?|groups?)\\b|\\b(?:sung\\s+)?by\\s+(?:only\\s+)?(?:men|an?\\s+(?:man|guy|male|dude)|guys|dudes|males?)\\b")) { q.vocals = @"male"; return YES; }
    if (Matches(t, @"\\bsing(?:ing)?[\\s-]?alongs?\\b|\\b(?:songs?|music|tracks?|ones|something|stuff)\\s+(?:with|that\\s+ha(?:ve|s))\\s+(?:actual\\s+|real\\s+|proper\\s+)?(?:singing|lyrics|words|vocals|singers?)\\b(?!\\s+(?:about|in|that|by|like|from|i|which|of)\\b)")) { q.vocals = @"sung"; return YES; }
    return NO;
}

static BOOL HasVocalCue(NSString *t) {
    return Matches(t, @"\\b(?:female|male|wom[ae]n|m[ae]n|girls?|guys?|boys?|lady|ladies|vocals?|vocalists?|singers?|voices?|singing|sung|instrumentals?|lyrics|words?|wordless|divas?|rappers?|mostly\\s+beat|sing(?:ing)?[\\s-]?alongs?)\\b");
}

static BOOL ApplyTempo(YTMUVibeQuery *q, NSString *t) {
    BOOL found = NO;
    NSTextCheckingResult *m;
    if ((m = FirstMatch(@"(\\d{2,3})\\s*(?:-|–|to|and)\\s*(\\d{2,3})\\s*bpm", t))) {
        NSInteger lo = [Group(m, 1, t) integerValue], hi = [Group(m, 2, t) integerValue];
        q.minTempo = MIN(lo, hi); q.maxTempo = MAX(lo, hi); found = YES;
    } else if ((m = FirstMatch(@"\\b(?:over|above|more\\s+than|at\\s+least|faster\\s+than|min(?:imum)?)\\s+(\\d{2,3})\\s*bpm|\\b(\\d{2,3})\\s*\\+\\s*bpm|\\b(\\d{2,3})\\s*bpm\\s*(?:\\+|and\\s+(?:up|above|over)|or\\s+(?:more|faster))", t))) {
        q.minTempo = [Group(m, 1, t) ?: Group(m, 2, t) ?: Group(m, 3, t) integerValue]; found = YES;
    } else if ((m = FirstMatch(@"\\b(?:under|below|less\\s+than|at\\s+most|slower\\s+than|max(?:imum)?)\\s+(\\d{2,3})\\s*bpm", t))) {
        q.maxTempo = [Group(m, 1, t) integerValue]; found = YES;
    } else {
        NSInteger b = FirstInt(t, @"(\\d{2,3})\\s*bpm", 1);
        if (b) { q.minTempo = b - 8; q.maxTempo = b + 8; found = YES; }
    }
    if (Matches(t, @"\\b(?:fast(?:er)?|up-?tempo|high[\\s-]tempo)\\b")) { q.minTempo = MAX(q.minTempo, 115); found = YES; }
    if (Matches(t, @"\\b(?:slow(?:er)?|down-?tempo|low[\\s-]tempo)\\b")) { q.maxTempo = q.maxTempo > 0 ? MIN(q.maxTempo, 100) : 100; found = YES; }
    return found;
}

// "Clean songs", "my kids are in the car"; not "clean the house" or "when I was a kid".
static BOOL ApplyClean(YTMUVibeQuery *q, NSString *t) {
    if (!Matches(t, @"\\bclean\\s+(?!the\\b|my\\b|up\\b|our\\b|this\\b|your\\b|house\\b|room\\b|kitchen\\b|car\\b)(?:[\\p{L}\\p{N}'&-]+\\s+){1,3}(?:songs?|music|tracks?|playlist|mix|hits|bangers)\\b|\\bclean(?:\\s+(?:versions?|songs?|music|edits?|lyrics|rap|hip\\s*hop|pop|playlist|mix|only|tracks?|stuff|language|ones|please))\\b"
                    @"|\\b(?:(?:keep|make|have)\\s+(?:it|them|this|that|everything)(?:\\s+all)?|it'?s|they'?re|be|are|is|all|only|just|but|and|,)\\s+clean\\b(?!\\s+(?:the|my|up|our|this))|,\\s*clean\\s*(?:,|\\.|$)|^\\s*clean\\s*$"
                    @"|\\b(?:family|kids?|child(?:ren)?|school|work|church)[\\s-]?(?:friendly|safe|appropriate)\\b"
                    @"|\\b(?:for|with|around)\\s+(?:the\\s+|my\\s+|our\\s+|some\\s+|little\\s+)*(?:kids?|children|toddlers?|baby|babies|family|nieces?|nephews?|students|grandma|grandparents)\\b"
                    @"|\\bmy\\s+(?:kids|children|\\d+\\s*(?:yo|year\\s*old))\\b|\\b(?:kids?'?|children'?s?|family)\\s+(?:playlist|songs|party|birthday|music|road\\s*trip|disco)\\b"
                    @"|\\b(?:non[\\s-]?explicit|no\\s+(?:explicit\\w*|swear\\w*|curs\\w*|cuss\\w*|bad\\s+words|profanity|dirty\\s+(?:words|lyrics))|without\\s+(?:swear\\w*|curs\\w*|bad\\s+words|explicit\\w*)|not\\s+explicit|radio\\s+edits?|(?:nothing|not)\\s+(?:too\\s+)?(?:dirty|explicit|inappropriate|vulgar))\\b")) return NO;
    q.allowExplicit = NO;
    return YES;
}

static BOOL ApplyArc(YTMUVibeQuery *q, NSString *t) {
    if (Matches(t, @"\\bbuild(?:s|ing)?\\s+up\\b|\\bcrescendo\\b|\\b(?<!to )(?<!me )(?<!us )get(?:s|ting)?\\s+(?:more\\s+)?(?:hyped|hyper|faster|louder|more\\s+intense|crazier)\\b|\\bramps?\\s+(?:it\\s+)?up\\b|\\b(?:slowly|gradually)\\s+(?:faster|build\\w*|speed\\w*|pick\\w*)")) q.arc = @"build";
    else if (Matches(t, @"\\bwinds\\s+down\\b|\\bcools\\s+(?:down|off)\\b|\\bcomes\\s+down\\b|\\bgets?\\s+(?:calmer|slower|softer|quieter|sleepier)\\b|\\b(?:slowly|gradually)\\s+(?:calm\\w*|slow\\w*|wind\\w*|fad\\w*)")) q.arc = @"winddown";
    else if (Matches(t, @"\\b(?:come|comes|coming|go|goes|energy|mix|moves?|flows?|music|playlist)\\s+in\\s+waves\\b|\\b(?:goes|go|going|moves?)\\s+up\\s+and\\s+down\\b|(?<!about )(?<!with )(?<!my )\\bups\\s+and\\s+downs\\b(?!\\s+(?:of|in)\\s+(?:life|love|my))")) q.arc = @"waves";
    else if (Matches(t, @"\\bpeak(?:s|ing)?\\s+(?:(?:in|at|near|around)\\s+the\\s+(?:middle|cent(?:er|re))|half\\s?way|mid\\s?way)|\\b(?:wildest|craziest|loudest|biggest|hardest|fastest|highest|big|wild|crazy|loud|(?:most\\s+)?intense|high)\\s+in\\s+the\\s+middle\\b"
                        @"|\\bslow\\s+start\\b|\\b(?:with|has|have|and)\\s+a\\s+peak\\b|\\bjourney\\s+(?:through|from|of)\\b|\\bstory\\s+arc\\b|\\brise\\s+and\\s+fall\\b")) q.arc = @"peak";
    else return NO;
    return YES;
}

#pragma mark - Where songs come from

static BOOL WantsNewMusic(NSString *t) {
    return Matches(t, @"\\b(?:new\\s+(?:music|songs|stuff|artists|finds|tracks|bands|singers)|fresh\\s+(?:finds|music|songs|picks|stuff)|discover\\w*|surprise\\s+me|unheard|outside\\s+(?:of\\s+)?my|not\\s+in\\s+my\\s+(?:library|history|likes|liked)|from\\s+(?:everywhere|anywhere)|explore|exploring|(?:songs?|music|stuff|tracks?|artists?|ones|anything|something)\\s+(?:that\\s+)?i(?:'?ve|\\s+have)?\\s+(?:probably\\s+)?(?:haven'?t|not|never|don'?t|do\\s+not)\\s+(?:ever\\s+)?(?:heard|know|listened|discovered)(?!\\s+(?:in|for|lately))|never\\s+heard\\s+(?:of|before)|(?:someone|something|artists?)\\s+new|new\\s+(?:to\\s+me|discover\\w*))\\b");
}

// Nothing but songs new to them.
static BOOL OnlyNew(NSString *t) {
    return Matches(t, @"\\b(?:only|just|all|nothing\\s+but|completely|entirely|purely|100%)\\s+(?:brand\\s+)?new\\s+(?:music|songs|stuff|artists|finds|tracks|ones|to\\s+me)\\b"
                      @"|\\b(?:songs?|music|stuff|things|tracks?|tunes|albums?|artists?|bands|singers|ones|anything|something|bangers|hits)\\s+(?:that\\s+|which\\s+)?i(?:'?ve|\\s+have)?\\s+(?:probably\\s+)?(?:haven'?t|not|never|don'?t|do\\s+not)\\s+(?:ever\\s+)?(?:heard|know|listened|discovered)(?!\\s+(?:in|for|lately))"
                      @"|\\bnever\\s+heard\\s+(?:of|before)\\b|\\bunheard\\b|\\bnot\\s+in\\s+my\\s+(?:library|history|likes|liked)|\\boutside\\s+(?:of\\s+)?my\\b"
                      @"|\\b(?:nothing|not\\s+anything|no\\s+songs?)\\s+(?:that\\s+)?i\\s+(?:already\\s+)?(?:know|have|like|heard)\\b|^\\s*(?:help\\s+me\\s+)?(?:discover|explore|find\\s+me)\\s+(?:some\\s+)?new\\b|\\bsomething\\s+new\\b");
}

// New songs along with others: "with some new ones", "a few new songs".
static BOOL SomeNew(NSString *t) {
    return Matches(t, @"\\b(?:some|few|couple(?:\\s+of)?|bit\\s+of|sprinkle\\s+of|handful\\s+of|maybe)\\s+(?:brand\\s+)?(?:new|fresh)\\s+(?:music|songs|stuff|artists|finds|tracks|ones)\\b") && !Matches(t, @"^\\s*(?:give\\s+me|play|find(?:\\s+me)?|i\\s+want|make\\s+me|show\\s+me|need)?\\s*(?:some|few)\\s+(?:new|fresh)\\b");
}

static BOOL OnlyMine(NSString *t) {
    return Matches(t, @"\\b(?:only|just)\\s+(?:from\\s+)?(?:my\\s+(?:own\\s+)?(?:songs|music|library|stuff|tracks)|songs\\s+i\\s+know|music\\s+i\\s+know|what\\s+i\\s+(?:like|know|listen))\\b|\\bnothing\\s+new\\b|\\bno\\s+new\\s+(?:songs|music|stuff|artists)\\b|\\bfrom\\s+my\\s+(?:library|music|songs|playlists?)\\b|\\bmy\\s+own\\s+(?:songs|music)\\b|\\bsongs\\s+i\\s+(?:already\\s+)?know\\b|\\bfamiliar\\b");
}

static NSString *const kLikedWords = @"\\b(?:liked|(?<!he )(?<!she )(?<!who )likes(?=\\s*(?:$|[,.;:!?]|(?:and|or|only|please|playlist|but|for|that|from|with|then|songs?|history)\\b))|favou?rites|favou?rite\\s+songs|faves|saved\\s+songs|thumbs?\\s+up|hearted)\\b";
static NSString *const kHistoryWords = @"\\b(?:history|recently\\s+played|recent(?:ly)?\\s+(?:listen\\w*|play\\w*)|been\\s+listening|played\\s+lately|listen(?:ed)?\\s+to\\s+(?:lately|recently|a\\s+lot)|what\\s+i\\s+(?:play|listen)|my\\s+plays|most\\s+played|on\\s+repeat|i\\s+play(?:ed)?\\s+(?:a\\s+lot|most))\\b";

// "My liked songs", "stuff I've been listening to": their own songs, so nothing new among them,
// unless it's for music like those.
static BOOL MeansTheirs(NSString *t) {
    if (Matches(t, @"\\b(?:like|similar|based\\s+on|inspired\\s+by|reminds?\\s+me\\s+of|in\\s+the\\s+style\\s+of|goes?\\s+with)\\b")) return NO;
    return Matches(t, @"\\bmy\\s+(?:\\w+\\s+){0,2}(?:liked|likes|favou?rites|favou?rite\\s+songs|faves|saved|hearted|history|recent\\s+(?:plays|listens)|recently\\s+played|most\\s+played|plays)\\b"
                      @"|\\bliked\\s+(?:songs|music|tracks|ones)\\b|\\brecently\\s+played\\b|\\bplayed\\s+(?:lately|recently)\\b"
                      @"|\\b(?:i|i'?ve|we|we'?ve)\\s+(?:\\w+\\s+){0,2}(?:liked|saved|hearted|listened|listening|played|play\\s+(?:a\\s+lot|most|on\\s+repeat))\\b");
}

// Picker choice plus wording. Liked, History and Both pick only from the
// user's music; Everywhere also brings songs from YouTube Music.
static void ResolveSources(YTMUVibeQuery *q, NSUInteger picked, NSString *t) {
    NSUInteger lib = picked & YTMULibrarySourceBoth;
    if (!lib) lib = YTMULibrarySourceBoth;
    BOOL everywhere = (picked & YTMULibrarySourceEverywhere) != 0, newOnly = picked == YTMULibrarySourceEverywhere;
    BOOL liked = Matches(t, kLikedWords), history = Matches(t, kHistoryWords);
    if (liked && !history) lib = YTMULibrarySourceLiked;
    else if (history && !liked) lib = YTMULibrarySourceHistory;
    else if (liked && history) lib = YTMULibrarySourceBoth;
    BOOL wantsNew = !q.forgotten && WantsNewMusic(t);
    // "Half new, half ones I know": as many new ones as asked for.
    double fresh = 0;
    for (NSDictionary *p in q.shares) if ([p[@"new"] boolValue]) fresh += [p[@"share"] doubleValue];
    if (fresh > 0) { q.sources = lib | YTMULibrarySourceEverywhere; q.discovery = fresh; q.newAsked = YES; return; }
    if (!OnlyMine(t) && !q.forgotten && OnlyNew(t)) { q.sources = lib | YTMULibrarySourceEverywhere; q.discovery = 1; q.newAsked = YES; return; }
    if (newOnly && !OnlyMine(t) && !q.forgotten && !q.favorites && !((liked || history) && MeansTheirs(t))) { q.sources = lib | YTMULibrarySourceEverywhere; q.discovery = 1; q.newAsked = YES; return; }
    if (OnlyMine(t)) everywhere = NO;
    else if (wantsNew) everywhere = YES;
    else if ((liked || history) && MeansTheirs(t)) everywhere = NO;
    else if ((liked || history) && Matches(t, @"\\b(?:from|in|of|out\\s+of|using|off)\\s+(?:my\\s+)?(?:liked|likes|favou?rites|faves|saved|history|recently\\s+played|library)")) everywhere = NO;
    q.sources = lib | (everywhere ? YTMULibrarySourceEverywhere : 0);
    BOOL some = SomeNew(t);
    q.discovery = !everywhere ? 0 : some ? 0.35 : wantsNew ? 0.75 : (q.seeds.count || q.artists.count) ? 0.5 : 0.4;
    q.newAsked = everywhere && (some || wantsNew);
}

// While changing a playlist: "more new songs", "only my songs", "only from liked".
static void RefineSources(YTMUVibeQuery *q, NSString *t, NSMutableArray<NSString *> *said) {
    NSUInteger lib = q.sources & YTMULibrarySourceBoth;
    if (!lib) lib = YTMULibrarySourceBoth;
    BOOL everywhere = (q.sources & YTMULibrarySourceEverywhere) != 0;
    double discovery = q.discovery;
    if (Matches(t, @"\\b(?:only|just|from|use)\\s+(?:my\\s+)?(?:liked|likes|favou?rites|saved)")) { lib = YTMULibrarySourceLiked; [said addObject:@"from your liked songs"]; }
    else if (Matches(t, @"\\b(?:only|just|from|use)\\s+(?:my\\s+)?(?:history|recently\\s+played|recent\\s+plays)")) { lib = YTMULibrarySourceHistory; [said addObject:@"from your history"]; }
    else if (Matches(t, @"\\b(?:both|liked\\s+and\\s+history|history\\s+and\\s+liked|all\\s+my\\s+(?:songs|music))\\b")) { lib = YTMULibrarySourceBoth; [said addObject:@"from all your music"]; }
    if (OnlyMine(t) || Matches(t, @"\\b(?:less|fewer)\\s+(?:new|discover\\w*|unknown|unfamiliar)|\\bno\\s+(?:more\\s+)?new\\b")) {
        if (everywhere || discovery > 0) [said addObject:@"only your songs"];
        everywhere = NO; discovery = 0; q.newAsked = NO;
    } else if (WantsNewMusic(t) || Matches(t, @"\\bmore\\s+(?:new|discover\\w*|fresh|unknown|unfamiliar)\\b|\\b(?:everywhere|anywhere|whole\\s+of\\s+youtube)\\b")) {
        discovery = everywhere ? MIN(1, MAX(discovery + 0.25, 0.6)) : 0.5;
        if (OnlyNew(t)) discovery = 1;
        everywhere = YES; q.newAsked = YES;
        [said addObject:@"more new finds"];
    }
    q.sources = lib | (everywhere ? YTMULibrarySourceEverywhere : 0);
    q.discovery = everywhere ? discovery : 0;
    if (!everywhere) q.newAsked = NO;
}

#pragma mark - What to leave out

static NSString *CleanPhrase(NSString *phrase) {
    NSString *p = Squash(phrase.lowercaseString);
    NSString *lead = @"^(?:in\\s+the\\s+mood\\s+for|a\\s+fan\\s+of|really\\s+into|into|feeling|too\\s+much|so\\s+much|much|many|any|all(?:\\s+of)?|every|each|the|those|these|that|this|of|some|songs?\\s+(?:by|from)|tracks?\\s+(?:by|from)|music\\s+(?:by|from)|stuff\\s+(?:by|from)|anything\\s+(?:by|from)|by|more)\\s+";
    NSString *trail = @"\\s+(?:songs?|tracks?|music|stuff|ones|please|at\\s+all|anymore|any\\s+more|again|(?:them|him|her|it)sel(?:f|ves)|in\\s+(?:it|there|here|this|the\\s+(?:playlist|list|mix))|from\\s+(?:it|here|there|the\\s+(?:playlist|list|mix)|this(?:\\s+(?:playlist|list|mix))?|my\\s+(?:playlist|list|mix)))$";
    for (int i = 0; i < 5; i++) {
        NSString *was = p;
        p = [p stringByReplacingOccurrencesOfString:lead withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)];
        p = [p stringByReplacingOccurrencesOfString:trail withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)];
        p = Trim(p);
        if ([p isEqualToString:was]) break;
    }
    return p;
}

static BOOL IsStopPhrase(NSString *p) {
    return !p.length || Matches(p, @"^(?:matter|problem|worries|idea|clue|sure|way|need|doubt|offen[cs]e|cap|than|longer|shorter|long|short|later|less|more|one|ones|it|that|this|them|those|these|me|i|you|thanks?|thank\\s+you|bad|just|only|necessarily|skips?|limits?|rush|particular|specific|preference)\\b");
}

// Things the user wants gone: "no rap", "nothing too sad", "remove all Juice
// WRLD songs", "without hindi", "anything but english". *rest gets the text with them blanked out.
static NSArray<NSString *> *Exclusions(NSString *t, NSString **rest) {
    NSMutableString *r = [t ?: @"" mutableCopy];
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    // "Songs that aren't rap", "that are not in English".
    ReplaceAll(r, @"\\b(?:(?:that|which)\\s+)?(?:aren'?t|isn'?t|ain'?t|(?:are|is)\\s+not)\\s+(?=(?:in\\s+)?([\\p{L}&-]+(?:\\s+[\\p{L}&-]+)?))", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *what = Group(m, 1, src), *word = [what componentsSeparatedByString:@" "].firstObject;
        return GenreIn(what) || GenreIn(word) || YTMUVocabulary.languages[word.lowercaseString] ? @" no " : nil;
    });
    t = [r copy];
    NSString *next = @"\\bjust\\b|\\bonly\\b|\\bno\\b|\\bnot\\b|\\bnothing\\b|\\bwithout\\b";
    NSArray *patterns = @[
        @"\\b(?:anything|everything|any\\s+\\w+|all(?:\\s+\\w+)?|whatever)\\s+(?:but|except(?:\\s+for)?|besides|other\\s+than|apart\\s+from)\\s+(.+?)(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bplease\\b|\\bthen\\b|$))",
        @"(?<!beat )(?<!bass )\\b(?:remove|delete|drop|cut|take\\s+out|get\\s+rid\\s+of|exclude|ban|block|kick\\s+out|ditch|no\\s+more|stop\\s+(?:playing|adding|including)|(?:i\\s+)?(?:don'?t|do\\s+not|dont)\\s+(?:add|include|want|play|put|need|like)|(?:i\\s+)?hate)\\s+(?:any\\s+more\\s+|anymore\\s+)?(.+?)(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bbut\\b|\\bplease\\b|\\bthen\\b|\\bjust\\b|(?<!that )\\bonly\\b|\\bthanks?\\b|\\bthank\\s+you\\b|$))",
        [NSString stringWithFormat:@"\\b(?:no|not|without|nothing|avoid|except|skip|less|fewer|(?:way\\s+)?too\\s+(?:much|many)|minus|never|zero|excluding|other\\s+than|apart\\s+from)\\s+(?:for\\s+|too\\s+|much\\s+|many\\s+|any\\s+|more\\s+|so\\s+|very\\s+|of\\s+the\\s+|overly\\s+|super\\s+|really\\s+|that\\s+)*(.+?)(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\band\\b|\\bbut\\b|\\bplease\\b|\\bthen\\b|\\bfor\\b|\\bor\\s+(?:anything|something)\\b|%@|$))", next]];
    for (NSString *p in patterns) {
        NSString *src = [r copy];
        for (NSTextCheckingResult *m in AllMatches(p, src).reverseObjectEnumerator) {
            NSString *phrase = Trim(Group(m, 1, src));
            if (phrase.length) [out insertObject:phrase atIndex:0];
            Blank(r, m.range);
        }
    }
    if (rest) *rest = r;
    return out.array;
}

// Kinds of recording, as titles name them.
static NSArray<NSString *> *RecordingsIn(NSString *phrase) {
    NSDictionary *kinds = @{@"remix": @"\\bremix(?:es|ed)?\\b", @"live": @"\\blive\\b", @"cover": @"\\bcovers?\\b", @"sped up": @"\\bsped[\\s-]*up\\b",
                            @"slowed": @"\\bslowed\\b", @"nightcore": @"\\bnightcore\\b", @"karaoke": @"\\bkaraoke\\b", @"8d": @"\\b8d\\b"};
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *k in [kinds.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (Matches(phrase, kinds[k])) [out addObject:k];
    return out;
}

// Asked for: only remixes, live versions, slowed songs… Not when some of them are only welcome too.
static BOOL ApplyVersions(YTMUVibeQuery *q, NSString *t) {
    NSString *song = @"(?:songs?|versions?|tracks?|music|recordings?|performances?|sets?|sessions?|edits?|covers?|remix(?:es)?|hits|albums?|concerts?|shows?|takes?|stuff)";
    NSArray *kinds = @[@[@"nightcore", @"\\bnightcore\\b"], @[@"sped up", @"\\bsped[\\s-]*up\\b"], @[@"slowed", @"\\bslowed(?:\\s*(?:down|\\+|and|n|&)\\s*(?:reverb(?:ed)?)?)?\\b"],
                       @[@"8d", @"\\b8d\\b"], @[@"karaoke", [NSString stringWithFormat:@"\\bkaraoke\\s+%@\\b", song]],
                       @[@"live", [NSString stringWithFormat:@"\\blive\\s+%@\\b|\\b(?:recorded|performed|sung|played)\\s+live\\b", song]],
                       @[@"acoustic", @"\\bacoustic\\s+(?:versions?|covers?|takes?|sessions?|remakes?)\\b"], @[@"unplugged", @"\\bunplugged\\b"],
                       @[@"piano", @"\\bpiano\\s+(?:versions?|covers?|renditions?|remakes?)\\b"], @[@"orchestral", @"\\b(?:orchestral|symphonic)\\s+(?:versions?|covers?|renditions?|remakes?)\\b"],
                       @[@"lofi", @"\\blo-?\\s?fi\\s+(?:versions?|covers?|remix(?:es)?|flips?|remakes?)\\b"], @[@"a cappella", @"\\ba\\s?cap+el+as?\\b"],
                       @[@"cover", @"\\bcovers?\\s+(?:songs?|versions?|of|by)\\b|\\b(?:songs?|only|best|good|great|punk|rock|metal|pop|jazz|acoustic|piano|kids?)\\s+covers\\b|^\\s*covers\\b"],
                       @[@"demo", @"\\bdemos\\b|\\bdemo\\s+(?:versions?|tapes?|recordings?)\\b"], @[@"remix", @"\\bremix(?:es|ed)?\\b"]];
    NSMutableArray *found = [NSMutableArray array];
    for (NSArray *k in kinds) {
        NSTextCheckingResult *m = FirstMatch(k[1], t);
        if (!m) continue;
        // "with some remixes": others are fine as well.
        if (Matches([t substringToIndex:m.range.location], @"\\b(?:some|few|maybe|including|include|couple\\s+of|sprinkle\\s+of|also|plus)\\s*$")) continue;
        if ([k[0] isEqualToString:@"remix"] && found.count) continue; // "nightcore remixes" are nightcore
        [found addObject:k[0]];
    }
    q.versions = found;
    return found.count > 0;
}

// "no remixes" -> "remix". Nil for words that aren't worth filtering on.
static NSString *TermFor(NSString *phrase) {
    NSDictionary *kinds = @{@"remix": @"\\bremix(?:es)?\\b", @"live": @"\\blive\\b", @"cover": @"\\bcovers?\\b", @"sped up": @"\\bsped\\s*up\\b",
                            @"slowed": @"\\bslowed\\b", @"nightcore": @"\\bnightcore\\b", @"karaoke": @"\\bkaraoke\\b", @"mashup": @"\\bmash\\s*ups?\\b",
                            @"8d": @"\\b8d\\b", @"reverb": @"\\breverb\\b", @"lyric video": @"\\blyric\\s+videos?\\b",
                            @"christmas": @"\\b(?:christmas|xmas|holiday\\s+songs?)\\b", @"halloween": @"\\bhalloween\\b", @"love": @"\\blove\\s+songs?\\b|^(?:love|romantic|romance)$",
                            @"interlude": @"\\binterludes?\\b", @"skit": @"\\bskits?\\b", @"demo": @"\\bdemos?\\b", @"medley": @"\\bmedleys?\\b"};
    for (NSString *k in kinds) if (Matches(phrase, kinds[k])) return k;
    if (Matches(phrase, @"\\b(?:make|it|add|keep|give|play|change|swap|turn|put|let|want|need|should|could|would|can|be|is|are)\\b")) return nil;
    NSString *n = NormName(phrase);
    if (n.length < 3 || n.length > 40 || IsPlainPhrase(n) || [n componentsSeparatedByString:@" "].count > 4) return nil;
    return n;
}

static void AtLeast(YTMUVibeQuery *q, double energy) { q.energy = MAX(q.energy, energy); if (q.maxTempo > 0) q.maxTempo = 0; }
static void AtMost(YTMUVibeQuery *q, double energy) { q.maxEnergy = q.maxEnergy >= 0 ? MIN(q.maxEnergy, energy) : energy; }

// A phrase naming a mood, genre, language or kind of song. Returns how to
// describe it ("" when there's nothing to say), nil when it names none of those.
static NSString *ApplyKnownNegation(YTMUVibeQuery *q, NSString *phrase) {
    NSInteger y;
    if ((y = FirstInt(phrase, @"\\bolder\\s+than\\s+((?:19|20)\\d{2})", 1))) { q.yearFrom = y; return [NSString stringWithFormat:@"from %ld on", (long)y]; }
    if ((y = FirstInt(phrase, @"\\b(?:newer|later)\\s+than\\s+((?:19|20)\\d{2})", 1))) { q.yearTo = y; return [NSString stringWithFormat:@"up to %ld", (long)y]; }
    if ((y = FirstInt(phrase, @"^(?:from\\s+)?(?:before|prior\\s+to)\\s+((?:19|20)\\d{2})\\b", 1))) { q.yearFrom = y; return [NSString stringWithFormat:@"from %ld on", (long)y]; }
    if ((y = FirstInt(phrase, @"^(?:from\\s+)?(?:after|since|past)\\s+((?:19|20)\\d{2})\\b", 1))) { q.yearTo = y; return [NSString stringWithFormat:@"up to %ld", (long)y]; }
    NSInteger bpm;
    if ((bpm = FirstInt(phrase, @"\\b(?:faster\\s+than|over|above|more\\s+than)\\s+(\\d{2,3})(?:\\s*bpm)?\\b", 1)) >= 40) { q.maxTempo = bpm; return [NSString stringWithFormat:@"up to %ld BPM", (long)bpm]; }
    if ((bpm = FirstInt(phrase, @"\\b(?:slower\\s+than|under|below|less\\s+than)\\s+(\\d{2,3})(?:\\s*bpm)?\\b", 1)) >= 40) { q.minTempo = bpm; return [NSString stringWithFormat:@"from %ld BPM", (long)bpm]; }
    if (Matches(phrase, @"^(?:any\\s+|just\\s+|only\\s+|an?\\s+)?instrumentals?(?:\\s+(?:songs?|music|tracks?|ones|stuff|versions?))?$")) { q.vocals = @"sung"; return @"nothing instrumental"; }
    if (Matches(phrase, @"^(?:fe)?male\\s+(?:singers?|vocals?|vocalists?|voices?|artists?|rappers?)$|^(?:wom[ae]n|girls?|m[ae]n|guys?|boys?)(?:\\s+(?:singers?|vocals?|singing|voices?))$")) {
        q.vocals = Matches(phrase, @"^(?:female|wom|girl)") ? @"male" : @"female";
        return [q.vocals stringByAppendingString:@" vocals"];
    }
    NSString *left = nil;
    // "No death metal" keeps other metal.
    NSArray<YTMUStyle *> *styles = [YTMUVocabulary stylesAskedIn:phrase rest:&left];
    if (styles.count && IsPlainPhrase(NormName(left))) {
        for (YTMUStyle *s in styles) { q.excludeTerms = Add(q.excludeTerms, s.name); q.styles = Remove(q.styles, s.name); }
        return [@"no " stringByAppendingString:[[styles valueForKey:@"name"] componentsJoinedByString:@", no "]];
    }
    NSArray<NSString *> *genres = [YTMUVocabulary genresAskedIn:phrase rest:&left];
    NSString *lang = LanguageIn(left); // "k-pop" is a genre here, not all that's Korean
    // "mumble rap" is one kind of rap, not all of it.
    NSString *kind = NormName(left);
    BOOL oneKind = genres.count && !lang && kind.length && !IsPlainPhrase(kind);
    BOOL onlyGenre = genres.count && !kind.length, onlyLanguage = lang && YTMUVocabulary.languages[Trim([phrase stringByReplacingOccurrencesOfString:@"\\b(?:lyrics|words|vocals?|singing|singers?|songs?|music|tracks?|language|ones|in|with|that|are|sung)\\b" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, phrase.length)])];
    if (oneKind) {
        NSString *term = NormName(phrase);
        q.excludeTerms = Add(q.excludeTerms, term);
        return [@"no " stringByAppendingString:term];
    }
    if (!onlyGenre && !onlyLanguage) {
        if (Matches(phrase, @"\\b(?:explicit|swear\\w*|cuss\\w*|curs\\w*|bad\\s+words|profan\\w*|dirty|vulgar|inappropriate)\\b")) { q.allowExplicit = NO; return @"clean"; }
        if (Matches(phrase, @"\\b(?:vocals?|lyrics|singing|words|voices?)\\b")) { q.vocals = @"instrumental"; return @"instrumental"; }
        if (Matches(phrase, @"\\b(?:new\\s+(?:songs?|music|stuff|artists?)|discover\\w*|unknown|unfamiliar|strangers?)\\b")) return @"";
        if (Matches(phrase, @"\\b(?:intense|heavy|loud|aggressive|hype|hard|harsh|noisy|screaming|screamo|bass\\s*boosted|distracting|distracts?|annoying|jarring|crazy|wild|energetic|busy|chaotic)\\b")) { AtMost(q, 0.65); return @"nothing too intense"; }
        if (Matches(phrase, @"\\b(?:slow\\w*|boring|sleepy|dull|ballads?)\\b")) { AtLeast(q, 0.55); return @"nothing slow"; }
        if (Matches(phrase, @"\\b(?:downers?|depressing|emo\\s+stuff)\\b")) { q.minValence = 0.4; if (q.valence >= 0 && q.valence < 0.45) q.valence = 0.5; return @"nothing sad"; }
        for (YTMUFeelingWord *f in YTMUVocabulary.feelings) {
            if (!Matches(phrase, f.pattern)) continue;
            if (f.valence <= 0.3 && f.valenceWeight >= 0.8) { q.minValence = 0.4; if (q.valence >= 0 && q.valence < 0.45) q.valence = 0.5; return @"nothing sad"; }
            if (f.energy >= 0.8 && f.energyWeight >= 0.8) { AtMost(q, 0.65); return @"nothing too intense"; }
            if (f.energy <= 0.32 && f.energyWeight >= 0.8) { AtLeast(q, 0.55); return [@"nothing " stringByAppendingString:f.label]; }
            if (f.valence >= 0.8 && f.valenceWeight >= 0.8) { if (q.valence < 0) q.valence = 0.35; return [@"nothing " stringByAppendingString:f.label]; }
        }
    }
    if (lang) {
        for (NSString *l in LanguagesIn(left)) { q.excludeLanguages = Add(q.excludeLanguages, l); q.languages = Remove(q.languages, l); }
        return [@"no " stringByAppendingString:([YTMUVocabulary.languageNames[lang] capitalizedString] ?: lang)];
    }
    if (genres.count) {
        for (NSString *g in genres) { q.excludeGenres = Add(q.excludeGenres, g); q.genres = Remove(q.genres, g); }
        return [@"no " stringByAppendingString:[genres componentsJoinedByString:@", no "]];
    }
    return nil;
}

// One thing the user wants gone: an artist, a song in the playlist, a mood,
// genre or language, or a word. Returns how to describe it, nil if nothing applied.
static NSString *ApplyExclusion(YTMUVibeQuery *q, NSString *raw, NSDictionary<NSString *, NSString *> *playlist) {
    NSString *phrase = CleanPhrase(raw);
    if (IsStopPhrase(phrase)) return nil;
    NSString *whole = ArtistNamed(phrase, playlist);
    NSArray *parts = whole ? @[phrase] : SplitList(phrase);
    NSMutableArray *done = [NSMutableArray array];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = CleanPhrase(parts[i]);
        if (IsStopPhrase(part)) continue;
        NSString *artist = whole ?: ArtistNamed(part, playlist);
        if (artist) { ExcludeArtist(q, artist); [done addObject:[@"no " stringByAppendingString:artist]]; continue; }
        NSArray *recordings = RecordingsIn(part);
        for (NSString *r in recordings) { q.excludeTerms = Add(q.excludeTerms, r); [done addObject:[@"no " stringByAppendingString:r]]; }
        if (recordings.count) continue;
        NSString *d = ApplyKnownNegation(q, part);
        if (d) { if (d.length) [done addObject:d]; continue; }
        // Anything else is kept out of titles and artist names: an artist
        // that isn't in your music yet, "remix", "live".
        NSString *term = TermFor(part);
        if (term) { q.excludeTerms = Add(q.excludeTerms, term); [done addObject:[@"no " stringByAppendingString:term]]; }
    }
    return done.count ? [done componentsJoinedByString:@", "] : nil;
}

#pragma mark - Artists asked for

// Capitalized words just before "songs" ("10 Drake songs"), for names the
// user's music doesn't have yet.
static NSString *CapitalizedName(NSArray<NSString *> *words, BOOL atStart) {
    NSMutableArray *run = [NSMutableArray array];
    for (NSInteger i = (NSInteger)words.count - 1; i >= 0; i--) {
        NSString *w = words[i];
        if (!w.length || ![[NSCharacterSet uppercaseLetterCharacterSet] characterIsMember:[w characterAtIndex:0]]) break;
        [run insertObject:w atIndex:0];
    }
    // The first word of a sentence is capitalized anyway.
    if (atStart && run.count == words.count && run.count) [run removeObjectAtIndex:0];
    NSSet *qualifiers = [NSSet setWithArray:@[@"old", @"new", @"best", @"top", @"some", @"my", @"good", @"great", @"latest", @"early", @"popular",
                                              @"famous", @"favorite", @"favourite", @"classic", @"more", @"all", @"only", @"just", @"play",
                                              @"give", @"make", @"create", @"me", @"any", @"few", @"underrated", @"greatest"]];
    while (run.count && [qualifiers containsObject:[run.firstObject lowercaseString]]) [run removeObjectAtIndex:0];
    if (!run.count || run.count > 4) return nil;
    NSString *name = [run componentsJoinedByString:@" "];
    NSString *n = NormName(name);
    if (n.length < 2 || IsPlainPhrase(n)) return nil;
    for (NSString *w in [n componentsSeparatedByString:@" "]) if (![w isEqualToString:@"the"] && IsPlainPhrase(w)) return nil;
    return name;
}

// Artists nobody here knows, asked for by name: "songs by Nova Kane", "10 Nova Kane songs".
// `text` keeps the user's capitals.
static NSArray<NSString *> *UnknownArtists(NSString *text, NSDictionary<NSString *, NSString *> *names) {
    NSArray *out = @[];
    if (!text.length) return out;
    NSString *stop = @"(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bfrom\\b|\\bin\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bbut\\b|\\bplease\\b|\\bthat\\b|\\bwhich\\b|\\bonly\\b|\\bno\\b|\\bnot\\b|\\bexcept\\b|\\blike\\b|$))";
    NSString *by = [@"\\b(?:songs?|tracks?|music|hits|stuff|anything|something|everything|bangers|tunes|playlist|mix|ones|classics)\\s+(?:made\\s+|sung\\s+|performed\\s+|done\\s+|written\\s+)?by\\s+(?:the\\s+artist\\s+)?(?!(?:the|a|an|my)\\s+(?:pool|beach|sea|fire|fireplace|lake|ocean|river|campfire|bonfire|end|time|window|way|same)\\b)(.+?)" stringByAppendingString:stop];
    for (NSTextCheckingResult *m in AllMatches(by, text)) {
        for (NSString *name in SplitList(Group(m, 1, text))) {
            NSString *n = NormName(name);
            if (names[n] || n.length < 2 || IsPlainPhrase(n) || [n componentsSeparatedByString:@" "].count > 5) continue;
            out = AddName(out, Trim(name));
        }
    }
    NSArray *words = [Squash(text) componentsSeparatedByString:@" "];
    NSUInteger capitals = 0;
    for (NSString *w in words) if (w.length && [[NSCharacterSet uppercaseLetterCharacterSet] characterIsMember:[w characterAtIndex:0]]) capitals++;
    if (!words.count || capitals * 10 > words.count * 6) return out;   // Title Case or ALL CAPS says nothing
    NSString *negative = @"\\b(?:like|than|to|no|not|without|except|minus|remove|delete|drop|exclude|ban|skip|avoid|hate|more|similar|nothing|about)\\s*$";
    for (NSTextCheckingResult *m in AllMatches(@"((?:[^\\s,;:!?()]+\\s+){0,4}[^\\s,;:!?()]+)\\s+(?:songs?|tracks?|hits|music|bangers|tunes|jams|classics|essentials|discography)\\b", text)) {
        NSArray *w = [Squash(Group(m, 1, text)) componentsSeparatedByString:@" "];
        NSString *lead = [text substringToIndex:[m rangeAtIndex:1].location];
        NSString *a = CapitalizedName(w, [m rangeAtIndex:1].location == 0 || Matches(lead, @"[.!?]\\s*$"));
        if (!a || names[NormName(a)]) continue;
        NSUInteger len = [NormName(a) componentsSeparatedByString:@" "].count;
        NSString *before = len < w.count ? [[w subarrayWithRange:NSMakeRange(0, w.count - len)] componentsJoinedByString:@" "] : lead;
        if (!Matches(before, negative)) out = AddName(out, a);
    }
    return out;
}

// The artists whose stand-ins are in a text, in its order.
static NSArray<NSString *> *NamedIn(NSString *text, NSDictionary<NSString *, NSString *> *names) {
    NSArray *out = @[];
    for (NSTextCheckingResult *m in AllMatches(@"\\bzq[a-z]{2}\\b", text)) {
        NSString *name = names[[text substringWithRange:m.range].lowercaseString];
        if (name) out = AddName(out, name);
    }
    return out;
}

static NSString *WithoutNames(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"\\bzq[a-z]{2}\\b(?:'s)?" withString:@" " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
}

#pragma mark - Seeds and "classic"

// "songs like Coldplay", "similar to Blinding Lights by The Weeknd", "Drake type beat",
// "in the style of Lana Del Rey and Mazzy Star". Returns the references
// (names as artists write them) and the text with them taken out.
static NSArray<NSString *> *sPlaylists; // names of theirs

// "Like my Leg Day playlist", "a twin of Late Drives": the playlist it goes by, taken out of the text.
static NSString *LikePlaylist(NSMutableString *text) {
    NSArray<NSString *> *names;
    @synchronized ([YTMUVibeInterpreter class]) { names = sPlaylists; }
    NSString *best = nil;
    NSRange at = NSMakeRange(0, 0);
    for (NSString *name in names) {
        NSString *n = NormName(name);
        if (n.length < 2) continue;
        NSString *lead = @"\\b(?:(?:songs?|music|tracks?|stuff|something|anything|more|playlist|mix)\\s+)*(?:(?:that|which)\\s+(?:sounds?|feels?|is|are)\\s+)?(?:like|similar\\s+to|(?:a\\s+)?twin\\s+(?:of|for)|in\\s+the\\s+(?:style|vein|spirit)\\s+of|inspired\\s+by|based\\s+on|goes?\\s+with)\\s+"
                          @"(?:(?:the\\s+)?(?:songs?|ones|music|stuff|tracks?)\\s+(?:in|from|on|of)\\s+)?";
        NSString *say = [[Escaped(n) componentsSeparatedByString:@" "] componentsJoinedByString:@"[^\\p{L}\\p{N}]+"];
        // A name that's also a kind of music, or a plain word, has to be called a playlist, or theirs.
        BOOL plain = IsPlainPhrase(n) || GenreIn(n) || LanguageIn(n);
        NSString *after = @"[\"“”]?(?!\\s*[\\p{N}])";
        for (NSString *p in @[[NSString stringWithFormat:@"%@(?:my|the)\\s+(?:playlist\\s+(?:called\\s+|named\\s+)?)?[\"“]?%@%@(?:\\s+(?:playlist|mix|list)\\b)?(?![\\p{L}])", lead, say, after],
                              [NSString stringWithFormat:@"%@(?:playlist\\s+(?:called\\s+|named\\s+)?)?[\"“]?%@%@\\s+(?:playlist|mix|list)\\b", lead, say, after],
                              plain ? @"" : [NSString stringWithFormat:@"%@[\"“]?%@%@(?=\\s*(?:[,;.!?]|$|(?:but|for|with|without|and|from|in|no|not|to)\\b))", lead, say, after]]) {
            NSTextCheckingResult *m = p.length ? FirstMatch(p, text) : nil;
            if (m && (!best || n.length > NormName(best).length)) { best = name; at = m.range; }
            if (m) break;
        }
    }
    if (best) {
        // "30 songs like Leg Day" is still thirty songs.
        NSTextCheckingResult *noun = FirstMatch(@"^(?:songs?|tracks?)\\b", [text substringWithRange:at]);
        if (noun) at = NSMakeRange(at.location + noun.range.length, at.length - noun.range.length);
        Blank(text, at);
    }
    return best;
}

static NSArray<NSString *> *ExtractSeeds(NSString *text, NSDictionary<NSString *, NSString *> *names, NSString **remaining) {
    NSMutableArray<NSArray *> *found = [NSMutableArray array]; // @[place, @[references]]
    // "I love Billie Eilish, give me stuff like her": the name is the reference.
    NSTextCheckingResult *said = FirstMatch(@"\\b(zq[a-z]{2})\\b.*?(?:\\blike|\\bsimilar\\s+to)\\s+(her|him|them|that|this|those|it)\\b(?!\\s+\\p{L})", text);
    if (said) {
        NSMutableString *t = [text mutableCopy];
        [t replaceCharactersInRange:[said rangeAtIndex:2] withString:Group(said, 1, text)];
        [t replaceCharactersInRange:[said rangeAtIndex:1] withString:@"    "];
        text = t;
    }
    NSMutableString *rest = [text ?: @"" mutableCopy];
    NSString *theirs = LikePlaylist(rest);
    if (theirs) { [found addObject:@[@0, @[theirs]]]; text = [rest copy]; }
    NSString *like = @"(?:\\b(?:songs?|music|tracks?|stuff|something|anything|playlist|vibes?|artists?|bangers|hits|kinda|more)\\s+(?:(?:that|which)\\s+(?:sounds?|feels?|is|are)\\s+)?like|\\bsimilar\\s+to|\\bin\\s+the\\s+(?:style|vein|spirit)\\s+of|\\bsounds?\\s+(?:just\\s+|kinda\\s+|a\\s+bit\\s+)?like|\\binspired\\s+by|\\bthe\\s+(?:vibe|sound|feel)\\s+of|\\bvibes?\\s+(?:like|of)|\\breminds?\\s+me\\s+of|\\b(?:a|à)\\s+la|\\bif\\s+you\\s+like|(?:^|,)\\s*like)\\s+(?!\\d)(.+?)"
                     @"(?=,\\s*(?!zq)|;|!|\\?|\\.(?:\\s|$)|\\bbut\\b|\\bfor\\b|\\bwith(?:out)?\\b|\\bfrom\\s+(?:my|the)\\b|\\bnothing\\b|\\bno\\b|\\bnot\\b|\\band\\s+(?:make|keep|add|no|not|more|less)\\b|\\bplease\\b|\\bexcept\\b|$)";
    for (NSTextCheckingResult *m in AllMatches(like, text)) {
        NSString *ref = Group(m, 1, text);
        // "songs that feel like summer", "like when I was a kid" describe; they don't name anything.
        if (!NamedIn(ref, names).count) {
            NSString *n = NormName(ref);
            BOOL says = IsPlainPhrase(n) || Matches(n, @"^(?:im|i|you|youre|we|were|a|an|when|the way|that|this|it|its|being|falling|floating|driving|walking|my|what|how|someone|something)\\b");
            for (YTMUFeelingWord *f in YTMUVocabulary.feelings) if (!says && [Trim(n) isEqualToString:Trim(Group(FirstMatch([NSString stringWithFormat:@"(%@)", f.pattern], n), 1, n))]) says = YES;
            if (says) continue;
        }
        NSMutableArray *refs = [NSMutableArray array];
        for (NSString *part in SplitList(ref)) {
            NSString *s = [part stringByReplacingOccurrencesOfString:@"^(?:the song|the artist|songs by|music by|stuff by)\\s+" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, part.length)];
            if (s.length >= 2 && s.length <= 80) [refs addObject:s];
        }
        [found addObject:@[@(m.range.location), refs]];
        // "30 songs like Coldplay" is still thirty songs.
        NSUInteger noun = FirstMatch(@"^(?:songs?|tracks?|bangers|hits)\\b", [text substringWithRange:m.range]).range.length;
        Blank(rest, NSMakeRange(m.range.location + noun, m.range.length - noun));
    }
    // "My dad, he likes the Eagles": music like theirs, not only theirs.
    for (NSTextCheckingResult *m in AllMatches(@"\\b(?:s?he|they|who|mom|mum|mommy|dad|daddy|mother|father|parents|wife|husband|girlfriend|boyfriend|friends?|brother|sister|kids?|son|daughter|everyone|everybody)(?:'s)?\\s+(?:(?:really|also|just|all|absolutely|both)\\s+)*(?:likes?|loves?|adores?|enjoys?|listens?\\s+to|(?:is\\s+|are\\s+)?(?:(?:really|very|so)\\s+)?into|(?:is\\s+|are\\s+)?(?:a\\s+)?(?:(?:big|huge|massive)\\s+)?fans?\\s+of)\\s+((?:the\\s+)?zq[a-z]{2}(?:\\s*(?:,|and|&|,\\s*and)\\s*(?:the\\s+)?zq[a-z]{2})*)\\b", [rest copy])) {
        NSMutableArray *refs = [NSMutableArray array];
        for (NSTextCheckingResult *n in AllMatches(@"\\bzq[a-z]{2}\\b", Group(m, 1, rest))) [refs addObject:[Group(m, 1, rest) substringWithRange:n.range]];
        [found addObject:@[@(m.range.location), refs]];
        Blank(rest, m.range);
    }
    // "Drake type beat", "Frank Ocean vibes", "Weeknd-style"
    for (NSTextCheckingResult *m in AllMatches(@"\\b(zq[a-z]{2})(?:'s)?[\\s-]+(?:type(?:\\s+(?:beats?|songs?|music|vibes?|tracks?|shit|stuff))?|vibes?|vibey|style|styled|esque|inspired|energy|sounding|core|coded|feels?)\\b", [rest copy])) {
        [found addObject:@[@(m.range.location), @[Group(m, 1, rest)]]];
        Blank(rest, m.range);
    }
    [found sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    NSArray *seeds = @[];
    for (NSArray *f in found) for (NSString *s in f[1]) seeds = AddName(seeds, [YTMUArtistNames text:s withNames:names]);
    if (remaining) *remaining = rest;
    return seeds.count > 3 ? [seeds subarrayWithRange:NSMakeRange(0, 3)] : seeds;
}

// "classical english songs from the 2000s" means classic, well-known songs,
// not orchestral music.
static BOOL MeansClassic(YTMUVibeQuery *q, NSString *t) {
    if (!HasWord(t, @"classical")) return NO;
    if (Matches(t, @"\\b(?:orchestras?|orchestral|symphon\\w*|concertos?|sonatas?|operas?|baroque|mozart|beethoven|bach|chopin|vivaldi|debussy|tchaikovsky|composers?|piano|violin|cello|carnatic|hindustani|ragas?|instrumentals?)\\b")) return NO;
    if (Matches(t, @"\\bclassical\\s+(?:music|pieces?|works?|compositions?)\\b")) return NO; // that's its name, whatever the years
    if (q.yearFrom >= 1950 || q.yearTo >= 1960) return YES;
    return [q.languages containsObject:@"en"] && Matches(t, @"\\bclassical\\s+(?:[\\p{L}'’-]+\\s+){0,2}(?:songs?|hits|bangers|anthems|tracks)\\b");
}

static NSString *ClassicVibe(NSString *vibe) {
    if (!vibe.length) return @"classic";
    NSString *v = [vibe stringByReplacingOccurrencesOfString:@"\\bclassical\\b" withString:@"classic" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, vibe.length)];
    return [v rangeOfString:@"classic" options:NSCaseInsensitiveSearch].location == NSNotFound ? [@"classic " stringByAppendingString:v] : v;
}

static NSString *EraText(YTMUVibeQuery *q) {
    if (q.yearFrom && q.yearTo) return q.yearFrom == q.yearTo ? [NSString stringWithFormat:@"%ld", (long)q.yearFrom] : [NSString stringWithFormat:@"%ld–%ld", (long)q.yearFrom, (long)q.yearTo];
    if (q.yearFrom) return [NSString stringWithFormat:@"%ld on", (long)q.yearFrom];
    if (q.yearTo) return [NSString stringWithFormat:@"up to %ld", (long)q.yearTo];
    return @"any era";
}

@implementation YTMUVibeInterpreter

+ (NSString *)languageName:(NSString *)code {
    return code.length ? YTMUVocabulary.languageNames[code.lowercaseString] : nil;
}

+ (NSInteger)dayPartIn:(NSString *)prompt {
    NSString *p = prompt.lowercaseString ?: @"";
    // A clock time: "3am", "7 am", "10pm".
    NSRegularExpression *clock = [NSRegularExpression regularExpressionWithPattern:@"\\b(\\d{1,2})\\s?(am|pm)\\b" options:0 error:nil];
    NSTextCheckingResult *m = [clock firstMatchInString:p options:0 range:NSMakeRange(0, p.length)];
    if (m) {
        NSInteger h = [[p substringWithRange:[m rangeAtIndex:1]] integerValue] % 12;
        if ([[p substringWithRange:[m rangeAtIndex:2]] isEqualToString:@"pm"]) h += 12;
        return h >= 5 && h <= 11 ? 1 : h >= 12 && h <= 16 ? 2 : h >= 17 && h <= 20 ? 3 : 0;
    }
    NSArray<NSArray *> *words = @[@[@1, @"\\b(morning|mornings|sunrise|breakfast|wake up|waking up)\\b"],
                                  @[@2, @"\\b(afternoon|afternoons|lunch|midday)\\b"],
                                  @[@3, @"\\b(evening|evenings|sunset|dusk|dinner|after work)\\b"],
                                  @[@0, @"\\b(night|nights|late night|midnight|bedtime|tonight|after dark)\\b"]];
    for (NSArray *w in words)
        if ([p rangeOfString:w[1] options:NSRegularExpressionSearch].location != NSNotFound) return [w[0] integerValue];
    return -1;
}

static NSArray<NSString *> *NameWords(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableString *cur = [NSMutableString string];
    NSString *lower = text.lowercaseString ?: @"";
    NSCharacterSet *letters = [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i <= lower.length; i++) {
        unichar c = i < lower.length ? [lower characterAtIndex:i] : ' ';
        if ([letters characterIsMember:c]) { [cur appendFormat:@"%C", c]; continue; }
        if (cur.length) { [out addObject:[cur copy]]; [cur setString:@""]; }
    }
    return out;
}

+ (NSArray<NSString *> *)playlistNames:(NSArray<NSString *> *)names matching:(NSString *)prompt {
    static NSSet *filler; static dispatch_once_t once;
    dispatch_once(&once, ^{
        filler = [NSSet setWithArray:@[@"my", @"playlist", @"playlists", @"song", @"songs", @"music", @"mix", @"the", @"a", @"an",
                                       @"of", @"for", @"and", @"to", @"in", @"on", @"new", @"untitled"]];
    });
    NSSet *asked = [NSSet setWithArray:NameWords(prompt)];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in names) {
        NSMutableArray *meaning = [NSMutableArray array];
        for (NSString *w in NameWords(name)) {
            if ([filler containsObject:w]) continue;
            if ([w rangeOfString:@"^\\d+$" options:NSRegularExpressionSearch].location != NSNotFound) continue;
            [meaning addObject:w];
        }
        if (!meaning.count) continue;
        BOOL all = YES;
        for (NSString *w in meaning) if (![asked containsObject:w]) { all = NO; break; }
        if (all && ![out containsObject:name]) [out addObject:name];
    }
    return out;
}

+ (NSArray<NSString *> *)genreSynonyms:(NSString *)genre {
    return YTMUVocabulary.genres[genre] ?: @[genre];
}

+ (NSString *)normalizedName:(NSString *)name {
    return NormName(name);
}

+ (BOOL)normalizedName:(NSString *)name occursIn:(NSString *)text {
    return OccursIn(name, text);
}

#pragma mark - Artists in the library

+ (void)learnPlaylists:(NSArray<NSString *> *)names {
    @synchronized (self) { sPlaylists = [names copy]; }
}

+ (void)learnArtistsFrom:(NSArray<YTMUTrack *> *)tracks {
    [YTMUArtistNames learnFrom:tracks];
}

+ (BOOL)applyKnownArtistsTo:(YTMUVibeQuery *)q {
    if (!q.prompt.length) return NO;
    NSDictionary *before = [q dictionaryValue];
    YTMUVibeQuery *now = [self localInterpret:q.prompt sources:q.sources];
    for (NSString *a in now.excludeArtists) if (!IsExcluded(q, a)) ExcludeArtist(q, a);
    NSArray *added = @[];
    for (NSString *a in now.artists) {
        if (IsExcluded(q, a)) continue;
        NSUInteger was = q.artists.count;
        q.artists = AddName(q.artists, a);
        if (q.artists.count != was) added = [added arrayByAddingObject:a];
    }
    if (now.shares.count && !q.shares.count) q.shares = now.shares;
    if (added.count) {
        // A name read as a number ("twenty one pilots songs") isn't a song count, or a year.
        if (Matches([YTMURequestParts digitized:[added componentsJoinedByString:@" "]], @"\\d")) {
            q.count = now.count; q.minutes = now.minutes;
            q.yearFrom = now.yearFrom; q.yearTo = now.yearTo;
        }
        // "songs like X" where X turned out to be someone they have.
        for (NSString *a in added) q.seeds = [now.seeds containsObject:a] ? q.seeds : RemoveName(q.seeds, a);
        q.vibeText = Squash(TextWithout(q.vibeText, added));
        if ((q.sources & YTMULibrarySourceEverywhere) && q.discovery < 0.5 && q.discovery > 0) q.discovery = 0.5;
    }
    return ![before isEqualToDictionary:[q dictionaryValue]];
}

#pragma mark - On-device interpretation

// How people type, turned into how the rules read it: "gimme sum bangers" -> "give me some bangers".
static NSString *Tidy(NSString *prompt) {
    NSMutableString *s = [prompt ?: @"" mutableCopy];
    [s replaceOccurrencesOfString:@"’" withString:@"'" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\n" withString:@", " options:0 range:NSMakeRange(0, s.length)];
    static NSArray<NSArray<NSString *> *> *table; static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[@[@"\\bgimme\\b", @"give me"], @[@"\\blemme\\b", @"let me"], @[@"\\bwanna\\b", @"want to"], @[@"\\bgonna\\b", @"going to"], @[@"\\bgotta\\b", @"have to"],
                  @[@"\\bsum(?=\\s+(?!41\\b)[a-z])", @"some"], @[@"\\bs(?:u|o)mthin[g']?\\b|\\bsomethin'?(?!g)\\b", @"something"], @[@"\\bnothin'?(?!g)\\b|\\bnuthin[g']?\\b", @"nothing"], @[@"\\banythin'?(?!g)\\b", @"anything"],
                  @[@"(?<=^|\\s)w/o(?=\\s)", @"without"], @[@"(?<=^|\\s)w/\\s*", @"with "], @[@"\\b(?:pls|plz|plss+)\\b", @"please"],
                  @[@"\\bive\\b", @"i've"], @[@"\\bim\\b", @"i'm"], @[@"\\bdont\\b", @"don't"], @[@"\\bhavent\\b", @"haven't"], @[@"\\bcant\\b", @"can't"], @[@"\\bdoesnt\\b", @"doesn't"], @[@"\\bdidnt\\b", @"didn't"], @[@"\\bthats\\b", @"that's"], @[@"\\bisnt\\b", @"isn't"], @[@"\\barent\\b", @"aren't"],
                  @[@"\\bbday\\b", @"birthday"], @[@"\\bppl\\b", @"people"], @[@"\\btho\\b", @"though"], @[@"\\bur\\b", @"your"], @[@"\\bcuz\\b|\\bbcoz\\b|\\bcoz\\b", @"because"], @[@"\\bbf\\b", @"boyfriend"], @[@"\\bgf\\b", @"girlfriend"],
                  @[@"\\b(?:song'?z|songz|trax)\\b", @"songs"], @[@"\\bmusik\\b|\\bmuzik\\b|\\bmuzic\\b", @"music"], @[@"\\b(?:playlst|playlis|plylist|plalist|play\\s+list|playist)\\b", @"playlist"],
                  @[@"\\bchil\\b|\\bchillin'?(?!g)\\b", @"chill"], @[@"\\bvibin'?(?!g)\\b", @"vibing"], @[@"\\bwrkout\\b", @"workout"], @[@"\\btmrw\\b", @"tomorrow"], @[@"\\btonite\\b|\\b2nite\\b", @"tonight"], @[@"\\blofi\\s+hip\\s*hop\\b", @"lofi"],
                  @[@"\\b(?:and|n|or|&)\\s+(?:all\\s+(?:that|this)\\s+)?(?:shit|sh[*]t|crap)(?!\\s+(?:is|was|i|you))(?=\\W|$)", @"and stuff"],
                  @[@"\\b(?:nothing|none|no\\s+one|nobody)\\s+(?:else\\s+)?but\\b", @"only"],
                  // "songs by artists who sound like X": songs like X
                  @[@"\\b(?:by|from)\\s+(?:(?:some|other|more)\\s+)*(?:artists?|bands?|singers?|rappers?|people|acts?|groups?|producers?|musicians?|guys)\\s+(?:(?:who|that|which)\\s+)?(?:(?:all|kinda|really|also|are|sound|sing|rap|play|feel|kind\\s+of|sort\\s+of|a\\s+(?:lot|bit|little))\\s+)*(?:like|similar\\s+to|close\\s+to)\\s+(?!(?:me|us|mine|my|that|this|them|these|those)\\b)", @"like "]];
    });
    for (NSArray<NSString *> *row in table) ReplaceAll(s, row[0], ^NSString *(NSTextCheckingResult *m, NSString *src) { return row[1]; });
    // "chilllll", "sooo saaad"
    ReplaceAll(s, @"\\b(?!xxx|www)[\\p{L}]*([a-z])\\1\\1+[\\p{L}]*\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSString *word = [src substringWithRange:m.range];
        NSString *(^with)(NSString *) = ^NSString *(NSString *to) { return [word stringByReplacingOccurrencesOfString:@"([A-Za-z])\\1\\1+" withString:to options:NSRegularExpressionSearch range:NSMakeRange(0, word.length)]; };
        NSString *two = with(@"$1$1");
        return IsPlainPhrase(NormName(two)) ? two : with(@"$1");
    });
    // Small slips in the long words requests are made of: "instrumnetal", "energtic".
    ReplaceAll(s, @"(?<![\\p{L}\\p{N}'])[a-z]{7,16}(?![\\p{L}\\p{N}'])", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        return [YTMUVocabulary corrected:[src substringWithRange:m.range]];
    });
    return s;
}

// Second thoughts: "30 songs, no wait, 20", "Tamil, actually no, English only", "songs in Hindi, no not Hindi, Tamil".
// What's said last counts, for the things said twice: how many, how long, language, genre, years.
static NSString *Settled(NSString *text) {
    static NSString *const kNumber = @"(?:\\d{1,3}|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[\\s-]+(?:one|two|three|four|five|six|seven|eight|nine))?|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|a\\s+hundred)";
    static NSString *const kSongs = @"(?:songs?|tracks?|tunes)", *const kTime = @"(?:hours?|hrs?|minutes?|mins?)", *const kFew = @"one|two|three|four|five|six|seven|eight|nine";
    NSString *turn = [NSString stringWithFormat:
        @"[\\s,.;]*(?:\\b(?:but|oh|um+|uh+|or|well)\\b[\\s,]*)*(?:\\bno\\b[\\s,]*(?:wait|actually|sorry|scratch\\s+that|i\\s+mean(?:t)?|make\\s+(?:it|that)|not\\s+([\\p{L}&'-]+))|\\bwait\\b(?:[\\s,]*(?:no|actually|sorry)\\b)?|\\b(?:scratch|forget)\\s+that\\b|\\bi\\s+meant?\\b|\\bor\\s+rather\\b|"
        @"(?<!\\b(?:that|they|is|are|was|were|not|can|i|you|to) )(?<!\\bthat's )(?<!\\bthat are )\\bactually\\b(?:[\\s,]*(?:no|make\\s+(?:it|that))\\b)?|\\b(?:no|sorry)\\b(?=[\\s,]*(?:%@|%@)\\s+(?:%@|%@)\\b))[\\s,]*(?:make\\s+(?:it|that)\\s+|let'?s\\s+(?:do|say|make\\s+it)\\s+)?", kNumber, kFew, kSongs, kTime];
    NSString *s = text ?: @"";
    NSUInteger from = 0;
    for (int turns = 0; turns < 6 && from < s.length; turns++) {
        NSTextCheckingResult *m = [Regex(turn) firstMatchInString:s options:0 range:NSMakeRange(from, s.length - from)];
        if (!m) break;
        NSString *before = [s substringToIndex:m.range.location], *after = [s substringFromIndex:NSMaxRange(m.range)];
        from = NSMaxRange(m.range);
        if (!Trim(before).length || !Trim(after).length) continue;
        // The new words, up to the next change of mind.
        NSTextCheckingResult *next = [Regex(turn) firstMatchInString:after options:0 range:NSMakeRange(0, after.length)];
        NSString *said = next ? [after substringToIndex:next.range.location] : after;
        if (Matches(said, @"^\\s*(?:and\\b|also\\b|add\\b|plus\\b)|\\b(?:too|as\\s+well|also)\\b")) continue; // more of it, not something else
        // "Make it 20": 20 songs.
        NSTextCheckingResult *bare = FirstMatch([NSString stringWithFormat:@"^\\s*(?:just\\s+|like\\s+|only\\s+|maybe\\s+)*(%@)(?=\\s*(?:$|[,.;!]|\\b(?:and|but|please)\\b))", kNumber], after);
        if (bare) {
            NSUInteger end = NSMaxRange([bare rangeAtIndex:1]);
            after = [NSString stringWithFormat:@"%@ songs%@", [after substringToIndex:end], [after substringFromIndex:end]];
            said = after;
        }
        NSMutableString *old = [before mutableCopy];
        BOOL changed = NO;
        if (CountIn(said) || [YTMURequestParts minutesIn:said]) {
            if (BlankAll(old, [NSString stringWithFormat:@"\\b(?:an?|half\\s+an|%@|%@)(?:\\s+and\\s+a\\s+half)?[\\s-]+%@(?:\\s+and\\s+a\\s+half)?\\b(?:\\s+long)?", kFew, kNumber, kTime])) changed = YES;
            if (CountIn(old) && BlankAll(old, [NSString stringWithFormat:@"\\b%@\\b(?=\\s+(?:(?!%@)[\\p{L}&'-]+\\s+){0,5}?%@\\b)", kNumber, kNumber, kSongs])) changed = YES;
            if (BlankAll(old, [NSString stringWithFormat:@"\\b%@\\s*$", kNumber])) changed = YES;
        }
        if (LanguageIn(said)) for (NSTextCheckingResult *w in AllMatches(@"[\\p{L}-]+", [old copy])) {
            if (!YTMUVocabulary.languages[[[old substringWithRange:w.range] lowercaseString]]) continue;
            Blank(old, w.range);
            changed = YES;
        }
        NSString *left = nil;
        if ([YTMUVocabulary genresAskedIn:said rest:NULL].count && [YTMUVocabulary genresAskedIn:old rest:&left].count) { [old setString:left]; changed = YES; }
        NSInteger a, b;
        if (EraIn(said, &a, &b) && EraIn(old, &a, &b) &&
            BlankAll(old, @"\\b(?:(?:from|in|of)\\s+)?(?:the\\s+)?(?:(?:early|mid|late)\\s+)?(?:(?:19|20)?\\d0'?s|(?:19|20)\\d{2}|fifties|sixties|seventies|eighties|nineties)\\b")) changed = YES;
        if (!changed) continue;
        NSString *kept = Trim(old);
        s = [NSString stringWithFormat:@"%@ %@", kept, after];
        from = kept.length;
    }
    return s;
}

// "The saddest", "at his angriest": sad, angry.
static NSString *const kMost = @"\\b(?:(sad|chill|calm|soft|slow|wild|dark|loud|fast|mellow|quiet)d?est|(happ|angr|craz|mood|sex|livel|sleep|dream|cos|coz|pepp|catch|lonel|gloom)iest)\\b";

// "Got dumped, make me feel better": what the music is for comes before what happened.
static NSString *WithoutWhatHappened(NSString *text) {
    NSArray *goals = AllMatches(@"\\b(?:(?:make|get)\\s+(?:me|us|him|her|them)\\s+(?:(?:feel|to)\\s+)?(?:better|happy|happier|smile|laugh|dance|forget\\w*)|cheer\\w*\\s+(?:me|us|him|her|them|\\w+\\s+\\w+)\\s+up"
                                @"|lift\\s+(?:me|us|my\\s+\\w+)(?:\\s+up)?|feel(?:ing)?\\s+better|(?:in|into)\\s+a\\s+(?:good|better|happy|great)\\s+mood|get\\s+over\\s+(?:it|him|her|them|this|that)|(?:take|get|keep)\\s+my\\s+mind\\s+off"
                                @"|calm(?:s|ing)?\\s+(?:me|us|my\\s+\\w+)(?:\\s+down)?|help\\s+(?:me|us)\\s+(?:to\\s+)?(?:relax|sleep|calm\\s+down|unwind|chill|focus|smile|forget))\\b", text);
    if (!goals.count) return text;
    NSMutableString *t = [text mutableCopy];
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) {
        if (![@[@"sad", @"heartbroken", @"angry", @"melancholic", @"moody"] containsObject:f.label]) continue;
        for (NSTextCheckingResult *m in AllMatches(f.pattern, text)) {
            BOOL goal = NO;
            for (NSTextCheckingResult *g in goals) goal = goal || NSIntersectionRange(g.range, m.range).length;
            if (!goal) Blank(t, m.range);
        }
    }
    return t;
}

// How the words of a text feel. YES if any said so.
static BOOL ReadFeelings(YTMUVibeQuery *q, NSString *text) {
    NSMutableString *t = [WithoutWhatHappened(text) mutableCopy];
    ReplaceAll(t, kMost, ^NSString *(NSTextCheckingResult *m, NSString *src) { return Group(m, 1, src) ?: [Group(m, 2, src) stringByAppendingString:@"y"]; });
    double e = 0, ew = 0, v = 0, vw = 0, emost = 0, vmost = 0;
    NSMutableArray *moods = [NSMutableArray array];
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings) {
        if (!BlankAll(t, f.pattern)) continue;
        e += f.energy * f.energyWeight; ew += f.energyWeight; emost = MAX(emost, f.energyWeight);
        v += f.valence * f.valenceWeight; vw += f.valenceWeight; vmost = MAX(vmost, f.valenceWeight);
        if (![moods containsObject:f.label]) [moods addObject:f.label];
    }
    if (!moods.count) return NO;
    if (emost >= 0.4) q.energy = e / ew;
    if (vmost >= 0.4) q.valence = v / vw;
    q.moods = Union(q.moods, moods);
    if ([moods containsObject:@"sleepy"] || [moods containsObject:@"meditative"]) { q.maxEnergy = 0.35; if (!q.maxTempo) q.maxTempo = 95; }
    else if ([moods containsObject:@"focused"] && q.maxEnergy < 0) q.maxEnergy = 0.6;
    if (([moods containsObject:@"pumped"] || [moods containsObject:@"running"]) && q.energy >= 0.6 && !q.minTempo) q.minTempo = 115;
    return YES;
}

// The words nothing else read: "20 arabic songs for a hookah lounge" leaves "hookah lounge". Nil when
// none that could mean something are left.
static NSString *UnreadIn(NSString *text) {
    NSString *left = nil;
    [YTMUVocabulary stylesAskedIn:WithoutNames(text) rest:&left];
    [YTMUVocabulary genresAskedIn:left rest:&left];
    NSMutableString *t = [left mutableCopy];
    BlankAll(t, [NSString stringWithFormat:@"\\b(?:%@)\\b", [YTMUVocabulary.languages.allKeys componentsJoinedByString:@"|"]]);
    BlankAll(t, @"\\b(?:(?:early|mid|late)[\\s-]+)?(?:19|20)?\\d0'?s\\b|\\b(?:old[\\s-]?school|golden\\s+(?:era|age|oldies)|oldies|throwbacks?|retro|vintage|(?:this|last)\\s+(?:year|month|week|decade)|fresh)\\b|\\b(?:19|20)\\d\\d\\b|\\b\\d+(?:\\s*%|\\s*(?:bpm|minutes?|mins?|hours?|hrs?|songs?|tracks?))?(?![\\p{L}\\p{N}])");
    BlankAll(t, @"\\b(?:(?:fe)?male|wom[ae]n'?s?|m[ae]n'?s?|girls?|boys?|guys?|lad(?:y|ies))\\s+(?:vocal\\w*|singers?|voices?|artists?|rappers?|bands?|groups?)\\b|\\b(?:remix\\w*|covers?|acoustic|live|unplugged|instrumentals?|vocals?|singers?|lyrics|explicit|clean|versions?|sped[\\s-]*up|slowed|reverb|nightcore|karaoke)\\b");
    // What the songs are about, and who else listens, isn't how they feel.
    BlankAll(t, @"\\b(?:songs?|rap|music|tracks?|lyrics|ones|tunes|stuff|something|anything)?\\s*(?:that\\s+(?:are|is)\\s+|talking\\s+|singing\\s+)?about\\s+(?:the\\s+|my\\s+|a\\s+|an\\s+|being\\s+|having\\s+|getting\\s+)?[\\p{L}'-]+");
    BlankAll(t, @"\\b(?:for\\s+|with\\s+)?my\\s+(?:dad|mom|mum|mother|father|parents?|grand\\w+|brothers?|sisters?|sons?|daughters?|kids?|uncles?|aunt\\w*|cousins?|friends?|boss|wife|husband|girlfriend|boyfriend|family)(?:\\s+(?:would|will|might|really|and|likes?|loves?|enjoys?|are|is|in|the|car|listens?|to))*(?![\\p{L}'])");
    // What only holds a request together goes from both ends.
    static NSString *const kHolds =
        @"(?:a|an|the|and|or|but|so|to|of|in|on|at|by|with|for|from|as|is|are|it|its|it's|that|that's|this|these|those|which|some|any|all|only|just|no|not|really|very|super|more|most|lots?|bit|few|half|"
        @"i|i'm|im|i'll|i've|me|my|we|us|our|you|your|be|am|want|need|like|love|get|got|give|make|making|create|build|play|playing|put|listen|listening|hear|let's|lets|can|could|would|please|hey|ok|okay|yo|"
        @"songs?|music|playlists?|mix(?:es)?|tracks?|tunes?|jams?|albums?|artists?|bands?|singers?|hits?|bests?|top|popular|famous|favou?rites?|favs?|new|newest|old|older|latest|recent|good|great|nice|something|anything|stuff|things?|"
        @"kind|sort|type|style|vibes?|vibey|mood|feels?|feeling|sounds?|sounding|while|when|whenever|during|where|there|there's|if|before|after|about|per|one|two|same|different|other|don't|dont|do|didn't|haven't|havent|heard|know|knew|ever)";
    NSString *phrase = Squash(t), *before = nil;
    while (![before isEqualToString:phrase]) {
        before = phrase;
        phrase = [phrase stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"^[^\\p{L}\\p{N}]+|^%@(?![\\p{L}\\p{N}'])|(?<![\\p{L}\\p{N}'])%@$|[^\\p{L}\\p{N}]+$", kHolds, kHolds]
                                                   withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, phrase.length)];
    }
    return Matches(phrase, @"\\p{L}{3}") ? phrase : nil;
}

// What the language model makes of words the list of feelings doesn't have, with a word for it.
static BOOL ReadUnknownFeeling(YTMUVibeQuery *q, NSString *text) {
    NSString *phrase = UnreadIn(text);
    double e, v;
    if (!phrase || ![YTMUWordModel feelingOf:phrase energy:&e valence:&v]) return NO;
    q.energy = e;
    q.valence = v;
    NSString *word = v >= 0 && v < 0.35 ? (e > 0.7 ? @"angry" : e > 0.45 ? @"dark" : @"sad") : e > 0.7 ? (v > 0.7 ? @"upbeat" : @"energetic")
                   : e >= 0 && e < 0.45 ? (v > 0.62 ? @"cozy" : @"calm") : v > 0.62 ? @"feel-good" : nil;
    NSMutableArray *moods = [NSMutableArray array];
    if ([phrase componentsSeparatedByString:@" "].count <= 3) [moods addObject:phrase];
    if (word) [moods addObject:word];
    q.moods = Union(q.moods, moods);
    return YES;
}

// 1 for songs new to them, -1 for songs they know, 0 when a phrase says neither.
static NSInteger NewOrKnown(NSString *phrase) {
    NSString *p = Squash(phrase);
    if (Matches(p, @"^(?:brand\\s+|completely\\s+)?new(?:er)?(?:\\s+(?:songs?|music|stuff|ones|finds|tracks|discoveries|artists?))?$|\\bi\\s+(?:don'?t|haven'?t|never|do\\s+not)\\s+(?:know|heard|hear)|\\b(?:unheard|undiscovered|unfamiliar|unknown|discover\\w*|surprises?)\\b|^fresh(?:\\s+(?:finds|music|songs|stuff|ones))?$")) return 1;
    if (Matches(p, @"\\bi\\s+(?:already\\s+)?(?:know|like|love|listen|play|have)\\b|\\bmy\\s+(?:own|liked|likes|library|songs|music|favou?rites?|favs?|faves|usual|history|stuff|regulars|playlists?)\\b|^(?:liked|familiar|favou?rites|old\\s+favou?rites|mine)(?:\\s+(?:songs?|ones|stuff|music))?$")) return -1;
    return 0;
}

// What a text says about the songs themselves: feeling, genres, languages, years, singers,
// tempo and artists. YES if it says anything.
static BOOL ReadWish(YTMUVibeQuery *q, NSString *text, NSDictionary<NSString *, NSString *> *names) {
    NSString *t = HowMuchSinging([NSString stringWithFormat:@" %@ ", text]), *plain = WithoutNames(t), *left = nil;
    // Styles first: "soft rock" isn't soft, and "death metal" isn't about death.
    NSArray<YTMUStyle *> *styles = [YTMUVocabulary stylesAskedIn:plain rest:&left];
    BOOL any = ReadFeelings(q, left);
    NSMutableArray *genres = [[YTMUVocabulary genresAskedIn:left rest:NULL] mutableCopy];
    if (genres.count == 1 && !styles.count && [YTMUVocabulary isGenre:genres[0] meantBroadlyIn:left]) [genres addObjectsFromArray:[YTMUVocabulary genresWith:genres[0]]];
    q.styles = [styles valueForKey:@"name"];
    for (YTMUStyle *s in styles.reverseObjectEnumerator) { [genres removeObject:s.genre]; [genres insertObject:s.genre atIndex:0]; }
    if ([genres containsObject:@"edm"]) [genres removeObject:@"electronic"];
    q.genres = genres;
    q.languages = LanguagesIn(plain);
    if (!q.languages.count && Matches(plain, @"\\bkuth?u\\b")) q.languages = @[@"ta"]; // Tamil dance music
    BOOL voice = ApplyVocals(q, plain), tempo = ApplyTempo(q, plain), era = ApplyEra(q, t), version = ApplyVersions(q, plain);
    for (NSString *a in NamedIn(t, names)) q.artists = AddName(q.artists, a);
    return any || genres.count || q.languages.count || voice || tempo || era || version || q.artists.count;
}

// One part of a playlist as the settings it changes. Nil when its words say nothing a song can be checked for.
static NSDictionary *PartWish(NSString *text, NSDictionary<NSString *, NSString *> *names) {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    NSString *positive = nil;
    NSArray *gone = Exclusions(text, &positive);
    BOOL any = ReadWish(q, positive, names);
    for (NSString *p in gone) if (ApplyExclusion(q, p, names).length) any = YES;
    NSInteger known = NewOrKnown(text);
    if (!any && !known) return nil;
    NSDictionary *d = [q dictionaryValue], *none = [[YTMUVibeQuery defaultQuery] dictionaryValue];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in YTMUVibeQuery.partKeys) if (d[k] && ![d[k] isEqual:none[k]]) out[k] = d[k];
    if (known > 0) out[@"new"] = @YES;
    if (known < 0) out[@"known"] = @YES;
    out[@"text"] = Squash([YTMUArtistNames text:text withNames:names]);
    return out;
}

static YTMUPhraseSays SaysOf(NSDictionary *wish) {
    if (!wish) return YTMUPhraseSaysNothing;
    for (NSString *k in @[@"genres", @"styles", @"languages", @"artists", @"vocals", @"year_from", @"year_to", @"new", @"known"]) if (wish[k]) return YTMUPhraseSaysKind;
    return YTMUPhraseSaysFeeling;
}

static NSArray<NSDictionary *> *PartWishes(NSArray<YTMURequestPart *> *parts, NSDictionary<NSString *, NSString *> *names) {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMURequestPart *p in parts) {
        NSMutableDictionary *d = [PartWish(p.text, names) ?: @{@"text": Squash([YTMUArtistNames text:p.text withNames:names])} mutableCopy];
        d[@"share"] = @(p.share);
        if (p.minutes) d[@"minutes"] = @(p.minutes);
        if (!d[@"energy"] && p.energy >= 0) d[@"energy"] = @(p.energy);
        [out addObject:d];
    }
    return out;
}

// "70% english 30% tamil road trip": feelings said after the last share are about the whole mix,
// when no other share has its own. Takes them out of the share; nil when there are none.
static NSString *FeelingOfAll(NSMutableArray<NSDictionary *> *shares, NSDictionary<NSString *, NSString *> *names, NSString *last) {
    if (shares.count < 2) return nil;
    NSArray *feelings = @[@"energy", @"valence", @"moods", @"min_tempo", @"max_tempo", @"max_energy", @"min_valence"];
    BOOL (^feels)(NSDictionary *) = ^BOOL(NSDictionary *d) { for (NSString *k in feelings) if (d[k]) return YES; return NO; };
    for (NSUInteger i = 0; i + 1 < shares.count; i++) if (feels(shares[i])) return nil;
    if (!feels(shares.lastObject)) return nil;
    NSArray *words = [Squash(last) componentsSeparatedByString:@" "];
    for (NSUInteger n = 1; n < words.count; n++) {
        NSDictionary *wish = PartWish([[words subarrayWithRange:NSMakeRange(0, n)] componentsJoinedByString:@" "], names);
        if (!wish) continue;
        if (feels(wish)) return nil; // it came first: this share's own
        NSString *rest = [[words subarrayWithRange:NSMakeRange(n, words.count - n)] componentsJoinedByString:@" "];
        NSDictionary *after = PartWish(rest, names);
        if (!after || !feels(after)) continue;
        NSMutableDictionary *share = [wish mutableCopy];
        for (NSString *k in after) if (![feelings containsObject:k] && ![k isEqualToString:@"text"]) share[k] = after[k];
        share[@"share"] = shares.lastObject[@"share"];
        shares[shares.count - 1] = share;
        return rest;
    }
    return nil;
}

+ (YTMUVibeQuery *)localInterpret:(NSString *)prompt sources:(NSUInteger)sources {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.prompt = prompt ?: @"";
    NSString *tidy = Tidy(Settled(q.prompt));
    NSDictionary<NSString *, NSString *> *names = nil;
    NSString *text = [YTMUArtistNames standIns:tidy names:&names], *cased = text;
    q.seeds = ExtractSeeds(text, names, &cased);
    NSString *t = HowMuchSinging([NSString stringWithFormat:@" %@ ", [YTMURequestParts digitized:cased].lowercaseString]);

    // How the playlist is put together.
    YTMURequestParts *parts = [YTMURequestParts partsOf:t means:^YTMUPhraseSays(NSString *phrase) { return SaysOf(PartWish(phrase, names)); }];
    q.perArtist = parts.perArtist;
    q.maxSeconds = parts.maxSeconds; q.minSeconds = parts.minSeconds; q.startKnown = parts.startKnown;
    q.favorites = MeansFavorites(parts.startKnown ? parts.rest : t); // "start with a favourite" is only about the first
    q.popularity = q.favorites ? @"" : parts.popularity;
    q.forgotten = parts.forgotten;
    NSMutableArray *shares = [PartWishes(parts.shares, names) mutableCopy];
    NSString *ofAll = FeelingOfAll(shares, names, parts.shares.lastObject.text);
    q.shares = shares;
    q.stages = PartWishes(parts.stages, names);
    NSMutableArray *themes = [NSMutableArray array];
    for (NSString *theme in parts.themes) [themes addObject:[YTMUArtistNames text:theme withNames:names]];

    // What the songs should be like, and what they shouldn't.
    NSMutableString *rest = [parts.rest mutableCopy];
    BlankAll(rest, @"\\b(?:that\\s+)?i(?:'?ve|\\s+have)?\\s+(?:haven'?t|not|never)\\s+(?:ever\\s+)?(?:heard|listened\\s+to)(?:\\s+(?:of|before|yet))*\\b");
    NSString *positive = rest;
    NSArray *excluded = Exclusions(rest, &positive);
    if (ofAll) positive = [NSString stringWithFormat:@"%@ %@ ", positive, ofAll];
    for (NSArray *o in @[@[@"christmas", @"\\b(?:christmas|xmas|x-mas|holiday\\s+(?:songs?|music|classics))\\b"], @[@"halloween", @"\\bhalloween\\b"]])
        if (Matches(positive, o[1]) && ![themes containsObject:o[0]]) [themes addObject:o[0]];
    q.themes = themes;
    ReadWish(q, positive, names);
    if (ofAll) q.moods = q.moods.count ? q.moods : @[];
    for (NSDictionary *p in q.shares) {
        q.languages = Union(q.languages, p[@"languages"]);
        q.artists = UnionNames(q.artists, p[@"artists"]);
        q.genres = Union(q.genres, p[@"genres"]);
        q.styles = Union(q.styles, p[@"styles"]);
    }
    if (q.stages.count) {
        // The parts have their own speed; the whole keeps none unless it was typed.
        if (!Matches(positive, @"\\bbpm\\b")) { q.minTempo = 0; q.maxTempo = 0; }
        q.maxEnergy = -1;
    } else {
        ApplyArc(q, positive);
        // "Warm up mix", "cool down music": the whole of it is that part.
        if (q.energy < 0 && Matches(positive, @"\\bwarm(?:ing)?[\\s-]?up\\b")) q.energy = 0.5;
        if (q.energy < 0 && Matches(positive, @"\\b(?:wind(?:ing)?|cool(?:ing)?|calm(?:ing)?)(?:\\s+me)?[\\s-]?(?:down|off)\\b")) { q.energy = 0.25; q.moods = Add(q.moods, @"relaxed"); }
    }
    // "Keep it clean" says nothing about how it feels.
    NSMutableString *unread = [positive mutableCopy];
    BlankAll(unread, @"\\b(?:(?:make\\s+sure\\s+)?(?:keep|make|leave|have)\\s+(?:it|them|this|that|things|everything)|make\\s+sure\\s+(?:it'?s|they'?re|it\\s+is|they\\s+are))(?:\\s+all)?\\s+clean\\b");
    BlankAll(unread, @"\\bmostly\\s+beat\\b|\\bwith\\s+(?:singing|lyrics|words|vocals)\\b");
    BOOL felt = q.moods.count || q.energy >= 0 || q.valence >= 0 || q.maxEnergy >= 0 || q.minValence >= 0 || q.minTempo || q.maxTempo;
    for (NSDictionary *p in q.shares) felt = felt || p[@"energy"] || p[@"valence"] || p[@"moods"];
    if (!felt && !q.stages.count) {
        // In a mix, what it's for comes after the last share.
        if (!ReadUnknownFeeling(q, unread) && q.shares.count) ReadUnknownFeeling(q, parts.shares.lastObject.text);
    }
    ApplyClean(q, t);
    for (YTMUFeelingWord *f in YTMUVocabulary.feelings)
        if (Matches(t, [NSString stringWithFormat:@"(?<!not )\\b(?:only|strictly|exclusively|nothing\\s+but|just\\s+the|all\\s+the)\\s+(?:the\\s+|his\\s+|her\\s+|their\\s+|really\\s+|super\\s+|very\\s+)*%@", f.pattern])) q.onlyThat = YES;
    NSArray *seeds = q.seeds;
    for (NSString *p in excluded) ApplyExclusion(q, p, names);
    for (NSString *theme in parts.notThemes) q.excludeTerms = Add(q.excludeTerms, [@"about:" stringByAppendingString:[YTMUArtistNames text:theme withNames:names]]);
    q.seeds = seeds; // "like Adele but not Adele"
    if (q.maxEnergy >= 0 && q.energy > q.maxEnergy) q.energy = q.maxEnergy;

    for (NSString *a in UnknownArtists(cased, names)) if (!IsExcluded(q, a)) q.artists = AddName(q.artists, [YTMUArtistNames text:a withNames:names]);
    for (NSString *a in [q.artists copy]) if (IsExcluded(q, a)) q.artists = RemoveName(q.artists, a);

    // "50 songs for a 3 hour drive" is 50 songs; "a 3 hour drive" fills three hours.
    NSInteger n = CountIn(parts.rest) ?: parts.count;
    q.countSaid = n > 0;
    if (n) q.count = n;
    else if (parts.minutes) { q.minutes = parts.minutes; q.count = CountFor(parts.minutes); }
    else q.everything = WantsEverything(t);

    BOOL classic = MeansClassic(q, t);
    if (classic) q.genres = Remove(q.genres, @"classical");

    ResolveSources(q, sources, [NSString stringWithFormat:@" %@ ", tidy.lowercaseString]);

    // Text for the vector search: the request minus what the user ruled out,
    // so "nothing too sad" doesn't pull toward sad songs.
    NSString *vibe = WithoutNames(positive);
    vibe = [vibe stringByReplacingOccurrencesOfString:@"\\b(?:from|my|liked|likes|songs?|tracks?|music|history|playlist|make|me|a|an|the|of|for|with|some|please|vocals?|give|create|build|want|need|i|can|you|could|would|era|\\d+)\\b"
                                           withString:@" " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, vibe.length)];
    vibe = Squash(vibe);
    if (!vibe.length) vibe = q.seeds.count || q.artists.count || q.moods.count ? @"" : Squash(TextWithout(q.prompt, q.artists));
    NSMutableArray *missing = [NSMutableArray array];
    for (NSString *mood in q.moods) if (!HasWord(vibe.lowercaseString, mood.lowercaseString)) [missing addObject:mood];
    if (missing.count) vibe = Squash([NSString stringWithFormat:@"%@ %@", [missing componentsJoinedByString:@" "], vibe]);
    if (classic) vibe = ClassicVibe(vibe);
    q.vibeText = vibe;
    return q;
}

#pragma mark - On-device refinement

// "the 3rd song", "last": its place from 0, -1 when it names none.
static NSInteger PlaceIn(NSString *t, NSUInteger count) {
    NSArray *words = @[@"first", @"second", @"third", @"fourth", @"fifth", @"sixth", @"seventh", @"eighth", @"ninth", @"tenth"];
    NSTextCheckingResult *m = FirstMatch(@"\\b(\\d{1,3})(?:st|nd|rd|th)?\\b|\\b(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last)\\b", t);
    if (!m) return -1;
    NSString *word = Group(m, 2, t).lowercaseString;
    NSInteger n = [word isEqualToString:@"last"] ? (NSInteger)count : word ? (NSInteger)[words indexOfObject:word] + 1 : [Group(m, 1, t) integerValue];
    return n >= 1 && n <= (NSInteger)count ? n - 1 : -1;
}

// What a phrase says songs of the list are like ("slow", "Tamil", "by Drake"), nil when nothing. Words no
// rule knows go to the language model, when they surely are about songs: "the hookah lounge ones".
// "Songs my mum would like", "that nobody expects": what someone else thinks of songs. Only an AI can guess.
static BOOL OthersTaste(NSString *t) {
    return Matches(t, @"\\b(?:my|his|her|our|their|your|the|a)\\s+(?:(?!(?:ones?|songs?|tracks?|music|stuff|that|which)\\b)[\\p{L}'-]+\\s+){1,3}(?:would|will|might|could|likes|loves|hates|enjoys|listens)\\b|"
                      @"\\b(?:he|she|they)\\s+(?:would|will|might|likes?|loves?|hates?|enjoys?)\\b|\\b(?:nobody|no\\s+one)\\s+(?:would|will|expects?)\\b");
}

static NSDictionary *Likeness(NSString *phrase, NSDictionary *inList, BOOL *guessed) {
    NSDictionary *names = nil;
    NSString *t = [YTMUArtistNames standIns:Tidy(phrase) names:&names];
    NSMutableDictionary *all = [inList mutableCopy];
    [all addEntriesFromDictionary:names];
    NSDictionary *wish = PartWish(t, all);
    if (SaysOf(wish) != YTMUPhraseSaysKind && OthersTaste(t)) return nil;
    NSString *popularity = [YTMURequestParts partsOf:t means:^YTMUPhraseSays(NSString *p) { return YTMUPhraseSaysNothing; }].popularity; // "a hidden gem", "something everyone knows"
    if (popularity.length) {
        NSMutableDictionary *out = [wish mutableCopy] ?: [NSMutableDictionary dictionaryWithObject:Squash(phrase) forKey:@"text"];
        out[@"popularity"] = popularity;
        return out;
    }
    if (wish || !Matches(phrase, @"\\b(?:ones|songs?|tracks|stuff|something|music|one)\\b")) return wish;
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    if (!ReadUnknownFeeling(q, t)) return nil;
    *guessed = YES;
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithObject:Squash(phrase) forKey:@"text"];
    if (q.energy >= 0) out[@"energy"] = @(q.energy);
    if (q.valence >= 0) out[@"valence"] = @(q.valence);
    return out.count > 1 ? out : nil;
}

// "Remove the rap songs", "swap the sad ones": songs added later aren't that either.
static void LeaveOutLater(YTMUVibeQuery *q, YTMUSongPick *pick) {
    for (YTMUSongPick *p in pick.others ? @[] : pick.any) LeaveOutLater(q, p);
    NSDictionary *like = pick.like;
    if (!like || pick.others || pick.half) return;
    for (NSString *a in like[@"artists"]) ExcludeArtist(q, a);
    if (like[@"artists"]) return;
    if ([like[@"explicit"] boolValue]) { q.allowExplicit = NO; return; }
    if (like[@"year_from"] || like[@"year_to"]) {
        NSInteger from = [like[@"year_from"] integerValue], to = [like[@"year_to"] integerValue];
        if (!from && !q.yearFrom && (!q.yearTo || q.yearTo > to)) q.yearFrom = to + 1;
        else if (!to && !q.yearTo && q.yearFrom < from) q.yearTo = from - 1;
        return;
    }
    if (like[@"longer"]) { q.maxSeconds = [like[@"longer"] integerValue]; return; }
    if (like[@"shorter"]) { q.minSeconds = [like[@"shorter"] integerValue]; return; }
    if (like[@"new"] || like[@"known"] || like[@"vocals"]) return;
    ApplyKnownNegation(q, CleanPhrase(pick.words ?: @""));
}

// "Only keep the Tamil ones": songs added later are too.
static void KeepToLater(YTMUVibeQuery *q, NSDictionary *like) {
    if (like[@"languages"]) q.languages = like[@"languages"];
    if (like[@"genres"]) q.genres = like[@"genres"];
    if (like[@"styles"]) q.styles = like[@"styles"];
    if (like[@"artists"]) q.artists = like[@"artists"];
    if (like[@"year_from"] || like[@"year_to"]) { q.yearFrom = [like[@"year_from"] integerValue]; q.yearTo = [like[@"year_to"] integerValue]; }
}

+ (YTMURefinement *)localRefine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles here:(NSInteger)here last:(NSIndexSet *)last {
    // First what's said about particular songs, then what's left about the whole playlist.
    NSDictionary *inList = ArtistsFromTitles(titles);
    NSString *rest = nil;
    __block BOOL guessed = NO;
    NSArray<YTMUListEdit *> *edits = [YTMUListEdits editsIn:Tidy(Settled(text)) titles:titles here:here last:last wish:^NSDictionary *(NSString *phrase) { return Likeness(phrase, inList, &guessed); } rest:&rest];
    YTMURefinement *r = nil;
    if (!edits.count) r = [self nudge:query with:text titles:titles here:here lean:YES];
    else if (rest.length) r = [self nudge:query with:rest titles:titles here:here lean:NO];
    if (!edits.count) return r;
    if (!r.understood) { r = [YTMURefinement new]; r.query = [query copy]; r.explanation = @""; r.notRead = rest; }
    r.understood = YES;
    r.edits = edits;
    r.guessed = guessed;
    r.here = here;
    for (YTMUListEdit *e in edits) {
        if (e.act != YTMUEditSwap && e.act != YTMUEditRemove) continue;
        // Swapped for others of the same kind: that kind stays welcome.
        if (e.act == YTMUEditSwap && (e.energy || e.valence || e.named)) continue;
        LeaveOutLater(r.query, e.songs);
        if (e.act == YTMUEditRemove && e.songs.others && e.songs.any.count == 1) KeepToLater(r.query, e.songs.any[0].like);
    }
    return r;
}

// How long a list becomes that is `now` songs long: "twice as long", "cut 3 songs". 0 when it doesn't say.
static double TimesAsLong(NSString *t) {
    if (Matches(t, @"\\b(?:half\\s+(?:as\\s+(?:long|many|big)|the\\s+(?:length|size|songs))|halve\\s+it|(?:cut|slice|chop)\\s+(?:it|this|the\\s+(?:list|playlist|mix))\\s+in\\s+half)\\b")) return 0.5;
    if (Matches(t, @"\\b(?:twice\\s+(?:as\\s+(?:long|many|big)|the\\s+(?:length|size|songs))|double\\s+(?:it|the\\s+(?:list|playlist|length|size|songs|mix)|as\\s+long))\\b")) return 2;
    if (Matches(t, @"\\b(?:(?:three|3)\\s+times\\s+(?:as\\s+(?:long|many|big)|the\\s+(?:length|size|songs))|triple\\s+(?:it|the\\s+(?:list|playlist|length|size|songs|mix)))\\b")) return 3;
    return 0;
}
static NSInteger LengthAfter(NSString *text, NSUInteger now) {
    NSString *t = [YTMURequestParts digitized:text];
    double times = TimesAsLong(t);
    if (times > 0) return (NSInteger)MAX(1, MIN((double)YTMUMostSongs, ceil(now * times)));
    NSTextCheckingResult *m = FirstMatch(@"\\b(?:remove|delete|drop|cut(?:\\s+out)?|ditch|lose|scrap|take\\s+(?:out|away|off)|get\\s+rid\\s+of)\\s+(?:(\\d{1,3})|(a\\s+couple(?:\\s+of)?)|a\\s+few|some)\\s+(?:songs|tracks|tunes)\\s*(?:[,.!]|$)", t);
    NSInteger fewer = !m ? 0 : Group(m, 1, t).length ? [Group(m, 1, t) integerValue] : Group(m, 2, t).length ? 2 : 3;
    return fewer > 0 && fewer < (NSInteger)now ? (NSInteger)now - fewer : 0;
}

// Whether a message is about songs or places in the list, or too little to be a feeling ("nah"). What no rule
// understands of it isn't what the music should feel like.
static BOOL NoFeeling(NSString *text, NSArray<NSString *> *titles) {
    NSString *t = [YTMURequestParts digitized:text];
    if (Matches(t, @"^\\W*(?:(?:n+a+h+|no+|nope|ye+s+|yea+h?|yep|yup|ok(?:ay)?|k+|hm+|um+|uh+|meh+|lol|lmao|cool|nice|great|perfect|thanks?|thank\\s+you|thx|ty|wow|bruh?|bro|what|huh|why|wait|hello|hi|hey|please|pls|that|this|it|the|is|was)\\W*)+$")) return YES;
    if (Matches(t, @"^\\W*(?:(?:wow|yo|bro|omg|damn|ok|lol)\\W+)*(?:this|that|it)(?:'s|\\s+is|\\s+was|\\s+sounds)\\s")) return YES; // what they think of it, not what they want
    if (Matches(t, @"\\b\\d{1,3}(?:st|nd|rd|th)?\\b(?!\\s*(?:am|pm|a\\.m|p\\.m|o'?clock|s\\b))|\\b(?:first|last|next|previous|top|bottom)\\s+(?:one|song|track|spot|place)\\b|\\b(?:opener|closer)\\b|"
                   @"^\\W*(?:(?:please|can\\s+you|could\\s+you|i\\s+want\\s+(?:you\\s+)?to|just)\\s+)*(?:lock|unlock|pin|unpin|swap|replace|move|sort|order|shuffle|group|undo|redo|rename|save|delete|remove|skip)\\b")) return YES;
    NSString *plain = [NSString stringWithFormat:@" %@ ", [YTMUArtistNames normalized:t] ?: @""];
    for (NSString *title in titles) {
        NSRange dash = [title rangeOfString:@" — " options:NSBackwardsSearch];
        NSString *name = [YTMUArtistNames normalized:dash.location == NSNotFound ? title : [title substringToIndex:dash.location]];
        if ([name containsString:@" "] && [plain containsString:[NSString stringWithFormat:@" %@ ", name]]) return YES;
    }
    return NO;
}

// A change to the whole playlist: "calmer", "no rap", "make it 90s". `lean`: when no rule knows the words,
// it asks the language model what they feel like.
+ (YTMURefinement *)nudge:(YTMUVibeQuery *)query with:(NSString *)text titles:(NSArray<NSString *> *)titles here:(NSInteger)here lean:(BOOL)lean {
    YTMURefinement *r = [YTMURefinement new];
    YTMUVibeQuery *q = [query copy];
    NSDictionary *names = nil;
    NSMutableDictionary *playlist = [ArtistsFromTitles(titles) mutableCopy];
    text = [YTMUArtistNames standIns:Tidy(Settled(text)) names:&names];
    [playlist addEntriesFromDictionary:names];
    NSString *t = HowMuchSinging([NSString stringWithFormat:@" %@ ", text.lowercaseString]);
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    NSDictionary *before = [query dictionaryValue];
    // Energy and mood nudges.
    double e = q.energy < 0 ? 0.5 : q.energy;
    NSInteger livelier = 0, brighter = 0;
    [YTMUListEdits shiftIn:t energy:&livelier valence:&brighter];
    // "Much calmer", "a bit happier".
    double step = Matches(t, @"\\b(?:much|way|(?:a\\s+)?lot|lots|far|super|really|really\\s+really|totally|completely)\\s+(?:more\\s+|less\\s+)?(?!too\\b)\\p{L}") ? 0.35
                : Matches(t, @"\\b(?:(?:a|just\\s+a|a\\s+tiny|a\\s+little)\\s+(?:bit|little|touch|tad)|slightly|tiny\\s+bit)\\b") ? 0.12 : 0.2;
    if (livelier > 0) {
        q.energy = Clamp01(e + step); if (q.maxEnergy >= 0) q.maxEnergy = Clamp01(q.maxEnergy + step);
        q.maxTempo = 0; [said addObject:@"more upbeat"];
    } else if (livelier < 0) {
        q.energy = Clamp01(e - step); q.minTempo = 0; [said addObject:@"calmer"];
    }
    if (brighter > 0) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) + step); q.minValence = 0.4; [said addObject:@"happier"];
    } else if (brighter < 0) {
        q.valence = Clamp01((q.valence < 0 ? 0.5 : q.valence) - step); q.minValence = -1; [said addObject:@"moodier"];
    }

    // "Nothing over 5 minutes".
    NSMutableString *sized = [[YTMURequestParts digitized:t] mutableCopy];
    NSInteger longest = 0, shortest = 0;
    if ([YTMURequestParts eachIn:sized most:&longest least:&shortest]) {
        t = [sized copy];
        if (longest) q.maxSeconds = longest;
        if (shortest) q.minSeconds = shortest;
        YTMUVibeQuery *each = [YTMUVibeQuery defaultQuery];
        each.maxSeconds = longest; each.minSeconds = shortest;
        [said addObject:[each.summary stringByReplacingOccurrencesOfString:@" · " withString:@", "]];
    }

    // Things to take out: "remove all Juice WRLD songs", "no rap", "without hindi".
    NSString *rest = t;
    for (NSString *phrase in Exclusions(t, &rest)) {
        // Mood words after "less" are handled by the nudges above.
        if (Matches(phrase, @"^(?:chill|slow|calm|mellow|energetic|intense|upbeat|hype|loud|sad|depressing)$") && Matches(t, @"\\bless\\s")) continue;
        NSString *d = ApplyExclusion(q, phrase, playlist);
        if (d.length) [said addObject:d];
    }

    // Only some artists: "only Juice WRLD", "just Drake songs".
    NSArray *only = @[];
    NSString *onlyPattern = @"\\b(?:only|just|exclusively|nothing\\s+but)\\s+(?:songs?\\s+by\\s+|tracks?\\s+by\\s+|music\\s+by\\s+|by\\s+)?(.+?)(?:\\s+(?:songs?|tracks?|music|stuff))?(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\bfrom\\b|\\bplease\\b|\\bbut\\b|\\bfor\\b|\\bin\\b|$))";
    for (NSTextCheckingResult *m in AllMatches(onlyPattern, text)) {
        for (NSString *name in NamesIn(Group(m, 1, text), playlist)) {
            NSString *a = ArtistNamed(name, playlist);
            if (a) only = AddName(only, a);
        }
    }
    if (only.count) {
        q.artists = only;
        for (NSString *a in only) q.excludeArtists = RemoveName(q.excludeArtists, a);
        [said addObject:[@"only " stringByAppendingString:[only componentsJoinedByString:@", "]]];
    }

    // "more rap", "more hindi songs", "add some juice wrld"
    NSString *morePattern = @"\\b(?:more|add(?:\\s+(?:some|a\\s+few|a\\s+couple(?:\\s+of)?))?(?:\\s+more)?|extra|throw\\s+in(?:\\s+some)?|include(?:\\s+some)?|mix\\s+in(?:\\s+some)?)\\s+(?!like\\b)(?:songs?\\s+by\\s+|music\\s+by\\s+|tracks?\\s+by\\s+|stuff\\s+by\\s+)?(.+?)(?:\\s+(?:songs?|tracks?|music|stuff|ones|vibes?))?(?=\\s*(?:,|;|\\.(?:\\s|$)|!|\\?|\\band\\b|\\bbut\\b|\\bplease\\b|\\bto\\s+(?:it|the)\\b|\\bin\\s+(?:it|there)\\b|$))";
    for (NSTextCheckingResult *m in AllMatches(morePattern, rest)) {
        NSString *phrase = CleanPhrase(Group(m, 1, rest));
        if (!phrase.length) continue;
        YTMUStyle *style = [YTMUVocabulary stylesAskedIn:phrase rest:NULL].firstObject;
        NSString *lang = LanguageIn(phrase), *g = style.genre ?: GenreIn(phrase), *artist = nil;
        if (lang) {
            q.languages = Add(q.languages, lang); q.excludeLanguages = Remove(q.excludeLanguages, lang);
            [said addObject:[@"more " stringByAppendingString:([YTMUVocabulary.languageNames[lang] capitalizedString] ?: lang)]];
        } else if (g) {
            q.genres = Add(q.genres, g); q.excludeGenres = Remove(q.excludeGenres, g);
            if (style) { q.styles = Add(q.styles, style.name); q.excludeTerms = Remove(q.excludeTerms, style.name); }
            [said addObject:[@"more " stringByAppendingString:style.name ?: g]];
        } else if ((artist = ArtistNamed(phrase, playlist))) {
            q.similarArtists = AddName(q.similarArtists, artist.lowercaseString);
            q.excludeArtists = RemoveName(q.excludeArtists, artist);
            [said addObject:[@"more " stringByAppendingString:artist]];
        }
    }

    // "more like the 3rd song", "more like Daft Punk"
    NSTextCheckingResult *like = FirstMatch(@"\\bmore\\s+(?:songs?\\s+|stuff\\s+|music\\s+)?like\\s+(.+?)(?=,|\\.|$|\\bbut\\b)", text);
    if (like) {
        NSString *ref = Trim([YTMUArtistNames text:Group(like, 1, text) withNames:names]);
        NSInteger place = PlaceIn(ref.lowercaseString, titles.count);
        if (place >= 0) ref = titles[(NSUInteger)place];
        else if (Matches(ref, @"^(?:this|that|it)(?:\\s+one|\\s+song)?$")) ref = here >= 0 && here < (NSInteger)titles.count ? titles[(NSUInteger)here] : nil;
        if (ref.length) {
            q.seeds = [@[ref] arrayByAddingObjectsFromArray:q.seeds.count >= 3 ? [q.seeds subarrayWithRange:NSMakeRange(0, 2)] : q.seeds];
            [said addObject:[NSString stringWithFormat:@"more like %@", ref]];
        }
    }

    // Language: "english only", "only hindi", "any language".
    if (Matches(t, @"\\b(?:any|all|every|mixed?|multiple|different|other)\\s+languages?\\b")) {
        if (q.languages.count) [said addObject:@"any language"];
        q.languages = @[];
    } else {
        for (NSTextCheckingResult *m in AllMatches(@"\\b(?:only|all|just|purely|everything\\s+in|keep\\s+it|make\\s+it|switch\\s+to|change\\s+(?:it\\s+)?to)\\s+(?:in\\s+)?([\\p{L}-]+)(?:\\s+(?:songs?|music|tracks?|only))?\\b|\\b([\\p{L}-]+)\\s+only\\b", t)) {
            NSString *lang = YTMUVocabulary.languages[(Group(m, 1, t) ?: Group(m, 2, t)).lowercaseString];
            if (!lang) continue;
            q.languages = @[lang]; q.excludeLanguages = Remove(q.excludeLanguages, lang);
            [said addObject:[@"only " stringByAppendingString:([YTMUVocabulary.languageNames[lang] capitalizedString] ?: lang)]];
            break;
        }
    }

    // Era: "make it 2000s", "only 90s", "any era".
    if (Matches(t, @"\\b(?:any|all|every|no\\s+particular)\\s+(?:era|eras|years?|decades?|time)\\b|\\bdon'?t\\s+care\\s+(?:about\\s+)?(?:the\\s+)?(?:era|year|decade)")) {
        if (q.yearFrom || q.yearTo) [said addObject:@"any era"];
        q.yearFrom = 0; q.yearTo = 0;
    } else {
        YTMUVibeQuery *era = [YTMUVibeQuery defaultQuery];
        if (ApplyEra(era, rest) && (era.yearFrom != q.yearFrom || era.yearTo != q.yearTo)) {
            q.yearFrom = era.yearFrom; q.yearTo = era.yearTo;
            [said addObject:EraText(q)];
        }
    }

    // Length. "Add two songs my mum would like" isn't one.
    BOOL adding = Matches(t, @"^\\s*(?:(?:please|now|also|then|ok(?:ay)?|can\\s+(?:you|we)|could\\s+you|just|and)\\s+)*(?:add|put|throw|slip|sneak|squeeze|include|insert|sprinkle|mix)\\s+(?:in\\s+)?(?:\\d|an?\\b|one|two|three|four|five|six|seven|eight|nine|ten|some|more|songs?|in)");
    {
        NSInteger after = adding ? 0 : LengthAfter(t, titles.count);
        NSInteger n = adding || after ? 0 : CountIn(t), minutes = n || after ? 0 : [YTMURequestParts minutesIn:t];
        if (after && q.minutes > 0) { // a list with a length in minutes keeps one
            minutes = MAX((NSInteger)10, (NSInteger)llround((double)q.minutes * after / titles.count));
        } else if (after) n = after;
        if (!n) n = minutes ? CountFor(minutes) : RefineCountIn(t);
        if (n) q.minutes = minutes;
        if (n && q.everything) { q.everything = NO; q.countSaid = !minutes; }
        if (minutes) { q.count = n; [said addObject:[NSString stringWithFormat:@"%ld minutes", (long)minutes]]; }
        else if (n && n != (NSInteger)q.count) { q.count = n; [said addObject:[NSString stringWithFormat:@"%ld songs", (long)n]]; }
        else if (!n && Matches(t, @"longer|more\\s+songs|add\\s+more|extend")) { q.count = MIN(YTMUMostSongs, q.count + 10); [said addObject:@"longer"]; }
        else if (!n && Matches(t, @"shorter|fewer\\s+songs|less\\s+songs|trim\\s+it")) { q.count = MAX(5, (NSInteger)q.count - 10); [said addObject:@"shorter"]; }
    }

    // Vocals, tempo, clean, arc.
    NSString *was = q.vocals;
    if (ApplyVocals(q, rest) && ![was isEqualToString:q.vocals]) [said addObject:SingingText(q.vocals)];
    if (Matches(rest, @"\\d{2,3}\\s*bpm") && ApplyTempo(q, rest)) [said addObject:@"tempo"];
    if (q.allowExplicit && ApplyClean(q, t)) [said addObject:@"clean"];
    if (!q.allowExplicit && Matches(t, @"explicit\\s+(?:is\\s+)?(?:fine|ok|okay|allowed)|allow\\s+explicit|with\\s+swearing")) { q.allowExplicit = YES; [said addObject:@"explicit allowed"]; }
    NSString *arc = q.arc;
    if (ApplyArc(q, rest) && ![arc isEqualToString:q.arc]) [said addObject:@"new flow"];

    RefineSources(q, t, said);

    r.understood = said.count > 0;
    // Words no rule knows ("make it feel like a hookah lounge"): how they feel. Never toward something
    // they asked to take out.
    if (!r.understood && lean && !adding && !OthersTaste(t) && !NoFeeling(text, titles) && !Matches(t, @"\\b(?:remove|delete|drop|cut|take\\s+out|get\\s+rid|exclude|ban|block|no|not|without|nothing|avoid|except|skip|less|fewer|minus|never|hate|don'?t|dont|stop|swap|replace|move|undo)\\b")) {
        YTMUVibeQuery *felt = [YTMUVibeQuery defaultQuery];
        BOOL rule = ReadFeelings(felt, t), model = !rule && ReadUnknownFeeling(felt, t);
        if (rule || model) {
            NSString *typed = [YTMUArtistNames text:text withNames:names];
            if (felt.energy >= 0) { q.energy = felt.energy; q.minTempo = felt.minTempo; q.maxTempo = felt.maxTempo; q.maxEnergy = felt.maxEnergy; }
            if (felt.valence >= 0) { q.valence = felt.valence; q.minValence = felt.minValence; }
            q.moods = felt.moods;
            q.vibeText = Squash([NSString stringWithFormat:@"%@ %@", [felt.moods componentsJoinedByString:@" "], typed]);
            [said addObject:[NSString stringWithFormat:@"more %@", felt.moods.firstObject ?: Trim(typed)]];
            r.understood = YES;
        }
    }

    r.query = q;
    r.queryChanged = ![[q dictionaryValue] isEqualToDictionary:before];
    r.explanation = r.understood ? [said componentsJoinedByString:@", "] : OthersTaste(t) ? @"I can't know what they'd like. Say how it should sound: “add 2 soft oldies”." : @"I couldn't tell what to change. Try “calmer”, “swap the slow ones” or “put this one first”.";
    return r;
}

#pragma mark - AI (optional: Gemini or Claude)

static NSDictionary *QuerySchema(void) {
    NSDictionary *str = @{@"type": @"string"}, *num = @{@"type": @"number"}, *intg = @{@"type": @"integer"};
    NSDictionary *strs = @{@"type": @"array", @"items": str}, *yes = @{@"type": @"boolean"};
    NSDictionary *popularity = @{@"type": @"string", @"enum": @[@"any", @"hits", @"hidden"]};
    NSDictionary *vocals = @{@"type": @"string", @"enum": @[@"any", @"female", @"male", @"instrumental", @"beat", @"sung"]};
    NSDictionary *part = @{@"text": str, @"share": num, @"minutes": intg, @"energy": num, @"valence": num, @"genres": strs, @"styles": strs, @"artists": strs, @"languages": strs,
                           @"vocals": vocals, @"year_from": intg, @"year_to": intg, @"popularity": popularity, @"new": yes, @"known": yes};
    NSDictionary *parts = @{@"type": @"array", @"items": @{@"type": @"object", @"properties": part, @"required": part.allKeys, @"additionalProperties": @NO}};
    NSDictionary *props = @{@"vibe_text": str, @"moods": strs, @"energy": num, @"valence": num, @"min_valence": num, @"max_energy": num,
                            @"min_tempo": num, @"max_tempo": num, @"genres": strs, @"exclude_genres": strs, @"exclude_terms": strs,
                            @"artists": strs, @"exclude_artists": strs, @"languages": strs, @"exclude_languages": strs,
                            @"vocals": vocals,
                            @"year_from": intg, @"year_to": intg, @"allow_explicit": @{@"type": @"boolean"}, @"count": intg,
                            @"arc": @{@"type": @"string", @"enum": @[@"steady", @"build", @"peak", @"winddown", @"waves"]},
                            @"seeds": strs, @"similar_artists": strs, @"favorites": yes,
                            @"styles": strs, @"minutes": intg, @"per_artist": intg, @"popularity": popularity, @"themes": strs, @"forgotten": yes,
                            @"versions": strs, @"only_that": yes, @"max_seconds": intg, @"min_seconds": intg, @"start_known": yes, @"everything": yes, @"shares": parts, @"stages": parts};
    return @{@"type": @"object", @"properties": props, @"required": props.allKeys, @"additionalProperties": @NO};
}

// Changes to particular songs of a list, as the AI gives them.
static NSDictionary *EditsSchema(void) {
    NSDictionary *like = [QuerySchema()[@"properties"][@"shares"][@"items"] copy], *intg = @{@"type": @"integer"}, *str = @{@"type": @"string"};
    NSDictionary *props = @{@"action": @{@"type": @"string", @"enum": @[@"swap", @"remove", @"move", @"together", @"order", @"add", @"lock", @"unlock"]},
                            @"positions": @{@"type": @"array", @"items": intg}, @"like": like, @"song": str, @"count": intg, @"to": intg, @"after": intg,
                            @"order": @{@"type": @"string", @"enum": @[@"none", @"shuffle", @"reverse", @"flow", @"artist", @"slow", @"fast", @"calm", @"wild", @"sad", @"happy", @"old", @"new", @"title", @"long", @"short", @"known", @"hidden"]}};
    return @{@"type": @"array", @"items": @{@"type": @"object", @"properties": props, @"required": props.allKeys, @"additionalProperties": @NO}};
}

static NSString *const kInterpretPrompt =
    @"You turn a music request into search parameters for a playlist engine. You never name songs: the engine picks real "
    @"tracks with your parameters. Follow the request literally and don't add wishes the user didn't express. Fill every field:\n"
    @"- count: exactly the number of songs asked for (\"10 songs\" is 10, \"a dozen\" is 12, about 16 per hour of music). 25 only when no number or length is given.\n"
    @"- artists: only when the user wants songs by particular artists (\"10 Juice WRLD songs\", \"only Drake\", \"songs by Adele\"), their names; "
    @"otherwise empty. Never list artists the user wants left out or only names as a reference for the sound.\n"
    @"- exclude_artists: artists to leave out (\"no Juice WRLD\", \"remove all Drake songs\").\n"
    @"- seeds: songs or artists named as a reference for the sound (\"songs like X\", \"similar to Y by Z\"), written \"Title by Artist\" or just the artist; otherwise empty.\n"
    @"- similar_artists: if there are seeds, up to 15 real artists that sound like them (not the seed artists themselves); otherwise empty.\n"
    @"- vibe_text: a short description of the sound and feeling to match (leave out anything ruled out).\n"
    @"- moods: 1-4 mood words.\n"
    @"- energy, valence (happiness): 0 to 1, or -1 if the request says nothing about it. min_valence / max_energy: floors and ceilings "
    @"from phrases like \"nothing too sad\" (min_valence 0.4) or \"nothing too intense\" (max_energy 0.65); -1 if none.\n"
    @"- min_tempo, max_tempo: BPM, 0 unless asked for.\n"
    @"- genres (wanted), exclude_genres: lowercase common genre names such as indie, pop, rap, rock, edm, r&b, jazz, lofi, classical, bollywood, k-pop. "
    @"\"Classical\" next to a decade or a language (\"classical english songs from the 2000s\") means classic, well-known songs, not the classical "
    @"genre: use classical only for orchestral, piano or composer music.\n"
    @"- exclude_terms: other words to keep out of titles (remix, live, cover).\n"
    @"- languages, exclude_languages: ISO 639-1 codes of the lyrics' language when the request names one (\"english songs\" is [\"en\"]); otherwise empty.\n"
    @"- year_from, year_to: release years when the request names an era (\"2000s\" is 2000 to 2009, \"from 2005\" is 2005 to 2005, "
    @"\"90s and 2000s\" is 1990 to 2009, \"since 2015\" is 2015 to 0); 0 when it names none.\n"
    @"- vocals: female, male, instrumental (no singing at all), beat (mostly beat, few words) or sung (songs to sing along to) only when the request says so; otherwise any.\n"
    @"- allow_explicit: false only if asked for clean music.\n"
    @"- arc: steady, build, peak (slow start, peak, cool down), winddown or waves (up and down a few times).\n"
    @"- favorites: true when the user wants their own favourite or most played songs, however they say it (\"my top songs\", "
    @"\"my favs\", \"what I play most\", \"my bangers\", \"stuff I keep coming back to\"); the app ranks those by how much they listen. "
    @"False for the best or top songs of a genre, an era or the charts (\"top 10 hits of 2012\").\n"
    @"- genres: a broad word stands for all that goes with it, so nobody has to list the kinds: \"techno\" is techno, house and trance; \"rock and stuff\" also alternative and punk. "
    @"A narrow one (\"deep house\", \"only techno\") stays that.\n"
    @"- styles: narrower than a genre, lowercase, when the request names one: soft rock, deep house, boom bap, death metal; put its genre in genres too.\n"
    @"- everything: true only when they want every single one of their own songs that fits, with no number (\"all my tamil songs\", \"my whole techno collection\").\n"
    @"- minutes: the length when one is given (\"45 min\" is 45, \"2 hours\" is 120); otherwise 0.\n"
    @"- shares: parts mixed side by side (\"half tamil half english\", \"mostly rap with a little r&b\"): two or more, each with its share (all adding up "
    @"to 1), text (the words for it) and only what sets it apart; every other field any, empty, 0 for years and -1 for energy and valence. new: songs new to "
    @"the user; known: songs they know. Empty when it isn't a mix of parts.\n"
    @"- stages: parts one after the other (\"start slow, go crazy in the middle, then cool down\"), in order, written the same way; minutes if given for one. "
    @"Empty when it's the same throughout.\n"
    @"- per_artist: the most songs by one artist (\"one song per artist\" is 1); otherwise 0.\n"
    @"- popularity: hits for famous songs everyone knows, hidden for little-known ones, deep cuts and hidden gems; otherwise any.\n"
    @"- themes: what the words of the songs should be about (\"songs about rain\" is [\"rain\"]), not how they feel; otherwise empty.\n"
    @"- forgotten: true for songs of theirs they haven't played in a long time.\n"
    @"- versions: only when they want just such recordings: remix, live, cover, acoustic, unplugged, piano, orchestral, lofi, a cappella, demo, sped up, slowed, nightcore; otherwise empty.\n"
    @"- max_seconds, min_seconds: how long each single song may be (\"no endless tracks, 6 minutes tops\" is 360), not the whole playlist; otherwise 0.\n"
    @"- start_known: true when the first song should be one they already know or love; that isn't a stage.\n"
    @"- only_that: true when they stress that nothing else may be in it (\"only the slow ones\", \"nothing but sad songs\").\n"
    @"Never guess a language, era, artist or vocal type the request doesn't mention.";

static NSString *JSONText(id obj) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj ?: @{} options:0 error:nil];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
}

// The AI's parameters as the engine knows them: styles and kinds of recordings by our names, the rest left out.
static YTMUVibeQuery *AIQuery(NSDictionary *d) {
    YTMUVibeQuery *q = [YTMUVibeQuery queryWithDictionary:d];
    q.count = MIN(YTMUMostSongs, q.count);
    NSArray *(^known)(NSArray *, NSArray **) = ^(NSArray *names, NSArray **genres) {
        NSArray *styles = @[];
        for (NSString *n in names) for (YTMUStyle *s in [YTMUVocabulary stylesAskedIn:[NSString stringWithFormat:@" %@ ", n] rest:NULL]) {
            styles = Add(styles, s.name);
            *genres = Add(*genres, s.genre);
        }
        return styles;
    };
    NSArray *genres = q.genres;
    q.styles = known(q.styles, &genres);
    q.genres = genres;
    for (NSString *key in @[@"shares", @"stages"]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSDictionary *p in [q valueForKey:key]) {
            NSMutableDictionary *m = [p mutableCopy];
            NSArray *of = p[@"genres"] ?: @[], *styles = known(p[@"styles"], &of);
            m[@"styles"] = styles.count ? styles : nil;
            m[@"genres"] = of.count ? of : nil;
            [parts addObject:m];
        }
        [q setValue:parts forKey:key];
    }
    NSArray *kinds = @[@"remix", @"live", @"cover", @"acoustic", @"unplugged", @"piano", @"orchestral", @"lofi", @"a cappella", @"demo", @"sped up", @"slowed", @"nightcore"], *versions = @[];
    for (NSString *v in q.versions) if ([kinds containsObject:v]) versions = Add(versions, v);
    q.versions = versions;
    return q;
}

// What the AI's answer to a change leaves empty stays as it was, unless the change is about just that.
static void KeepUnsaid(YTMUVibeQuery *q, YTMUVibeQuery *was, YTMUVibeQuery *rules, NSString *t) {
    NSDictionary *about = @{
        @"shares": @"\\b(?:half|mix|split|percent|quarter|third|mostly|mainly|only|just|all|everything|no more|without)\\b|%",
        @"stages": @"\\b(?:start|begin|end|finish|build|steady|flow|order|middle|same|throughout|shape)",
        @"perArtist": @"\\b(?:artist|singer|band|per|each)", @"popularity": @"\\b(?:hits?|popular|known|famous|big|gems?|underrated|obscure|deep|any)\\b",
        @"themes": @"\\b(?:about|themes?|lyrics|topic)\\b", @"forgotten": @"\\b(?:forgot|while|ages|recent|new|played)",
        @"versions": @"\\b(?:versions?|remix|live|covers?|acoustic|original|normal|regular|sped|slowed|recordings?)", @"onlyThat": @"\\b(?:only|just|strict|some|also|too|others?|mix)\\b",
        @"maxSeconds": @"\\b(?:minutes?|mins?|long\\w*|short\\w*|length)\\b", @"minSeconds": @"\\b(?:minutes?|mins?|long\\w*|short\\w*|length)\\b",
        @"startKnown": @"\\b(?:start|open|begin|first)", @"styles": @"\\b\\B"};
    for (NSString *key in about) {
        id before = [was valueForKey:key], ruled = [rules valueForKey:key], now = [q valueForKey:key];
        if (![ruled ?: @0 isEqual:before ?: @0]) { [q setValue:ruled forKey:key]; continue; }
        BOOL empty = [now isKindOfClass:[NSNumber class]] ? ![now boolValue] : ![now respondsToSelector:@selector(count)] ? ![(NSString *)now length] : ![(NSArray *)now count];
        if (empty && !Matches(t, about[key])) [q setValue:before forKey:key];
    }
    // Styles go with their genre: "jazz instead" leaves deep house behind.
    if (![[NSSet setWithArray:q.genres ?: @[]] isEqual:[NSSet setWithArray:was.genres ?: @[]]] && [rules.styles ?: @[] isEqual:was.styles ?: @[]]) {
        NSMutableArray *styles = [NSMutableArray array];
        for (NSString *n in q.styles) if ([q.genres containsObject:[YTMUVocabulary styleNamed:n].genre ?: @""]) [styles addObject:n];
        q.styles = styles;
    }
    q.minutes = rules.minutes;
    q.newAsked = rules.newAsked;
    q.typed = rules.typed;
}

// The AI reads loose wording; what the user spelled out comes from the rules.
static YTMUVibeQuery *MergeInterpretation(YTMUVibeQuery *ai, YTMUVibeQuery *local, NSString *t, NSUInteger picked) {
    YTMUVibeQuery *q = [ai copy];
    q.prompt = local.prompt;
    q.excludeArtists = UnionNames(ai.excludeArtists, local.excludeArtists);
    q.excludeTerms = Union(ai.excludeTerms, local.excludeTerms);
    q.excludeGenres = Union(ai.excludeGenres, local.excludeGenres);
    q.excludeLanguages = Union(local.excludeLanguages, HasLanguageCue(t) ? ai.excludeLanguages : @[]);
    q.seeds = ai.seeds.count ? ai.seeds : local.seeds;
    q.favorites = ai.favorites || local.favorites;
    // Seeds are references for the sound, not artists the songs must be by.
    NSArray *artists = @[];
    for (NSString *a in UnionNames(local.artists, ai.artists)) {
        if (IsExcluded(q, a)) continue;
        BOOL seedOnly = NO;
        for (NSString *s in q.seeds) if ([NormName(s) isEqualToString:NormName(a)]) seedOnly = YES;
        if (!seedOnly || [local.artists containsObject:a]) artists = AddName(artists, a);
    }
    q.artists = artists;

    // How long, in which parts: what the rules found, or else what the AI did.
    NSInteger n = CountIn(t);
    BOOL counted = n || local.minutes || local.count != 25;
    q.countSaid = local.countSaid || (!counted && HasCountCue(t));
    q.count = counted ? local.count : HasCountCue(t) ? ai.count : 25;
    q.minutes = counted ? local.minutes : HasCountCue(t) ? ai.minutes : 0;
    q.everything = !q.countSaid && !q.minutes && (local.everything || (ai.everything && Matches(t, @"\\b(?:all|every|everything|whole|entire|complete|full)\\b")));
    if (local.shares.count) q.shares = local.shares;
    if (local.stages.count) q.stages = local.stages;
    if (local.perArtist) q.perArtist = local.perArtist;
    if (local.maxSeconds || local.minSeconds || !Matches(t, @"\\b(?:minutes?|mins?|seconds?|long\\w*|short\\w*|endless|length)\\b")) { q.maxSeconds = local.maxSeconds; q.minSeconds = local.minSeconds; }
    q.startKnown = local.startKnown || (ai.startKnown && Matches(t, @"\\b(?:start|open|begin|first|kick)"));
    q.typed = local.typed;
    if (local.popularity.length) q.popularity = local.popularity;
    if (local.versions.count) q.versions = local.versions;
    q.onlyThat = ai.onlyThat || local.onlyThat;
    if (q.energy < 0) q.energy = local.energy;
    if (q.valence < 0) q.valence = local.valence;
    q.themes = local.themes.count ? local.themes : ai.themes;
    q.forgotten = ai.forgotten || local.forgotten;
    if (local.yearFrom || local.yearTo) { q.yearFrom = local.yearFrom; q.yearTo = local.yearTo; }
    else if (!HasEraCue(t)) { q.yearFrom = 0; q.yearTo = 0; }
    if (local.languages.count) q.languages = local.languages;
    else if (!HasLanguageCue(t)) q.languages = @[];
    if (![local.vocals isEqualToString:@"any"]) q.vocals = local.vocals;
    else if (!HasVocalCue(t)) q.vocals = @"any";
    if (local.minTempo > 0 || local.maxTempo > 0) { q.minTempo = local.minTempo; q.maxTempo = local.maxTempo; }
    if (local.minValence >= 0 && q.minValence < 0) q.minValence = local.minValence;
    if (local.maxEnergy >= 0 && q.maxEnergy < 0) q.maxEnergy = local.maxEnergy;
    q.allowExplicit = ai.allowExplicit && local.allowExplicit;
    if (![local.arc isEqualToString:@"steady"]) q.arc = local.arc;
    q.genres = Union(ai.genres, local.genres);
    q.styles = Union(ai.styles, local.styles);
    if (MeansClassic(q, t)) {
        q.genres = Remove(q.genres, @"classical");
        q.energy = local.energy; q.valence = local.valence; q.maxEnergy = local.maxEnergy;
        q.minTempo = local.minTempo; q.maxTempo = local.maxTempo;
        q.vibeText = ClassicVibe(q.vibeText);
        if (![q.moods containsObject:@"classic"]) q.moods = [@[@"classic"] arrayByAddingObjectsFromArray:q.moods ?: @[]];
    }
    for (NSString *g in q.excludeGenres) q.genres = Remove(q.genres, g);
    for (NSString *l in q.excludeLanguages) q.languages = Remove(q.languages, l);
    if (!q.vibeText.length) q.vibeText = local.vibeText;
    ResolveSources(q, picked, [NSString stringWithFormat:@" %@ ", local.prompt.lowercaseString]);
    return q;
}

// The AI's answer, or nil when it doesn't come in time. The rules' reading is
// used then, so a slow connection never holds a playlist up for long.
static NSDictionary *AskAI(NSString *system, NSString *user, NSDictionary *schema, double seconds) {
    __block NSDictionary *out = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        out = [YTMUAIClient jsonWithSystem:system user:user schema:schema effort:@"low" error:nil];
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) != 0) return nil;
    return out;
}

+ (YTMUVibeQuery *)interpret:(NSString *)prompt sources:(NSUInteger)sources usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    YTMUVibeQuery *local = [self localInterpret:prompt sources:sources];
    if (![YTMUAIClient isConfigured]) return local;
    NSString *user = [NSString stringWithFormat:@"<request>%@</request>", prompt ?: @""];
    NSDictionary *out = AskAI(kInterpretPrompt, user, QuerySchema(), 15);
    if (![out isKindOfClass:[NSDictionary class]]) return local;
    NSMutableDictionary *d = [out mutableCopy];
    d[@"prompt"] = prompt ?: @"";
    [d removeObjectForKey:@"sources"];
    [d removeObjectForKey:@"discovery"];
    if (usedAI) *usedAI = YES;
    NSDictionary *names = nil;
    NSString *text = [YTMUArtistNames standIns:Tidy(Settled(prompt)) names:&names], *withoutSeeds = text;
    ExtractSeeds(text, names, &withoutSeeds);
    NSString *t = [NSString stringWithFormat:@" %@ ", [YTMURequestParts digitized:withoutSeeds].lowercaseString];
    return MergeInterpretation(AIQuery(d), local, t, sources);
}

// The AI's changes to particular songs, only those that make sense for this list.
static NSArray<YTMUListEdit *> *EditsFromAI(id list, NSArray<NSString *> *titles, NSInteger here) {
    if (![list isKindOfClass:[NSArray class]]) return @[];
    NSArray<NSString *> *acts = @[@"swap", @"remove", @"move", @"together", @"order", @"add", @"lock", @"unlock"];
    const YTMUEditAct kinds[] = {YTMUEditSwap, YTMUEditRemove, YTMUEditMove, YTMUEditGather, YTMUEditOrder, YTMUEditAdd, YTMUEditLock, YTMUEditUnlock};
    NSArray<NSString *> *orders = @[@"shuffle", @"reverse", @"flow", @"artist", @"slow", @"fast", @"calm", @"wild", @"sad", @"happy", @"old", @"new", @"title", @"long", @"short", @"known", @"hidden"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in list) {
        if (![d isKindOfClass:[NSDictionary class]] || ![d[@"action"] isKindOfClass:[NSString class]]) continue;
        NSUInteger k = [acts indexOfObject:d[@"action"]];
        if (k == NSNotFound) continue;
        YTMUListEdit *e = [YTMUListEdit new];
        e.act = kinds[k];
        NSInteger (^number)(NSString *) = ^NSInteger(NSString *key) { return [d[key] isKindOfClass:[NSNumber class]] ? [d[key] integerValue] : 0; };
        NSMutableIndexSet *places = [NSMutableIndexSet indexSet];
        if ([d[@"positions"] isKindOfClass:[NSArray class]]) for (id n in d[@"positions"])
            if ([n isKindOfClass:[NSNumber class]] && [n integerValue] >= 1 && [n integerValue] <= (NSInteger)titles.count) [places addIndex:[n unsignedIntegerValue] - 1];
        if (e.act == YTMUEditOrder) {
            if (![d[@"order"] isKindOfClass:[NSString class]] || ![orders containsObject:d[@"order"]]) continue;
            e.order = d[@"order"];
        } else if (e.act != YTMUEditAdd) {
            if (!places.count) continue;
            e.songs = [YTMUSongPick new];
            e.songs.places = places;
        }
        if (e.act == YTMUEditSwap || e.act == YTMUEditAdd) {
            NSString *song = [d[@"song"] isKindOfClass:[NSString class]] ? Trim(d[@"song"]) : @"";
            if (song.length) e.named = song;
            else if ([d[@"like"] isKindOfClass:[NSDictionary class]]) {
                // As a part of a request: only known settings that say something.
                NSMutableDictionary *like = [d[@"like"] mutableCopy];
                like[@"share"] = @1;
                NSDictionary *part = [YTMUVibeQuery queryWithDictionary:@{@"shares": @[like, @{@"share": @1, @"text": @"x"}]}].shares.firstObject;
                NSMutableDictionary *with = [part mutableCopy];
                [with removeObjectsForKeys:@[@"share", @"minutes"]];
                if (with.count > (with[@"text"] ? 1u : 0u)) e.with = with;
            }
            e.count = MAX(1, MIN(50, number(@"count")));
        }
        NSInteger to = number(@"to"), after = number(@"after");
        if (to > 0) e.to = to >= (NSInteger)titles.count ? YTMUEditEnd : to - 1;
        else if (to < 0) e.to = YTMUEditEnd;
        else if (after >= 1 && after <= (NSInteger)titles.count) { e.beside = [YTMUSongPick new]; e.beside.places = [NSIndexSet indexSetWithIndex:(NSUInteger)after - 1]; }
        if (e.act == YTMUEditMove && e.to == YTMUEditAnywhere && !e.beside) continue;
        [out addObject:e];
    }
    return out;
}

+ (YTMURefinement *)refine:(YTMUVibeQuery *)query with:(NSString *)text currentTitles:(NSArray<NSString *> *)titles
                     facts:(NSArray<NSString *> *)facts here:(NSInteger)here last:(NSIndexSet *)last usedAI:(BOOL *)usedAI {
    if (usedAI) *usedAI = NO;
    YTMURefinement *local = [self localRefine:query with:text currentTitles:titles here:here last:last];
    // Said exactly, all of it: nothing to ask.
    if (![YTMUAIClient isConfigured] || (local.edits.count && !local.notRead.length && !local.queryChanged && !local.guessed)) return local;
    NSArray<YTMUListEdit *> *done = local.guessed ? @[] : local.edits ?: @[];

    NSMutableString *list = [NSMutableString string];
    [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        [list appendFormat:@"%lu. %@", (unsigned long)i + 1, title];
        if (i < facts.count && facts[i].length) [list appendFormat:@" (%@)", facts[i]];
        [list appendString:@"\n"];
    }];
    NSMutableDictionary *current = [[query dictionaryValue] mutableCopy];
    [current removeObjectsForKeys:@[@"prompt", @"sources", @"discovery"]];
    NSMutableString *user = [NSMutableString stringWithFormat:@"<current_parameters>%@</current_parameters>\n<current_playlist>\n%@</current_playlist>\n", JSONText(current), list];
    if (here >= 0) [user appendFormat:@"<playing>%ld</playing>\n", (long)here + 1];
    if (last.count) {
        NSMutableArray *numbers = [NSMutableArray array];
        [last enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [numbers addObject:@(i + 1)]; }];
        [user appendFormat:@"<last_changed>%@</last_changed>\n", [numbers componentsJoinedByString:@", "]];
    }
    if (done.count) [user appendString:@"<note>What the message says about particular songs is done already. Return no edits for it.</note>\n"];
    [user appendFormat:@"<change>%@</change>", done.count && local.notRead.length ? local.notRead : text ?: @""];
    NSDictionary *schema = @{@"type": @"object",
                             @"properties": @{@"parameters": QuerySchema(), @"edits": EditsSchema(), @"explanation": @{@"type": @"string"}},
                             @"required": @[@"parameters", @"edits", @"explanation"],
                             @"additionalProperties": @NO};
    NSString *system = [kInterpretPrompt stringByAppendingString:
        @"\n\nNow the user is changing an existing playlist. Decide first whether they mean the whole playlist or particular songs.\n"
        @"The whole playlist (\"calmer\", \"no rap\", \"make it 90s\", \"10 songs\"): return the full parameters with only what the change asks for "
        @"changed. Keep everything else exactly as in current_parameters, the count included unless they ask for more, fewer or a number. "
        @"\"No more X\" or \"no X\" puts X in exclude_artists and takes X out of artists and seeds.\n"
        @"Particular songs (\"swap the ones that sound like a funeral\", \"put something softer before the last song\", \"add two songs my mum would like\"): "
        @"leave the parameters exactly as they are and return edits, one for each thing asked. Choose the songs from current_playlist by what they are and the facts in brackets:\n"
        @"- action: swap (others in their place), remove, move, together (next to each other), order (the whole list), add, lock, unlock.\n"
        @"- positions: the 1-based numbers of the songs meant. Empty for add and order.\n"
        @"- like: for swap and add, what the new songs should be like, only the settings the change asks for; -1, 0, \"any\" or empty for the rest.\n"
        @"- song: for swap and add, \"Title by Artist\" when one particular song is asked for, else empty.\n"
        @"- count: for add, how many songs; else 0.\n"
        @"- to: for move and add, the 1-based place it goes to, -1 for the end, 0 when not said. after: the number of the song it goes after, else 0.\n"
        @"- order: for order, what comes first or how: shuffle, reverse, flow (best for mixing), artist, slow, fast, calm, wild, sad, happy, old, new, title, long, short, known, hidden; else \"none\".\n"
        @"playing is the number of the song they hear now: \"this one\". last_changed: the songs their message before was about: \"it\", \"that one\", \"those\". Never name songs to add on your own. explanation: a few words on what changed."];
    NSDictionary *out = AskAI(system, user, schema, 15);
    if (![out isKindOfClass:[NSDictionary class]] || ![out[@"parameters"] isKindOfClass:[NSDictionary class]]) return local;

    NSMutableDictionary *d = [out[@"parameters"] mutableCopy];
    d[@"prompt"] = query.prompt ?: @"";
    YTMUVibeQuery *ai = AIQuery(d), *lq = local.query, *q = [ai copy];
    NSString *t = [NSString stringWithFormat:@" %@ ", (text ?: @"").lowercaseString];
    q.prompt = query.prompt;
    // Count, sources and anything the rules caught come from the rules.
    q.count = lq.count;
    q.sources = lq.sources; q.discovery = lq.discovery;
    q.favorites = ai.favorites || lq.favorites;
    q.excludeArtists = UnionNames(ai.excludeArtists, lq.excludeArtists);
    q.excludeTerms = Union(ai.excludeTerms, lq.excludeTerms);
    q.excludeGenres = Union(ai.excludeGenres, lq.excludeGenres);
    q.excludeLanguages = Union(lq.excludeLanguages, HasLanguageCue(t) ? ai.excludeLanguages : @[]);
    q.similarArtists = UnionNames(ai.similarArtists, lq.similarArtists);
    BOOL rulesChangedArtists = ![[lq.artists valueForKey:@"lowercaseString"] isEqualToArray:[query.artists valueForKey:@"lowercaseString"]];
    NSArray *artists = @[];
    for (NSString *a in rulesChangedArtists ? lq.artists : ai.artists) if (!IsExcluded(q, a)) artists = AddName(artists, a);
    q.artists = artists;
    for (NSString *a in q.excludeArtists) q.seeds = RemoveName(q.seeds, a);
    if (![lq.languages isEqualToArray:query.languages] || !HasLanguageCue(t)) q.languages = lq.languages;
    if (lq.yearFrom != query.yearFrom || lq.yearTo != query.yearTo || !HasEraCue(t)) { q.yearFrom = lq.yearFrom; q.yearTo = lq.yearTo; }
    if (![lq.vocals isEqualToString:query.vocals] || !HasVocalCue(t)) q.vocals = lq.vocals;
    if (lq.allowExplicit != query.allowExplicit || !Matches(t, @"explicit|clean|swear|curs|kids|family")) q.allowExplicit = lq.allowExplicit;
    for (NSString *g in q.excludeGenres) q.genres = Remove(q.genres, g);
    for (NSString *l in q.excludeLanguages) q.languages = Remove(q.languages, l);
    KeepUnsaid(q, query, lq, t);

    YTMURefinement *r = [YTMURefinement new];
    r.query = q;
    r.here = here;
    r.edits = [done arrayByAddingObjectsFromArray:EditsFromAI(out[@"edits"], titles, here)];
    if (!r.edits.count) r.edits = local.edits;
    r.queryChanged = ![[q dictionaryValue] isEqualToDictionary:[query dictionaryValue]];
    NSString *why = [out[@"explanation"] isKindOfClass:[NSString class]] ? Trim(out[@"explanation"]) : @"";
    r.explanation = why.length ? why : local.understood ? local.explanation : @"updated";
    r.understood = YES;
    if (usedAI) *usedAI = YES;
    return r;
}

@end
