//
//  HLDevDriver.m - A scripted UI driver for testing Debug builds over ssh (HL_DEV_HOOKS only).
//

#import "HLDevDriver.h"
#import "HLTabBar.h"

#ifdef HL_DEV_HOOKS
#include <dlfcn.h>

// Nudge the mouse out and back, as a person would, so an idle Mac leaves its
// screensaver and apps can become active. (A password lock, if set, still asks.)
// Looked up at run time: the app links Cocoa, not ApplicationServices.
static BOOL nudge_mouse(void)
{
    CGEventRef (*create)(CGEventSourceRef) = dlsym(RTLD_DEFAULT, "CGEventCreate");
    CGPoint (*location)(CGEventRef) = dlsym(RTLD_DEFAULT, "CGEventGetLocation");
    CGEventRef (*mouse)(CGEventSourceRef, CGEventType, CGPoint, CGMouseButton) =
        dlsym(RTLD_DEFAULT, "CGEventCreateMouseEvent");
    void (*post)(CGEventTapLocation, CGEventRef) = dlsym(RTLD_DEFAULT, "CGEventPost");
    CGEventRef e, here;
    CGPoint p;

    if (!create || !location || !mouse || !post)
        return NO;
    here = create(NULL);
    p = location(here);
    CFRelease(here);
    // The screensaver ignores a jiggle of a pixel or two: go 40 points out and back.
    {
        int i;
        for (i = 1; i <= 8; i++) {
            e = mouse(NULL, kCGEventMouseMoved, CGPointMake(p.x + 5 * i, p.y + 5 * i), kCGMouseButtonLeft);
            post(kCGHIDEventTap, e);
            CFRelease(e);
            usleep(20000);
        }
    }
    e = mouse(NULL, kCGEventMouseMoved, p, kCGMouseButtonLeft);
    post(kCGHIDEventTap, e);
    CFRelease(e);
    return YES;
}

@interface NSObject (HLDevDriverUpload)
- (void)uploadFiles:(NSArray *)files;
- (id)currentSession;
- (id)currentPane;
@end

@interface HLDevDriver ()
- (id)initWithSteps:(NSArray *)steps log:(NSString *)path gap:(double)gap;
- (void)log:(NSString *)line;
- (void)scheduleAfter:(double)delay;
- (void)step:(NSTimer *)timer;
- (NSString *)run:(NSString *)step delay:(double *)delay;
- (NSWindow *)window:(NSString *)match;
- (NSString *)dump:(NSWindow *)w;
@end

static void collect(NSView *v, Class cls, NSMutableArray *found)
{
    if ([v isKindOfClass:cls])
        [found addObject:v];
    for (NSView *sub in [v subviews])
        collect(sub, cls, found);
}

static NSArray *views_of(NSWindow *w, Class cls)
{
    NSMutableArray *found = [NSMutableArray array];
    if (w)
        collect([w contentView], cls, found);
    if ([w attachedSheet])
        collect([[w attachedSheet] contentView], cls, found);
    return found;
}

static NSArray *editable_fields(NSWindow *w)
{
    NSMutableArray *list = [NSMutableArray array];
    for (NSTextField *f in views_of(w, [NSTextField class]))
        if ([f isEditable])
            [list addObject:f];
    return list;
}

static NSArray *tables_of(NSWindow *w)
{
    return views_of(w, [NSTableView class]);       // outline views are table views too
}

// What a step can message in a window: its controller, then (in the main window) the
// selected server tab and its pane on screen, then the window's delegate.
static NSArray *targets_of(NSWindow *w)
{
    NSMutableArray *t = [NSMutableArray array];
    id c = [w windowController];

    if (c) {
        [t addObject:c];
        if ([c respondsToSelector:@selector(currentSession)] && [c currentSession]) {
            id session = [c currentSession];
            [t addObject:session];
            if ([session currentPane])
                [t addObject:[session currentPane]];
        }
    }
    if ([w delegate] && [w delegate] != c)
        [t addObject:[w delegate]];
    return t;
}

