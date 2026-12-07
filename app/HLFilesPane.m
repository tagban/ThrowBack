//
//  HLFilesPane.m - Browsing a server's files.
//

#import "HLFilesPane.h"
#import "HLSession.h"
#import "HLTransfersController.h"
#import "HLTransfer.h"
#import "HLClient.h"
#include "hlproto.h"
#include "hlformat.h"

@interface HLFileEntry : NSObject {
@public
    NSString *name;
    unsigned type, creator;
    unsigned long long size;    // folders: number of items
}
- (BOOL)isFolder;
@end

@implementation HLFileEntry
- (BOOL)isFolder { return type == HL_TYPE_FOLDER; }
- (void)dealloc
{
    [name release];
    [super dealloc];
}
@end

static NSString *fourcc(unsigned v)
{
    char c[5];
    int i;
    for (i = 0; i < 4; i++) {
        unsigned char ch = (unsigned char)(v >> (24 - 8 * i));
        c[i] = (ch >= 32 && ch < 127) ? (char)ch : '?';
    }
    c[4] = 0;
    return [NSString stringWithCString:c encoding:NSASCIIStringEncoding];
}

// A Hotline name as a file name here: "/" is ":" in a POSIX path (the Finder shows "/").
static NSString *local_name(NSString *name)
{
    NSMutableString *m = [[name mutableCopy] autorelease];
    [m replaceOccurrencesOfString:@"/" withString:@":" options:0 range:NSMakeRange(0, [m length])];
    if ([m length] == 0 || [m isEqualToString:@"."] || [m isEqualToString:@".."])
        return @"Untitled";
    return m;
}

static NSString *server_name(NSString *posix)
{
    NSMutableString *m = [[posix mutableCopy] autorelease];
    [m replaceOccurrencesOfString:@":" withString:@"/" options:0 range:NSMakeRange(0, [m length])];
    return m;
}

@interface HLFilesPane ()
- (void)dealloc;
- (HLFileEntry *)selected;
- (void)setStatus:(NSString *)s;
- (void)updateButtons;
- (NSData *)pathData;
- (void)addPath:(HLRequest *)r;
- (void)showError:(NSString *)title text:(NSString *)text;
- (IBAction)refresh:(id)sender;
- (void)listReply:(HLTransaction *)reply;
- (IBAction)goUp:(id)sender;
- (IBAction)open:(id)sender;
- (NSString *)downloadPathFor:(NSString *)name;
- (IBAction)download:(id)sender;
- (void)transferReply:(HLTransaction *)reply;
- (void)refreshIfShowing:(NSArray *)path;
- (void)uploadFiles:(NSArray *)files toPath:(NSArray *)path;
- (void)uploadPanelEnded:(NSOpenPanel *)panel returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (IBAction)upload:(id)sender;
- (void)newFolderEnded:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (IBAction)newFolder:(id)sender;
- (void)changeReply:(HLTransaction *)reply;
- (void)deleteConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (IBAction)deleteItem:(id)sender;
- (IBAction)getInfo:(id)sender;
- (NSString *)dateField:(HLTransaction *)reply field:(unsigned)fid;
- (void)infoReply:(HLTransaction *)reply;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)note;
@end

@implementation HLFilesPane

