#import "YTMUListenGate.h"

@implementation YTMUListenGate {
    NSCondition *_condition;
    NSInteger _inside;
    BOOL _quiet;
}

+ (instancetype)shared {
    static YTMUListenGate *gate; static dispatch_once_t once;
    dispatch_once(&once, ^{ gate = [YTMUListenGate new]; });
    return gate;
}

- (instancetype)init {
    if ((self = [super init])) _condition = [NSCondition new];
    return self;
}

- (BOOL)quiet {
    [_condition lock];
    BOOL q = _quiet;
    [_condition unlock];
    return q;
}

- (void)setQuiet:(BOOL)quiet {
    [_condition lock];
    _quiet = quiet;
    [_condition broadcast]; // back on screen: a song waiting may start now
    [_condition unlock];
}

- (void)enter {
    [_condition lock];
    while (_inside >= (_quiet ? 1 : 2)) [_condition wait];
    _inside++;
    [_condition unlock];
}

- (void)leave {
    [_condition lock];
    if (_inside > 0) _inside--;
    [_condition broadcast];
    [_condition unlock];
}
@end
