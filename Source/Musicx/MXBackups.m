#import "MXBackups.h"
#import "MXDreamUI.h"
#import "MXPage.h"
#import "MXProbe.h"
#import "../AIPlaylist/YTMUBackup.h"
#import "../AIPlaylist/YTMUListenLog.h"
#import "../AIPlaylist/YTMUListening.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUSongFeatures.h"

static BOOL sBroughtBack; // in this start

@interface MXBackups () <UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^picked)(NSURL *url); // nil when nothing was
@end

@implementation MXBackups

// Before anything of Musicx's reads what it kept: this runs ahead of every %ctor.
+ (void)load {
    @autoreleasepool { sBroughtBack = [[YTMUBackup shared] finish]; }
}

static MXBackups *sPicking; // the picker doesn't keep who it answers to

static dispatch_queue_t Queue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("musicx.backup", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    return q;
}

// What's only in memory so far goes in it too.
static void KeepAll(void) {
    [[YTMUListenLog shared] save];
    [[YTMUFeatureStore shared] save];
}

static NSString *Day(NSDate *date) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterMediumStyle;
    f.timeStyle = NSDateFormatterNoStyle;
    f.doesRelativeDateFormatting = YES;
    return [f stringFromDate:date];
}

static NSString *DayInside(NSDate *date) { // "yesterday" in the middle of a line, but "25 Dec 2026" as it is
    NSString *day = Day(date);
    return [[NSCalendar currentCalendar] isDateInToday:date] || [[NSCalendar currentCalendar] isDateInYesterday:date] ? day.lowercaseString : day;
}

#pragma mark - Saving one

+ (void)saveFrom:(UIViewController *)page {
    __weak UIViewController *weakPage = page;
    [MXToast show:@"Making your backup…" in:page.view];
    dispatch_async(Queue(), ^{
        KeepAll();
        NSDate *now = [NSDate date];
        NSData *data = [[YTMUBackup shared] make:now];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[YTMUBackup nameAt:now]];
        BOOL made = data && [data writeToFile:path atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *from = weakPage;
            if (!from.viewIfLoaded.window || from.presentedViewController) return;
            if (!made) { [MXDream warning]; [MXToast show:@"The backup couldn't be made. Is the phone full?" in:from.view]; return; }
            UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            share.popoverPresentationController.sourceView = from.view;
            share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(from.view.bounds), CGRectGetMaxY(from.view.bounds) - 40, 1, 1);
            share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
                if (completed) {
                    [[YTMUBackup shared] savedByHandAt:now];
                    [MXToast show:@"Backup saved" in:weakPage.view];
                }
                if (completed || !type) [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            };
            [from presentViewController:share animated:YES completion:nil];
        });
    });
}

#pragma mark - Picking

+ (void)pick:(NSString *)kind copy:(BOOL)copy from:(UIViewController *)page then:(void (^)(NSURL *url))then {
    if (page.presentedViewController) { then(nil); return; }
    sPicking = [MXBackups new];
    sPicking.picked = then;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[kind] inMode:copy ? UIDocumentPickerModeImport : UIDocumentPickerModeOpen];
    picker.delegate = sPicking;
    [page presentViewController:picker animated:YES completion:nil];
}

- (void)end:(NSURL *)url {
    void (^then)(NSURL *) = self.picked;
    self.picked = nil;
    if (sPicking == self) sPicking = nil;
    if (then) then(url);
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { [self end:urls.firstObject]; }
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self end:nil]; }

#pragma mark - Bringing one back

static void Say(UIViewController *page, NSString *title, NSString *text) {
    [MXDream warning];
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:title text:text];
    [sheet add:@"OK" note:nil symbol:nil then:nil];
    [sheet showFrom:page];
}

+ (void)bringBackFrom:(UIViewController *)page {
    __weak UIViewController *weakPage = page;
    [self pick:@"public.data" copy:YES from:page then:^(NSURL *url) {
        if (!url) return;
        dispatch_async(Queue(), ^{
            BOOL scoped = [url startAccessingSecurityScopedResource];
            NSData *data = [NSData dataWithContentsOfURL:url];
            if (scoped) [url stopAccessingSecurityScopedResource];
            NSString *why = nil;
            NSDictionary *in = data ? [YTMUBackup look:data why:&why] : nil;
            if (!data) why = @"The file couldn't be opened. If it's in iCloud Drive, open it once in Files first.";
            // The picker is still closing.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIViewController *from = weakPage;
                if (!from.viewIfLoaded.window) return;
                if (!in) { Say(from, @"That can't be brought back", why ?: @"This isn't a Musicx backup."); return; }
                [self ask:in data:data from:from];
            });
        });
    }];
}

