//
//  HLMainWindowController.m - ThrowBack's one window.
//

#import "HLMainWindowController.h"
#import "HLSession.h"
#import "HLTabBar.h"
#import "HLConnectPane.h"
#import "HLPane.h"
#import "HLTransfersController.h"

static NSString *const kToolbarID = @"HLMainToolbar";
static NSString *const kItemConnect = @"connect";
static NSString *const kItemInfo = @"info";
static NSString *const kItemMessage = @"message";
static NSString *const kItemBookmark = @"bookmark";
static NSString *const kItemConnection = @"connection";
static NSString *const kItemTransfers = @"transfers";
static NSString *const kItemPrefs = @"prefs";

// The session actions the window passes to the selected tab.
static BOOL is_session_action(SEL a)
{
    return a == @selector(showChat:) || a == @selector(openNews:) || a == @selector(openFiles:) ||
           a == @selector(getUserInfo:) || a == @selector(openPrivateMessage:) || a == @selector(reconnect:) ||
           a == @selector(disconnect:) || a == @selector(addBookmark:);
}

@interface HLMainWindowController ()
- (id)init;
- (void)dealloc;
- (void)layout;
- (void)reloadTabs;
- (NSUInteger)indexOfSession:(HLSession *)s;
- (void)transferAdded:(NSNotification *)note;
- (void)closeConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (void)windowCloseConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (void)closeAllSessions;
- (BOOL)windowShouldClose:(id)sender;
- (void)windowDidBecomeKey:(NSNotification *)note;
- (BOOL)isSessionAction:(SEL)action;
- (BOOL)validateMenuItem:(NSMenuItem *)item;
- (BOOL)validateToolbarItem:(NSToolbarItem *)item;
- (void)tabBar:(HLTabBar *)bar didSelectIndex:(NSUInteger)index;
- (void)tabBar:(HLTabBar *)bar wantsToCloseIndex:(NSUInteger)index;
- (void)tabBarWantsNewTab:(HLTabBar *)bar;
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)flag;
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar;
@end

// The Transfers toolbar icon: a down arrow and an up arrow, drawn here.
static NSImage *transfers_image(void)
{
    NSImage *img = [[[NSImage alloc] initWithSize:NSMakeSize(32, 32)] autorelease];
    NSBezierPath *down = [NSBezierPath bezierPath], *up = [NSBezierPath bezierPath];

    [img lockFocus];
    [down moveToPoint:NSMakePoint(7, 28)];
    [down lineToPoint:NSMakePoint(13, 28)];
    [down lineToPoint:NSMakePoint(13, 13)];
    [down lineToPoint:NSMakePoint(18, 13)];
    [down lineToPoint:NSMakePoint(10, 3)];
    [down lineToPoint:NSMakePoint(2, 13)];
    [down lineToPoint:NSMakePoint(7, 13)];
    [down closePath];
    [[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceRed:0.45 green:0.65 blue:0.95 alpha:1.0]
                                    endingColor:[NSColor colorWithDeviceRed:0.10 green:0.35 blue:0.80 alpha:1.0]]
      autorelease] drawInBezierPath:down angle:270];
    [[NSColor colorWithDeviceRed:0.05 green:0.20 blue:0.50 alpha:1.0] set];
    [down stroke];
    [up moveToPoint:NSMakePoint(19, 4)];
    [up lineToPoint:NSMakePoint(25, 4)];
    [up lineToPoint:NSMakePoint(25, 19)];
    [up lineToPoint:NSMakePoint(30, 19)];
    [up lineToPoint:NSMakePoint(22, 29)];
    [up lineToPoint:NSMakePoint(14, 19)];
    [up lineToPoint:NSMakePoint(19, 19)];
    [up closePath];
    [[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceRed:0.55 green:0.85 blue:0.45 alpha:1.0]
                                    endingColor:[NSColor colorWithDeviceRed:0.20 green:0.60 blue:0.15 alpha:1.0]]
      autorelease] drawInBezierPath:up angle:90];
    [[NSColor colorWithDeviceRed:0.10 green:0.35 blue:0.05 alpha:1.0] set];
    [up stroke];
    [img unlockFocus];
    return img;
}

