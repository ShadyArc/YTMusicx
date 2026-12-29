#import "YTMUAsk.h"
#import "YTMUAccountPage.h"
#import "YTMUAIClient.h"
#import "YTMUArtistNames.h"
#import "YTMUCards.h"
#import "YTMUSongChecks.h"
#import "YTMUListening.h"
#import "YTMURequestParts.h"
#import "YTMURules.h"
#import "YTMUSongChanges.h"
#import "YTMUThemeColor.h"
#import "YTMUSongFixes.h"
#import "YTMUStart.h"
#import "YTMUTaste.h"
#import "YTMUTextMatching.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUVocabulary.h"

NSString *const YTMUAskTaste = @"taste", *const YTMUAskListening = @"listening", *const YTMUAskLibrary = @"library", *const YTMUAskAI = @"ai", *const YTMUAskSettings = @"settings";
NSString *const YTMUAskSongChanges = @"song changes", *const YTMUAskTopButton = @"top button", *const YTMUAskAnalysis = @"analysis", *const YTMUAskAutoAnalyze = @"auto analyze",
    *const YTMUAskOnTheBeat = @"on the beat", *const YTMUAskCutSilence = @"cut silence", *const YTMUAskCreateWhenDone = @"create when done",
    *const YTMUAskMixLength = @"mix length", *const YTMUAskColour = @"colour", *const YTMUAskTalkLanguage = @"talk language",
    *const YTMUAskBackup = @"backup", *const YTMUAskBringBack = @"bring back", *const YTMUAskSpace = @"space";

static const NSUInteger kMostSongs = 100; // with an answer

@interface YTMUAskDone ()
@property (nonatomic, copy, readwrite) NSString *text, *page;
@property (nonatomic, readwrite) BOOL undone;
@property (nonatomic, copy) void (^back)(void);
@end
@implementation YTMUAskDone
- (BOOL)canUndo { return self.back && !self.undone; }
- (void)undo {
    if (self.undone) return;
    self.undone = YES;
    if (self.back) self.back();
}
@end

@interface YTMUAskAnswer ()
@property (nonatomic, copy, readwrite) NSArray<YTMUAskDone *> *done;
@property (nonatomic, copy, readwrite) NSString *text, *title, *make, *open, *sure, *sureButton;
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *songs;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *notes, *artists;
@property (nonatomic, copy) YTMUAskDone *(^act)(void);
@end
@implementation YTMUAskAnswer

- (instancetype)init {
    if ((self = [super init])) { _done = @[]; _songs = @[]; _notes = @[]; _artists = @[]; }
    return self;
}

- (void)say:(NSString *)sentence {
    sentence = Squash(sentence ?: @"");
    if (sentence.length) self.text = self.text.length ? [NSString stringWithFormat:@"%@ %@", self.text, sentence] : sentence;
}

- (void)goAhead {
    YTMUAskDone *(^act)(void) = self.act;
    self.act = nil; self.sure = nil; self.sureButton = nil;
    YTMUAskDone *d = act ? act() : nil;
    if (d) self.done = [self.done arrayByAddingObject:d];
}

// The latest first: two changes of the same thing end where it was.
- (void)undoAll { for (YTMUAskDone *d in self.done.reverseObjectEnumerator) [d undo]; }

@end

// The time a question is about.
@interface YTMUAskTime : NSObject
@property (nonatomic) NSTimeInterval from, to; // 0 and DBL_MAX: ever
@property (nonatomic) NSInteger first, last;   // hours of the day, -1 all of it: from `first` until `last`
@property (nonatomic, copy) NSString *name;    // "last night", "" ever
@end
@implementation YTMUAskTime
- (BOOL)has:(NSTimeInterval)t {
    if (t < self.from || t >= self.to) return NO;
    if (self.first < 0) return YES;
    NSInteger h = [[NSCalendar currentCalendar] components:NSCalendarUnitHour fromDate:[NSDate dateWithTimeIntervalSince1970:t]].hour;
    return self.first < self.last ? h >= self.first && h < self.last : h >= self.first || h < self.last;
}
@end

// One thing asked of a song in the library: 1 it is, 0 it isn't, -1 not known.
typedef NSInteger (^YTMUAskTest)(YTMUShelfSong *song);

// Words that say nothing about which songs are meant.
static NSString *const kSmall = @"\\b(?:songs?|tracks?|music|are|is|was|were|that|which|my|mine|i|have|and|or|but|in|the|a|an|of|any|do|does|there|with|all|really|just|from|to|it|language|ones?)\\b|[^\\p{L}\\p{N}]";

@interface YTMUAsk ()
@property (nonatomic, strong) YTMUAccountPlace *place;
@property (nonatomic, strong) YTMUListenLog *log;
@property (nonatomic, strong) id<YTMUAskHands> hands;
@property (nonatomic, strong) YTMUAskAnswer *answer; // being put together
@property (nonatomic, copy) NSArray<YTMUTrack *> *named; // every song whose name is known
@property (nonatomic, strong) NSMutableArray<YTMUAskAnswer *> *before; // answers that changed something, or wait for a yes
@end

static NSString *Norm(NSString *s) { return [YTMUVibeInterpreter normalizedName:s ?: @""] ?: @""; }
static NSString *Bare(NSString *s) {
    return Squash([s ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n.,!?;:\"'“”‘’"]]);
}
static NSString *Capital(NSString *s) { return s.length ? [[s substringToIndex:1].uppercaseString stringByAppendingString:[s substringFromIndex:1]] : @""; }
static NSString *Without(NSString *s, NSString *pattern) {
    NSMutableString *m = [s ?: @"" mutableCopy];
    BlankAll(m, pattern);
    return Squash(m);
}
static NSString *Times(NSUInteger n) { return n == 1 ? @"once" : n == 2 ? @"twice" : [NSString stringWithFormat:@"%lu times", (unsigned long)n]; }
static NSString *And(NSArray<NSString *> *parts) {
    if (parts.count < 2) return parts.firstObject ?: @"";
    return [NSString stringWithFormat:@"%@ and %@", [[parts subarrayWithRange:NSMakeRange(0, parts.count - 1)] componentsJoinedByString:@", "], parts.lastObject];
}

// "Drum and bass", "r and b": one kind of music, whatever is in its name.
static BOOL IsGenre(NSString *words) {
    NSString *rest = nil;
    return [YTMUVocabulary genresAskedIn:words.lowercaseString rest:&rest].count == 1 && !Bare(rest).length;
}

@implementation YTMUAsk

- (instancetype)initWithPlace:(YTMUAccountPlace *)place log:(YTMUListenLog *)log shelf:(YTMUShelf *)shelf hands:(id<YTMUAskHands>)hands {
    if ((self = [super init])) { _place = place; _log = log; _shelf = shelf; _hands = hands; _before = [NSMutableArray array]; }
    return self;
}

- (NSTimeInterval)time { return self.now > 0 ? self.now : [[NSDate date] timeIntervalSince1970]; }
- (YTMUTaste *)taste { return [self.place personal:[YTMUTaste class]]; }
- (YTMURules *)rules { return [self.place personal:[YTMURules class]]; }

- (BOOL)did:(NSString *)text on:(NSString *)page undo:(void (^)(void))back {
    YTMUAskDone *d = [YTMUAskDone new];
    d.text = text; d.page = page; d.back = back;
    self.answer.done = [self.answer.done arrayByAddingObject:d];
    return YES;
}
- (BOOL)say:(NSString *)sentence { [self.answer say:sentence]; return YES; }

#pragma mark - Songs and artists by name

- (NSArray<YTMUTrack *> *)named {
    if (!_named) {
        NSMutableArray<YTMUTrack *> *all = [NSMutableArray array];
        for (YTMUShelfSong *s in self.shelf.songs) [all addObject:s.track];
        NSSet *ids = [NSSet setWithArray:[all valueForKey:@"videoId"]];
        for (YTMUTrack *t in [self.log playedTracks]) if (t.videoId.length && ![ids containsObject:t.videoId]) [all addObject:t];
        _named = all;
    }
    return _named;
}

// "Neon Tide", "neon tide by luna park".
static BOOL IsThisSong(NSString *words) { return Matches(words, @"^(?:(?:this|the\\s+current|the\\s+playing)\\s+(?:song|track|one)|(?:the\\s+song\\s+)?(?:that'?s\\s+|what'?s\\s+)?playing(?:\\s+(?:right\\s+)?now)?)$"); }
static BOOL IsThisArtist(NSString *words) { return Matches(words, @"^this\\s+(?:artist|singer|band)(?:'s\\s+(?:songs?|music))?$"); }
// Nothing by name: "this app", "it", "that".
static BOOL Points(NSString *words) { return Matches(words, @"^(?:this|that|it|these|those|them|him|her|you|your|me|us|everything|anything|something|ads?|adverts?)\\b"); }

- (YTMUTrack *)songNamed:(NSString *)words {
    if (IsThisSong(Bare(words))) return [self.hands playing];
    NSString *n = Norm(Bare(words));
    if (n.length < 2) return nil;
    for (YTMUTrack *t in self.named) if ([Norm(t.title) isEqualToString:n]) return t;
    NSTextCheckingResult *m = FirstMatch(@"^(.+)\\s+by\\s+(.+)$", Bare(words));
    if (!m) return nil;
    NSString *title = Norm(Bare(Group(m, 1, Bare(words)))), *artist = Norm(Group(m, 2, Bare(words)));
    for (YTMUTrack *t in self.named) if ([Norm(t.title) isEqualToString:title] && [YTMUVibeInterpreter normalizedName:artist occursIn:Norm(t.artist)]) return t;
    return nil;
}

- (NSString *)artistNamed:(NSString *)words {
    if (IsThisArtist(Bare(words))) {
        NSString *all = [self.hands playing].artist ?: @"";
        return [self artistNamed:all] ?: Bare([all componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",&·•"]].firstObject);
    }
    NSString *b = Without(Bare(words), @"^(?:the\\s+)?(?:artist|singer|band)\\s+|\\s*\\b(?:songs?|music|stuff|tracks?)$");
    b = Without(b, @"^(?:songs?|music|anything|stuff)\\s+(?:by|from)\\s+");
    if (!b.length) return nil;
    NSString *n = Norm(b);
    for (NSArray *a in [[self.log listening] artistsSince:0 limit:500]) if ([Norm(a[0]) isEqualToString:n]) return a[0];
    return [YTMUArtistNames artistNamed:b loosely:NO];
}

- (NSArray<YTMUTrack *> *)songsBy:(NSString *)artist {
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUTrack *t in self.named) if ([YTMUVibeInterpreter normalizedName:Norm(artist) occursIn:Norm(t.artist)]) [out addObject:t];
    return out;
}

#pragma mark - Reading it

// "Never play remixes, turn off song changes and listen privately": three things.
static NSArray<NSString *> *Pieces(NSString *text) {
    NSString *verbs = @"never|always|stop|start|turn|switch|use|listen|forget|hide|show|don'?t|do\\s+not|pause|resume|continue|carry|let|allow|block|remember|less|more|no|when|how|what|which|who|private|enable|disable|from\\s+now";
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSUInteger at = 0;
    NSString *split = [NSString stringWithFormat:@"(?:\\s*[;\\n]+\\s*|[.!?]+\\s+|\\s*,?\\s+(?:and|also|then|plus)(?:\\s+(?:also|then|please))*\\s+(?=(?:%@)\\b)|\\s*,\\s*(?=(?:%@)\\b))", verbs, verbs];
    for (NSTextCheckingResult *m in AllMatches(split, text)) {
        if (m.range.location < at) continue;
        NSString *piece = [text substringWithRange:NSMakeRange(at, m.range.location - at)];
        // "When I say gym, use fast songs" is one thing.
        if (Matches(piece, @"^\\s*(?:when(?:ever)?|if)\\s+(?:i|it)\\b") && !Matches(piece, @"\\bmeans?\\b|\\?")) continue;
        // "Chill means slow and calm, no drums" too.
        if (Matches(piece, @"\\bmeans?\\b") && Matches([text substringFromIndex:NSMaxRange(m.range)], @"^(?:no|less|more|not|without)\\b")) continue;
        if (Bare(piece).length) [out addObject:Trim(piece)];
        at = NSMaxRange(m.range);
    }
    NSString *rest = [text substringFromIndex:at];
    if (Bare(rest).length) [out addObject:Trim(rest)];
    return out;
}

static NSString *Tidy(NSString *text) {
    NSString *t = [[text ?: @"" stringByReplacingOccurrencesOfString:@"’" withString:@"'"] stringByReplacingOccurrencesOfString:@"‘" withString:@"'"];
    return Trim(t);
}

// Without the politeness around it.
static NSString *Plain(NSString *piece) {
    NSString *t = Squash(piece), *was = nil;
    while (![t isEqualToString:was]) {
        was = t;
        t = Without(t, @"^(?:please|pls|hey|hi|ok(?:ay)?|so|and|also|now|just|musicx|(?:can|could|would|will)\\s+you(?:\\s+please)?|i\\s+(?:want|need|would\\s+like)\\s+you\\s+to|i'd\\s+like\\s+you\\s+to|tell\\s+me)\\b[\\s,]*");
        t = Without(t, @"[\\s,]*\\b(?:please|pls|thanks|thank\\s+you)[.!]*$");
    }
    return t;
}

// A question changes nothing: "should I turn off song changes?"
static BOOL Asks(NSString *t) {
    return Matches(t, @"^(?:is|are|am|was|were|do|does|did|has|have|had|should|would|will|can|could|may|what|what'?s|why|how|who|who'?s|which|where|when(?!(?:ever)?\\s+i\\s+(?:say|type|ask))|whose)\\b");
}

- (YTMUAskAnswer *)ask:(NSString *)said {
    YTMUAskAnswer *a = [self read:said];
    if (a.done.count || a.sure) [self.before addObject:a];
    if (!a.done.count && !a.sure && !a.text.length && !a.make) [a say:@"Ask about your music, or say what to change."];
    return a;
}

- (YTMUAskAnswer *)read:(NSString *)said {
    self.answer = [YTMUAskAnswer new];
    self.named = nil;
    YTMUAskAnswer *a = self.answer;
    if ([self aboutLast:Bare(Plain(Tidy(said)))]) return a;
    NSString *text = Tidy(said);
    if (!Bare(text).length) { [self say:@"Ask about your music, or say what to change."]; return a; }
    // A playlist is one thing, with everything they say about it.
    if ([self isPlaylist:text]) { a.make = text; return a; }
    NSMutableArray<NSString *> *left = [NSMutableArray array];
    for (NSString *piece in Pieces(text)) if (![self take:piece]) [left addObject:piece];
    BOOL unread = NO;
    if (left.count && [YTMUAIClient isConfigured]) {
        NSDictionary *read = [self readByAI:[left componentsJoinedByString:@". "]];
        NSUInteger got = 0;
        for (NSString *line in read[@"say"]) if ([self take:line]) got++;
        NSString *playlist = read[@"playlist"];
        if (!got && [playlist length]) { a.make = playlist; got++; }
        if (got) [left removeAllObjects];
    }
    for (NSString *piece in left) {
        // "My friend has my phone, listen privately": only why.
        if (left.count == 1 && (a.done.count || a.sure) && Matches(piece, @"^(?:my|because|since|cause|cuz|so|i'm|i\\s+am|we're|we\\s+are|it's|there's|i\\s+have)\\b")) continue;
        if (!a.done.count && !a.text && !a.sure && left.count == 1 && ([self isMusic:piece] || [self isFeeling:piece])) {
            a.make = piece;
            [self say:@"Musicx can make a playlist of that."];
            continue;
        }
        unread = YES;
        [self say:[NSString stringWithFormat:@"Musicx didn't get “%@”.", Bare(piece)]];
    }
    if (unread && !a.done.count && !a.sure)
        [self say:[YTMUAIClient isConfigured] ? @"Try saying it another way." : @"Try saying it another way. With an AI key it understands almost anything."];
    return a;
}

