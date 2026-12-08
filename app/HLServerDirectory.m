//
//  HLServerDirectory.m - Bookmarks and trackers.
//

#import "HLServerDirectory.h"
#import "HLClient.h"
#include "hlconn.h"
#include "hlproto.h"
#include <Security/Security.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

NSString *const HLServerDirectoryDidChangeNotification = @"HLServerDirectoryDidChange";

static NSString *const kBookmarks = @"HLBookmarks";
static NSString *const kTrackers = @"HLTrackers";
static const char kKeychainService[] = "ThrowBack Client";

#define TRACKER_PORT        5498
#define TRACKER_TIMEOUT_MS  15000
#define MAX_SERVERS         20000

#pragma mark - Keychain

static NSString *keychain_account(NSString *login, NSString *address)
{
    return [NSString stringWithFormat:@"%@@%@", login, address];
}

static void keychain_set(NSString *account, NSString *password)
{
    const char *acct = [account UTF8String], *pw = [password UTF8String];
    SecKeychainItemRef item = NULL;

    if (SecKeychainFindGenericPassword(NULL, (UInt32)strlen(kKeychainService), kKeychainService,
                                       (UInt32)strlen(acct), acct, NULL, NULL, &item) == noErr && item) {
        SecKeychainItemModifyAttributesAndData(item, NULL, (UInt32)strlen(pw), pw);
        CFRelease(item);
        return;
    }
    SecKeychainAddGenericPassword(NULL, (UInt32)strlen(kKeychainService), kKeychainService,
                                  (UInt32)strlen(acct), acct, (UInt32)strlen(pw), pw, NULL);
}

