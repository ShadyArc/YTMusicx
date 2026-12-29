#import "YTMUSongChecks.h"
#import "YTMUSongFixes.h"
#import "YTMUStylePlaces.h"
#import "YTMUGenreEvidence.h"
#import "YTMUSongLanguage.h"
#import "YTMUVocabulary.h"
#import "YTMUVibeInterpreter.h"
#import "YTMUTextMatching.h"

#pragma mark - What's known of a song

double YTMUEnergyOf(YTMUSongFeatures *f) {
    NSArray<NSNumber *> *said = f.fixed[YTMUFixFeel];
    if (said.count == 2) return said[0].doubleValue;
    double heard = f.sound ? f.sound.energy : -1;
    return heard >= 0 ? heard : f.energy;
}

double YTMUValenceOf(YTMUSongFeatures *f) {
    NSArray<NSNumber *> *said = f.fixed[YTMUFixFeel];
    if (said.count == 2) return said[1].doubleValue;
    double heard = f.sound ? f.sound.valence : -1;
    return heard >= 0 ? heard : f.valence;
}

NSInteger YTMUInstrumental(YTMUSongFeatures *f) {
    NSString *said = f.fixed[YTMUFixSinger] ?: f.fixed[YTMUFixLanguage];
    if (said) return [said isEqualToString:@"none"];
    if (f.instrumental >= 0) return f.instrumental;
    return f.sound ? [f.sound instrumental] : -1;
}

// How sure the music model is that it hears singing. Measured on real ones: dance remixes with a few words
// 0.01 to 0.66, songs sung all through 0.73 and up.
static const double kSungThrough = 0.7;

BOOL YTMUIsClubTrack(YTMUSongFeatures *f) {
    BOOL remix = [f.version containsString:@"remix"];
    if (!f.sound) return remix && YTMUStoreSays(f.genres, @"edm") >= YTMUSaysLikely;
    NSString *first = [f.sound genreWords].firstObject;
    if (!first) return NO;
    BOOL club = NO;
    for (NSString *g in @[@"house", @"techno", @"trance", @"dubstep", @"drum and bass", @"edm"]) club = club || YTMUSoundSays(@[first], g) == YTMUSaysYes;
    if (!club) return NO;
    double voice = [f.sound mood:@"voice"];
    return voice >= 0 ? voice < kSungThrough : remix;
}

YTMUFit YTMUCheckSinging(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why) {
    BOOL beat = [q.vocals isEqualToString:@"beat"];
    if (!beat && ![q.vocals isEqualToString:@"sung"]) return YTMUFitYes;
    double voice = f.sound ? [f.sound mood:@"voice"] : -1;
    if (f.fixed[YTMUFixSinger] || voice < 0 || YTMUInstrumental(f) == 1) {
        if (YTMUInstrumental(f) == 1) return beat ? YTMUFitYes : YTMUFitNo;
        if (voice < 0) {
            // Not heard: most songs are sung. Dance remixes and these kinds may well not be.
            BOOL remix = [f.version containsString:@"remix"] && YTMUStoreSays(f.genres, @"edm") >= YTMUSaysLikely, wordless = NO;
            for (NSString *g in @[@"classical", @"ambient", @"lofi"]) wordless = wordless || YTMUGenreMatches(f.kinds, g);
            if (why) *why = beat ? @"?mostly beat" : @"?to sing along to";
            if (remix || wordless) return YTMUFitUnchecked;
            if (!beat && why) *why = nil;
            return beat ? YTMUFitIfChecked : YTMUFitYes;
        }
    }
    if (beat ? voice < kSungThrough : voice >= kSungThrough) return YTMUFitYes;
    if (why) *why = beat ? @"sung all through" : @"mostly beat";
    return !beat && voice >= 0.5 ? YTMUFitClose : YTMUFitNo;
}

NSString *YTMUSinger(YTMUSongFeatures *f) {
    if (f.fixed[YTMUFixSinger]) return f.fixed[YTMUFixSinger];
    // "group" only says there are several: the voice heard says more.
    if (f.vocalGender.length && ![f.vocalGender isEqualToString:@"group"]) return f.vocalGender;
    return [f.sound singer] ?: f.vocalGender;
}