static NSGradient *gradient(CGFloat r1, CGFloat g1, CGFloat b1, CGFloat r2, CGFloat g2, CGFloat b2)
{
    return [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceRed:r1 green:g1 blue:b1 alpha:1.0]
                                          endingColor:[NSColor colorWithDeviceRed:r2 green:g2 blue:b2 alpha:1.0]] autorelease];
}

// Bookmark: a ribbon with a notch.
static NSImage *bookmark_image(void)
{
    NSImage *img = [[[NSImage alloc] initWithSize:NSMakeSize(32, 32)] autorelease];
    NSBezierPath *p = [NSBezierPath bezierPath];

    [img lockFocus];
    [p moveToPoint:NSMakePoint(9, 30)];
    [p lineToPoint:NSMakePoint(23, 30)];
    [p lineToPoint:NSMakePoint(23, 3)];
    [p lineToPoint:NSMakePoint(16, 10)];
    [p lineToPoint:NSMakePoint(9, 3)];
    [p closePath];
    [gradient(0.95, 0.40, 0.35, 0.70, 0.10, 0.10) drawInBezierPath:p angle:0];
    [[NSColor colorWithDeviceRed:0.45 green:0.05 blue:0.05 alpha:1.0] set];
    [p setLineWidth:1.0];
    [p stroke];
    [img unlockFocus];
    return img;
}

// Disconnect: a red disc with a white cross. Reconnect: a green disc with a white turning arrow.
static NSImage *connection_image(BOOL disconnect)
{
    NSImage *img = [[[NSImage alloc] initWithSize:NSMakeSize(32, 32)] autorelease];
    NSBezierPath *disc = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(3, 3, 26, 26)];
    NSBezierPath *mark = [NSBezierPath bezierPath];

    [img lockFocus];
    if (disconnect)
        [gradient(0.95, 0.45, 0.40, 0.75, 0.12, 0.10) drawInBezierPath:disc angle:270];
    else
        [gradient(0.55, 0.85, 0.45, 0.18, 0.58, 0.15) drawInBezierPath:disc angle:270];
    [[NSColor colorWithDeviceWhite:0.0 alpha:0.45] set];
    [disc stroke];
    [[NSColor whiteColor] set];
    if (disconnect) {
        [mark moveToPoint:NSMakePoint(11, 11)];
        [mark lineToPoint:NSMakePoint(21, 21)];
        [mark moveToPoint:NSMakePoint(11, 21)];
        [mark lineToPoint:NSMakePoint(21, 11)];
        [mark setLineWidth:3.5];
        [mark setLineCapStyle:NSRoundLineCapStyle];
        [mark stroke];
    } else {
        NSBezierPath *head = [NSBezierPath bezierPath];
        [mark appendBezierPathWithArcWithCenter:NSMakePoint(16, 16) radius:7 startAngle:110 endAngle:400];
        [mark setLineWidth:3.0];
        [mark stroke];
        [head moveToPoint:NSMakePoint(16 + 7 * cos(400 * M_PI / 180) + 4.5, 16 + 7 * sin(400 * M_PI / 180) - 0.5)];
        [head lineToPoint:NSMakePoint(16 + 7 * cos(400 * M_PI / 180) - 2.5, 16 + 7 * sin(400 * M_PI / 180) + 5.5)];
        [head lineToPoint:NSMakePoint(16 + 7 * cos(400 * M_PI / 180) - 2.0, 16 + 7 * sin(400 * M_PI / 180) - 4.0)];
        [head closePath];
        [head fill];
    }
    [img unlockFocus];
    return img;
}

