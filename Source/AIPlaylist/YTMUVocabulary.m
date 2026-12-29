#import "YTMUVocabulary.h"
#import "YTMUTextMatching.h"
#import "YTMUArtistNames.h"

@implementation YTMUFeelingWord
@end

@implementation YTMUStyle
@end

typedef struct { const char *name, *genre, *asked, *heard; } StyleRow;
// The last column: styles of the music model, one of which it hears in such a song ("/ dub$": that whole name).
static const StyleRow kStyles[] = {
    {"soft rock", "rock", "(?:soft|yacht|easy) rock", "soft rock|/ aor"},
    {"hard rock", "rock", "hard rock", "hard rock|arena rock|/ aor"},
    {"classic rock", "rock", "(?:classic|70'?s classic|dad) rock", "classic rock|hard rock|arena rock|/ aor|blues rock|southern rock|rock & roll"},
    {"psychedelic rock", "rock", "psych(?:edelic|edelia)?(?: rock)|psychedelia", "psychedelic|acid rock|space rock"},
    {"southern rock", "rock", "southern rock", "southern rock|country rock"},
    {"prog rock", "rock", "prog(?:ressive)? rock", "prog rock|symphonic rock|art rock"},
    {"glam rock", "rock", "glam(?: rock| metal)", "/ glam"},
    {"garage rock", "rock", "garage rock", "garage rock"},
    {"blues rock", "rock", "blues[ -]rock", "blues rock"},
    {"folk rock", "rock", "folk[ -]rock", "folk rock|country rock"},
    {"pop rock", "rock", "pop[ -]rock", "pop rock|soft rock|power pop"},
    {"surf rock", "rock", "surf(?: rock| music)", "/ surf"},
    {"stoner rock", "rock", "stoner(?: rock| metal)", "stoner rock|sludge"},
    {"math rock", "rock", "math rock", "math rock"},
    {"post-rock", "rock", "post[ -]rock", "post rock"},
    {"rock and roll", "rock", "rock ?(?:&|n|and|'n'|'n) ?roll|rockabilly", "rock & roll|rockabilly"},
    {"britpop", "alternative", "brit ?pop", "brit pop"},
    {"indie rock", "indie", "indie[ -]rock", "indie rock"},
    {"indie pop", "indie", "indie[ -]pop", "indie pop"},
    {"new wave", "alternative", "new wave(?! of)", "new wave|synth-pop"},
    {"post-punk", "alternative", "post[ -]punk", "post-punk|coldwave"},
    {"gothic", "alternative", "goth(?:ic)?(?: rock| music)|gothic(?= *$)|darkwave", "goth rock|deathrock|darkwave"},
    {"pop punk", "punk", "pop[ -]?punk", "pop punk"},
    {"hardcore punk", "punk", "hardcore punk", "rock / hardcore|melodic hardcore|/ oi"},
    {"death metal", "metal", "(?:melodic )?death metal", "death metal|deathcore|grindcore"},
    {"black metal", "metal", "black metal", "black metal"},
    {"doom metal", "metal", "doom metal", "doom metal|sludge|stoner"},
    {"thrash metal", "metal", "thrash(?: metal)?", "thrash|speed metal"},
    {"nu metal", "metal", "n[uü][ -]?metal", "nu metal|funk metal"},
    {"power metal", "metal", "(?:power|symphonic) metal", "power metal|gothic metal"},
    {"prog metal", "metal", "prog(?:ressive)? metal", "progressive metal"},
    {"metalcore", "metal", "metalcore|deathcore", "metalcore|deathcore|post-hardcore"},
    {"heavy metal", "metal", "heavy metal", "heavy metal|hard rock|power metal"},
    {"deep house", "house", "deep house", "deep house"},
    {"tech house", "house", "tech house", "tech house"},
    {"progressive house", "house", "progressive house", "progressive house"},
    {"tropical house", "house", "tropical house", "tropical house"},
    {"acid house", "house", "acid house", "acid house|/ acid$"},
    {"afro house", "house", "afro[ -]house", "tribal house|/ tribal$|deep house"},
    {"bass house", "house", "bass house", "electro house|bassline|speed garage"},
    {"electro house", "edm", "(?:electro house|big room)", "electro house|progressive house"},
    {"uk garage", "edm", "(?:uk|speed|2[ -]?step|future) garage|ukg", "uk garage|speed garage|bassline"},
    {"hardstyle", "edm", "hardstyle|hard ?dance", "hardstyle|hard house|jumpstyle|hard trance"},
    {"hardcore techno", "edm", "gabber|happy hardcore|hardcore techno", "gabber|happy hardcore|speedcore|hard techno"},
    {"eurodance", "edm", "euro[ -]?dance|eurobeat", "eurodance|euro house|italodance|eurobeat|hands up"},
    {"minimal techno", "techno", "minimal(?: techno)", "minimal techno|/ minimal$"},
    {"melodic techno", "techno", "melodic techno", "progressive house|deep techno|progressive trance|tech trance"},
    {"hard techno", "techno", "hard techno|schranz", "hard techno|schranz"},
    {"acid techno", "techno", "acid techno", "/ acid$|acid house"},
    {"detroit techno", "techno", "detroit techno", "deep techno|electronic / techno"},
    {"melodic house", "house", "melodic house", "progressive house|deep house"},
    {"french house", "house", "french house|french touch", "nu-disco|electronic / house$"},
    {"slap house", "house", "slap house|brazilian bass", "deep house|electro house|bassline"},
    {"future house", "house", "future house", "tech house|electro house|bassline"},
    {"future bass", "edm", "future bass", "halftime|dubstep|dance-pop|chillwave"},
    {"dub techno", "techno", "dub techno", "dub techno"},
    {"psytrance", "trance", "psy[ -]?trance|goa(?: trance)?", "psy-trance|goa trance"},
    {"progressive trance", "trance", "progressive trance", "progressive trance"},
    {"jungle", "drum and bass", "jungle(?= music| mix| songs| techno| *$)", "jungle|breakcore"},
    {"liquid drum and bass", "drum and bass", "liquid (?:dnb|drum (?:and|n|&) bass)", "drum n bass"},
    {"trip hop", "electronic", "trip[ -]?hop", "trip hop|downtempo"},
    {"downtempo", "electronic", "down[ -]?tempo", "downtempo|trip hop|chillwave"},
    {"idm", "electronic", "idm|glitch(?: music| hop)?", "/ idm|glitch|leftfield"},
    {"synth-pop", "electronic", "synth[ -]?pop|electro[ -]?pop", "synth-pop|electroclash|dance-pop"},
    {"chillwave", "electronic", "chill ?wave", "chillwave|synthwave|downtempo"},
    {"breakbeat", "electronic", "break ?beats?|big beat", "breakbeat|big beat|breaks"},
    {"chiptune", "electronic", "chip ?tune|8[ -]?bit(?: music)?", "chiptune"},
    {"industrial", "electronic", "industrial(?: music| techno| metal| rock)?", "industrial|ebm|power electronics"},
    {"dark ambient", "ambient", "dark ambient", "dark ambient|drone"},
    {"vaporwave", "synthwave", "vapor ?wave", "vaporwave"},
    {"boom bap", "rap", "boom[ -]?bap|(?:old|golden)[ -](?:school|skool|age|era) (?:hip[ -]?hop|rap)", "boom bap|jazzy hip-hop|conscious"},
    {"gangsta rap", "rap", "gangst(?:a|er) rap", "gangsta|g-funk|thug rap"},
    {"g-funk", "rap", "g[ -]funk|west coast (?:rap|hip[ -]?hop)", "g-funk|gangsta"},
    {"cloud rap", "rap", "cloud rap", "cloud rap"},
    {"conscious rap", "rap", "conscious (?:rap|hip[ -]?hop)|lyrical (?:rap|hip[ -]?hop)", "conscious|boom bap"},
    {"jazz rap", "rap", "jazz(?:y)? (?:rap|hip[ -]?hop)", "jazzy hip-hop"},
    {"crunk", "rap", "crunk", "crunk"},
    {"grime", "rap", "grime", "grime"},
    {"pop rap", "rap", "pop[ -]rap", "pop rap"},
    {"horrorcore", "rap", "horrorcore", "horrorcore"},
    {"neo soul", "r&b", "neo[ -]?soul", "neo soul"},
    {"new jack swing", "r&b", "new jack swing", "new jack swing|swingbeat"},
    {"smooth jazz", "jazz", "smooth jazz", "smooth jazz|easy listening"},
    {"bebop", "jazz", "be[ -]?bop|hard bop", "/ bop|hard bop|post bop"},
    {"swing", "jazz", "swing(?: music| jazz| era)|(?<!to )(?<!and )swing(?= *$)|big band", "/ swing|big band"},
    {"cool jazz", "jazz", "cool jazz", "cool jazz|modal"},
    {"jazz fusion", "jazz", "jazz[ -]fusion|fusion jazz", "jazz / fusion|jazz-rock|jazz-funk"},
    {"latin jazz", "jazz", "latin jazz", "latin jazz|afro-cuban jazz"},
    {"free jazz", "jazz", "free jazz|avant[ -]garde jazz", "free jazz|free improvisation|avant-garde jazz"},
    {"acid jazz", "jazz", "acid jazz", "acid jazz|jazzdance|future jazz"},
    {"gypsy jazz", "jazz", "gypsy jazz|(?:jazz )?manouche", "gypsy jazz"},
    {"delta blues", "blues", "(?:delta|country) blues", "delta blues|country blues"},
    {"chicago blues", "blues", "(?:chicago|electric) blues", "chicago blues|electric blues"},
    {"baroque", "classical", "baroque", "baroque"},
    {"opera", "classical", "operas?", "opera"},
    {"neoclassical", "classical", "neo[ -]?classical|modern classical|contemporary classical", "neo-classical|modern classical|classical / modern|contemporary"},
    {"choral", "classical", "choral|choirs?", "choral"},
    {"bluegrass", "country", "bluegrass", "bluegrass|hillbilly"},
    {"honky tonk", "country", "honky[ -]?tonk", "honky tonk"},
    {"celtic", "folk", "celtic|irish folk", "celtic"},
    {"salsa", "latin", "salsa", "salsa|son montuno|guaguanc"},
    {"merengue", "latin", "merengue", "merengue"},
    {"cumbia", "latin", "cumbias?", "cumbia"},
    {"bachata", "latin", "bachatas?", "bachata"},
    {"tango", "latin", "tangos?", "tango"},
    {"samba", "latin", "samba", "samba|batucada"},
    {"mariachi", "latin", "mariachi|rancheras?", "mariachi|ranchera"},
    {"bolero", "latin", "boleros?", "bolero"},
    {"ska", "reggae", "ska", "ska|rocksteady"},
    {"dub", "reggae", "dub(?= music| reggae| songs| mix| *$)", "/ dub$"},
    {"roots reggae", "reggae", "roots reggae", "roots reggae"},
    {"lovers rock", "reggae", "lovers rock", "lovers rock"},
    {"soca", "dancehall", "soca|calypso", "soca|calypso"},
    {"italo disco", "disco", "italo[ -]?disco", "italo-disco|euro-disco"},
    {"nu disco", "disco", "nu[ -]?disco", "nu-disco"},
    {"musicals", "soundtrack", "(?:broadway|musicals?|show ?tunes)", "musical"},
};