static NSString *flat(NSString *s, NSUInteger max)
{
    NSMutableString *m = [[s mutableCopy] autorelease];
    [m replaceOccurrencesOfString:@"\r" withString:@" / " options:0 range:NSMakeRange(0, [m length])];
    [m replaceOccurrencesOfString:@"\n" withString:@" / " options:0 range:NSMakeRange(0, [m length])];
    if ([m length] > max)
        return [[m substringToIndex:max] stringByAppendingString:@"..."];
    return m;
}

static NSString *describe(id value)
{
    if (!value)
        return @"";
    if ([value isKindOfClass:[NSString class]])
        return flat(value, 120);
    if ([value isKindOfClass:[NSAttributedString class]])
        return flat([value string], 120);
    if ([value isKindOfClass:[NSNumber class]])
        return [value stringValue];
    if ([value isKindOfClass:[NSImage class]])
        return @"<image>";
    return flat([value description], 160);
}

static NSString *row_text(NSTableView *tv, NSInteger row)
{
    BOOL outline = [tv isKindOfClass:[NSOutlineView class]];
    id ds = [tv dataSource], item = outline ? [(NSOutlineView *)tv itemAtRow:row] : nil;
    NSMutableArray *cols = [NSMutableArray array];

    for (NSTableColumn *c in [tv tableColumns]) {
        id v = nil;
        if (outline && [ds respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)])
            v = [ds outlineView:(NSOutlineView *)tv objectValueForTableColumn:c byItem:item];
        else if (!outline && [ds respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)])
            v = [ds tableView:tv objectValueForTableColumn:c row:row];
        [cols addObject:describe(v)];
    }
    return [cols componentsJoinedByString:@" | "];
}

static NSArray *split(NSString *step, NSUInteger maxParts)
{
    NSArray *all = [step componentsSeparatedByString:@":"];
    NSMutableArray *parts;

    if ([all count] <= maxParts)
        return all;
    parts = [NSMutableArray arrayWithArray:[all subarrayWithRange:NSMakeRange(0, maxParts - 1)]];
    [parts addObject:[[all subarrayWithRange:NSMakeRange(maxParts - 1, [all count] - maxParts + 1)]
                         componentsJoinedByString:@":"]];
    return parts;
}

@implementation HLDevDriver

+ (void)startFromDefaults
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSArray *steps = [d arrayForKey:@"HLDevActions"];
    double gap = [d doubleForKey:@"HLDevActionGap"];

    if (![steps count])
        return;
    // Lives until the steps run out; released in step:.
    [[HLDevDriver alloc] initWithSteps:steps log:[d stringForKey:@"HLDevLog"] gap:gap > 0 ? gap : 1.5];
}

- (id)initWithSteps:(NSArray *)steps log:(NSString *)path gap:(double)gap
{
    if (!(self = [super init]))
        return nil;
    _steps = [steps copy];
    _logPath = [path copy];
    _gap = gap;
    [self log:[NSString stringWithFormat:@"driver: %lu steps", (unsigned long)[_steps count]]];
    [self scheduleAfter:_gap];
    return self;
}

- (void)dealloc
{
    [_steps release];
    [_logPath release];
    [super dealloc];
}

