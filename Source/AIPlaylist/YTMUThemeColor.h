#import <Foundation/Foundation.h>

// The account colour, YouTube Music style: the most colourful hue of the profile
// picture, made into a dark wash for the top of the screen and a bright accent.
// Plain C on RGBA bytes, so it's tested off the phone.

typedef struct { float r, g, b; } YTMURGB; // 0...1

typedef struct {
    YTMURGB top;    // the wash at the very top
    YTMURGB middle; // further down, before it fades into black
    YTMURGB accent; // progress, icons, the sparkle
    YTMURGB control; // switches that are on: a white knob stands out on it, and it on black
} YTMUTheme;

// The picture's main colour. NO when it's mostly grey, white or black (out unchanged).
BOOL YTMUDominantColor(const uint8_t *rgba, int pixels, YTMURGB *out);
// The theme for a colour; with colorful NO, YouTube Music's neutral greys.
YTMUTheme YTMUThemeFrom(YTMURGB color, BOOL colorful);
void YTMUToHSV(YTMURGB c, float *h, float *s, float *v); // h 0...1
YTMURGB YTMUFromHSV(float h, float s, float v);
double YTMULuminance(YTMURGB c); // relative luminance, 0 (black) ... 1 (white)

// The colours to pick from: @{@"name": @"Blue", @"hex": @0x...}. Each makes a theme of its own.
NSArray<NSDictionary *> *YTMUPickedColours(void);
YTMURGB YTMUColourFromHex(unsigned hex);
