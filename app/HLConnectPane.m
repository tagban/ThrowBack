//
//  HLConnectPane.m - A server tab before it connects.
//

#import "HLConnectPane.h"
#import "HLSession.h"
#import "HLServerDirectory.h"
#import "HLAppDelegate.h"
#import "HLPrefsWindowController.h"

#define SIDEBAR_W   180.0
#define BAR_H       26.0
#define FORM_W      360.0
#define FORM_H      210.0

// Sidebar rows: two headings, the Connect sources, each tracker, then "Add Tracker...".
enum { ROW_CONNECT_HEAD, ROW_ADDRESS, ROW_BOOKMARKS, ROW_TRACKERS_HEAD, ROW_FIRST_TRACKER };

@interface HLConnectPane ()
- (void)dealloc;
- (NSDictionary *)selectedTracker;
- (BOOL)bookmarksSelected;
- (NSDictionary *)selectedEntry;
- (void)updateButtons;
- (void)directoryChanged:(NSNotification *)note;
- (void)removeConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (void)addTrackerEnded:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)note;
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row;
- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)col
              row:(NSInteger)row;
- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row;
- (NSInteger)addTrackerRow;
@end

// A sidebar cell that can be indented, so rows sit under their heading.
// Headings get space above them (their rows are taller), as in the Finder's sidebar.
@interface HLSourceCell : NSTextFieldCell {
    CGFloat _indent, _top;
}
- (void)setIndent:(CGFloat)indent top:(CGFloat)top;
@end

@implementation HLSourceCell
- (void)setIndent:(CGFloat)indent top:(CGFloat)top
{
    _indent = indent;
    _top = top;
}

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    frame.origin.x += _indent;
    frame.size.width -= _indent;
    frame.origin.y += _top;             // the table is flipped
    frame.size.height -= _top;
    [super drawInteriorWithFrame:frame inView:view];
}
@end

#define ROW_H           20.0
#define FIRST_HEAD_H    24.0
#define HEAD_H          32.0

static NSTextField *label(NSString *text, NSRect frame, NSTextAlignment align)
{
    NSTextField *l = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    [l setStringValue:text];
    [l setEditable:NO];
    [l setSelectable:NO];
    [l setBordered:NO];
    [l setDrawsBackground:NO];
    [l setAlignment:align];
    return l;
}

static NSButton *button(NSView *v, NSRect r, NSString *title, id target, SEL action, NSUInteger mask, NSBezelStyle style)
{
    NSButton *b = [[[NSButton alloc] initWithFrame:r] autorelease];
    [b setBezelStyle:style];
    [b setTitle:title];
    [b setTarget:target];
    [b setAction:action];
    [b setAutoresizingMask:mask];
    [v addSubview:b];
    return b;
}

static NSTableColumn *column(NSString *ident, NSString *title, CGFloat width)
{
    NSTableColumn *c = [[[NSTableColumn alloc] initWithIdentifier:ident] autorelease];
    [[c headerCell] setStringValue:title];
    [c setWidth:width];
    [c setEditable:NO];
    [[c dataCell] setFont:[NSFont systemFontOfSize:11.0]];
    return c;
}

@implementation HLConnectPane