static NSArray<YTMUStyle *> *Styles(void) {
    static NSArray *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *m = [NSMutableArray array];
        for (size_t i = 0; i < sizeof kStyles / sizeof *kStyles; i++) {
            YTMUStyle *s = [YTMUStyle new];
            s.name = @(kStyles[i].name); s.genre = @(kStyles[i].genre); s.heard = @(kStyles[i].heard);
            s.pattern = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])(?:%s)(?![\\p{L}\\p{N}])", kStyles[i].asked];
            [m addObject:s];
        }
        all = m;
    });
    return all;
}

@implementation YTMUVocabulary

#pragma mark - Genres

// Genre, the words that mean it in a song's details, and how people ask for it. Looked for in
// this order; the words found aren't looked at again.
static NSArray<NSArray<NSString *> *> *GenreTable(void) {
    static NSArray *t; static dispatch_once_t once;
    dispatch_once(&once, ^{
        t = @[
            @[@"indie", @"indie", @"indie(?:[ -]?(?:rock|pop|folk))?"],
            @[@"alternative", @"alternative,alt,indie", @"alternative(?:[ -]?(?:rock|pop))?|alt[ -]?(?:rock|pop)"],
            @[@"edm", @"edm,dance,electro,electronic,house,techno,trance,dubstep", @"edm|electronic dance|dance (?:music|tracks?|pop)|club music|eurodance|big room|future bass|club (?:music|songs?|tracks?|bangers|hits|mix)|rave(?: (?:music|songs?|tracks?|bangers|mix|set))|dj (?:set|mix)|festival (?:bangers|anthems|tracks|mix)|(?:play(?:ed|ing)?|hear) (?:in|at) (?:the )?(?:clubs?|raves?)"],
            @[@"electronic", @"electronic,electro,synth", @"electronic(?:a)?|electro|synth[ -]?pop|electropop"],
            @[@"house", @"house", @"(?:deep|tech|progressive|afro|slap|bass|acid|french|melodic|future) house|house (?:music|songs?|tracks?|bangers|mix|playlist|set|beats)|(?<=(?:kinds?|types?|sorts?|styles?) of )house|house(?=\\s*(?:,|/|&|and (?:techno|edm|trance|disco|stuff|things|the like|all that)|(?:(?:with|that|but) )?(?:mostly beat|(?:no|without) (?:any )?(?:words|singing|vocals|lyrics))|sing[ -]?alongs?|$))(?<!the house)(?<!my house)(?<!a house)(?<!our house)(?<!in house)"],
            @[@"techno", @"techno", @"techno"],
            @[@"trance", @"trance", @"trance|psytrance"],
            @[@"dubstep", @"dubstep", @"dubstep|brostep"],
            @[@"drum and bass", @"drum n bass,drum & bass,drum and bass,jungle", @"drum (?:and|n|&) bass|dnb|d&b|liquid dnb|jungle music"],
            @[@"phonk", @"phonk", @"phonk"],
            @[@"synthwave", @"synthwave,vaporwave,retrowave", @"synth ?wave|retrowave|vaporwave|outrun"],
            @[@"drill", @"drill,trap,hip hop,hip-hop,rap", @"(?:uk |ny |chicago )?drill(?: music| rap)?"],
            @[@"trap", @"trap,hip hop,hip-hop,rap", @"trap(?: music)?"],
            @[@"rap", @"rap,hip hop,hip-hop,hiphop,trap,drill", @"rap|rappers?|bars|hip[ -]?hop|boom bap"],
            @[@"rock", @"rock", @"(?<!punk )(?:classic |hard |soft |pop |indie |alt |psychedelic |southern |arena |glam |prog |progressive |art |garage )?rock(?!star)"],
            @[@"grunge", @"grunge,alternative", @"grunge"],
            @[@"metal", @"metal", @"(?:heavy |death |black |nu |thrash |doom )?metal|metalcore|deathcore"],
            @[@"punk", @"punk", @"punk(?: rock)?|pop[ -]?punk"],
            @[@"emo", @"emo,punk,alternative", @"emo|screamo|post[ -]hardcore"],
            @[@"shoegaze", @"shoegaze,dream pop,indie", @"shoegaze|dream ?pop"],
            @[@"k-pop", @"k-pop,kpop,korean,asian music", @"k[ -]?pop"],
            @[@"city pop", @"city pop,citypop,j-pop,japanese", @"city ?pop"],
            @[@"j-pop", @"j-pop,jpop,japanese,asian music", @"j[ -]?pop|j[ -]?rock|anime (?:songs?|openings?|music|osts?)|anisong"],
            @[@"hyperpop", @"hyperpop,pop,electronic", @"hyperpop"],
            @[@"pop", @"pop", @"(?<![a-z]-)(?<!hyper)(?<!dream )(?<!city )(?<!synth)(?<!synth )pop(?! (?:punk|off|my))"],
            @[@"r&b", @"r&b,rnb,soul", @"r ?(?:&|n|and|'n'|\\+) ?b|rnb|rhythm and blues|neo[ -]?soul"],
            @[@"soul", @"soul,funk", @"soul(?! ?mates?)|motown"],
            @[@"funk", @"funk", @"funk|funky"],
            @[@"jazz", @"jazz", @"jazz|jazzy|bebop|swing music|smooth jazz|big band"],
            @[@"bossa nova", @"bossa nova,brazilian,mpb,jazz", @"bossa(?: nova)?"],
            @[@"blues", @"blues", @"(?<!the )(?<!rhythm and )blues|delta blues|the blues"],
            @[@"classical", @"classical,orchestral,piano", @"classical|orchestral|orchestra|symphon(?:y|ies)|baroque|opera|concertos?|sonatas?"],
            @[@"country", @"country", @"country(?= (?:music|songs?|hits|bangers|pop|rock|rap|tracks?|playlist|mix|classics|ballads|girl))|(?:bro|outlaw|alt|old|classic|modern) country|country(?=\\s*(?:,|/|&|$))(?<!my country)(?<!the country)(?<!this country)(?<!our country)|bluegrass|americana"],
            @[@"folk", @"folk,singer-songwriter", @"folk|singer[ -]songwriters?|folk[ -]?pop"],
            @[@"acoustic", @"acoustic", @"acoustic|unplugged"],
            @[@"lofi", @"lofi,lo-fi,chillhop", @"lo[ -]?fi|chill ?hop"],
            @[@"ambient", @"ambient,chillout", @"ambient|chill ?out|drone music"],
            @[@"reggae", @"reggae,dancehall", @"reggae(?!ton)|dub reggae|roots reggae"],
            @[@"dancehall", @"dancehall,reggae", @"dancehall|soca"],
            @[@"reggaeton", @"reggaeton", @"reggaeton|regueton|perreo|dembow"],
            @[@"latin", @"latin,reggaeton,salsa", @"latin[oa]?|salsa|bachata|merengue|cumbia"],
            @[@"flamenco", @"flamenco", @"flamenco"],
            @[@"amapiano", @"amapiano,afro,house", @"amapiano|ama ?piano"],
            @[@"afrobeats", @"afro,afrobeat,amapiano", @"afro ?beats?|afro ?pop|afro ?fusion"],
            @[@"bollywood", @"bollywood,indian music,films,filmi", @"bollywood|filmi|hindi film"],
            @[@"punjabi", @"punjabi,bhangra", @"bhangra|punjabi (?=rap|pop|hits)"],
            @[@"sufi", @"sufi,qawwali,ghazal,bollywood", @"sufi|qawwalis?|ghazals?"],
            @[@"carnatic", @"carnatic,indian classical,classical", @"carnatic|hindustani|ragas?"],
            @[@"disco", @"disco", @"disco|nu[ -]?disco"],
            @[@"gospel", @"gospel,christian", @"gospel|worship|christian|praise"],
            @[@"soundtrack", @"soundtrack,film score,films/games,ost", @"soundtracks?|film scores?|movie scores?|osts?|video ?game music|(?:broadway|musicals?|show tunes|disney)"]];
    });
    return t;
}

