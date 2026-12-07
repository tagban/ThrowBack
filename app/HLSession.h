//
//  HLSession.h - One server tab in the main window. Before it connects it shows the
//  connect page; after, its inner tabs: Chat (the user list beside public chat), News,
//  Files, and a closable tab for each private conversation or page of info.
//

#import <Cocoa/Cocoa.h>
#import "HLClient.h"

@class HLMainWindowController;
@class HLTabBar;
@class HLTranscriptView;
@class HLPane;
@class HLConnectPane;
@class HLNewsPane;
@class HLFilesPane;
@class HLMessagePane;

@interface HLSession : NSObject <HLClientDelegate> {
    HLMainWindowController *_main;          // not retained (owns us)
    NSView *_view;                          // what the window shows for this tab
    HLConnectPane *_connectPane;            // before the first connection
    // Connected: inner tabs over the current pane.
    NSView *_serverView;
    HLTabBar *_tabBar;
    NSView *_paneBox;
    HLPane *_chat;
    HLNewsPane *_news;                      // made when first shown
    HLFilesPane *_files;
    NSMutableArray *_extras;                // HLMessagePane and HLInfoPane, after the fixed three
    NSMutableSet *_attention;               // panes with something unread
    NSUInteger _current;                    // index of the inner tab on screen
    HLPane *_previous;                      // the one shown before it (not retained)
    // Chat
    HLTranscriptView *_transcript;
    NSTextField *_input;
    NSTableView *_userTable;
    NSSplitView *_split;
    // The connection
    HLClient *_client;
    NSString *_displayHost;
    NSString *_host;
    unsigned short _port;
    NSString *_login;
    NSString *_password;
}

- (id)initWithMainWindow:(HLMainWindowController *)main;
- (NSView *)view;
- (NSWindow *)window;
- (HLClient *)client;
- (NSString *)host;
- (unsigned short)port;
- (NSString *)login;
- (NSString *)password;
- (NSString *)displayName;                  // server name, or the address before login
- (NSString *)tabTitle;
- (NSString *)windowTitle;
- (BOOL)needsAttention;                     // a private message waits unread
- (BOOL)hasConnection;                      // connecting or logged in
- (BOOL)isConnectPage;                      // not yet connected anywhere

- (void)connectToAddress:(NSString *)address login:(NSString *)login password:(NSString *)password;
- (void)connectToBookmark:(NSDictionary *)bookmark;

// The window shows or hides this tab.
- (void)sessionDidAppear;
// The tab is closing: disconnect and let go of everything.
- (void)close;

// Panes
- (void)revealPane:(HLPane *)pane;
- (void)paneTitleChanged:(HLPane *)pane;
- (void)paneNeedsAttention:(HLPane *)pane;
- (void)closePane:(HLPane *)pane;
- (BOOL)closeCurrentPane;                   // NO when the current pane can't close
- (void)showInfoTitled:(NSString *)title text:(NSString *)text;
- (HLPane *)currentPane;

// Menu and toolbar actions (the main window passes them on).
- (IBAction)showChat:(id)sender;
- (IBAction)openNews:(id)sender;
- (IBAction)openFiles:(id)sender;
- (IBAction)getUserInfo:(id)sender;
- (IBAction)openPrivateMessage:(id)sender;
- (IBAction)reconnect:(id)sender;
- (IBAction)disconnect:(id)sender;
- (IBAction)addBookmark:(id)sender;
- (IBAction)sendChat:(id)sender;
- (BOOL)validateAction:(SEL)action;

@end