static NSString *keychain_get(NSString *account)
{
    const char *acct = [account UTF8String];
    UInt32 len = 0;
    void *data = NULL;
    NSString *pw = nil;

    if (SecKeychainFindGenericPassword(NULL, (UInt32)strlen(kKeychainService), kKeychainService,
                                       (UInt32)strlen(acct), acct, &len, &data, NULL) == noErr && data) {
        pw = [[[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding] autorelease];
        SecKeychainItemFreeContent(NULL, data);
    }
    return pw;
}

static void keychain_delete(NSString *account)
{
    const char *acct = [account UTF8String];
    SecKeychainItemRef item = NULL;

    if (SecKeychainFindGenericPassword(NULL, (UInt32)strlen(kKeychainService), kKeychainService,
                                       (UInt32)strlen(acct), acct, NULL, NULL, &item) == noErr && item) {
        SecKeychainItemDelete(item);
        CFRelease(item);
    }
}

#pragma mark - Tracker client

static NSString *mac_string(const char *p, size_t n)
{
    return [HLClient stringFromHotlineData:[NSData dataWithBytes:p length:n]];
}

static NSString *split_address(NSString *address, unsigned short dflt, unsigned short *port)
{
    return [HLServerDirectory hostFromAddress:address defaultPort:dflt port:port];
}

@interface HLServerDirectory ()
- (id)init;
- (void)changed;
- (void)trackerThread:(NSString *)address;
- (void)trackerDone:(NSDictionary *)result;
- (void)saveBookmarks:(NSArray *)list;
- (void)saveTrackers:(NSArray *)list;
@end

@implementation HLServerDirectory

+ (NSArray *)publicTrackers
{
    static NSArray *list;
    if (!list)
        list = [[NSArray alloc] initWithObjects:
                [NSDictionary dictionaryWithObjectsAndKeys:@"HLTracker", @"name", @"hltracker.com", @"address", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"Preterhuman", @"name",
                 @"tracker.preterhuman.net", @"address", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"VesperNet", @"name", @"tracker.vespernet.net", @"address", nil],
                nil];
    return list;
}

+ (void)initialize
{
    if (self == [HLServerDirectory class])
        [[NSUserDefaults standardUserDefaults] registerDefaults:
         [NSDictionary dictionaryWithObject:[self publicTrackers] forKey:kTrackers]];
}

+ (HLServerDirectory *)sharedDirectory
{
    static HLServerDirectory *shared;
    if (!shared)
        shared = [[HLServerDirectory alloc] init];
    return shared;
}

+ (NSString *)hostFromAddress:(NSString *)address defaultPort:(unsigned short)dflt port:(unsigned short *)port
{
    // "host:port" (an IPv6 address would need brackets; not handled yet).
    NSRange colon = [address rangeOfString:@":" options:NSBackwardsSearch];
    *port = dflt;
    if (colon.location != NSNotFound && [address rangeOfString:@":"].location == colon.location) {
        int p = [[address substringFromIndex:colon.location + 1] intValue];
        if (p > 0 && p < 65536)
            *port = (unsigned short)p;
        return [address substringToIndex:colon.location];
    }
    return address;
}

- (id)init
{
    if (!(self = [super init]))
        return nil;
    _results = [[NSMutableDictionary alloc] init];
    _errors = [[NSMutableDictionary alloc] init];
    _loading = [[NSMutableSet alloc] init];
    return self;
}

- (void)dealloc
{
    [_results release];
    [_errors release];
    [_loading release];
    [super dealloc];
}

- (void)changed
{
    [[NSNotificationCenter defaultCenter] postNotificationName:HLServerDirectoryDidChangeNotification object:self];
}

// Background thread: fetch one tracker's list.
- (void)trackerThread:(NSString *)address
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableArray *servers = [NSMutableArray array];
    NSString *error = nil;
    unsigned short port;
    NSString *host = split_address(address, TRACKER_PORT, &port);
    char err[HL_ERROR_SIZE];
    uint8_t hello[6] = { 'H', 'T', 'R', 'K', 0, 1 }, head[8];
    unsigned total, batch, inBatch = 0;
    struct timeval tv;
    int fd = hl_tcp_connect([host UTF8String], port, TRACKER_TIMEOUT_MS, err);

    if (fd < 0) {
        // Most often the tracker is down: say so rather than "connection timed out".
        if (strstr(err, "timed out") || strstr(err, "refused") || strstr(err, "unreachable"))
            error = [NSString stringWithFormat:@"No answer from %@. The tracker may be offline.", host];
        else
            error = [NSString stringWithFormat:@"Can't reach %@ (%s).", host, err];
        goto done;
    }
    tv.tv_sec = 20;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    if (hl_write_all(fd, hello, sizeof hello) != 0 || hl_read_all(fd, head, 6) != 0 ||
        memcmp(head, "HTRK", 4) != 0) {
        error = [NSString stringWithFormat:@"%@ isn't a Hotline tracker.", host];
        goto done;
    }
    if (hl_read_all(fd, head, 8) != 0) {
        error = [NSString stringWithFormat:@"%@ closed the connection.", host];
        goto done;
    }
    total = hl_get16(head + 4);
    batch = hl_get16(head + 6);
    while ([servers count] < total && [servers count] < MAX_SERVERS) {
        uint8_t rec[10], len;
        char name[256], desc[256];
        unsigned users, sport;
        NSString *addr;

        if (inBatch == batch) {
            // The next batch of the list, with its own header.
            if (hl_read_all(fd, head, 8) != 0)
                break;
            batch = hl_get16(head + 6);
            inBatch = 0;
            if (batch == 0)
                break;
        }
        if (hl_read_all(fd, rec, sizeof rec) != 0 || hl_read_all(fd, &len, 1) != 0 ||
            (len && hl_read_all(fd, name, len) != 0)) {
            error = [NSString stringWithFormat:@"The list from %@ ended early.", host];
            break;
        }
        name[len] = 0;
        users = hl_get16(rec + 6);
        sport = hl_get16(rec + 4);
        addr = [NSString stringWithFormat:@"%u.%u.%u.%u", rec[0], rec[1], rec[2], rec[3]];
        if (sport && sport != 5500)
            addr = [addr stringByAppendingFormat:@":%u", sport];
        {
            NSString *n = mac_string(name, len);
            if (hl_read_all(fd, &len, 1) != 0 || (len && hl_read_all(fd, desc, len) != 0)) {
                error = [NSString stringWithFormat:@"The list from %@ ended early.", host];
                break;
            }
            [servers addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                n, @"name", addr, @"address",
                                [NSNumber numberWithUnsignedInt:users], @"users",
                                mac_string(desc, len), @"description", nil]];
        }
        inBatch++;
    }
done:
    if (fd >= 0)
        close(fd);
    [self performSelectorOnMainThread:@selector(trackerDone:)
                           withObject:[NSDictionary dictionaryWithObjectsAndKeys:address, @"tracker",
                                       servers, @"servers", error, @"error", nil]
                        waitUntilDone:NO];
    [pool release];
}

