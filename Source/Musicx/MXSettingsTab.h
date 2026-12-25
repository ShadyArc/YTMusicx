#import "MXPage.h"

// The Settings tab of Your Musicx: how songs change, how new playlists start out, talking, the
// colour, their data, help.
@interface MXSettingsTab : NSObject
- (instancetype)initWithPage:(MXPage *)page;
- (void)fill:(UIStackView *)stack section:(NSInteger)section; // YTMUAccountSection…

// Also for the ask box.
+ (void)backupSheetFrom:(UIViewController *)page changed:(void (^)(void))changed;
+ (void)spaceSheetFrom:(UIViewController *)page changed:(void (^)(void))changed;
@end
