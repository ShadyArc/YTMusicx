#import <UIKit/UIKit.h>

// Backing up and bringing back (YTMUBackup.h) on the phone: where the file goes, which one comes
// back, and the one of every week. One brought back takes effect when the app is opened again.
@interface MXBackups : NSObject
+ (void)saveFrom:(UIViewController *)page;       // makes one, then iOS's share sheet: Files, AirDrop…
+ (void)bringBackFrom:(UIViewController *)page;  // picks one, asks, then has them open the app again
// The first time a folder is picked for it. done: on or off, whether it changed or not.
+ (void)everyWeek:(BOOL)on from:(UIViewController *)page done:(void (^)(void))done;
+ (NSString *)everyWeekNote;                     // "Last one yesterday", or why it didn't work

+ (void)appIsActive; // brought back? says so. The weekly one, when it's due
@end