- (id)initWithSession:(HLSession *)session
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSRect b;
    NSScrollView *scroll;
    NSView *right, *box;
    NSTableColumn *c;
    NSString *labels[] = { @"Address:", @"Login:", @"Password:", @"Nickname:" };
    NSTextField *fields[4];
    int i;

    if (!(self = [super initWithSession:session]))
        return nil;
    b = [_view bounds];

    // Sidebar: a Leopard source list.
    scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, BAR_H, SIDEBAR_W, NSHeight(b) - BAR_H)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setAutohidesScrollers:YES];
    [scroll setBorderType:NSNoBorder];
    [scroll setAutoresizingMask:NSViewHeightSizable | NSViewMaxXMargin];
    _sources = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    c = column(@"source", @"Sources", SIDEBAR_W - 4);
    [c setDataCell:[[[HLSourceCell alloc] initTextCell:@""] autorelease]];
    [[c dataCell] setFont:[NSFont systemFontOfSize:12.0]];
    [[c dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [_sources addTableColumn:c];
    [_sources setHeaderView:nil];
    [_sources setRowHeight:ROW_H];
    [_sources setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleSourceList];
    [_sources setDataSource:(id)self];
    [_sources setDelegate:(id)self];
    [scroll setDocumentView:_sources];
    [_view addSubview:scroll];
    [button(_view, NSMakeRect(0, 0, 32, BAR_H), @"+", self, @selector(addTracker:),
            NSViewMaxYMargin | NSViewMaxXMargin, NSSmallSquareBezelStyle) setToolTip:@"Add a tracker"];
    _removeTracker = [button(_view, NSMakeRect(31, 0, 32, BAR_H), @"-", self, @selector(removeTracker:),
                             NSViewMaxYMargin | NSViewMaxXMargin, NSSmallSquareBezelStyle) retain];
    [_removeTracker setToolTip:@"Remove the selected tracker"];
    {
        // Fill the rest of the sidebar's bottom bar.
        NSButton *rest = button(_view, NSMakeRect(62, 0, SIDEBAR_W - 62, BAR_H), @"", nil, NULL,
                                NSViewMaxYMargin | NSViewMaxXMargin, NSSmallSquareBezelStyle);
        [rest setEnabled:NO];
    }

    // Address: the connect form, centred.
    right = [[[NSView alloc] initWithFrame:NSMakeRect(SIDEBAR_W, 0, NSWidth(b) - SIDEBAR_W, NSHeight(b))] autorelease];
    [right setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _form = [right retain];
    box = [[[NSView alloc] initWithFrame:NSMakeRect(floor((NSWidth([right frame]) - FORM_W) / 2),
                                                    floor((NSHeight([right frame]) - FORM_H) / 2) + 20,
                                                    FORM_W, FORM_H)] autorelease];
    [box setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin];
    [box addSubview:label(@"Connect to a server", NSMakeRect(0, FORM_H - 22, FORM_W, 20), NSCenterTextAlignment)];
    for (i = 0; i < 4; i++) {
        CGFloat y = FORM_H - 60 - i * 30;
        NSRect f = NSMakeRect(96, y, FORM_W - 96, 22);
        [box addSubview:label(labels[i], NSMakeRect(0, y + 3, 90, 17), NSRightTextAlignment)];
        fields[i] = i == 2 ? [[[NSSecureTextField alloc] initWithFrame:f] autorelease]
                           : [[[NSTextField alloc] initWithFrame:f] autorelease];
        [box addSubview:fields[i]];
    }
    _address = [fields[0] retain];
    _login = [fields[1] retain];
    _password = (NSSecureTextField *)[fields[2] retain];
    _nick = [fields[3] retain];
    for (i = 0; i < 3; i++)
        [fields[i] setNextKeyView:fields[i + 1]];
    [fields[3] setNextKeyView:fields[0]];
    [[_address cell] setPlaceholderString:@"server.example.com:5500"];
    [[_login cell] setPlaceholderString:@"guest"];
    [_address setStringValue:[d stringForKey:HLDefaultsLastAddress]];
    [_login setStringValue:[d stringForKey:HLDefaultsLastLogin]];
    [_nick setStringValue:[d stringForKey:HLDefaultsNick]];
    [_address setTarget:self];
    [_address setAction:@selector(connect:)];
    button(box, NSMakeRect(90, 4, 150, 32), @"Add to Bookmarks", self, @selector(addBookmark:), 0, NSRoundedBezelStyle);
    {
        NSButton *go = button(box, NSMakeRect(FORM_W - 110, 4, 110, 32), @"Connect", self, @selector(connect:), 0,
                              NSRoundedBezelStyle);
        [go setKeyEquivalent:@"\r"];
    }
    [right addSubview:box];

    // Bookmarks or a tracker: a searchable list.
    _listView = [[NSView alloc] initWithFrame:[right frame]];
    [_listView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, NSHeight(b) - 32, 240, 22)];
    [[_search cell] setPlaceholderString:@"Filter"];
    [_search setTarget:self];
    [_search setAction:@selector(filter:)];
    [_search setAutoresizingMask:NSViewMinYMargin];
    [_listView addSubview:_search];
    _status = [label(@"", NSMakeRect(260, NSHeight(b) - 29, NSWidth([right frame]) - 270, 17), NSRightTextAlignment) retain];
    [_status setTextColor:[NSColor grayColor]];
    [[_status cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [_status setAutoresizingMask:NSViewMinYMargin | NSViewWidthSizable];
    [_listView addSubview:_status];
    scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(10, 44, NSWidth([right frame]) - 20, NSHeight(b) - 84)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _list = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    [_list addTableColumn:column(@"name", @"Name", 170)];
    c = column(@"users", @"Users", 44);
    [[c dataCell] setAlignment:NSRightTextAlignment];
    [_list addTableColumn:c];
    [_list addTableColumn:column(@"address", @"Address", 130)];
    [_list addTableColumn:column(@"description", @"Description", 220)];
    [_list setUsesAlternatingRowBackgroundColors:YES];
    [_list setDataSource:(id)self];
    [_list setDelegate:(id)self];
    [_list setTarget:self];
    [_list setDoubleAction:@selector(connect:)];
    [scroll setDocumentView:_list];
    [_listView addSubview:scroll];
    _connect = [button(_listView, NSMakeRect(NSWidth([right frame]) - 110, 6, 104, 32), @"Connect", self,
                       @selector(connect:), NSViewMaxYMargin | NSViewMinXMargin, NSRoundedBezelStyle) retain];
    _refresh = [button(_listView, NSMakeRect(4, 6, 96, 32), @"Refresh", self, @selector(refresh:),
                       NSViewMaxYMargin | NSViewMaxXMargin, NSRoundedBezelStyle) retain];
    _removeBookmark = [button(_listView, NSMakeRect(4, 6, 150, 32), @"Delete Bookmark", self,
                              @selector(removeBookmark:), NSViewMaxYMargin | NSViewMaxXMargin, NSRoundedBezelStyle) retain];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(directoryChanged:)
                                                 name:HLServerDirectoryDidChangeNotification object:nil];
    [self selectSource:0];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_sources release];
    [_removeTracker release];
    [_form release];
    [_address release];
    [_login release];
    [_password release];
    [_nick release];
    [_listView release];
    [_list release];
    [_search release];
    [_status release];
    [_connect release];
    [_refresh release];
    [_removeBookmark release];
    [_shown release];
    [_trackerForm release];
    [_trackerName release];
    [_trackerAddress release];
    [super dealloc];
}

- (NSString *)tabTitle
{
    return @"New Connection";
}

- (NSView *)initialFirstResponder
{
    return [_sources selectedRow] == ROW_ADDRESS ? (NSView *)_address : (NSView *)_list;
}

- (void)paneWillClose
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark Sources

- (NSInteger)addTrackerRow
{
    return ROW_FIRST_TRACKER + (NSInteger)[[[HLServerDirectory sharedDirectory] trackers] count];
}

- (void)selectSource:(NSUInteger)index
{
    // index: 0 Address, 1 Bookmarks, 2... trackers.
    NSInteger row = index == 0 ? ROW_ADDRESS : index == 1 ? ROW_BOOKMARKS : ROW_FIRST_TRACKER + (NSInteger)index - 2;
    if (row >= [self addTrackerRow])
        row = ROW_ADDRESS, index = 0;
    _source = index;
    [_sources selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_sources scrollRowToVisible:row];
    [self tableViewSelectionDidChange:[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification
                                                                    object:_sources]];
}

- (BOOL)bookmarksSelected
{
    return [_sources selectedRow] == ROW_BOOKMARKS;
}

- (NSDictionary *)selectedTracker
{
    NSInteger row = [_sources selectedRow] - ROW_FIRST_TRACKER;
    NSArray *t = [[HLServerDirectory sharedDirectory] trackers];
    return row >= 0 && row < (NSInteger)[t count] ? [t objectAtIndex:row] : nil;
}

- (NSDictionary *)selectedEntry
{
    NSInteger row = [_list selectedRow];
    return row >= 0 && row < (NSInteger)[_shown count] ? [_shown objectAtIndex:row] : nil;
}

- (void)updateButtons
{
    NSDictionary *tracker = [self selectedTracker];
    HLServerDirectory *dir = [HLServerDirectory sharedDirectory];

    [_connect setEnabled:[self selectedEntry] != nil];
    [_refresh setHidden:tracker == nil];
    [_refresh setEnabled:tracker != nil && ![dir isLoadingTracker:tracker]];
    [_removeBookmark setHidden:![self bookmarksSelected]];
    [_removeBookmark setEnabled:[self bookmarksSelected] && [self selectedEntry] != nil];
    [_removeTracker setEnabled:tracker != nil];
}

- (IBAction)filter:(id)sender
{
    HLServerDirectory *dir = [HLServerDirectory sharedDirectory];
    NSDictionary *tracker = [self selectedTracker];
    NSString *q = [[_search stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSArray *all = tracker ? [dir serversForTracker:tracker] : [dir bookmarks];
    NSMutableArray *shown = [NSMutableArray array];
    BOOL failed;

    for (NSDictionary *d in all) {
        if ([q length] &&
            [[d objectForKey:@"name"] rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [[d objectForKey:@"description"] rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [[d objectForKey:@"address"] rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound)
            continue;
        [shown addObject:d];
    }
    [_shown release];
    _shown = [shown retain];
    [_list reloadData];

    failed = tracker && ![dir isLoadingTracker:tracker] && [dir errorForTracker:tracker];
    [_status setTextColor:failed ? [NSColor colorWithCalibratedRed:0.7 green:0.1 blue:0.1 alpha:1.0]
                                 : [NSColor grayColor]];
    if (tracker && [dir isLoadingTracker:tracker])
        [_status setStringValue:[NSString stringWithFormat:@"Asking %@%C", [tracker objectForKey:@"address"],
                                 (unichar)0x2026]];
    else if (failed)
        [_status setStringValue:[dir errorForTracker:tracker]];
    else if (tracker || [all count])
        [_status setStringValue:[NSString stringWithFormat:@"%lu of %lu server%@", (unsigned long)[shown count],
                                 (unsigned long)[all count], [all count] == 1 ? @"" : @"s"]];
    else
        [_status setStringValue:@"No bookmarks yet. Connect, then choose Add Bookmark."];
    [self updateButtons];
}

- (void)directoryChanged:(NSNotification *)note
{
    NSInteger row = [_sources selectedRow];
    [_sources reloadData];
    if (row < 0 || row >= [self addTrackerRow])     // its tracker was removed
        [self selectSource:1];
    else
        [self filter:nil];
}

#pragma mark Actions

- (IBAction)connect:(id)sender
{
    NSString *nick = [[NSUserDefaults standardUserDefaults] stringForKey:HLDefaultsNick];
    NSDictionary *e;

    if ([_sources selectedRow] == ROW_ADDRESS) {
        NSString *address = [[_address stringValue] stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceCharacterSet]];
        NSString *typed = [[_nick stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![address length]) {
            NSBeep();
            [[_view window] makeFirstResponder:_address];
            return;
        }
        if ([typed length] && ![typed isEqualToString:nick]) {
            [[NSUserDefaults standardUserDefaults] setObject:typed forKey:HLDefaultsNick];
            [[NSNotificationCenter defaultCenter] postNotificationName:HLUserSettingsDidChangeNotification object:nil];
        }
        [[NSUserDefaults standardUserDefaults] setObject:address forKey:HLDefaultsLastAddress];
        [[NSUserDefaults standardUserDefaults] setObject:[_login stringValue] forKey:HLDefaultsLastLogin];
        [_session connectToAddress:address login:[_login stringValue] password:[_password stringValue]];
        return;
    }
    e = [self selectedEntry];
    if (!e)
        return;
    if ([self bookmarksSelected])
        [_session connectToBookmark:e];
    else
        [_session connectToAddress:[e objectForKey:@"address"] login:@"" password:@""];
}

- (IBAction)addBookmark:(id)sender
{
    NSString *address = [[_address stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

    if (![address length]) {
        NSBeep();
        return;
    }
    [[HLServerDirectory sharedDirectory] addBookmarkNamed:address address:address login:[_login stringValue]
                                                 password:[_password stringValue]];
    [self selectSource:1];
}

- (void)removeConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    NSDictionary *b = [(id)ctx autorelease];
    if (code == NSAlertFirstButtonReturn)
        [[HLServerDirectory sharedDirectory] removeBookmark:b];
}

- (IBAction)removeBookmark:(id)sender
{
    NSDictionary *b = [self selectedEntry];
    NSAlert *alert;

    if (!b || ![self bookmarksSelected])
        return;
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:[NSString stringWithFormat:@"Delete the bookmark %C%@%C?", (unichar)0x201C,
                           [b objectForKey:@"name"], (unichar)0x201D]];
    [alert setInformativeText:@"Its saved password, if it has one, is removed from your keychain too."];
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(removeConfirmed:returnCode:contextInfo:) contextInfo:[b retain]];
}

- (void)addTrackerEnded:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    NSString *address = [[_trackerAddress stringValue] stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceCharacterSet]];
    NSString *name = [[_trackerName stringValue] stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];

    if (code != NSAlertFirstButtonReturn || ![address length])
        return;
    if (![name length]) {
        // A suggested tracker keeps its own name.
        for (NSDictionary *t in [HLServerDirectory publicTrackers])
            if ([[t objectForKey:@"address"] caseInsensitiveCompare:address] == NSOrderedSame)
                name = [t objectForKey:@"name"];
    }
    [[HLServerDirectory sharedDirectory] addTrackerNamed:name address:address];
    [self selectSource:1 + [[[HLServerDirectory sharedDirectory] trackers] count]];
}

- (IBAction)addTracker:(id)sender
{
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];

    if ([[self window] attachedSheet])
        return;
    if (!_trackerForm) {
        _trackerForm = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 56)];
        [_trackerForm addSubview:label(@"Address:", NSMakeRect(0, 34, 64, 17), NSRightTextAlignment)];
        _trackerAddress = [[NSComboBox alloc] initWithFrame:NSMakeRect(70, 30, 229, 26)];
        [[_trackerAddress cell] setPlaceholderString:@"tracker.example.com"];
        [_trackerAddress setCompletes:YES];
        [_trackerAddress setNumberOfVisibleItems:6];
        [_trackerForm addSubview:_trackerAddress];
        [_trackerForm addSubview:label(@"Name:", NSMakeRect(0, 4, 64, 17), NSRightTextAlignment)];
        _trackerName = [[NSTextField alloc] initWithFrame:NSMakeRect(70, 2, 226, 22)];
        [[_trackerName cell] setPlaceholderString:@"optional"];
        [_trackerForm addSubview:_trackerName];
        [_trackerAddress setNextKeyView:_trackerName];
    }
    // Suggest the public trackers that aren't in the list yet.
    [_trackerAddress removeAllItems];
    for (NSDictionary *t in [HLServerDirectory publicTrackers]) {
        BOOL have = NO;
        for (NSDictionary *mine in [[HLServerDirectory sharedDirectory] trackers])
            if ([[mine objectForKey:@"address"] caseInsensitiveCompare:[t objectForKey:@"address"]] == NSOrderedSame)
                have = YES;
        if (!have)
            [_trackerAddress addItemWithObjectValue:[t objectForKey:@"address"]];
    }
    [_trackerName setStringValue:@""];
    [_trackerAddress setStringValue:@""];
    [alert setMessageText:@"Add a Tracker"];
    [alert setInformativeText:[_trackerAddress numberOfItems]
     ? @"A tracker lists Hotline servers. Type its address, or pick a public tracker from the menu. "
       @"The port is 5498 unless you give another (host:port)."
     : @"A tracker lists Hotline servers. The port is 5498 unless you give another (host:port)."];
    [alert setAccessoryView:_trackerForm];
    [alert addButtonWithTitle:@"Add"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(addTrackerEnded:returnCode:contextInfo:) contextInfo:NULL];
    [[alert window] makeFirstResponder:_trackerAddress];
}

