#import "MXPage.h"

// A sheet to say something in: one or two fields, a line of help, Save and Cancel. What can't be saved
// says why and keeps the words.
@interface MXFormSheet : MXSheet
// lines: @[@[@"When I say", text, hint], …]; the label may be empty.
- (instancetype)initWithTitle:(NSString *)title lines:(NSArray<NSArray<NSString *> *> *)lines help:(NSString *)help;
@property (nonatomic, copy) NSString *(^save)(NSArray<NSString *> *texts); // nil when it's saved, else why not. In the background
@property (nonatomic, copy) void (^saved)(void);
@end