// "Undo that", "yes", "never mind", "help".
- (BOOL)aboutLast:(NSString *)t {
    YTMUAskAnswer *last = self.before.lastObject;
    if (Matches(t, @"^(?:undo(?:\\s+(?:that|it|this|all(?:\\s+of\\s+(?:it|that))?|the\\s+last(?:\\s+(?:one|thing|change))?))?|(?:take|put|change)\\s+(?:that|it)\\s+back|go\\s+back)$")) {
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (YTMUAskDone *d in last.done) if (!d.undone && d.back) [texts addObject:d.text];
        if (last) [self.before removeLastObject];
        [last undoAll];
        return [self say:texts.count ? [NSString stringWithFormat:@"Undone: %@.", [texts componentsJoinedByString:@"; "]] : @"There's nothing to undo here."];
    }
    if (last.sure && Matches(t, @"^(?:yes|yeah|yep|sure|do\\s+it|go\\s+ahead|forget(?:\\s+it)?)(?:\\s+(?:please|do\\s+it|go\\s+ahead))?$")) {
        [self.before removeLastObject];
        NSUInteger had = last.done.count;
        [last goAhead];
        self.answer.done = [last.done subarrayWithRange:NSMakeRange(had, last.done.count - had)];
        return YES;
    }
    if (Matches(t, @"^(?:no|nope|nah|yes|yeah|never\\s*mind|nothing|cancel|stop|don'?t|none|no\\s+thanks|not\\s+now|forget\\s+it|less|more|never|always)$")) {
        if (last.sure) [self.before removeLastObject];
        return [self say:@"Okay, nothing changed."];
    }
    if (Matches(t, @"^(?:pause|(?:next|previous|skip|like|save|download|repeat|shuffle)(?:\\s+(?:the|this|to\\s+the\\s+next))?(?:\\s+(?:song|track|one))?|(?:make\\s+it|turn\\s+it|play\\s+it)\\s+(?:louder|quieter|up|down)|(?:volume|turn\\s+the\\s+volume)\\s+(?:up|down))$"))
        return [self say:@"That's what the player is for."];
    if (Matches(t, @"^(?:hello|hey|hi|yo)(?:\\s+there)?$|^(?:help(?:\\s+me)?|what\\s+can\\s+(?:you|i)\\s+(?:do|ask|say|change)(?:\\s+here)?|what\\s+do\\s+you\\s+do|how\\s+does\\s+this\\s+work)$"))
        return [self say:@"Ask about your music, like “who do I listen to most?”. Or say what to change, like “never play remixes” or “gym means fast metal”. Several at once is fine, and what it changes has an Undo."];
    return NO;
}

// One thing: YES when it was read, also when it can't be done and the answer says why.
- (BOOL)take:(NSString *)piece {
    NSString *t = Bare(Plain(piece));
    if (!t.length) return YES;
    if (Asks(t)) return [self cards:t] || [self nowPlaying:t] || [self space:t] || [self state:t] || [self theAI:t] || [self counted:t] || [self listened:t];
    return [self cards:t] || [self teach:t] || [self privately:t] || [self choice:t] || [self setting:t] || [self theAI:t] || [self forget:t] || [self counted:t] || [self listened:t] ||
           [self allow:t] || [self never:t] || [self lean:t] || [self remember:t] || [self correct:t] || [self play:t] || [self just:t];
}

// Only for what the phone didn't get: says it again in words the phone knows.
- (NSDictionary *)readByAI:(NSString *)text {
    NSString *system = @"You are the ask box of a music app. Someone asks a question about their own music or wants something changed, in any language. "
        @"Say it again as one or more of these sentences, filled in, in English, in the order they said it. Keep names of artists and songs exactly as written.\n"
        @"never play <artist, song, kind of music, language or version>\nplay <that> again\nless <artist, kind of music, language or feeling>\nmore <the same>\n"
        @"always remember <a rule for every playlist, such as: no songs over 6 minutes>\nstop remembering <that rule>\n<word> means <what they mean by it>\nforget the word <word>\n"
        @"listen privately until tomorrow morning\nlisten privately for <n> hours\nstop listening privately\nturn off learning\nturn on learning\n"
        @"turn off song changes\nturn on song changes\nmake song changes <short, normal or long>\nalways use a short fade\nmix songs on the beat\ncut silence between songs\ndon't cut the silence between songs\n"
        @"use the song's colour\nuse my picture's colour\nmake Musicx <red, orange, yellow, green, teal, blue, purple or pink>\nlisten to me in <language>\nmake the playlist as soon as I stop talking\ndon't make the playlist when I stop talking\n"
        @"new playlists should have <n> songs\nnew playlists should have <n>% new songs\nmake my new playlists <public, private or unlisted>\nallow remixes in new playlists\nhide the <name> card\nbring back the <name> card\nkeep the <name> card on top\nfewer cards like <name>\nmake a backup\nbring back my backup\nhow much space does Musicx use\nhide the Musicx button\nshow the Musicx button\npause the analysis\ncontinue the analysis\n"
        @"use Gemini\nuse Claude\nuse only my phone\nlet Claude take over\nlet Gemini take over\nlet my phone take over\ndon't send my songs to the AI\nsend my songs to the AI\ndon't let the AI name my playlists\nlet the AI name my playlists\n"
        @"forget what I played today\nforget what I played yesterday\nforget the last <n> hours\nforget that I listened to <artist or song>\nforget everything you know about my listening\n"
        @"<song> is <language>\n<song> is sung by a <woman or man>\n<song> came out in <year>\n<song> is <number> bpm\n"
        @"how many songs are <language, kind of music, sad, happy, calm, energetic, slow, fast, from the 90s, by <artist>, sung by women, instrumental or liked>\n"
        @"who do I listen to most <today, yesterday, last night, this week, this month or nothing>\nwhat did I play most <the same>\nhow long did I listen <the same>\nhow often did I play <artist or song>\nwhen did I last play <artist or song>\n"
        @"when do I listen most\nsongs I always skip\nsongs I haven't played in a while\nhow many AI requests today\n"
        @"Put only sentences from this list in `say`; leave it empty when none says what they mean, and never pick one that does more than they asked. "
        @"When they ask for a playlist or for songs to hear instead, put their request in `playlist`, else \"\".";
    NSDictionary *schema = @{@"type": @"object", @"properties": @{@"say": @{@"type": @"array", @"items": @{@"type": @"string"}}, @"playlist": @{@"type": @"string"}},
                             @"required": @[@"say", @"playlist"], @"additionalProperties": @NO};
    NSDictionary *out = [YTMUAIClient jsonWithSystem:system user:text schema:schema effort:@"low" error:nil];
    if (![out isKindOfClass:[NSDictionary class]]) return @{};
    NSMutableArray<NSString *> *say = [NSMutableArray array];
    if ([out[@"say"] isKindOfClass:[NSArray class]]) for (id line in out[@"say"]) if ([line isKindOfClass:[NSString class]] && Bare(line).length && say.count < 8) [say addObject:Tidy(line)];
    return @{@"say": say, @"playlist": [out[@"playlist"] isKindOfClass:[NSString class]] ? Trim(out[@"playlist"]) : @""};
}

#pragma mark - A playlist

static BOOL Says(YTMUVibeQuery *q) {
    return q.genres.count || q.styles.count || q.languages.count || q.artists.count || q.seeds.count || q.moods.count || q.themes.count || q.versions.count || q.energy >= 0 || q.valence >= 0 || q.yearFrom || q.yearTo
        || q.favorites || q.forgotten || q.popularity.length || (q.vocals.length && ![q.vocals isEqualToString:@"any"]);
}
// Any words can be read as a mood; these are ones it knows.
static BOOL Known(YTMUVibeQuery *q) {
    for (YTMUFeelingWord *w in [YTMUVocabulary feelings]) if ([q.moods containsObject:w.label]) return YES;
    for (NSString *w in [Norm(q.prompt) componentsSeparatedByString:@" "]) if ([[YTMUVocabulary feelingWords] containsObject:w]) return YES;
    return q.genres.count || q.styles.count || q.languages.count || q.artists.count || q.versions.count || q.yearFrom || q.yearTo;
}
- (BOOL)isMusic:(NSString *)text { return !Asks(Plain(text)) && !Matches(Plain(text), @"^(?:don'?t|do\\s+not|stop|never|turn|set|delete|remove|reset)\\b") && Says([YTMUVibeInterpreter localInterpret:text sources:YTMULibrarySourceBoth]) && Matches(text, @"\\b(?:songs?|music|playlist|mix|tracks?|tunes?|vibes?)\\b"); }

// "Gym", "rainy evening".
- (BOOL)isFeeling:(NSString *)text {
    NSString *t = Plain(text);
    return [t componentsSeparatedByString:@" "].count < 3 && !Asks(t) && !Points(t) && !Matches(t, @"^(?:don'?t|stop|never|turn|set|delete|remove|make|i|i'm|my)\\b") && Known([YTMUVibeInterpreter localInterpret:t sources:YTMULibrarySourceBoth]);
}

- (BOOL)isPlaylist:(NSString *)text {
    NSString *t = Plain(text);
    if (Matches(t, @"^(?:make|set|keep|let|have|give)\\s+(?:(?:my|new|all|the)\\s+)+playlists\\b|\\bby\\s+default$|\\bper\\s+playlist\\b|\\bi(?:'m)?\\s+(?:stop|finish|done|talk)(?:\\s+(?:talking|speaking))?$")) return NO;
    if (Matches(t, @"\\bsongs?\\s+chang|\\b(?:every|all)\\s+(?:my\\s+|new\\s+)*playlists?\\b")) return NO;
    if (Matches(t, @"^(?:make|create|build|generate|give\\s+me|get\\s+me)\\b.*\\b(?:playlist|mix|songs?|music|tracks?|tunes?|something)\\b")) return !Matches(t, @"\\b(?:my|the)\\s+(?:songs?|music)\\s+(?:less|more)\\b");
    if (Matches(t, @"^(?:surprise\\s+me|(?:just\\s+)?play(?:\\s+me)?\\s+(?:something|anything|some\\s+(?:music|songs?)|music))$")) return YES;
    if (Matches(t, @"^(?:i\\s+(?:want|need)|i'd\\s+like)\\s+(?:an?\\s+)?(?:[\\p{L}\\p{N}'-]+\\s+){0,4}(?:playlist|mix)$")) return YES;
    if (Matches(t, @"^(?:an?\\s+)?(?:[\\p{L}\\p{N}'-]+\\s+){0,4}(?:playlist|mix)\\s+(?:for|of|with|like|to)\\b") && !Matches(t, @"^(?:always|never|every|which|what|how|no|stop|from|in|use|turn|when|hide|show)\\b")) return YES;
    if (Matches(t, @"^(?:about\\s+)?\\d{1,3}\\s+(?:[\\p{L}'&-]+\\s+){0,5}(?:songs?|tracks?)\\b")) return YES;
    return Matches(t, @"^(?:(?:play|find|i\\s+(?:want|need|feel\\s+like))\\s+)?(?:(?:me|some|us)\\s+)*(?:something|anything|songs?|music)\\s+(?!i\\b)") && Says([YTMUVibeInterpreter localInterpret:t sources:YTMULibrarySourceBoth]);
}

// "Play Neon Tide", which they have.
- (BOOL)play:(NSString *)t {
    NSString *what = Group(FirstMatch(@"^(?:play|find|where\\s+is|show(?:\\s+me)?|open)\\s+(.+?)(?:\\s+again)?$", t), 1, t);
    YTMUTrack *song = what ? [self songNamed:what] : nil;
    if (song) { [self songs:@[song] notes:@[song.artist ?: @""] title:song.title]; return [self say:@"Here it is:"]; }
    NSString *artist = what ? [self artistNamed:what] : nil;
    NSArray<YTMUTrack *> *theirs = artist ? [self songsBy:artist] : nil;
    if (!theirs.count) return NO;
    [self songs:theirs notes:nil title:artist];
    self.answer.artists = @[artist];
    return [self say:[NSString stringWithFormat:@"You have %@ by %@:", YTMUCounted(theirs.count, @"song", @"songs"), artist]];
}

// "Mira Sol", "sad Tamil songs", and nothing more: what they have of it, and a playlist if they want one.
- (BOOL)just:(NSString *)t {
    if ([self artistNamed:t] || [self songNamed:t]) return [self play:[@"play " stringByAppendingString:t]];
    NSMutableString *rest = [t mutableCopy];
    if (Matches(t, @"^(?:the|my|i|i'm|we|he|she|they|it|that|this)\\b") || ![self testIn:rest says:[NSMutableArray array]] || Bare(Without(rest, kSmall)).length || ![self counted:[NSString stringWithFormat:@"show me my %@ songs", Without(t, @"\\b(?:songs?|music)\\b")]]) return NO;
    self.answer.make = Matches(t, @"\\b(?:songs?|music)\\b") ? t : [t stringByAppendingString:@" songs"];
    return YES;
}

- (void)songs:(NSArray<YTMUTrack *> *)songs notes:(NSArray<NSString *> *)notes title:(NSString *)title {
    if (songs.count > kMostSongs) songs = [songs subarrayWithRange:NSMakeRange(0, kMostSongs)];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < songs.count; i++) [lines addObject:i < notes.count ? notes[i] : songs[i].artist ?: @""];
    self.answer.songs = songs; self.answer.notes = lines; self.answer.title = title;
}

#pragma mark - Their words, and what's always remembered

- (BOOL)teach:(NSString *)t {
    YTMURules *rules = self.rules;
    NSString *gone = Group(FirstMatch(@"^(?:forget|remove|delete|unlearn)\\s+(?:the|my)\\s+words?\\s+(.+)$", t), 1, t), *bare = Group(FirstMatch(@"^forget\\s+(.+)$", t), 1, t);
    if (!gone && bare) for (YTMUOwnWord *w in rules.words) if ([Norm(w.word) isEqualToString:Norm(bare)]) gone = bare;
    if (gone) {
        for (YTMUOwnWord *w in rules.words) {
            if (![Norm(w.word) isEqualToString:Norm(gone)]) continue;
            NSString *word = w.word, *meaning = w.meaning;
            [rules forgetWord:word];
            return [self did:[NSString stringWithFormat:@"“%@” means nothing special any more", word] on:YTMUAskAI undo:^{ [rules teach:word means:meaning]; }];
        }
        return [self say:[NSString stringWithFormat:@"“%@” isn't one of your words.", Bare(gone)]];
    }
    if (Matches(t, @"^(?:what|how|who|which|does|is|do)\\b")) return NO;
    NSString *word = nil, *means = nil;
    if (![YTMURules readWord:&word means:&means in:t]) {
        NSTextCheckingResult *m = FirstMatch(@"^when(?:ever)?\\s+i\\s+(?:say|type|ask\\s+for)\\s+[\"“]?([^\"“”,]{2,40}?)[\"”]?\\s*,?\\s+(?:play|use|give\\s+me|pick|i\\s+want)\\s+(.+)$", t);
        if (!m) return NO;
        word = Group(m, 1, t); means = Group(m, 2, t);
    }
    NSString *was = nil;
    for (YTMUOwnWord *w in rules.words) if ([Norm(w.word) isEqualToString:Norm(word)]) was = w.meaning;
    NSString *why = [rules teach:word means:means];
    if (why) return [self say:why];
    word = Bare(word).lowercaseString;
    return [self did:[NSString stringWithFormat:@"“%@” means: %@", word, Bare(means)] on:YTMUAskAI undo:^{ if (was) [rules teach:word means:was]; else [rules forgetWord:word]; }];
}

- (BOOL)rule:(NSString *)words {
    NSMutableString *m = [words mutableCopy];
    ReplaceAll(m, @"[\\p{L}]+", ^NSString *(NSTextCheckingResult *r, NSString *src) {
        NSString *w = [src substringWithRange:r.range], *code = [YTMUVocabulary languages][w.lowercaseString];
        return code && [[YTMUVibeInterpreter languageName:code].lowercaseString isEqualToString:w.lowercaseString] ? w.capitalizedString : w;
    });
    words = m;
    YTMURules *rules = self.rules;
    NSArray<YTMURule *> *had = rules.rules;
    NSArray<YTMURule *> *off = [had filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"on == NO"]];
    NSString *why = [rules remember:words];
    if (why) return [self say:why];
    for (YTMURule *r in rules.rules) {
        if (![had containsObject:r]) return [self did:[NSString stringWithFormat:@"%@: always remembered", r.text] on:YTMUAskAI undo:^{ [rules forget:r]; }];
        if (r.on && [off containsObject:r]) return [self did:[NSString stringWithFormat:@"%@: on again", r.text] on:YTMUAskAI undo:^{ [rules set:r on:NO]; }];
    }
    return [self say:@"It already remembers that."];
}

- (BOOL)remember:(NSString *)t {
    NSString *gone = Group(FirstMatch(@"^(?:stop\\s+(?:always\\s+)?remembering|(?:forget|remove|delete)\\s+the\\s+rule(?:\\s+(?:about|that|for))?|don'?t\\s+remember)\\s+(.+)$", t), 1, t);
    if (gone) {
        YTMURules *rules = self.rules;
        NSString *n = Norm(gone);
        for (YTMURule *r in rules.rules) {
            NSString *have = Norm(r.text);
            if (![have isEqualToString:n] && ![YTMUVibeInterpreter normalizedName:n occursIn:have]) continue;
            [rules forget:r];
            return [self did:[NSString stringWithFormat:@"%@: no longer remembered", r.text] on:YTMUAskAI undo:^{ [rules putBack:r]; }];
        }
        return [self say:[NSString stringWithFormat:@"“%@” isn't one of the things it always remembers.", Bare(gone)]];
    }
    NSString *what = Group(FirstMatch(@"^(?:always\\s+remember|remember(?:\\s+(?:to|that))?|from\\s+now\\s+on|in\\s+(?:every|all)\\s+(?:my\\s+)?(?:new\\s+)?playlists?|always|(?:every|all)\\s+(?:my\\s+|new\\s+)*playlists?\\s+(?:should|must|has\\s+to|have\\s+to))[\\s:,]+(.+)$", t), 1, t);
    if (!what) what = Group(FirstMatch(@"^keep\\s+(?:every|all|my)\\s+(?:my\\s+|of\\s+my\\s+|new\\s+)*playlists?\\s+(.+)$", t), 1, t);
    if (!what && Matches(t, @"^(?:at\\s+most|max(?:imum)?|no\\s+more\\s+than|up\\s+to)\\s+(?:\\d+|one|two|three|four|five)\\b")) return [self rule:t];
    if (!what && Matches(t, @"^(?:never|don'?t)\\s+repeat\\s+(?:an|the\\s+same|any)\\s+artists?$")) return [self rule:@"Max 1 song per artist"];
    if (!what) return NO;
    what = Without(what, @"^(?:always|to|that|(?:every|all)\\s+(?:my\\s+|new\\s+)*playlists?\\s+(?:should|must|has\\s+to|have\\s+to))[\\s:,]+");
    return [self never:what] || [self rule:what];
}