- (IBAction)removeTracker:(id)sender
{
    NSDictionary *t = [self selectedTracker];
    if (t)
        [[HLServerDirectory sharedDirectory] removeTracker:t];
}

- (IBAction)refresh:(id)sender
{
    NSDictionary *t = [self selectedTracker];
    if (t)
        [[HLServerDirectory sharedDirectory] fetchTracker:t];
}

#pragma mark Tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    if (table == _sources)
        return [self addTrackerRow] + 1;
    return (NSInteger)[_shown count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
    NSDictionary *d;
    NSString *ident = [col identifier];

    if (table == _sources) {
        NSArray *t = [[HLServerDirectory sharedDirectory] trackers];
        switch (row) {
        case ROW_CONNECT_HEAD:  return @"CONNECT";
        case ROW_ADDRESS:       return @"Address";
        case ROW_BOOKMARKS:     return @"Bookmarks";
        case ROW_TRACKERS_HEAD: return @"TRACKERS";
        }
        if (row == [self addTrackerRow])
            return [NSString stringWithFormat:@"Add Tracker%C", (unichar)0x2026];
        row -= ROW_FIRST_TRACKER;
        return row >= 0 && row < (NSInteger)[t count] ? [[t objectAtIndex:row] objectForKey:@"name"] : nil;
    }
    if (row < 0 || row >= (NSInteger)[_shown count])
        return nil;
    d = [_shown objectAtIndex:row];
    if ([ident isEqualToString:@"users"])
        return [d objectForKey:@"users"] ? [[d objectForKey:@"users"] stringValue] : @"";
    if ([ident isEqualToString:@"description"] && ![d objectForKey:@"description"])
        return [[d objectForKey:@"login"] length] ? [NSString stringWithFormat:@"login: %@", [d objectForKey:@"login"]] : @"";
    return [d objectForKey:ident];
}

