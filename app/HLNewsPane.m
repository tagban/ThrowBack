//
//  HLNewsPane.m - Threaded news and the message board.
//

#import "HLNewsPane.h"
#import "HLSession.h"
#import "HLClient.h"
#import "HLTranscriptView.h"
#include "hlproto.h"
#include "hlformat.h"

#pragma mark - Model

@interface HLNewsNode : NSObject {
@public
    NSString *name;
    unsigned type;              // HL_NEWS_BUNDLE or HL_NEWS_CATEGORY
    unsigned count;
    NSArray *path;              // names from the top, including this one
    NSMutableArray *children;   // bundles: nil until loaded
    BOOL loading;
}
@end

@interface HLNewsNode ()
- (void)dealloc;
@end

@implementation HLNewsNode
- (void)dealloc
{
    [name release];
    [path release];
    [children release];
    [super dealloc];
}
@end

@interface HLNewsArticle : NSObject {
@public
    unsigned artID;
    unsigned parentID;
    NSString *title;
    NSString *poster;
    NSDate *date;
    unsigned size;
    NSMutableArray *children;
}
@end

@interface HLNewsArticle ()
- (void)dealloc;
@end

@implementation HLNewsArticle
- (void)dealloc
{
    [title release];
    [poster release];
    [date release];
    [children release];
    [super dealloc];
}
@end

static NSString *mac_string(const uint8_t *p, size_t n)
{
    return [HLClient stringFromHotlineData:[NSData dataWithBytes:p length:n]];
}

// Category and bundle names go back to the server in paths, so they keep their bytes.
static NSString *exact_string(const uint8_t *p, size_t n)
{
    return [HLClient exactStringFromHotlineData:[NSData dataWithBytes:p length:n]];
}

static NSDate *news_date(const uint8_t d[8])
{
    int64_t t = hl_date_to_unix(d);
    return t ? [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)t] : nil;
}

#define BOTTOM_BAR 44.0

@interface HLNewsPane ()
- (NSView *)threadedView:(NSRect)frame;
- (void)dealloc;
- (void)paneWillClose;
- (BOOL)onBoard;
- (HLNewsArticle *)selectedArticle;
- (void)updateButtons;
- (void)setStatus:(NSString *)text;
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item;
- (void)loadBoard;
- (void)boardReply:(HLTransaction *)reply;
- (void)loadCategories:(HLNewsNode *)node;
- (void)categoriesReply:(HLTransaction *)reply;
- (void)loadArticles:(HLNewsNode *)cat;
- (void)articlesReply:(HLTransaction *)reply;
- (void)loadArticle:(HLNewsArticle *)art;
- (void)articleReply:(HLTransaction *)reply;
- (NSArray *)childrenOf:(id)item inOutline:(NSOutlineView *)ov;
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item;
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)index ofItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item;
- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)col byItem:(id)item;
- (void)outlineViewItemWillExpand:(NSNotification *)note;
- (void)outlineViewSelectionDidChange:(NSNotification *)note;
- (IBAction)refresh:(id)sender;
- (void)openComposeTitled:(NSString *)title subject:(NSString *)subject board:(BOOL)board parent:(unsigned)parent;
- (IBAction)composeDone:(id)sender;
- (void)composeEnded:(NSWindow *)sheet returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (void)postReply:(HLTransaction *)reply;
- (IBAction)newPost:(id)sender;
- (IBAction)reply:(id)sender;
- (void)deleteConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx;
- (IBAction)deleteArticle:(id)sender;
@end

@implementation HLNewsPane

#pragma mark Building the window

static NSButton *bar_button(NSView *parent, NSRect frame, NSString *title, id target, SEL action)
{
    NSButton *b = [[[NSButton alloc] initWithFrame:frame] autorelease];
    [b setBezelStyle:NSRoundedBezelStyle];
    [b setTitle:title];
    [b setTarget:target];
    [b setAction:action];
    [b setAutoresizingMask:NSViewMaxYMargin | NSViewMaxXMargin];
    [parent addSubview:b];
    return b;
}