@implementation HLMainWindowController

+ (HLMainWindowController *)sharedController
{
    static HLMainWindowController *shared;
    if (!shared)
        shared = [[HLMainWindowController alloc] init];
    return shared;
}

- (id)init
{
    NSWindow *w = [[[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 600)
                                               styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                         NSMiniaturizableWindowMask | NSResizableWindowMask |
                                                         NSUnifiedTitleAndToolbarWindowMask
                                                 backing:NSBackingStoreBuffered defer:YES] autorelease];
    NSView *v = [w contentView];
    NSRect b = [v bounds];
    NSToolbar *toolbar;

    if (!(self = [super initWithWindow:w]))
        return nil;
    _sessions = [[NSMutableArray alloc] init];
    [w setMinSize:NSMakeSize(660, 420)];
    [w setDelegate:(id)self];
    [w setReleasedWhenClosed:NO];

    toolbar = [[[NSToolbar alloc] initWithIdentifier:kToolbarID] autorelease];
    [toolbar setDelegate:(id)self];
    [toolbar setAllowsUserCustomization:YES];
    [toolbar setAutosavesConfiguration:YES];
    [toolbar setDisplayMode:NSToolbarDisplayModeIconAndLabel];
    [toolbar setSizeMode:NSToolbarSizeModeSmall];
    [w setToolbar:toolbar];

    _tabBar = [[HLTabBar alloc] initWithFrame:NSMakeRect(0, NSHeight(b) - HL_TABBAR_HEIGHT, NSWidth(b), HL_TABBAR_HEIGHT)
                                        inner:NO];
    [_tabBar setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [_tabBar setDelegate:self];
    [_tabBar setShowsAddButton:YES];
    [v addSubview:_tabBar];
    _contentBox = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(b), NSHeight(b) - HL_TABBAR_HEIGHT)];
    [_contentBox setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [v addSubview:_contentBox];
    _transfersBox = [[[HLTransfersController sharedController] view] retain];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(transferAdded:)
                                                 name:HLTransferWasAddedNotification object:nil];
    [self newSession];
    [w center];
    [w setFrameAutosaveName:@"HLMainWindow"];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_tabBar release];
    [_contentBox release];
    [_transfersBox release];
    [_sessions release];
    [super dealloc];
}

- (NSArray *)sessions               { return [[_sessions copy] autorelease]; }
- (HLSession *)currentSession       { return _current; }

- (BOOL)isBusy
{
    return [[self window] attachedSheet] != nil;
}

// For the actions that change tabs: refuse while a sheet is up.
static BOOL refuse_if_busy(HLMainWindowController *c)
{
    if (![c isBusy])
        return NO;
    NSBeep();
    return YES;
}

- (NSUInteger)indexOfSession:(HLSession *)s
{
    return [_sessions indexOfObjectIdenticalTo:s];
}

#pragma mark Layout

- (void)layout
{
    NSRect b = [[[self window] contentView] bounds];
    CGFloat bottom = _transfersShown ? HL_TRANSFERS_PANEL_HEIGHT : 0;

    if (_transfersShown) {
        [_transfersBox setFrame:NSMakeRect(0, 0, NSWidth(b), HL_TRANSFERS_PANEL_HEIGHT)];
        if (![_transfersBox superview])
            [[[self window] contentView] addSubview:_transfersBox];
    } else if ([_transfersBox superview]) {
        [_transfersBox removeFromSuperview];
    }
    [_contentBox setFrame:NSMakeRect(0, bottom, NSWidth(b), NSHeight(b) - HL_TABBAR_HEIGHT - bottom)];
}

- (void)setTransfersShown:(BOOL)shown
{
    _transfersShown = shown;
    [self layout];
}

- (IBAction)toggleTransfers:(id)sender
{
    [self showWindow:self];
    [self setTransfersShown:!_transfersShown];
}

