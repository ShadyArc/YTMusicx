#import "YTMUMixing.h"
#import "MusicModel/mx_change.h"
#import "MusicModel/mx_order.h"
#import "../Musicx/MXBeatStore.h"

// How sure a speed is to be the one at the song's edge. A preview comes from the middle of the
// song: of the songs heard in full, about one in ten starts or ends without a beat it had there.
static const double kPreviewTrust = 0.9;
static const double kNoBeatInPreviewTrust = 0.6; // it may still have one at its start or ending
static const double kLookedUpTrust = 0.6;

static mx_order_edge EdgeOf(YTMUSongFeatures *f, MXSongEdge edge) {
    MXHeard heard;
    if ([[MXBeatStore shared] heard:&heard edge:edge of:f.videoId]) {
        const mx_song_beats *b = &heard.beats;
        BOOL steady = b->beats > 0 && b->period > 0 && b->steady >= MX_MIX_STEADY && b->tight >= MX_MIX_TIGHT;
        return (mx_order_edge){steady ? 60 / b->period : 0, 1};
    }
    if (f.speedDone) {
        BOOL steady = f.speed > 0 && f.speedSteady >= MX_MIX_STEADY;
        return (mx_order_edge){steady ? f.speed : 0, steady ? kPreviewTrust : kNoBeatInPreviewTrust};
    }
    return f.bpm > 0 ? (mx_order_edge){f.bpm, kLookedUpTrust} : (mx_order_edge){-1, 0};
}

double YTMUMixChance(YTMUSongFeatures *from, YTMUSongFeatures *to) {
    if (!from || !to) return 0;
    return mx_mix_chance(EdgeOf(from, MXSongEnding), EdgeOf(to, MXSongStart));
}
