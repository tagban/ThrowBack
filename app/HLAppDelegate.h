//
//  HLAppDelegate.h - The menus, Preferences, and the one main window.
//

#import <Cocoa/Cocoa.h>

@class HLPrefsWindowController;

// User defaults keys.
extern NSString * const HLDefaultsNick;
extern NSString * const HLDefaultsIcon;
extern NSString * const HLDefaultsLastAddress;
extern NSString * const HLDefaultsLastLogin;

@interface HLAppDelegate : NSObject {
    HLPrefsWindowController *_prefs;
    NSMenu *_bookmarksMenu;
}

- (void)buildMainMenu;
- (IBAction)showPreferences:(id)sender;
- (IBAction)closeTab:(id)sender;

@end