BOOL YTMUGenreMatches(NSArray<NSString *> *songGenres, NSString *genre) {
    for (NSString *syn in [YTMUVibeInterpreter genreSynonyms:genre])
        for (NSString *g in songGenres) if ([g containsString:syn]) return YES;
    return NO;
}

#pragma mark - How it feels

// The range that's what was asked for. Asking for a lot (or very little) of something has no upper (or
// lower) end: for the gym, wilder than the target is fine. "Lively" does: it isn't wild.
static void Range(double target, double *lo, double *hi) {
    *lo = target >= 0.6 ? MAX(0.55, target - 0.2) : target <= 0.3 ? 0 : target - 0.2;
    *hi = target <= 0.4 ? MIN(0.45, target + 0.2) : target >= 0.7 ? 1 : target + 0.15;
}

static double Outside(double v, double lo, double hi) { return v < lo ? v - lo : v > hi ? v - hi : 0; }

static NSString *const kCalmer = @"calmer than you asked", *const kWilder = @"more intense than you asked",
                *const kSadder = @"sadder than you asked", *const kHappier = @"happier than you asked";

// Outside in energy and in mood, signed: below what was asked for is negative.
static void Off(YTMUSongFeatures *f, YTMUVibeQuery *q, double *energy, double *mood) {
    double lo, hi, e = YTMUEnergyOf(f), v = YTMUValenceOf(f);
    *energy = *mood = 0;
    if (q.energy >= 0) { Range(q.energy, &lo, &hi); *energy = Outside(e, lo, hi); }
    if (q.maxEnergy >= 0 && e > q.maxEnergy + 0.05) *energy = MAX(*energy, e - q.maxEnergy);
    if (q.valence >= 0) { Range(q.valence, &lo, &hi); *mood = Outside(v, lo, hi); }
    if (q.minValence >= 0 && v < q.minValence - 0.05) *mood = MIN(*mood, v - q.minValence);
}

double YTMUFeelingOff(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why) {
    double energy, mood;
    Off(f, q, &energy, &mood);
    if (why && (energy != 0 || mood != 0))
        *why = fabs(energy) >= fabs(mood) ? (energy < 0 ? kCalmer : kWilder) : (mood < 0 ? kSadder : kHappier);
    return MAX(fabs(energy), fabs(mood));
}

// How far off a song's energy and mood typically are: heard (measured on 2,000 songs people rated,
// tools/musicmodel/train_feelings.py), and guessed from its details.
static const double kHeardOff[2] = {0.12, 0.14}, kGuessedOff[2] = {0.18, 0.20};

// The chance that it's really in the range, for how far off it may be. No end: nothing is too much.
static double ChanceIn(double v, double lo, double hi, double off) {
    double above = lo <= 0 ? 1 : 0.5 * erfc((lo - v) / (off * M_SQRT2)), over = hi >= 1 ? 0 : 0.5 * erfc((hi - v) / (off * M_SQRT2));
    return MAX(0, above - over);
}

double YTMUFeelingCloseness(YTMUSongFeatures *f, YTMUVibeQuery *q) {
    double sum = 0, weight = 0, lo, hi;
    BOOL known = f.fixed[YTMUFixFeel] || f.aiKnown;
    if (q.energy >= 0 || q.maxEnergy >= 0) {
        lo = 0; hi = 1;
        if (q.energy >= 0) Range(q.energy, &lo, &hi);
        if (q.maxEnergy >= 0) hi = MIN(hi, q.maxEnergy);
        sum += ChanceIn(YTMUEnergyOf(f), lo, hi, (known || (f.sound && f.sound.energy >= 0) ? kHeardOff : kGuessedOff)[0]);
        weight += 1;
    }
    if (q.valence >= 0 || q.minValence >= 0) {
        lo = 0; hi = 1;
        if (q.valence >= 0) Range(q.valence, &lo, &hi);
        if (q.minValence >= 0) lo = MAX(lo, q.minValence);
        sum += ChanceIn(YTMUValenceOf(f), lo, hi, (known || (f.sound && f.sound.valence >= 0) ? kHeardOff : kGuessedOff)[1]);
        weight += 1;
    }
    return weight > 0 ? sum / weight : 0.5;
}

