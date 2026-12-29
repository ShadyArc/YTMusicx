#import "YTMUStart.h"
#import "YTMUMadeLists.h"
#import "YTMUSongCopies.h"
#import "YTMUVibeInterpreter.h"

static const NSUInteger kLeast = 5, kMost = 30; // songs of one

@interface YTMUStart ()
@property (nonatomic, readwrite) YTMUStartKind kind;
@property (nonatomic, copy, readwrite) NSString *name, *note, *words;
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *songs, *among;
@property (nonatomic, readwrite) YTMUDayPart dayPart;
@property (nonatomic, readwrite) YTMUFromAct act;
@property (nonatomic, readwrite) NSUInteger more;
@property (nonatomic, copy, readwrite) NSString *playlist;
@property (nonatomic, copy, readwrite) YTMUVibeQuery *(^reads)(NSUInteger, BOOL *);
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *without;
@property (nonatomic, readwrite) BOOL likeThem;
@property (nonatomic, copy) YTMUVibeQuery *asked;
@property (nonatomic, copy) NSArray<YTMUTrack *> *(^loads)(NSError **error);
@property (nonatomic, readwrite) BOOL inOrder;
@property (nonatomic, copy) NSArray<NSString *> *artists; // or the song, for YTMUStartSong
@end

@implementation YTMUStart

+ (YTMUStart *)kind:(YTMUStartKind)kind name:(NSString *)name note:(NSString *)note title:(NSString *)title {
    YTMUStart *s = [YTMUStart new];
    s.kind = kind; s.name = name; s.note = note; s.title = title;
    s.dayPart = YTMUDayPartNone;
    return s;
}

+ (YTMUStart *)kind:(YTMUStartKind)kind name:(NSString *)name note:(NSString *)note title:(NSString *)title songs:(NSArray<YTMUTrack *> *)songs {
    if (songs.count < kLeast) return nil;
    YTMUStart *s = [self kind:kind name:name note:note title:title];
    s.songs = songs;
    return s;
}

// Liked, and not played for two months or more, as far as anyone saw.
static NSUInteger Forgotten(NSArray<YTMUTrack *> *library, NSTimeInterval now) {
    const double long_ = 60 * 86400;
    NSUInteger n = 0;
    for (YTMUTrack *t in library) {
        if (![t.source isEqualToString:@"liked"] || t.replayRank || (t.recentRank && t.recentRank <= 200) || now - t.likedSince < long_) continue;
        if (now - [[YTMUListenLog shared] statsFor:t.videoId].lastFull < long_) continue;
        n++;
    }
    return n;
}

+ (NSArray<YTMUStart *> *)startsFrom:(YTMUListening *)listening library:(NSArray<YTMUTrack *> *)library now:(NSTimeInterval)now {
    NSMutableArray<YTMUStart *> *out = [NSMutableArray array];
    void (^add)(YTMUStart *) = ^(YTMUStart *s) { if (s) [out addObject:s]; };

    NSUInteger loved = Forgotten(library, now);
    if (loved >= kLeast) add([self kind:YTMUStartForgotten name:@"Forgotten" note:[NSString stringWithFormat:@"%lu you loved", (unsigned long)loved] title:@"Forgotten favourites"]);

    YTMUDayPart part = listening.favouritePart;
    if (part != YTMUDayPartNone) {
        NSString *name = @[@"Nights", @"Mornings", @"Afternoons", @"Evenings"][(NSUInteger)part];
        YTMUStart *s = [self kind:YTMUStartDayPart name:name note:@"What you play then" title:[@"My " stringByAppendingString:name.lowercaseString]
                            songs:[listening songsMostlyIn:part limit:kMost]];
        s.dayPart = part;
        add(s);
    }

    // Liked before this month: not new to them, whenever Musicx first saw it played.
    NSMutableSet<NSString *> *known = [NSMutableSet set];
    for (YTMUTrack *t in library) if ([t.source isEqualToString:@"liked"] && now - t.likedSince > 30 * 86400 && t.videoId) [known addObject:t.videoId];
    add([self kind:YTMUStartNew name:@"New to you" note:@"This month" title:@"New to me" songs:[listening newSongs:kMost known:known]]);

    NSString *month = nil;
    NSArray<YTMUTrack *> *songs = [listening songsOfMonth:&month limit:kMost];
    if (month) add([self kind:YTMUStartMonth name:month note:[NSString stringWithFormat:@"In %lu songs", (unsigned long)songs.count] title:[@"My " stringByAppendingString:month] songs:songs]);
    return out;
}

+ (YTMUStart *)repeatOf:(NSArray<YTMUTrack *> *)songs {
    return [self kind:YTMUStartRepeat name:@"On repeat" note:nil title:@"On repeat" songs:songs];
}