#pragma mark - Their taste

static NSString *Unquoted(NSString *what) {
    return Bare(Without(what, @"\\s*\\b(?:again|ever|any\\s*more|at\\s+all|in\\s+(?:any|my|all|every)(?:\\s+of)?(?:\\s+my)?\\s+playlists?|for\\s+me)$"));
}

- (BOOL)never:(NSString *)t {
    NSString *what = nil;
    if (Matches(t, @"^no\\s+more\\s+than\\b")) return NO;
    // "Stop playing so much Luna Park" is only less of it.
    NSTextCheckingResult *less = FirstMatch(@"^(?:don'?t|do\\s+not|stop|quit)\\s+(?:play|put|add|pick)\\w*\\s+(?:(?:so|too)\\s+(?:much|many)\\s+(?:of\\s+)?(.+)|(.+?)\\s+(?:so|too)\\s+(?:much|often))$", t);
    if (less) return [self lean:[@"less " stringByAppendingString:Group(less, 1, t) ?: Group(less, 2, t)]];
    if (Matches(t, @"\\bin\\s+(?!(?:any|my|all|every|new)\\b)(?:[\\p{L}'-]+\\s+){1,3}playlists?$") && Matches(t, @"^(?:never|don'?t|no)\\b")) return [self say:@"Musicx can only leave something out of every playlist, not of some. Say it when you ask for one: “gym, no remixes”."];
    for (NSString *p in @[@"^(?:i\\s+)?never\\s+(?:ever\\s+)?(?:(?:want|wanna|need)\\s+)?(?:to\\s+)?(?:play|hear|put|add|include|give|use|see|pick|listen\\s+to)\\s+(?:me\\s+|in\\s+|us\\s+)?(?:any\\s+)?(.+)$",
                          @"^(?:don'?t|do\\s+not|stop|quit)\\s+(?:ever\\s+)?(?:play|put|add|includ|giv|us|pick)(?:e|ing|ting)?\\s+(?:me\\s+)?(?:any\\s+)?(.+)$",
                          @"^i\\s+(?:really\\s+|just\\s+|absolutely\\s+)*(?:hate|can'?t\\s+stand|dislike|don'?t\\s+(?:ever\\s+|really\\s+)?(?:like|want))\\s+(?:to\\s+hear\\s+)?(?:any\\s+)?(.+)$",
                          @"^(?:block|ban|exclude|avoid|leave\\s+out|skip(?!\\s+this\\b))\\s+(?:all\\s+)?(.+)$",
                          @"^no\\s+(?:more\\s+)?(.+)$"]) if (!what) what = Group(FirstMatch(p, t), 1, t);
    if (!what) return NO;
    // "Again and again": until nothing's left to take off.
    for (NSString *was = nil; ![what isEqualToString:was];) { was = what; what = Without(Unquoted(what), @"^(?:more\\s+|(?:any(?:thing)?|(?:any\\s+)?(?:songs?|music))\\s+(?:by|from)\\s+)"); }
    if (!what.length) return NO;
    // "Remixes and covers": one by one, so each has its own undo. Not "drum and bass", or a name.
    if (Matches(what, @"\\s(?:and|or)\\s|,") && ![self artistNamed:what] && ![self songNamed:what] && !IsGenre(what)) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        NSUInteger at = 0;
        for (NSTextCheckingResult *m in AllMatches(@"\\s*,\\s*(?:(?:and|or)\\s+)?|\\s+(?:and|or)\\s+", what)) {
            [parts addObject:Bare([what substringWithRange:NSMakeRange(at, m.range.location - at)])];
            at = NSMaxRange(m.range);
        }
        [parts addObject:Bare([what substringFromIndex:at])];
        for (NSString *part in parts) [self neverPlay:part];
        return YES;
    }
    return [self neverPlay:what];
}

- (BOOL)neverPlay:(NSString *)what {
    if (!what.length) return NO;
    if ((IsThisSong(what) || IsThisArtist(what)) && ![self.hands playing]) return [self say:@"Nothing is playing right now."];
    if (Points(what) && !IsThisSong(what) && !IsThisArtist(what)) return NO;
    YTMUTaste *taste = self.taste;
    NSArray<YTMUNever *> *had = taste.never;
    YTMUTrack *song = Matches(what, @"\\b(?:songs|music)$") || [self artistNamed:what] ? nil : [self songNamed:Without(what, @"^(?:the\\s+)?song\\s+")];
    NSString *why = nil;
    if (song) [taste neverPlaySong:song];
    else {
        NSString *artist = [self artistNamed:what];
        if (artist) [taste set:YTMULeaningNever for:[YTMUTaste keyForArtist:artist] name:artist];
        else why = [taste neverPlay:what];
    }
    for (YTMUNever *n in taste.never) {
        if ([had containsObject:n]) continue;
        return [self did:[n.name stringByAppendingString:@": never, in any playlist"] on:YTMUAskTaste undo:^{ [taste allow:n]; }];
    }
    if (!why) return [self say:[NSString stringWithFormat:@"%@: that's already never played.", Capital(what)]];
    // Not something about a song by itself, but maybe a rule: "songs over 6 minutes".
    YTMURules *rules = self.rules;
    NSArray<YTMURule *> *before = rules.rules;
    NSString *no = [@"No " stringByAppendingString:what];
    if ([rules remember:no]) return [self say:why];
    for (YTMURule *r in rules.rules) if (![before containsObject:r]) return [self did:[r.text stringByAppendingString:@": always remembered"] on:YTMUAskAI undo:^{ [rules forget:r]; }];
    return [self say:@"It already remembers that."];
}

- (BOOL)allow:(NSString *)t {
    NSString *what = Group(FirstMatch(@"^(?:(?:you\\s+(?:can|may)|it'?s\\s+(?:ok(?:ay)?|fine)\\s+to|start)\\s+)?(?:play|playing|hear|allow|unblock|bring\\s+back)\\s+(.+?)\\s+(?:again|back)$|^(?:allow|unblock|unban|unmute|bring\\s+back)\\s+(.+)$", t), 1, t)
        ?: Group(FirstMatch(@"^(?:allow|unblock|unban|unmute|bring\\s+back)\\s+(.+)$", t), 1, t);
    if (!what) return NO;
    YTMUTaste *taste = self.taste;
    NSString *plain = Norm(Without(Bare(what), @"\\s+(?:songs?|music)$")), *whole = Norm(Bare(what));
    for (YTMUNever *n in taste.never) {
        NSString *name = Norm(n.name), *bare = Norm(Without(n.name, @"\\s+(?:songs?|music)$"));
        if (![name isEqualToString:whole] && ![bare isEqualToString:plain]) continue;
        [taste allow:n];
        return [self did:[n.name stringByAppendingString:@": may be played again"] on:YTMUAskTaste undo:^{ [taste putBack:n]; }];
    }
    if (Matches(t, @"^(?:play|find)\\b")) return NO; // just a song to hear
    return [self say:[NSString stringWithFormat:@"%@: nothing keeps that out of your playlists.", Capital(Bare(what))]];
}

// The part of their taste some words are about: an artist, a kind of music, a language, a feeling.
- (NSString *)keyFor:(NSString *)words name:(NSString **)name {
    NSString *artist = [self artistNamed:words];
    if (artist) { *name = artist; return [YTMUTaste keyForArtist:artist]; }
    NSString *w = Norm(Without(Bare(words), @"\\s*\\b(?:songs?|music|stuff|tracks?|ones|tunes?)$"));
    NSString *key = nil;
    NSDictionary *feels = @{@"f:sad": @"sad|sadder|melancholic|heartbreak", @"f:calm": @"calm|slow|chill|relaxing|slow and calm|mellow", @"f:happy": @"happy|happier|cheerful|bright|upbeat|bright and happy",
                            @"f:strong": @"energetic|high energy|hype|with a strong beat|strong beat|intense|party"};
    for (NSString *f in feels) if (Matches(w, [NSString stringWithFormat:@"^(?:%@)$", feels[f]])) key = f;
    NSString *code = [YTMUVocabulary languages][w];
    if (!key && code && ![code isEqualToString:@"en"]) key = [@"l:" stringByAppendingString:code];
    if (!key) {
        NSString *rest = nil;
        NSArray<NSString *> *genres = [YTMUVocabulary genresAskedIn:w rest:&rest];
        if (genres.count == 1 && !Bare(rest).length)
            for (NSString *k in YTMUTasteFacts.kinds) {
                if (![k hasPrefix:@"g:"] || key) continue;
                NSString *kind = [k substringFromIndex:2].lowercaseString;
                for (NSString *one in [kind componentsSeparatedByString:@"/"]) if (YTMUGenreMatches(@[one], genres[0])) key = k;
            }
    }
    if (key) *name = [YTMUTasteFacts nameOf:key];
    return key;
}

- (BOOL)lean:(NSString *)t {
    NSTextCheckingResult *m = FirstMatch(@"^(?:(?:play|give|pick|add|put|include|i\\s+want|i'd\\s+like|let\\s+me\\s+hear)\\s+)?(?:(?:me|in|to\\s+hear)\\s+)*(?:(?:a\\s+)?(?:lot|bit|little|much|way)\\s+)?(more|less|fewer)\\s+(?:of\\s+)?(.+)$", t);
    NSString *how = Group(m, 1, t).lowercaseString, *what = Group(m, 2, t);
    if (!m) {
        m = FirstMatch(@"^(?:play|pick|put|use)\\s+(.+?)\\s+(more|less)(?:\\s+(?:often|frequently))?$", t);
        how = Group(m, 2, t).lowercaseString; what = Group(m, 1, t);
    }
    YTMUTaste *taste = self.taste;
    YTMULeaning to = [how isEqualToString:@"more"] ? YTMULeaningMore : YTMULeaningLess;
    if (!m) {
        // "I love Mira Sol", "I'm tired of pop": only what Musicx has a setting for.
        NSTextCheckingResult *f = FirstMatch(@"^i(?:'m|\\s+am)?\\s+(?:(?:really|just|absolutely|so|also|totally|getting|a\\s+bit)\\s+)*(?:(love|like|adore|enjoy|into)|(?:tired|bored|sick|fed\\s+up)\\s+(?:of|with))\\s+(.+)$", t);
        NSString *it = f ? Unquoted(Group(f, 2, t)) : nil, *called = nil;
        if (it.length && !Points(it) && [self keyFor:it name:&called]) return [self lean:[NSString stringWithFormat:@"%@ %@", Group(f, 1, t) ? @"more" : @"less", it]];
        if (f) return NO;
        what = Group(FirstMatch(@"^(?:set|put)\\s+(.+?)\\s+(?:back\\s+)?to\\s+normal$|^(.+?)\\s+back\\s+to\\s+normal$", t), 1, t) ?: Group(FirstMatch(@"^(.+?)\\s+back\\s+to\\s+normal$", t), 1, t);
        if (!what) return NO;
        to = YTMULeaningNormal;
    }
    what = Unquoted(what);
    if (!what.length || Matches(what, @"^(?:songs?|music)$")) return NO;
    if (Matches(what, to == YTMULeaningMore ? @"^(?:variety|different\\s+artists)$" : @"^the\\s+same\\s+artists?$")) return [self rule:@"Max 2 songs per artist"];
    if ((IsThisSong(what) || IsThisArtist(what)) && ![self.hands playing]) return [self say:@"Nothing is playing right now."];
    if (IsThisSong(what)) what = [self.hands playing].artist ?: @"";
    else if (Points(what) && !IsThisArtist(what)) return NO;
    NSString *name = nil, *key = [self keyFor:what name:&name];
    if (!key) return to == YTMULeaningNormal ? NO : [self rule:[NSString stringWithFormat:@"%@ %@", to == YTMULeaningMore ? @"More" : @"Less", what]];
    YTMULeaning was = [taste leaningOf:key];
    if (was == to) return [self say:[NSString stringWithFormat:@"%@: that's how it is already.", name]];
    [taste set:to for:key name:name];
    NSString *say = to == YTMULeaningMore ? @"more often in new playlists" : to == YTMULeaningLess ? @"less often in new playlists" : @"back to normal";
    return [self did:[NSString stringWithFormat:@"%@: %@", name, say] on:YTMUAskTaste undo:^{ [taste set:was for:key name:name]; }];
}

#pragma mark - Settings

// Asked for, and on its way in a later version: said, never pretended.

- (BOOL)privately:(NSString *)t {
    if (Matches(t, @"\\bplaylists?\\b")) return NO; // "make my playlists private": who sees them
    BOOL named = Matches(t, @"\\b(?:privately|private(?:\\s+(?:listening|session|mode))?|incognito)\\b");
    BOOL now = Matches(t, @"^(?:don'?t|do\\s+not|stop)\\s+(?:learn|count|remember|record|track|sav)(?:ing|e)?\\b.*\\b(?:next|tonight|for|until|till|(?:from|what)\\s+(?:it|this|that|them|i)|this\\s+(?:session|evening|morning|afternoon))\\b") && !Matches(t, @"\\bhow\\s+i\\b|\\bthis\\s+(?:song|track|artist|one)\\b");
    if ((!named && !now) || Matches(t, @"^(?:what|which|how|who)\\b")) return NO;
    NSTimeInterval was = [YTMUListenLog privateUntil], at = [self time], until = 0;
    void (^back)(void) = ^{ [YTMUListenLog listenPrivatelyUntil:was]; };
    if (named && Matches(t, @"\\b(?:stop|end|turn\\s+off|off|no\\s+longer|quit|exit|disable|leave)\\b")) {
        if (was <= at) return [self say:@"You're not listening privately."];
        [YTMUListenLog listenPrivatelyUntil:0];
        return [self did:@"No longer listening privately" on:YTMUAskListening undo:back];
    }
    NSTextCheckingResult *m = FirstMatch(@"\\b(\\d+(?:\\.\\d+)?|an?|one|two|three|four|five|six|half\\s+an)\\s*(hours?|hrs?|h|minutes?|mins?|m)\\b", t);
    if (m) {
        NSString *n = Group(m, 1, t).lowercaseString;
        NSDictionary *words = @{@"a": @1, @"an": @1, @"one": @1, @"two": @2, @"three": @3, @"four": @4, @"five": @5, @"six": @6};
        double many = [n hasPrefix:@"half"] ? 0.5 : words[n] ? [words[n] doubleValue] : n.doubleValue;
        until = at + many * ([Group(m, 2, t).lowercaseString hasPrefix:@"h"] ? 3600 : 60);
    } else if ((m = FirstMatch(@"\\b(?:until|till|til)\\s+(\\d{1,2})(?:[:.](\\d{2}))?\\s*(am|pm)?\\b", t))) {
        NSInteger hour = Group(m, 1, t).integerValue, minute = Group(m, 2, t).integerValue;
        NSString *half = Group(m, 3, t).lowercaseString;
        if (half) hour = hour % 12 + ([half isEqualToString:@"pm"] ? 12 : 0);
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSDateComponents *d = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate dateWithTimeIntervalSince1970:at]];
        d.hour = MIN(23, hour); d.minute = MIN(59, minute);
        until = [cal dateFromComponents:d].timeIntervalSince1970;
        while (until <= at) until += !half && hour < 12 ? 12 * 3600 : 86400;
    } else until = [YTMUListening morningAfter:at];
    until = MIN(until, at + 7 * 86400);
    if (until < at + 60) return [self say:@"For how long? Say it like “for 2 hours”."];
    [YTMUListenLog listenPrivatelyUntil:until];
    NSString *note = YTMUPrivateNote(until, at);
    return [self did:[@"Listening privately" stringByAppendingString:[note hasPrefix:@"On "] ? [note substringFromIndex:2] : @""] on:YTMUAskListening undo:back];
}

#pragma mark - What they choose in Settings

- (YTMUUsual *)usual { return self.rules.usual; }

static NSString *LengthName(NSInteger length) {
    return [NSString stringWithFormat:@"%@, about %ld seconds", length == YTMUMixShort ? @"short" : length == YTMUMixLong ? @"long" : @"normal", (long)[YTMUSongChanges secondsOf:length]];
}

- (BOOL)choice:(NSString *)t {
    if (Matches(t, @"^(?:what|which|how|who|why|is|are)\\b")) return NO;
    return [self changes:t] || [self colour:t] || [self talking:t] || [self backup:t] || [self newPlaylists:t];
}

