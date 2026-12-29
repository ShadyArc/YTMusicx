#import "MXSettingsTab.h"
#import "MXBackups.h"
#import "MXBeatStore.h"
#import "MXChangesPage.h"
#import "MXDeck.h"
#import "MXDreamUI.h"
#import "MXHiddenCards.h"
#import "MXPrefs.h"
#import "MXProbe.h"
#import "MXSmoothChanges.h"
#import "MXTalk.h"
#import "MXWelcomeController.h"
#import "../AIPlaylist/YTMUAccount.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUBackup.h"
#import "../AIPlaylist/YTMUSongChanges.h"
#import "../AIPlaylist/YTMUTasteMemory.h"
#import "../AIPlaylist/YTMUThemeColor.h"
#import "../AIPlaylist/YTMUUsual.h"

@implementation MXSettingsTab {
    __weak MXPage *_page;
    UIStackView *_stack;
}

- (instancetype)initWithPage:(MXPage *)page {
    if ((self = [super init])) _page = page;
    return self;
}

- (MXRow *)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note tap:(void (^)(void))tap {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    [row showArrow];
    row.onTap = tap;
    [_stack addArrangedSubview:row];
    return row;
}

- (void)line:(NSString *)symbol title:(NSString *)title note:(NSString *)note on:(BOOL)on toggled:(SEL)toggled {
    MXRow *row = [[MXRow alloc] initWithSymbol:symbol title:title note:note];
    row.end = MXSwitch(on, self, toggled);
    [_stack addArrangedSubview:row];
}

- (void)head:(NSString *)title { [_stack addArrangedSubview:MXSectionHead(title, nil, nil)]; }
- (void)open:(UIViewController *)page { [_page.navigationController pushViewController:page animated:YES]; }

- (void)fill:(UIStackView *)stack section:(NSInteger)section {
    _stack = stack;
    switch ((YTMUAccountSection)section) {
        case YTMUAccountSectionPlaying: [self fillPlaying]; break;
        case YTMUAccountSectionNewPlaylists: [self fillNewPlaylists]; break;
        case YTMUAccountSectionTalking: [self fillTalking]; break;
        case YTMUAccountSectionLook: [self fillLook]; break;
        case YTMUAccountSectionData: [self fillData]; break;
        case YTMUAccountSectionHelp: [self fillHelp]; break;
        default: break;
    }
}

- (void)fillPlaying {
    __weak typeof(self) weakSelf = self;
    [self head:@"Playing"];
    [self line:@"waveform" title:@"Song changes" note:[MXSmoothChanges isEnabled] ? [YTMUSongChanges shared].summary : @"Off" tap:^{ [weakSelf open:[MXChangesPage new]]; }];
}

- (void)fillNewPlaylists {
    __weak typeof(self) weakSelf = self;
    [self head:@"New playlists"];
    [self line:@"music.note.list" title:@"How they start out" note:[YTMUUsual shared].summary tap:^{ [weakSelf open:[MXNewPlaylistsPage new]]; }];
    YTMUCards *cards = [MXDeck shared].cards;
    NSUInteger hidden = cards.hidden.count + cards.less.count;
    if (hidden) [self line:@"eye.slash" title:@"Hidden cards" note:hidden == 1 ? @"1 card of the start screen" : [NSString stringWithFormat:@"%lu cards of the start screen", (unsigned long)hidden] tap:^{ [weakSelf open:[MXHiddenCards new]]; }];
}

- (void)fillLook {
    __weak typeof(self) weakSelf = self;
    NSString *look = MXDream.look;
    [self head:@"Look"];
    [self line:@"paintbrush" title:@"Colour" note:[look isEqualToString:@"picture"] ? @"From your picture" : [look isEqualToString:@"song"] ? @"From the song playing" : [look stringByAppendingString:@", picked by you"]
           tap:^{ [weakSelf pickColour]; }];
    [self line:@"sparkles" title:@"Musicx button at the top" note:@"Next to cast and search" on:!MXPrefBool(MXHideTopButtonKey) toggled:@selector(topButtonSwitched:)];
}

