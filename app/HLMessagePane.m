//
//  HLMessagePane.m - Private messages with one user.
//

#import "HLMessagePane.h"
#import "HLSession.h"
#import "HLTranscriptView.h"
#import "HLClient.h"

@interface HLMessagePane ()
- (void)setGone:(NSString *)why;
@end

@implementation HLMessagePane

- (id)initWithSession:(HLSession *)session user:(HLUser *)user
{
    NSRect b;

    if (!(self = [super initWithSession:session]))
        return nil;
    _userID = [user userID];
    _userName = [[user name] copy];
    b = [_view bounds];
    _transcript = [[HLTranscriptView alloc] initWithFrame:NSMakeRect(8, 40, NSWidth(b) - 16, NSHeight(b) - 48)];
    [_view addSubview:_transcript];
    _input = [[NSTextField alloc] initWithFrame:NSMakeRect(8, 10, NSWidth(b) - 16, 22)];
    [_input setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
    [_input setFont:[HLTranscriptView chatFont]];
    [_input setTarget:self];
    [_input setAction:@selector(send:)];
    [_view addSubview:_input];
    return self;
}

- (void)dealloc
{
    [_userName release];
    [_transcript release];
    [_input release];
    [super dealloc];
}

- (unsigned short)userID            { return _userID; }
- (BOOL)isClosable                  { return YES; }
- (NSView *)initialFirstResponder   { return _input; }

- (NSString *)tabTitle
{
    return _gone ? [NSString stringWithFormat:@"%@ (gone)", _userName] : _userName;
}

- (void)receivedMessage:(NSString *)text
{
    [_transcript appendFrom:_userName text:text kind:HLLineTheirs];
    [_session paneNeedsAttention:self];
}

- (void)userChanged:(HLUser *)user
{
    if ([[user name] isEqualToString:_userName])
        return;
    [_transcript appendLine:[NSString stringWithFormat:@"%@ is now known as %@.", _userName, [user name]]
                       kind:HLLineNotice];
    [_userName release];
    _userName = [[user name] copy];
    [_session paneTitleChanged:self];
}

- (void)setGone:(NSString *)why
{
    if (_gone)
        return;
    _gone = YES;
    [_transcript appendLine:why kind:HLLineNotice];
    [_input setEnabled:NO];
    [_session paneTitleChanged:self];
}

- (void)userLeft
{
    [self setGone:[NSString stringWithFormat:@"%@ left the server.", _userName]];
}

- (void)serverDisconnected
{
    [self setGone:@"Disconnected from the server."];
}

- (IBAction)send:(id)sender
{
    NSString *text = [_input stringValue];
    NSString *me = [[self client] nick];

    if ([text length] == 0 || _gone)
        return;
    [[self client] sendPrivateMessage:text toUser:_userID];
    [_transcript appendFrom:me ? me : @"me" text:text kind:HLLineMine];
    [_input setStringValue:@""];
}

@end
