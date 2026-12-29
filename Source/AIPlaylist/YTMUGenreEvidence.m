#import "YTMUGenreEvidence.h"
#import "YTMUTextMatching.h"
#import "YTMUVibeInterpreter.h"

typedef struct {
    const char *genre;
    const char *mostly;  // names of stores that mostly are this genre
    const char *wider;   // names of stores that it's a part of
    const char *heard;   // styles of the music model (one of its 400: "family / style") that are this genre
    const char *near;    // and those close to it, or what it's heard as when there's no style for it
} GenreRow;

// Stores know few genres, so a song asked for by a finer one is filed under a wider name. The music
// model knows 400 styles, but no drill or phonk.
static const GenreRow kGenres[] = {
    {"indie", "alternative", "", "indie (rock|pop)", "dream pop|shoegaze|lo-fi|folk rock|post-punk|brit pop|math rock|power pop"},
    {"alternative", "", "rock", "alternative rock|indie|grunge|post-punk|brit pop|shoegaze|dream pop|/ emo|post rock|art rock|new wave", "^rock /"},
    {"edm", "dance|electro", "pop", "house|techno|trance|dubstep|eurodance|/ electro$|hands up|hardstyle|big beat|bassline|drum n bass|jungle|jumpstyle|happy hardcore|hi nrg|electroclash|uk garage|dance-pop", "breaks|breakbeat|tribal|synth-pop|freestyle|grime"},
    {"electronic", "dance", "pop", "^electronic /", "hip hop / electro|trip hop"},
    {"house", "", "dance|electro|edm", "house", "techno|trance|disco|eurodance|uk garage|/ electro$"},
    {"techno", "", "dance|electro|edm", "techno|schranz", "minimal|/ electro$|ebm|trance|tech house|gabber|/ acid$"},
    {"trance", "", "dance|electro|edm", "trance", "hands up|progressive|hardstyle|techno"},
    {"dubstep", "", "dance|electro|edm", "dubstep", "bassline|halftime|grime|drum n bass|bass music|/ trap"},
    {"drum and bass", "", "dance|electro|edm", "drum n bass|jungle|halftime", "breakcore|breakbeat|breaks"},
    {"synthwave", "", "dance|electro|edm", "synthwave|vaporwave", "synth-pop|darkwave|chillwave|italo|new wave"},
    {"phonk", "", "rap|hip hop|hip-hop|dance|electro", "phonk", "/ trap|crunk|screw|gangsta|miami bass|horrorcore|g-funk|cloud rap|bass music"},
    {"drill", "", "rap|hip hop|hip-hop", "drill", "/ trap|grime|gangsta|thug rap|hardcore hip-hop|horrorcore"},
    {"trap", "", "rap|hip hop|hip-hop", "/ trap", "cloud rap|gangsta|crunk|thug rap|pop rap|grime|bounce|horrorcore"},
    {"rap", "", "", "^hip hop / (?!rnb/swing|trip hop)|grime|/ hip hop$", "rnb/swing|trip hop|hip-house"},
    {"rock", "", "alternative", "^rock / (?!acoustic|lounge|lo-fi)", "rock"},
    {"grunge", "", "alternative|rock", "grunge", "alternative rock|hard rock|/ punk|stoner"},
    {"metal", "", "rock", "metal|deathcore|thrash|grindcore|goregrind|pornogrind|noisecore", "hard rock|hardcore|stoner|rock / industrial"},
    {"punk", "", "rock|alternative", "punk|rock / hardcore|melodic hardcore|/ oi|crust|psychobilly", "garage rock|/ ska|/ emo|power pop|post-hardcore"},
    {"emo", "", "punk|alternative|rock", "/ emo|post-hardcore|melodic hardcore", "pop punk|alternative rock|indie rock|metalcore"},
    {"shoegaze", "", "indie|alternative|rock", "shoegaze|dream pop|ethereal", "indie|post rock|space rock|/ noise"},
    {"k-pop", "asian|korean", "pop", "k-pop", "^pop /|dance-pop|contemporary r&b"},
    {"j-pop", "japanese", "asian|pop|rock", "j-pop|city pop", "^pop /|pop rock|dance-pop"},
    {"city pop", "", "j-pop|japanese|asian|pop|funk", "city pop", "j-pop|boogie|disco|/ funk$|light music|/ aor"},
    {"hyperpop", "", "pop|electro|dance|alternative", "hyperpop", "bubblegum|eurodance|happy hardcore|/ electro$|glitch|dance-pop|synth-pop"},
    {"pop", "", "", "^pop /|dance-pop|synth-pop|pop rock|reggae-pop|dream pop", "contemporary r&b|disco|soft rock|pop rap|new wave|eurodance|/ aor|acoustic"},
    {"r&b", "soul", "", "contemporary r&b|rnb/swing|neo soul|new jack swing|swingbeat|street soul|rhythm & blues", "/ soul$|boogie|/ funk$|pop rap"},
    {"soul", "", "r&b", "/ soul$|neo soul|street soul|soul-jazz|rhythm & blues", "contemporary r&b|/ funk$|gospel|boogie|new jack swing|psychedelic$"},
    {"funk", "", "soul|r&b|disco", "/ (p\\.|free )?funk$|jazz-funk|boogie|funk metal", "/ soul$|disco|afrobeat|g-funk"},
    {"jazz", "", "", "^jazz /|acid jazz|future jazz|jazzdance", "jazzy hip-hop|lounge|bossa"},
    {"bossa nova", "", "brazil|mpb|jazz|latin", "bossa", "/ mpb|samba|latin jazz|smooth jazz|cool jazz|easy listening|lounge"},
    {"blues", "", "", "^blues /|blues rock", "rhythm & blues|southern rock|rock & roll"},
    {"classical", "", "", "^classical /|modern classical", "score|choral|new age"},
    {"country", "", "", "country|bluegrass|honky tonk|hillbilly", "^folk|southern rock|folk rock"},
    {"folk", "singer", "alternative|country", "folk|celtic|bluegrass|nordic", "acoustic|country|indie pop|chanson|soft rock"},
    {"acoustic", "singer", "folk|alternative|indie|pop|country", "acoustic", "folk|country|soft rock|chanson|indie pop|ballad"},
    {"lofi", "", "rap|hip hop|hip-hop|electro|jazz|alternative|instrumental|chill", "lo-fi", "jazzy hip-hop|hip hop / instrumental|downtempo|chillwave|trip hop|turntablism|cut-up|future jazz|abstract|leftfield|boom bap"},
    {"ambient", "new age", "electro|classical|instrumental", "ambient|drone|new age|berlin-school|field recording", "downtempo|classical|experimental|abstract|/ idm|post rock|ethereal|/ minimal"},
    {"reggae", "", "", "^reggae /", "/ dub$|/ ska"},
    {"dancehall", "", "reggae", "dancehall|ragga|soca", "^reggae /|reggaeton"},
    {"reggaeton", "", "latin|urbano", "reggaeton", "dancehall|pop rap|/ trap"},
    {"latin", "", "", "latin|bossa|afro-cuban", "flamenco|fado|salsa"},
    {"flamenco", "", "latin|spanish|world", "flamenco", "romani|^latin /|gypsy"},
    {"amapiano", "", "afr|house|dance|electro", "amapiano", "deep house|tribal|african|uk garage|electronic / house|tech house"},
    {"afrobeats", "afr", "world", "afrobeat|african|highlife|soukous", "dancehall|reggae-pop|contemporary r&b|zouk|calypso|soca|pop rap"},
    {"bollywood", "", "indian|films|asian|world", "bollywood", "hindustani|indian classical|^stage & screen|ballad|romani"},
    {"punjabi", "", "indian|films|asian|world", "bhangra", "bollywood|hindustani|^hip hop /|ragga"},
    {"sufi", "", "indian|films|asian|world|bollywood", "qawwali", "bollywood|hindustani|indian classical|romani"},
    {"carnatic", "", "indian|asian|world|classical", "indian classical|hindustani", "bollywood"},
    {"disco", "", "dance|funk|soul|electro", "disco|boogie|hi nrg", "/ funk$|/ soul$|freestyle|euro house"},
    {"gospel", "", "r&b|soul", "gospel|religious", "/ soul$|rhythm & blues|choral"},
    {"soundtrack", "", "", "^stage & screen /", "^classical /|ambient|bollywood"},
};

