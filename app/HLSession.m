//
//  HLSession.m - One server tab in the main window.
//

#import "HLSession.h"
#import "HLMainWindowController.h"
#import "HLAppDelegate.h"
#import "HLTabBar.h"
#import "HLPane.h"
#import "HLConnectPane.h"
#import "HLNewsPane.h"
#import "HLFilesPane.h"
#import "HLMessagePane.h"
#import "HLInfoPane.h"
#import "HLTranscriptView.h"
#import "HLUserCell.h"
#import "HLIconStore.h"
#import "HLPrefsWindowController.h"
#import "HLServerDirectory.h"
#include "hlproto.h"

#define USER_LIST_WIDTH  252.0      // a 232-pixel icon, the scroller and the border
#define BUTTON_BAR       26.0
#define FIXED_PANES      3          // Chat, News, Files

// The Chat tab. The session builds its view and handles what happens in it.
@interface HLChatPane : HLPane {
    NSView *_focus;
}
- (void)setFocus:(NSView *)view;
@end

@implementation HLChatPane
- (NSString *)tabTitle                  { return @"Chat"; }
- (void)setFocus:(NSView *)view         { _focus = view; }
- (NSView *)initialFirstResponder       { return _focus; }
@end

@interface HLSession ()
- (void)dealloc;
- (void)buildServerView;
- (void)buildChatView;
- (HLPane *)paneAtIndex:(NSUInteger)i;
- (HLPane *)existingPaneAtIndex:(NSUInteger)i;
- (NSUInteger)indexOfPane:(HLPane *)pane;
- (void)showPaneAtIndex:(NSUInteger)i;
- (void)reloadTabs;
- (void)changed;
- (HLUser *)selectedUser;
- (HLMessagePane *)messagePaneForUser:(HLUser *)user create:(BOOL)create;
- (void)connectToHost:(NSString *)host port:(unsigned short)port login:(NSString *)login
             password:(NSString *)password;
- (void)userInfoReply:(HLTransaction *)reply;
- (void)iconsLoaded:(NSNotification *)note;
- (void)userSettingsChanged:(NSNotification *)note;
- (void)agreementSheetDidEnd:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (void)tabBar:(HLTabBar *)bar didSelectIndex:(NSUInteger)index;
- (void)tabBar:(HLTabBar *)bar wantsToCloseIndex:(NSUInteger)index;
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)oldSize;
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index;
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
@end

@implementation HLSession

- (id)initWithMainWindow:(HLMainWindowController *)main
{
    if (!(self = [super init]))
        return nil;
    _main = main;
    _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 500)];
    [_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _extras = [[NSMutableArray alloc] init];
    _attention = [[NSMutableSet alloc] init];
    _connectPane = [[HLConnectPane alloc] initWithSession:self];
    [[_connectPane view] setFrame:[_view bounds]];
    [_view addSubview:[_connectPane view]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(iconsLoaded:)
                                                 name:HLIconStoreIconDidLoadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(userSettingsChanged:)
                                                 name:HLUserSettingsDidChangeNotification object:nil];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_client setDelegate:nil];
    [_client release];
    [_view release];
    [_connectPane release];
    [_serverView release];
    [_tabBar release];
    [_paneBox release];
    [_chat release];
    [_news release];
    [_files release];
    [_extras release];
    [_attention release];
    [_transcript release];
    [_input release];
    [_userTable release];
    [_split release];
    [_displayHost release];
    [_host release];
    [_login release];
    [_password release];
    [super dealloc];
}

- (NSView *)view                { return _view; }
- (NSWindow *)window            { return [_main window]; }
- (HLClient *)client            { return _client; }
- (NSString *)host              { return _host; }
- (unsigned short)port          { return _port; }
- (NSString *)login             { return _login; }
- (NSString *)password          { return _password; }
- (BOOL)isConnectPage           { return _serverView == nil; }
- (BOOL)needsAttention          { return [_attention count] > 0; }
- (HLPane *)currentPane         { return _serverView ? [self existingPaneAtIndex:_current] : (HLPane *)_connectPane; }

- (BOOL)hasConnection
{
    return _client && [_client state] != HLClientDisconnected;
}

