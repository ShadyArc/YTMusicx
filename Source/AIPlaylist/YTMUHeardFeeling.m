#import "YTMUHeardFeeling.h"
#import "../Utils/NSBundle+YTMU.h"
#import "MusicModel/mx_feel.h"

BOOL YTMUHeardFeeling(NSData *fingerprint, double *energy, double *valence) {
    static NSData *file;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *folder = [NSBundle.ytmu_defaultBundle.bundlePath stringByAppendingPathComponent:@"MusicModel"];
        file = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"feelings.mxf"]];
    });
    if (fingerprint.length != 1280) return NO;
    float moods[2] = {(float)*energy, (float)*valence}, feel[2];
    if (mx_feel(file.bytes, file.length, fingerprint.bytes, moods, feel)) return NO;
    *energy = feel[0];
    *valence = feel[1];
    return YES;
}