// How far off it is, and how sure that is: heard by the music model, or known to the AI, is enough to
// rule a song out. An estimate from its text isn't.
static YTMUFit HowFar(double off, BOOL sure) {
    if (off == 0) return sure ? YTMUFitYes : YTMUFitUnchecked;
    if (off <= (sure ? 0.12 : 0.2)) return YTMUFitClose;
    // A guess never rules a song out, but one far off has to be heard first.
    if (sure) return off > 0.35 ? YTMUFitNo : YTMUFitLoosened;
    return off > 0.45 ? YTMUFitIfChecked : YTMUFitLoosened;
}

YTMUFit YTMUCheckFeeling(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why) {
    BOOL asksEnergy = q.energy >= 0 || q.maxEnergy >= 0, asksMood = q.valence >= 0 || q.minValence >= 0;
    if (!asksEnergy && !asksMood) return YTMUFitYes;
    double energy, mood;
    Off(f, q, &energy, &mood);
    BOOL said = f.fixed[YTMUFixFeel] != nil;
    BOOL energySure = said || f.aiKnown || (f.sound && f.sound.energy >= 0), moodSure = said || f.aiKnown || (f.sound && f.sound.valence >= 0);
    YTMUFit byEnergy = asksEnergy ? HowFar(fabs(energy), energySure) : YTMUFitYes, byMood = asksMood ? HowFar(fabs(mood), moodSure) : YTMUFitYes;
    BOOL energyWorse = byEnergy != byMood ? byEnergy > byMood : fabs(energy) >= fabs(mood);
    YTMUFit fit = MAX(byEnergy, byMood);
    if (why && fit >= YTMUFitClose) {
        // Little to go by, and not far off: it can't be said how it differs.
        if (fit == YTMUFitClose && !(energyWorse ? energySure : moodSure)) *why = @"?in the mood you asked for";
        else *why = energyWorse ? (energy < 0 ? kCalmer : kWilder) : (mood < 0 ? kSadder : kHappier);
    }
    return fit;
}

YTMUFit YTMUCheckTempo(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why) {
    if (q.minTempo <= 0 && q.maxTempo <= 0) return YTMUFitYes;
    double bpm = f.tempo;
    if (bpm <= 0) {
        if (!f.detailsDone) return YTMUFitIfChecked;
        if (why) *why = @"of a speed that isn't known";
        return YTMUFitLoosened;
    }
    // Speeds are often told at half (85 for 170). That counts for songs that feel fast; no beat is
    // danced at 200, and a fast song never counts as slow.
    BOOL told = !f.fixed[YTMUFixSpeed] && q.minTempo >= 140 && bpm <= 100 && YTMUEnergyOf(f) >= 0.45;
    double least = DBL_MAX, off = 0;
    for (double k = 1; k <= (told ? 2 : 1); k++) {
        double v = bpm * k, d = q.minTempo > 0 && v < q.minTempo ? v - q.minTempo : q.maxTempo > 0 && v > q.maxTempo ? v - q.maxTempo : 0;
        if (fabs(d) < least) { least = fabs(d); off = d; }
    }
    if (least <= 2) return YTMUFitYes;
    if (why) *why = off < 0 ? @"slower than you asked" : @"faster than you asked";
    return least <= 8 ? YTMUFitClose : least <= 20 ? YTMUFitLoosened : YTMUFitNo;
}

#pragma mark - Genre

// Measured on the same 3,500 songs (YTMUStylePlaces.h). A genre the model has more styles for than
// this has one near in most songs. And with neither the genre nor one close to it among the first 25,
// it's another genre: 4% of the songs that are of it are lost, and over half of the others.
static const NSUInteger kFewStyles = 40;
static const NSInteger kNothingClose = 25;