+ (void)ask:(NSDictionary *)in data:(NSData *)data from:(UIViewController *)page {
    NSUInteger accounts = [in[@"accounts"] unsignedIntegerValue];
    NSString *text = [NSString stringWithFormat:@"It has %@ and %@%@. It replaces everything Musicx knows on this phone now. Your AI keys stay as they are.",
                      YTMUCounted([in[@"songs"] unsignedIntegerValue], @"known song", @"known songs"), YTMUCounted([in[@"listens"] unsignedIntegerValue], @"listen", @"listens"),
                      accounts > 1 ? [NSString stringWithFormat:@" of %lu accounts", (unsigned long)accounts] : @""];
    __weak UIViewController *weakPage = page;
    NSDate *made = in[@"date"];
    MXAsk(page, made ? [NSString stringWithFormat:@"Bring back the backup of %@?", DayInside(made)] : @"Bring this backup back?", text, @"Bring it back", ^{
        dispatch_async(Queue(), ^{
            NSString *why = [[YTMUBackup shared] bringBack:data];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *from = weakPage;
                if (!from.viewIfLoaded.window) return;
                if (why) { Say(from, @"That can't be brought back", why); return; }
                [self openAgainFrom:from];
            });
        });
    });
}

+ (void)openAgainFrom:(UIViewController *)page {
    [MXDream success];
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Nearly there" text:@"Close YouTube Music and open it again: then your backup is back."];
    [sheet add:@"Close it now" note:@"The music stops" symbol:@"power" then:^{ exit(0); }];
    [sheet add:@"Later" note:@"It comes back the next time the app starts" symbol:@"clock" then:nil];
    __weak UIViewController *weakPage = page;
    [[sheet add:@"I changed my mind" note:@"Everything stays as it is now" symbol:@"xmark" then:^{
        [[YTMUBackup shared] forgetReady];
        [MXToast show:@"Nothing was changed" in:weakPage.view];
    }] makeRed];
    [sheet showFrom:page];
}

#pragma mark - Every week

+ (void)everyWeek:(BOOL)on from:(UIViewController *)page done:(void (^)(void))done {
    YTMUBackup *backup = [YTMUBackup shared];
    if (!on) { backup.weekly = NO; done(); return; }
    __weak UIViewController *weakPage = page;
    [self pick:@"public.folder" copy:NO from:page then:^(NSURL *url) {
        if (!url) { done(); return; }
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSError *error = nil;
        NSData *bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:&error];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (!bookmark) {
            MXProbeNote([NSString stringWithFormat:@"Backup folder: iOS doesn't remember it (%@ %ld)", error.domain, (long)error.code]);
            done();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (weakPage.viewIfLoaded.window) Say(weakPage, @"That folder can't be used", @"iOS doesn't let Musicx use it again later. Try one in “On My iPhone”, or save a backup by hand now and then.");
            });
            return;
        }
        backup.bookmark = bookmark;
        backup.weekly = YES;
        done();
        [self saveWeekly:^(NSString *why) {
            [MXToast show:why ?: @"The first one is saved. The next in a week" in:weakPage.view];
            done();
        }];
    }];
}

+ (NSString *)everyWeekNote {
    YTMUBackup *backup = [YTMUBackup shared];
    if (!backup.weekly) return @"Into a folder you pick. The last four are kept";
    if (backup.problem) return backup.problem;
    return backup.last ? [NSString stringWithFormat:@"Last one %@", DayInside(backup.last)] : @"Into the folder you picked";
}

+ (void)saveWeekly:(void (^)(NSString *why))then {
    dispatch_async(Queue(), ^{
        YTMUBackup *backup = [YTMUBackup shared];
        NSDate *now = [NSDate date];
        BOOL stale = NO;
        NSURL *folder = backup.bookmark ? [NSURL URLByResolvingBookmarkData:backup.bookmark options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:nil] : nil;
        __block NSString *why = @"Your backup folder isn't there any more. Pick one again.";
        if (folder) {
            BOOL scoped = [folder startAccessingSecurityScopedResource];
            if (stale) {
                NSData *fresh = [folder bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
                if (fresh) backup.bookmark = fresh;
            }
            KeepAll();
            // Told to iCloud Drive and the like, when the folder is theirs.
            NSError *error = nil;
            [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:folder options:0 error:&error byAccessor:^(NSURL *at) { why = [backup saveInto:at.path at:now]; }];
            if (scoped) [folder stopAccessingSecurityScopedResource];
        }
        if (why) [backup couldNot:why at:now];
        MXProbeNote([NSString stringWithFormat:@"Weekly backup: %@", why ?: @"saved"]);
        dispatch_async(dispatch_get_main_queue(), ^{ if (then) then(why); });
    });
}

+ (void)appIsActive {
    if (sBroughtBack) {
        sBroughtBack = NO;
        MXProbeNote(@"A backup was brought back");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { [MXDream success]; [MXToast show:@"Your Musicx backup is back" in:w]; break; }
        });
    }
    // Once the app has settled.
    static BOOL saving;
    if (saving || ![[YTMUBackup shared] dueAt:[NSDate date]]) return;
    saving = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![[YTMUBackup shared] dueAt:[NSDate date]]) { saving = NO; return; }
        [self saveWeekly:^(NSString *why) { saving = NO; }];
    });
}

@end