static NSScrollView *scroll_for(NSView *doc, NSRect frame)
{
    NSScrollView *s = [[[NSScrollView alloc] initWithFrame:frame] autorelease];
    [s setHasVerticalScroller:YES];
    [s setBorderType:NSBezelBorder];
    [s setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [s setDocumentView:doc];
    return s;
}

static NSTextView *text_view(NSRect frame)
{
    NSTextView *tv = [[[NSTextView alloc] initWithFrame:frame] autorelease];
    [tv setEditable:NO];
    [tv setRichText:NO];
    [tv setVerticallyResizable:YES];
    [tv setAutoresizingMask:NSViewWidthSizable];
    [[tv textContainer] setWidthTracksTextView:YES];
    [tv setTextContainerInset:NSMakeSize(6, 6)];
    [tv setFont:[HLTranscriptView chatFont]];
    return tv;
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

- (NSView *)threadedView:(NSRect)frame
{
    NSSplitView *outer = [[[NSSplitView alloc] initWithFrame:frame] autorelease];
    NSSplitView *right;
    NSTableColumn *c;
    NSRect r;

    [outer setVertical:YES];
    [outer setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];

    _cats = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 200, NSHeight(frame))];
    c = column(@"name", @"Categories", 190);
    [_cats addTableColumn:c];
    [_cats setOutlineTableColumn:c];
    [_cats setDataSource:(id)self];
    [_cats setDelegate:(id)self];
    [outer addSubview:scroll_for(_cats, NSMakeRect(0, 0, 210, NSHeight(frame)))];

    r = NSMakeRect(0, 0, NSWidth(frame) - 220, NSHeight(frame));
    right = [[[NSSplitView alloc] initWithFrame:r] autorelease];
    [right setVertical:NO];
    [right setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _arts = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(r), 180)];
    c = column(@"title", @"Subject", 260);
    [_arts addTableColumn:c];
    [_arts setOutlineTableColumn:c];
    [_arts addTableColumn:column(@"poster", @"From", 110)];
    [_arts addTableColumn:column(@"date", @"Date", 130)];
    [_arts setDataSource:(id)self];
    [_arts setDelegate:(id)self];
    [right addSubview:scroll_for(_arts, NSMakeRect(0, 0, NSWidth(r), 180))];
    _article = [text_view(NSMakeRect(0, 0, NSWidth(r), 200)) retain];
    [right addSubview:scroll_for(_article, NSMakeRect(0, 0, NSWidth(r), NSHeight(r) - 189))];
    [outer addSubview:right];
    [outer adjustSubviews];
    {
        // adjustSubviews splits evenly; give the categories their 210 points.
        NSView *a = [[outer subviews] objectAtIndex:0], *b = [[outer subviews] objectAtIndex:1];
        [a setFrame:NSMakeRect(0, 0, 210, NSHeight(frame))];
        [b setFrame:NSMakeRect(210 + [outer dividerThickness], 0,
                               NSWidth(frame) - 210 - [outer dividerThickness], NSHeight(frame))];
        a = [[right subviews] objectAtIndex:0];
        b = [[right subviews] objectAtIndex:1];
        [a setFrame:NSMakeRect(0, 0, NSWidth([b frame]), 180)];
        [b setFrame:NSMakeRect(0, 180 + [right dividerThickness], NSWidth([a frame]),
                               NSHeight(frame) - 180 - [right dividerThickness])];
    }
    return outer;
}

