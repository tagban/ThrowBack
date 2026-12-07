//
//  HLPrefsWindowController.m - Preferences: nickname and user icon.
//

#import "HLPrefsWindowController.h"
#import "HLAppDelegate.h"
#import "HLIconStore.h"
#import "HLUserCell.h"

NSString *const HLUserSettingsDidChangeNotification = @"HLUserSettingsDidChange";

static NSTextField *label(NSView *parent, NSRect frame, NSString *text, NSUInteger mask)
{
    NSTextField *t = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    [t setStringValue:text];
    [t setEditable:NO];
    [t setSelectable:NO];
    [t setBordered:NO];
    [t setDrawsBackground:NO];
    [t setAutoresizingMask:mask];
    [parent addSubview:t];
    return t;
}

@interface HLPrefsWindowController ()
- (id)init;
- (void)dealloc;
- (NSString *)currentNick;
- (void)showIcon:(unsigned short)iconID select:(BOOL)select;
- (void)saveIcon:(unsigned short)iconID;
- (IBAction)nickChanged:(id)sender;
- (void)controlTextDidEndEditing:(NSNotification *)note;
- (void)controlTextDidChange:(NSNotification *)note;
- (IBAction)iconNumberChanged:(id)sender;
- (IBAction)filter:(id)sender;
- (void)iconsLoaded:(NSNotification *)note;
- (void)indexLoaded:(NSNotification *)note;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)note;
@end

@implementation HLPrefsWindowController

- (id)init
{
    NSWindow *w = [[[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 520)
                                               styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                         NSMiniaturizableWindowMask | NSResizableWindowMask
                                                 backing:NSBackingStoreBuffered defer:YES] autorelease];
    NSView *v = [w contentView];
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSScrollView *scroll;
    NSTableColumn *col;
    NSButton *button;
    NSUInteger top = NSViewMinYMargin;

    if (!(self = [super initWithWindow:w]))
        return nil;
    [w setTitle:@"Preferences"];
    [w setMinSize:NSMakeSize(480, 360)];

    label(v, NSMakeRect(20, 482, 80, 17), @"Nickname:", top);
    _nick = [[NSTextField alloc] initWithFrame:NSMakeRect(104, 480, 220, 22)];
    [_nick setStringValue:[d stringForKey:HLDefaultsNick]];
    [_nick setTarget:self];
    [_nick setAction:@selector(nickChanged:)];
    [_nick setDelegate:(id)self];
    [_nick setAutoresizingMask:top];
    [v addSubview:_nick];

    label(v, NSMakeRect(20, 450, 80, 17), @"Icon:", top);
    _preview = [[HLUserRowView alloc] initWithFrame:NSMakeRect(104, 446, 270, 24)];
    [_preview setAutoresizingMask:top];
    [v addSubview:_preview];
    label(v, NSMakeRect(386, 450, 30, 17), @"No.", top);
    _iconNumber = [[NSTextField alloc] initWithFrame:NSMakeRect(416, 448, 64, 22)];
    [_iconNumber setTarget:self];
    [_iconNumber setAction:@selector(iconNumberChanged:)];
    [_iconNumber setAutoresizingMask:top];
    [v addSubview:_iconNumber];

    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 410, 300, 22)];
    [[_search cell] setPlaceholderString:@"Search icons: a word, a color, or a number"];
    [_search setTarget:self];
    [_search setAction:@selector(filter:)];
    [_search setAutoresizingMask:top];
    [v addSubview:_search];
    _showNSFW = [[NSButton alloc] initWithFrame:NSMakeRect(332, 410, 110, 22)];
    [_showNSFW setButtonType:NSSwitchButton];
    [_showNSFW setTitle:@"Show NSFW"];
    [_showNSFW setTarget:self];
    [_showNSFW setAction:@selector(filter:)];
    [_showNSFW setAutoresizingMask:top];
    [v addSubview:_showNSFW];
    _count = [label(v, NSMakeRect(440, 413, 140, 17), @"", top | NSViewMinXMargin) retain];
    [_count setAlignment:NSRightTextAlignment];
    [_count setTextColor:[NSColor grayColor]];

    scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(20, 44, 560, 356)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _table = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    col = [[[NSTableColumn alloc] initWithIdentifier:@"id"] autorelease];
    [col setWidth:56];
    [[col dataCell] setAlignment:NSRightTextAlignment];
    [[col dataCell] setFont:[NSFont systemFontOfSize:11.0]];
    [[col headerCell] setStringValue:@"No."];
    [_table addTableColumn:col];
    col = [[[NSTableColumn alloc] initWithIdentifier:@"icon"] autorelease];
    [col setWidth:270];
    [col setDataCell:[[[HLIconCell alloc] init] autorelease]];
    [[col headerCell] setStringValue:@"Icon"];
    [_table addTableColumn:col];
    col = [[[NSTableColumn alloc] initWithIdentifier:@"about"] autorelease];
    [col setWidth:200];
    [[col dataCell] setFont:[NSFont systemFontOfSize:11.0]];
    [[col dataCell] setTextColor:[NSColor darkGrayColor]];
    [[col headerCell] setStringValue:@"Shows"];
    [_table addTableColumn:col];
    [_table setRowHeight:HL_USER_ROW_HEIGHT + 2];
    [_table setBackgroundColor:[[HLIconStore sharedStore] listBackground]];
    [_table setUsesAlternatingRowBackgroundColors:NO];
    [_table setDataSource:(id)self];
    [_table setDelegate:(id)self];
    [scroll setDocumentView:_table];
    [v addSubview:scroll];

    label(v, NSMakeRect(20, 14, 420, 17), @"Icons come from the community archive at hlwiki.com.",
          NSViewMaxYMargin | NSViewWidthSizable);
    button = [[[NSButton alloc] initWithFrame:NSMakeRect(490, 8, 96, 32)] autorelease];
    [button setBezelStyle:NSRoundedBezelStyle];
    [button setTitle:@"Done"];
    [button setKeyEquivalent:@"\r"];
    [button setTarget:w];
    [button setAction:@selector(performClose:)];
    [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
    [v addSubview:button];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(iconsLoaded:)
                                                 name:HLIconStoreIconDidLoadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(indexLoaded:)
                                                 name:HLIconStoreIndexDidLoadNotification object:nil];
    [self showIcon:(unsigned short)[d integerForKey:HLDefaultsIcon] select:YES];
    [[HLIconStore sharedStore] loadIndex];
    [self filter:nil];
    [w center];
    [w setFrameAutosaveName:@"HLPreferences"];
    [w setInitialFirstResponder:_nick];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_nick release];
    [_iconNumber release];
    [_preview release];
    [_search release];
    [_showNSFW release];
    [_count release];
    [_table release];
    [_shown release];
    [super dealloc];
}