+ (YTMUStart *)these:(NSArray<YTMUTrack *> *)songs title:(NSString *)title {
    if (!songs.count) return nil;
    YTMUStart *s = [self kind:YTMUStartThese name:title note:nil title:title];
    s.songs = songs;
    return s;
}

+ (YTMUStart *)bestOf:(NSString *)artist {
    YTMUStart *s = [self kind:YTMUStartBest name:[NSString stringWithFormat:@"The best of %@, for you", artist] note:@"What you play most, and songs you missed"
                        title:[@"The best of " stringByAppendingString:artist]];
    s.artists = @[artist];
    return s;
}

+ (YTMUStart *)alike:(NSString *)artist {
    YTMUStart *s = [self kind:YTMUStartAlike name:@"Artists who sound like them" note:@"Yours, and new ones" title:[@"Like " stringByAppendingString:artist]];
    s.artists = @[artist];
    s.words = [NSString stringWithFormat:@"songs like %@", artist];
    return s;
}

+ (YTMUStart *)likeSong:(YTMUTrack *)song {
    NSString *title = nil;
    [YTMUSongCopies decorationsOf:song.title artist:song.artist base:&title]; // without "(Official Video)"
    if (!title.length) title = song.title ?: @"";
    YTMUStart *s = [self kind:YTMUStartSong name:@"Songs like this one" note:nil title:[@"Like " stringByAppendingString:title]];
    NSString *by = [song.artist componentsSeparatedByString:@" · "].firstObject; // without the album
    s.artists = @[by.length ? [NSString stringWithFormat:@"%@ by %@", title, by] : title];
    s.words = [@"songs like " stringByAppendingString:s.artists.firstObject];
    return s;
}

+ (YTMUStart *)blendOf:(NSString *)artist with:(NSString *)other {
    YTMUStart *s = [self kind:YTMUStartBlend name:@"Blend with another artist" note:nil title:[NSString stringWithFormat:@"%@ + %@", artist, other]];
    s.artists = @[artist, other];
    return s;
}

+ (YTMUStart *)playlist:(NSString *)name songs:(NSArray<YTMUTrack *> *)songs act:(YTMUFromAct)act more:(NSUInteger)more {
    if (!songs.count) return nil;
    YTMUStart *s = [self kind:YTMUStartPlaylist name:name note:nil title:act == YTMUFromTwin ? [name stringByAppendingString:@", the twin"] : name];
    s.songs = songs; s.act = act; s.more = more; s.playlist = name;
    return s;
}

// "Like this", "same vibe as the song that's playing now", "goes with what I'm listening to".
static NSString *const kLikeIt = @"(?:\\bthat\\s+(?=goes?\\s))?\\b(?:like|similar\\s+to|based\\s+(?:on|off)|inspired\\s+by|goes?\\s+(?:well\\s+)?with|same\\s+(?:\\w+\\s+)?(?:vibe|feel|feeling|mood|energy|style|kind|sound)\\s+as)\\s+"
    @"(?:this\\s+(?:one|song|track|tune|music)|this(?=\\s*(?:$|[.,;!?]|(?:but|only|and|please|with|for|from|except|without)\\b))"
    @"|(?:the|this)\\s+(?:(?:song|track|one|tune|music)\\s+)?(?:(?:that\\s+is|that'?s|which\\s+is|i'?m|i\\s+am)\\s+)?(?:(?:right\\s+)?now\\s+|currently\\s+)?(?:playing|listening\\s+to|on)(?!\\s+(?:cards|games?|a\\s+lot))(?:\\s+(?:right\\s+)?now|\\s+at\\s+the\\s+moment)?"
    @"|what(?:'?s|\\s+is|\\s+i'?m|\\s+i\\s+am)\\s+(?:(?:right\\s+)?now\\s+|currently\\s+)?(?:playing|listening\\s+to|on)(?!\\s+(?:a\\s+lot|lately|recently|most))(?:\\s+(?:right\\s+)?now|\\s+at\\s+the\\s+moment)?"
    @"|the\\s+current\\s+(?:song|track|one))(?!\\w)(?!\\s*:)";