- (BOOL)choose:(id)to for:(NSString *)what say:(NSString *)say {
    id<YTMUAskHands> hands = self.hands;
    id was = [hands choiceOf:what];
    if ([was isEqual:to]) return [self say:[say stringByAppendingString:@" already."]];
    [hands choose:to for:what];
    return [self did:say on:YTMUAskSettings undo:^{ [hands choose:was for:what]; }];
}
- (BOOL)turn:(NSString *)what on:(BOOL)on say:(NSString *)say {
    id<YTMUAskHands> hands = self.hands;
    if ([hands isOn:what] == on) return [self say:[say stringByAppendingString:@" already."]];
    [hands set:what on:on];
    return [self did:say on:YTMUAskSettings undo:^{ [hands set:what on:!on]; }];
}

// How long they take, on the beat or not, the silence between.
- (BOOL)changes:(NSString *)t {
    BOOL no = Matches(t, @"\\b(?:don'?t|do\\s+not|never|stop|no|without|not)\\b");
    BOOL changed = NO;
    if (Matches(t, @"\\b(?:always|only|just)\\s+(?:use\\s+|have\\s+|do\\s+)?(?:an?\\s+)?(?:short|simple|soft|normal|plain)\\s+fad(?:e|es|ing)\\b")) changed = [self turn:YTMUAskOnTheBeat on:NO say:@"Song changes: always a short fade"];
    else if (Matches(t, @"\\bon\\s+(?:the\\s+)?beat\\b") && Matches(t, @"\\b(?:mix|blend|match|songs?|changes?|transitions?)")) changed = [self turn:YTMUAskOnTheBeat on:!no say:no ? @"Song changes: always a short fade" : @"Song changes: on the beat when two songs match"];
    else if (Matches(t, @"\\bsilen(?:ce|t)\\b|\\bgaps?\\b") && Matches(t, @"\\b(?:between|at\\s+the\\s+end|songs?)\\b") && Matches(t, @"\\b(?:cut|keep|skip|leave|remove|play)\\b")) {
        BOOL cut = Matches(t, @"\\b(?:cut|skip|remove)\\b") != no;
        changed = [self turn:YTMUAskCutSilence on:cut say:cut ? @"Silence between songs: cut" : @"Silence between songs: kept"];
    } else if (Matches(t, @"\\bsongs?\\s+chang\\w*|\\bcross\\s*-?fad(?:e|es|ing)\\b|\\btransitions?\\b|\\bmix(?:es|ing)?\\b")) {
        NSInteger was = [[self.hands choiceOf:YTMUAskMixLength] integerValue], place = was == YTMUMixShort ? 0 : was == YTMUMixLong ? 2 : 1, to = -1;
        NSInteger seconds = Group(FirstMatch(@"\\b(\\d{1,2})\\s*-?\\s*(?:s|secs?|seconds?)\\b", t), 1, t).integerValue;
        if (seconds) to = seconds <= 6 ? 0 : seconds < 10 ? 1 : 2;
        else if (Matches(t, @"\\b(?:shorter|quicker|faster)\\b|\\btoo\\s+(?:long|slow)\\b")) to = place - 1;
        else if (Matches(t, @"\\b(?:longer|slower)\\b|\\btoo\\s+(?:short|quick|fast)\\b")) to = place + 1;
        else if (Matches(t, @"\\bshort\\b")) to = 0;
        else if (Matches(t, @"\\blong\\b")) to = 2;
        else if (Matches(t, @"\\bnormal(?:\\s+length)?\\b") && Matches(t, @"\\b(?:make|set|length|long)\\b")) to = 1;
        else return NO;
        if ([self isPlaylist:t]) return NO;
        if (to < 0 || to > 2) return [self say:to < 0 ? @"Song changes are as short as they go, about 5 seconds. “Always a short fade” is shorter still." : @"Song changes are as long as they go, about 12 seconds."];
        NSInteger length = to == 0 ? YTMUMixShort : to == 2 ? YTMUMixLong : YTMUMixNormal;
        changed = [self choose:@(length) for:YTMUAskMixLength say:[@"Song changes: " stringByAppendingString:LengthName(length)]];
        if (![self.hands isOn:YTMUAskOnTheBeat] && self.answer.done.count) [self say:@"That's for changes on the beat, which are off now."];
    } else return NO;
    if (self.answer.done.count && ![self.hands isOn:YTMUAskSongChanges]) [self say:@"Smooth song changes are off, so you won't hear it until you turn them on."];
    return changed;
}

- (BOOL)colour:(NSString *)t {
    NSString *to = nil;
    BOOL about = Matches(t, @"\\b(?:colou?rs?|theme)\\b");
    for (NSDictionary *c in YTMUPickedColours()) if (Matches(t, [NSString stringWithFormat:@"\\b%@\\b", c[@"name"]])) to = c[@"name"];
    if (to && !about && !Matches(t, @"^(?:make|turn|paint)\\s+(?:it|musicx|this|the\\s+app|everything|(?:the|these|this)\\s+pages?)\\s+\\S+$")) return NO;
    if (!to && about && Matches(t, @"\\b(?:song|cover|album|track|playing|music)(?:'?s)?\\b") && !Matches(t, @"\\b(?:don'?t|do\\s+not|stop|not)\\b")) to = @"song";
    else if (!to && about && Matches(t, @"\\b(?:picture|photo|profile|account|avatar|normal|default|before)\\b")) to = @"picture";
    if (!to) {
        if (!about || !Matches(t, @"^(?:make|use|change|set|pick|choose|turn|give|i\\s+(?:want|like))\\b")) return NO;
        NSArray *names = [[YTMUPickedColours() valueForKey:@"name"] valueForKey:@"lowercaseString"];
        return [self say:[NSString stringWithFormat:@"The colour can come from your picture or from the song playing, or be %@ or %@.", [[names subarrayWithRange:NSMakeRange(0, names.count - 1)] componentsJoinedByString:@", "], names.lastObject]];
    }
    return [self choose:to for:YTMUAskColour say:[to isEqualToString:@"song"] ? @"Colour: from the song playing" : [to isEqualToString:@"picture"] ? @"Colour: from your picture" : [@"Colour: " stringByAppendingString:to.lowercaseString]];
}

- (BOOL)talking:(NSString *)t {
    if (Matches(t, @"\\b(?:when|after|once|soon\\s+as|if)\\s+i(?:'m)?\\s+(?:stop|finish|am\\s+done|done|talk)(?:\\s+talking|\\s+speaking)?\\b") && Matches(t, @"\\b(?:make|making|create|creating|start|build)\\b")) {
        BOOL on = !Matches(t, @"\\b(?:don'?t|do\\s+not|never|stop\\s+(?:making|creating))\\b");
        return [self turn:YTMUAskCreateWhenDone on:on say:on ? @"Makes the playlist as soon as you stop talking" : @"Your words wait in the box when you stop talking"];
    }
    if (!Matches(t, @"\\b(?:talk|talking|speak|speaking|listen|hear|microphone|mic|voice)\\b") || Matches(t, @"\\b(?:songs?|music|privately)\\b")) return NO;
    if (Matches(t, @"\\bphone'?s?\\s+(?:own\\s+)?language\\b")) return [self choose:@"" for:YTMUAskTalkLanguage say:@"Listens in your phone's language"];
    NSString *name = Group(FirstMatch(@"\\b(?:in|to|speak|is)\\s+(\\p{L}+)(?:\\s+(?:when\\s+i\\b.*|to\\s+you|here|now|instead))?$", t), 1, t).lowercaseString, *code = nil;
    if (!name) return NO;
    code = [YTMUVocabulary languages][name];
    // One it doesn't know from songs: by its English name.
    NSLocale *english = [NSLocale localeWithLocaleIdentifier:@"en_US"];
    if (!code) for (NSString *c in [NSLocale ISOLanguageCodes]) if (c.length == 2 && [[english displayNameForKey:NSLocaleLanguageCode value:c].lowercaseString isEqualToString:name]) { code = c; break; }
    if (!code) return NO;
    NSString *said = [english displayNameForKey:NSLocaleLanguageCode value:code] ?: Capital(name);
    if (![[self.hands talkLanguages] containsObject:code]) return [self say:[NSString stringWithFormat:@"Your phone can't listen in %@. You can still type in it.", said]];
    return [self choose:code for:YTMUAskTalkLanguage say:[@"Listens in " stringByAppendingString:said]];
}

- (BOOL)backup:(NSString *)t {
    BOOL back = Matches(t, @"^(?:restore|import|load)\\b.*\\b(?:backup|data|everything)\\b|\\b(?:bring|get|put|take)\\s+back\\s+.*\\bback\\s*-?up\\b|\\b(?:bring|get|put)\\s+.*\\bback\\s*-?up\\s+back\\b|^restore$");
    if (!back && !Matches(t, @"\\bback(?:ing)?\\s*-?\\s*up\\b|^export\\b")) return NO;
    self.answer.open = back ? YTMUAskBringBack : YTMUAskBackup;
    return [self say:back ? @"Pick the backup file, and Musicx puts it all back." : @"One file with everything Musicx knows, without your AI keys. You choose where it goes, once or every week."];
}

- (BOOL)space:(NSString *)t {
    if (!Matches(t, @"^how\\s+(?:much|big)\\b.*\\b(?:space|storage|memory|mb|room)\\b|^how\\s+big\\s+is\\s+musicx\\b")) return NO;
    self.answer.open = YTMUAskSpace;
    return [self say:[self.hands spaceNote]];
}

// About every new playlist, not one to make now.
static BOOL AboutAll(NSString *t) {
    return Matches(t, @"\\b(?:(?:my|new|all|the|future)\\s+)+playlists\\b|^playlists\\b|\\b(?:per|every|each|any)\\s+(?:new\\s+)?playlist\\b|\\bby\\s+default$|^(?:always|from\\s+now\\s+on)\\b|^order\\s+playlists\\b|\\bplaylists\\s+(?:for|to)\\s+mix");
}

- (BOOL)newPlaylists:(NSString *)t {
    if (!AboutAll(t)) return NO;
    YTMUUsual *u = self.usual;
    BOOL no = Matches(t, @"\\b(?:don'?t|do\\s+not|stop|never|not)\\b");
    // Who can see them.
    NSInteger who = Matches(t, @"\\b(?:unlisted|(?:with|has|have|gets?)\\s+(?:the|a)\\s+link)\\b") ? YTMUWithLink : Matches(t, @"\\bprivate\\b|\\bonly\\s+(?:me|i)\\b|\\bjust\\s+(?:for\\s+)?me\\b") ? YTMUOnlyMe
        : Matches(t, @"\\bpublic\\b|\\b(?:every(?:one|body)|anyone|people)\\b.*\\bsee\\b") ? (no ? YTMUOnlyMe : YTMUEveryone) : -1;
    if (who >= 0) {
        NSString *say = who == YTMUEveryone ? @"New playlists: everyone can see them" : who == YTMUWithLink ? @"New playlists: anyone with the link can see them" : @"New playlists: only you can see them";
        YTMUWhoSees was = u.whoSees;
        if (was == who) return [self say:[say stringByAppendingString:@" already."]];
        u.whoSees = who;
        [self say:@"The ones you have stay as they are."];
        return [self did:say on:YTMUAskSettings undo:^{ u.whoSees = was; }];
    }
    // In an order that mixes.
    if (Matches(t, @"\\b(?:order|sort|arrange)\\b") && Matches(t, @"\\bmix(?:es|ing)?\\b|\\bflow\\b|\\bbeat\\b")) {
        if (u.plainOrder == no) return [self say:no ? @"They already aren't." : @"They already are."];
        u.plainOrder = no;
        return [self did:no ? @"New playlists: not ordered for mixing" : @"New playlists: ordered to mix well" on:YTMUAskSettings undo:^{ u.plainOrder = !no; }];
    }
    // Remixes and live versions.
    if (Matches(t, @"^(?:allow|include|let|add)\\b") && Matches(t, @"\\b(?:remix(?:es)?|live|versions?|covers?)\\b")) {
        if (self.taste.never.count) { // what they never wanted, first
            YTMUAskAnswer *so = self.answer;
            NSUInteger had = so.done.count;
            NSString *text = so.text;
            [self allow:Without(t, @"\\s+(?:in|to|for)\\s+(?:my\\s+|new\\s+|all\\s+|the\\s+|every\\s+)*playlists?$")];
            if (so.done.count > had) return YES;
            so.text = text;
        }
        if (u.anyVersion) return [self say:@"New playlists already may have remixes and live versions."];
        u.anyVersion = YES;
        return [self did:@"New playlists: remixes and live versions too" on:YTMUAskSettings undo:^{ u.anyVersion = NO; }];
    }
    // How many are new to them.
    if (Matches(t, @"\\bnew\\s+(?:songs?|music|ones|to\\s+me)\\b|\\bsongs?\\s+(?:that\\s+are\\s+)?new\\s+to\\s+me\\b")) {
        double was = u.newShare, to = Group(FirstMatch(@"\\b(\\d{1,3})\\s*(?:%|percent)", t), 1, t).doubleValue / 100;
        if (to <= 0 && Matches(t, @"\\bhalf\\b")) to = 0.5;
        if (to <= 0 && Matches(t, @"\\bmore\\b")) to = was + 0.2;
        if (to <= 0 && Matches(t, @"\\b(?:less|fewer)\\b")) to = was - 0.2;
        if (to <= 0 && Matches(t, @"\\b(?:only|all|just)\\s+new\\b")) to = 1;
        if (to <= 0) return NO;
        u.newShare = lround(to * 100) / 100.0;
        if (fabs(u.newShare - was) < 0.005) { u.newShare = was; return [self say:[NSString stringWithFormat:@"New playlists: %.0f%% new to you already.", was * 100]]; }
        return [self did:[NSString stringWithFormat:@"New playlists: %.0f%% new to you", u.newShare * 100] on:YTMUAskSettings undo:^{ u.newShare = was; }];
    }
    // How many songs. Not "at most 2 songs by one artist": that's a rule.
    NSInteger n = Group(FirstMatch(@"\\b(\\d{1,3})\\s+(?:songs?|tracks?)\\b", t), 1, t).integerValue;
    if (!n || (Matches(t, @"\\b(?:by|artists?|from|no\\s+more|at\\s+(?:most|least)|max\\w*)\\b") && !Matches(t, @"\\bfrom\\s+now\\s+on\\b|\\bby\\s+default\\b"))) return NO;
    NSInteger was = u.songs;
    u.songs = n;
    if (u.songs == was) return [self say:[NSString stringWithFormat:@"New playlists: %ld songs already.", (long)was]];
    if (u.songs != n) [self say:u.songs < n ? @"100 is the most." : @"5 is the fewest."];
    return [self did:[NSString stringWithFormat:@"New playlists: %ld songs", (long)u.songs] on:YTMUAskSettings undo:^{ u.songs = was; }];
}

// The switch some words are about.
- (NSString *)switchIn:(NSString *)t name:(NSString **)name page:(NSString **)page {
    NSString *what = nil;
    *page = YTMUAskSettings;
    if (Matches(t, @"\\b(?:smooth|(?:song|smooth)\\s+(?:changes?|transitions?)|transitions?|cross\\s*-?fad(?:e|es|ing)|auto\\s*-?mix|mixing|blending)\\b")) { what = YTMUAskSongChanges; *name = @"Smooth song changes"; }
    else if (Matches(t, @"\\b(?:musicx|top|sparkle|star)\\s+(?:button|icon)\\b|\\bthe\\s+button\\b")) { what = YTMUAskTopButton; *name = @"The Musicx button"; }
    else if (Matches(t, @"\\banaly[sz](?:e|es|ing|is)\\b")) {
        BOOL self_ = Matches(t, @"\\b(?:by\\s+(?:itself|yourself)|automatically|auto|on\\s+its\\s+own|new\\s+songs)\\b");
        what = self_ ? YTMUAskAutoAnalyze : YTMUAskAnalysis; *name = self_ ? @"Analyzing by itself" : @"The analysis"; *page = YTMUAskLibrary;
    }
    return what;
}

- (NSString *)stateOf:(NSString *)what on:(BOOL)on {
    if ([what isEqualToString:YTMUAskAnalysis]) return on ? @"running" : @"paused";
    return [what isEqualToString:YTMUAskTopButton] ? (on ? @"shown" : @"hidden") : on ? @"on" : @"off";
}

// "What's playing", "who sings this".
- (BOOL)nowPlaying:(NSString *)t {
    if (!Matches(t, @"^(?:what'?s|what\\s+is|which\\s+song\\s+is|what\\s+song\\s+is|who\\s+(?:sings|is\\s+singing|made|is)|who'?s)\\s+(?:playing|this|the\\s+song\\s+(?:that'?s\\s+)?playing|on|singing)(?:\\s+(?:song|track|artist|singer|(?:right\\s+)?now|playing))*$")) return NO;
    YTMUTrack *song = [self.hands playing];
    if (!song) return [self say:@"Nothing is playing right now."];
    [self songs:@[song] notes:nil title:song.title];
    return [self say:[NSString stringWithFormat:@"“%@” by %@.", song.title, song.artist]];
}