- (void)topButtonSwitched:(UISwitch *)sw { MXSetPrefBool(MXHideTopButtonKey, !sw.on); }

#pragma mark - Talking

- (void)fillTalking {
    [self head:@"Talking"];
    if (![MXTalk allowedInThisBuild]) {
        [_stack addArrangedSubview:MXInset(MXLabel(@"This build can't use the microphone. The 🎤 on your keyboard works too.", 13, UIFontWeightRegular, MXDream.secondaryText), 6, 20, 4)];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [self line:@"globe" title:@"Listens in" note:[MXTalk nameOf:MXTalk.language] tap:^{ [weakSelf pickLanguage]; }];
    [self line:@"bolt" title:@"Create as soon as I stop talking" note:@"Off: your words wait in the box first" on:MXPrefBool(MXCreateWhenDoneKey) toggled:@selector(createSwitched:)];
}

- (void)createSwitched:(UISwitch *)sw { MXSetPrefBool(MXCreateWhenDoneKey, sw.on); }

// The ones on their phone first, then all iOS can listen in.
- (void)pickLanguage {
    NSString *now = MXTalk.language;
    MXPick *(^pick)(NSString *) = ^MXPick *(NSString *language) {
        MXPick *p = [MXPick new];
        p.title = [MXTalk nameOf:language];
        p.note = [language isEqualToString:now] ? @"In use" : nil;
        p.value = language;
        return p;
    };
    NSArray<NSString *> *all = [[MXTalk languages] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [[MXTalk nameOf:a] localizedCaseInsensitiveCompare:[MXTalk nameOf:b]];
    }];
    NSMutableArray<NSString *> *own = [NSMutableArray arrayWithObject:@""];
    for (NSString *p in [NSLocale preferredLanguages]) {
        NSString *language = [p componentsSeparatedByString:@"-"].firstObject.lowercaseString;
        if ([all containsObject:language] && ![own containsObject:language]) [own addObject:language];
    }
    NSMutableArray<MXPick *> *first = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSString *l in own) [first addObject:pick(l)];
    for (NSString *l in all) if (![own containsObject:l]) [rest addObject:pick(l)];
    MXPickPage *page = [[MXPickPage alloc] initWithTitle:@"Listens in" groups:@[@[@"On this phone", first], @[@"All languages", rest]]];
    page.hint = @"Search languages";
    __weak MXPage *weakPage = _page;
    page.onPick = ^(MXPick *p) {
        MXTalk.language = p.value;
        [weakPage.navigationController popToViewController:weakPage animated:YES];
    };
    [self open:page];
}

#pragma mark - Colour