+ (YTMUStart *)played:(NSArray<YTMUTrack *> *)songs title:(NSString *)title asked:(YTMUVibeQuery *)query {
    YTMUStart *s = [self these:songs title:title];
    s.asked = query;
    s.inOrder = YES;
    return s;
}
+ (NSString *)whenAt:(NSTimeInterval)time {
    YTMUDayPart part = YTMUDayPartAt(time);
    return part == YTMUDayPartMorning ? @"this morning" : part == YTMUDayPartAfternoon ? @"this afternoon" : part == YTMUDayPartEvening ? @"this evening" : @"tonight";
}
+ (YTMUStart *)among:(NSArray<YTMUTrack *> *)songs title:(NSString *)title asked:(YTMUVibeQuery *)query {
    if (!songs.count || !query) return nil;
    YTMUStart *s = [self kind:YTMUStartMade name:title note:nil title:title];
    s.among = songs; s.asked = query;
    return s;
}
+ (YTMUStart *)made:(NSString *)title reads:(YTMUVibeQuery *(^)(NSUInteger, BOOL *))reads {
    YTMUStart *s = [self kind:YTMUStartMade name:title note:nil title:title];
    s.reads = reads;
    return s;
}

+ (YTMUStart *)again:(YTMUMadeList *)list songs:(NSArray<YTMUTrack *> *(^)(NSError **error))songs {
    YTMUStart *s = [self kind:YTMUStartAgain name:list.title note:nil title:list.title];
    s.list = list;
    s.loads = songs;
    s.basis = list.basis;
    if (list.query) s.asked = [YTMUVibeQuery queryWithDictionary:list.query];
    else if (list.asked.length) s.asked = [YTMUVibeInterpreter localInterpret:list.asked sources:YTMULibrarySourceBoth | YTMULibrarySourceEverywhere];
    return s;
}

- (BOOL)load:(NSError **)error {
    if (!self.songs && self.loads) self.songs = self.loads(error);
    return self.songs != nil || !self.loads;
}

+ (YTMUStart *)another:(NSString *)title asked:(YTMUVibeQuery *)query of:(NSArray<YTMUTrack *> *)songs {
    YTMUStart *s = [self kind:YTMUStartAnother name:title.length ? title : @"these songs" note:nil title:title];
    s.without = songs;
    s.asked = query;
    s.likeThem = !query.said.length;
    return s;
}

#pragma mark - The start screen

+ (NSString *)captionFor:(NSUInteger)sources newShare:(double)share {
    BOOL liked = sources & YTMULibrarySourceLiked, played = sources & YTMULibrarySourceHistory, some = sources & YTMULibrarySourceEverywhere;
    long percent = lround(share * 100);
    if (some && ((!liked && !played) || percent >= 100)) return @"Only new songs, none you have liked or played.";
    if (some) return [NSString stringWithFormat:@"Your %@ songs, plus about %ld%% new.", liked && played ? @"liked and played" : liked ? @"liked" : @"played", percent];
    return liked && played ? @"Songs you liked or played." : liked ? @"Only songs you liked." : played ? @"Only songs you have played." : @"Pick at least one.";
}

+ (NSArray<NSArray<NSString *> *> *)ideasAt:(NSInteger)hour {
    NSArray *forgotten = @[@"Throwbacks I forgot", @"throwbacks I haven't played in a long time"], *unplayed = @[@"Songs I love but never play", @"songs I love but haven't played for a long time"];
    if (hour >= 5 && hour < 11)
        return @[@[@"Wake me up slowly", @"wake up music, start slow and calm, then more upbeat"], @[@"Morning coffee", @"morning coffee, soft acoustic and warm"], @[@"On the way to work", @"upbeat happy songs, 30 minutes"],
                 @[@"Morning run", @"high energy songs for a run"], unplayed];
    if (hour >= 11 && hour < 17)
        return @[@[@"Deep focus", @"calm instrumental music to focus and study"], @[@"Gym", @"high energy workout songs, hype and fast"], @[@"Sunny drive", @"road trip singalongs, happy and loud"],
                 @[@"Rainy day", @"rainy day, soft and cozy, nothing too upbeat"], forgotten];
    if (hour >= 17 && hour < 22)
        return @[@[@"Late night drive", @"late night drive, moody synths, steady energy"], @[@"Cooking dinner", @"cooking dinner, warm and feel good"], forgotten, unplayed, @[@"Calm before sleep", @"calm quiet songs before sleep"]];
    return @[@[@"Late night drive", @"late night drive, moody synths, steady energy"], @[@"Party", @"party songs, danceable and upbeat"], @[@"In my feels", @"sad songs for when I'm in my feels"], unplayed,
             @[@"Calm before sleep", @"calm quiet songs before sleep"]];
}