static NSButton *button(NSView *v, NSRect r, NSString *title, id target, SEL action, NSUInteger mask)
{
    NSButton *b = [[[NSButton alloc] initWithFrame:r] autorelease];
    [b setBezelStyle:NSTexturedRoundedBezelStyle];
    [b setFont:[NSFont systemFontOfSize:11.0]];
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

- (id)initWithSession:(HLSession *)session
{
    NSView *v;
    NSRect b;
    NSScrollView *scroll;
    NSTableColumn *c;
    NSUInteger top = NSViewMinYMargin | NSViewMaxXMargin;
    CGFloat x = 8, y;

    if (!(self = [super initWithSession:session]))
        return nil;
    v = _view;
    b = [v bounds];
    _path = [[NSMutableArray alloc] init];
    _entries = [[NSMutableArray alloc] init];

    // Along the top, like a Finder window's toolbar.
    y = NSHeight(b) - 30;
    _up = [button(v, NSMakeRect(x, y, 60, 24), [NSString stringWithFormat:@"%C Up", (unichar)0x25C0], self,
                  @selector(goUp:), top) retain];
    x += 68;
    _download = [button(v, NSMakeRect(x, y, 86, 24), @"Download", self, @selector(download:), top) retain];
    x += 90;
    _upload = [button(v, NSMakeRect(x, y, 80, 24), [NSString stringWithFormat:@"Upload%C", (unichar)0x2026],
                      self, @selector(upload:), top) retain];
    x += 84;
    _newFolder = [button(v, NSMakeRect(x, y, 100, 24), [NSString stringWithFormat:@"New Folder%C", (unichar)0x2026],
                         self, @selector(newFolder:), top) retain];
    x += 104;
    _info = [button(v, NSMakeRect(x, y, 56, 24), @"Info", self, @selector(getInfo:), top) retain];
    x += 60;
    _refresh = [button(v, NSMakeRect(x, y, 70, 24), @"Reload", self, @selector(refresh:), top) retain];
    _delete = [button(v, NSMakeRect(NSWidth(b) - 78, y, 70, 24), @"Delete", self, @selector(deleteItem:),
                      NSViewMinYMargin | NSViewMinXMargin) retain];

    scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(-1, 22, NSWidth(b) + 2, NSHeight(b) - 58)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _table = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    c = column(@"icon", @"", 20);
    [c setDataCell:[[[NSImageCell alloc] init] autorelease]];
    [c setResizingMask:NSTableColumnNoResizing];
    [_table addTableColumn:c];
    [_table addTableColumn:column(@"name", @"Name", 300)];
    c = column(@"size", @"Size", 100);
    [[c dataCell] setAlignment:NSRightTextAlignment];
    [_table addTableColumn:c];
    [_table addTableColumn:column(@"kind", @"Kind", 130)];
    [_table setRowHeight:18];
    [_table setUsesAlternatingRowBackgroundColors:YES];
    [_table setAllowsMultipleSelection:NO];
    [_table setDataSource:(id)self];
    [_table setDelegate:(id)self];
    [_table setTarget:self];
    [_table setDoubleAction:@selector(open:)];
    [scroll setDocumentView:_table];
    [v addSubview:scroll];

    // Along the bottom: where we are, and how many items.
    _where = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 3, NSWidth(b) - 140, 16)];
    [_where setEditable:NO];
    [_where setBordered:NO];
    [_where setDrawsBackground:NO];
    [_where setFont:[NSFont systemFontOfSize:11.0]];
    [_where setAutoresizingMask:NSViewMaxYMargin | NSViewWidthSizable];
    [[_where cell] setLineBreakMode:NSLineBreakByTruncatingHead];
    [v addSubview:_where];
    _status = [[NSTextField alloc] initWithFrame:NSMakeRect(NSWidth(b) - 126, 3, 118, 16)];
    [_status setEditable:NO];
    [_status setBordered:NO];
    [_status setDrawsBackground:NO];
    [_status setAlignment:NSRightTextAlignment];
    [_status setTextColor:[NSColor grayColor]];
    [_status setFont:[NSFont systemFontOfSize:11.0]];
    [_status setAutoresizingMask:NSViewMaxYMargin | NSViewMinXMargin];
    [v addSubview:_status];

    [self refresh:nil];
    return self;
}

- (void)dealloc
{
    [_path release];
    [_entries release];
    [_table release];
    [_up release];
    [_where release];
    [_status release];
    [_download release];
    [_upload release];
    [_newFolder release];
    [_delete release];
    [_info release];
    [_refresh release];
    [_folderName release];
    [super dealloc];
}

- (NSString *)tabTitle
{
    return @"Files";
}

- (NSView *)initialFirstResponder
{
    return _table;
}

- (HLFileEntry *)selected
{
    NSInteger row = [_table selectedRow];
    return row >= 0 && row < (NSInteger)[_entries count] ? [_entries objectAtIndex:row] : nil;
}

- (void)setStatus:(NSString *)s
{
    [_status setStringValue:s ? s : @""];
}

- (void)updateButtons
{
    HLClient *c = [self client];
    HLFileEntry *e = [self selected];
    BOOL on = [c state] == HLClientLoggedIn;

    [_up setEnabled:on && [_path count] > 0];
    [_download setEnabled:on && e && ![e isFolder]];
    [_upload setEnabled:on && [c hasAccess:HLAccessUploadFile]];
    [_newFolder setEnabled:on && [c hasAccess:HLAccessCreateFolder]];
    [_delete setEnabled:on && e && [c hasAccess:[e isFolder] ? HLAccessDeleteFolder : HLAccessDeleteFile]];
    [_info setEnabled:on && e];
    [_refresh setEnabled:on];
}

- (void)serverDisconnected
{
    [self setStatus:@"Disconnected."];
    [self updateButtons];
}

// The current folder as a File Path field, or nil at the top.
- (NSData *)pathData
{
    return [HLClient pathDataFromComponents:_path];
}