// They said what kind it is: only that counts.
static YTMUFit SaidGenre(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL found, NSString **why) {
    YTMUSays says = YTMUSaysNo;
    for (NSString *g in q.genres) {
        YTMUSays s = YTMUStoreSays([f kinds], g);
        NSArray *scene = YTMUSceneLanguages(g); // pop in Korean is K-pop
        if (scene && s >= YTMUSaysMaybe && [scene containsObject:YTMUWordsLanguage(f) ?: @""]) s = YTMUSaysYes;
        says = MAX(says, s);
    }
    if (says >= YTMUSaysLikely || (says == YTMUSaysMaybe && found)) return YTMUFitYes; // a wider name, and a search for it found the song
    if (why) *why = says == YTMUSaysMaybe ? [@"~" stringByAppendingString:q.genres.firstObject] : @"of another genre";
    return says == YTMUSaysMaybe ? YTMUFitLoosened : YTMUFitNo;
}

YTMUFit YTMUCheckGenre(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL found, NSString **why) {
    if (!q.genres.count) return YTMUFitYes;
    if (f.fixed[YTMUFixKind]) return SaidGenre(f, q, found, why);
    NSArray<NSString *> *heard = f.sound ? [f.sound genreWords] : @[];
    YTMUSays store = YTMUSaysNothing, sound = YTMUSaysNothing;
    NSString *text = [NSString stringWithFormat:@" %@ ", [f searchableText]];
    for (NSString *g in q.genres) {
        store = MAX(store, YTMUStoreSays(f.genres, g));
        // Measured on 3,498 songs: what the model names first is 8 to 14 times likelier for a song that
        // is of the genre than for one that isn't, what it names second or third 3 to 5 times.
        YTMUSays says = YTMUSoundSays(heard, g);
        if (says == YTMUSaysYes && YTMUSoundSays(@[heard[0]], g) != YTMUSaysYes) says = YTMUSaysLikely;
        sound = MAX(sound, says);
        if (YTMUStoreSays(f.aiGenres, g) == YTMUSaysYes) return YTMUFitYes;
        for (NSString *w in YTMUGenreOwnWords(g))
            if (w.length > 2 && [text containsString:[NSString stringWithFormat:@" %@ ", w]]) found = YES; // named in its title: as good as a search for it
    }
    if (store == YTMUSaysYes) return YTMUFitYes;
    // It names its first few styles; further down its list says more: near the top it may well be this
    // genre, and when nothing close to it comes near either, it isn't.
    BOOL far = NO, between = NO;
    if (sound == YTMUSaysNo) {
        NSInteger own = NSNotFound, close = NSNotFound;
        NSUInteger most = 0; // styles of its own the model has, for the genre with most of them
        for (NSString *g in q.genres) {
            NSString *styles = YTMUGenreStyles(g, NO);
            most = MAX(most, YTMUStylesMatching(styles));
            own = MIN(own, YTMUStylePlace(f.sound, styles));
            close = MIN(close, YTMUStylePlace(f.sound, YTMUGenreStyles(g, YES)));
        }
        // With one style or none of its own (drill, lo-fi beats) it can only name the ones close to it.
        NSInteger place = most > kFewStyles ? NSNotFound : most <= 1 ? close : own;
        if (place < YTMUStyleNear) sound = YTMUSaysMaybe;
        else if (close != NSNotFound) { far = close >= kNothingClose; between = !far && most <= kFewStyles; }
    }
    // K-pop is pop in Korean, however it sounds; in another language it isn't.
    NSArray *scene = q.genres.count == 1 ? YTMUSceneLanguages(q.genres[0]) : nil;
    if (scene) {
        NSString *lang = YTMUSongLanguage(f, [NSString stringWithFormat:@"%@ %@", f.title ?: @"", f.artist ?: @""], nil, nil);
        BOOL could = store == YTMUSaysMaybe || store == YTMUSaysLikely || sound >= YTMUSaysMaybe;
        if ([q.genres[0] isEqualToString:@"city pop"]) could = sound >= YTMUSaysLikely; // a kind of Japanese pop, not all of it
        if ([scene containsObject:lang ?: @""] && could) return YTMUFitYes;
        if (lang && ![scene containsObject:lang] && ![lang isEqualToString:@"en"]) { if (why) *why = @"of another genre"; return YTMUFitNo; }
        if (!found && store != YTMUSaysLikely) return could || store == YTMUSaysNothing ? YTMUFitIfChecked : YTMUFitNo;
    }
    NSString *maybe = [@"~" stringByAppendingString:q.genres.firstObject], *other = @"of another genre";
    YTMUFit fit;
    if (sound == YTMUSaysYes) { // likely; sure once the store or a search says so too
        fit = store == YTMUSaysNo || (store == YTMUSaysNothing && !found) ? YTMUFitUnchecked : YTMUFitYes;
        other = maybe;
    } else if (sound == YTMUSaysLikely) {
        if (store == YTMUSaysNo) { fit = found ? YTMUFitLoosened : YTMUFitNo; if (found) other = maybe; } // a search finds others too: it fills no list
        else if (found || store == YTMUSaysLikely) fit = YTMUFitYes;
        else { fit = store == YTMUSaysMaybe ? YTMUFitUnchecked : YTMUFitIfChecked; other = maybe; }
    } else if (sound == YTMUSaysNo) { // it was heard, and sounds like something else
        if (store == YTMUSaysLikely) { fit = found ? YTMUFitClose : YTMUFitLoosened; other = maybe; }
        else if (store == YTMUSaysNo) fit = YTMUFitNo;
        else if (found) { fit = far ? YTMUFitLoosened : between ? YTMUFitUnchecked : YTMUFitClose; if (far || between) other = maybe; }
        else fit = store == YTMUSaysMaybe ? YTMUFitNo : YTMUFitIfChecked;
    } else if (store == YTMUSaysNo) { fit = found ? YTMUFitLoosened : YTMUFitNo; if (found) other = maybe; }
    else if (found) fit = YTMUFitYes; // by a search for it, and nothing against it
    else {
        // Only something that says it's of that genre will do: guessing would fill the list with others.
        other = maybe;
        if (store == YTMUSaysLikely) fit = YTMUFitUnchecked;
        else fit = store == YTMUSaysMaybe || sound == YTMUSaysMaybe ? YTMUFitLoosened : YTMUFitIfChecked;
    }
    if (why && fit != YTMUFitYes && (fit != YTMUFitUnchecked || other == maybe) && fit != YTMUFitIfChecked) *why = other;
    return fit;
}