- (void)transferAdded:(NSNotification *)note
{
    if (!_transfersShown)
        [self setTransfersShown:YES];
}

#pragma mark Tabs

- (void)reloadTabs
{
    NSMutableArray *items = [NSMutableArray array];

    for (HLSession *s in _sessions)
        [items addObject:[HLTabBar itemWithTitle:[s tabTitle] closable:YES
                                       attention:s != _current && [s needsAttention]]];
    [_tabBar setItems:items selectedIndex:[self indexOfSession:_current]];
    [[self window] setTitle:_current ? [_current windowTitle] : @"ThrowBack Client"];
}

- (HLSession *)newSession
{
    HLSession *s = [[[HLSession alloc] initWithMainWindow:self] autorelease];
    [_sessions addObject:s];
    [self selectSession:s];
    return s;
}

- (void)selectSession:(HLSession *)s
{
    if ([self indexOfSession:s] == NSNotFound)
        return;
    if (s != _current) {
        [[_current view] removeFromSuperview];
        _current = s;
        [[s view] setFrame:[_contentBox bounds]];
        [_contentBox addSubview:[s view]];
    }
    [s sessionDidAppear];
    [self reloadTabs];
    [[[self window] toolbar] validateVisibleItems];
}

- (void)sessionChanged:(HLSession *)s
{
    [self reloadTabs];
    [[[self window] toolbar] validateVisibleItems];
}

- (void)closeSession:(HLSession *)s
{
    NSUInteger i = [self indexOfSession:s];

    if (i == NSNotFound)
        return;
    [[s retain] autorelease];
    [s close];
    [[s view] removeFromSuperview];
    [_sessions removeObjectAtIndex:i];
    if (s == _current) {
        _current = nil;
        if ([_sessions count])
            [self selectSession:[_sessions objectAtIndex:i < [_sessions count] ? i : [_sessions count] - 1]];
    }
    if (![_sessions count])
        [self newSession];      // always a tab to connect from
    [self reloadTabs];
}

- (void)tabBar:(HLTabBar *)bar didSelectIndex:(NSUInteger)index
{
    if (refuse_if_busy(self))
        return;
    if (index < [_sessions count])
        [self selectSession:[_sessions objectAtIndex:index]];
}

- (void)closeConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    HLSession *s = [(id)ctx autorelease];
    if (code == NSAlertFirstButtonReturn)
        [self closeSession:s];
}

- (void)tabBar:(HLTabBar *)bar wantsToCloseIndex:(NSUInteger)index
{
    HLSession *s;
    NSAlert *alert;

    if (index >= [_sessions count])
        return;
    s = [_sessions objectAtIndex:index];
    if (![s hasConnection]) {
        [self closeSession:s];
        return;
    }
    [self selectSession:s];
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:[NSString stringWithFormat:@"Disconnect from %@?", [s displayName]]];
    [alert setInformativeText:@"Closing the tab ends your connection to the server."];
    [alert addButtonWithTitle:@"Disconnect"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(closeConfirmed:returnCode:contextInfo:) contextInfo:[s retain]];
}

- (void)tabBarWantsNewTab:(HLTabBar *)bar
{
    if (refuse_if_busy(self))
        return;
    [self newTab:bar];
}

#pragma mark Actions

- (IBAction)newTab:(id)sender
{
    if (refuse_if_busy(self))
        return;
    [self showWindow:self];
    [self newSession];
}

- (IBAction)showConnect:(id)sender
{
    HLSession *s;
    HLPane *p;

    if (refuse_if_busy(self))
        return;
    s = [_current isConnectPage] ? _current : [self newSession];
    p = [s currentPane];
    [self showWindow:self];
    [(HLConnectPane *)p selectSource:0];
    if ([p initialFirstResponder])
        [[self window] makeFirstResponder:[p initialFirstResponder]];
}