// "Are song changes on", "is learning on", "am I listening privately", "how far is the analysis".
- (BOOL)state:(NSString *)t {
    if (Matches(t, @"\\banaly[sz]\\w*\\b")) return [self say:[self.hands analysisNote]];
    if (!Matches(t, @"^(?:is|are|am|do|does)\\b")) return NO;
    if (Matches(t, @"\\b(?:privately|private|incognito)\\b")) {
        NSTimeInterval until = [YTMUListenLog privateUntil], at = [self time];
        return [self say:until > at ? [@"You're listening privately. " stringByAppendingString:Capital(YTMUPrivateNote(until, at))] : @"You're not listening privately."];
    }
    if (Matches(t, @"\\blearn(?:ing)?\\b")) return [self say:[YTMUListenLog isEnabled] ? @"Musicx learns from how you listen." : @"Musicx doesn't learn from how you listen."];
    NSString *name = nil, *page = nil, *what = [self switchIn:t name:&name page:&page];
    if (!what) return NO;
    return [self say:[NSString stringWithFormat:@"%@ %@ %@.", name, [what isEqualToString:YTMUAskSongChanges] ? @"are" : @"is", [self stateOf:what on:[self.hands isOn:what]]]];
}

- (BOOL)setting:(NSString *)t {
    if (Matches(t, @"^(?:what|which|how|who|why|is|are)\\b")) return NO;
    NSInteger to = Matches(t, @"\\b(?:turn(?:ed)?|switch(?:ed)?|set|keep)\\b.*\\boff\\b|\\boff$|\\b(?:disable|stop|hide|pause|no\\s+(?:more\\s+)?|don'?t|do\\s+not|remove|kill)\\b") ? 0
        : Matches(t, @"\\b(?:turn(?:ed)?|switch(?:ed)?|set|keep)\\b.*\\bon\\b|\\bon$|\\b(?:enable|start|show|resume|continue|carry\\s+on|bring\\s+back|unhide)\\b") ? 1 : -1;
    if (to < 0) return NO;
    // "Stop learning from how I listen."
    if (Matches(t, @"\\blearn(?:ing)?\\b") && !Matches(t, @"\\bwords?\\b")) {
        if ([YTMUListenLog isEnabled] == (to == 1)) return [self say:to ? @"It already learns from how you listen." : @"It already doesn't learn from how you listen."];
        [YTMUListenLog setEnabled:to == 1];
        return [self did:to ? @"Learns from how you listen" : @"No longer learns from how you listen" on:YTMUAskListening undo:^{ [YTMUListenLog setEnabled:to != 1]; }];
    }
    NSString *name = nil, *page = nil, *what = [self switchIn:t name:&name page:&page];
    if (!what) return NO;
    id<YTMUAskHands> hands = self.hands;
    BOOL changes = [what isEqualToString:YTMUAskSongChanges];
    NSString *state = [self stateOf:what on:to == 1];
    if ([hands isOn:what] == (to == 1)) return [self say:[NSString stringWithFormat:@"%@ %@ already %@.", name, changes ? @"are" : @"is", state]];
    [hands set:what on:to == 1];
    if (Matches(t, @"\\b(?:tonight|today|until|till|for\\s+(?:now|\\d+|an?|the))\\b")) [self say:[NSString stringWithFormat:@"%@ %@ %@ until you change it back.", name, changes ? @"stay" : @"stays", state]];
    return [self did:[NSString stringWithFormat:@"%@: %@", name, state] on:page undo:^{ [hands set:what on:to != 1]; }];
}

- (BOOL)theAI:(NSString *)t {
    NSString *(^nameOf)(NSString *) = ^NSString *(NSString *p) { return [p isEqualToString:YTMUAIProviderGemini] ? @"Gemini" : [p isEqualToString:YTMUAIProviderClaude] ? @"Claude" : @"Your phone"; };
    NSString *was = [YTMUAIClient provider];
    if (Matches(t, @"^(?:how\\s+(?:many|much)\\b.*\\brequests?\\b|is\\s+(?:the\\s+ai|gemini|claude)\\s+(?:working|on|ok(?:ay)?)|which\\s+ai\\b|what\\s+ai\\b)")) {
        if ([was isEqualToString:YTMUAIProviderDevice]) return [self say:@"No AI is in use: your phone does it all."];
        NSString *why = [YTMUAIClient whyNotWorking], *model = [YTMUAIClient modelName];
        return [self say:[NSString stringWithFormat:@"%@: %@ today.%@", model, YTMUCounted((NSUInteger)[YTMUAIClient requestsTodayFor:was], @"request", @"requests"), why ? [@" " stringByAppendingString:why] : @""]];
    }
    if (Asks(t)) return Matches(t, @"\\b(?:api\\s+)?keys?\\b") && [self say:@"Keys are added and changed on the AI tab, under Keys."];
    // Who steps in when it can't answer.
    NSString *who = Group(FirstMatch(@"\\blet\\s+(claude|gemini|my\\s+phone|the\\s+phone)\\s+(?:take\\s+over|step\\s+in|answer|do\\s+it|stand\\s+in)\\b|", t), 1, t).lowercaseString;
    if (who) {
        BOOL on = ![who hasSuffix:@"phone"], had = [YTMUAIClient otherTakesOver];
        if (on && ![who isEqualToString:@"claude"] == [was isEqualToString:YTMUAIProviderGemini]) return [self say:[nameOf(was) stringByAppendingString:@" is the one in use already."]];
        if (on && ![who isEqualToString:@"claude"] ? ![YTMUAIClient geminiKey].length : on && ![YTMUAIClient claudeKey].length) return [self say:[NSString stringWithFormat:@"There's no %@ key yet. Add one on the AI tab first.", Capital(who)]];
        [YTMUAIClient setOtherTakesOver:on];
        return [self did:[Capital(who) isEqualToString:@"My phone"] || !on ? @"Your phone takes over when the AI can't answer" : [NSString stringWithFormat:@"%@ takes over when %@ can't answer", Capital(who), nameOf(was)] on:YTMUAskAI undo:^{ [YTMUAIClient setOtherTakesOver:had]; }];
    }
    BOOL no = Matches(t, @"^(?:don'?t|do\\s+not|stop|never)\\b");
    if (Matches(t, @"\\b(?:send|sending|describe|describing|share)\\b.*\\bsongs?\\b") && Matches(t, @"\\b(?:ai|gemini|claude|google|it|send|sending)\\b") && Matches(t, @"^(?:don'?t|do\\s+not|stop|never|let|allow|send)\\b")) {
        BOOL had = [YTMUAIClient mayDescribeSongs];
        if (had == !no) return [self say:no ? @"The AI already doesn't get your songs." : @"The AI already may describe your songs."];
        [YTMUAIClient setMayDescribeSongs:!no];
        return [self did:no ? @"The AI no longer describes your songs" : @"The AI may describe your songs" on:YTMUAskAI undo:^{ [YTMUAIClient setMayDescribeSongs:had]; }];
    }
    if (Matches(t, @"\\bnam(?:e|ing)\\b.*\\bplaylists?\\b") && Matches(t, @"^(?:don'?t|do\\s+not|stop|never|let|allow)\\b")) {
        BOOL had = [YTMUAIClient mayNamePlaylists];
        if (had == !no) return [self say:no ? @"The AI already doesn't name your playlists." : @"The AI already may name your playlists."];
        [YTMUAIClient setMayNamePlaylists:!no];
        return [self did:no ? @"The AI no longer names your playlists" : @"The AI may name your playlists" on:YTMUAskAI undo:^{ [YTMUAIClient setMayNamePlaylists:had]; }];
    }
    NSString *use = Group(FirstMatch(@"^(?:use|switch(?:\\s+(?:back\\s+)?to)?|change(?:\\s+(?:the\\s+ai|it))?\\s+to|only\\s+use|go\\s+with)\\s+(?:only\\s+|just\\s+)?(?:the\\s+)?(gemini|google|claude|opus|sonnet|haiku|(?:my\\s+)?phone|no\\s+ai)(?:\\s+(?:ai|model|instead|only|alone|for\\s+the\\s+ai|again))*$", t), 1, t).lowercaseString;
    if (!use && Matches(t, @"^(?:turn|switch)\\s+(?:off\\s+the\\s+ai|the\\s+ai\\s+off)$|^(?:stop\\s+using|don'?t\\s+use|no)\\s+(?:the\\s+|any\\s+)?ai$")) use = @"phone";
    if (!use) return NO;
    NSString *model = nil, *title = nil, *hadModel = [YTMUAIClient model];
    for (NSDictionary *m in [YTMUAIClient availableModels]) if ([[m[@"title"] lowercaseString] containsString:[@"claude " stringByAppendingString:use]]) { model = m[@"id"]; title = Without(m[@"title"], @"\\s*\\(.*$"); }
    NSString *to = model || [use isEqualToString:@"claude"] ? YTMUAIProviderClaude : [use isEqualToString:@"gemini"] || [use isEqualToString:@"google"] ? YTMUAIProviderGemini : YTMUAIProviderDevice;
    if (![to isEqualToString:YTMUAIProviderDevice] && !([to isEqualToString:YTMUAIProviderClaude] ? [YTMUAIClient claudeKey] : [YTMUAIClient geminiKey]).length)
        return [self say:[NSString stringWithFormat:@"There's no %@ key yet. Add one on the AI tab first.", nameOf(to)]];
    if ([to isEqualToString:was] && (!model || [model isEqualToString:hadModel])) return [self say:[NSString stringWithFormat:@"%@ is the one in use already.", title ?: nameOf(to)]];
    if (model) [YTMUAIClient setModel:model];
    [YTMUAIClient setProvider:to];
    NSString *say = [to isEqualToString:YTMUAIProviderDevice] ? @"Only your phone reads what you ask" : [NSString stringWithFormat:@"%@ reads what you ask", title ?: nameOf(to)];
    return [self did:say on:YTMUAskAI undo:^{ if (model && hadModel) [YTMUAIClient setModel:hadModel]; [YTMUAIClient setProvider:was]; }];
}

#pragma mark - The cards of the start screen

static NSString *Called(NSArray<YTMUCard *> *cards) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (YTMUCard *c in cards) [names addObject:[NSString stringWithFormat:@"“%@”", c.name]];
    return And(names);
}

// Those with that name; without one, those with these words in theirs.
static NSArray<YTMUCard *> *CardsNamed(NSString *words, NSArray<YTMUCard *> *among) {
    NSString *name = Norm(words);
    NSMutableArray<YTMUCard *> *same = [NSMutableArray array], *with = [NSMutableArray array];
    for (YTMUCard *c in among) {
        NSString *its = Norm(c.name);
        if ([its isEqualToString:name]) [same addObject:c];
        else if (name.length && [[NSString stringWithFormat:@" %@ ", its] rangeOfString:[NSString stringWithFormat:@" %@ ", name]].location != NSNotFound) [with addObject:c];
    }
    return same.count ? same : with;
}

- (BOOL)cards:(NSString *)t {
    if (!Matches(t, @"\\bcards?\\b")) return NO;
    YTMUCards *cards = [self.place personal:[YTMUCards class]];
    NSArray<YTMUCard *> *hidden = [cards.hidden arrayByAddingObjectsFromArray:cards.less];
    if (Matches(t, @"\\bhidden\\b|\\bdid\\s+i\\s+hide\\b") && !Matches(t, @"^(?:bring|unhide|restore|show\\s+all|hide|remove|delete)\\b"))
        return [self say:hidden.count ? [NSString stringWithFormat:@"Hidden: %@. Say “bring back the %@ card” to see one again.", Called(hidden), hidden.firstObject.name] : @"No cards are hidden."];
    NSString *end = @"\\s+cards?(?:\\s+(?:again|any\\s*more|back|there|on\\s+top|at\\s+the\\s+top|(?:from|on|in)\\s+.+))*$";
    NSString *(^after)(NSString *) = ^NSString *(NSString *verb) {
        NSString *name = Group(FirstMatch([NSString stringWithFormat:@"^(?:%@)\\s+(?:me\\s+)?(.+?)%@", verb, end], t), 1, t);
        return name ? Bare(Without(name, @"^(?:(?:the|my|that|this|your|any)\\s+)+")) : nil;
    };
    NSString *no = @"don'?t|do\\s+not|never|stop", *name = nil;
    // Back again.
    BOOL again = Matches(t, @"\\bagain$") || !Matches(t, @"^show\\b");
    if ((name = after(@"bring\\s+back|bring|unhide|show|restore")) && again) {
        if (!hidden.count) return [self say:@"No cards are hidden."];
        BOOL all = Matches(name, @"^(?:all|every|everything|hidden)\\b");
        NSArray<YTMUCard *> *these = all ? hidden : CardsNamed(name, hidden), *less = cards.less;
        if (!these.count) return [self say:[NSString stringWithFormat:@"No hidden card is called “%@”. Hidden: %@.", name, Called(hidden)]];
        for (YTMUCard *c in these) [cards bringBack:c];
        return [self did:[NSString stringWithFormat:@"%@ may be among your cards again", Called(these)] on:YTMUAskSettings undo:^{
            for (YTMUCard *c in these.reverseObjectEnumerator) if ([less containsObject:c]) [cards lessLike:c]; else [cards hide:c];
        }];
    }
    NSMutableArray<YTMUCard *> *there = [cards.kept mutableCopy] ?: [NSMutableArray array];
    for (YTMUCardRow *r in cards.rows) for (YTMUCard *c in r.cards) if (![[there valueForKey:@"key"] containsObject:c.key]) [there addObject:c];
    BOOL (^none)(NSString *) = ^BOOL(NSString *called) { return [self say:[NSString stringWithFormat:@"No card is called “%@”.", called]]; };
    if ((name = after([NSString stringWithFormat:@"(?:%@)\\s+(?:keep(?:ing)?|pin(?:ning)?)|unpin", no]))) {
        YTMUCard *c = CardsNamed(name, cards.kept).firstObject;
        if (!c) return none(name);
        [cards letGo:c];
        return [self did:[NSString stringWithFormat:@"“%@” isn't kept on top any more", c.name] on:YTMUAskSettings undo:^{ [cards keep:c]; }];
    }
    if ((name = after(@"keep|pin"))) {
        YTMUCard *c = CardsNamed(name, there).firstObject;
        if (!c) return none(name);
        if ([cards.kept containsObject:c]) return [self say:[NSString stringWithFormat:@"“%@” is on top already.", c.name]];
        [cards keep:c];
        return [self did:[NSString stringWithFormat:@"“%@” stays on top of your cards", c.name] on:YTMUAskSettings undo:^{ [cards letGo:c]; }];
    }
    BOOL fewer = (name = Group(FirstMatch(@"^(?:fewer|less)\\s+(?:cards\\s+)?like\\s+(?:the\\s+|my\\s+)?(.+?)(?:\\s+cards?)?$", t), 1, t) ?: after(@"fewer|less")) != nil;
    if (!fewer) name = after([NSString stringWithFormat:@"hide|remove|delete|get\\s+rid\\s+of|(?:%@)\\s+show(?:ing)?", no]);
    if (name) {
        // "The pop card" is one, "all pop cards" are all with it.
        BOOL all = !fewer && Matches(name, @"^(?:all|every)\\b");
        NSArray<YTMUCard *> *these = CardsNamed(Without(name, @"^(?:all|every)(?:\\s+of)?(?:\\s+(?:the|my))?\\s*"), there);
        if (all && Matches(name, @"^(?:all|every)(?:\\s+of)?(?:\\s+(?:the|my))?$")) return [self say:@"Name the ones to hide, like “hide the techno card”."];
        if (all) {
            NSMutableArray<YTMUCard *> *with = [these mutableCopy];
            NSString *word = Norm(Without(name, @"^(?:all|every)(?:\\s+of)?(?:\\s+(?:the|my))?\\s*"));
            for (YTMUCard *c in there) if (![with containsObject:c] && [[NSString stringWithFormat:@" %@ ", Norm(c.name)] rangeOfString:[NSString stringWithFormat:@" %@ ", word]].location != NSNotFound) [with addObject:c];
            these = with;
        } else if (these.count > 1) these = @[these.firstObject];
        if (!these.count) return none(name);
        NSArray<YTMUCard *> *kept = cards.kept;
        for (YTMUCard *c in these) if (fewer) [cards lessLike:c]; else [cards hide:c];
        return [self did:[NSString stringWithFormat:fewer ? @"Fewer cards like %@" : these.count == 1 ? @"%@ isn't shown again" : @"%@ aren't shown again", Called(these)] on:YTMUAskSettings undo:^{
            for (YTMUCard *c in these) if ([kept containsObject:c]) [cards keep:c]; else [cards bringBack:c];
        }];
    }
    if ((name = after(@"play|make|open"))) {
        YTMUCard *c = CardsNamed(name, there).firstObject;
        if (!c) return none(name);
        if (!c.words.length) return [self say:[NSString stringWithFormat:@"Tap ▶ on “%@” on the start screen.", c.name]];
        self.answer.make = c.words;
        return YES;
    }
    return NO;
}

#pragma mark - Forgetting