// A genre's row and words, read once: every song of the library is held against them.
@interface YTMUGenreWords : NSObject {
@public
    const GenreRow *row;
    NSArray<NSString *> *mostly, *wider, *own;
    NSString *heard, *near, *styles, *stylesAndClose;
}
@end
@implementation YTMUGenreWords
@end

static NSArray<NSString *> *Words(const char *list) {
    return *list ? [@(list) componentsSeparatedByString:@"|"] : @[];
}

static BOOL HasOneOf(NSString *name, NSArray<NSString *> *words) {
    for (NSString *w in words) if ([name containsString:w]) return YES;
    return NO;
}

static YTMUGenreWords *WordsOf(NSString *genre) {
    static NSCache<NSString *, YTMUGenreWords *> *known; static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSCache new]; });
    YTMUGenreWords *g = [known objectForKey:genre ?: @""];
    if (g) return g;
    g = [YTMUGenreWords new];
    for (size_t i = 0; i < sizeof kGenres / sizeof *kGenres && !g->row; i++) if ([genre isEqualToString:@(kGenres[i].genre)]) g->row = &kGenres[i];
    if (g->row) {
        g->mostly = Words(g->row->mostly); g->wider = Words(g->row->wider);
        g->heard = @(g->row->heard); g->near = @(g->row->near);
        g->styles = g->heard.length ? g->heard : nil;
        g->stylesAndClose = !g->near.length ? g->styles : g->styles ? [NSString stringWithFormat:@"%@|%@", g->heard, g->near] : g->near;
    }
    NSMutableArray *own = [NSMutableArray array];
    for (NSString *w in [YTMUVibeInterpreter genreSynonyms:genre ?: @""])
        if (!g->row || [w containsString:genre] || !(HasOneOf(w, g->mostly) || HasOneOf(w, g->wider))) [own addObject:w];
    g->own = own;
    [known setObject:g forKey:genre ?: @""];
    return g;
}