- (IBAction)showBookmarks:(id)sender
{
    HLSession *s;

    if (refuse_if_busy(self))
        return;
    s = [_current isConnectPage] ? _current : [self newSession];
    [self showWindow:self];
    [(HLConnectPane *)[s currentPane] selectSource:1];
}

- (IBAction)addTracker:(id)sender
{
    HLSession *s;

    if (refuse_if_busy(self))
        return;
    s = [_current isConnectPage] ? _current : [self newSession];
    [self showWindow:self];
    [(HLConnectPane *)[s currentPane] addTracker:sender];
}

- (IBAction)closeTab:(id)sender
{
    if (refuse_if_busy(self))
        return;
    if (!_current)
        return;
    if ([_current closeCurrentPane])
        return;
    [self tabBar:_tabBar wantsToCloseIndex:[self indexOfSession:_current]];
}

- (IBAction)selectNextTab:(id)sender
{
    NSUInteger i = [self indexOfSession:_current];

    if (refuse_if_busy(self))
        return;
    if ([_sessions count] > 1)
        [self selectSession:[_sessions objectAtIndex:(i + 1) % [_sessions count]]];
}

- (IBAction)selectPreviousTab:(id)sender
{
    NSUInteger i = [self indexOfSession:_current];

    if (refuse_if_busy(self))
        return;
    if ([_sessions count] > 1)
        [self selectSession:[_sessions objectAtIndex:(i + [_sessions count] - 1) % [_sessions count]]];
}

- (IBAction)toggleConnection:(id)sender
{
    if ([_current hasConnection])
        [_current disconnect:sender];
    else
        [_current reconnect:sender];
}

- (void)openAddress:(NSString *)address login:(NSString *)login password:(NSString *)password
{
    HLSession *s;

    if (refuse_if_busy(self))
        return;
    s = [_current isConnectPage] ? _current : [self newSession];
    [self showWindow:self];
    [s connectToAddress:address login:login password:password];
}

- (void)openBookmark:(NSDictionary *)bookmark
{
    HLSession *s;

    if (refuse_if_busy(self))
        return;
    s = [_current isConnectPage] ? _current : [self newSession];
    [self showWindow:self];
    [s connectToBookmark:bookmark];
}

// Server actions go to the selected tab.
- (BOOL)isSessionAction:(SEL)action
{
    return is_session_action(action);
}

- (BOOL)respondsToSelector:(SEL)action
{
    return [super respondsToSelector:action] || [self isSessionAction:action];
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)action
{
    if ([self isSessionAction:action])
        return [HLSession instanceMethodSignatureForSelector:action];
    return [super methodSignatureForSelector:action];
}

- (void)forwardInvocation:(NSInvocation *)invocation
{
    if ([self isSessionAction:[invocation selector]] && _current)
        [invocation invokeWithTarget:_current];
    else
        [super forwardInvocation:invocation];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    SEL a = [item action];

    if (a == @selector(toggleTransfers:))
        [item setTitle:_transfersShown ? @"Hide Transfers" : @"Show Transfers"];
    if ([self isBusy])
        return a == @selector(toggleTransfers:);
    if ([self isSessionAction:a])
        return _current && [_current validateAction:a];
    if (a == @selector(selectNextTab:) || a == @selector(selectPreviousTab:))
        return [_sessions count] > 1;
    return YES;
}

- (BOOL)validateToolbarItem:(NSToolbarItem *)item
{
    SEL a = [item action];

    if ([self isBusy])
        return a == @selector(toggleTransfers:) || a == @selector(showPreferences:);
    if (a == @selector(toggleConnection:)) {
        BOOL on = [_current hasConnection];
        [item setLabel:on ? @"Disconnect" : @"Reconnect"];
        [item setImage:connection_image(on)];
        return on || [_current validateAction:@selector(reconnect:)];
    }
    if ([self isSessionAction:a])
        return _current && [_current validateAction:a];
    return YES;
}

#pragma mark Window