- (void)pickColour {
    NSString *now = MXDream.look;
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Colour" text:nil];
    [sheet choose:@"From your picture" note:@"Like YouTube Music's own pages" symbol:@"person.crop.circle" chosen:[now isEqualToString:@"picture"] then:^{ MXDream.look = @"picture"; }];
    [sheet choose:@"From the song playing" note:@"Changes with every song" symbol:@"music.note" chosen:[now isEqualToString:@"song"] then:^{ MXDream.look = @"song"; }];
    [sheet addView:MXInset(MXLabel(@"Or pick one", 15, UIFontWeightSemibold, MXDream.text), 12, 20, 10)];
    NSMutableArray<UIView *> *circles = [NSMutableArray array];
    __weak MXSheet *weakSheet = sheet;
    for (NSDictionary *c in YTMUPickedColours()) {
        NSString *name = c[@"name"];
        YTMURGB rgb = YTMUColourFromHex([c[@"hex"] unsignedIntValue]);
        BOOL on = [now isEqualToString:name];
        MXTap *circle = [MXTap new];
        circle.backgroundColor = [UIColor colorWithRed:rgb.r green:rgb.g blue:rgb.b alpha:1];
        circle.layer.cornerRadius = 25;
        circle.layer.borderColor = [UIColor whiteColor].CGColor;
        circle.layer.borderWidth = on ? 3 : 0;
        if (on) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:MXSymbol(@"checkmark", 18, UIImageSymbolWeightBold)];
            tick.contentMode = UIViewContentModeCenter;
            tick.tintColor = [UIColor whiteColor];
            [circle hold:tick top:0 side:0 bottom:0];
            circle.accessibilityTraits |= UIAccessibilityTraitSelected;
        }
        [circle.widthAnchor constraintEqualToConstant:50].active = YES;
        [circle.heightAnchor constraintEqualToConstant:50].active = YES;
        circle.accessibilityLabel = name;
        circle.onTap = ^{ [weakSheet closeThen:^{ MXDream.look = name; }]; };
        [circles addObject:circle];
    }
    [sheet addView:MXInset([[MXFlow alloc] initWithViews:circles], 0, 20, 14)];
    [sheet showFrom:_page];
}

#pragma mark - Their data

static NSString *sSpace; // as it was last worked out

- (void)fillData {
    [self head:@"Your data"];
    __weak typeof(self) weakSelf = self;
    __weak MXPage *weakPage = _page;
    void (^again)(void) = ^{ [weakPage rebuild]; };
    YTMUBackup *backup = [YTMUBackup shared];
    NSString *note = backup.ready ? @"One comes back the next time the app starts" : backup.weekly && backup.problem ? backup.problem : backup.weekly ? [@"Every week. " stringByAppendingString:[MXBackups everyWeekNote]] : @"So deleting the app loses nothing";
    MXRow *back = [self line:@"archivebox" title:@"Back up or bring back" note:note tap:^{ if (weakPage) [MXSettingsTab backupSheetFrom:weakPage changed:again]; }];
    if (backup.weekly && backup.problem) back.noteLabel.textColor = [UIColor systemOrangeColor];

    MXRow *space = [self line:@"tray.full" title:@"Space used" note:sSpace ?: @"…" tap:^{ if (weakPage) [MXSettingsTab spaceSheetFrom:weakPage changed:again]; }];
    __weak MXRow *weakSpace = space;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned long long all = 0;
        for (NSDictionary *p in [backup space]) all += [p[@"bytes"] unsignedLongLongValue];
        dispatch_async(dispatch_get_main_queue(), ^{ sSpace = [YTMUBackup sizeOf:all]; [weakSpace setNote:sSpace]; });
    });
    [[self line:@"trash" title:@"Clear recent requests" note:@"Playlists you saved stay" tap:^{ [weakSelf clearRecents]; }] makeRed];
}

- (void)clearRecents {
    YTMUAccountPlace *place = [YTMUAccount shared].place; // the one asked about, also after a switch
    __weak MXPage *weakPage = _page;
    if (!_page) return;
    MXAsk(_page, YTMUClearRecentsTitle([YTMUAccount shared].known), @"The Recent list in Musicx AI is cleared. Playlists you saved stay in your library.", @"Clear", ^{
        [(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] reset];
        [MXToast show:@"Recent requests cleared" in:weakPage.view];
    });
}

