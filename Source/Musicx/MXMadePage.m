#import "MXStartPages.h"
#import "MXStudioViewController.h"
#import "../AIPlaylist/YTMUAccountPage.h"
#import "../AIPlaylist/YTMUChips.h"
#import "../AIPlaylist/YTMUInnerTube.h"
#import "../AIPlaylist/YTMUTasteMemory.h"

// The playlists Musicx made: all of them, and opening one again.

NSArray<NSDictionary<NSString *, id> *> *MXTheirPlaylists(YTMUAccountPlace *place, NSError **error) {
    NSString *pass = [YTMUInnerTube accountPass]; // whose library was read
    BOOL whole = NO;
    NSArray<NSDictionary<NSString *, id> *> *all = [YTMUInnerTube theirPlaylists:&whole error:error];
    if (!all) return nil;
    if (!pass || place != [YTMUAccount shared].place || ![pass isEqualToString:[YTMUInnerTube accountPass]]) return all; // not known whose
    [(YTMUMadeLists *)[place personal:[YTMUMadeLists class]] seen:all complete:whole made:[YTMUInnerTube madePlaylistsIn:place]
                                                          requests:[(YTMUTasteMemory *)[place personal:[YTMUTasteMemory class]] sessions]];
    return all;
}

YTMUStart *MXOpenMade(YTMUMadeList *list) {
    NSString *playlistId = list.playlistId;
    return [YTMUStart again:list songs:^NSArray<YTMUTrack *> *(NSError **error) { return [YTMUInnerTube songsOfPlaylist:playlistId page:nil error:error]; }];
}

@implementation MXMadePage

- (instancetype)initForAccount:(YTMUAccountPlace *)place {
    NSMutableArray<MXPick *> *picks = [NSMutableArray array];
    NSDate *now = [NSDate date];
    for (YTMUMadeList *l in ((YTMUMadeLists *)[place personal:[YTMUMadeLists class]]).shown) {
        MXPick *pick = [MXPick new];
        pick.title = l.title;
        NSMutableArray *note = [NSMutableArray array];
        if (l.songs) [note addObject:YTMUCounted(l.songs, @"song", @"songs")];
        if (l.changed > 0) [note addObject:YTMUAgo([NSDate dateWithTimeIntervalSince1970:l.changed], now)];
        pick.note = [note componentsJoinedByString:@" · "];
        pick.made = l;
        pick.value = l;
        [picks addObject:pick];
    }
    if ((self = [super initWithTitle:@"Your Musicx playlists" groups:@[@[@"", picks]]])) {
        self.hint = @"Search them";
        __weak typeof(self) weakSelf = self;
        self.onPick = ^(MXPick *pick) {
            [weakSelf.view endEditing:YES];
            [MXStudioViewController make:MXOpenMade(pick.value) from:weakSelf];
        };
    }
    return self;
}

@end
