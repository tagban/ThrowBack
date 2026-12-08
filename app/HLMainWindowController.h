//
//  HLMainWindowController.h - ThrowBack's one window: a toolbar, a tab for each server
//  (and for each new connection), the selected server's content, and the Transfers panel
//  along the bottom.
//

#import <Cocoa/Cocoa.h>

@class HLSession;
@class HLTabBar;

@interface HLMainWindowController : NSWindowController {
    HLTabBar *_tabBar;
    NSView *_contentBox;
    NSView *_transfersBox;
    BOOL _transfersShown;
    NSMutableArray *_sessions;          // HLSession, in tab order
    HLSession *_current;                // not retained (in _sessions)
}

+ (HLMainWindowController *)sharedController;

- (NSArray *)sessions;
- (HLSession *)currentSession;
- (HLSession *)newSession;              // a new connect tab, selected
- (void)selectSession:(HLSession *)session;
- (void)sessionChanged:(HLSession *)session;
- (void)closeSession:(HLSession *)session;
- (BOOL)isBusy;                         // a sheet is up: tabs stay put until it ends

// Connect in the current tab if it is still a connect page, else in a new tab.
- (void)openAddress:(NSString *)address login:(NSString *)login password:(NSString *)password;
- (void)openBookmark:(NSDictionary *)bookmark;

- (IBAction)newTab:(id)sender;
- (IBAction)showConnect:(id)sender;            // the Address form, in this tab if it can
- (IBAction)showBookmarks:(id)sender;
- (IBAction)addTracker:(id)sender;              // the Add Tracker sheet, on a connect page
- (IBAction)closeTab:(id)sender;
- (IBAction)selectNextTab:(id)sender;
- (IBAction)selectPreviousTab:(id)sender;
- (IBAction)toggleTransfers:(id)sender;
- (IBAction)toggleConnection:(id)sender;
- (void)setTransfersShown:(BOOL)shown;

@end