- (BOOL)forget:(NSString *)t {
    NSString *what = Group(FirstMatch(@"^(?:forget|erase|delete|clear|wipe)\\s+(?:about\\s+)?(.+)$", t), 1, t);
    if (!what || Matches(what, @"^(?:the|my)\\s+(?:rule|word)s?\\b")) return NO;
    YTMUListenLog *log = self.log;
    NSString *sure = nil, *say = nil;
    void (^act)(void) = nil;
    NSMutableString *rest = [what mutableCopy];
    YTMUAskTime *when = [self timeIn:rest];
    NSTextCheckingResult *m = FirstMatch(@"\\b(?:the\\s+)?(?:last|past)\\s+(?:(\\d+|few)\\s+)?(hour|minute)s?\\b", what);
    if (m) {
        NSInteger n = [Group(m, 1, what) isEqualToString:@"few"] ? 3 : MAX(1, Group(m, 1, what).integerValue);
        BOOL hours = [Group(m, 2, what).lowercaseString isEqualToString:@"hour"];
        NSTimeInterval from = [self time] - n * (hours ? 3600 : 60);
        NSString *span = n == 1 ? (hours ? @"the last hour" : @"the last minute") : [NSString stringWithFormat:@"the last %ld %@", (long)n, hours ? @"hours" : @"minutes"];
        sure = [NSString stringWithFormat:@"Forget %@?", span]; say = [@"Forgot " stringByAppendingString:span];
        act = ^{ [log forgetFrom:from to:DBL_MAX]; };
    } else if (when.name.length) {
        NSTimeInterval from = when.from, to = when.to;
        if (when.first >= 0) return [self say:@"It can forget a whole day, the last hours, an artist or a song."];
        sure = [NSString stringWithFormat:@"Forget what you played %@?", when.name]; say = [NSString stringWithFormat:@"Forgot what you played %@", when.name];
        act = ^{ [log forgetFrom:from to:to]; };
    } else if (Matches(what, @"^(?:everything|(?:all(?:\\s+of)?\\s+)?my\\s+(?:whole\\s+|entire\\s+)?(?:listening(?:\\s+history)?|listens|history|plays)|what\\s+you\\s+(?:know|learned|learnt)\\b.*(?:listen|me))")) {
        sure = @"Forget everything Musicx learned from your listening?"; say = @"Forgot everything it learned from your listening";
        act = ^{ [log reset]; };
    } else {
        NSString *name = Bare(Without(what, @"^(?:that\\s+)?(?:i\\s+)?(?:(?:ever\\s+)?(?:listened\\s+to|played|heard|listen\\s+to)\\s+)?(?:the\\s+(?:song|artist)\\s+)?"));
        NSString *artist = [self artistNamed:name];
        YTMUTrack *song = artist ? nil : [self songNamed:name];
        NSArray<NSString *> *ids = artist ? [[self songsBy:artist] valueForKey:@"videoId"] : song ? @[song.videoId] : @[];
        if (!ids.count) return Matches(t, @"^forget\\b") ? [self say:[NSString stringWithFormat:@"“%@” isn't something it has seen you play.", name]] : NO;
        NSString *shown = artist ?: song.title;
        sure = [NSString stringWithFormat:@"Forget that you listened to “%@”?", shown]; say = [NSString stringWithFormat:@"Forgot that you listened to “%@”", shown];
        act = ^{ [log forgetSongs:ids]; };
    }
    if (self.answer.sure) return [self say:@"One thing to forget at a time."];
    self.answer.sure = [sure stringByAppendingString:@" This can't be undone. Your YouTube Music history stays."];
    self.answer.sureButton = @"Forget";
    self.answer.act = ^YTMUAskDone *{
        act();
        YTMUAskDone *d = [YTMUAskDone new];
        d.text = say; d.page = YTMUAskListening;
        return d;
    };
    return YES;
}

#pragma mark - A detail of a song

- (BOOL)correct:(NSString *)t {
    NSTextCheckingResult *m = FirstMatch(@"^(?:the\\s+song\\s+)?(.+?)\\s+(?:is|was|are|has|came)\\s+(.+)$", t);
    // The title may have an "is" of its own.
    YTMUTrack *song = nil; NSString *rest = nil;
    for (NSTextCheckingResult *is in AllMatches(@"\\s+(?:is|was|are|has|came)\\s+", t)) {
        YTMUTrack *s = [self songNamed:Without([t substringToIndex:is.range.location], @"^the\\s+song\\s+")];
        if (s) { song = s; rest = [t substringFromIndex:is.range.location]; }
    }
    if (!m || !song) return NO;
    NSString *what = nil, *say = nil; id value = nil;
    NSString *said = Without(rest, @"^\\s*(?:is|was|are|has|came)\\s+(?:actually\\s+|really\\s+|in\\s+|a\\s+|an\\s+)*");
    NSInteger year = FirstInt(rest, @"\\b(?:out(?:\\s+in)?|from|in|released(?:\\s+in)?)\\s+((?:19|20)\\d{2})$", 1), speed = FirstInt(rest, @"\\b(\\d{2,3})\\s*(?:bpm|beats\\s+(?:a|per)\\s+minute)$", 1);
    NSString *code = [YTMUVocabulary languages][Norm(Without(said, @"\\s+(?:song|track)$"))];
    if (year) { what = YTMUFixYear; value = @(year); say = [NSString stringWithFormat:@"from %ld", (long)year]; }
    else if (speed >= 40 && speed <= 220) { what = YTMUFixSpeed; value = @(speed); say = [NSString stringWithFormat:@"%ld BPM", (long)speed]; }
    else if (Matches(rest, @"\\b(?:sung\\s+)?by\\s+(?:a\\s+)?(?:wom[ae]n|females?|girls?|lady)(?:\\s+singers?)?$")) { what = YTMUFixSinger; value = @"female"; say = @"sung by a woman"; }
    else if (Matches(rest, @"\\b(?:sung\\s+)?by\\s+(?:a\\s+)?(?:m[ae]n|males?|guys?|boys?)(?:\\s+singers?)?$")) { what = YTMUFixSinger; value = @"male"; say = @"sung by a man"; }
    else if (Matches(rest, @"\\b(?:instrumental|no\\s+(?:words|vocals|singing|lyrics))$")) { what = YTMUFixSinger; value = @"none"; say = @"nobody sings"; }
    else if (code) { what = YTMUFixLanguage; value = code; say = [YTMUVibeInterpreter languageName:code].capitalizedString; }
    if (!what) return NO;
    id was = [self.shelf songFor:song.videoId].features.fixed[what];
    id<YTMUAskHands> hands = self.hands;
    [hands fix:what of:song to:value];
    return [self did:[NSString stringWithFormat:@"“%@”: %@", song.title, say] on:YTMUAskLibrary undo:^{ [hands fix:what of:song to:was]; }];
}

#pragma mark - Questions about their library

