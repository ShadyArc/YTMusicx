#import <Foundation/Foundation.h>

// Small judgements about what YouTube Music is showing, on plain values so they're tested off the phone.

// Whether a screen or view of this class means YouTube Music is busy with the person:
// signing in (or the sideloading sign-in workaround) or showing a pop-up. The Musicx
// welcome waits until none is showing.
BOOL YTMUBlocksWelcome(NSString *className);

// How much an image view looks like YouTube Music's own account picture, in the top bar
// at the right: 0 not at all, higher further right. Points are in the window; round is the
// view or a near parent clipped round; isTemplate a tinted icon; labelled an account label.
double YTMUAccountPictureScore(double x, double y, double w, double h, double windowWidth,
                               BOOL round, BOOL isTemplate, BOOL labelled);