- (id)initWithSession:(HLSession *)session
{
    NSView *v;
    NSRect inner, b;
    NSTabViewItem *item;
    HLClient *client = [session client];

    if (!(self = [super initWithSession:session]))
        return nil;
    v = _view;
    b = [v bounds];
    _rootCats = [[NSMutableArray alloc] init];
    _threads = [[NSMutableArray alloc] init];
    _dates = [[NSDateFormatter alloc] init];
    [_dates setFormatterBehavior:NSDateFormatterBehavior10_4];
    [_dates setDateStyle:NSDateFormatterShortStyle];
    [_dates setTimeStyle:NSDateFormatterShortStyle];
    [_dates setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];     // server wall-clock time

    _tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(8, BOTTOM_BAR, NSWidth(b) - 16, NSHeight(b) - BOTTOM_BAR - 4)];
    [_tabs setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [_tabs setDelegate:(id)self];
    [v addSubview:_tabs];
    inner = [_tabs contentRect];
    inner.origin = NSZeroPoint;

    if ([client serverVersion] >= 150) {
        item = [[[NSTabViewItem alloc] initWithIdentifier:@"threaded"] autorelease];
        [item setLabel:@"Threaded News"];
        [item setView:[self threadedView:inner]];
        [_tabs addTabViewItem:item];
    }
    item = [[[NSTabViewItem alloc] initWithIdentifier:@"board"] autorelease];
    [item setLabel:@"Message Board"];
    _board = [text_view(inner) retain];
    [item setView:scroll_for(_board, inner)];
    [_tabs addTabViewItem:item];

    _post = [bar_button(v, NSMakeRect(10, 6, 100, 32), @"New Post", self, @selector(newPost:)) retain];
    _reply = [bar_button(v, NSMakeRect(110, 6, 90, 32), @"Reply", self, @selector(reply:)) retain];
    _delete = [bar_button(v, NSMakeRect(200, 6, 90, 32), @"Delete", self, @selector(deleteArticle:)) retain];
    _refresh = [bar_button(v, NSMakeRect(290, 6, 96, 32), @"Refresh", self, @selector(refresh:)) retain];
    _status = [[NSTextField alloc] initWithFrame:NSMakeRect(396, 14, NSWidth(b) - 404, 17)];
    [_status setEditable:NO];
    [_status setBordered:NO];
    [_status setDrawsBackground:NO];
    [_status setTextColor:[NSColor grayColor]];
    [_status setAlignment:NSRightTextAlignment];
    [_status setAutoresizingMask:NSViewMaxYMargin | NSViewWidthSizable];
    [v addSubview:_status];

    [self loadCategories:nil];
    [self loadBoard];
    [self updateButtons];
    return self;
}

- (void)dealloc
{
    [_tabs release];
    [_board release];
    [_cats release];
    [_arts release];
    [_article release];
    [_rootCats release];
    [_currentCat release];
    [_threads release];
    [_post release];
    [_reply release];
    [_delete release];
    [_refresh release];
    [_status release];
    [_dates release];
    [_compose release];
    [_composeTitle release];
    [_composeText release];
    [super dealloc];
}

- (NSString *)tabTitle
{
    return @"News";
}

- (void)paneWillClose
{
    [super paneWillClose];
    if ([_compose isVisible])
        [NSApp endSheet:_compose returnCode:0];
}

- (BOOL)onBoard
{
    return [[[_tabs selectedTabViewItem] identifier] isEqualToString:@"board"];
}

- (HLNewsArticle *)selectedArticle
{
    NSInteger row = [_arts selectedRow];
    return row >= 0 ? [_arts itemAtRow:row] : nil;
}

- (void)updateButtons
{
    HLClient *c = [self client];
    BOOL on = [c state] == HLClientLoggedIn;
    BOOL board = [self onBoard];

    [_post setEnabled:on && [c hasAccess:HLAccessNewsPostArticle] && (board || _currentCat)];
    [_reply setEnabled:on && !board && [self selectedArticle] && [c hasAccess:HLAccessNewsPostArticle]];
    [_delete setEnabled:on && !board && [self selectedArticle] && [c hasAccess:HLAccessNewsDeleteArticle]];
    [_refresh setEnabled:on];
}

