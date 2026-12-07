//
//  HLUserCell.h - Drawing a user the way Hotline user lists do: the icon at its own
//  size, the name over it (see HLIconStore).
//

#import <Cocoa/Cocoa.h>

// A table cell whose object value is an HLUser.
@interface HLUserCell : NSCell
@end

// A one-row preview (Preferences): an icon number and a name.
@interface HLUserRowView : NSView {
    unsigned short _iconID;
    NSString *_name;
}
- (void)setIconID:(unsigned short)iconID name:(NSString *)name;
@end

// A table cell that draws just an icon (the picker); its object value is an NSNumber
// holding the archive id.
@interface HLIconCell : NSCell
@end