- (NSString *)displayName
{
    return [[_client serverName] length] ? [_client serverName] : _displayHost;
}

- (NSString *)tabTitle
{
    if (!_serverView)
        return @"New Connection";
    return [self displayName];
}

- (NSString *)windowTitle
{
    NSString *title = [self tabTitle];
    NSUInteger count = [[_client users] count];

    if (!_serverView)
        return title;
    switch ([_client state]) {
    case HLClientConnecting:
    case HLClientLoggingIn:
    case HLClientWaitingForAgreement:
        return [NSString stringWithFormat:@"%@ (connecting)", title];
    case HLClientLoggedIn:
        return [NSString stringWithFormat:@"%@ (%lu user%@)", title, (unsigned long)count, count == 1 ? @"" : @"s"];
    default:
        return [NSString stringWithFormat:@"%@ (disconnected)", title];
    }
}

- (void)changed
{
    [_main sessionChanged:self];
}

#pragma mark Building

- (void)buildServerView
{
    NSRect b = [_view bounds];

    _serverView = [[NSView alloc] initWithFrame:b];
    [_serverView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _tabBar = [[HLTabBar alloc] initWithFrame:NSMakeRect(0, NSHeight(b) - HL_INNER_TABBAR_HEIGHT, NSWidth(b),
                                                         HL_INNER_TABBAR_HEIGHT) inner:YES];
    [_tabBar setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [_tabBar setDelegate:self];
    [_serverView addSubview:_tabBar];
    _paneBox = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(b), NSHeight(b) - HL_INNER_TABBAR_HEIGHT)];
    [_paneBox setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [_serverView addSubview:_paneBox];
    _chat = [[HLChatPane alloc] initWithSession:self];
    [self buildChatView];

    // Swap the connect page out. It may be the caller, so let it go later.
    [[_connectPane view] removeFromSuperview];
    [_connectPane paneWillClose];
    [_connectPane autorelease];
    _connectPane = nil;
    [_view addSubview:_serverView];
    _current = 0;
    [self showPaneAtIndex:0];
}

- (void)buildChatView
{
    NSView *v = [_chat view];
    NSRect b = [v bounds];
    NSView *chatPane, *userPane;
    NSScrollView *userScroll;
    NSTableColumn *column;
    NSString *titles[] = { @"Info", @"Message" };
    SEL actions[] = { @selector(getUserInfo:), @selector(openPrivateMessage:) };
    int i;

    // Left: the user list. Right: the transcript above the input line.
    _split = [[NSSplitView alloc] initWithFrame:b];
    [_split setVertical:YES];
    [_split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [_split setDelegate:(id)self];

    userPane = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, USER_LIST_WIDTH, NSHeight(b))] autorelease];
    userScroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, BUTTON_BAR - 1, USER_LIST_WIDTH,
                                                                 NSHeight(b) - BUTTON_BAR + 1)] autorelease];
    [userScroll setHasVerticalScroller:YES];
    [userScroll setAutohidesScrollers:YES];
    [userScroll setBorderType:NSNoBorder];
    [userScroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _userTable = [[NSTableView alloc] initWithFrame:[[userScroll contentView] bounds]];
    column = [[[NSTableColumn alloc] initWithIdentifier:@"user"] autorelease];
    [column setEditable:NO];
    [column setWidth:USER_LIST_WIDTH - 20];
    [column setResizingMask:NSTableColumnAutoresizingMask];
    [column setDataCell:[[[HLUserCell alloc] init] autorelease]];
    [_userTable addTableColumn:column];
    [_userTable setHeaderView:nil];
    [_userTable setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
    [_userTable setRowHeight:HL_USER_ROW_HEIGHT];
    [_userTable setIntercellSpacing:NSMakeSize(0, 1)];
    [_userTable setBackgroundColor:[[HLIconStore sharedStore] listBackground]];
    [_userTable setAllowsEmptySelection:YES];
    [_userTable setDataSource:(id)self];
    [_userTable setDelegate:(id)self];
    [_userTable setTarget:self];
    [_userTable setDoubleAction:@selector(openPrivateMessage:)];
    [userScroll setDocumentView:_userTable];
    [userPane addSubview:userScroll];
    for (i = 0; i < 2; i++) {
        NSButton *bt = [[[NSButton alloc] initWithFrame:NSMakeRect(i * 72 - (i ? 1 : 0), 0, 72, BUTTON_BAR)] autorelease];
        [bt setBezelStyle:NSSmallSquareBezelStyle];
        [bt setTitle:titles[i]];
        [bt setFont:[NSFont systemFontOfSize:11.0]];
        [bt setTarget:self];
        [bt setAction:actions[i]];
        [bt setAutoresizingMask:NSViewMaxYMargin | NSViewMaxXMargin];
        [userPane addSubview:bt];
    }
    {
        NSButton *rest = [[[NSButton alloc] initWithFrame:NSMakeRect(142, 0, USER_LIST_WIDTH - 142, BUTTON_BAR)] autorelease];
        [rest setBezelStyle:NSSmallSquareBezelStyle];
        [rest setTitle:@""];
        [rest setEnabled:NO];
        [rest setAutoresizingMask:NSViewMaxYMargin | NSViewWidthSizable];
        [userPane addSubview:rest];
    }

    chatPane = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(b) - USER_LIST_WIDTH - 9, NSHeight(b))] autorelease];
    [chatPane setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _transcript = [[HLTranscriptView alloc] initWithFrame:NSMakeRect(8, 40, NSWidth([chatPane frame]) - 16,
                                                                     NSHeight(b) - 48)];
    [chatPane addSubview:_transcript];
    _input = [[NSTextField alloc] initWithFrame:NSMakeRect(8, 10, NSWidth([chatPane frame]) - 16, 22)];
    [_input setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
    [_input setFont:[HLTranscriptView chatFont]];
    [_input setTarget:self];
    [_input setAction:@selector(sendChat:)];
    [_input setEnabled:NO];
    [chatPane addSubview:_input];

    [_split addSubview:userPane];
    [_split addSubview:chatPane];
    [v addSubview:_split];
    [self splitView:_split resizeSubviewsWithOldSize:[_split frame].size];
    [(HLChatPane *)_chat setFocus:_input];
}

#pragma mark Inner tabs

- (HLPane *)paneAtIndex:(NSUInteger)i
{
    if (i == 0)
        return _chat;
    if (i == 1) {
        if (!_news)
            _news = [[HLNewsPane alloc] initWithSession:self];
        return (HLPane *)_news;
    }
    if (i == 2) {
        if (!_files)
            _files = [[HLFilesPane alloc] initWithSession:self];
        return (HLPane *)_files;
    }
    return i - FIXED_PANES < [_extras count] ? [_extras objectAtIndex:i - FIXED_PANES] : nil;
}

// Like paneAtIndex:, without making News or Files.
- (HLPane *)existingPaneAtIndex:(NSUInteger)i
{
    if (i == 1)
        return (HLPane *)_news;
    if (i == 2)
        return (HLPane *)_files;
    return [self paneAtIndex:i];
}

- (NSUInteger)indexOfPane:(HLPane *)pane
{
    NSUInteger i;

    if (pane == _chat)
        return 0;
    if (pane == (HLPane *)_news)
        return 1;
    if (pane == (HLPane *)_files)
        return 2;
    i = [_extras indexOfObjectIdenticalTo:pane];
    return i == NSNotFound ? NSNotFound : i + FIXED_PANES;
}

- (void)reloadTabs
{
    NSMutableArray *items = [NSMutableArray array];

    [items addObject:[HLTabBar itemWithTitle:@"Chat" closable:NO attention:NO]];
    [items addObject:[HLTabBar itemWithTitle:@"News" closable:NO attention:NO]];
    [items addObject:[HLTabBar itemWithTitle:@"Files" closable:NO attention:NO]];
    for (HLPane *p in _extras)
        [items addObject:[HLTabBar itemWithTitle:[p tabTitle] closable:YES attention:[_attention containsObject:p]]];
    [_tabBar setItems:items selectedIndex:_current];
}

- (void)showPaneAtIndex:(NSUInteger)i
{
    HLPane *old = [self existingPaneAtIndex:_current];
    HLPane *pane;

    if (i >= 1 && i <= 2 && [_client state] != HLClientLoggedIn && ![self existingPaneAtIndex:i]) {
        NSBeep();       // News and Files need a connection the first time
        return;
    }
    pane = [self paneAtIndex:i];
    if (!pane)
        return;
    if ([[old view] superview] && old != pane)
        [[old view] removeFromSuperview];
    if (old != pane)
        _previous = old;
    _current = i;
    if ([[pane view] superview] != _paneBox) {
        [[pane view] setFrame:[_paneBox bounds]];
        [_paneBox addSubview:[pane view]];
    }
    [_attention removeObject:pane];
    [self reloadTabs];
    if ([_view window] && [pane initialFirstResponder])
        [[_view window] makeFirstResponder:[pane initialFirstResponder]];
    [pane paneDidAppear];
    [self changed];
}

- (void)tabBar:(HLTabBar *)bar didSelectIndex:(NSUInteger)index
{
    [self showPaneAtIndex:index];
}

- (void)tabBar:(HLTabBar *)bar wantsToCloseIndex:(NSUInteger)index
{
    HLPane *p = [self paneAtIndex:index];
    if (p && [p isClosable])
        [self closePane:p];
}

- (void)revealPane:(HLPane *)pane
{
    NSUInteger i;

    [_main selectSession:self];
    if (pane == (HLPane *)_connectPane || !_serverView)
        return;
    i = [self indexOfPane:pane];
    if (i != NSNotFound && i != _current)
        [self showPaneAtIndex:i];
}

- (void)paneTitleChanged:(HLPane *)pane
{
    [self reloadTabs];
}

- (void)paneNeedsAttention:(HLPane *)pane
{
    BOOL seen = [pane isShowing] && [[_view window] isKeyWindow] && [NSApp isActive];

    if (!seen) {
        [_attention addObject:pane];
        [self reloadTabs];
        [self changed];
    }
    if (![NSApp isActive])
        [NSApp requestUserAttention:NSInformationalRequest];
}

- (void)closePane:(HLPane *)pane
{
    NSUInteger i = [self indexOfPane:pane];

    if (i == NSNotFound || i < FIXED_PANES)
        return;
    [[pane retain] autorelease];
    [pane paneWillClose];
    // Closing the tab on screen goes back to the one shown before it, else its left neighbour.
    if (_current == i) {
        HLPane *back = (_previous && _previous != pane && [self indexOfPane:_previous] != NSNotFound)
                       ? _previous : [self existingPaneAtIndex:i - 1];
        [[pane view] removeFromSuperview];
        [_attention removeObject:pane];
        [_extras removeObject:pane];
        _current = back ? [self indexOfPane:back] : 0;
    } else {
        HLPane *shown = [self existingPaneAtIndex:_current];
        [_attention removeObject:pane];
        [_extras removeObject:pane];
        _current = [self indexOfPane:shown];
    }
    if (_previous == pane)
        _previous = nil;
    [self showPaneAtIndex:_current];
}

- (BOOL)closeCurrentPane
{
    HLPane *p = [self currentPane];
    if (!_serverView || ![p isClosable])
        return NO;
    [self closePane:p];
    return YES;
}

- (void)showInfoTitled:(NSString *)title text:(NSString *)text
{
    HLInfoPane *p = [[[HLInfoPane alloc] initWithSession:self title:title text:text] autorelease];
    [_extras addObject:p];
    [self revealPane:p];
}

- (void)sessionDidAppear
{
    HLPane *p = [self currentPane];

    if (_serverView)
        [_attention removeObject:p];
    if ([p initialFirstResponder])
        [[_view window] makeFirstResponder:[p initialFirstResponder]];
    [self reloadTabs];
}

- (void)close
{
    [_client cancelRequestsForTarget:self];
    [_client setDelegate:nil];
    [_client disconnect];
    [_connectPane paneWillClose];
    [_chat paneWillClose];
    [(HLPane *)_news paneWillClose];
    [(HLPane *)_files paneWillClose];
    for (HLPane *p in _extras)
        [p paneWillClose];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark Connecting

- (void)connectToHost:(NSString *)host port:(unsigned short)port login:(NSString *)login
             password:(NSString *)password
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    [_displayHost release];
    _displayHost = port == 5500 ? [host copy] : [[NSString stringWithFormat:@"%@:%u", host, port] retain];
    if (host != _host) {
        [_host release];
        _host = [host copy];
    }
    _port = port;
    if (login != _login) {
        [_login release];
        _login = [login copy];
    }
    if (password != _password) {
        [_password release];
        _password = [password copy];
    }
    if (!_serverView)
        [self buildServerView];
    [_client setDelegate:nil];
    [_client release];
    _client = [[HLClient alloc] init];
    [_client setDelegate:self];
    [_client setNick:[d stringForKey:HLDefaultsNick]];
    [_client setIconID:(unsigned short)[d integerForKey:HLDefaultsIcon]];
    [_transcript appendLine:[NSString stringWithFormat:@"Connecting to %@%C", _displayHost, (unichar)0x2026]
                       kind:HLLineNotice];
    [_client connectToHost:host port:port login:login password:password];
    [self changed];
}

- (void)connectToAddress:(NSString *)address login:(NSString *)login password:(NSString *)password
{
    unsigned short port;
    NSString *host = [HLServerDirectory hostFromAddress:address defaultPort:5500 port:&port];

    [self connectToHost:host port:port login:login ? login : @"" password:password ? password : @""];
}

- (void)connectToBookmark:(NSDictionary *)bookmark
{
    NSString *login = [bookmark objectForKey:@"login"];
    [self connectToAddress:[bookmark objectForKey:@"address"] login:login ? login : @""
                  password:[[HLServerDirectory sharedDirectory] passwordForBookmark:bookmark]];
}

#pragma mark Actions

- (IBAction)sendChat:(id)sender
{
    NSString *text = [_input stringValue];

    if ([text length] == 0 || [_client state] != HLClientLoggedIn)
        return;
    if ([text hasPrefix:@"/me "])
        [_client sendEmote:[text substringFromIndex:4]];
    else
        [_client sendChat:text];
    [_input setStringValue:@""];
}

- (HLUser *)selectedUser
{
    NSInteger row = [_userTable clickedRow];
    NSArray *users = [_client users];

    if (row < 0)
        row = [_userTable selectedRow];
    if (row < 0 || row >= (NSInteger)[users count])
        return nil;
    return [users objectAtIndex:row];
}

- (HLMessagePane *)messagePaneForUser:(HLUser *)user create:(BOOL)create
{
    for (HLPane *p in _extras)
        if ([p isKindOfClass:[HLMessagePane class]] && [(HLMessagePane *)p userID] == [user userID])
            return (HLMessagePane *)p;
    if (!create)
        return nil;
    {
        HLMessagePane *m = [[[HLMessagePane alloc] initWithSession:self user:user] autorelease];
        [_extras addObject:m];
        [self reloadTabs];
        return m;
    }
}

- (IBAction)showChat:(id)sender         { if (_serverView) [self showPaneAtIndex:0]; }
- (IBAction)openNews:(id)sender         { if (_serverView) [self showPaneAtIndex:1]; }
- (IBAction)openFiles:(id)sender        { if (_serverView) [self showPaneAtIndex:2]; }

- (IBAction)openPrivateMessage:(id)sender
{
    HLUser *u = [self selectedUser];

    if (!u || [_client state] != HLClientLoggedIn) {
        NSBeep();
        return;
    }
    [self revealPane:[self messagePaneForUser:u create:YES]];
}

- (IBAction)getUserInfo:(id)sender
{
    HLUser *u = [self selectedUser];
    HLRequest *r;

    if (!u || [_client state] != HLClientLoggedIn) {
        NSBeep();
        return;
    }
    r = [HLRequest requestWithType:HL_TRAN_GET_CLIENT_INFO_TEXT];
    [r addInt:[u userID] forField:HL_FIELD_USER_ID];
    [r setTarget:self action:@selector(userInfoReply:)];
    [r setContext:u];
    [_client sendRequest:r];
}

- (void)userInfoReply:(HLTransaction *)reply
{
    HLUser *u = [[reply request] context];
    NSString *name = [reply stringForField:HL_FIELD_USER_NAME];

    if ([reply failed]) {
        [_transcript appendLine:[reply errorText] kind:HLLineServer];
        return;
    }
    if (![name length])
        name = [u name];
    [self showInfoTitled:[NSString stringWithFormat:@"Info: %@", name] text:[reply stringForField:HL_FIELD_DATA]];
}

- (IBAction)reconnect:(id)sender
{
    if ([self hasConnection] || !_host)
        return;
    [self connectToHost:_host port:_port login:_login password:_password];
}

- (IBAction)disconnect:(id)sender
{
    [_client disconnect];
}

- (IBAction)addBookmark:(id)sender
{
    if (!_host)
        return;
    [[HLServerDirectory sharedDirectory] addBookmarkNamed:[self displayName] address:_displayHost
                                                    login:_login password:_password];
    [_transcript appendLine:[NSString stringWithFormat:@"Bookmarked %@.", [self displayName]] kind:HLLineNotice];
}

- (BOOL)validateAction:(SEL)a
{
    BOOL on = [_client state] == HLClientLoggedIn;

    if (a == @selector(showChat:))
        return _serverView != nil;
    if (a == @selector(openNews:) || a == @selector(openFiles:))
        return _serverView != nil && (on || (a == @selector(openNews:) ? _news != nil : _files != nil));
    if (a == @selector(getUserInfo:) || a == @selector(openPrivateMessage:))
        return on && [self selectedUser] != nil;
    if (a == @selector(disconnect:))
        return [self hasConnection];
    if (a == @selector(reconnect:))
        return _host != nil && ![self hasConnection];
    if (a == @selector(addBookmark:))
        return _host != nil;
    return YES;
}

#pragma mark Notifications

- (void)iconsLoaded:(NSNotification *)note
{
    [_userTable setNeedsDisplay:YES];
}

- (void)userSettingsChanged:(NSNotification *)note
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    [_client setNick:[d stringForKey:HLDefaultsNick]];
    [_client setIconID:(unsigned short)[d integerForKey:HLDefaultsIcon]];
    if ([_client state] == HLClientLoggedIn)
        [_client sendUserInfo];
}

