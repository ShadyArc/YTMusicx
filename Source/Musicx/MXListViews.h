#import "MXPage.h"
#import "MXDreamUI.h"
#import "../AIPlaylist/YTMUPlaylistEngine.h"

// What the screen of a playlist being made is built of: its songs, its flow, the buttons under its
// cover, the field to ask for a change in, and what says a change was made.

NSString *MXSongNote(YTMUPlaylistItem *item);                         // "Mira Sol · 118 BPM"
UIView *MXSongHead(YTMUPlaylistItem *item);                           // on top of a sheet about it
NSAttributedString *MXNoteOfNew(NSString *note, BOOL isNew);          // with "New" in front when it is

// A song of a list.
@interface MXListCell : UITableViewCell
@property (nonatomic) BOOL fresh; // it just came in: a little lighter
- (void)show:(YTMUPlaylistItem *)item more:(void (^)(void))more;      // with ⋮
- (void)show:(YTMUPlaylistItem *)item picked:(BOOL)picked;            // to pick several of
- (void)showSong:(NSString *)videoId title:(NSString *)title note:(NSString *)note isNew:(BOOL)isNew
            mark:(NSString *)symbol saying:(NSString *)what;          // to add: a plus, or a tick
@end

// The energy of a list from its first song to its last, a dot for each; the ones kept are bigger.
@interface MXFlowLine : UIView
- (void)show:(NSArray<YTMUPlaylistItem *> *)items;
- (void)showLevels:(NSArray<NSNumber *> *)levels; // 0 to 1 each
@end
UIView *MXShapeIcon(NSString *arc);                                   // a small drawing of a flow
NSString *MXShapeName(NSString *arc);                                 // "Peak in the middle"

// A round button with its name under it. `main`: the white one, larger, without.
MXTap *MXAct(NSString *symbol, NSString *name, BOOL main, void (^tapped)(void));
void MXSetAct(MXTap *act, NSString *symbol, NSString *name);

// "Ask for any change…": grows with what's typed, with a microphone that becomes an arrow to send it.
@interface MXChangeField : UIView
@property (nonatomic, copy) NSString *text, *hint;
@property (nonatomic, copy) void (^onSend)(NSString *text);
@property (nonatomic, copy) void (^onTalk)(void);     // nil: no microphone
@property (nonatomic, copy) void (^onTyping)(BOOL typing);
@property (nonatomic) BOOL working;                   // a change is being made
@property (nonatomic, strong, readonly) MXProgressBar *progress;
- (void)startTyping;                                  // with the keyboard up
@end

// White, over what's at the bottom, with Undo when there's something to undo.
@interface MXUndoToast : NSObject
+ (void)show:(NSString *)text in:(UIView *)view above:(UIView *)below undo:(void (^)(void))undo;
+ (void)hideIn:(UIView *)view;
@end