// The headings can't be selected. Selecting Add Tracker opens the sheet (see below).
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row
{
    return table != _sources || (row != ROW_CONNECT_HEAD && row != ROW_TRACKERS_HEAD);
}

- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row
{
    if (table == _sources && row == ROW_CONNECT_HEAD)
        return FIRST_HEAD_H;
    if (table == _sources && row == ROW_TRACKERS_HEAD)
        return HEAD_H;
    return ROW_H;
}

- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)col
              row:(NSInteger)row
{
    if (table != _sources || ![cell isKindOfClass:[NSTextFieldCell class]])
        return;
    if (row == ROW_CONNECT_HEAD || row == ROW_TRACKERS_HEAD) {
        // Leopard's source list headings: small, bold, grey-blue capitals.
        [cell setFont:[NSFont boldSystemFontOfSize:11.0]];
        [cell setTextColor:[NSColor colorWithCalibratedRed:0.40 green:0.46 blue:0.53 alpha:1.0]];
        if ([cell isKindOfClass:[HLSourceCell class]])
            [cell setIndent:0.0 top:(row == ROW_CONNECT_HEAD ? FIRST_HEAD_H : HEAD_H) - 18.0];
        return;
    }
    [cell setFont:[NSFont systemFontOfSize:12.0]];
    // The selected row's text is drawn white by the source list; leave it be.
    [cell setTextColor:row == [self addTrackerRow]
                       ? [NSColor colorWithCalibratedRed:0.15 green:0.35 blue:0.70 alpha:1.0]
                       : [NSColor controlTextColor]];
    if ([cell isKindOfClass:[HLSourceCell class]])
        [cell setIndent:10.0 top:0.0];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    if ([note object] == _sources && [_sources selectedRow] == [self addTrackerRow]) {
        // Add Tracker works like a button: put the selection back and open the sheet.
        // Arrowing down onto it does nothing.
        BOOL key = [[NSApp currentEvent] type] == NSKeyDown;
        [self selectSource:_source];
        if (!key)
            [self performSelector:@selector(addTracker:) withObject:nil afterDelay:0.0];
        return;
    }
    if ([note object] == _sources) {
        NSInteger row = [_sources selectedRow];
        NSView *want = row == ROW_ADDRESS || row < 0 ? _form : _listView;
        NSView *other = want == _form ? _listView : _form;
        NSDictionary *t = [self selectedTracker];

        if (row == ROW_ADDRESS || row == ROW_BOOKMARKS)
            _source = row == ROW_ADDRESS ? 0 : 1;
        else if (row >= ROW_FIRST_TRACKER)
            _source = 2 + (NSUInteger)(row - ROW_FIRST_TRACKER);
        if ([other superview])
            [other removeFromSuperview];
        if (![want superview]) {
            [want setFrame:NSMakeRect(SIDEBAR_W, 0, NSWidth([_view bounds]) - SIDEBAR_W, NSHeight([_view bounds]))];
            [_view addSubview:want];
        }
        // Ask the tracker the first time, and again if it failed last time.
        if (t && (![[HLServerDirectory sharedDirectory] serversForTracker:t] ||
                  [[HLServerDirectory sharedDirectory] errorForTracker:t]))
            [[HLServerDirectory sharedDirectory] fetchTracker:t];
        [self filter:nil];
        if ([_view window])
            [[_view window] makeFirstResponder:[self initialFirstResponder]];
    }
    [self updateButtons];
}

@end