+ (void)backupSheetFrom:(UIViewController *)page changed:(void (^)(void))changed {
    __weak UIViewController *weakPage = page;
    YTMUBackup *backup = [YTMUBackup shared];
    MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Back up or bring back" text:@"One file that you keep. Your AI keys are never in it."];
    [sheet add:@"Save a backup" note:@"Your listens, taste, rules, words and everything known about your songs" symbol:@"square.and.arrow.down" then:^{ if (weakPage) [MXBackups saveFrom:weakPage]; }];
    if (backup.ready) {
        [sheet add:@"Don't bring it back after all" note:@"One waits for the next time the app starts" symbol:@"xmark" then:^{
            [backup forgetReady];
            [MXToast show:@"Everything stays as it is" in:weakPage.view];
            if (changed) changed();
        }];
    } else {
        [sheet add:@"Bring one back" note:@"After a new install, or on a new phone" symbol:@"tray.and.arrow.up" then:^{ if (weakPage) [MXBackups bringBackFrom:weakPage]; }];
    }
    BOOL on = backup.weekly;
    void (^turn)(BOOL) = ^(BOOL to) {
        if (weakPage) [MXBackups everyWeek:to from:weakPage done:^{ if (changed) changed(); }];
    };
    MXRow *weekly = [[MXRow alloc] initWithSymbol:@"arrow.2.circlepath" title:@"Back up every week" note:[MXBackups everyWeekNote]];
    if (on && backup.problem) weekly.noteLabel.textColor = [UIColor systemOrangeColor];
    // Turning it on goes on in the folder picker, so the sheet closes either way.
    UISwitch *sw = MXSwitch(on, nil, NULL);
    sw.userInteractionEnabled = NO;
    weekly.end = sw;
    __weak MXSheet *weakSheet = sheet;
    __weak UISwitch *weakSwitch = sw;
    weekly.onTap = ^{ [weakSwitch setOn:!on animated:YES]; [weakSheet closeThen:^{ turn(!on); }]; };
    [sheet addView:weekly];
    if (on) [sheet add:@"Another folder" note:nil symbol:@"folder" then:^{ turn(YES); }];
    [sheet showFrom:page];
}

+ (void)spaceSheetFrom:(UIViewController *)page changed:(void (^)(void))changed {
    __weak UIViewController *weakPage = page;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary *> *parts = [[YTMUBackup shared] space];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!weakPage.viewIfLoaded.window) return;
            MXSheet *sheet = [[MXSheet alloc] initWithTitle:@"Space used" text:@"What Musicx keeps on this phone, for all your accounts."];
            for (NSDictionary *p in parts) {
                MXRow *row = [[MXRow alloc] initWithPicture:nil title:p[@"name"] note:nil];
                UILabel *size = MXLabel([YTMUBackup sizeOf:[p[@"bytes"] unsignedLongLongValue]], 15, UIFontWeightRegular, MXDream.secondaryText);
                size.numberOfLines = 1;
                row.end = size;
                row.isAccessibilityElement = YES;
                row.accessibilityTraits = UIAccessibilityTraitStaticText;
                row.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", p[@"name"], size.text];
                [sheet addView:row];
            }
            [[sheet add:@"Clear the beats" note:@"They come back as you play" symbol:@"trash" then:^{
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    [[MXBeatStore shared] clear];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [MXToast show:@"Cleared. They come back as you play" in:weakPage.view];
                        if (changed) changed();
                    });
                });
            }] makeRed];
            [sheet showFrom:weakPage];
        });
    });
}

#pragma mark - Help

- (void)fillHelp {
    [self head:@"Help"];
    __weak MXPage *weakPage = _page;
    [self line:@"list.number" title:@"See the first steps again" note:nil tap:^{ [weakPage presentViewController:[MXWelcomeController screen] animated:YES completion:nil]; }];
    BOOL any = [[NSFileManager defaultManager] fileExistsAtPath:MXProbeLogPath()];
    MXRow *row = [self line:@"square.and.arrow.up" title:@"Share test log" note:any ? @"Has song names, but no links or account details" : @"Nothing yet" tap:nil];
    __weak typeof(self) weakSelf = self;
    __weak MXRow *weakRow = row;
    row.onTap = ^{ [weakSelf shareTestLogFrom:weakRow]; };
}

- (void)shareTestLogFrom:(UIView *)row {
    NSString *path = MXProbeLogPath();
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = row ?: _page.view;
    [_page presentViewController:share animated:YES completion:nil];
}

@end
