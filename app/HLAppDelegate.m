//
//  HLAppDelegate.m - App menu, the connect window, and the open server windows.
//

#import "HLAppDelegate.h"
#import "HLDevDriver.h"
#import "HLMainWindowController.h"
#import "HLPrefsWindowController.h"
#import "HLServerDirectory.h"
#import "HLTransfersController.h"
#import "HLIconStore.h"
#import "HLTransfer.h"

NSString * const HLDefaultsNick        = @"HLNick";
NSString * const HLDefaultsIcon        = @"HLIcon";
NSString * const HLDefaultsLastAddress = @"HLLastAddress";
NSString * const HLDefaultsLastLogin   = @"HLLastLogin";

@interface HLAppDelegate ()
+ (void)initialize;
- (void)dealloc;
#ifdef HL_DEV_HOOKS
- (void)devScreenshot:(NSTimer *)timer;
- (void)startDevHooks;
#endif
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (IBAction)openBookmark:(id)sender;
- (BOOL)validateMenuItem:(NSMenuItem *)item;
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app;
- (void)applicationDidFinishLaunching:(NSNotification *)note;
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible;
@end

@implementation HLAppDelegate

+ (void)initialize
{
    if (self == [HLAppDelegate class]) {
        NSDictionary *d = [NSDictionary dictionaryWithObjectsAndKeys:
                           @"unnamed", HLDefaultsNick,
                           [NSNumber numberWithInt:128], HLDefaultsIcon,
                           @"", HLDefaultsLastAddress,
                           @"", HLDefaultsLastLogin,
                           nil];
        [[NSUserDefaults standardUserDefaults] registerDefaults:d];
    }
}

- (void)dealloc
{
    [_prefs release];
    [_bookmarksMenu release];
    [super dealloc];
}

#pragma mark Menu

static NSMenuItem *add_item(NSMenu *menu, NSString *title, SEL action, NSString *key)
{
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key ? key : @""];
    return item;
}

static NSMenu *add_submenu(NSMenu *bar, NSString *title)
{
    NSMenuItem *item = [bar addItemWithTitle:title action:NULL keyEquivalent:@""];
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
    [item setSubmenu:menu];
    return menu;
}

- (void)buildMainMenu
{
    NSString *appName = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleName"];
    NSMenu *bar = [[[NSMenu alloc] initWithTitle:@"MainMenu"] autorelease];
    NSMenu *m;
    NSMenuItem *item;
    HLMainWindowController *mw;

    if (!appName)
        appName = @"ThrowBack Client";

    // Application menu. Its title is replaced by the bundle name.
    m = add_submenu(bar, appName);
    add_item(m, [NSString stringWithFormat:@"About %@", appName],
             @selector(orderFrontStandardAboutPanel:), nil);
    [m addItem:[NSMenuItem separatorItem]];
    item = add_item(m, [NSString stringWithFormat:@"Preferences%C", (unichar)0x2026],
                    @selector(showPreferences:), @",");
    [item setTarget:self];
    [m addItem:[NSMenuItem separatorItem]];
    item = add_item(m, @"Services", NULL, nil);
    {
        NSMenu *services = [[[NSMenu alloc] initWithTitle:@"Services"] autorelease];
        [item setSubmenu:services];
        [NSApp setServicesMenu:services];
    }
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, [NSString stringWithFormat:@"Hide %@", appName], @selector(hide:), @"h");
    item = add_item(m, @"Hide Others", @selector(hideOtherApplications:), @"h");
    [item setKeyEquivalentModifierMask:NSCommandKeyMask | NSAlternateKeyMask];
    add_item(m, @"Show All", @selector(unhideAllApplications:), nil);
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, [NSString stringWithFormat:@"Quit %@", appName], @selector(terminate:), @"q");
    // 10.5 needs setAppleMenu: for a menu built in code (no longer in the public headers).
    if ([NSApp respondsToSelector:@selector(setAppleMenu:)])
        [NSApp performSelector:@selector(setAppleMenu:) withObject:m];

    // File, Bookmarks and Window items that open or show things go straight to the main
    // window, so they work while it is closed; the rest find their target in the responder chain.
    mw = [HLMainWindowController sharedController];
    m = add_submenu(bar, @"File");
    item = add_item(m, @"New Tab", @selector(newTab:), @"t");
    [item setTarget:mw];
    // Non-ASCII stays out of string literals (gcc 4.0 and old source encodings).
    item = add_item(m, [NSString stringWithFormat:@"Connect%C", (unichar)0x2026], @selector(showConnect:), @"k");
    [item setTarget:mw];
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, @"Close Tab", @selector(closeTab:), @"w");
    add_item(m, @"Close Window", @selector(performClose:), @"W");

    m = add_submenu(bar, @"Edit");
    add_item(m, @"Undo", @selector(undo:), @"z");
    add_item(m, @"Redo", @selector(redo:), @"Z");
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, @"Cut", @selector(cut:), @"x");
    add_item(m, @"Copy", @selector(copy:), @"c");
    add_item(m, @"Paste", @selector(paste:), @"v");
    add_item(m, @"Select All", @selector(selectAll:), @"a");

    // Server: the main window passes these to the selected server tab.
    m = add_submenu(bar, @"Server");
    add_item(m, @"Chat", @selector(showChat:), @"1");
    add_item(m, @"News", @selector(openNews:), @"2");
    add_item(m, @"Files", @selector(openFiles:), @"3");
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, [NSString stringWithFormat:@"Send Private Message%C", (unichar)0x2026],
             @selector(openPrivateMessage:), nil);
    add_item(m, @"Get User Info", @selector(getUserInfo:), @"i");
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, @"Reconnect", @selector(reconnect:), @"r");
    add_item(m, @"Disconnect", @selector(disconnect:), nil);

    m = add_submenu(bar, @"Bookmarks");
    _bookmarksMenu = [m retain];
    [m setDelegate:(id)self];

    m = add_submenu(bar, @"Window");
    add_item(m, @"Minimize", @selector(performMiniaturize:), @"m");
    add_item(m, @"Zoom", @selector(performZoom:), nil);
    [m addItem:[NSMenuItem separatorItem]];
    item = add_item(m, @"Show Transfers", @selector(toggleTransfers:), @"T");
    [item setTarget:mw];
    item = add_item(m, @"Select Next Tab", @selector(selectNextTab:), @"}");
    [item setTarget:mw];
    item = add_item(m, @"Select Previous Tab", @selector(selectPreviousTab:), @"{");
    [item setTarget:mw];
    [m addItem:[NSMenuItem separatorItem]];
    add_item(m, @"Bring All to Front", @selector(arrangeInFront:), nil);
    [NSApp setWindowsMenu:m];

    [NSApp setMainMenu:bar];
}

