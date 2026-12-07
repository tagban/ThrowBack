//
//  HLPane.m - One of a server tab's inner tabs.
//

#import "HLPane.h"
#import "HLSession.h"
#import "HLClient.h"

@implementation HLPane

- (id)initWithSession:(HLSession *)session
{
    if (!(self = [super init]))
        return nil;
    _session = session;
    _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
    [_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    return self;
}

- (void)dealloc
{
    [_view release];
    [super dealloc];
}

- (HLSession *)session      { return _session; }
- (HLClient *)client        { return [_session client]; }
- (NSView *)view            { return _view; }

- (NSWindow *)window
{
    [_session revealPane:self];
    return [_session window];
}

- (BOOL)isShowing
{
    return [_view window] != nil;
}

- (NSString *)tabTitle              { return @""; }
- (BOOL)isClosable                  { return NO; }
- (NSView *)initialFirstResponder   { return nil; }
- (void)paneDidAppear               { }
- (void)paneWillClose
{
    [[self client] cancelRequestsForTarget:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}
- (void)serverDisconnected          { }

@end