BOOL YTMUSoundsLikeStyle(YTMUSongFeatures *f, NSString *style) {
    YTMUStyle *s = [YTMUVocabulary styleNamed:style];
    if (s && f.sound) for (NSString *h in [f.sound genreWords]) if (Matches(h, s.heard)) return YES;
    return NO;
}

double YTMUStyleOdds(YTMUSongFeatures *f, NSArray<NSString *> *styles) {
    if (!f.sound || !styles.count) return 0;
    NSInteger place = NSNotFound;
    for (NSString *name in styles) {
        if (YTMUSoundsLikeStyle(f, name)) return 1.5;
        place = MIN(place, YTMUStylePlace(f.sound, [YTMUVocabulary styleNamed:name].heard));
    }
    if (place == NSNotFound) return [f.sound genreWords].count ? -0.3 : 0; // heard before places could be told
    // How much more often songs of the style come at this place than others of its family, measured on
    // the songs of YTMUStylePlaces.h.
    static const struct { NSInteger before; double odds; } kOdds[] = {{5, 1.1}, {8, 0.4}, {25, -0.3}, {40, -0.7}, {90, -1.2}, {NSIntegerMax, -2.1}};
    for (int i = 0; ; i++) if (place < kOdds[i].before) return kOdds[i].odds;
}

YTMUFit YTMUCheckStyle(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL found, double around, NSString **why) {
    if (!q.styles.count) return YTMUFitYes;
    NSString *text = [[NSString stringWithFormat:@"%@ %@", [f searchableText], f.fixed[YTMUFixKind] ? @"" : [f.aiGenres componentsJoinedByString:@" , "] ?: @""] lowercaseString];
    for (NSString *name in q.styles) {
        YTMUStyle *s = [YTMUVocabulary styleNamed:name];
        if (!s || Matches(text, s.pattern)) return YTMUFitYes; // its title, album or genre says so
    }
    // The model often names a neighbour of the style, so what found the song and who it's by count as well.
    double sound = YTMUStyleOdds(f, q.styles), odds = sound + around + (found ? 1.0 : -0.8);
    if (odds >= 1.0 && found) return YTMUFitYes; // sound alone is right about half the time
    if (why) *why = [@"~" stringByAppendingString:q.styles.firstObject];
    if (odds >= 0.25) return YTMUFitUnchecked;
    if (!sound) return YTMUFitIfChecked;
    return odds >= -1.5 || found ? YTMUFitLoosened : YTMUFitNo;
}

