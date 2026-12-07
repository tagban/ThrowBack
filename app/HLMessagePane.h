//
//  HLMessagePane.h - Private messages with one user, in their own inner tab.
//

#import "HLPane.h"

@class HLTranscriptView;
@class HLUser;

@interface HLMessagePane : HLPane {
    unsigned short _userID;
    NSString *_userName;
    HLTranscriptView *_transcript;
    NSTextField *_input;
    BOOL _gone;                     // the user left, or we were disconnected
}

- (id)initWithSession:(HLSession *)session user:(HLUser *)user;
- (unsigned short)userID;
- (void)receivedMessage:(NSString *)text;
- (void)userChanged:(HLUser *)user;
- (void)userLeft;
- (IBAction)send:(id)sender;

@end
