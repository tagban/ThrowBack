//
//  HLPrefsWindowController.h - Preferences: nickname and user icon (with a searchable
//  picker over the hlwiki.com icon archive).
//

#import <Cocoa/Cocoa.h>

@class HLUserRowView;

// Posted (object nil) when the nickname or icon changes; open connections resend them.
extern NSString *const HLUserSettingsDidChangeNotification;

@interface HLPrefsWindowController : NSWindowController {
    NSTextField *_nick;
    NSTextField *_iconNumber;
    HLUserRowView *_preview;
    NSSearchField *_search;
    NSButton *_showNSFW;
    NSTextField *_count;
    NSTableView *_table;
    NSArray *_shown;            // archive ids (NSNumber) in the table
    BOOL _settingSelection;
}
@end