+ (NSDictionary<NSString *, NSArray<NSString *> *> *)genres {
    static NSDictionary *g; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (NSArray<NSString *> *row in GenreTable()) m[row[0]] = [row[1] componentsSeparatedByString:@","];
        m[@"hip hop"] = @[@"hip hop", @"hip-hop", @"hiphop", @"rap"];
        g = m;
    });
    return g;
}

// Everyday words with a genre's name in them: "a haunted house", "rock climbing", "monday blues".
static NSString *const kNotGenres =
    @"(?:haunted|tree|dog|bird|dolls?|light|full|empty|open) house(?! (?:music|songs?|mix|party|beats?|bangers?|tracks?))|rock[ -]climb\\w*|rock(?:ing)?[ -](?:chairs?|bottom|garden|pools?)|"
    @"folk ?(?:tales?|lore|stor(?:y|ies))|folks|pop[ -]?ups?(?! ?(?:beat|tempo))|pop (?:quiz|open|the)|pop(?:ping)? (?:bottles|champagne|corn|balloons)|soul[ -]?search\\w*|(?:my|your|lost|poor|for the) soul(?! (?:music|songs?|classics|hits|mix|playlist|tracks?|jams?))|"
    @"metal (?:shop|doors?|detectors?|pipes?|gates?|works?|working|bars?|fences?|roof|straws?|chairs?)|in a funk(?! (?:mood|vibe))|(?:monday|sunday|winter|baby|holiday|morning|midweek|work) blues|jazz hands|jazz (?:it|things|me) up|"
    @"latin (?:class|homework|exams?|tests?|lessons?|teacher|words?|quarter)|(?:fire|power|safety|cordless) drills?|drill sergeant|(?:stuck|caught) in a trap|(?:mouse|tourist|thirst|speed) ?traps?";