- (void)addPath:(HLRequest *)r
{
    NSData *p = [self pathData];
    if (p)
        [r addData:p forField:HL_FIELD_FILE_PATH];
}

- (void)showError:(NSString *)title text:(NSString *)text
{
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:title];
    [alert setInformativeText:text ? text : @""];
    [alert beginSheetModalForWindow:[self window] modalDelegate:nil didEndSelector:NULL contextInfo:NULL];
}

#pragma mark Listing

- (IBAction)refresh:(id)sender
{
    HLRequest *r = [HLRequest requestWithType:HL_TRAN_GET_FILE_NAME_LIST];

    [self addPath:r];
    [r setTarget:self action:@selector(listReply:)];
    [r setContext:[[_path copy] autorelease]];
    [[self client] sendRequest:r];
    [_where setStringValue:[_path count] ? [NSString stringWithFormat:@"%@ %C %@", [_session displayName],
                                            (unichar)0x25B8, [_path componentsJoinedByString:
                                            [NSString stringWithFormat:@" %C ", (unichar)0x25B8]]]
                                         : [_session displayName]];
    [self setStatus:[NSString stringWithFormat:@"Loading%C", (unichar)0x2026]];
    [self updateButtons];
}

- (void)listReply:(HLTransaction *)reply
{
    NSUInteger folders = 0;

    if (![[[reply request] context] isEqualToArray:_path])
        return;     // an older folder's answer
    if ([reply failed]) {
        [self setStatus:[reply errorText]];
        return;
    }
    [_entries removeAllObjects];
    for (NSData *d in [reply allDataForField:HL_FIELD_FILE_NAME_WITH_INFO]) {
        hl_file_entry fe;
        HLFileEntry *e;
        if (hl_parse_file_entry((const uint8_t *)[d bytes], [d length], &fe) != 0)
            continue;
        e = [[[HLFileEntry alloc] init] autorelease];
        e->name = [[HLClient exactStringFromHotlineData:[NSData dataWithBytes:fe.name length:fe.name_len]] copy];
        e->type = fe.type;
        e->creator = fe.creator;
        e->size = fe.size;
        if ([e isFolder])
            folders++;
        [_entries addObject:e];
    }
    [_table reloadData];
    [_table deselectAll:nil];
    [self setStatus:[NSString stringWithFormat:@"%lu item%@", (unsigned long)[_entries count],
                     [_entries count] == 1 ? @"" : @"s"]];
    [self updateButtons];
}

- (IBAction)goUp:(id)sender
{
    if ([_path count] == 0)
        return;
    [_path removeLastObject];
    [self refresh:nil];
}

- (IBAction)open:(id)sender
{
    HLFileEntry *e = [self selected];

    // A double-click on the header or below the last row has no clicked row.
    if (!e || (sender == _table && [_table clickedRow] < 0))
        return;
    if ([e isFolder]) {
        [_path addObject:e->name];
        [self refresh:nil];
    } else {
        [self download:nil];
    }
}

#pragma mark Transfers

- (NSString *)downloadPathFor:(NSString *)name
{
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDesktopDirectory, NSUserDomainMask, YES);
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = local_name(name), *ext = [base pathExtension], *stem = [base stringByDeletingPathExtension];
    NSString *path;
    int n = 2;

    if (![fm fileExistsAtPath:dir] && ![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL])
        dir = [dirs count] ? [dirs objectAtIndex:0] : NSHomeDirectory();
    path = [dir stringByAppendingPathComponent:base];
    while ([fm fileExistsAtPath:path]) {
        NSString *alt = [NSString stringWithFormat:@"%@ %d", stem, n++];
        if ([ext length])
            alt = [alt stringByAppendingPathExtension:ext];
        path = [dir stringByAppendingPathComponent:alt];
    }
    // Claim the name now, so two downloads of the same file don't collide.
    [fm createFileAtPath:path contents:[NSData data] attributes:nil];
    return path;
}

- (IBAction)download:(id)sender
{
    HLFileEntry *e = [self selected];
    HLTransfer *t;
    HLRequest *r;

    if (!e)
        return;
    if ([e isFolder]) {
        [self showError:@"Folder downloads aren't supported yet."
                   text:@"Open the folder and download its files one at a time."];
        return;
    }
    t = [[[HLTransfer alloc] initDownloadOf:e->name server:[_session displayName]
                                     toPath:[self downloadPathFor:e->name]] autorelease];
    r = [HLRequest requestWithType:HL_TRAN_DOWNLOAD_FILE];
    [r addString:e->name forField:HL_FIELD_FILE_NAME];
    [self addPath:r];
    [r setTarget:self action:@selector(transferReply:)];
    [r setContext:t];
    if ([[self client] sendRequest:r])
        [[HLTransfersController sharedController] addTransfer:t];
}