- (YTMUAskTest)testIn:(NSMutableString *)text says:(NSMutableArray<NSString *> *)says {
    // Each thing asked for is added to the ones before.
    __block YTMUAskTest all = nil;
    void (^add)(YTMUAskTest) = ^(YTMUAskTest test) {
        YTMUAskTest before = all;
        all = !before ? test : ^NSInteger(YTMUShelfSong *s) {
            NSInteger was = before(s), is = was ? test(s) : 0;
            return !is ? 0 : MIN(was, is);
        };
    };
    BOOL (^has)(NSString *) = ^BOOL(NSString *p) { return BlankAll(text, p); };
    void (^place)(NSString *, NSString *, NSString *) = ^(NSString *pattern, NSString *key, NSString *say) {
        if (!has(pattern)) return;
        [says addObject:say];
        NSString *kind = [key substringToIndex:MIN((NSUInteger)2, key.length)];
        add(^NSInteger(YTMUShelfSong *s) {
            if ([s.places containsObject:key]) return 1;
            if ([key isEqualToString:@"liked"] || [kind isEqualToString:@"m:"]) return 0;
            if ([kind isEqualToString:@"f:"]) return s.felt ? 0 : -1;
            for (NSString *p in s.places) if ([p hasPrefix:kind]) return 0;
            return [kind isEqualToString:@"w:"] && [s.places containsObject:@"l:none"] ? 0 : -1;
        });
    };
    place(@"\\b(?:that\\s+)?(?:(?:i|did\\s+i|have\\s+i)\\s+)?liked?\\b.*\\b(?:but\\s+)?(?:(?:have\\s+|i\\s+)*never\\s+(?:play(?:ed)?|listen(?:ed)?(?:\\s+to)?|heard)|(?:haven'?t|not)\\s+(?:ever\\s+)?played)\\b", @"m:unplayed", @"liked and never played");
    place(@"\\b(?:never\\s+played|not\\s+played|unplayed)\\b", @"m:unplayed", @"liked and never played");
    place(@"\\b(?:(?:did\\s+)?i\\s+)?liked?\\b", @"liked", @"liked");
    NSInteger most = 0, least = 0;
    if ([YTMURequestParts eachIn:text most:&most least:&least]) {
        YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
        q.maxSeconds = most; q.minSeconds = least;
        [says addObject:q.eachText];
        add(^NSInteger(YTMUShelfSong *s) {
            NSInteger d = (NSInteger)(s.track.duration ?: s.features.duration);
            return !d ? -1 : (!most || d <= most) && (!least || d >= least);
        });
    }
    // Years: "from the 90s", "from 2021", "between 1990 and 1995", "before 2000".
    __block NSInteger from = 0, to = 0;
    ReplaceAll(text, @"\\b(?:between|from)\\s+((?:19|20)\\d{2})\\s+(?:and|to|until|-)\\s+((?:19|20)\\d{2})\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) { from = Group(m, 1, src).integerValue; to = Group(m, 2, src).integerValue; return @" "; });
    ReplaceAll(text, @"\\b(?:from\\s+)?(?:before|older\\s+than)\\s+((?:19|20)\\d{2})\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) { to = Group(m, 1, src).integerValue - 1; return @" "; });
    ReplaceAll(text, @"\\b(?:from\\s+)?(?:after|since|newer\\s+than)\\s+((?:19|20)\\d{2})\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) { from = Group(m, 1, src).integerValue + ([[Group(m, 0, src) lowercaseString] containsString:@"since"] ? 0 : 1); return @" "; });
    ReplaceAll(text, @"\\b(?:(?:from|in|of)\\s+)?(?:the\\s+)?((?:19|20)?[0-9]0)'?s\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) {
        NSInteger d = Group(m, 1, src).integerValue;
        from = d >= 1900 ? d : d >= 30 ? 1900 + d : 2000 + d; to = from + 9; return @" ";
    });
    if (!from && !to) ReplaceAll(text, @"\\b(?:(?:from|in|of)\\s+)?((?:19|20)\\d{2})\\b", ^NSString *(NSTextCheckingResult *m, NSString *src) { from = to = Group(m, 1, src).integerValue; return @" "; });
    if (from || to) {
        NSInteger a = from, b = to;
        [says addObject:a && b == a + 9 && a % 10 == 0 ? [NSString stringWithFormat:@"from the %lds", (long)a] : a && a == b ? [NSString stringWithFormat:@"from %ld", (long)a]
                       : a && b ? [NSString stringWithFormat:@"from %ld to %ld", (long)a, (long)b] : a ? [NSString stringWithFormat:@"from %ld or later", (long)a] : [NSString stringWithFormat:@"from before %ld", (long)b + 1]];
        add(^NSInteger(YTMUShelfSong *s) { NSInteger y = s.features.cameOut; return y <= 0 ? -1 : (!a || y >= a) && (!b || y <= b); });
    }
    place(@"\\b(?:sung\\s+by\\s+|by\\s+|with\\s+)?(?:wom[ae]n|females?|girls?)(?:\\s+(?:singers?|vocals?|singing))?\\b", @"w:female", @"sung by women");
    place(@"\\b(?:sung\\s+by\\s+|by\\s+|with\\s+)?(?:m[ae]n|males?|guys?)(?:\\s+(?:singers?|vocals?|singing))?\\b", @"w:male", @"sung by men");
    place(@"\\b(?:instrumentals?|without\\s+(?:words|lyrics|vocals|singing)|(?:with|have)\\s+no\\s+(?:words|lyrics|vocals|singing))\\b", @"l:none", @"instrumental");
    place(@"\\b(?:sad|melancholic)\\b", @"f:sad", @"sad");
    place(@"\\b(?:happy|cheerful)\\b", @"f:happy", @"happy");
    place(@"\\b(?:calm|chill|relaxing|mellow)\\b", @"f:calm", @"calm");
    place(@"\\b(?:energetic|high[\\s-]energy|full\\s+of\\s+energy|hype|intense)\\b", @"f:wild", @"full of energy");
    place(@"\\bslow\\b", @"s:slow", @"slow");
    place(@"\\bfast\\b", @"s:fast", @"fast");
    // Whose they are.
    NSString *by = Group(FirstMatch(@"\\b(?:by|from)\\s+(.+)$", text), 1, text), *artist = by ? [self artistNamed:by] : nil;
    if (!artist && Bare(Without(text, @"\\b(?:songs?|music|tracks?)\\b")).length > 2) { by = Without(text, @"\\b(?:songs?|music|tracks?)\\b"); artist = [self artistNamed:by]; if (artist) [text setString:@" "]; }
    else if (artist) BlankAll(text, @"\\b(?:by|from)\\s+.+$");
    // Languages, then kinds of music.
    if (!artist) {
        NSDictionary<NSString *, NSString *> *languages = [YTMUVocabulary languages];
        NSMutableArray<NSString *> *codes = [NSMutableArray array];
        for (NSTextCheckingResult *m in AllMatches(@"[\\p{L}-]+", [text copy])) {
            NSString *code = languages[[[text substringWithRange:m.range] lowercaseString]];
            if (!code) continue;
            if (![codes containsObject:code]) [codes addObject:code];
            Blank(text, m.range);
        }
        if (codes.count) {
            NSMutableArray *names = [NSMutableArray array];
            for (NSString *c in codes) [names addObject:[YTMUVibeInterpreter languageName:c].capitalizedString ?: c];
            [says addObject:[names componentsJoinedByString:@" or "]];
            add(^NSInteger(YTMUShelfSong *s) { NSString *l = YTMUWordsOf(s.features); return !l ? -1 : [codes containsObject:l]; });
        }
        NSString *rest = nil;
        NSArray<NSString *> *genres = [YTMUVocabulary genresAskedIn:text rest:&rest];
        if (genres.count) {
            [text setString:rest ?: @""];
            [says addObject:[genres componentsJoinedByString:@" or "]];
            add(^NSInteger(YTMUShelfSong *s) {
                if (!s.features.kinds.count) return -1;
                for (NSString *g in genres) if (YTMUGenreMatches(s.features.kinds, g)) return 1;
                return 0;
            });
        }
    } else {
        NSString *n = Norm(artist);
        [says addObject:[@"by " stringByAppendingString:artist]];
        self.answer.artists = @[artist];
        add(^NSInteger(YTMUShelfSong *s) { return [YTMUVibeInterpreter normalizedName:n occursIn:Norm(s.track.artist)]; });
    }
    return all;
}

- (BOOL)counted:(NSString *)t {
    NSTextCheckingResult *m = FirstMatch(@"^(how\\s+many|how\\s+much|which|what|do\\s+i\\s+have(?:\\s+any)?|(?:show|list|find)(?:\\s+me)?|(?:give|get|open)(?:\\s+me)?(?:\\s+all)?(?:\\s+of)?(?=\\s+my\\b)|(?:all\\s+)?(?:of\\s+)?(?=my\\s+[\\p{L}\\p{N}\\s-]*\\bsongs?\\b))\\s*(.*)$", t);
    NSMutableString *rest = [Group(m, 2, t) mutableCopy];
    if (!rest || !Matches(rest, @"\\b(?:songs?|tracks?|music)\\b") || Matches(t, @"\\b(?:skip\\w*|most|top|often|times|long|lately|recently|a\\s+while|(?:did|have)\\s+i\\s+(?:ever\\s+)?(?:play|listen|hear|skip|add)\\w*|requests?|today|yesterday|tonight|last\\s+(?:night|week|month|year)|this\\s+(?:week|month|morning|evening))\\b") ||
        (Matches(t, @"\\bdo\\s+i\\s+(?:play|listen)") )) return NO;
    BlankAll(rest, @"\\b(?:that\\s+)?(?:came|come)\\s+out\\b|\\breleased\\b");
    BlankAll(rest, @"\\b(?:do|did|have)\\s+i\\s+(?:have|got|own|save[d]?)\\b|\\b(?:in|from|of)\\s+my\\s+(?:library|music|collection|songs?)\\b|\\bare\\s+(?:there|in\\s+there)\\b|\\bi\\s+(?:have|own|got)\\b|\\bof\\s+(?:my|the|mine)\\b|\\b(?:that\\s+)?(?:are|is)\\b");
    if (!self.shelf) return [self say:@"Musicx hasn't read your music yet. Try again in a moment."];
    NSMutableArray<NSString *> *says = [NSMutableArray array];
    // The oldest, the fastest: the list in that order.
    NSString *most = Group(FirstMatch(@"\\b(oldest|newest|latest|fastest|slowest)\\b", rest), 1, rest).lowercaseString;
    if (most && Matches(t, @"^(?:what|which|show|list|find|give|get|my)\\b")) {
        BlankAll(rest, @"\\b(?:oldest|newest|latest|fastest|slowest|'?s|\\d+)\\b");
        YTMUAskTest of = [self testIn:rest says:says];
        if (Bare(Without(rest, kSmall)).length) return NO;
        BOOL year = Matches(most, @"^(?:oldest|newest|latest)$");
        YTMUShelfOrder order = [most isEqualToString:@"oldest"] ? YTMUShelfOldest : year ? YTMUShelfNewest : [most isEqualToString:@"fastest"] ? YTMUShelfFastest : YTMUShelfSlowest;
        NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
        NSMutableArray<NSString *> *notes = [NSMutableArray array];
        for (YTMUShelfSong *s in [self.shelf songsIn:@[] search:nil order:order]) {
            if ((of && of(s) != 1) || (year ? s.features.cameOut <= 0 : s.features.tempo <= 0) || songs.count >= 10) continue;
            [songs addObject:s.track];
            [notes addObject:[self.shelf noteFor:s in:@[] order:order] ?: s.track.artist ?: @""];
        }
        if (!songs.count) return [self say:@"That isn't known yet for your songs. It will be once your library is analyzed."];
        [self songs:songs notes:notes title:[Capital(most) stringByAppendingString:@" songs"]];
        return [self say:[NSString stringWithFormat:@"“%@” by %@ is the %@ it knows of.", songs[0].title, songs[0].artist, most]];
    }
    NSTextCheckingResult *two = FirstMatch(@"\\bmore\\s+(.+?)(?:\\s+songs?)?\\s+(?:or|than)\\s+(.+?)(?:\\s+songs?)?$", rest);
    if (two) {
        NSMutableArray<NSArray *> *counts = [NSMutableArray array];
        for (NSUInteger i = 1; i <= 2; i++) {
            NSMutableString *side = [Group(two, i, rest) mutableCopy];
            YTMUAskTest is = [self testIn:side says:says];
            if (!is || Bare(Without(side, kSmall)).length) return NO;
            NSUInteger n = 0;
            for (YTMUShelfSong *s in self.shelf.songs) n += is(s) == 1;
            [counts addObject:@[@(n), says.lastObject]];
        }
        if ([counts[1][0] compare:counts[0][0]] == NSOrderedDescending) [counts exchangeObjectAtIndex:0 withObjectAtIndex:1];
        self.answer.artists = @[];
        return [self say:[NSString stringWithFormat:@"%@ %@, %@ %@.", counts[0][0], counts[0][1], counts[1][0], counts[1][1]]];
    }
    YTMUAskTest test = [self testIn:rest says:says];
    BlankAll(rest, kSmall);
    NSUInteger total = self.shelf.songs.count;
    if (Bare(rest).length) {
        // Something it can't tell of a song by counting: it may still find some.
        if (!Matches(t, @"\\bmy\\b|^(?:how|which|what|do)\\b")) return NO;
        self.answer.artists = @[];
NSString *make = Without(t, @"^(?:how\\s+many|which|what(?:'s)?|do\\s+i\\s+have(?:\\s+any)?|(?:show|list|find|give|get|open)(?:\\s+me)?(?:\\s+all)?)\\s+(?:(?:of|are|is|my|the)\\s+)*|\\s+(?:do\\s+i\\s+have|are\\s+there|in\\s+my\\s+library)$");
        if (!Known([YTMUVibeInterpreter localInterpret:make sources:YTMULibrarySourceBoth])) return NO;
        self.answer.make = make;
        return [self say:[NSString stringWithFormat:@"Musicx can't count “%@”, but it can make a playlist of songs like that.", Bare(Squash(rest))]];
    }
    if (!test) {
        [self songs:@[] notes:nil title:nil];
        return [self say:[NSString stringWithFormat:@"You have %@, %@ of them liked.", YTMUCounted(total, @"song", @"songs"), YTMUCounted([self.shelf countOf:@"liked"], @"", @"")].copy];
    }
    NSMutableArray<YTMUTrack *> *are = [NSMutableArray array];
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    NSUInteger n = 0, unsure = 0;
    for (YTMUShelfSong *s in self.shelf.songs) {
        NSInteger is = test(s);
        if (is < 0) unsure++;
        if (is <= 0) continue;
        n++;
        [are addObject:s.track];
        [notes addObject:[self.shelf noteFor:s in:@[] order:YTMUShelfPlayed] ?: s.track.artist ?: @""];
    }
    NSString *what = And(says);
    [self songs:are notes:notes title:Capital(says.count == 1 && !Matches(what, @"^(?:from|by|sung|up|liked|full)\\b|longer$|each$") ? [what stringByAppendingString:@" songs"] : [@"Songs " stringByAppendingString:what])];
    [self say:n ? [NSString stringWithFormat:@"%@ of your %@ %@ %@.", YTMUCounted(n, @"", @""), YTMUCounted(total, @"song", @"songs"), n == 1 ? @"is" : @"are", what]
                : [NSString stringWithFormat:@"None of your %@ are %@.", YTMUCounted(total, @"song", @"songs"), what]];
    if (unsure) [self say:[NSString stringWithFormat:@"For %@ more it isn't known yet.", YTMUCounted(unsure, @"", @"")]];
    return YES;
}

#pragma mark - Questions about their listening

- (YTMUAskTime *)timeIn:(NSMutableString *)text {
    YTMUAskTime *w = [YTMUAskTime new];
    w.to = DBL_MAX; w.first = w.last = -1; w.name = @"";
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSTimeInterval at = [self time];
    NSDate *today = [NSDate dateWithTimeIntervalSince1970:at];
    NSTimeInterval (^clock)(NSInteger, NSInteger) = ^NSTimeInterval(NSInteger day, NSInteger hour) {
        NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:today];
        c.day += day; c.hour = hour;
        return [cal dateFromComponents:c].timeIntervalSince1970;
    };
    NSArray<NSString *> *days = @[@"sunday", @"monday", @"tuesday", @"wednesday", @"thursday", @"friday", @"saturday"];
    NSString *const kMany = @"(\\d{1,3}|an?|one|two|three|four|five|six|seven|few|couple(?:\\s+of)?)";
    NSInteger (^many)(NSString *) = ^NSInteger(NSString *n) {
        NSDictionary *words = @{@"a": @1, @"an": @1, @"one": @1, @"two": @2, @"couple": @2, @"three": @3, @"few": @3, @"four": @4, @"five": @5, @"six": @6, @"seven": @7};
        return n.integerValue ?: [words[[n.lowercaseString componentsSeparatedByString:@" "].firstObject] integerValue];
    };
    NSInteger weekday = [cal components:NSCalendarUnitWeekday fromDate:today].weekday - 1;
    NSTextCheckingResult *day = FirstMatch(@"\\b(?:on\\s+|last\\s+|this\\s+)*(sun|mon|tues|wednes|thurs|fri|satur)day\\b", text), *ago = FirstMatch([NSString stringWithFormat:@"\\b(?:a\\s+)?%@\\s+(hour|day|week)s?\\s+ago\\b", kMany], text);
    NSTextCheckingResult *past = FirstMatch([NSString stringWithFormat:@"\\b(?:in\\s+)?(?:the\\s+)?(?:last|past)\\s+(?:%@\\s+)?(hour|day|week|month)s\\b|\\b(?:in\\s+)?(?:the\\s+)?(?:last|past)\\s+(hour)\\b", kMany], text);
    if (day) {
        NSString *name = [[Group(day, 1, text) lowercaseString] stringByAppendingString:@"day"];
        NSInteger back = (weekday - (NSInteger)[days indexOfObject:name] + 7) % 7 ?: 7;
        Blank(text, day.range);
        w.from = clock(-back, 0); w.to = clock(1 - back, 0); w.name = [@"on " stringByAppendingString:name.capitalizedString];
    } else if (BlankAll(text, @"\\b(?:(?:on|at|over)\\s+)?(?:the\\s+|this\\s+|last\\s+)*weekend\\b")) {
        NSInteger back = weekday == 6 ? 0 : weekday + 1; // since Saturday
        w.from = clock(-back, 0); w.to = clock(2 - back, 0); w.name = @"at the weekend";
    } else if (ago) {
        NSInteger n = many(Group(ago, 1, text));
        NSString *unit = Group(ago, 2, text).lowercaseString;
        BOOL hours = [unit isEqualToString:@"hour"];
        NSInteger back = [unit isEqualToString:@"week"] ? 7 * n : n;
        w.name = [NSString stringWithFormat:@"%@ %@%@ ago", n == 1 ? (hours ? @"an" : @"a") : @(n).stringValue, unit, n == 1 ? @"" : @"s"];
        Blank(text, ago.range);
        if (hours) { w.from = at - (n + 0.5) * 3600; w.to = at - (n - 0.5) * 3600; w.name = [@"around " stringByAppendingString:w.name]; }
        else { w.from = clock(-back, 0); w.to = clock(1 - back, 0); }
    } else if (past) {
        NSString *unit = (Group(past, 2, text) ?: Group(past, 3, text)).lowercaseString;
        NSInteger n = many(Group(past, 1, text) ?: @"") ?: (Group(past, 3, text) ? 1 : 3);
        w.from = [unit isEqualToString:@"hour"] ? at - n * 3600 : clock(1 - n * ([unit isEqualToString:@"day"] ? 1 : [unit isEqualToString:@"week"] ? 7 : 30), 0);
        w.name = n == 1 ? [@"in the last " stringByAppendingString:unit] : [NSString stringWithFormat:@"in the last %ld %@s", (long)n, unit];
        Blank(text, past.range);
    }
    else if (BlankAll(text, @"\\blast\\s+night\\b")) { w.from = clock(-1, 18); w.to = clock(0, 6); w.name = @"last night"; }
    else if (BlankAll(text, @"\\b(?:tonight|this\\s+evening)\\b")) { w.from = clock(0, 17); w.name = @"tonight"; }
    else if (BlankAll(text, @"\\bthis\\s+morning\\b")) { w.from = clock(0, 5); w.to = clock(0, 12); w.name = @"this morning"; }
    else if (BlankAll(text, @"\\bthis\\s+afternoon\\b")) { w.from = clock(0, 12); w.to = clock(0, 17); w.name = @"this afternoon"; }
    else if (BlankAll(text, @"\\b(?:today|so\\s+far\\s+today)\\b")) { w.from = clock(0, 0); w.name = @"today"; }
    else if (BlankAll(text, @"\\byesterday\\b")) { w.from = clock(-1, 0); w.to = clock(0, 0); w.name = @"yesterday"; }
    else if (BlankAll(text, @"\\b(?:this|the\\s+last|the\\s+past|last|past)\\s+(?:week|7\\s+days|seven\\s+days)\\b")) { w.from = clock(-6, 0); w.name = @"in the last 7 days"; }
    else if (BlankAll(text, @"\\b(?:this|the\\s+last|the\\s+past|last|past)\\s+(?:month|4\\s+weeks|30\\s+days)\\b|\\blately\\b|\\brecently\\b")) { w.from = clock(-27, 0); w.name = @"in the last 4 weeks"; }
    else if (BlankAll(text, @"\\bthis\\s+year\\b")) { NSDateComponents *y = [NSDateComponents new]; y.year = [cal components:NSCalendarUnitYear fromDate:today].year; y.month = 1; y.day = 1; w.from = [cal dateFromComponents:y].timeIntervalSince1970; w.name = @"this year"; }
    BlankAll(text, @"\\b(?:ever|of\\s+all\\s+time|all\\s+time|in\\s+total|overall)\\b");
    // Hours of the day.
    NSString *hour = @"(\\d{1,2})(?::\\d{2})?\\s*(am|pm|a\\.m\\.|p\\.m\\.)?";
    NSInteger (^read)(NSString *, NSString *, NSInteger) = ^NSInteger(NSString *n, NSString *half, NSInteger after) {
        NSInteger h = n.integerValue % 24;
        if (half.length) return h % 12 + ([half.lowercaseString hasPrefix:@"p"] ? 12 : 0);
        if (h == 0 || h > 12) return h;
        if (after < 0) return h >= 5 ? h % 12 + 12 : h; // "after 10" is in the evening
        for (NSInteger k = 1; k < 24; k++) if (((after + k) % 24) % 12 == h % 12) return (after + k) % 24;
        return h;
    };
    NSTextCheckingResult *m = FirstMatch([NSString stringWithFormat:@"\\b(?:between|from)\\s+%@\\s+(?:and|to|until|-)\\s+%@(?!\\d)", hour, hour], text);
    NSString *hours = nil;
    if (m) {
        w.first = read(Group(m, 1, text), Group(m, 2, text), -1);
        w.last = read(Group(m, 3, text), Group(m, 4, text), w.first);
        hours = [NSString stringWithFormat:@"between %@ and %@", Squash([Group(m, 1, text) stringByAppendingFormat:@" %@", Group(m, 2, text) ?: @""]), Squash([Group(m, 3, text) stringByAppendingFormat:@" %@", Group(m, 4, text) ?: @""])];
    } else if ((m = FirstMatch([NSString stringWithFormat:@"\\bafter\\s+%@(?!\\d)", hour], text))) {
        w.first = read(Group(m, 1, text), Group(m, 2, text), -1); w.last = w.first < 5 ? 5 : 4;
        hours = [NSString stringWithFormat:@"after %@", Squash([Group(m, 1, text) stringByAppendingFormat:@" %@", Group(m, 2, text) ?: @""])];
    } else if ((m = FirstMatch(w.name.length ? @"\\b(?:in\\s+the\\s+|at\\s+)?(mornings?|afternoons?|evenings?|nights?)\\b" : @"\\b(?:(?:in\\s+the|at|during\\s+the|every)\\s+)(mornings?|afternoons?|evenings?|nights?)\\b", text))) {
        NSString *part = Group(m, 1, text).lowercaseString;
        BOOL morning = [part hasPrefix:@"morn"], noon = [part hasPrefix:@"after"], evening = [part hasPrefix:@"even"];
        w.first = morning ? 5 : noon ? 12 : evening ? 17 : 21; w.last = morning ? 12 : noon ? 17 : evening ? 21 : 5;
        hours = morning ? @"in the morning" : noon ? @"in the afternoon" : evening ? @"in the evening" : @"at night";
    }
    if (m) { Blank(text, m.range); w.name = w.name.length ? [NSString stringWithFormat:@"%@ %@", w.name, hours] : hours; }
    return w;
}

- (YTMUListening *)listeningIn:(YTMUAskTime *)when { return [self listeningIn:when only:nil]; }

// only: of these songs in their library; nil for all they played.
- (YTMUListening *)listeningIn:(YTMUAskTime *)when only:(YTMUAskTest)test {
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *names = [NSMutableDictionary dictionary];
    for (YTMUTrack *t in self.named) if (t.videoId.length && t.title.length) names[t.videoId] = @[t.title, t.artist ?: @""];
    NSMutableArray *plays = [NSMutableArray array];
    for (NSDictionary *p in [self.log allPlays]) if ([p isKindOfClass:[NSDictionary class]] && [p[@"t"] isKindOfClass:[NSNumber class]] && [when has:[p[@"t"] doubleValue]]) {
        YTMUShelfSong *song = test ? [self.shelf songFor:p[@"v"]] : nil;
        if (!test || (song && test(song) == 1)) [plays addObject:p];
    }
    return [[YTMUListening alloc] initWithPlays:plays names:names older:@{} now:[self time]];
}

static NSString *In(YTMUAskTime *w) { return w.name.length ? [@" " stringByAppendingString:w.name] : @""; }

- (BOOL)nothing:(YTMUAskTime *)when {
    if (![self.log allPlays].count) return [self say:@"Musicx hasn't seen you listen to anything yet. It learns as you play."];
    return [self say:[NSString stringWithFormat:@"Musicx saw nothing you really listened to%@.", In(when)]];
}

- (BOOL)listened:(NSString *)t {
    NSMutableString *rest = [t mutableCopy];
    YTMUAskTime *when = [self timeIn:rest];
    NSString *q = Squash(rest);

    if (Matches(q, @"\\bskip(?:ped|ping)?\\b") && Matches(q, @"^(?:which|what|(?:show|list|find)(?:\\s+me)?|(?:all\\s+)?(?:the\\s+|my\\s+)?songs?)\\b")) {
        NSCountedSet *skips = [NSCountedSet set], *real = [NSCountedSet set];
        for (NSDictionary *p in [self.log allPlays]) {
            NSString *vid = [p isKindOfClass:[NSDictionary class]] ? p[@"v"] : nil, *kind = vid ? p[@"k"] : nil;
            if (!vid || ![kind isKindOfClass:[NSString class]] || ![when has:[p[@"t"] doubleValue]]) continue;
            if ([kind isEqualToString:@"skip"]) [skips addObject:vid];
            else if ([kind isEqualToString:@"full"] || [kind isEqualToString:@"partial"]) [real addObject:vid];
        }
        NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
        for (YTMUTrack *s in self.named) if ([skips countForObject:s.videoId] >= 2 && [skips countForObject:s.videoId] >= 2 * [real countForObject:s.videoId]) [songs addObject:s];
        [songs sortUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) { return [@([skips countForObject:b.videoId]) compare:@([skips countForObject:a.videoId])]; }];
        if (!songs.count) return [self say:[NSString stringWithFormat:@"There's no song you keep skipping%@.", In(when)]];
        NSMutableArray *notes = [NSMutableArray array];
        for (YTMUTrack *s in songs) [notes addObject:[NSString stringWithFormat:@"%@ · skipped %@", s.artist ?: @"", Times([skips countForObject:s.videoId])]];
        [self songs:songs notes:notes title:@"Songs I skip"];
        return [self say:songs.count == 1 ? @"There's one you mostly skip:" : [NSString stringWithFormat:@"You mostly skip these %lu:", (unsigned long)songs.count]];
    }

    if (Matches(t, @"\\b(?:haven'?t|have\\s+not|didn'?t)\\s+(?:i\\s+)?(?:play(?:ed)?|hear(?:d)?|listen(?:ed)?(?:\\s+to)?)\\b.*\\b(?:while|long|ages|lately|recently|forever)\\b|\\bforgotten\\s+(?:songs?|favou?rites?)\\b")) {
        for (YTMUStart *s in [YTMUStart startsFrom:[self.log listening] library:[self.shelf.songs valueForKey:@"track"] ?: @[] now:[self time]]) {
            if (s.kind != YTMUStartForgotten || !s.songs.count) continue;
            [self songs:s.songs notes:nil title:s.title];
            return [self say:@"You loved these, and haven't played them in a while:"];
        }
        return [self say:@"There's nothing you loved and stopped playing, as far as Musicx has seen."];
    }

    // One song or artist: how often, and when last.
    NSString *const kHeard = @"(?:play(?:ed)?|listen(?:ed)?(?:\\s+to)?|hear(?:d)?)";
    NSTextCheckingResult *m = FirstMatch([NSString stringWithFormat:@"^(?:how\\s+(?:often|many\\s+times|much)\\s+)?(?:did|do|have|had)\\s+i\\s+%@\\s+(.+)$", kHeard], q);
    BOOL last = NO;
    if (!m) {
        m = FirstMatch([NSString stringWithFormat:@"^when\\s+(?:did|have|was\\s+the\\s+last\\s+time)\\s+i\\s+(?:last\\s+)?%@\\s+(?:to\\s+)?(.+?)(?:\\s+last|\\s+the\\s+last\\s+time)?$", kHeard], q);
        last = m != nil;
    }
    // A song may have a time in its name: "how often did I play Yesterday".
    NSTextCheckingResult *whole = m ? nil : FirstMatch([NSString stringWithFormat:@"^(?:how\\s+(?:often|many\\s+times|much)\\s+(?:did|do|have)|when\\s+did|did|have)\\s+i\\s+(?:last\\s+|ever\\s+)?%@\\s+(.+)$", kHeard], t);
    YTMUTrack *named = whole ? [self songNamed:Group(whole, 1, t)] : nil;
    if (named) { YTMUAskTime *ever = [YTMUAskTime new]; ever.to = DBL_MAX; ever.first = -1; ever.name = @""; return [self oneOf:named artist:nil last:Matches(t, @"^when\\b") in:ever]; }
    if (m) {
        NSString *name = Bare(Group(m, 1, q));
        NSString *artist = [self artistNamed:name];
        YTMUTrack *song = artist ? nil : [self songNamed:name];
        if (artist || song) return [self oneOf:song artist:artist last:last in:when];
        NSTextCheckingResult *two = FirstMatch(@"^more\\s+(.+?)\\s+(?:or|than)\\s+(.+)$", name);
        if (two) return [self mostly:[YTMUVocabulary languages][Norm(Group(two, 1, name))] ? @"l:" : @"g:" in:when];
        if (!Matches(name, @"^(?:music|songs?|it|this|that|anything|something)\\b")) return [self say:[NSString stringWithFormat:@"“%@” isn't something it has seen you play.", name]];
    }

    if (Matches(q, @"^(?:what\\s+do\\s+you\\s+know\\s+about\\s+(?:me|my\\s+(?:taste|music|listening))|describe\\s+my\\s+taste|what(?:'s|\\s+is)\\s+my\\s+taste|what\\s+(?:kind\\s+of\\s+)?(?:music\\s+)?do\\s+i\\s+like)$")) {
        NSArray<NSArray *> *artists = [[self listeningIn:when] artistsSince:0 limit:3];
        if (!artists.count) return [self nothing:when];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSArray *a in artists) [names addObject:a[0]];
        self.answer.artists = names;
        [self say:[NSString stringWithFormat:@"You listen to %@ the most.", And(names)]];
        [self mostly:@"l:" in:when]; [self mostly:@"g:" in:when];
        return YES;
    }
    if (Matches(q, @"^(?:what|which)\\b.*\\b(?:languages?|genres?|kinds?|styles?|types?)\\b") && Matches(q, @"\\b(?:listen\\w*|play\\w*|hear\\w*|like|top|favou?rite|most)\\b")) {
        if ([self mostly:Matches(q, @"\\blanguages?\\b") ? @"l:" : @"g:" in:when]) return YES;
        return [self.log allPlays].count ? [self say:@"That isn't known yet for what you play. It will be once your library is analyzed."] : [self nothing:when];
    }

    BOOL plays = Matches(q, @"\\b(?:listen\\w*|play\\w*|hear\\w*)\\b"), top = plays || Matches(q, @"\\b(?:top|favou?rite|most)\\b");
    BOOL long_ = (plays && Matches(q, @"^how\\s+(?:long|much|many\\s+(?:hours|minutes))\\b")) || Matches(q, @"^(?:my\\s+)?listening\\s+time$");
    BOOL time = Matches(q, @"^(?:when|what\\s+time)\\b.*\\bdo\\s+i\\s+(?:usually\\s+|mostly\\s+)?(?:listen|play)");
    BOOL who = top && Matches(q, @"^(?:who\\b|who'?s\\b|(?:which|what|what'?s)\\s+(?:(?:is|are|my|top|favou?rite|most\\s+played)\\s+)*(?:artists?|singers?|bands?)\\b|(?:(?:show|list)(?:\\s+me)?\\s+)?(?:my\\s+)?(?:top|favou?rite|most\\s+played)\\s+(?:\\d+\\s+)?(?:artists?|singers?|bands?))");
    BOOL artists = Matches(q, @"^how\\s+many\\s+(?:different\\s+)?(?:artists?|singers?|bands?)\\b") && plays, count = !artists && plays && Matches(q, @"^how\\s+many\\b.*\\bsongs?\\b");
    BOOL what = top && Matches(q, @"^(?:what'?s?|which|songs?\\s+(?:that\\s+)?i|(?:(?:show|list)(?:\\s+me)?\\s+)?(?:my\\s+)?(?:top|most\\s+played|favou?rite)\\s+(?:\\d+\\s+)?songs?)\\b");
    if (!long_ && !time && !who && !artists && !count && !what) return NO;
    // Everything they said has to be read: "at my birthday party" isn't left out without a word.
    NSMutableString *more = [q mutableCopy];
    BOOL latest = (what || who) && BlankAll(more, @"\\b(?:last|just|latest|before\\s+this)\\b");
    BlankAll(more, @"\\b(?:who'?s?|what'?s?|which|when|how|long|much|many|often|hours?|minutes?|do|did|have|has|am|been|i'?m|i'?ve|me|most(?:ly)?|top|favou?rite|play(?:ed|ing)?|listen(?:ed|ing)?|hear(?:d|ing)?|artists?|singers?|bands?|usually|different|so|far|show|list|lot|time|number|on|for|at|day|\\d+)\\b");
    YTMUAskTest test = nil;
    if (Bare(Without(more, kSmall)).length) {
        test = [self testIn:more says:[NSMutableArray array]];
        NSString *artist = test ? nil : [self artistNamed:Without(more, kSmall)];
        if (artist) { [more setString:[@"by " stringByAppendingString:artist]]; test = [self testIn:more says:[NSMutableArray array]]; }
        if (!test || Bare(Without(more, kSmall)).length) { self.answer.artists = @[]; return NO; }
    }
    YTMUListening *l = [self listeningIn:when only:test];
    NSArray<NSArray *> *all = [l artistsSince:0 limit:NSUIntegerMax];
    if (!all.count) return [self nothing:when];
    NSString *first = all.firstObject[0];
    NSUInteger times = 0;
    for (NSArray *a in all) times += [a[1] unsignedIntegerValue];
    if (time) {
        YTMUDayPart part = l.favouritePart;
        return part == YTMUDayPartNone ? [self nothing:when] : [self say:[NSString stringWithFormat:@"Mostly %@.", @[@"at night", @"in the morning", @"in the afternoon", @"in the evening"][part]]];
    }
    if (long_) return [self say:[NSString stringWithFormat:@"%@%@, most of it %@.", [YTMUListening timeOf:[l secondsIn:YTMUPeriodAll]], In(when), first]];
    if (artists) return [self say:[NSString stringWithFormat:@"You listened to %@%@, %@ the most.", YTMUCounted(all.count, @"artist", @"artists"), In(when), first]];
    NSArray<YTMUTrack *> *songs = latest ? [self latestIn:when only:test] : [l songsSince:0 by:nil limit:who ? 5 : count ? NSUIntegerMax : 25];
    if (!songs.count) return [self nothing:when];
    NSMutableArray *notes = [NSMutableArray array];
    for (YTMUTrack *s in songs) [notes addObject:[NSString stringWithFormat:@"%@ · %@", s.artist ?: @"", latest ? [self dayOf:[self lastOf:s.videoId in:when]] : Times(s.playCount)]];
    [self songs:songs notes:notes title:Squash([latest ? @"Played last " : @"Most played " stringByAppendingString:when.name])];
    if (latest) return [self say:who ? [NSString stringWithFormat:@"%@, with “%@”.", songs[0].artist, songs[0].title] : [NSString stringWithFormat:@"“%@”, %@. The last ones you played:", songs[0].title, [self dayOf:[self lastOf:songs[0].videoId in:when]]]];
    if (count) return [self say:[NSString stringWithFormat:@"%@%@, played %@ in all.", YTMUCounted(songs.count, @"song", @"songs"), In(when), Times(times)]];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSArray *a in all) if (names.count < 5) [names addObject:a[0]];
    self.answer.artists = names;
    if (who) {
        NSArray *next = names.count > 1 ? [names subarrayWithRange:NSMakeRange(1, MIN(names.count, (NSUInteger)3) - 1)] : @[];
        [self say:[NSString stringWithFormat:@"%@%@, %@.%@", first, In(when), Times([all.firstObject[1] unsignedIntegerValue]), next.count ? [NSString stringWithFormat:@" Then %@.", And(next)] : @""]];
    } else if ([all.firstObject[1] unsignedIntegerValue] * 2 >= times) [self say:[NSString stringWithFormat:@"Mostly %@%@.", first, In(when)]];
    return [self say:songs.count == 1 ? @"This one came up the most:" : @"These came up the most:"];
}