+ (NSArray<NSString *> *)genresAskedIn:(NSString *)text rest:(NSString **)rest {
    NSMutableString *t = [text ?: @"" mutableCopy];
    NSMutableArray *out = [NSMutableArray array];
    // Hidden while the genres are looked for; the words stay in the rest.
    NSArray<NSTextCheckingResult *> *plain = AllMatches([NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])(?:%@)(?![\\p{L}\\p{N}])", kNotGenres], [t copy]);
    NSString *whole = [t copy];
    for (NSTextCheckingResult *m in plain) [t replaceCharactersInRange:m.range withString:[@"" stringByPaddingToLength:m.range.length withString:@"\uE000" startingAtIndex:0]];
    for (NSArray<NSString *> *row in GenreTable())
        if (BlankAll(t, [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])(?:%@)(?![\\p{L}\\p{N}])", row[2]])) [out addObject:row[0]];
    for (NSTextCheckingResult *m in plain) [t replaceCharactersInRange:m.range withString:[whole substringWithRange:m.range]];
    if (rest) *rest = t;
    return out;
}

#pragma mark - Broad words

// What goes with a genre when it's meant broadly: "rock and stuff like that".
+ (NSArray<NSString *> *)genresWith:(NSString *)genre {
    static NSDictionary<NSString *, NSArray<NSString *> *> *with; static dispatch_once_t once;
    dispatch_once(&once, ^{
        with = @{@"techno": @[@"house", @"trance"], @"house": @[@"techno", @"trance"], @"trance": @[@"techno", @"house"], @"dubstep": @[@"drum and bass", @"edm"],
                 @"drum and bass": @[@"dubstep", @"edm"], @"electronic": @[@"edm"], @"synthwave": @[@"electronic"], @"phonk": @[@"trap"],
                 @"rap": @[@"trap", @"drill"], @"trap": @[@"rap", @"drill"], @"drill": @[@"trap", @"rap"],
                 @"rock": @[@"alternative", @"punk"], @"alternative": @[@"indie", @"rock"], @"indie": @[@"alternative"], @"metal": @[@"rock"], @"punk": @[@"emo", @"rock"],
                 @"emo": @[@"punk", @"alternative"], @"grunge": @[@"alternative", @"rock"], @"shoegaze": @[@"indie", @"alternative"], @"hyperpop": @[@"pop", @"edm"],
                 @"r&b": @[@"soul"], @"soul": @[@"r&b", @"funk"], @"funk": @[@"soul", @"disco"], @"disco": @[@"funk", @"house"],
                 @"jazz": @[@"bossa nova", @"blues"], @"bossa nova": @[@"jazz"], @"blues": @[@"soul", @"rock"], @"country": @[@"folk"], @"folk": @[@"acoustic", @"indie"], @"acoustic": @[@"folk"],
                 @"lofi": @[@"ambient"], @"ambient": @[@"lofi"], @"classical": @[@"soundtrack"], @"reggae": @[@"dancehall"], @"dancehall": @[@"reggae", @"afrobeats"],
                 @"reggaeton": @[@"latin"], @"latin": @[@"reggaeton"], @"flamenco": @[@"latin"], @"afrobeats": @[@"amapiano", @"dancehall"], @"amapiano": @[@"afrobeats", @"house"],
                 @"bollywood": @[@"punjabi"], @"punjabi": @[@"bollywood"]};
    });
    return with[genre] ?: @[];
}

// People say "techno" for all of it. The other wide words ("rock", "rap", "edm") have their kinds in them already.
+ (BOOL)isGenre:(NSString *)genre meantBroadlyIn:(NSString *)text {
    NSString *name = nil;
    for (NSArray<NSString *> *row in GenreTable()) if ([row[0] isEqualToString:genre]) name = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])(?:%@)(?![\\p{L}\\p{N}])(?:\\s+(?:music|songs?|tracks?|beats|bangers|hits))?", row[2]];
    if (!name) return NO;
    if (AllMatches([NSString stringWithFormat:@"\\b(?:only|pure(?:ly)?|strictly|exclusively|proper|real|true|100%%)\\s+(?:good\\s+)?%@|%@\\s+only\\b", name, name], text).count) return NO;
    if ([genre isEqualToString:@"techno"]) return YES;
    NSString *before = @"\\b(?:all|any|every|different|various|many|lots\\s+of)\\s+(?:the\\s+)?(?:different\\s+)?(?:kinds?|types?|sorts?|styles?|forms?)\\s+of\\s+(?:good\\s+)?";
    NSString *after = @"(?:\\s*,?\\s*(?:and|or|n|&)\\s+(?:(?:other|similar|related|all(?:\\s+(?:the|that|this))?)\\s+)*(?:stuff|things?|whatever|whatnot|that|the\\s+like|such|similar|related)\\b(?!\\s+(?:i|you|we|they|he|she|is|are|was|about|one|song)\\b)"
                      @"|(?:\\s+|-)(?:type|kind(?:\\s+of)?|like|related|adjacent|ish)\\s+(?:stuff|things?|music|songs?|beats|tracks?|vibes?)\\b)";
    return AllMatches([NSString stringWithFormat:@"%@%@|%@%@", before, name, name, after], text).count > 0;
}

#pragma mark - Styles

+ (NSArray<YTMUStyle *> *)stylesAskedIn:(NSString *)text rest:(NSString **)rest {
    NSMutableString *t = [text ?: @"" mutableCopy];
    NSMutableArray *out = [NSMutableArray array];
    for (YTMUStyle *s in Styles()) if (BlankAll(t, s.pattern)) [out addObject:s];
    if (rest) *rest = t;
    return out;
}

+ (NSArray<YTMUStyle *> *)styles { return Styles(); }

+ (YTMUStyle *)styleNamed:(NSString *)name {
    for (YTMUStyle *s in Styles()) if ([s.name isEqualToString:name]) return s;
    return nil;
}

#pragma mark - Languages

// Also words that mean a language's music scene ("baila", "bollywood", "kpop") or its country.
+ (NSDictionary<NSString *, NSString *> *)languages {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"english": @"en", @"hindi": @"hi", @"spanish": @"es", @"french": @"fr", @"korean": @"ko",
              @"japanese": @"ja", @"punjabi": @"pa", @"tamil": @"ta", @"telugu": @"te", @"urdu": @"ur",
              @"arabic": @"ar", @"portuguese": @"pt", @"german": @"de", @"italian": @"it", @"turkish": @"tr",
              @"russian": @"ru", @"chinese": @"zh", @"mandarin": @"zh", @"cantonese": @"zh", @"bengali": @"bn", @"bangla": @"bn",
              @"marathi": @"mr", @"indonesian": @"id", @"sinhala": @"si", @"sinhalese": @"si", @"malayalam": @"ml",
              @"kannada": @"kn", @"gujarati": @"gu", @"nepali": @"ne", @"thai": @"th", @"vietnamese": @"vi",
              @"filipino": @"tl", @"tagalog": @"tl", @"malay": @"ms", @"persian": @"fa", @"farsi": @"fa",
              @"hebrew": @"he", @"greek": @"el", @"polish": @"pl", @"dutch": @"nl", @"swedish": @"sv",
              @"norwegian": @"no", @"danish": @"da", @"finnish": @"fi", @"ukrainian": @"uk", @"romanian": @"ro",
              @"hungarian": @"hu", @"czech": @"cs", @"swahili": @"sw", @"burmese": @"my", @"khmer": @"km",
              @"baila": @"si", @"bollywood": @"hi", @"kollywood": @"ta", @"tollywood": @"te", @"mollywood": @"ml",
              @"kpop": @"ko", @"k-pop": @"ko", @"jpop": @"ja", @"j-pop": @"ja", @"cpop": @"zh", @"opm": @"tl",
              @"sri lankan": @"si", @"lankan": @"si", @"sri lanka": @"si", @"brazilian": @"pt", @"mexican": @"es",
              @"nepalese": @"ne", @"pakistani": @"ur", @"bangladeshi": @"bn", @"taiwanese": @"zh",
              @"tamizh": @"ta", @"thamizh": @"ta", @"telegu": @"te", @"malyalam": @"ml", @"malayali": @"ml", @"mallu": @"ml", @"hindhi": @"hi",
              @"portugese": @"pt", @"japenese": @"ja", @"korien": @"ko", @"espanol": @"es", @"mandopop": @"zh", @"cantopop": @"zh"};
    });
    return m;
}

+ (NSDictionary<NSString *, NSString *> *)languageNames {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"en": @"english", @"hi": @"hindi", @"es": @"spanish", @"fr": @"french", @"ko": @"korean", @"ja": @"japanese",
              @"pa": @"punjabi", @"ta": @"tamil", @"te": @"telugu", @"ur": @"urdu", @"ar": @"arabic", @"pt": @"portuguese",
              @"de": @"german", @"it": @"italian", @"tr": @"turkish", @"ru": @"russian", @"zh": @"chinese", @"bn": @"bengali",
              @"mr": @"marathi", @"id": @"indonesian", @"si": @"sinhala", @"ml": @"malayalam", @"kn": @"kannada",
              @"gu": @"gujarati", @"ne": @"nepali", @"th": @"thai", @"vi": @"vietnamese", @"tl": @"filipino", @"ms": @"malay",
              @"fa": @"persian", @"he": @"hebrew", @"el": @"greek", @"pl": @"polish", @"nl": @"dutch", @"sv": @"swedish",
              @"no": @"norwegian", @"da": @"danish", @"fi": @"finnish", @"uk": @"ukrainian", @"ro": @"romanian",
              @"hu": @"hungarian", @"cs": @"czech", @"sw": @"swahili", @"my": @"burmese", @"km": @"khmer"};
    });
    return m;
}