- (void)windowDidBecomeKey:(NSNotification *)note
{
    if (_current)
        [self selectSession:_current];      // clears what is now seen
}

- (void)closeAllSessions
{
    for (HLSession *s in [[_sessions copy] autorelease]) {
        [s close];
        [[s view] removeFromSuperview];
    }
    [_sessions removeAllObjects];
    _current = nil;
    [self newSession];
}

- (void)windowCloseConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    if (code != NSAlertFirstButtonReturn)
        return;
    [[alert window] orderOut:nil];
    [self closeAllSessions];
    [[self window] close];
}

- (BOOL)windowShouldClose:(id)sender
{
    NSUInteger connected = 0;
    NSAlert *alert;

    for (HLSession *s in _sessions)
        if ([s hasConnection])
            connected++;
    if (!connected) {
        [self closeAllSessions];
        return YES;
    }
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:connected == 1 ? @"Disconnect from 1 server?"
                                         : [NSString stringWithFormat:@"Disconnect from %lu servers?", (unsigned long)connected]];
    [alert setInformativeText:@"Closing the window ends every connection in it."];
    [alert addButtonWithTitle:@"Disconnect"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(windowCloseConfirmed:returnCode:contextInfo:) contextInfo:NULL];
    return NO;
}

#pragma mark Toolbar

static NSToolbarItem *toolbar_item(NSString *ident, NSString *label, NSImage *image, SEL action, NSString *tip)
{
    NSToolbarItem *item = [[[NSToolbarItem alloc] initWithItemIdentifier:ident] autorelease];
    [item setLabel:label];
    [item setPaletteLabel:label];
    [item setImage:image];
    [item setAction:action];
    [item setTarget:nil];
    [item setToolTip:tip];
    return item;
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)flag
{
    if ([ident isEqualToString:kItemConnect])
        return toolbar_item(ident, @"New Tab", [NSImage imageNamed:NSImageNameNetwork], @selector(newTab:),
                            @"Open a tab to connect to another server");
    if ([ident isEqualToString:kItemInfo])
        return toolbar_item(ident, @"Get Info", [NSImage imageNamed:NSImageNameInfo], @selector(getUserInfo:),
                            @"Information about the selected user");
    if ([ident isEqualToString:kItemMessage])
        return toolbar_item(ident, @"Message", [NSImage imageNamed:NSImageNameUser], @selector(openPrivateMessage:),
                            @"Send the selected user a private message");
    if ([ident isEqualToString:kItemBookmark])
        return toolbar_item(ident, @"Bookmark", bookmark_image(), @selector(addBookmark:),
                            @"Bookmark this server");
    if ([ident isEqualToString:kItemConnection])
        return toolbar_item(ident, @"Disconnect", connection_image(YES),
                            @selector(toggleConnection:), @"Disconnect from this server, or connect again");
    if ([ident isEqualToString:kItemTransfers])
        return toolbar_item(ident, @"Transfers", transfers_image(), @selector(toggleTransfers:),
                            @"Show or hide downloads and uploads");
    if ([ident isEqualToString:kItemPrefs])
        return toolbar_item(ident, @"Preferences", [NSImage imageNamed:NSImageNamePreferencesGeneral],
                            @selector(showPreferences:), @"Nickname and icon");
    return nil;
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return [NSArray arrayWithObjects:kItemConnect, NSToolbarSeparatorItemIdentifier, kItemInfo, kItemMessage,
            kItemBookmark, kItemConnection, NSToolbarFlexibleSpaceItemIdentifier, kItemTransfers, kItemPrefs, nil];
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [NSArray arrayWithObjects:kItemConnect, kItemInfo, kItemMessage, kItemBookmark, kItemConnection,
            kItemTransfers, kItemPrefs, NSToolbarSeparatorItemIdentifier, NSToolbarSpaceItemIdentifier,
            NSToolbarFlexibleSpaceItemIdentifier, nil];
}

@end