#pragma mark Application

#ifdef HL_DEV_HOOKS
// Development hooks (Debug builds only), driven by user defaults so they can be set
// over ssh with `defaults write io.github.tagban.throwback-client.debug ...` before `open`:
//   HLDevAutoConnect      address to connect to at launch (guest, current nickname)
//   HLDevScreenshotPath   file to write screenshots to (via /usr/sbin/screencapture,
//                         which works from inside the GUI session, unlike over ssh)
//   HLDevScreenshotEvery  seconds between screenshots
//   HLDevActions          scripted UI steps (see HLDevDriver.h)
- (void)devScreenshot:(NSTimer *)timer
{
    [NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture"
                             arguments:[NSArray arrayWithObjects:@"-x", [timer userInfo], nil]];
}

- (void)startDevHooks
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *address = [d stringForKey:@"HLDevAutoConnect"];
    NSString *shot = [d stringForKey:@"HLDevScreenshotPath"];
    double every = [d doubleForKey:@"HLDevScreenshotEvery"];

    if ([shot length] && every > 0)
        [NSTimer scheduledTimerWithTimeInterval:every target:self selector:@selector(devScreenshot:)
                                       userInfo:shot repeats:YES];
    if ([address length])
        [[HLMainWindowController sharedController] openAddress:address login:@"" password:@""];
    [HLDevDriver startFromDefaults];
}
#endif

#pragma mark Bookmarks menu

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    NSMenuItem *item;
    NSArray *bookmarks;

    if (menu != _bookmarksMenu)
        return;
    while ([menu numberOfItems])
        [menu removeItemAtIndex:0];
    add_item(menu, @"Add Bookmark", @selector(addBookmark:), @"d");
    item = add_item(menu, [NSString stringWithFormat:@"Add Tracker%C", (unichar)0x2026], @selector(addTracker:), nil);
    [item setTarget:[HLMainWindowController sharedController]];
    item = add_item(menu, @"Show Bookmarks and Trackers", @selector(showBookmarks:), @"b");
    [item setKeyEquivalentModifierMask:NSCommandKeyMask | NSAlternateKeyMask];
    [item setTarget:[HLMainWindowController sharedController]];
    bookmarks = [[HLServerDirectory sharedDirectory] bookmarks];
    if ([bookmarks count])
        [menu addItem:[NSMenuItem separatorItem]];
    for (NSDictionary *b in bookmarks) {
        item = add_item(menu, [b objectForKey:@"name"], @selector(openBookmark:), nil);
        [item setTarget:self];
        [item setRepresentedObject:b];
    }
}

- (IBAction)openBookmark:(id)sender
{
    [[HLMainWindowController sharedController] openBookmark:[sender representedObject]];
}

- (IBAction)showPreferences:(id)sender
{
    if (!_prefs)
        _prefs = [[HLPrefsWindowController alloc] init];
    [_prefs showWindow:self];
}

// Reached only when the main window is not the key window: close what is.
- (IBAction)closeTab:(id)sender
{
    NSWindow *key = [NSApp keyWindow];
    HLMainWindowController *mw = [HLMainWindowController sharedController];

    if (key && key != [mw window])
        [key performClose:sender];
    else if ([[mw window] isVisible])
        [mw closeTab:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if ([item action] == @selector(closeTab:))
        return [NSApp keyWindow] || [[[HLMainWindowController sharedController] window] isVisible];
    if ([item action] == @selector(openBookmark:))
        return ![[HLMainWindowController sharedController] isBusy];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app
{
    NSUInteger active = 0;
    NSAlert *alert;

    for (HLTransfer *t in [[HLTransfersController sharedController] transfers])
        if ([t isActive])
            active++;
    if (!active)
        return NSTerminateNow;
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:@"Quit while files are still transferring?"];
    [alert setInformativeText:[NSString stringWithFormat:@"%lu transfer%@ will stop.", (unsigned long)active,
                               active == 1 ? @"" : @"s"]];
    [alert addButtonWithTitle:@"Quit"];
    [alert addButtonWithTitle:@"Cancel"];
    return [alert runModal] == NSAlertFirstButtonReturn ? NSTerminateNow : NSTerminateCancel;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    [[HLIconStore sharedStore] loadIndex];
    [[HLMainWindowController sharedController] showWindow:self];
#ifdef HL_DEV_HOOKS
    [self startDevHooks];
#endif
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    if (!visible)
        [[HLMainWindowController sharedController] showWindow:self];
    return YES;
}

@end