#pragma mark - Feelings

typedef struct { const char *label; double e, ew, v, vw; const char *words; } FeelingRow;
static const FeelingRow kFeelings[] = {
    {"focused", 0.3, 1, 0.52, 0.2, "study(?:ing)?|homework|revis(?:e|ing|ion)|exams?|focus(?:ed|ing)?|concentrat(?:e|ing|ion)|reading|deep work|background(?: music)?|writing|paint(?:ing)?|draw(?:ing)?|sketch(?:ing)?|craft(?:s|ing)?|knit(?:ting)?|crochet(?:ing)?|journal(?:l?ing)?|gardening|puzzles?"},
    {"focused", 0.4, 1, 0.55, 0.2, "(?:for|at|to|from|while) work(?:ing)?|work(?=\\s*(?:,|$|music|playlist|songs|mix|session|day))|office|cod(?:e|ing)|programming|productiv(?:e|ity)"},
    {"sleepy", 0.08, 1, 0.5, 0.2, "sleep(?:ing|y)?|bed ?time|fall(?:ing)? asleep|asleep|lullab(?:y|ies)|naps?|napping|insomnia|drift(?:ing)? off"},
    {"late night", 0.4, 0.4, 0.42, 0.35, "late[ -]night|midnight|\\d ?am(?! run| gym| workout)|night(?:s|time)?(?! club| out|club)"},
    {"chill", 0.3, 1, 0.58, 0.5, "chill(?:ing|ed|in)?(?: ?out)?|low ?key|laid[ -]back|vib(?:ey|ing)|easy ?going"},
    {"relaxed", 0.25, 1, 0.58, 0.5, "relax(?:ing|ed|ation)?|unwind(?:ing)?|de-?stress|destress|decompress|spa|bubble bath|bath|headaches?|migraines?|hung ?over|hangovers?|(?:home|feeling|i'?m|im) sick(?! of)|fever|the flu"},
    {"mellow", 0.3, 1, 0.52, 0.4, "mellow|easy listening"},
    {"calm", 0.2, 1, 0.55, 0.3, "calm(?:ing|er)?|peaceful|sooth(?:e|ing)|quiet|tranquil|serene|gentle|soft(?:er)?"},
    {"cozy", 0.3, 1, 0.65, 0.6, "co[sz]y|by the fire(?:place)?|snuggl(?:e|ing)|cuddl(?:e|ing|es)"},
    {"lazy", 0.27, 1, 0.58, 0.4, "laz(?:y|ing)"},
    {"pumped", 0.92, 1, 0.6, 0.3, "gym|work(?:ing)?[ -]?outs?|cardio|lift(?:ing)?(?: weights?)?|leg day|hiit|spin class|crossfit|training|boxing|exercis(?:e|ing)"},
    {"running", 0.88, 1, 0.62, 0.3, "run|running|jog(?:ging)?|sprint(?:s|ing)?|marathon"},
    {"hype", 0.92, 1, 0.65, 0.4, "hyped?(?: up)?|pumped(?: up)?|pump up|pump me up|turn(?:t| up)|lit|go(?:es|ing)? (?:crazy|wild|nuts|insane|hard|off)|adrenaline|bangers?|get(?:ting)? me going|bass ?boosted|crazy|crazier|wild(?:er)?|insane|hyper|mental|chaotic"},
    {"party", 0.87, 1, 0.8, 1, "(?<!dinner )(?<!tea )part(?:y|ies|ying)|pre ?-?(?:game|gaming|drinks?)|birthday(?: bash)?|bachelorette|festival|celebrat(?:e|ion|ing|ory)|kuthu|dappankuthu|baraat|sangeet|dandiya|garba|bhangra"},
    {"dance", 0.82, 1, 0.75, 0.8, "danc(?:e|ing|eable|ey)(?: floor)?(?! music)|bust a move|move my body|groove to"},
    {"slow dance", 0.3, 1.6, 0.7, 1.2, "slow danc(?:e|ing)|first dance"},
    {"club", 0.86, 1, 0.65, 0.3, "club(?:s|bing)?|night ?club|rave|raving|night out|going out|get(?:ting)? ready to go out"},
    {"driving", 0.62, 0.8, 0.62, 0.6, "driv(?:e|ing)(?: around)?|cruis(?:e|ing)|car rides?|windows down|highway|commut(?:e|ing)"},
    {"road trip", 0.65, 0.9, 0.72, 0.8, "road[ -]?trips?"},
    {"rainy", 0.3, 0.8, 0.36, 0.8, "rain(?:y|ing)?(?: days?)?|monsoon|thunderstorm|stormy"},
    {"autumn", 0.35, 0.8, 0.45, 0.6, "autumn|fall (?:vibes|season|weather|evening)"},
    {"melancholic", 0.3, 0.5, 0.2, 1, "melanchol(?:y|ic|ia)|bittersweet|wistful|longing|yearn(?:ing)?"},
    {"moody", 0.38, 0.5, 0.3, 1, "mood[yi](?:er)?|brooding|in my feels|in my feelings"},
    {"dark", 0.5, 0.3, 0.2, 1, "dark(?:er)?|sinister|villain(?: era| arc)?|menacing|eerie|spooky|creepy|haunting|gothic"},
    {"sunny", 0.65, 0.8, 0.82, 1, "sunny|sunshine|sun-?kissed"},
    {"summer", 0.68, 0.8, 0.82, 1, "summer(?:time|y)?|pool ?side|tropical|island"},
    {"beach", 0.6, 0.9, 0.82, 1, "beach|seaside|by the sea|vacation|holiday vibes"},
    {"happy", 0.65, 0.6, 0.88, 1, "happ(?:y|ier|iness)|joy(?:ful|ous)?|cheer(?:ful|y|(?: \\w+){1,2} up)|smil(?:e|ing)|sing ?along|sing(?:ing)? (?:along|out loud|in the (?:shower|car)|my heart out)|belt(?:ing)? out"},
    {"feel-good", 0.68, 0.7, 0.88, 1, "feel[ -]?good|good vibes?|(?:good|better|happy|great) mood|wholesome|feel(?:ing)? better|make me better|lift (?:me|us|my \\w+)(?: up)?|get over (?:it|him|her|them|this|that)|my mind off"},
    {"uplifting", 0.72, 0.7, 0.86, 1, "uplift(?:ing)?|inspir(?:ing|ational)|hope(?:ful)?|positiv(?:e|ity)|motivat(?:ed?|ing|ion(?:al)?)|empower(?:ing|ment)"},
    {"upbeat", 0.82, 1, 0.76, 0.5, "up ?beat|lively|peppy|bouncy|bop(?:s|py)?|perky|catchy"},
    {"upbeat", 0.75, 1, 0.86, 1, "boost(?: my| the)? mood|mood boost(?:er|ers|ing)?|pick[ -]me[ -]ups?|wake me up|waking up|get me out of bed|confiden(?:t|ce)|feel(?:ing)? myself|main character(?! (?:in|of|from) an?\\b)|victory|winning|on top of the world|hot girl(?: walk| summer)?|girl ?boss|cleaning|clean(?:ing)? (?:the|my|up)(?: \\w+)?|chores|getting ready"},
    {"energetic", 0.88, 1, 0.62, 0.2, "(?:high |more )?energ(?:y|etic|ised|ized)|intense|powerful|high[ -]tempo|fast(?:-paced)?|loud|head ?bang(?:ing|ers?)?|mosh(?: ?pit)?|scream(?:ing|o)?"},
    {"calm", 0.25, 1.5, 0.5, 0, "low[ -]energy"},
    {"sad", 0.3, 0.5, 0.13, 1, "sad(?:der|dest|ness)?|cry(?:ing)?|tears?|depress(?:ed|ing|ion)|blue mood|gloomy|grie(?:f|ving)|funerals?|mourn(?:ing)?|miserable|sob(?:bing)?|feeling (?:down|low|blue)|died|passed away|dying|lost (?:my|a) (?!mind)\\w+|lonel(?:y|iness)|alone|hurt(?:ing)?|tearjerkers?"},
    {"heartbroken", 0.32, 0.4, 0.14, 1, "heart ?-?br(?:eak|oken|eaks|eaking)|break ?-?ups?|broke up|dumped|cheated on|my ex|got left|miss(?:ing)? (?:you|him|her|someone|them|my \\w+)"},
    {"angry", 0.92, 1, 0.18, 1, "ang(?:ry|er)|rag(?:e|ing)|mad|furious|pissed(?: off)?|hate (?:him|her|everyone|my \\w+)|vent(?:ing)?|revenge|aggressive"},
    {"romantic", 0.38, 0.5, 0.72, 1, "romantic|romance|love (?:songs?|ballads?|making)|in love|date(?: night)?|valentines?(?: day)?|anniversary|honeymoon|propos(?:e|ing|al)|my (?:girlfriend|boyfriend|girl|wife|husband|crush)|candle ?lit|serenade|wedding(?! party| dance)"},
    {"sexy", 0.45, 0.8, 0.62, 0.5, "sexy|sensual|bedroom|seduc(?:tive|e)|make ?-?out|baby ?making|intimate"},
    {"morning", 0.45, 0.6, 0.68, 0.7, "mornings?|breakfast|sunrise"},
    {"lazy Sunday", 0.33, 0.7, 0.65, 0.6, "sundays?|brunch"},
    {"sunset", 0.42, 0.6, 0.68, 0.6, "sunsets?|golden hour"},
    {"dinner", 0.35, 1, 0.68, 0.9, "dinner(?: part(?:y|ies))?|cook(?:ing)?|wine(?: night)?|supper|restaurant"},
    {"café", 0.32, 1, 0.62, 0.7, "coffee(?: ?shop| ?house)?|caf[eé]s?|tea ?time|bookstore"},
    {"meditative", 0.05, 1, 0.55, 0.3, "meditat(?:e|ion|ive|ing)|yoga|breath(?:ing|e)|mindful(?:ness)?|savasana|healing"},
    {"epic", 0.82, 1, 0.55, 0.2, "epic|cinematic|heroic|battle|boss fight|gaming|trailer|mass(?= (?:bgm|songs?|entry|tamil))"},
    {"walking", 0.5, 0.8, 0.65, 0.5, "walk(?:s|ing)?|stroll(?:ing)?|hik(?:e|ing)"},
    {"slow", 0.25, 1, 0.5, 0, "slow(?:er)?(?: ones| songs?| jams?)?|ballads?|melod(?:y|ies)"},
    {"dreamy", 0.3, 0.8, 0.58, 0.5, "dream(?:y|ing)|ethereal|floaty|spacey|hazy"},
    {"nostalgic", 0.45, 0.2, 0.52, 0.5, "nostalgi(?:c|a)|memories|reminisc(?:e|ing)|childhood"},
    {"fun", 0.72, 0.7, 0.84, 0.9, "fun|silly|goofy|funny|kids'? party"}
};

