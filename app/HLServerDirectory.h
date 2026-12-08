//
//  HLServerDirectory.h - Bookmarks and trackers, shared by every connect page.
//
//  Bookmarks live in the HLBookmarks default (name, address, login); a bookmark's
//  password, if any, goes in the user's keychain, never in the defaults. Trackers live in
//  HLTrackers (name, address); their server lists (HTRK protocol, port 5498) are fetched
//  on a background thread and kept for the session. Until the user changes the list, it
//  is the public trackers below.
//

#import <Cocoa/Cocoa.h>

// Posted on the main thread when bookmarks, trackers or a tracker's list change.
extern NSString *const HLServerDirectoryDidChangeNotification;

@interface HLServerDirectory : NSObject {
    NSMutableDictionary *_results;      // tracker address -> NSArray of server dictionaries
    NSMutableDictionary *_errors;       // tracker address -> NSString
    NSMutableSet *_loading;             // tracker addresses being fetched
}

+ (HLServerDirectory *)sharedDirectory;

// The public trackers listed on hlwiki.com (name, address): the starting tracker list,
// and the suggestions in Add Tracker.
+ (NSArray *)publicTrackers;

// "host[:port]" -> host, and the port (dflt when none is given).
+ (NSString *)hostFromAddress:(NSString *)address defaultPort:(unsigned short)dflt port:(unsigned short *)port;

- (NSArray *)bookmarks;
- (void)addBookmarkNamed:(NSString *)name address:(NSString *)address login:(NSString *)login
                password:(NSString *)password;
- (void)removeBookmark:(NSDictionary *)bookmark;
- (NSString *)passwordForBookmark:(NSDictionary *)bookmark;

- (NSArray *)trackers;
- (void)addTrackerNamed:(NSString *)name address:(NSString *)address;
- (void)removeTracker:(NSDictionary *)tracker;
- (void)fetchTracker:(NSDictionary *)tracker;
- (NSArray *)serversForTracker:(NSDictionary *)tracker;     // nil until fetched
- (BOOL)isLoadingTracker:(NSDictionary *)tracker;
- (NSString *)errorForTracker:(NSDictionary *)tracker;          // a sentence, or nil

@end