#pragma mark Split view

// Keep the user list's width when the window resizes; the chat takes the rest.
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)oldSize
{
    NSArray *views = [split subviews];
    NSView *left = [views objectAtIndex:0], *right = [views objectAtIndex:1];
    NSSize size = [split frame].size;
    CGFloat divider = [split dividerThickness];
    CGFloat leftW = NSWidth([left frame]);

    if (leftW > size.width - divider - 200)
        leftW = MAX(100.0, size.width - divider - 200);
    [left setFrame:NSMakeRect(0, 0, leftW, size.height)];
    [right setFrame:NSMakeRect(leftW + divider, 0, size.width - leftW - divider, size.height)];
}

- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index
{
    return MAX(proposed, 120.0);
}

- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index
{
    return MIN(proposed, NSWidth([split frame]) - 200.0);
}

#pragma mark User list

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[[_client users] count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSArray *users = [_client users];
    if (row < 0 || row >= (NSInteger)[users count])
        return nil;
    return [users objectAtIndex:row];
}

#pragma mark HLClientDelegate

- (void)clientDidConnect:(HLClient *)client
{
    [_transcript appendLine:@"Connected. Logging in." kind:HLLineNotice];
    [self changed];
}

- (void)agreementSheetDidEnd:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    if (code == NSAlertFirstButtonReturn) {
        [_client acceptAgreement];
    } else {
        [_transcript appendLine:@"You declined the server's agreement." kind:HLLineNotice];
        [_client disconnect];
    }
}