+ (NSArray<YTMUFeelingWord *> *)feelings {
    static NSArray *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *m = [NSMutableArray array];
        for (size_t i = 0; i < sizeof kFeelings / sizeof *kFeelings; i++) {
            const FeelingRow *r = &kFeelings[i];
            YTMUFeelingWord *w = [YTMUFeelingWord new];
            w.label = @(r->label);
            w.pattern = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])(?:%s)(?![\\p{L}\\p{N}])", r->words];
            w.energy = r->e; w.energyWeight = r->ew; w.valence = r->v; w.valenceWeight = r->vw;
            [m addObject:w];
        }
        all = m;
    });
    return all;
}

+ (NSSet<NSString *> *)feelingWords {
    static NSSet *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        all = [NSSet setWithArray:[@"study studying homework focus reading coding work sleep sleeping sleepy bedtime night "
                                                    "midnight chill chilled relax relaxing relaxed mellow calm peaceful quiet soft gentle cozy "
                                                    "cosy lazy gym workout cardio training run running jogging hype hyped banger bangers party "
                                                    "birthday festival kuthu dance dancing club drive driving cruising roadtrip rain rainy "
                                                    "autumn melancholy melancholic moody dark sunny sunshine summer beach happy happier joyful "
                                                    "cheerful feel-good uplifting inspiring hopeful positive motivation upbeat lively energetic "
                                                    "energy intense powerful fast loud sad sadder cry crying lonely alone heartbreak "
                                                    "heartbroken breakup angry rage mad aggressive romantic romance love date wedding "
                                                    "anniversary sexy morning sunday brunch sunset dinner cooking coffee cafe meditation yoga "
                                                    "epic cinematic gaming walk walking slow ballad ballads melody melodies dreamy nostalgic "
                                                    "nostalgia fun funny drama vibe vibes mood" componentsSeparatedByString:@" "]];
    });
    return all;
}

+ (NSString *)corrected:(NSString *)word {
    static NSArray<NSString *> *targets; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableOrderedSet *m = [NSMutableOrderedSet orderedSetWithArray:[@"playlist playlists instrumental instrumentals acoustic throwback throwbacks classical country alternative electronic "
            "soundtrack popular favourite favorite favourites favorites christmas halloween lullaby lullabies female vocals explicit language languages different underrated" componentsSeparatedByString:@" "]];
        [m addObjectsFromArray:self.feelingWords.allObjects];
        [m addObjectsFromArray:self.languages.allKeys];
        targets = [m.array filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[a-z]{7,}"]];
    });
    NSString *w = word.lowercaseString, *rest = nil;
    if (w.length < 7 || [targets containsObject:w] || [self genresAskedIn:w rest:&rest].count) return nil;
    for (YTMUFeelingWord *f in self.feelings) if (Matches(w, f.pattern)) return nil;
    NSString *found = nil;
    for (NSString *t in targets) {
        if ([t characterAtIndex:0] != [w characterAtIndex:0] || Apart(w, t, 1) > 1) continue;
        // "workouts", "melodic": another form of the word, not a slip.
        if ([w hasPrefix:t] || [t hasPrefix:w]) return nil;
        found = found ?: t;
    }
    return found;
}

#pragma mark - Artists

