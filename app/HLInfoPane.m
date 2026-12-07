//
//  HLInfoPane.m - A read-only page of text.
//

#import "HLInfoPane.h"
#import "HLTranscriptView.h"

@implementation HLInfoPane

- (id)initWithSession:(HLSession *)session title:(NSString *)title text:(NSString *)text
{
    NSScrollView *scroll;
    NSSize size;

    if (!(self = [super initWithSession:session]))
        return nil;
    _title = [title copy];
    scroll = [[[NSScrollView alloc] initWithFrame:NSInsetRect([_view bounds], 8, 8)] autorelease];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    size = [scroll contentSize];
    _text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    [_text setEditable:NO];
    [_text setRichText:NO];
    [_text setFont:[HLTranscriptView chatFont]];
    [_text setTextContainerInset:NSMakeSize(6, 6)];
    [_text setVerticallyResizable:YES];
    [_text setAutoresizingMask:NSViewWidthSizable];
    [[_text textContainer] setWidthTracksTextView:YES];
    [_text setString:text ? text : @""];
    [scroll setDocumentView:_text];
    [_view addSubview:scroll];
    return self;
}

- (void)dealloc
{
    [_title release];
    [_text release];
    [super dealloc];
}

- (NSString *)tabTitle      { return _title; }
- (BOOL)isClosable          { return YES; }

@end