- (void)client:(HLClient *)client didReceiveAgreement:(NSString *)text
{
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 420, 220)] autorelease];
    NSTextView *tv;
    NSSize size;

#ifdef HL_DEV_HOOKS
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"HLDevAutoAgree"]) {
        [_transcript appendLine:@"(dev) agreement accepted automatically" kind:HLLineNotice];
        [_client acceptAgreement];
        return;
    }
#endif
    [alert setMessageText:[NSString stringWithFormat:@"%@ Agreement", [self displayName]]];
    [alert setInformativeText:@"Please read the server's agreement."];
    [alert addButtonWithTitle:@"Agree"];
    [alert addButtonWithTitle:@"Disagree"];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    size = [scroll contentSize];
    tv = [[[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)] autorelease];
    [tv setEditable:NO];
    [tv setVerticallyResizable:YES];
    [tv setAutoresizingMask:NSViewWidthSizable];
    [[tv textContainer] setWidthTracksTextView:YES];
    [tv setFont:[HLTranscriptView chatFont]];
    [tv setString:text];
    [scroll setDocumentView:tv];
    [alert setAccessoryView:scroll];
    [alert beginSheetModalForWindow:[_chat window] modalDelegate:self
                     didEndSelector:@selector(agreementSheetDidEnd:returnCode:contextInfo:)
                        contextInfo:NULL];
}