NSArray<NSString *> *YTMUGenreOwnWords(NSString *genre) {
    return WordsOf(genre)->own;
}

NSArray<NSString *> *YTMUSceneLanguages(NSString *genre) {
    static NSDictionary *scenes; static dispatch_once_t once;
    dispatch_once(&once, ^{ scenes = @{@"k-pop": @[@"ko"], @"j-pop": @[@"ja"], @"city pop": @[@"ja"], @"bollywood": @[@"hi", @"ur"], @"punjabi": @[@"pa"]}; });
    return scenes[genre ?: @""];
}

BOOL YTMUHasOwnScene(NSString *language) {
    static NSSet *shared; static dispatch_once_t once; // clubs and charts play these side by side
    dispatch_once(&once, ^{ shared = [NSSet setWithArray:@[@"en", @"es", @"fr", @"de", @"it", @"pt", @"nl", @"sv", @"no", @"da", @"fi", @"pl", @"cs", @"hu", @"ro", @"el", @"uk", @"ru", @"tr", @"he", @"none"]]; });
    return language.length && ![shared containsObject:language];
}

BOOL YTMUIsClubMusic(NSArray<NSString *> *genres) {
    NSArray *club = @[@"edm", @"electronic", @"house", @"techno", @"trance", @"dubstep", @"drum and bass"];
    for (NSString *g in genres) if (![club containsObject:g]) return NO;
    return genres.count > 0;
}

YTMUSays YTMUStoreSays(NSArray<NSString *> *names, NSString *genre) {
    if (!names.count) return YTMUSaysNothing;
    YTMUGenreWords *g = WordsOf(genre);
    BOOL club = [genre isEqualToString:@"techno"] || [genre isEqualToString:@"house"];
    YTMUSays says = YTMUSaysNo;
    for (NSString *name in names) {
        if (HasOneOf(name, g->own)) {
            // "Techno/House" is one shelf for both.
            if (!club || ![name containsString:@"techno"] || ![name containsString:@"house"]) return YTMUSaysYes;
            says = YTMUSaysLikely;
        }
        if (HasOneOf(name, g->mostly)) says = YTMUSaysLikely;
        else if (HasOneOf(name, g->wider)) says = MAX(says, YTMUSaysMaybe);
    }
    return says;
}

NSString *YTMUGenreStyles(NSString *genre, BOOL andClose) {
    YTMUGenreWords *g = WordsOf(genre);
    return andClose ? g->stylesAndClose : g->styles;
}

YTMUSays YTMUSoundSays(NSArray<NSString *> *styles, NSString *genre) {
    if (!styles.count) return YTMUSaysNothing;
    YTMUGenreWords *g = WordsOf(genre);
    if (!g->row) {
        for (NSString *s in styles) if (HasOneOf(s, [YTMUVibeInterpreter genreSynonyms:genre])) return YTMUSaysYes;
        return YTMUSaysNo;
    }
    YTMUSays says = YTMUSaysNo;
    for (NSString *s in styles) {
        if (Matches(s, g->heard)) return YTMUSaysYes;
        if (Matches(s, g->near)) says = YTMUSaysMaybe;
    }
    return says;
}