- (void)setStatus:(NSString *)text
{
    [_status setStringValue:text ? text : @""];
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item
{
    [self updateButtons];
}

- (void)serverDisconnected
{
    [self setStatus:@"Disconnected."];
    [self updateButtons];
}

#pragma mark Message board

- (void)loadBoard
{
    HLRequest *r = [HLRequest requestWithType:HL_TRAN_GET_MSGS];
    [r setTarget:self action:@selector(boardReply:)];
    [[self client] sendRequest:r];
}

- (void)boardReply:(HLTransaction *)reply
{
    if ([reply failed]) {
        [_board setString:[reply errorText]];
        return;
    }
    [_board setString:[reply stringForField:HL_FIELD_DATA]];
}

- (void)messageBoardPost:(NSString *)text
{
    // Newest first, as the server keeps the board.
    NSString *sep = [text hasSuffix:@"\n"] ? @"" : @"\n";
    [_board replaceCharactersInRange:NSMakeRange(0, 0)
                          withString:[NSString stringWithFormat:@"%@%@", text, sep]];
}

#pragma mark Categories

- (void)loadCategories:(HLNewsNode *)node
{
    HLRequest *r = [HLRequest requestWithType:HL_TRAN_GET_NEWS_CAT_NAME_LIST];
    NSData *path = node ? [HLClient pathDataFromComponents:node->path] : nil;

    if ([[self client] serverVersion] < 150)
        return;
    if (path)
        [r addData:path forField:HL_FIELD_NEWS_PATH];
    if (node)
        node->loading = YES;
    [r setTarget:self action:@selector(categoriesReply:)];
    [r setContext:node];
    [[self client] sendRequest:r];
    [self setStatus:[NSString stringWithFormat:@"Loading%C", (unichar)0x2026]];
}

- (void)categoriesReply:(HLTransaction *)reply
{
    HLNewsNode *parent = [[reply request] context];
    NSMutableArray *list = [NSMutableArray array];
    NSArray *base = parent ? parent->path : [NSArray array];

    [self setStatus:nil];
    if (parent)
        parent->loading = NO;
    if ([reply failed]) {
        [self setStatus:[reply errorText]];
        return;
    }
    for (NSData *d in [reply allDataForField:HL_FIELD_NEWS_CAT_LIST_DATA15]) {
        hl_news_cat c;
        HLNewsNode *n;
        if (hl_parse_news_cat((const uint8_t *)[d bytes], [d length], &c) != 0)
            continue;
        n = [[[HLNewsNode alloc] init] autorelease];
        n->name = [exact_string(c.name, c.name_len) copy];
        n->type = c.type == HL_NEWS_BUNDLE ? HL_NEWS_BUNDLE : HL_NEWS_CATEGORY;
        n->count = c.count;
        n->path = [[base arrayByAddingObject:n->name] retain];
        [list addObject:n];
    }
    // 1.5-era servers: one type byte (1 folder, 10 category), then the name.
    for (NSData *d in [reply allDataForField:HL_FIELD_NEWS_CAT_LIST_DATA]) {
        const uint8_t *p = (const uint8_t *)[d bytes];
        HLNewsNode *n;
        if ([d length] < 2)
            continue;
        n = [[[HLNewsNode alloc] init] autorelease];
        n->name = [exact_string(p + 1, [d length] - 1) copy];
        n->type = p[0] == 1 ? HL_NEWS_BUNDLE : HL_NEWS_CATEGORY;
        n->path = [[base arrayByAddingObject:n->name] retain];
        [list addObject:n];
    }
    if (parent) {
        [parent->children release];
        parent->children = [list retain];
        [_cats reloadItem:parent reloadChildren:YES];
    } else {
        [_rootCats setArray:list];
        [_cats reloadData];
    }
}

#pragma mark Articles

- (void)loadArticles:(HLNewsNode *)cat
{
    HLRequest *r = [HLRequest requestWithType:HL_TRAN_GET_NEWS_ART_NAME_LIST];

    [cat retain];
    [_currentCat release];
    _currentCat = cat;
    [_threads removeAllObjects];
    [_arts reloadData];
    [_article setString:@""];
    if (!cat)
        return;
    [r addData:[HLClient pathDataFromComponents:cat->path] forField:HL_FIELD_NEWS_PATH];
    [r setTarget:self action:@selector(articlesReply:)];
    [r setContext:cat];
    [[self client] sendRequest:r];
    [self setStatus:[NSString stringWithFormat:@"Loading%C", (unichar)0x2026]];
}

- (void)articlesReply:(HLTransaction *)reply
{
    HLNewsNode *cat = [[reply request] context];
    NSData *d = [reply dataForField:HL_FIELD_NEWS_ART_LIST_DATA];
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    NSMutableArray *all = [NSMutableArray array];
    hl_news_list list;
    hl_news_art a;
    const uint8_t *p;
    size_t left;

    if (cat != _currentCat)
        return;     // the user moved on
    [self setStatus:nil];
    if ([reply failed]) {
        [self setStatus:[reply errorText]];
        return;
    }
    [_threads removeAllObjects];
    if (d && hl_parse_news_list((const uint8_t *)[d bytes], [d length], &list) == 0) {
        p = list.arts;
        left = list.arts_len;
        while (hl_next_news_art(&p, &left, &a) == 0) {
            HLNewsArticle *art = [[[HLNewsArticle alloc] init] autorelease];
            art->artID = a.id;
            art->parentID = a.parent;
            art->title = [mac_string(a.title, a.title_len) copy];
            art->poster = [mac_string(a.poster, a.poster_len) copy];
            art->date = [news_date(a.date) retain];
            art->size = a.size;
            [all addObject:art];
            [byID setObject:art forKey:[NSNumber numberWithUnsignedInt:a.id]];
        }
    }
    // Thread them: replies under their parent, the rest at the top.
    for (HLNewsArticle *art in all) {
        HLNewsArticle *parent = art->parentID ? [byID objectForKey:[NSNumber numberWithUnsignedInt:art->parentID]] : nil;
        if (parent && parent != art) {
            if (!parent->children)
                parent->children = [[NSMutableArray alloc] init];
            [parent->children addObject:art];
        } else {
            [_threads addObject:art];
        }
    }
    [_arts reloadData];
    for (HLNewsArticle *art in _threads)
        [_arts expandItem:art expandChildren:YES];
    [self setStatus:[NSString stringWithFormat:@"%lu article%@", (unsigned long)[all count],
                     [all count] == 1 ? @"" : @"s"]];
    [self updateButtons];
}

- (void)loadArticle:(HLNewsArticle *)art
{
    HLRequest *r = [HLRequest requestWithType:HL_TRAN_GET_NEWS_ART_DATA];

    if (!art || !_currentCat)
        return;
    [r addData:[HLClient pathDataFromComponents:_currentCat->path] forField:HL_FIELD_NEWS_PATH];
    [r addInt:art->artID forField:HL_FIELD_NEWS_ART_ID];
    [r addString:@"text/plain" forField:HL_FIELD_NEWS_ART_DATA_FLAVOR];
    [r setTarget:self action:@selector(articleReply:)];
    [r setContext:art];
    [[self client] sendRequest:r];
}

- (void)articleReply:(HLTransaction *)reply
{
    HLNewsArticle *art = [[reply request] context];
    NSData *dateData = [reply dataForField:HL_FIELD_NEWS_ART_DATE];
    NSDate *date = [dateData length] == 8 ? news_date((const uint8_t *)[dateData bytes]) : art->date;
    NSString *text;

    if (art != [self selectedArticle])
        return;
    if ([reply failed]) {
        [_article setString:[reply errorText]];
        return;
    }
    text = [NSString stringWithFormat:@"%@\nFrom: %@%@\n\n%@",
            [reply stringForField:HL_FIELD_NEWS_ART_TITLE],
            [reply stringForField:HL_FIELD_NEWS_ART_POSTER],
            date ? [NSString stringWithFormat:@"   %@", [_dates stringFromDate:date]] : @"",
            [reply stringForField:HL_FIELD_NEWS_ART_DATA]];
    [_article setString:text];
}

#pragma mark Outline views

- (NSArray *)childrenOf:(id)item inOutline:(NSOutlineView *)ov
{
    if (ov == _cats) {
        HLNewsNode *n = item;
        return n ? n->children : _rootCats;
    } else {
        HLNewsArticle *a = item;
        return a ? a->children : _threads;
    }
}

- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item
{
    return (NSInteger)[[self childrenOf:item inOutline:ov] count];
}

- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)index ofItem:(id)item
{
    return [[self childrenOf:item inOutline:ov] objectAtIndex:index];
}

- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item
{
    if (ov == _cats)
        return ((HLNewsNode *)item)->type == HL_NEWS_BUNDLE;
    return [((HLNewsArticle *)item)->children count] > 0;
}

- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)col byItem:(id)item
{
    NSString *ident = [col identifier];

    if (ov == _cats) {
        HLNewsNode *n = item;
        if (n->type == HL_NEWS_CATEGORY && n->count)
            return [NSString stringWithFormat:@"%@ (%u)", n->name, n->count];
        return n->name;
    } else {
        HLNewsArticle *a = item;
        if ([ident isEqualToString:@"poster"])
            return a->poster;
        if ([ident isEqualToString:@"date"])
            return a->date ? [_dates stringFromDate:a->date] : @"";
        return a->title;
    }
}

- (void)outlineViewItemWillExpand:(NSNotification *)note
{
    HLNewsNode *n;

    if ([note object] != _cats)
        return;
    n = [[note userInfo] objectForKey:@"NSObject"];
    if (n->type == HL_NEWS_BUNDLE && !n->children && !n->loading)
        [self loadCategories:n];
}

- (void)outlineViewSelectionDidChange:(NSNotification *)note
{
    if ([note object] == _cats) {
        NSInteger row = [_cats selectedRow];
        HLNewsNode *n = row >= 0 ? [_cats itemAtRow:row] : nil;
        if (n && n->type == HL_NEWS_CATEGORY && n != _currentCat)
            [self loadArticles:n];
    } else {
        [_article setString:@""];
        [self loadArticle:[self selectedArticle]];
    }
    [self updateButtons];
}

