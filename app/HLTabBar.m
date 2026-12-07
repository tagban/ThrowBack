//
//  HLTabBar.m - A strip of tabs, drawn in code.
//

#import "HLTabBar.h"

#define ADD_WIDTH       28.0
#define CLOSE_SIZE      12.0
#define MAX_TAB_WIDTH   200.0
#define MIN_TAB_WIDTH   70.0

@interface HLTabBar ()
- (CGFloat)tabWidth;
- (NSRect)rectForTab:(NSUInteger)i;
- (NSRect)closeRectForTab:(NSUInteger)i;
- (NSRect)addRect;
- (NSInteger)tabAtPoint:(NSPoint)p;
- (void)drawTab:(NSUInteger)i;
@end

static NSGradient *gradient(CGFloat top, CGFloat bottom)
{
    return [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceWhite:top alpha:1.0]
                                          endingColor:[NSColor colorWithDeviceWhite:bottom alpha:1.0]] autorelease];
}

@implementation HLTabBar

+ (NSDictionary *)itemWithTitle:(NSString *)title closable:(BOOL)closable attention:(BOOL)attention
{
    return [NSDictionary dictionaryWithObjectsAndKeys:title ? title : @"", @"title",
            [NSNumber numberWithBool:closable], @"closable",
            [NSNumber numberWithBool:attention], @"attention", nil];
}

- (id)initWithFrame:(NSRect)frame inner:(BOOL)inner
{
    if (!(self = [super initWithFrame:frame]))
        return nil;
    _inner = inner;
    _items = [[NSArray alloc] init];
    _closeDown = -1;
    return self;
}