// "Name=nickname,nickname"; * marks an everyday word or phrase (after a name: its nicknames too).
static NSString *const kArtists =
    @"Drake;Kendrick Lamar=kendrick;J. Cole=j cole,jcole;Kanye West=kanye,ye*;Travis Scott=travis;"
    @"The Weeknd=weeknd,the weekend*,weekend*,abel tesfaye;Juice WRLD=juice world,juicewrld,juice wrld;"
    @"XXXTENTACION=xxxtentacion,xxx tentacion,xtentacion;Lil Uzi Vert=lil uzi,uzi vert;Lil Baby;Lil Wayne;"
    @"Lil Peep;Lil Durk;Lil Tjay;Lil Yachty;Lil Nas X;Playboi Carti=carti,playboy carti;Post Malone=posty;"
    @"Eminem=slim shady;50 Cent=fifty cent;2Pac=tupac,tupac shakur;"
    @"The Notorious B.I.G.=biggie,notorious big,biggie smalls;JAY-Z=jay z,jayz;Nas*;Snoop Dogg;Dr. Dre=dre*;"
    @"Ice Cube*;N.W.A=nwa;Wu-Tang Clan=wu tang;A Tribe Called Quest;OutKast;Kid Cudi=cudi;A$AP Rocky=asap rocky;"
    @"A$AP Ferg=asap ferg;Tyler, The Creator=tyler the creator;Frank Ocean;Childish Gambino;Mac Miller;Logic*;"
    @"Future*;Young Thug;Gunna;21 Savage;Metro Boomin;Megan Thee Stallion;Cardi B;Nicki Minaj;Doja Cat;SZA;"
    @"Summer Walker;Brent Faiyaz;Bryson Tiller;PARTYNEXTDOOR=party next door*,pnd;6LACK;Khalid;H.E.R.;Kehlani;"
    @"Jhené Aiko=jhene aiko;Daniel Caesar;Giveon;Steve Lacy;Usher;Chris Brown;Ne-Yo=neyo;Trey Songz;Alicia Keys;"
    @"Beyoncé=beyonce;Rihanna=riri;Destiny's Child;Mary J. Blige;Lauryn Hill;Erykah Badu;D'Angelo;Miguel*;"
    @"The Kid LAROI=kid laroi;NF*;Machine Gun Kelly=mgk;Polo G;Rod Wave;"
    @"NBA YoungBoy=youngboy,nba youngboy,youngboy never broke again;Pop Smoke;Central Cee;Dave*;Stormzy;Skepta;"
    @"Ice Spice;Jack Harlow;Yeat;Don Toliver;Offset*;Migos;Roddy Ricch;DaBaby;"
    @"Suicideboys=suicide boys,uicideboy;Pitbull*;Flo Rida;Akon;T-Pain;Ja Rule;DMX;Ludacris;Nelly;"
    @"Taylor Swift=taylor*,t swift,tswift;Ed Sheran;Adele;Ariana Grande=ariana;Billie Eilish=billie ellish,billie elish;"
    @"Olivia Rodrigo;Sabrina Carpenter;Chappell Roan=chapell roan;Dua Lipa;Lady Gaga;Katy Perry;Miley Cyrus;"
    @"Selena Gomez;Demi Lovato;Justin Bieber=bieber;Shawn Mendes;Charlie Puth;Harry Styles;Niall Horan;"
    @"Zayn=zayn malik;One Direction=1d;Bruno Mars;Sam Smith;Lewis Capaldi;Tate McRae;Charli xcx=charli xcx;"
    @"Troye Sivan;Halsey;Lorde*;Sia;Ellie Goulding;Jessie J;P!nk=pink the singer;Kelly Clarkson;"
    @"Britney Spears=britney;Christina Aguilera;Justin Timberlake;Backstreet Boys;NSYNC=n sync;Spice Girls;"
    @"Westlife;Boyzone;Michael Jackson=mj;Madonna;Prince*;Whitney Houston;Mariah Carey;Celine Dion;Elton John;"
    @"Billy Joel;George Michael;Phil Collins;Lionel Richie;Stevie Wonder;Marvin Gaye;Aretha Franklin;"
    @"Earth, Wind & Fire=earth wind and fire;Bee Gees;ABBA;Boney M.;Queen*;The Beatles=beatles;"
    @"The Rolling Stones=rolling stones;Led Zeppelin;Pink Floyd;The Who*;The Doors*;The Beach Boys;"
    @"Fleetwood Mac;Eagles*;Creedence Clearwater Revival=ccr;Bob Dylan;Bob Marley=bob marley and the wailers;"
    @"Simon & Garfunkel=simon and garfunkel;David Bowie=bowie;Elvis Presley=elvis;Frank Sinatra=sinatra;"
    @"Nat King Cole;Louis Armstrong;Miles Davis;John Coltrane;Billie Holiday;Ella Fitzgerald;Norah Jones;Laufey;"
    @"AC/DC=acdc,ac dc;Guns N' Roses=guns n roses,guns and roses;Metallica;Iron Maiden;Black Sabbath;"
    @"Ozzy Osbourne;Megadeth;Slayer;Slipknot;System of a Down=soad;Korn;Limp Bizkit;Linkin Park;Rammstein;"
    @"Bring Me the Horizon=bmth;Avenged Sevenfold;Deftones;Tool*;Pantera;Nirvana;Pearl Jam;Soundgarden;"
    @"Alice in Chains;Foo Fighters;Red Hot Chili Peppers=rhcp,chili peppers;Rage Against the Machine=ratm;"
    @"Green Day;blink-182=blink 182,blink182;Sum 41;My Chemical Romance=mcr;Fall Out Boy;"
    @"Panic! at the Disco=panic at the disco;Paramore;Simple Plan*;Good Charlotte;Evanescence;Three Days Grace;"
    @"Breaking Benjamin;Nickelback;Creed*;Bon Jovi;Journey*;Aerosmith;Scorpions*;Def Leppard;KISS*;Van Halen;U2;"
    @"The Police*;The Cure*;The Smiths*=smiths*;Depeche Mode;New Order*;Joy Division;Tears for Fears;Duran Duran;"
    @"a-ha=a ha;Eurythmics;Toto*;Oasis*;Blur*;Radiohead;Coldplay;Muse*;Keane;The Killers*=killers*;"
    @"The Strokes*=strokes*;Arctic Monkeys;The 1975;Tame Impala;Imagine Dragons;OneRepublic=one republic;Maroon 5;"
    @"The Script*;Train*;Twenty One Pilots=21 pilots,twenty one pilots;Hozier;Mumford & Sons=mumford and sons;"
    @"The Lumineers;Bon Iver;Phoebe Bridgers;Mitski;Clairo;girl in red;beabadoobee;boygenius;Lana Del Rey=lana*;"
    @"Cigarettes After Sex;The Neighbourhood=the neighborhood;Wallows;Rex Orange County;Mac DeMarco;"
    @"Glass Animals;alt-J;MGMT;Foster the People;The xx;Florence + The Machine=florence and the machine;"
    @"Vampire Weekend;Arcade Fire;Gorillaz;Beach House;Mazzy Star;Cocteau Twins;Joji;keshi;Conan Gray;"
    @"Dominic Fike;d4vd;Noah Kahan;Zach Bryan;Morgan Wallen;Luke Combs;Chris Stapleton;Johnny Cash;Dolly Parton;"
    @"Willie Nelson;Garth Brooks;Shania Twain;Carrie Underwood;Kacey Musgraves;Teddy Swims;Benson Boone;"
    @"Alex Warren;Daft Punk;Avicii;Calvin Harris;David Guetta;Martin Garrix;Marshmello;Kygo;Skrillex;"
    @"Deadmau5=deadmau5,deadmouse;Swedish House Mafia;The Chainsmokers=chainsmokers;Alan Walker;Zedd;Diplo;"
    @"Major Lazer;Tiësto=tiesto;Armin van Buuren;Fred again..=fred again;Disclosure*;Flume*;ODESZA;"
    @"Porter Robinson;Illenium;Peggy Gou;Justice*;The Prodigy;The Chemical Brothers;Moby;Aphex Twin;"
    @"Bad Bunny=benito;J Balvin;Karol G;Rauw Alejandro;Daddy Yankee;Ozuna;Maluma;Shakira;Rosalía=rosalia;"
    @"Peso Pluma;Feid;Anitta;Enrique Iglesias;Luis Fonsi;Romeo Santos;Marc Anthony;Selena*;Burna Boy;Wizkid;"
    @"Davido;Tems*;Rema*;Asake;Ayra Starr;Fela Kuti;Tyla;BTS=bangtan;BLACKPINK=black pink;TWICE*;Stray Kids=skz;"
    @"SEVENTEEN*;EXO;NewJeans=new jeans*;LE SSERAFIM;aespa;IVE*;ITZY;TXT=tomorrow x together;ENHYPEN;NCT 127;"
    @"NCT DREAM;Red Velvet*;BIGBANG=big bang*;IU*;Jungkook=jung kook;Jimin;RM*;SUGA=agust d;j-hope;"
    @"ROSÉ=rose from blackpink;Jennie;Lisa*;PSY;(G)I-DLE=gidle;ATEEZ;YOASOBI;Kenshi Yonezu;Ado*;"
    @"Official HIGE DANdism;RADWIMPS;LiSA*;Eve*;Vaundy;Fujii Kaze;Utada Hikaru=hikaru utada;Mariya Takeuchi;"
    @"Tatsuro Yamashita;ONE OK ROCK;A.R. Rahman=ar rahman,a r rahman,arr,rahman;Anirudh Ravichander=anirudh;"
    @"Yuvan Shankar Raja=yuvan;Harris Jayaraj=harris*;Ilaiyaraaja=ilayaraja,ilaiyaraja,ilayaraaja;"
    @"G. V. Prakash Kumar=gv prakash,g v prakash,gvp;Santhosh Narayanan=santhosh narayan;D. Imman=imman;"
    @"Vijay Antony;Hiphop Tamizha=hip hop tamizha,hiphop tamizha adhi;Sid Sriram;Sai Abhyankkar=sai abhyankar;"
    @"S. P. Balasubrahmanyam=spb,sp balasubrahmanyam;K. J. Yesudas=yesudas,kj yesudas;"
    @"K. S. Chithra=chithra,ks chithra;S. Janaki=janaki;Hariharan;Karthik*;Chinmayi=chinmayi sripada;"
    @"Benny Dayal;Haricharan;Vijay Prakash;Sean Roldan;Sam C.S.=sam cs;Deva*;Vidyasagar;Devi Sri Prasad=dsp;"
    @"Thaman S=thaman,s thaman;Mani Sharma;M. M. Keeravani=keeravani,mm keeravani;Sushin Shyam;"
    @"Vineeth Sreenivasan;Hesham Abdul Wahab;Gopi Sundar;Jakes Bejoy;Dabzee;Vedan;Arivu;Paal Dabba;Asal Kolaar;"
    @"Dhanush;Arijit Singh=arijit;Atif Aslam=atif;Shreya Ghoshal=shreya goshal,shreya;Sonu Nigam;Neha Kakkar;"
    @"Armaan Malik;Jubin Nautiyal;Darshan Raval;Pritam;Vishal-Shekhar=vishal shekhar;"
    @"Shankar-Ehsaan-Loy=shankar ehsaan loy;Amit Trivedi;Mohit Chauhan;KK*;Udit Narayan;Alka Yagnik;Kumar Sanu;"
    @"Kishore Kumar;Lata Mangeshkar=lata*;Mohammed Rafi=rafi*,mohd rafi;Asha Bhosle;Jagjit Singh;"
    @"Nusrat Fateh Ali Khan=nusrat,nfak;Rahat Fateh Ali Khan=rahat;Badshah;Yo Yo Honey Singh=honey singh;"
    @"Raftaar;DIVINE*;Emiway Bantai=emiway;KR$NA=krsna;King*;Seedhe Maut;Prateek Kuhad;Anuv Jain;"
    @"The Local Train;Diljit Dosanjh=diljit;AP Dhillon;Sidhu Moose Wala=sidhu moosewala,sidhu;Karan Aujla;Shubh*;"
    @"Guru Randhawa;B Praak;Hardy Sandhu;Jasleen Royal;Aditya Rikhari;Talha Anjum;Hasan Raheem;Young Stunners;"
    @"Ali Sethi;Yohani;Bathiya and Santhush=bns,bathiya & santhush;Iraj;Sanuka Wickramasinghe=sanuka;Centigradz;"
    @"Daddy*;Wasthi;Dinesh Gamage;Amaradeva=w d amaradeva;Victor Rathnayake;Clarence Wijewardena;Sunil Perera;"
    @"Gypsies*;Chitral Somapala;Kasun Kalhara;Umaria;Ridma Weerawardena;Stromae;Aya Nakamura;"
    @"Édith Piaf=edith piaf;Indila;Fairuz;Umm Kulthum=oum kalthoum,um kulthum;Amr Diab;Nancy Ajram;Tarkan;"
    @"Måneskin=maneskin;Andrea Bocelli;Ludovico Einaudi;Hans Zimmer;Yiruma;Mozart=wolfgang amadeus mozart;"
    @"Beethoven=ludwig van beethoven;Bach*=johann sebastian bach;Chopin=frederic chopin;Debussy=claude debussy;"
    @"Vivaldi=antonio vivaldi;Amy Winehouse;Sade*;Etta James;Nina Simone;Tracy Chapman;Jeff Buckley;John Mayer;"
    @"Jason Mraz;Jack Johnson;James Arthur;James Blunt;Passenger*;Birdy*;Calum Scott;Gracie Abrams;"
    @"Reneé Rapp=renee rapp;Addison Rae;Raye*;Doechii;GloRilla;Sexyy Red;Latto;Coi Leray;Bebe Rexha;"
    @"Clean Bandit;Jonas Brothers;5 Seconds of Summer=5sos;The Vamps*;Little Mix*;Fifth Harmony;"
    @"The Pussycat Dolls=pussycat dolls;Black Eyed Peas=the black eyed peas;Gwen Stefani;No Doubt*;"
    @"Avril Lavigne=avril;Vanessa Carlton;Natasha Bedingfield;Nelly Furtado;Timbaland;Missy Elliott;Aaliyah;TLC;"
    @"Boyz II Men=boys ii men,boyz 2 men;Air Supply*;Bread*;Bryan Adams;Richard Marx;Chicago*;REO Speedwagon;"
    @"Foreigner*;Survivor*;Kenny Rogers;Kenny G;Yanni;Enya";