#pragma mark Actions

- (IBAction)refresh:(id)sender
{
    if ([self onBoard]) {
        [self loadBoard];
    } else if (_currentCat) {
        HLNewsNode *cat = [[_currentCat retain] autorelease];
        [self loadArticles:cat];
    } else {
        [self loadCategories:nil];
    }
}

- (void)openComposeTitled:(NSString *)title subject:(NSString *)subject board:(BOOL)board parent:(unsigned)parent
{
    NSView *v;
    NSScrollView *scroll;
    NSButton *b;
    NSTextField *l;

    if (!_compose) {
        _compose = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 480, 340)
                                               styleMask:NSTitledWindowMask | NSResizableWindowMask
                                                 backing:NSBackingStoreBuffered defer:YES];
        [_compose setReleasedWhenClosed:NO];
        v = [_compose contentView];
        l = [[[NSTextField alloc] initWithFrame:NSMakeRect(16, 302, 60, 17)] autorelease];
        [l setStringValue:@"Subject:"];
        [l setEditable:NO];
        [l setBordered:NO];
        [l setDrawsBackground:NO];
        [l setAutoresizingMask:NSViewMinYMargin];
        [l setTag:1];
        [v addSubview:l];
        _composeTitle = [[NSTextField alloc] initWithFrame:NSMakeRect(80, 300, 384, 22)];
        [_composeTitle setAutoresizingMask:NSViewMinYMargin | NSViewWidthSizable];
        [v addSubview:_composeTitle];
        _composeText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 446, 240)];
        [_composeText setRichText:NO];
        [_composeText setFont:[HLTranscriptView chatFont]];
        [_composeText setVerticallyResizable:YES];
        [_composeText setAutoresizingMask:NSViewWidthSizable];
        [[_composeText textContainer] setWidthTracksTextView:YES];
        scroll = scroll_for(_composeText, NSMakeRect(16, 52, 448, 238));
        [v addSubview:scroll];
        b = [[[NSButton alloc] initWithFrame:NSMakeRect(370, 10, 96, 32)] autorelease];
        [b setBezelStyle:NSRoundedBezelStyle];
        [b setTitle:@"Post"];
        [b setTarget:self];
        [b setAction:@selector(composeDone:)];
        [b setTag:1];
        [b setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
        [v addSubview:b];
        b = [[[NSButton alloc] initWithFrame:NSMakeRect(274, 10, 96, 32)] autorelease];
        [b setBezelStyle:NSRoundedBezelStyle];
        [b setTitle:@"Cancel"];
        [b setKeyEquivalent:@"\033"];
        [b setTarget:self];
        [b setAction:@selector(composeDone:)];
        [b setTag:0];
        [b setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
        [v addSubview:b];
    }
    v = [_compose contentView];
    [[v viewWithTag:1] setHidden:board];
    [_composeTitle setHidden:board];
    [_composeTitle setStringValue:subject ? subject : @""];
    [_composeText setString:@""];
    [_compose setTitle:title];
    _composeBoard = board;
    _composeParent = parent;
    [_compose setInitialFirstResponder:board || [subject length] ? (NSView *)_composeText : (NSView *)_composeTitle];
    [NSApp beginSheet:_compose modalForWindow:[self window] modalDelegate:self
       didEndSelector:@selector(composeEnded:returnCode:contextInfo:) contextInfo:NULL];
    [_compose makeFirstResponder:[_compose initialFirstResponder]];
}