- (void)dealloc
{
    [_items release];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (void)setDelegate:(id)delegate
{
    _delegate = delegate;
}

- (void)setShowsAddButton:(BOOL)shows
{
    _showsAddButton = shows;
    [self setNeedsDisplay:YES];
}

- (void)setItems:(NSArray *)items selectedIndex:(NSUInteger)index
{
    [_items release];
    _items = [items copy];
    _selected = index;
    [self setNeedsDisplay:YES];
}

- (NSArray *)items
{
    return _items;
}

- (NSUInteger)selectedIndex
{
    return _selected;
}

- (id)delegate
{
    return _delegate;
}

- (BOOL)selectTabWithTitlePrefix:(NSString *)prefix
{
    NSUInteger i;

    for (i = 0; i < [_items count]; i++)
        if ([[[_items objectAtIndex:i] objectForKey:@"title"] hasPrefix:prefix]) {
            if ([_delegate respondsToSelector:@selector(tabBar:didSelectIndex:)])
                [_delegate tabBar:self didSelectIndex:i];
            return YES;
        }
    return NO;
}

#pragma mark Geometry

- (CGFloat)tabWidth
{
    CGFloat room = NSWidth([self bounds]) - (_showsAddButton ? ADD_WIDTH : 0) - 8;
    CGFloat w;

    if (![_items count])
        return 0;
    w = floor(room / [_items count]);
    if (w > MAX_TAB_WIDTH)
        w = MAX_TAB_WIDTH;
    return w < MIN_TAB_WIDTH ? MIN_TAB_WIDTH : w;
}

- (NSRect)rectForTab:(NSUInteger)i
{
    CGFloat w = [self tabWidth];
    return NSMakeRect(4 + i * w, _inner ? 2 : 3, w, NSHeight([self bounds]) - (_inner ? 2 : 3));
}

- (NSRect)closeRectForTab:(NSUInteger)i
{
    NSRect r = [self rectForTab:i];
    return NSMakeRect(NSMinX(r) + 6, floor(NSMidY(r) - CLOSE_SIZE / 2.0), CLOSE_SIZE, CLOSE_SIZE);
}

- (NSRect)addRect
{
    CGFloat x = 4 + [_items count] * [self tabWidth];
    NSRect b = [self bounds];
    if (x > NSWidth(b) - ADD_WIDTH)
        x = NSWidth(b) - ADD_WIDTH;
    return NSMakeRect(x, _inner ? 2 : 3, ADD_WIDTH, NSHeight(b) - (_inner ? 2 : 3));
}

- (NSInteger)tabAtPoint:(NSPoint)p
{
    NSUInteger i;
    for (i = 0; i < [_items count]; i++)
        if (NSPointInRect(p, [self rectForTab:i]))
            return (NSInteger)i;
    return -1;
}

#pragma mark Drawing

- (void)drawTab:(NSUInteger)i
{
    NSDictionary *item = [_items objectAtIndex:i];
    NSRect r = [self rectForTab:i];
    BOOL sel = i == _selected;
    BOOL closable = [[item objectForKey:@"closable"] boolValue];
    BOOL attention = [[item objectForKey:@"attention"] boolValue];
    NSBezierPath *p = [NSBezierPath bezierPath];
    NSMutableParagraphStyle *para = [[[NSMutableParagraphStyle alloc] init] autorelease];
    NSFont *font = attention ? [NSFont boldSystemFontOfSize:11.0] : [NSFont systemFontOfSize:11.0];
    NSDictionary *attrs;
    NSRect text;
    CGFloat radius = 4.0;

    // A tab: rounded at the top, open at the bottom.
    [p moveToPoint:NSMakePoint(NSMinX(r) + 0.5, NSMaxY(r))];
    [p lineToPoint:NSMakePoint(NSMinX(r) + 0.5, NSMinY(r) + radius)];
    [p appendBezierPathWithArcWithCenter:NSMakePoint(NSMinX(r) + radius + 0.5, NSMinY(r) + radius + 0.5)
                                  radius:radius startAngle:180 endAngle:270];
    [p lineToPoint:NSMakePoint(NSMaxX(r) - radius - 0.5, NSMinY(r) + 0.5)];
    [p appendBezierPathWithArcWithCenter:NSMakePoint(NSMaxX(r) - radius - 0.5, NSMinY(r) + radius + 0.5)
                                  radius:radius startAngle:270 endAngle:360];
    [p lineToPoint:NSMakePoint(NSMaxX(r) - 0.5, NSMaxY(r))];
    if (sel)
        [(_inner ? gradient(1.0, 0.96) : gradient(0.93, 0.86)) drawInBezierPath:p angle:90];
    else
        [(_inner ? gradient(0.88, 0.82) : gradient(0.74, 0.66)) drawInBezierPath:p angle:90];
    [[NSColor colorWithDeviceWhite:_inner ? 0.62 : 0.42 alpha:1.0] set];
    [p setLineWidth:1.0];
    [p stroke];

    if (closable) {
        NSRect c = [self closeRectForTab:i];
        NSBezierPath *x = [NSBezierPath bezierPath];
        BOOL down = _closeDown == (NSInteger)i && _closeHot;
        [[NSColor colorWithDeviceWhite:down ? 0.35 : 0.55 alpha:1.0] set];
        [[NSBezierPath bezierPathWithOvalInRect:c] fill];
        [x moveToPoint:NSMakePoint(NSMinX(c) + 3.5, NSMinY(c) + 3.5)];
        [x lineToPoint:NSMakePoint(NSMaxX(c) - 3.5, NSMaxY(c) - 3.5)];
        [x moveToPoint:NSMakePoint(NSMaxX(c) - 3.5, NSMinY(c) + 3.5)];
        [x lineToPoint:NSMakePoint(NSMinX(c) + 3.5, NSMaxY(c) - 3.5)];
        [x setLineWidth:1.5];
        [[NSColor colorWithDeviceWhite:sel ? 0.95 : 0.85 alpha:1.0] set];
        [x stroke];
    }

    [para setAlignment:NSCenterTextAlignment];
    [para setLineBreakMode:NSLineBreakByTruncatingTail];
    attrs = [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName, para, NSParagraphStyleAttributeName,
             [NSColor colorWithDeviceWhite:sel ? 0.0 : 0.15 alpha:1.0], NSForegroundColorAttributeName, nil];
    text = NSInsetRect(r, closable ? CLOSE_SIZE + 10 : 8, 0);
    text.origin.y = floor(NSMidY(r) - 8);
    text.size.height = 16;
    if (attention) {
        NSString *dot = [NSString stringWithFormat:@"%C ", (unichar)0x25CF];
        [[dot stringByAppendingString:[item objectForKey:@"title"]] drawInRect:text withAttributes:attrs];
    } else {
        [[item objectForKey:@"title"] drawInRect:text withAttributes:attrs];
    }
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSUInteger i;

    [(_inner ? gradient(0.86, 0.80) : gradient(0.62, 0.55)) drawInRect:b angle:90];
    // The line under the tabs (the selected tab is drawn over it).
    [[NSColor colorWithDeviceWhite:_inner ? 0.62 : 0.42 alpha:1.0] set];
    NSRectFill(NSMakeRect(0, NSMaxY(b) - 1, NSWidth(b), 1));
    if (!_inner) {
        [[NSColor colorWithDeviceWhite:0.40 alpha:1.0] set];
        NSRectFill(NSMakeRect(0, 0, NSWidth(b), 1));
    }
    for (i = 0; i < [_items count]; i++)
        if (i != _selected)
            [self drawTab:i];
    if (_selected < [_items count])
        [self drawTab:_selected];

    if (_showsAddButton) {
        NSRect a = [self addRect];
        NSBezierPath *plus = [NSBezierPath bezierPath];
        CGFloat cx = floor(NSMidX(a)) + 0.5, cy = floor(NSMidY(a)) + 0.5;
        [plus moveToPoint:NSMakePoint(cx - 5, cy)];
        [plus lineToPoint:NSMakePoint(cx + 5, cy)];
        [plus moveToPoint:NSMakePoint(cx, cy - 5)];
        [plus lineToPoint:NSMakePoint(cx, cy + 5)];
        [plus setLineWidth:2.0];
        [[NSColor colorWithDeviceWhite:0.20 alpha:1.0] set];
        [plus stroke];
    }
}

#pragma mark Mouse

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger i = [self tabAtPoint:p];

    if (_showsAddButton && NSPointInRect(p, [self addRect])) {
        if ([_delegate respondsToSelector:@selector(tabBarWantsNewTab:)])
            [_delegate tabBarWantsNewTab:self];
        return;
    }
    if (i < 0)
        return;
    if ([[[_items objectAtIndex:i] objectForKey:@"closable"] boolValue] &&
        NSPointInRect(p, [self closeRectForTab:i])) {
        // Track the close box like a button: it acts only if the mouse is released over it.
        NSEvent *e = event;
        _closeDown = i;
        _closeHot = YES;
        [self setNeedsDisplay:YES];
        while ([e type] != NSLeftMouseUp) {
            e = [[self window] nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask];
            p = [self convertPoint:[e locationInWindow] fromView:nil];
            _closeHot = NSPointInRect(p, [self closeRectForTab:i]);
            [self setNeedsDisplay:YES];
        }
        _closeDown = -1;
        [self setNeedsDisplay:YES];
        if (_closeHot && [_delegate respondsToSelector:@selector(tabBar:wantsToCloseIndex:)])
            [_delegate tabBar:self wantsToCloseIndex:(NSUInteger)i];
        return;
    }
    if ([_delegate respondsToSelector:@selector(tabBar:didSelectIndex:)])
        [_delegate tabBar:self didSelectIndex:(NSUInteger)i];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

@end