#pragma mark Bookmarks

- (NSArray *)bookmarks
{
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kBookmarks];
    return a ? a : [NSArray array];
}

- (void)saveBookmarks:(NSArray *)list
{
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kBookmarks];
    [[NSUserDefaults standardUserDefaults] synchronize];   // don't lose them to a crash
    [self changed];
}

- (void)addBookmarkNamed:(NSString *)name address:(NSString *)address login:(NSString *)login
                password:(NSString *)password
{
    NSMutableArray *list = [NSMutableArray arrayWithArray:[self bookmarks]];
    NSDictionary *b;
    NSUInteger i;

    login = login ? login : @"";
    b = [NSDictionary dictionaryWithObjectsAndKeys:[name length] ? name : address, @"name",
         address, @"address", login, @"login", nil];
    for (i = 0; i < [list count]; i++) {
        NSDictionary *old = [list objectAtIndex:i];
        if ([[old objectForKey:@"address"] isEqualToString:address] &&
            [[old objectForKey:@"login"] isEqualToString:login]) {
            [list replaceObjectAtIndex:i withObject:b];
            break;
        }
    }
    if (i == [list count])
        [list addObject:b];
    if ([login length] && [password length])
        keychain_set(keychain_account(login, address), password);
    [self saveBookmarks:list];
}

- (void)removeBookmark:(NSDictionary *)b
{
    NSMutableArray *list = [NSMutableArray arrayWithArray:[self bookmarks]];
    NSString *login = [b objectForKey:@"login"];

    [list removeObject:b];
    if ([login length])
        keychain_delete(keychain_account(login, [b objectForKey:@"address"]));
    [self saveBookmarks:list];
}

- (NSString *)passwordForBookmark:(NSDictionary *)b
{
    NSString *login = [b objectForKey:@"login"];
    NSString *pw = [login length] ? keychain_get(keychain_account(login, [b objectForKey:@"address"])) : nil;
    return pw ? pw : @"";
}

#pragma mark Trackers

- (NSArray *)trackers
{
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kTrackers];
    return a ? a : [NSArray array];
}

- (void)saveTrackers:(NSArray *)list
{
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kTrackers];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self changed];
}

- (void)addTrackerNamed:(NSString *)name address:(NSString *)address
{
    NSMutableArray *list = [NSMutableArray arrayWithArray:[self trackers]];
    [list addObject:[NSDictionary dictionaryWithObjectsAndKeys:[name length] ? name : address, @"name",
                     address, @"address", nil]];
    [self saveTrackers:list];
}

- (void)removeTracker:(NSDictionary *)t
{
    NSMutableArray *list = [NSMutableArray arrayWithArray:[self trackers]];
    [list removeObject:t];
    [_results removeObjectForKey:[t objectForKey:@"address"]];
    [_errors removeObjectForKey:[t objectForKey:@"address"]];
    [self saveTrackers:list];
}

- (void)fetchTracker:(NSDictionary *)tracker
{
    NSString *address = [tracker objectForKey:@"address"];
    if (!address || [_loading containsObject:address])
        return;
    [_loading addObject:address];
    [_errors removeObjectForKey:address];
    [NSThread detachNewThreadSelector:@selector(trackerThread:) toTarget:self withObject:address];
    [self changed];
}

- (void)trackerDone:(NSDictionary *)result
{
    NSString *address = [result objectForKey:@"tracker"];
    NSString *error = [result objectForKey:@"error"];
    NSArray *servers = [[result objectForKey:@"servers"] sortedArrayUsingDescriptors:
                        [NSArray arrayWithObject:[[[NSSortDescriptor alloc] initWithKey:@"users" ascending:NO] autorelease]]];

    [_loading removeObject:address];
    [_results setObject:servers forKey:address];
    if (error)
        [_errors setObject:error forKey:address];
    [self changed];
}

- (NSArray *)serversForTracker:(NSDictionary *)t   { return [_results objectForKey:[t objectForKey:@"address"]]; }
- (BOOL)isLoadingTracker:(NSDictionary *)t          { return [_loading containsObject:[t objectForKey:@"address"]]; }
- (NSString *)errorForTracker:(NSDictionary *)t     { return [_errors objectForKey:[t objectForKey:@"address"]]; }

@end