- (IBAction)composeDone:(id)sender
{
    if ([sender tag] == 1 && [[_composeText string] length] == 0) {
        NSBeep();               // nothing to post yet
        [_compose makeFirstResponder:_composeText];
        return;
    }
    [NSApp endSheet:_compose returnCode:[sender tag]];
}

- (void)composeEnded:(NSWindow *)sheet returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    NSString *text = [[[_composeText string] copy] autorelease];
    HLRequest *r;

    [sheet orderOut:self];
    if (code != 1 || [text length] == 0)
        return;
    if (_composeBoard) {
        r = [HLRequest requestWithType:HL_TRAN_OLD_POST_NEWS];
        [r addString:text forField:HL_FIELD_DATA];
        [r setTarget:self action:@selector(postReply:)];
        [[self client] sendRequest:r];
        return;
    }
    if (!_currentCat)
        return;
    r = [HLRequest requestWithType:HL_TRAN_POST_NEWS_ART];
    [r addData:[HLClient pathDataFromComponents:_currentCat->path] forField:HL_FIELD_NEWS_PATH];
    [r addInt:_composeParent forField:HL_FIELD_NEWS_ART_ID];
    [r addString:[_composeTitle stringValue] forField:HL_FIELD_NEWS_ART_TITLE];
    [r addInt:0 forField:HL_FIELD_NEWS_ART_FLAGS];
    [r addString:@"text/plain" forField:HL_FIELD_NEWS_ART_DATA_FLAVOR];
    [r addString:text forField:HL_FIELD_NEWS_ART_DATA];
    [r setTarget:self action:@selector(postReply:)];
    [[self client] sendRequest:r];
}

- (void)postReply:(HLTransaction *)reply
{
    if ([reply failed]) {
        NSAlert *alert = [[[NSAlert alloc] init] autorelease];
        [alert setMessageText:@"The post was not accepted."];
        [alert setInformativeText:[reply errorText]];
        [alert beginSheetModalForWindow:[self window] modalDelegate:nil didEndSelector:NULL contextInfo:NULL];
        return;
    }
    if ([reply type] == HL_TRAN_OLD_POST_NEWS)
        [self loadBoard];
    else
        [self refresh:nil];     // a new article, a reply, or a deletion
}

- (IBAction)newPost:(id)sender
{
    if ([self onBoard])
        [self openComposeTitled:@"Post to the Message Board" subject:nil board:YES parent:0];
    else if (_currentCat)
        [self openComposeTitled:[NSString stringWithFormat:@"New Post in %@", _currentCat->name]
                        subject:nil board:NO parent:0];
}

- (IBAction)reply:(id)sender
{
    HLNewsArticle *a = [self selectedArticle];
    NSString *subject;

    if (!a)
        return;
    subject = [a->title hasPrefix:@"Re:"] ? a->title : [@"Re: " stringByAppendingString:a->title];
    [self openComposeTitled:[NSString stringWithFormat:@"Reply to %@", a->poster]
                    subject:subject board:NO parent:a->artID];
}

- (void)deleteConfirmed:(NSAlert *)alert returnCode:(NSInteger)code contextInfo:(void *)ctx
{
    HLNewsArticle *a = [(id)ctx autorelease];
    HLRequest *r;

    if (code != NSAlertFirstButtonReturn || !_currentCat)
        return;
    r = [HLRequest requestWithType:HL_TRAN_DEL_NEWS_ART];
    [r addData:[HLClient pathDataFromComponents:_currentCat->path] forField:HL_FIELD_NEWS_PATH];
    [r addInt:a->artID forField:HL_FIELD_NEWS_ART_ID];
    [r addInt:1 forField:HL_FIELD_NEWS_ART_RECURSE_DEL];
    [r setTarget:self action:@selector(postReply:)];
    [[self client] sendRequest:r];
}

- (IBAction)deleteArticle:(id)sender
{
    HLNewsArticle *a = [self selectedArticle];
    NSAlert *alert;

    if (!a)
        return;
    alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:[NSString stringWithFormat:@"Delete %C%@%C?", (unichar)0x201C, a->title, (unichar)0x201D]];
    [alert setInformativeText:@"Replies to it are deleted too. This can't be undone."];
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[self window] modalDelegate:self
                     didEndSelector:@selector(deleteConfirmed:returnCode:contextInfo:)
                        contextInfo:[a retain]];
}

@end
