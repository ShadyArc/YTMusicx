#import <Foundation/Foundation.h>

// Temporary test log: how YouTube Music gets and plays a song's audio, and how song
// changes go. Written by MusicxProbe.x, shared from Musicx Settings.
NSString *MXProbeLogPath(void);
// A line in the test log (main thread or not).
void MXProbeNote(NSString *line);

// The names of songs played since the app started, for the lines about them.
void MXProbeKeepName(NSString *videoId, NSString *title, NSString *artist);
// “Title” by Artist; nil when it isn't known.
NSString *MXProbeNameOf(NSString *videoId);