YTMUFit YTMUCheckGenresLeftOut(YTMUSongFeatures *f, YTMUVibeQuery *q, NSString **why) {
    if (f.fixed[YTMUFixKind]) {
        for (NSString *g in q.excludeGenres) if (YTMUStoreSays([f kinds], g) >= YTMUSaysLikely) {
            if (why) *why = [@"really " stringByAppendingString:g];
            return YTMUFitNo;
        }
        return YTMUFitYes;
    }
    NSArray<NSString *> *heard = f.sound ? [f.sound genreWords] : @[];
    YTMUFit fit = YTMUFitYes;
    for (NSString *g in q.excludeGenres) {
        // K-pop is what pop in Korean is, and nothing in English is: a song's language counts for these.
        NSArray<NSString *> *scene = YTMUSceneLanguages(g);
        // Songs asked for in just that language are in it, however their words were read.
        BOOL home = scene && q.languages.count;
        for (NSString *l in q.languages) home = home && [scene containsObject:l];
        home = home || [scene containsObject:YTMUWordsLanguage(f) ?: @""];
        YTMUSays store = YTMUStoreSays(f.genres, g), sound = YTMUSoundSays(heard, g);
        if (store == YTMUSaysYes || sound == YTMUSaysYes || YTMUStoreSays(f.aiGenres, g) == YTMUSaysYes) {
            if (why) *why = [@"really " stringByAppendingString:g];
            return YTMUFitNo;
        }
        if (home && heard.count && YTMUSoundSays(@[heard[0]], g) == YTMUSaysMaybe) {
            if (why) *why = [@"really " stringByAppendingString:g];
            return YTMUFitNo;
        }
        if (sound != YTMUSaysNothing || store == YTMUSaysNo) continue;
        // Nobody heard it. Filed under a wider name it may well be one; with nothing known it most likely isn't.
        BOOL may = scene ? home || store == YTMUSaysLikely : store >= YTMUSaysMaybe;
        if (scene && !may) continue;
        fit = MAX(fit, home && store >= YTMUSaysMaybe ? YTMUFitIfChecked : YTMUFitUnchecked);
        if (may && why) *why = [@"~not " stringByAppendingString:g];
    }
    return fit;
}

#pragma mark - Hits and hidden gems

YTMUFit YTMUCheckPopularity(YTMUSongFeatures *f, YTMUVibeQuery *q, NSInteger low, NSInteger high, NSString **why) {
    if (!q.popularity.length) return YTMUFitYes;
    if (f.rank <= 0) return YTMUFitUnchecked;
    BOOL hits = [q.popularity isEqualToString:@"hits"];
    if (hits ? f.rank >= high : f.rank <= low) return YTMUFitYes;
    if (why) *why = hits ? @"less known" : @"well known";
    if (hits) return f.rank > low ? YTMUFitClose : YTMUFitLoosened;
    return f.rank < (low + high) / 2 ? YTMUFitLoosened : YTMUFitNo; // "somewhat known" is seldom a find
}

#pragma mark - What it's about

