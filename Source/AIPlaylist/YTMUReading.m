#import "YTMUReading.h"
#import "YTMUAIClient.h"
#import "YTMUTextMatching.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

@implementation YTMUReading

// What a query asks for, without the words it came from.
static NSDictionary *Asks(YTMUVibeQuery *q) {
    NSMutableDictionary *d = [[q dictionaryValue] mutableCopy];
    [d removeObjectsForKeys:@[@"prompt", @"vibe_text", @"typed"]];
    return d;
}

static YTMUVibeQuery *Read(NSString *text) {
    YTMUVibeQuery *q = [YTMUVibeInterpreter localInterpret:text sources:YTMULibrarySourceBoth];
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    return q;
}

// Words that hold a request together say nothing by themselves, nor do numbers (25 is what it makes anyway).
static NSString *const kSmall =
    @"^(?:\\p{N}+|a|an|the|and|or|but|so|to|of|in|on|at|by|with|for|from|as|is|are|it|its|it's|that|that's|this|these|those|which|some|any|all|only|just|no|not|nothing|really|very|super|more|most|lots?|bit|"
    @"i|i'm|i'd|i'll|i've|me|my|we|us|our|you|your|be|am|want|need|like|love|get|got|give|make|making|create|build|play|playing|put|listen|hear|let's|lets|can|could|would|please|hey|ok|okay|yo|thanks|"
    @"songs?|music|playlists?|mix|tracks?|tunes?|good|great|nice|something|anything|stuff|things?|kind|sort|type|when|while|where|there|too|per|each|one|hours?|minutes?|mins?|long)$";

// Whether a word says something by itself. The language model has a guess for any word at all: that isn't it.
static BOOL Says(NSString *word, NSDictionary *none) {
    YTMUVibeQuery *q = Read(word);
    if ([q.moods containsObject:word.lowercaseString]) {
        BOOL known = NO;
        for (YTMUFeelingWord *f in YTMUVocabulary.feelings) known = known || Matches(word, f.pattern);
        if (!known) return NO;
    }
    return ![Asks(q) isEqual:none];
}

// The words that change nothing when they're left out, and say nothing by themselves.
static NSString *Missed(NSString *text) {
    NSArray<NSTextCheckingResult *> *words = AllMatches(@"[\\p{L}\\p{M}\\p{N}][\\p{L}\\p{M}\\p{N}'’&-]*", text);
    if (!words.count || words.count > 60) return nil;
    YTMUVibeQuery *read = Read(text);
    NSDictionary *whole = Asks(read), *none = Asks(Read(@""));
    NSString *names = [[[read.artists ?: @[] arrayByAddingObjectsFromArray:read.seeds ?: @[]] arrayByAddingObjectsFromArray:read.excludeArtists ?: @[]] componentsJoinedByString:@" | "];
    NSMutableArray<NSString *> *runs = [NSMutableArray array];
    NSUInteger from = NSNotFound, to = 0, lead = NSNotFound; // the run, and the small words just before it
    for (NSUInteger i = 0; i <= words.count; i++) {
        NSRange r = i < words.count ? words[i].range : NSMakeRange(text.length, 0);
        NSString *word = [text substringWithRange:r];
        NSUInteger before = i ? NSMaxRange(words[i - 1].range) : 0;
        BOOL joined = i && !Matches([text substringWithRange:NSMakeRange(before, r.location - before)], @"[,;.!?]"), small = Matches(word, kSmall);
        BOOL gone = NO;
        if (i < words.count && !small && !Matches(names, [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", Escaped(word)])) // half a name still finds the artist
            gone = [Asks(Read([text stringByReplacingCharactersInRange:r withString:@" "])) isEqual:whole] && !Says(word, none);
        if (from != NSNotFound && (!gone || !joined) && !(small && joined && i < words.count)) {
            [runs addObject:[text substringWithRange:NSMakeRange(from, to - from)]];
            from = NSNotFound;
        }
        if (gone) {
            if (from == NSNotFound) from = joined && lead != NSNotFound ? lead : r.location;
            to = NSMaxRange(r);
        }
        if (!small || !joined) lead = NSNotFound;
        if (lead == NSNotFound && Matches(word, @"^(?:for|in|at|on|with|about|when|while|to|during)$")) lead = r.location;
    }
    return runs.count ? [runs componentsJoinedByString:@"” and “"] : nil;
}

+ (NSArray<YTMUReading *> *)readingsOf:(NSString *)request rules:(YTMURules *)rules {
    NSString *said = Squash(request ?: @"");
    if (!said.length) return @[];
    NSString *meant = [rules meant:said] ?: said;
    NSMutableArray<YTMUPoint *> *own = [NSMutableArray array];
    for (YTMUOwnWord *w in rules.words)
        if (![meant isEqualToString:said] && Matches(said, [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", Escaped(w.word)]))
            [own addObject:[YTMUPoint kind:@"word" text:[NSString stringWithFormat:@"“%@”", w.word]]];

    YTMUReading *phone = [self new];
    phone->_name = @"Your phone";
    phone->_query = Read(meant);
    if (![meant isEqualToString:said]) phone->_query.typed = said;
    phone->_missed = Missed(meant);
    [rules.usual fill:phone->_query];
    phone->_points = [own arrayByAddingObjectsFromArray:[phone->_query points]];
    if (![YTMUAIClient isConfigured]) return @[phone];

    YTMUReading *ai = [self new];
    ai->_name = [YTMUAIClient modelName] ?: [YTMUAIClient providerName];
    ai->_byAI = YES;
    ai->_points = @[];
    BOOL used = NO;
    YTMUVibeQuery *q = [YTMUVibeInterpreter interpret:meant sources:YTMULibrarySourceBoth usedAI:&used];
    if (!used || !q) {
        ai->_problem = [YTMUAIClient whyNotWorking] ?: @"It didn't answer just now. Your phone does it alone when that happens.";
        return @[ai, phone];
    }
    [YTMUVibeInterpreter applyKnownArtistsTo:q];
    q.typed = phone->_query.typed;
    [rules.usual fill:q];
    ai->_query = q;
    ai->_points = [own arrayByAddingObjectsFromArray:[q points]];
    // Without a word more than the phone got, it missed the same ones.
    NSSet *got = [NSSet setWithArray:[[phone->_query points] valueForKey:@"text"]];
    if ([[NSSet setWithArray:[[q points] valueForKey:@"text"]] isSubsetOfSet:got]) ai->_missed = phone->_missed;
    return @[ai, phone];
}

@end
