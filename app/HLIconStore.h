//
//  HLIconStore.h - User icons from the hlwiki.com community icon archive ("ik0ns").
//
//  Follows the archive's Icon Index page (hlwiki.com/icon-index): one PNG per icon number at
//  <base>/<id>.png (URLs never change, so a fetched icon is cached on disk for good), and a
//  search index at <base>/ik0ns.csv (id, text, tags, colors, ...; read by column name).
//  The base is http://hlwiki.com/ik0ns/ (plain HTTP: Leopard's TLS can't reach modern HTTPS)
//  unless the HLIconBaseURL default says otherwise.
//
//  Icons arrive asynchronously: -imageForIconID: returns nil and starts a fetch, and
//  HLIconStoreIconDidLoadNotification is posted when it lands.
//

#import <Cocoa/Cocoa.h>

extern NSString *const HLIconStoreIconDidLoadNotification;   // userInfo: @"iconIDs" (NSSet of archive ids)
extern NSString *const HLIconStoreIndexDidLoadNotification;

// User list geometry shared by every place that draws a user row.
#define HL_USER_ROW_HEIGHT   18.0
#define HL_NAME_OFFSET       33.0    // names start here, past the emblem most banners have
#define HL_NAME_SAMPLE_WIDTH 90      // how much of the icon behind a name decides its color

// One row of the icon index.
@interface HLIconInfo : NSObject {
    int _iconID;
    NSString *_text;
    NSArray *_tags;
    NSArray *_colors;
    NSArray *_words;
    BOOL _nsfw;
}
- (int)iconID;
- (NSString *)text;
- (NSArray *)tags;
- (NSArray *)colors;
- (BOOL)isNSFW;
- (NSString *)summary;      // lettering in quotes, then tags, for display
- (BOOL)matchesWords:(NSArray *)queryWords;
@end

@interface HLIconStore : NSObject {
    NSString *_baseURL;             // ends with '/'
    NSString *_cacheDir;
    NSMutableDictionary *_images;   // NSNumber(archive id) -> NSImage
    NSMutableDictionary *_dark;     // NSNumber(archive id) -> NSNumber(BOOL): name drawn white
    NSMutableDictionary *_missing;  // NSNumber(archive id) -> NSDate to retry after
    NSMutableArray *_queue;         // NSNumber(archive id), newest last
    NSMutableArray *_fetches;       // fetches in flight
    NSMutableDictionary *_index;    // NSNumber(archive id) -> HLIconInfo
    NSArray *_indexIDs;             // NSNumber, sorted
    id _indexFetch;
    BOOL _indexLoaded;
    BOOL _notifyScheduled;
    NSMutableSet *_justLoaded;
}

+ (HLIconStore *)sharedStore;

// The icon number on the wire is 16 bits; the archive names 0xFFFF "-1".
+ (int)archiveIDForIconID:(unsigned short)iconID;
+ (unsigned short)iconIDForArchiveID:(int)archiveID;

- (NSImage *)imageForIconID:(unsigned short)iconID;     // nil while loading or when there is none
- (NSImage *)imageForArchiveID:(int)archiveID;
- (BOOL)isDarkBehindNameForArchiveID:(int)archiveID;    // the name over it reads better in white
- (NSColor *)listBackground;                            // #D8D8D8, as the Icon Index assumes

// The search index: loaded from the disk copy, refreshed from the site at most once a day.
- (void)loadIndex;
- (BOOL)indexLoaded;
- (HLIconInfo *)infoForArchiveID:(int)archiveID;
// Archive ids (NSNumber) matching a search the way the gallery does; all of them for "".
- (NSArray *)archiveIDsMatching:(NSString *)query showNSFW:(BOOL)showNSFW;

// Draws an icon the way a user list does: at its own size from the left edge, centered
// vertically, shrunk to the row height if taller, clipped to rect. Works in flipped views.
+ (void)drawIcon:(NSImage *)image inRect:(NSRect)rect fraction:(CGFloat)fraction;

// Draws a whole user row: icon, then the name over it at HL_NAME_OFFSET in the color that
// reads best (admins red, away users faded).
+ (void)drawUserRowInRect:(NSRect)rect iconID:(unsigned short)iconID name:(NSString *)name
                    admin:(BOOL)admin away:(BOOL)away;

@end