// Other words for a theme, in a title or in lyrics.
static NSString *ThemePattern(NSString *theme) {
    static NSDictionary<NSString *, NSString *> *more; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *broken = @"heartbreak|heart ?broken|broken heart|broke(?:n)? up|break ?up|breaking up|goodbye|without you|over you|miss(?:ing)? you|left me|leave me|let you go|moving on|my ex";
        more = @{@"heartbreak": broken, @"breakup": broken, @"breakups": broken, @"breaking up": broken, @"heartbroken": broken,
                 @"love": @"love|lover|in love|my heart|kiss", @"falling in love": @"love|falling|fell for|my heart|kiss",
                 @"rain": @"rain|storm|thunder|umbrella", @"summer": @"summer|sunshine|beach|heat ?wave", @"winter": @"winter|snow|cold|december",
                 @"christmas": @"christmas|santa|jingle|xmas|sleigh|mistletoe|holy night", @"night": @"night|midnight|moon|tonight",
                 @"money": @"money|cash|rich|dollars?|bands|paid|millionaire", @"friends": @"friends?|homies|brothers|crew", @"friendship": @"friends?|homies|brothers|crew",
                 @"home": @"home|hometown|house", @"freedom": @"free|freedom", @"road": @"road|highway|drive|driving", @"driving": @"road|highway|drive|driving|car",
                 @"missing someone": @"miss you|missing you|without you|come back|wish you were", @"family": @"family|mother|father|mama|mom|dad|son|daughter|brother|sister",
                 @"death": @"die|died|death|heaven|gone|grave", @"dancing": @"danc(?:e|ing)|dance ?floor", @"space": @"space|stars?|moon|rocket|planet|galaxy", @"growing up": @"grow(?:ing)? up|young|kid|childhood|seventeen|older"};
    });
    NSString *known = more[theme.lowercaseString];
    if (known) return [NSString stringWithFormat:@"\\b(?:%@)\\b", known];
    NSString *word = Escaped(theme);
    return [NSString stringWithFormat:@"\\b%@(?:s|es)?\\b", word];
}

YTMUFit YTMUCheckThemes(YTMUSongFeatures *f, NSString *title, YTMUVibeQuery *q, BOOL found, NSString **why) {
    if (!q.themes.count) return YTMUFitYes;
    BOOL titled = NO, sounds = NO;
    for (NSString *theme in q.themes) {
        if ([theme hasPrefix:@"title:"]) {
            titled = YES;
            NSString *word = Escaped([theme substringFromIndex:6]);
            if (Matches(title, [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?![\\p{L}\\p{N}])", word])) return YTMUFitYes;
            continue;
        }
        NSString *pattern = ThemePattern(theme);
        if (Matches(title, pattern) || (f.lyrics.length && Matches(f.lyrics, pattern))) return YTMUFitYes;
        if (f.sound && [f.sound theme:theme] >= 0.3) sounds = YES;
    }
    if (titled) return YTMUFitNo; // the title is there to read
    if (found || sounds) return YTMUFitYes;
    if (YTMUInstrumental(f) == 1) return YTMUFitNo;
    if (!f.lyricsDone) return YTMUFitIfChecked;
    // The words are there and don't say it. Only in English, the words looked for are.
    if (f.lyrics.length && [YTMUWordsLanguage(f) ?: f.language ?: @"en" isEqualToString:@"en"]) return YTMUFitNo;
    if (why) *why = [NSString stringWithFormat:@"~about %@", q.themes.firstObject];
    return YTMUFitLoosened;
}

#pragma mark - Which recording

YTMUFit YTMUCheckVersion(YTMUSongFeatures *f, YTMUVibeQuery *q, BOOL theirs, NSString **why) {
    NSString *version = f.version.lowercaseString ?: @"";
    if (q.versions.count) {
        for (NSString *v in q.versions) if ([version containsString:v]) return YTMUFitYes;
        if (why) *why = [@"not " stringByAppendingString:q.versions.firstObject];
        return YTMUFitNo;
    }
    if (!version.length || theirs || q.anyVersion) return YTMUFitYes;
    // Asked for in another way: an acoustic version for "acoustic songs", a piano one for no singing.
    if ([q.vocals isEqualToString:@"instrumental"] && Matches(version, @"\\b(?:instrumental|piano|orchestral|lofi)\\b")) return YTMUFitYes;
    for (NSString *g in q.genres) {
        if ([g isEqualToString:@"acoustic"] && Matches(version, @"\\b(?:acoustic|unplugged)\\b")) return YTMUFitYes;
        if ([[g stringByReplacingOccurrencesOfString:@"-" withString:@""] isEqualToString:@"lofi"] && [version containsString:@"lofi"]) return YTMUFitYes;
    }
    if (why) *why = version;
    return YTMUFitNo;
}
