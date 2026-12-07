//
//  HLTransfersController.m - The app-wide list of downloads and uploads, shown in a
//  panel along the bottom of the main window.
//

#import "HLTransfersController.h"
#import "HLTransfer.h"

#define ROW_HEIGHT 40.0

NSString *const HLTransferWasAddedNotification = @"HLTransferWasAdded";

NSString *HLFormatBytes(unsigned long long n)
{
    if (n < 1024)
        return [NSString stringWithFormat:@"%llu bytes", n];
    if (n < 1024 * 1024)
        return [NSString stringWithFormat:@"%.1f KB", n / 1024.0];
    if (n < 1024ull * 1024 * 1024)
        return [NSString stringWithFormat:@"%.1f MB", n / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", n / (1024.0 * 1024.0 * 1024.0)];
}

// Draws one transfer: name, a progress bar, and a status line.
@interface HLTransferCell : NSCell
@end

@interface HLTransferCell ()
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view;
@end

@implementation HLTransferCell

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    HLTransfer *t = [self objectValue];
    NSString *status, *title;
    NSDictionary *bold, *small;
    NSRect bar, fill;
    double fraction;
    NSColor *text = [self isHighlighted] ? [NSColor whiteColor] : [NSColor blackColor];
    NSColor *dim = [self isHighlighted] ? [NSColor whiteColor] : [NSColor darkGrayColor];

    if (![t isKindOfClass:[HLTransfer class]])
        return;
    bold = [NSDictionary dictionaryWithObjectsAndKeys:[NSFont boldSystemFontOfSize:11.0], NSFontAttributeName,
            text, NSForegroundColorAttributeName, nil];
    small = [NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:10.0], NSFontAttributeName,
             dim, NSForegroundColorAttributeName, nil];
    title = [NSString stringWithFormat:@"%@ %@  %C  %@", [t isUpload] ? @"Upload" : @"Download",
             [t name], (unichar)0x2014, [t server]];
    [title drawInRect:NSMakeRect(NSMinX(frame) + 6, NSMinY(frame) + 2, NSWidth(frame) - 12, 15) withAttributes:bold];

    fraction = [t total] ? (double)[t done] / (double)[t total] : 0.0;
    if (fraction > 1.0)
        fraction = 1.0;
    bar = NSMakeRect(NSMinX(frame) + 6, NSMinY(frame) + 18, NSWidth(frame) - 12, 7);
    [[NSColor colorWithDeviceWhite:0.85 alpha:1.0] set];
    NSRectFill(bar);
    fill = bar;
    fill.size.width = floor(NSWidth(bar) * fraction);
    switch ([t state]) {
    case HLTransferFailed:
    case HLTransferCancelled:
        [[NSColor colorWithDeviceRed:0.75 green:0.25 blue:0.25 alpha:1.0] set];
        break;
    case HLTransferDone:
        [[NSColor colorWithDeviceRed:0.30 green:0.60 blue:0.30 alpha:1.0] set];
        break;
    default:
        [[NSColor colorWithDeviceRed:0.25 green:0.45 blue:0.80 alpha:1.0] set];
        break;
    }
    NSRectFill(fill);
    [[NSColor grayColor] set];
    NSFrameRect(bar);

    switch ([t state]) {
    case HLTransferWaiting:
        status = @"Waiting for the server";
        break;
    case HLTransferConnecting:
        status = [NSString stringWithFormat:@"Connecting%C", (unichar)0x2026];
        break;
    case HLTransferRunning: {
        double rate = [t bytesPerSecond];
        status = [NSString stringWithFormat:@"%@ of %@%@", HLFormatBytes([t done]), HLFormatBytes([t total]),
                  rate > 0 ? [NSString stringWithFormat:@"  (%@/s)", HLFormatBytes((unsigned long long)rate)] : @""];
        break;
    }
    case HLTransferDone:
        status = [NSString stringWithFormat:@"Done, %@", HLFormatBytes([t total])];
        break;
    case HLTransferCancelled:
        status = @"Stopped";
        break;
    default:
        status = [NSString stringWithFormat:@"Failed: %@", [t message] ? [t message] : @"unknown error"];
        break;
    }
    [status drawInRect:NSMakeRect(NSMinX(frame) + 6, NSMinY(frame) + 26, NSWidth(frame) - 12, 13) withAttributes:small];
}

@end

@interface HLTransfersController ()
- (id)init;
- (void)dealloc;
- (HLTransfer *)selected;
- (void)updateButtons;
- (void)transferChanged:(NSNotification *)note;
- (IBAction)stop:(id)sender;
- (IBAction)reveal:(id)sender;
- (IBAction)clearFinished:(id)sender;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)note;
@end

@implementation HLTransfersController

+ (HLTransfersController *)sharedController
{
    static HLTransfersController *shared;
    if (!shared)
        shared = [[HLTransfersController alloc] init];
    return shared;
}