static BOOL IsReal(NSDictionary *p) {
    return [p isKindOfClass:[NSDictionary class]] && [p[@"v"] isKindOfClass:[NSString class]] && ([p[@"k"] isEqual:@"full"] || [p[@"k"] isEqual:@"partial"]) && ![p[@"y"] boolValue];
}

- (NSTimeInterval)lastOf:(NSString *)videoId in:(YTMUAskTime *)when {
    NSTimeInterval latest = 0;
    for (NSDictionary *p in [self.log allPlays]) if (IsReal(p) && [p[@"v"] isEqualToString:videoId] && [when has:[p[@"t"] doubleValue]]) latest = MAX(latest, [p[@"t"] doubleValue]);
    return latest;
}

- (NSArray<YTMUTrack *> *)latestIn:(YTMUAskTime *)when only:(YTMUAskTest)test {
    NSArray<YTMUTrack *> *songs = [[self listeningIn:when only:test] songsSince:0 by:nil limit:NSUIntegerMax];
    NSMutableDictionary<NSString *, NSNumber *> *at = [NSMutableDictionary dictionary];
    for (YTMUTrack *s in songs) at[s.videoId] = @([self lastOf:s.videoId in:when]);
    songs = [songs sortedArrayUsingComparator:^NSComparisonResult(YTMUTrack *a, YTMUTrack *b) { return [at[b.videoId] compare:at[a.videoId]]; }];
    return songs.count > 10 ? [songs subarrayWithRange:NSMakeRange(0, 10)] : songs;
}

- (BOOL)oneOf:(YTMUTrack *)song artist:(NSString *)artist last:(BOOL)last in:(YTMUAskTime *)when {
    NSSet *ids = [NSSet setWithArray:artist ? [[self songsBy:artist] valueForKey:@"videoId"] : @[song.videoId]];
    NSUInteger n = 0; NSTimeInterval latest = 0;
    for (NSDictionary *p in [self.log allPlays]) {
        if (!IsReal(p) || ![ids containsObject:p[@"v"]] || ![when has:[p[@"t"] doubleValue]]) continue;
        n++; latest = MAX(latest, [p[@"t"] doubleValue]);
    }
    NSString *shown = artist ?: song.title;
    if (artist) self.answer.artists = @[artist];
    else [self songs:@[song] notes:nil title:song.title];
    if (!n) return [self say:[NSString stringWithFormat:@"Musicx hasn't seen you play %@%@.", shown, In(when)]];
    if (last) return [self say:[NSString stringWithFormat:@"You last played %@ %@.", shown, [self dayOf:latest]]];
    return [self say:[NSString stringWithFormat:@"You played %@ %@%@.", shown, Times(n), In(when)]];
}

// "Mostly Tamil (62%), then English." kind: "l:" languages, "g:" kinds of music. NO when it isn't known.
- (BOOL)mostly:(NSString *)kind in:(YTMUAskTime *)when {
    NSCountedSet<NSString *> *plays = [NSCountedSet set];
    NSUInteger known = 0;
    for (NSDictionary *p in [self.log allPlays]) {
        if (!IsReal(p) || ![when has:[p[@"t"] doubleValue]]) continue;
        BOOL any = NO;
        for (NSString *key in [self.shelf songFor:p[@"v"]].places) if ([key hasPrefix:kind]) { [plays addObject:key]; any = YES; }
        known += any;
    }
    if (!known) return NO;
    NSArray<NSString *> *keys = [plays.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult r = [@([plays countForObject:b]) compare:@([plays countForObject:a])];
        return r != NSOrderedSame ? r : [a compare:b];
    }];
    NSMutableArray<NSString *> *next = [NSMutableArray array];
    for (NSString *k in keys) if (k != keys[0] && next.count < 2) [next addObject:[YTMUShelf nameOf:k]];
    return [self say:[NSString stringWithFormat:@"Mostly %@%@ (%.0f%%)%@.", [YTMUShelf nameOf:keys[0]], In(when), 100.0 * [plays countForObject:keys[0]] / known,
                      next.count ? [@", then " stringByAppendingString:And(next)] : @""]];
}

// "yesterday at 3:12 PM", "on 4 December".
- (NSString *)dayOf:(NSTimeInterval)t {
    NSMutableString *any = [@"today" mutableCopy];
    NSTimeInterval today = [self timeIn:any].from;
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:t];
    NSDateFormatter *f = [NSDateFormatter new];
    if (t >= today - 86400) {
        f.dateStyle = NSDateFormatterNoStyle; f.timeStyle = NSDateFormatterShortStyle;
        return [NSString stringWithFormat:@"%@ at %@", t >= today ? @"today" : @"yesterday", [f stringFromDate:date]];
    }
    f.dateStyle = NSDateFormatterLongStyle; f.timeStyle = NSDateFormatterNoStyle;
    return [@"on " stringByAppendingString:[f stringFromDate:date]];
}

#pragma mark - What to offer

- (NSArray<NSString *> *)ideas {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSArray<YTMUShelfRow *> *languages = [self.shelf rowsBy:YTMUShelfByLanguage];
    for (YTMUShelfRow *r in languages) if (r.count >= 2 && ![r.key isEqualToString:@"l:none"] && ![r.key isEqualToString:@"l:en"]) { [out addObject:[NSString stringWithFormat:@"How many songs are %@?", r.name]]; break; }
    if ([[self.log listening] songsSince:0 by:nil limit:1].count) [out addObject:@"Who do I listen to most?"];
    NSCountedSet *skips = [NSCountedSet set];
    for (NSDictionary *p in [self.log allPlays]) if ([p isKindOfClass:[NSDictionary class]] && [p[@"k"] isEqual:@"skip"] && p[@"v"]) [skips addObject:p[@"v"]];
    for (id v in skips) if ([skips countForObject:v] >= 3) { [out addObject:@"Songs I always skip"]; break; }
    if ([YTMUListenLog privateUntil] <= [self time]) [out addObject:@"Listen privately until tomorrow morning"];
    BOOL remixes = NO;
    for (YTMUNever *n in self.taste.never) remixes = remixes || [Norm(n.name) hasPrefix:@"remix"];
    if (!remixes) [out addObject:@"Never play remixes"];
    [out addObject:[self.hands isOn:YTMUAskSongChanges] ? @"Turn off smooth song changes" : @"Turn on smooth song changes"];
    return out;
}

@end
