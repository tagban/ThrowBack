//
//  HLTranscriptView.m - A read-only, scrolling chat transcript.
//

#import "HLTranscriptView.h"

@interface HLTranscriptView ()
+ (NSFont *)boldChatFont;
- (void)dealloc;
- (BOOL)isScrolledToBottom;
- (void)appendAttributed:(NSAttributedString *)s;
- (NSColor *)colorForKind:(HLLineKind)kind;
@end

@implementation HLTranscriptView

+ (NSFont *)chatFont
{
    // Hotline servers right-align nicknames in 13 columns, which only lines up in a
    // fixed-width font; Monaco is what the classic clients used.
    NSFont *f = [NSFont fontWithName:@"Monaco" size:10.0];
    return f ? f : [NSFont userFixedPitchFontOfSize:10.0];
}

+ (NSFont *)boldChatFont
{
    NSFont *f = [[NSFontManager sharedFontManager] convertFont:[self chatFont]
                                                   toHaveTrait:NSBoldFontMask];
    return f ? f : [self chatFont];
}

- (id)initWithFrame:(NSRect)frame
{
    NSSize size;

    if (!(self = [super initWithFrame:frame]))
        return nil;
    [self setHasVerticalScroller:YES];
    [self setHasHorizontalScroller:NO];
    [self setBorderType:NSBezelBorder];
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];

    size = [self contentSize];
    _text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    [_text setMinSize:NSMakeSize(0.0, size.height)];
    [_text setMaxSize:NSMakeSize(1e7, 1e7)];
    [_text setVerticallyResizable:YES];
    [_text setHorizontallyResizable:NO];
    [_text setAutoresizingMask:NSViewWidthSizable];
    [[_text textContainer] setContainerSize:NSMakeSize(size.width, 1e7)];
    [[_text textContainer] setWidthTracksTextView:YES];
    [_text setEditable:NO];
    [_text setSelectable:YES];
    [_text setRichText:YES];
    [_text setTextContainerInset:NSMakeSize(4.0, 4.0)];
    [self setDocumentView:_text];
    return self;
}

- (void)dealloc
{
    [_text release];
    [super dealloc];
}

- (NSTextView *)textView
{
    return _text;
}

- (BOOL)isScrolledToBottom
{
    NSRect visible = [[self contentView] documentVisibleRect];
    return NSMaxY(visible) >= NSHeight([_text frame]) - 8.0;
}

- (void)appendAttributed:(NSAttributedString *)s
{
    BOOL stick = [self isScrolledToBottom];
    NSTextStorage *storage = [_text textStorage];

#ifdef HL_DEV_HOOKS
    {
        // HLDevTranscriptPath: append every line to a file, to check over ssh.
        NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"HLDevTranscriptPath"];
        if ([path length]) {
            FILE *f = fopen([path fileSystemRepresentation], "a");
            if (f) {
                fprintf(f, "%s\n", [[s string] UTF8String]);
                fclose(f);
            }
        }
    }
#endif
    [storage beginEditing];
    if ([storage length] > 0)
        [[storage mutableString] appendString:@"\n"];
    [storage appendAttributedString:s];
    [storage endEditing];
    if (stick)
        [_text scrollRangeToVisible:NSMakeRange([storage length], 0)];
}

static NSDictionary *attrs(NSFont *font, NSColor *color)
{
    return [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName,
            color, NSForegroundColorAttributeName, nil];
}

- (NSColor *)colorForKind:(HLLineKind)kind
{
    switch (kind) {
    case HLLineEmote:   return [NSColor colorWithCalibratedRed:0.35 green:0.20 blue:0.55 alpha:1.0];
    case HLLineNotice:  return [NSColor grayColor];
    case HLLineServer:  return [NSColor colorWithCalibratedRed:0.10 green:0.30 blue:0.65 alpha:1.0];
    case HLLineError:   return [NSColor colorWithCalibratedRed:0.75 green:0.10 blue:0.10 alpha:1.0];
    default:            return [NSColor blackColor];
    }
}

- (void)appendLine:(NSString *)line kind:(HLLineKind)kind
{
    NSFont *font = [HLTranscriptView chatFont];
    NSMutableAttributedString *s;
    NSRange sep;

    s = [[[NSMutableAttributedString alloc] initWithString:line
                                                 attributes:attrs(font, [self colorForKind:kind])] autorelease];
    if (kind == HLLineChat) {
        // Bold the "name:" part of "<padded name>:  text" (the server's format).
        sep = [line rangeOfString:@":  "];
        if (sep.location != NSNotFound && sep.location <= 32)
            [s addAttribute:NSFontAttributeName value:[HLTranscriptView boldChatFont]
                      range:NSMakeRange(0, sep.location + 1)];
    }
    [self appendAttributed:s];
}

- (void)appendFrom:(NSString *)name text:(NSString *)text kind:(HLLineKind)kind
{
    NSFont *font = [HLTranscriptView chatFont];
    NSColor *nameColor = kind == HLLineMine
        ? [NSColor colorWithCalibratedRed:0.15 green:0.35 blue:0.15 alpha:1.0]
        : [NSColor colorWithCalibratedRed:0.10 green:0.20 blue:0.55 alpha:1.0];
    NSMutableAttributedString *s = [[[NSMutableAttributedString alloc] init] autorelease];

    [s appendAttributedString:[[[NSAttributedString alloc]
                                initWithString:[name stringByAppendingString:@": "]
                                attributes:attrs([HLTranscriptView boldChatFont], nameColor)] autorelease]];
    [s appendAttributedString:[[[NSAttributedString alloc]
                                initWithString:text
                                attributes:attrs(font, [NSColor blackColor])] autorelease]];
    [self appendAttributed:s];
}

@end