- (void)transferReply:(HLTransaction *)reply
{
    HLTransfer *t = [[reply request] context];
    unsigned ref = [reply intForField:HL_FIELD_REF_NUM defaultValue:0];

    if ([reply failed] || ref == 0) {
        [t failWithMessage:[reply failed] ? [reply errorText] : @"The server sent no transfer number."];
        if (![t isUpload])
            [[NSFileManager defaultManager] removeItemAtPath:[t localPath] error:NULL];
        return;
    }
    [t startWithHost:[_session host] port:(unsigned short)([_session port] + 1) ref:ref
                size:[reply int64ForField:HL_FIELD_TRANSFER_SIZE defaultValue:0]];
    if ([t isUpload])
        [self performSelector:@selector(refreshIfShowing:) withObject:[[_path copy] autorelease] afterDelay:1.0];
}

- (void)refreshIfShowing:(NSArray *)path
{
    if ([path isEqualToArray:_path])
        [self refresh:nil];
}

- (void)uploadFiles:(NSArray *)files toPath:(NSArray *)path
{
    for (NSString *file in files) {
        HLTransfer *t = [[[HLTransfer alloc] initUploadOf:file as:server_name([file lastPathComponent])
                                                   server:[_session displayName]] autorelease];
        HLRequest *r;
        NSData *p = [HLClient pathDataFromComponents:path];

        if (!t) {
            [self showError:@"That file can't be uploaded."
                       text:[NSString stringWithFormat:@"%@ isn't a readable file under 4 GB.", [file lastPathComponent]]];
            continue;
        }
        r = [HLRequest requestWithType:HL_TRAN_UPLOAD_FILE];
        [r addString:[t name] forField:HL_FIELD_FILE_NAME];
        if (p)
            [r addData:p forField:HL_FIELD_FILE_PATH];
        [r addInt:(unsigned)[t uploadSize] forField:HL_FIELD_TRANSFER_SIZE];
        [r setTarget:self action:@selector(transferReply:)];
        [r setContext:t];
        if ([[self client] sendRequest:r])
            [[HLTransfersController sharedController] addTransfer:t];
    }
}

- (void)uploadFiles:(NSArray *)files
{
    [self uploadFiles:files toPath:_path];
}

- (void)uploadPanelEnded:(NSOpenPanel *)panel returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    NSArray *path = [(id)ctx autorelease];

    if (code == NSOKButton)
        [self uploadFiles:[panel filenames] toPath:path];
}

- (IBAction)upload:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setCanChooseDirectories:NO];
    [panel setAllowsMultipleSelection:YES];
    [panel setPrompt:@"Upload"];
    [panel beginSheetForDirectory:nil file:nil types:nil modalForWindow:[self window] modalDelegate:self
                   didEndSelector:@selector(uploadPanelEnded:returnCode:contextInfo:)
                      contextInfo:[_path copy]];
}

#pragma mark Folders, deleting, info

- (void)newFolderEnded:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    NSString *name = [[_folderName stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    HLRequest *r;

    if (code != NSAlertFirstButtonReturn || ![name length])
        return;
    r = [HLRequest requestWithType:HL_TRAN_NEW_FOLDER];
    [r addString:name forField:HL_FIELD_FILE_NAME];
    [self addPath:r];
    [r setTarget:self action:@selector(changeReply:)];
    [[self client] sendRequest:r];
}

- (IBAction)newFolder:(id)sender
{
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];

    if (!_folderName)
        _folderName = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 22)];
    [_folderName setStringValue:@"untitled folder"];
    [alert setMessageText:@"New Folder"];
    [alert setInformativeText:@"Name the new folder:"];
    [alert setAccessoryView:_folderName];
    [alert addButtonWithTitle:@"Create"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(newFolderEnded:returnCode:contextInfo:) contextInfo:NULL];
    [[alert window] makeFirstResponder:_folderName];
}

- (void)changeReply:(HLTransaction *)reply
{
    if ([reply failed])
        [self showError:@"The server refused." text:[reply errorText]];
    [self refresh:nil];
}

- (void)deleteConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    HLFileEntry *e = [(id)ctx autorelease];
    HLRequest *r;

    if (code != NSAlertFirstButtonReturn)
        return;
    r = [HLRequest requestWithType:HL_TRAN_DELETE_FILE];
    [r addString:e->name forField:HL_FIELD_FILE_NAME];
    [self addPath:r];
    [r setTarget:self action:@selector(changeReply:)];
    [[self client] sendRequest:r];
}