static void ReadArtists(NSDictionary **known, NSSet **everyday) {
    static NSDictionary *names; static NSSet *plain; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        NSMutableSet *p = [NSMutableSet set];
        for (NSString *entry in [kArtists componentsSeparatedByString:@";"]) {
            NSArray<NSString *> *parts = [entry componentsSeparatedByString:@"="];
            BOOL star = [parts[0] hasSuffix:@"*"];
            NSString *name = star ? [parts[0] substringToIndex:parts[0].length - 1] : parts[0];
            NSString *key = [YTMUArtistNames normalized:name];
            if (!m[key]) m[key] = name;
            if (star) [p addObject:key];
            // "Simon & Garfunkel" is also typed with "and".
            NSString *spelled = [YTMUArtistNames normalized:[name stringByReplacingOccurrencesOfString:@"&" withString:@"and"]];
            if (!m[spelled]) m[spelled] = name;
            for (NSString *nick in parts.count > 1 ? [parts[1] componentsSeparatedByString:@","] : @[]) {
                BOOL plain = [nick hasSuffix:@"*"];
                NSString *n = plain ? [nick substringToIndex:nick.length - 1] : nick;
                if (!m[n]) m[n] = name;
                if (plain || star) [p addObject:n];
            }
        }
        names = m; plain = p;
    });
    if (known) *known = names;
    if (everyday) *everyday = plain;
}

+ (NSDictionary<NSString *, NSString *> *)knownArtists { NSDictionary *d; ReadArtists(&d, NULL); return d; }
+ (NSSet<NSString *> *)everydayNames { NSSet *s; ReadArtists(NULL, &s); return s; }
@end