+ (NSString *)words:(NSString *)words playing:(YTMUTrack *)song about:(BOOL *)about {
    NSString *text = [words ?: @"" stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    NSRange at = [text rangeOfString:kLikeIt options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    if (about) *about = at.location != NSNotFound;
    if (at.location == NSNotFound || !song) return words;
    NSString *like = [@"like " stringByAppendingString:[YTMUStart likeSong:song].artists.firstObject];
    return [text stringByReplacingCharactersInRange:at withString:like];
}

- (NSDictionary *)dictionaryValue {
    NSString *kind = self.among ? @"among" : self.kind == YTMUStartForgotten ? @"forgotten" : self.kind == YTMUStartAlike ? @"alike" : self.songs && self.act == YTMUFromOpen && self.kind < YTMUStartPlaylist ? @"these" : nil;
    if (!kind) return nil;
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:kind forKey:@"kind"];
    d[@"name"] = self.name; d[@"note"] = self.note; d[@"title"] = self.title;
    if (self.kind == YTMUStartAlike) d[@"artist"] = self.artists.firstObject;
    if (self.songs ?: self.among) d[@"songs"] = [self.songs ?: self.among valueForKey:@"dictionaryValue"];
    if (self.among) d[@"asked"] = [self.asked dictionaryValue];
    return d;
}

+ (YTMUStart *)startWithDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    NSString *(^text)(NSString *) = ^NSString *(NSString *key) { return [d[key] isKindOfClass:[NSString class]] && [d[key] length] ? d[key] : nil; };
    NSString *kind = text(@"kind");
    if ([kind isEqualToString:@"alike"]) return text(@"artist") ? [self alike:text(@"artist")] : nil;
    if ([kind isEqualToString:@"forgotten"]) return [self kind:YTMUStartForgotten name:text(@"name") note:text(@"note") title:text(@"title")];
    BOOL among = [kind isEqualToString:@"among"];
    if (among && ![d[@"asked"] isKindOfClass:[NSDictionary class]]) return nil;
    if ((!among && ![kind isEqualToString:@"these"]) || ![d[@"songs"] isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray<YTMUTrack *> *songs = [NSMutableArray array];
    for (NSDictionary *s in d[@"songs"]) {
        if (![s isKindOfClass:[NSDictionary class]]) continue;
        BOOL ok = [s[@"videoId"] isKindOfClass:[NSString class]] && [s[@"videoId"] length];
        for (NSString *k in @[@"title", @"artist", @"source"]) if (s[k] && ![s[k] isKindOfClass:[NSString class]]) ok = NO;
        if (ok && [s[@"plays"] isKindOfClass:[NSNumber class]]) [songs addObject:[YTMUTrack trackWithDictionary:s]];
    }
    return among ? [self among:songs title:text(@"title") asked:[YTMUVibeQuery queryWithDictionary:d[@"asked"]]] : [self these:songs title:text(@"title")];
}

- (YTMUVibeQuery *)query {
    if (self.asked && !self.likeThem) return [self.asked copy];
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.prompt = q.vibeText = @"";
    if (self.kind == YTMUStartAgain) return q; // nothing is known of what it was asked for
    if (self.likeThem) {
        q.prompt = [@"songs like " stringByAppendingString:self.name];
        q.seeds = @[self.name];
        q.count = MIN(YTMUMostSongs, self.without.count);
        q.countSaid = YES;
        q.sources = YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
        q.discovery = 0.5;
        return q;
    }
    if (self.kind == YTMUStartPlaylist) {
        q.prompt = [@"songs like " stringByAppendingString:self.playlist];
        q.seeds = @[self.playlist];
        q.count = self.act == YTMUFromTwin ? MIN(YTMUMostSongs, self.songs.count) : self.songs.count;
        q.countSaid = YES;
        q.sources = YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
        q.discovery = 0.5;
        return q;
    }
    if (self.songs) { q.count = self.songs.count; q.countSaid = YES; return q; }
    if (self.kind == YTMUStartForgotten) { q.prompt = @"songs I loved but haven't played for long"; q.forgotten = YES; return q; }
    NSString *artist = self.artists.firstObject;
    q.sources = YTMULibrarySourceBoth | YTMULibrarySourceEverywhere;
    q.newAsked = YES;
    if (self.kind == YTMUStartSong) { q.prompt = self.words; q.seeds = self.artists; q.discovery = 0.5; return q; }
    if (self.kind == YTMUStartAlike) {
        q.prompt = [NSString stringWithFormat:@"songs like %@, but not by %@", artist, artist];
        q.seeds = @[artist]; q.excludeArtists = @[artist]; q.discovery = 0.5;
        return q;
    }
    q.prompt = [@"songs by " stringByAppendingString:[self.artists componentsJoinedByString:@" and "]];
    q.artists = self.artists; q.discovery = 0.3;
    if (self.kind == YTMUStartBlend) {
        NSMutableArray *shares = [NSMutableArray array];
        for (NSString *a in self.artists) [shares addObject:@{@"share": @(1.0 / self.artists.count), @"text": a, @"artists": @[a]}];
        q.shares = shares;
    }
    return q;
}

@end
