#import "YTMUPlayLinks.h"

static const NSUInteger kMaxTemporaryList = 50; // what YouTube takes in one list

static BOOL OnlyIdCharacters(NSString *s) {
    if (!s.length) return NO;
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"] invertedSet];
    return [s rangeOfCharacterFromSet:bad].location == NSNotFound;
}

static BOOL IsVideoId(NSString *s) {
    return [s isKindOfClass:[NSString class]] && s.length == 11 && OnlyIdCharacters(s);
}

static BOOL IsListId(NSString *s) {
    return [s isKindOfClass:[NSString class]] && s.length >= 4 && s.length <= 80 && OnlyIdCharacters(s);
}

NSArray<NSString *> *YTMUPlayOrder(NSArray<NSString *> *ids, NSUInteger start, NSUInteger limit) {
    if (start >= ids.count || limit == 0) return @[];
    NSUInteger length = MIN(limit, ids.count - start);
    return [ids subarrayWithRange:NSMakeRange(start, length)];
}

NSURL *YTMUTemporaryListURL(NSArray<NSString *> *ids) {
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *videoId in ids) {
        if (IsVideoId(videoId)) [kept addObject:videoId];
        if (kept.count == kMaxTemporaryList) break;
    }
    if (!kept.count) return nil;
    NSString *link = [@"https://www.youtube.com/watch_videos?video_ids=" stringByAppendingString:[kept componentsJoinedByString:@","]];
    return [NSURL URLWithString:link];
}

NSString *YTMUTemporaryListId(NSString *location) {
    if (![location isKindOfClass:[NSString class]] || !location.length) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:location];
    for (NSURLQueryItem *item in parts.queryItems) {
        if (![item.name isEqualToString:@"list"]) continue;
        NSString *listId = item.value;
        return IsListId(listId) && [listId hasPrefix:@"TL"] ? listId : nil;
    }
    return nil;
}

NSURL *YTMUWatchLink(NSString *videoId, NSString *listId) {
    if (!IsVideoId(videoId)) return nil;
    if (listId && !IsListId(listId)) return nil;
    NSString *link = [@"https://music.youtube.com/watch?v=" stringByAppendingString:videoId];
    if (listId.length) link = [link stringByAppendingFormat:@"&list=%@", listId];
    return [NSURL URLWithString:link];
}

NSString *YTMUSongInLink(NSString *text) {
    for (NSString *word in [text ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        if (![word containsString:@"/"]) continue;
        NSURLComponents *link = [NSURLComponents componentsWithString:[word containsString:@"://"] ? word : [@"https://" stringByAppendingString:word]];
        NSString *host = link.host.lowercaseString, *found = nil;
        NSArray<NSString *> *path = [link.path componentsSeparatedByString:@"/"]; // the first is empty
        if ([host isEqualToString:@"youtu.be"]) found = path.count > 1 ? path[1] : nil;
        else if ([host isEqualToString:@"youtube.com"] || [host hasSuffix:@".youtube.com"]) {
            if (path.count > 2 && [@[@"shorts", @"embed", @"live", @"v"] containsObject:path[1]]) found = path[2];
            else for (NSURLQueryItem *item in link.queryItems) if ([item.name isEqualToString:@"v"]) found = item.value;
        }
        if (IsVideoId(found)) return found;
    }
    return nil;
}