- (id)init
{
    NSView *v;
    NSScrollView *scroll;
    NSTableColumn *col;
    NSButton *b;
    NSTextField *title;
    NSString *titles[] = { @"Stop", @"Show in Finder", @"Clear Finished" };
    SEL actions[] = { @selector(stop:), @selector(reveal:), @selector(clearFinished:) };
    CGFloat widths[] = { 60, 110, 110 }, x;
    NSButton **slots[] = { &_stop, &_reveal, &_clear };
    int i;

    if (!(self = [super init]))
        return nil;
    _transfers = [[NSMutableArray alloc] init];
    v = _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, HL_TRANSFERS_PANEL_HEIGHT)];
    [v setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];

    // A header strip: the title on the left, the buttons on the right.
    title = [[[NSTextField alloc] initWithFrame:NSMakeRect(8, HL_TRANSFERS_PANEL_HEIGHT - 21, 200, 16)] autorelease];
    [title setStringValue:@"Transfers"];
    [title setEditable:NO];
    [title setBordered:NO];
    [title setDrawsBackground:NO];
    [title setFont:[NSFont boldSystemFontOfSize:11.0]];
    [title setAutoresizingMask:NSViewMinYMargin | NSViewMaxXMargin];
    [v addSubview:title];
    x = 600 - 6;
    for (i = 2; i >= 0; i--) {
        x -= widths[i];
        b = [[[NSButton alloc] initWithFrame:NSMakeRect(x, HL_TRANSFERS_PANEL_HEIGHT - 22, widths[i], 19)] autorelease];
        [b setBezelStyle:NSRoundRectBezelStyle];
        [[b cell] setControlSize:NSSmallControlSize];
        [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
        [b setTitle:titles[i]];
        [b setTarget:self];
        [b setAction:actions[i]];
        [b setAutoresizingMask:NSViewMinYMargin | NSViewMinXMargin];
        [v addSubview:b];
        *slots[i] = [b retain];
        x -= 4;
    }

    scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(-1, -1, 602, HL_TRANSFERS_PANEL_HEIGHT - 24)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _table = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    col = [[[NSTableColumn alloc] initWithIdentifier:@"transfer"] autorelease];
    [col setDataCell:[[[HLTransferCell alloc] init] autorelease]];
    [col setWidth:580];
    [col setResizingMask:NSTableColumnAutoresizingMask];
    [_table addTableColumn:col];
    [_table setHeaderView:nil];
    [_table setRowHeight:ROW_HEIGHT];
    [_table setUsesAlternatingRowBackgroundColors:YES];
    [_table setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
    [_table setDataSource:(id)self];
    [_table setDelegate:(id)self];
    [scroll setDocumentView:_table];
    [v addSubview:scroll];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(transferChanged:)
                                                 name:HLTransferDidChangeNotification object:nil];
    [self updateButtons];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_table release];
    [_transfers release];
    [_stop release];
    [_reveal release];
    [_clear release];
    [_view release];
    [super dealloc];
}

- (NSView *)view
{
    return _view;
}

- (NSArray *)transfers
{
    return [[_transfers copy] autorelease];
}

- (HLTransfer *)selected
{
    NSInteger row = [_table selectedRow];
    return row >= 0 && row < (NSInteger)[_transfers count] ? [_transfers objectAtIndex:row] : nil;
}

- (void)updateButtons
{
    HLTransfer *t = [self selected];
    BOOL anyDone = NO;

    for (HLTransfer *x in _transfers)
        if (![x isActive])
            anyDone = YES;
    [_stop setEnabled:t && [t isActive]];
    [_reveal setEnabled:t && ![t isUpload] && [t state] == HLTransferDone];
    [_clear setEnabled:anyDone];
}

- (void)addTransfer:(HLTransfer *)transfer
{
    [_transfers addObject:transfer];
    [_table reloadData];
    [_table scrollRowToVisible:[_transfers count] - 1];
    [self updateButtons];
    [[NSNotificationCenter defaultCenter] postNotificationName:HLTransferWasAddedNotification object:transfer];
}

- (void)transferChanged:(NSNotification *)note
{
    NSUInteger row = [_transfers indexOfObjectIdenticalTo:[note object]];
    if (row != NSNotFound)
        [_table setNeedsDisplayInRect:[_table rectOfRow:row]];
    [self updateButtons];
}

- (IBAction)stop:(id)sender
{
    [[self selected] cancel];
}

- (IBAction)reveal:(id)sender
{
    HLTransfer *t = [self selected];
    if (t)
        [[NSWorkspace sharedWorkspace] selectFile:[t localPath] inFileViewerRootedAtPath:@""];
}

- (IBAction)clearFinished:(id)sender
{
    NSMutableArray *keep = [NSMutableArray array];
    for (HLTransfer *t in _transfers)
        if ([t isActive])
            [keep addObject:t];
    [_transfers setArray:keep];
    [_table reloadData];
    [self updateButtons];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[_transfers count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return row >= 0 && row < (NSInteger)[_transfers count] ? [_transfers objectAtIndex:row] : nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    [self updateButtons];
}

@end
