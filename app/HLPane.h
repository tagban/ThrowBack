//
//  HLPane.h - One of a server tab's inner tabs: chat, news, files, a private message
//  conversation, or a page of information. Its session owns it and shows its view.
//

#import <Cocoa/Cocoa.h>

@class HLSession;
@class HLClient;

@interface HLPane : NSObject {
    HLSession *_session;        // not retained (owns us)
    NSView *_view;
}

- (id)initWithSession:(HLSession *)session;
- (HLSession *)session;
- (HLClient *)client;
- (NSView *)view;

// The main window, with this pane brought to the front first: for sheets and alerts.
- (NSWindow *)window;
// Whether this pane is the one on screen.
- (BOOL)isShowing;

// For subclasses.
- (NSString *)tabTitle;
- (BOOL)isClosable;             // NO: Chat, News and Files stay
- (NSView *)initialFirstResponder;
- (void)paneDidAppear;          // it was just put on screen
- (void)paneWillClose;          // stop requests, timers and observers
- (void)serverDisconnected;

@end