- (void)clientDidLogIn:(HLClient *)client
{
    [_transcript appendLine:[NSString stringWithFormat:@"Logged in to %@.",
                             [[client serverName] length] ? [client serverName] : _displayHost]
                       kind:HLLineNotice];
    [_userTable reloadData];
    [_input setEnabled:YES];
    if ([_chat isShowing])
        [[_view window] makeFirstResponder:_input];
    [self changed];
#ifdef HL_DEV_HOOKS
    {
        // HLDevSendChat: type this into the chat field and send it, then an emote.
        NSString *line = [[NSUserDefaults standardUserDefaults] stringForKey:@"HLDevSendChat"];
        if ([line length]) {
            [_input setStringValue:line];
            [self sendChat:_input];
            [_input setStringValue:@"/me is a native Cocoa app on a Power Mac G5"];
            [self sendChat:_input];
        }
    }
#endif
}

- (void)client:(HLClient *)client didReceiveChat:(NSString *)line chatID:(unsigned)chatID
{
    if (chatID != 0)
        return;     // private chat rooms: not yet
    [_transcript appendLine:line kind:[line hasPrefix:@"*** "] ? HLLineEmote : HLLineChat];
}

- (void)client:(HLClient *)client userDidJoin:(HLUser *)user
{
    [_userTable reloadData];
    [_transcript appendLine:[NSString stringWithFormat:@"%@ joined.", [user name]] kind:HLLineNotice];
    [self changed];
}

