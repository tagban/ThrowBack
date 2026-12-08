//
//  HLConnectPane.h - A server tab before it connects: a sidebar (Connect: Address and
//  Bookmarks; Trackers: each tracker, then Add Tracker) beside a connect form or a list
//  of servers.
//

#import "HLPane.h"

@interface HLConnectPane : HLPane {
    NSTableView *_sources;
    NSUInteger _source;                 // the selected source, as selectSource: counts them
    NSButton *_removeTracker;
    NSView *_form;                      // Address
    NSTextField *_address, *_login, *_nick;
    NSSecureTextField *_password;
    NSView *_listView;                  // Bookmarks or a tracker
    NSTableView *_list;
    NSSearchField *_search;
    NSTextField *_status;
    NSButton *_connect, *_refresh, *_removeBookmark;
    NSArray *_shown;
    NSView *_trackerForm;               // the Add Tracker sheet's fields
    NSTextField *_trackerName;
    NSComboBox *_trackerAddress;        // suggests the public trackers
}

// 0 Address, 1 Bookmarks, 2... trackers.
- (void)selectSource:(NSUInteger)index;

- (IBAction)connect:(id)sender;
- (IBAction)addBookmark:(id)sender;
- (IBAction)removeBookmark:(id)sender;
- (IBAction)addTracker:(id)sender;
- (IBAction)removeTracker:(id)sender;
- (IBAction)refresh:(id)sender;
- (IBAction)filter:(id)sender;

@end
