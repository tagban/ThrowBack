//
//  HLInfoPane.h - A read-only page of text in its own inner tab: user and file info.
//

#import "HLPane.h"

@interface HLInfoPane : HLPane {
    NSString *_title;
    NSTextView *_text;
}

- (id)initWithSession:(HLSession *)session title:(NSString *)title text:(NSString *)text;

@end
