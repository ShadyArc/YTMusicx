#import "YTMUStart.h"
#import "YTMUSongCopies.h"

static const NSUInteger kLeast = 5, kMost = 30; // songs of one

@interface YTMUStart ()
@property (nonatomic, readwrite) YTMUStartKind kind;
@property (nonatomic, copy, readwrite) NSString *name, *note, *title, *words;
@property (nonatomic, copy, readwrite) NSArray<YTMUTrack *> *songs;
@property (nonatomic, readwrite) YTMUDayPart dayPart;
@property (nonatomic, readwrite) YTMUFromAct act;
@property (nonatomic, readwrite) NSUInteger more;
@property (nonatomic, copy, readwrite) NSString *playlist;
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

+ (NSString *)words:(NSString *)words playing:(YTMUTrack *)song about:(BOOL *)about {
    NSString *text = [words ?: @"" stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    NSRange at = [text rangeOfString:kLikeIt options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    if (about) *about = at.location != NSNotFound;
    if (at.location == NSNotFound || !song) return words;
    NSString *like = [@"like " stringByAppendingString:[YTMUStart likeSong:song].artists.firstObject];
    return [text stringByReplacingCharactersInRange:at withString:like];
}

- (YTMUVibeQuery *)query {
    YTMUVibeQuery *q = [YTMUVibeQuery defaultQuery];
    q.prompt = q.vibeText = @"";
    if (self.kind == YTMUStartPlaylist) {
        q.prompt = [@"songs like " stringByAppendingString:self.playlist];
        q.seeds = @[self.playlist];
        q.count = self.act == YTMUFromTwin ? MIN((NSUInteger)100, self.songs.count) : self.songs.count;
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