- (NSString *)currentNick
{
    NSString *n = [[_nick stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return [n length] ? n : @"unnamed";
}

- (void)showIcon:(unsigned short)iconID select:(BOOL)select
{
    NSUInteger row;

    [_iconNumber setIntValue:[HLIconStore archiveIDForIconID:iconID]];
    [_preview setIconID:iconID name:[self currentNick]];
    if (select && _shown) {
        row = [_shown indexOfObject:[NSNumber numberWithInt:[HLIconStore archiveIDForIconID:iconID]]];
        _settingSelection = YES;
        if (row != NSNotFound) {
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
            [_table scrollRowToVisible:row];
        } else {
            [_table deselectAll:nil];
        }
        _settingSelection = NO;
    }
}

- (void)saveIcon:(unsigned short)iconID
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ((unsigned short)[d integerForKey:HLDefaultsIcon] == iconID)
        return;
    [d setInteger:iconID forKey:HLDefaultsIcon];
    [[NSNotificationCenter defaultCenter] postNotificationName:HLUserSettingsDidChangeNotification object:nil];
}

#pragma mark Actions

- (IBAction)nickChanged:(id)sender
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *nick = [self currentNick];

    [_preview setIconID:(unsigned short)[d integerForKey:HLDefaultsIcon] name:nick];
    if ([[d stringForKey:HLDefaultsNick] isEqualToString:nick])
        return;
    [d setObject:nick forKey:HLDefaultsNick];
    [[NSNotificationCenter defaultCenter] postNotificationName:HLUserSettingsDidChangeNotification object:nil];
}

- (void)controlTextDidEndEditing:(NSNotification *)note
{
    if ([note object] == _nick)
        [self nickChanged:_nick];
}

- (void)controlTextDidChange:(NSNotification *)note
{
    if ([note object] == _nick)
        [_preview setIconID:(unsigned short)[[NSUserDefaults standardUserDefaults] integerForKey:HLDefaultsIcon]
                       name:[self currentNick]];
}

- (IBAction)iconNumberChanged:(id)sender
{
    int n = [_iconNumber intValue];
    unsigned short iconID;

    if (n < -1 || n > 65535)
        n = 128;
    iconID = [HLIconStore iconIDForArchiveID:n];
    [self saveIcon:iconID];
    [self showIcon:iconID select:YES];
}

- (IBAction)filter:(id)sender
{
    HLIconStore *store = [HLIconStore sharedStore];
    NSArray *ids = [store archiveIDsMatching:[_search stringValue] showNSFW:[_showNSFW state] == NSOnState];

    [_shown release];
    _shown = [ids retain];
    [_table reloadData];
    if (![store indexLoaded])
        [_count setStringValue:[NSString stringWithFormat:@"Loading the icon list%C", (unichar)0x2026]];
    else if ([[_search stringValue] length])
        [_count setStringValue:[NSString stringWithFormat:@"%lu match%@", (unsigned long)[ids count],
                                [ids count] == 1 ? @"" : @"es"]];
    else
        [_count setStringValue:[NSString stringWithFormat:@"%lu icons", (unsigned long)[ids count]]];
    [self showIcon:(unsigned short)[[NSUserDefaults standardUserDefaults] integerForKey:HLDefaultsIcon] select:YES];
}

- (void)iconsLoaded:(NSNotification *)note
{
    [_table setNeedsDisplay:YES];
    [_preview setNeedsDisplay:YES];
}

- (void)indexLoaded:(NSNotification *)note
{
    [self filter:nil];
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[_shown count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSNumber *n;
    NSString *ident = [column identifier];

    if (row < 0 || row >= (NSInteger)[_shown count])
        return nil;
    n = [_shown objectAtIndex:row];
    if ([ident isEqualToString:@"icon"])
        return n;
    if ([ident isEqualToString:@"id"])
        return [n stringValue];
    return [[[HLIconStore sharedStore] infoForArchiveID:[n intValue]] summary];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    NSInteger row = [_table selectedRow];
    unsigned short iconID;

    if (_settingSelection || row < 0 || row >= (NSInteger)[_shown count])
        return;
    iconID = [HLIconStore iconIDForArchiveID:[[_shown objectAtIndex:row] intValue]];
    [self saveIcon:iconID];
    [self showIcon:iconID select:NO];
}

@end