- (IBAction)deleteItem:(id)sender
{
    HLFileEntry *e = [self selected];
    NSAlert *alert;

    if (!e)
        return;
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:[NSString stringWithFormat:@"Delete %C%@%C from the server?",
                           (unichar)0x201C, e->name, (unichar)0x201D]];
    [alert setInformativeText:[e isFolder] ? @"Everything in the folder is deleted too. This can't be undone."
                                           : @"This can't be undone."];
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(deleteConfirmed:returnCode:contextInfo:) contextInfo:[e retain]];
}

- (IBAction)getInfo:(id)sender
{
    HLFileEntry *e = [self selected];
    HLRequest *r;

    if (!e)
        return;
    r = [HLRequest requestWithType:HL_TRAN_GET_FILE_INFO];
    [r addString:e->name forField:HL_FIELD_FILE_NAME];
    [self addPath:r];
    [r setTarget:self action:@selector(infoReply:)];
    [r setContext:e];
    [[self client] sendRequest:r];
}

- (NSString *)dateField:(HLTransaction *)reply field:(unsigned)fid
{
    NSData *d = [reply dataForField:fid];
    NSDateFormatter *f;
    int64_t t;

    if ([d length] != 8 || (t = hl_date_to_unix((const uint8_t *)[d bytes])) == 0)
        return @"-";
    f = [[[NSDateFormatter alloc] init] autorelease];
    [f setFormatterBehavior:NSDateFormatterBehavior10_4];
    [f setDateStyle:NSDateFormatterMediumStyle];
    [f setTimeStyle:NSDateFormatterShortStyle];
    [f setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)t]];
}

- (void)infoReply:(HLTransaction *)reply
{
    HLFileEntry *e = [[reply request] context];
    NSMutableString *s = [NSMutableString string];
    NSString *comment, *name;

    if ([reply failed]) {
        [self showError:@"No info." text:[reply errorText]];
        return;
    }
    name = [reply stringForField:HL_FIELD_FILE_NAME];
    if (![name length])
        name = e->name;
    [s appendFormat:@"Name:     %@\n", name];
    if ([e isFolder])
        [s appendFormat:@"Kind:     Folder (%llu items)\n", e->size];
    else
        [s appendFormat:@"Kind:     %@ (type %@, creator %@)\n", [reply stringForField:HL_FIELD_FILE_TYPE_STRING],
         fourcc(e->type), fourcc(e->creator)];
    if (![e isFolder])
        [s appendFormat:@"Size:     %@\n",
         HLFormatBytes([reply int64ForField:HL_FIELD_FILE_SIZE defaultValue:e->size])];
    [s appendFormat:@"Created:  %@\n", [self dateField:reply field:HL_FIELD_FILE_CREATE_DATE]];
    [s appendFormat:@"Modified: %@\n", [self dateField:reply field:HL_FIELD_FILE_MODIFY_DATE]];
    comment = [reply stringForField:HL_FIELD_FILE_COMMENT];
    if ([comment length])
        [s appendFormat:@"\n%@\n", comment];
    [_session showInfoTitled:[NSString stringWithFormat:@"Info: %@", name] text:s];
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[_entries count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
    HLFileEntry *e;
    NSString *ident = [col identifier];

    if (row < 0 || row >= (NSInteger)[_entries count])
        return nil;
    e = [_entries objectAtIndex:row];
    if ([ident isEqualToString:@"icon"]) {
        NSWorkspace *ws = [NSWorkspace sharedWorkspace];
        NSImage *img = [e isFolder] ? [ws iconForFileType:NSFileTypeForHFSTypeCode('fldr')]
                     : ([[e->name pathExtension] length] ? [ws iconForFileType:[e->name pathExtension]]
                                                          : [ws iconForFileType:NSFileTypeForHFSTypeCode(e->type)]);
        [img setSize:NSMakeSize(16, 16)];
        return img;
    }
    if ([ident isEqualToString:@"name"])
        return e->name;
    if ([ident isEqualToString:@"size"])
        return [e isFolder] ? [NSString stringWithFormat:@"%llu item%@", e->size, e->size == 1 ? @"" : @"s"]
                            : HLFormatBytes(e->size);
    if ([e isFolder])
        return @"Folder";
    return [NSString stringWithFormat:@"%@ / %@", fourcc(e->type), fourcc(e->creator)];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    [self updateButtons];
}

@end
