#import <Foundation/Foundation.h>

// Temporary test log: how YouTube Music gets and plays a song's audio, and how song
// changes go. Written by MusicxProbe.x, shared from Musicx Settings.
NSString *MXProbeLogPath(void);
// A line in the test log (main thread or not).
void MXProbeNote(NSString *line);
// The names of the app's own classes about accounts, once: other ways to tell who's signed in.
void MXProbeAccountClasses(void);

// The names of songs played since the app started, for the lines about them.
void MXProbeKeepName(NSString *videoId, NSString *title, NSString *artist);
// “Title” by Artist; nil when it isn't known.
NSString *MXProbeNameOf(NSString *videoId);
NSString *MXProbeTitleOf(NSString *videoId); // only its title
NSString *MXProbeArtistOf(NSString *videoId); // "" when it isn't known
// Whether the title on the lock screen is this song's. It can be the song before's for a
// moment, so its length must fit (0: not said) and it must have changed since the song came
// on (`before`), or the song must have played for a while (`waited`, seconds).
BOOL MXProbeShowsSong(NSString *title, double duration, NSString *before, double length, double waited);
