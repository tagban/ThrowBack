//
//  HLTranscriptView.h - A read-only, scrolling chat transcript.
//

#import <Cocoa/Cocoa.h>

typedef enum {
    HLLineChat = 0,     // "name:  text" from the server
    HLLineEmote,        // "*** name text"
    HLLineNotice,       // joins, leaves, status (grey)
    HLLineServer,       // server / admin broadcast
    HLLineError,
    HLLineMine,         // a private message we sent
    HLLineTheirs        // a private message we received
} HLLineKind;

@interface HLTranscriptView : NSScrollView {
    NSTextView *_text;
}

- (id)initWithFrame:(NSRect)frame;
- (void)appendLine:(NSString *)line kind:(HLLineKind)kind;
// For private messages: bold "name: " then the text.
- (void)appendFrom:(NSString *)name text:(NSString *)text kind:(HLLineKind)kind;
- (NSTextView *)textView;

+ (NSFont *)chatFont;

@end
