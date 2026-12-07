//
//  HLUserCell.m - Drawing a user the way Hotline user lists do.
//

#import "HLUserCell.h"
#import "HLClient.h"
#import "HLIconStore.h"

@interface HLUserCell ()
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view;
@end

@implementation HLUserCell

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    HLUser *u = [self objectValue];

    if (![u isKindOfClass:[HLUser class]])
        return;
    [HLIconStore drawUserRowInRect:frame iconID:[u iconID] name:[u name] admin:[u isAdmin] away:[u isAway]];
}

@end

@interface HLUserRowView ()
- (void)dealloc;
- (BOOL)isFlipped;
- (void)drawRect:(NSRect)dirty;
@end

@implementation HLUserRowView

- (void)dealloc
{
    [_name release];
    [super dealloc];
}

- (void)setIconID:(unsigned short)iconID name:(NSString *)name
{
    _iconID = iconID;
    [_name release];
    _name = [name copy];
    [self setNeedsDisplay:YES];
}

- (BOOL)isFlipped
{
    return YES;
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSRect row = NSMakeRect(0, floor((NSHeight(b) - HL_USER_ROW_HEIGHT) / 2.0), NSWidth(b), HL_USER_ROW_HEIGHT);

    [[[HLIconStore sharedStore] listBackground] set];
    NSRectFill(b);
    [HLIconStore drawUserRowInRect:row iconID:_iconID name:_name ? _name : @"" admin:NO away:NO];
}

@end

@interface HLIconCell ()
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view;
@end

@implementation HLIconCell

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    NSNumber *n = [self objectValue];
    NSImage *icon;

    if (![n isKindOfClass:[NSNumber class]])
        return;
    icon = [[HLIconStore sharedStore] imageForArchiveID:[n intValue]];
    if (icon)
        [HLIconStore drawIcon:icon inRect:frame fraction:1.0];
}

@end