- (void)client:(HLClient *)client userDidChange:(HLUser *)user oldName:(NSString *)oldName
{
    [_userTable reloadData];
    if (![oldName isEqualToString:[user name]])
        [_transcript appendLine:[NSString stringWithFormat:@"%@ is now known as %@.", oldName, [user name]]
                           kind:HLLineNotice];
    [[self messagePaneForUser:user create:NO] userChanged:user];
}

- (void)client:(HLClient *)client userDidLeave:(HLUser *)user
{
    [_userTable reloadData];
    [_transcript appendLine:[NSString stringWithFormat:@"%@ left.", [user name]] kind:HLLineNotice];
    [[self messagePaneForUser:user create:NO] userLeft];
    [self changed];
}

- (void)client:(HLClient *)client didReceivePrivateMessage:(NSString *)text from:(HLUser *)user
{
    [[self messagePaneForUser:user create:YES] receivedMessage:text];
}

- (void)client:(HLClient *)client didReceiveServerMessage:(NSString *)text
{
    [_transcript appendLine:text kind:HLLineServer];
}

- (void)client:(HLClient *)client didReceiveNewsPost:(NSString *)text
{
    [_news messageBoardPost:text];
}

- (void)client:(HLClient *)client didFailWithError:(NSString *)message
{
    NSString *detail = message;

    // mobius (and other servers) reset connections that come too quickly.
    if ([message hasPrefix:@"handshake:"] || [message hasPrefix:@"server closed the connection during"])
        detail = [message stringByAppendingString:
                  @"\nSome servers limit how often you can connect. Wait a few seconds and try again."];
    [_transcript appendLine:detail kind:HLLineError];
}

- (void)clientDidDisconnect:(HLClient *)client
{
    [_transcript appendLine:@"Disconnected." kind:HLLineNotice];
    [_input setEnabled:NO];
    [_userTable reloadData];
    for (HLPane *p in _extras)
        [p serverDisconnected];
    [(HLPane *)_news serverDisconnected];
    [(HLPane *)_files serverDisconnected];
    [self changed];
}

@end