- (void)log:(NSString *)line
{
    NSFileHandle *h;
    NSString *text = [NSString stringWithFormat:@"%@ %@\n",
                      [[NSDate date] descriptionWithCalendarFormat:@"%H:%M:%S" timeZone:nil locale:nil], line];

    if (![_logPath length]) {
        NSLog(@"%@", line);
        return;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:_logPath])
        [[NSData data] writeToFile:_logPath atomically:NO];
    h = [NSFileHandle fileHandleForWritingAtPath:_logPath];
    [h seekToEndOfFile];
    [h writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

- (void)scheduleAfter:(double)delay
{
    // Common modes, so steps keep running while a modal alert is up.
    NSTimer *t = [NSTimer timerWithTimeInterval:delay target:self selector:@selector(step:) userInfo:nil repeats:NO];
    [[NSRunLoop currentRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
}

- (void)step:(NSTimer *)timer
{
    NSString *s, *result;
    double delay = _gap;

    if (_next >= [_steps count]) {
        [self log:@"driver: done"];
        [self release];
        return;
    }
    s = [_steps objectAtIndex:_next++];
    result = nil;
    NS_DURING
        result = [self run:s delay:&delay];
    NS_HANDLER
        result = [NSString stringWithFormat:@"EXCEPTION %@: %@", [localException name], [localException reason]];
    NS_ENDHANDLER
    [self log:[NSString stringWithFormat:@"[%lu] %@ -> %@", (unsigned long)_next, s, result]];
    [self scheduleAfter:delay];
}

- (NSWindow *)window:(NSString *)match
{
    if ([match isEqualToString:@"*"]) {
        if ([NSApp keyWindow])
            return [NSApp keyWindow];
        if ([NSApp mainWindow])
            return [NSApp mainWindow];
        for (NSWindow *w in [NSApp orderedWindows])         // the app is not active
            if ([w isVisible] && ![w isSheet])
                return w;
        return nil;
    }
    for (NSWindow *w in [NSApp orderedWindows]) {
        if (![w isVisible])
            continue;
        if ([match hasPrefix:@"^"] ? [[w title] hasPrefix:[match substringFromIndex:1]]
                                   : [[w title] rangeOfString:match options:NSCaseInsensitiveSearch].location != NSNotFound)
            return w;
    }
    return nil;
}

- (NSString *)run:(NSString *)step delay:(double *)delay
{
    NSArray *p = split(step, 2);
    NSString *cmd = [p objectAtIndex:0];
    NSString *rest = [p count] > 1 ? [p objectAtIndex:1] : @"";

    if ([cmd isEqualToString:@"wait"]) {
        *delay = [rest doubleValue];
        return @"ok";
    }
    if ([cmd isEqualToString:@"windows"]) {
        NSMutableArray *titles = [NSMutableArray array];
        for (NSWindow *w in [NSApp orderedWindows])
            if ([w isVisible])
                [titles addObject:[NSString stringWithFormat:@"\"%@\"%@", [w title],
                                   [w attachedSheet] ? @" (sheet)" : @""]];
        return [titles componentsJoinedByString:@", "];
    }
    if ([cmd isEqualToString:@"wake"])
        return nudge_mouse() ? @"ok" : @"CGEvent functions not found";
    if ([cmd isEqualToString:@"shot"]) {
        [NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture" arguments:[NSArray arrayWithObjects:@"-x", rest, nil]];
        return @"ok";
    }
    if ([cmd isEqualToString:@"menu"]) {
        NSMenu *menu = [NSApp mainMenu];
        NSArray *names = [rest componentsSeparatedByString:@"/"];
        NSUInteger i, depth;

        for (depth = 0; depth < [names count]; depth++) {
            NSString *want = [names objectAtIndex:depth];
            NSInteger found = -1;
            if ([[menu delegate] respondsToSelector:@selector(menuNeedsUpdate:)])
                [[menu delegate] menuNeedsUpdate:menu];     // menus built when opened
            [menu update];
            if (depth == 0 && [want isEqualToString:@"App"] && [menu numberOfItems])
                found = 0;
            for (i = 0; found < 0 && i < (NSUInteger)[menu numberOfItems]; i++)
                if ([[[menu itemAtIndex:i] title] hasPrefix:want])
                    found = (NSInteger)i;
            if (found < 0)
                return [NSString stringWithFormat:@"no menu item %@", want];
            if (depth + 1 == [names count]) {
                if (![[menu itemAtIndex:found] isEnabled])
                    return @"item is disabled";
                [menu performActionForItemAtIndex:found];
                return @"ok";
            }
            menu = [[menu itemAtIndex:found] submenu];
        }
        return @"bad menu path";
    }

    {
        NSArray *q = split(rest, 3);
        NSWindow *w = [self window:[q objectAtIndex:0]];
        NSString *a1 = [q count] > 1 ? [q objectAtIndex:1] : @"";
        NSString *a2 = [q count] > 2 ? [q objectAtIndex:2] : @"";

        if (!w)
            return [NSString stringWithFormat:@"no window matching %@", [q objectAtIndex:0]];
        if ([cmd isEqualToString:@"dump"])
            return [self dump:w];
        if ([cmd isEqualToString:@"tab"]) {
            NSArray *tabs = views_of(w, [NSTabView class]);
            NSInteger n = [a1 intValue];
            if (![tabs count] || n < 0 || n >= [[tabs objectAtIndex:0] numberOfTabViewItems])
                return @"no such tab";
            [[tabs objectAtIndex:0] selectTabViewItemAtIndex:n];
            return @"ok";
        }
        if ([cmd isEqualToString:@"close"]) {
            [w performClose:nil];
            return @"ok";
        }
        if ([cmd isEqualToString:@"button"]) {
            NSString *title = [[q subarrayWithRange:NSMakeRange(1, [q count] - 1)] componentsJoinedByString:@":"];
            NSArray *buttons = views_of(w, [NSButton class]);
            NSEnumerator *e = [buttons reverseObjectEnumerator];  // sheet buttons first
            NSButton *b;
            while ((b = [e nextObject]))
                if ([[b title] isEqualToString:title]) {
                    if (![b isEnabled])
                        return @"button is disabled";
                    [b performClick:nil];
                    return @"ok";
                }
            return [NSString stringWithFormat:@"no button %@", title];
        }
        if ([cmd isEqualToString:@"pick"] || [cmd isEqualToString:@"open"]) {
            NSArray *tables = tables_of(w);
            NSUInteger n = (NSUInteger)[a1 intValue];
            NSTableView *tv;
            NSInteger r;

            if (n >= [tables count])
                return [NSString stringWithFormat:@"only %lu tables", (unsigned long)[tables count]];
            tv = [tables objectAtIndex:n];
            for (r = 0; r < [tv numberOfRows]; r++)
                if ([row_text(tv, r) rangeOfString:a2 options:NSCaseInsensitiveSearch].location != NSNotFound)
                    break;
            if (r == [tv numberOfRows])
                return [NSString stringWithFormat:@"no row containing %@", a2];
            return [self run:[NSString stringWithFormat:@"%@:%@:%lu:%ld", [cmd isEqualToString:@"pick"] ? @"row" : @"double",
                              [q objectAtIndex:0], (unsigned long)n, (long)r] delay:delay];
        }
        if ([cmd isEqualToString:@"front"]) {
            [NSApp activateIgnoringOtherApps:YES];
            [w makeKeyAndOrderFront:nil];
            return [NSApp isActive] ? @"ok" : @"ok (app not active)";
        }
        if ([cmd isEqualToString:@"wshot"]) {
            // Draw the window (and its sheet) into a PNG: only our window, and it works
            // behind a screensaver.
            NSString *path = [[q subarrayWithRange:NSMakeRange(1, [q count] - 1)] componentsJoinedByString:@":"];
            NSView *frame = [[w contentView] superview];
            NSRect r = [frame bounds];
            NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:r];
            NSImage *img = [[[NSImage alloc] initWithSize:r.size] autorelease];
            NSWindow *sheet = [w attachedSheet];
            NSData *png;

            [frame cacheDisplayInRect:r toBitmapImageRep:rep];
            [img addRepresentation:rep];
            if (sheet) {
                NSView *sf = [[sheet contentView] superview];
                NSBitmapImageRep *srep = [sf bitmapImageRepForCachingDisplayInRect:[sf bounds]];
                NSRect wf = [w frame], sfr = [sheet frame];
                NSImage *combined = [[[NSImage alloc] initWithSize:r.size] autorelease];

                [sf cacheDisplayInRect:[sf bounds] toBitmapImageRep:srep];
                [combined lockFocus];
                [rep drawAtPoint:NSZeroPoint];
                [srep drawAtPoint:NSMakePoint(NSMinX(sfr) - NSMinX(wf), NSMinY(sfr) - NSMinY(wf))];
                rep = [[[NSBitmapImageRep alloc] initWithFocusedViewRect:NSMakeRect(0, 0, r.size.width, r.size.height)] autorelease];
                [combined unlockFocus];
            }
            png = [rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
            return [png writeToFile:path atomically:YES] ? @"ok" : @"could not write";
        }
        if ([cmd isEqualToString:@"row"] || [cmd isEqualToString:@"double"] || [cmd isEqualToString:@"expand"]) {
            NSArray *tables = tables_of(w);
            NSUInteger n = (NSUInteger)[a1 intValue];
            NSInteger row = [a2 intValue];
            NSTableView *tv;

            if (n >= [tables count])
                return [NSString stringWithFormat:@"only %lu tables", (unsigned long)[tables count]];
            tv = [tables objectAtIndex:n];
            if (row < 0 || row >= [tv numberOfRows])
                return [NSString stringWithFormat:@"only %ld rows", (long)[tv numberOfRows]];
            if ([cmd isEqualToString:@"expand"]) {
                if (![tv isKindOfClass:[NSOutlineView class]])
                    return @"not an outline";
                [(NSOutlineView *)tv expandItem:[(NSOutlineView *)tv itemAtRow:row]];
                return @"ok";
            }
            [[tv window] makeFirstResponder:tv];
            [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
            [tv scrollRowToVisible:row];
            if ([cmd isEqualToString:@"double"]) {
                if (![tv doubleAction])
                    return @"no double-click action";
                // From nil, like a keyboard "open": a scripted double-click has no clicked row.
                [NSApp sendAction:[tv doubleAction] to:[tv target] from:nil];
            }
            return @"ok";
        }
        if ([cmd isEqualToString:@"field"] || [cmd isEqualToString:@"enter"]) {
            NSArray *fields = editable_fields(w);
            NSUInteger n = (NSUInteger)[a1 intValue];
            NSTextField *f;

            if (n >= [fields count])
                return [NSString stringWithFormat:@"only %lu fields", (unsigned long)[fields count]];
            f = [fields objectAtIndex:n];
            [f setStringValue:a2];
            [[NSNotificationCenter defaultCenter] postNotificationName:NSControlTextDidChangeNotification object:f];
            if ([cmd isEqualToString:@"enter"] && [f action])
                [f sendAction:[f action] to:[f target]];
            return @"ok";
        }
        if ([cmd isEqualToString:@"textview"]) {
            NSMutableArray *views = [NSMutableArray array];
            NSUInteger n = (NSUInteger)[a1 intValue];
            NSMutableString *text = [[a2 mutableCopy] autorelease];

            for (NSTextView *tv in views_of(w, [NSTextView class]))
                if ([tv isEditable] && ![tv isFieldEditor])
                    [views addObject:tv];
            if (n >= [views count])
                return [NSString stringWithFormat:@"only %lu text views", (unsigned long)[views count]];
            [text replaceOccurrencesOfString:@"\\r" withString:@"\r" options:0 range:NSMakeRange(0, [text length])];
            [[views objectAtIndex:n] setString:text];
            return @"ok";
        }
        if ([cmd isEqualToString:@"call"]) {
            // Steps split on ':', so "send" stands for send: when only that exists.
            SEL sel = NSSelectorFromString(a1);
            for (id target in targets_of(w))
                if (![target respondsToSelector:sel] &&
                    [target respondsToSelector:NSSelectorFromString([a1 stringByAppendingString:@":"])])
                    sel = NSSelectorFromString([a1 stringByAppendingString:@":"]);
            for (id target in targets_of(w))
                if ([target respondsToSelector:sel]) {
                    [target performSelector:sel withObject:[q count] > 2 ? a2 : nil];
                    return [NSString stringWithFormat:@"ok (%@)", [target class]];
                }
            return [NSString stringWithFormat:@"nothing in the window responds to %@", a1];
        }
        if ([cmd isEqualToString:@"upload"]) {
            NSString *path = [[q subarrayWithRange:NSMakeRange(1, [q count] - 1)] componentsJoinedByString:@":"];
            for (id target in targets_of(w))
                if ([target respondsToSelector:@selector(uploadFiles:)]) {
                    [target uploadFiles:[NSArray arrayWithObject:path]];
                    return @"ok";
                }
            return @"no Files view showing";
        }
        if ([cmd isEqualToString:@"stab"] || [cmd isEqualToString:@"ptab"]) {
            NSArray *bars = views_of(w, [HLTabBar class]);
            NSUInteger n = [cmd isEqualToString:@"stab"] ? 0 : 1;
            NSString *title = [[q subarrayWithRange:NSMakeRange(1, [q count] - 1)] componentsJoinedByString:@":"];
            if (n >= [bars count])
                return @"no such tab bar";
            return [[bars objectAtIndex:n] selectTabWithTitlePrefix:title] ? @"ok" : [NSString stringWithFormat:@"no tab %@", title];
        }
        if ([cmd isEqualToString:@"xtab"]) {
            NSArray *bars = views_of(w, [HLTabBar class]);
            NSUInteger n = (NSUInteger)[a1 intValue], i;
            HLTabBar *bar;
            if (n >= [bars count])
                return @"no such tab bar";
            bar = [bars objectAtIndex:n];
            for (i = 0; i < [[bar items] count]; i++)
                if ([[[[bar items] objectAtIndex:i] objectForKey:@"title"] hasPrefix:a2]) {
                    [[bar delegate] tabBar:bar wantsToCloseIndex:i];
                    return @"ok";
                }
            return [NSString stringWithFormat:@"no tab %@", a2];
        }
    }
    return @"unknown step";
}

- (NSString *)dump:(NSWindow *)w
{
    NSMutableString *s = [NSMutableString stringWithFormat:@"window \"%@\"", [w title]];
    NSArray *tables = tables_of(w);
    NSUInteger i, n = 0;
    NSInteger row;
    NSMutableArray *labels = [NSMutableArray array], *buttons = [NSMutableArray array];

    if ([w attachedSheet])
        [s appendString:@" (sheet open)"];
    n = 0;
    for (HLTabBar *bar in views_of(w, [HLTabBar class])) {
        NSMutableArray *titles = [NSMutableArray array];
        NSUInteger t;
        for (t = 0; t < [[bar items] count]; t++) {
            NSDictionary *item = [[bar items] objectAtIndex:t];
            NSString *title = [item objectForKey:@"title"];
            if ([[item objectForKey:@"attention"] boolValue])
                title = [title stringByAppendingString:@"*"];
            [titles addObject:t == [bar selectedIndex] ? [NSString stringWithFormat:@"[%@]", title] : title];
        }
        [s appendFormat:@"\n  tabs %lu: %@", (unsigned long)n++, [titles componentsJoinedByString:@" | "]];
    }
    n = 0;
    for (i = 0; i < [tables count]; i++) {
        NSTableView *tv = [tables objectAtIndex:i];
        BOOL outline = [tv isKindOfClass:[NSOutlineView class]];

        [s appendFormat:@"\n  table %lu: %ld rows, selected %ld", (unsigned long)i, (long)[tv numberOfRows],
            (long)[tv selectedRow]];
        for (row = 0; row < [tv numberOfRows] && row < 80; row++)
            [s appendFormat:@"\n    %@%@", [@"" stringByPaddingToLength:(outline ? 2 * [(NSOutlineView *)tv levelForRow:row] : 0)
                                                               withString:@" " startingAtIndex:0],
                row_text(tv, row)];
    }
    for (NSTextField *f in views_of(w, [NSTextField class])) {
        if ([f isEditable])
            [s appendFormat:@"\n  field %lu: \"%@\"", (unsigned long)n++, flat([f stringValue], 200)];
        else if ([[f stringValue] length] && ![f isHidden])
            [labels addObject:flat([f stringValue], 120)];
    }
    if ([labels count])
        [s appendFormat:@"\n  labels: %@", [labels componentsJoinedByString:@" ~ "]];
    n = 0;
    for (NSTextView *tv in views_of(w, [NSTextView class]))
        if (![tv isFieldEditor] && [[tv string] length])
            [s appendFormat:@"\n  text %lu%@: %@", (unsigned long)n++, [tv isEditable] ? @" (editable)" : @"",
                flat([tv string], 600)];
    for (NSButton *b in views_of(w, [NSButton class]))
        if ([[b title] length] && ![b isHidden])
            [buttons addObject:[NSString stringWithFormat:@"%@%@%@", [b title], [b isEnabled] ? @"" : @"(off)",
                                [b state] == NSOnState && [b allowsMixedState] == NO && [[b cell] showsStateBy] ? @"(on)" : @""]];
    if ([buttons count])
        [s appendFormat:@"\n  buttons: %@", [buttons componentsJoinedByString:@", "]];
    return s;
}

@end

#endif
