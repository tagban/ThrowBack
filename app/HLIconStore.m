//
//  HLIconStore.m - User icons from the hlwiki.com community icon archive.
//

#import "HLIconStore.h"
#include <limits.h>

NSString *const HLIconStoreIconDidLoadNotification = @"HLIconStoreIconDidLoad";
NSString *const HLIconStoreIndexDidLoadNotification = @"HLIconStoreIndexDidLoad";

#define DEFAULT_BASE_URL    @"http://hlwiki.com/ik0ns/"
#define MAX_FETCHES         4
#define MAX_QUEUED          400
#define RETRY_SECONDS       300.0
#define INDEX_MAX_AGE       (24.0 * 60.0 * 60.0)
#define INDEX_FETCH_ID      INT_MIN

static NSString *const kPunctuation = @"\"'.,!?:;()-*";

// Lowercase words, split on white space, punctuation trimmed off the ends (the Icon Index rule).
static NSArray *search_words(NSString *text)
{
    static NSCharacterSet *punct;
    NSMutableArray *out = [NSMutableArray array];

    if (!punct)
        punct = [[NSCharacterSet characterSetWithCharactersInString:kPunctuation] retain];
    for (NSString *w in [[text lowercaseString] componentsSeparatedByCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        w = [w stringByTrimmingCharactersInSet:punct];
        if ([w length])
            [out addObject:w];
    }
    return out;
}

static NSArray *split_list(NSString *field)
{
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *s in [field componentsSeparatedByString:@";"]) {
        s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([s length])
            [out addObject:s];
    }
    return out;
}

static BOOL all_digits(NSString *s)
{
    NSUInteger i, n = [s length];
    if (n == 0)
        return NO;
    for (i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9')
            return NO;
    }
    return YES;
}

// RFC 4180: quoted fields, doubled quotes, commas and line breaks inside quotes.
static NSArray *parse_csv(NSString *text)
{
    NSUInteger n = [text length], i;
    unichar *buf = (unichar *)malloc((n ? n : 1) * sizeof(unichar));
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray *row = [NSMutableArray array];
    NSMutableString *field = [NSMutableString string];
    BOOL quoted = NO;

    if (!buf)
        return rows;
    [text getCharacters:buf];
    for (i = 0; i < n; i++) {
        unichar c = buf[i];
        if (quoted) {
            if (c == '"' && i + 1 < n && buf[i + 1] == '"') {
                [field appendString:@"\""];
                i++;
            } else if (c == '"') {
                quoted = NO;
            } else {
                [field appendFormat:@"%C", c];
            }
        } else if (c == '"') {
            quoted = YES;
        } else if (c == ',') {
            [row addObject:[[field copy] autorelease]];
            [field setString:@""];
        } else if (c == '\n' || c == '\r') {
            if (c == '\r' && i + 1 < n && buf[i + 1] == '\n')
                i++;
            [row addObject:[[field copy] autorelease]];
            [field setString:@""];
            [rows addObject:row];
            row = [NSMutableArray array];
        } else {
            [field appendFormat:@"%C", c];
        }
    }
    if ([field length] || [row count]) {
        [row addObject:[[field copy] autorelease]];
        [rows addObject:row];
    }
    free(buf);
    return rows;
}

#pragma mark - HLIconInfo

@interface HLIconInfo ()
- (id)initWithID:(int)iconID text:(NSString *)text tags:(NSArray *)tags colors:(NSArray *)colors;
- (void)dealloc;
@end

@implementation HLIconInfo

- (id)initWithID:(int)iconID text:(NSString *)text tags:(NSArray *)tags colors:(NSArray *)colors
{
    NSMutableArray *words;

    if (!(self = [super init]))
        return nil;
    _iconID = iconID;
    _text = [text copy];
    _tags = [tags copy];
    _colors = [colors copy];
    words = [NSMutableArray arrayWithArray:search_words(text)];
    for (NSString *t in tags) {
        [words addObjectsFromArray:search_words(t)];
        if ([t caseInsensitiveCompare:@"nsfw"] == NSOrderedSame)
            _nsfw = YES;
    }
    for (NSString *c in colors)
        [words addObjectsFromArray:search_words(c)];
    _words = [words copy];
    return self;
}

- (void)dealloc
{
    [_text release];
    [_tags release];
    [_colors release];
    [_words release];
    [super dealloc];
}

- (int)iconID         { return _iconID; }
- (NSString *)text    { return _text; }
- (NSArray *)tags     { return _tags; }
- (NSArray *)colors   { return _colors; }
- (BOOL)isNSFW        { return _nsfw; }

- (NSString *)summary
{
    NSMutableArray *parts = [NSMutableArray array];
    if ([_text length])
        [parts addObject:[NSString stringWithFormat:@"“%@”", _text]];
    if ([_tags count])
        [parts addObject:[_tags componentsJoinedByString:@", "]];
    return [parts componentsJoinedByString:@"  "];
}

// Every query word must start one of the icon's words ("eye" finds "eyes"; "red" not "tired").
- (BOOL)matchesWords:(NSArray *)queryWords
{
    for (NSString *q in queryWords) {
        BOOL found = NO;
        for (NSString *w in _words) {
            if ([w hasPrefix:q]) {
                found = YES;
                break;
            }
        }
        if (!found)
            return NO;
    }
    return [queryWords count] > 0;
}
@end

#pragma mark - HLIconFetch

// One HTTP request (an icon, or the index), as an NSURLConnection delegate.
@interface HLIconFetch : NSObject {
@public
    HLIconStore *store;     // not retained: the store lives for the whole run
    int archiveID;
    NSURLConnection *conn;
    NSMutableData *data;
    NSInteger status;
    NSString *lastModified;
}
@end

@interface HLIconStore ()
- (void)fetchFinished:(HLIconFetch *)fetch ok:(BOOL)ok;
- (void)indexFetchFinished:(HLIconFetch *)fetch ok:(BOOL)ok;
@end

@interface HLIconFetch ()
- (void)dealloc;
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response;
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d;
- (void)connectionDidFinishLoading:(NSURLConnection *)c;
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error;
- (NSCachedURLResponse *)connection:(NSURLConnection *)c willCacheResponse:(NSCachedURLResponse *)r;
@end

@implementation HLIconFetch

- (void)dealloc
{
    [conn release];
    [data release];
    [lastModified release];
    [super dealloc];
}

- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response
{
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        status = [http statusCode];
        [lastModified release];
        lastModified = [[[http allHeaderFields] objectForKey:@"Last-Modified"] copy];
    }
    [data setLength:0];
}

- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d
{
    [data appendData:d];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)c
{
    [store fetchFinished:self ok:YES];
}

- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error
{
    [store fetchFinished:self ok:NO];
}

- (NSCachedURLResponse *)connection:(NSURLConnection *)c willCacheResponse:(NSCachedURLResponse *)r
{
    return nil;     // we keep our own disk cache
}
@end

#pragma mark - HLIconStore

@interface HLIconStore ()
- (id)init;
- (NSString *)pathForArchiveID:(int)archiveID;
- (BOOL)measureDark:(NSBitmapImageRep *)rep;
- (BOOL)installData:(NSData *)data forArchiveID:(int)archiveID;
- (void)postLoaded;
- (void)noteLoaded:(int)archiveID;
- (BOOL)isFetching:(int)archiveID;
- (void)pump;
- (void)enqueue:(int)archiveID;
- (NSString *)indexPath;
- (NSString *)indexDatePath;
- (NSUInteger)installIndexData:(NSData *)data;
- (void)pruneCache;
@end

@implementation HLIconStore

+ (HLIconStore *)sharedStore
{
    static HLIconStore *shared;
    if (!shared)
        shared = [[HLIconStore alloc] init];
    return shared;
}

+ (int)archiveIDForIconID:(unsigned short)iconID
{
    return iconID == 0xFFFF ? -1 : (int)iconID;
}

+ (unsigned short)iconIDForArchiveID:(int)archiveID
{
    return archiveID < 0 ? 0xFFFF : (unsigned short)archiveID;
}

- (id)init
{
    NSString *base, *caches, *bundleID;
    NSArray *dirs;

    if (!(self = [super init]))
        return nil;
    base = [[NSUserDefaults standardUserDefaults] stringForKey:@"HLIconBaseURL"];
    if (![base length])
        base = DEFAULT_BASE_URL;
    if (![base hasSuffix:@"/"])
        base = [base stringByAppendingString:@"/"];
    _baseURL = [base copy];

    dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    caches = [dirs count] ? [dirs objectAtIndex:0] : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (![bundleID length])
        bundleID = @"io.github.tagban.throwback-client";
    _cacheDir = [[[caches stringByAppendingPathComponent:bundleID] stringByAppendingPathComponent:@"ik0ns"] copy];
    [[NSFileManager defaultManager] createDirectoryAtPath:_cacheDir withIntermediateDirectories:YES
                                               attributes:nil error:NULL];

    _images = [[NSMutableDictionary alloc] init];
    _dark = [[NSMutableDictionary alloc] init];
    _missing = [[NSMutableDictionary alloc] init];
    _queue = [[NSMutableArray alloc] init];
    _fetches = [[NSMutableArray alloc] init];
    _index = [[NSMutableDictionary alloc] init];
    _indexIDs = [[NSArray alloc] init];
    _justLoaded = [[NSMutableSet alloc] init];
    return self;
}

- (NSColor *)listBackground
{
    return [NSColor colorWithDeviceRed:0xD8 / 255.0 green:0xD8 / 255.0 blue:0xD8 / 255.0 alpha:1.0];
}

- (NSString *)pathForArchiveID:(int)archiveID
{
    return [_cacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.png", archiveID]];
}

#pragma mark Icons

// Average brightness (Rec. 601) of the strip a name covers, with transparency and anything
// past a narrow icon's edge showing the list background: below half, the name goes white.
- (BOOL)measureDark:(NSBitmapImageRep *)rep
{
    NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], x, y, end = (NSInteger)HL_NAME_OFFSET + HL_NAME_SAMPLE_WIDTH;
    NSBitmapImageRep *canvas;
    NSGraphicsContext *ctx;
    unsigned char *px;
    NSInteger bpr;
    double total = 0.0;

    if (w <= 0 || h <= 0)
        return NO;
    canvas = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:end pixelsHigh:h
                                                  bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                       isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                    bytesPerRow:0 bitsPerPixel:32];
    if (!canvas)
        return NO;
    ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:canvas];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    [[self listBackground] set];
    NSRectFill(NSMakeRect(0, 0, end, h));
    [ctx setImageInterpolation:NSImageInterpolationNone];
    [rep drawInRect:NSMakeRect(0, 0, w, h)];
    [ctx flushGraphics];
    [NSGraphicsContext restoreGraphicsState];

    px = [canvas bitmapData];
    bpr = [canvas bytesPerRow];
    for (y = 0; y < h; y++) {
        const unsigned char *row = px + y * bpr;
        for (x = (NSInteger)HL_NAME_OFFSET; x < end; x++)
            total += 0.299 * row[x * 4] + 0.587 * row[x * 4 + 1] + 0.114 * row[x * 4 + 2];
    }
    [canvas release];
    return total / (255.0 * (double)(h * HL_NAME_SAMPLE_WIDTH)) < 0.5;
}

- (BOOL)installData:(NSData *)data forArchiveID:(int)archiveID
{
    NSBitmapImageRep *rep = data ? [NSBitmapImageRep imageRepWithData:data] : nil;
    NSNumber *key = [NSNumber numberWithInt:archiveID];
    NSImage *image;
    NSSize size;

    if (!rep || [rep pixelsWide] <= 0 || [rep pixelsHigh] <= 0)
        return NO;
    // Pixels, not points: some PNGs carry a resolution that would rescale them.
    size = NSMakeSize([rep pixelsWide], [rep pixelsHigh]);
    [rep setSize:size];
    image = [[[NSImage alloc] initWithSize:size] autorelease];
    [image addRepresentation:rep];
    [_images setObject:image forKey:key];
    [_dark setObject:[NSNumber numberWithBool:[self measureDark:rep]] forKey:key];
    [_missing removeObjectForKey:key];
    return YES;
}

- (void)postLoaded
{
    NSSet *ids = [[_justLoaded copy] autorelease];
    _notifyScheduled = NO;
    [_justLoaded removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:HLIconStoreIconDidLoadNotification
                                                        object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:ids
                                                                                           forKey:@"iconIDs"]];
}

- (void)noteLoaded:(int)archiveID
{
    [_justLoaded addObject:[NSNumber numberWithInt:archiveID]];
    if (!_notifyScheduled) {
        _notifyScheduled = YES;
        [self performSelector:@selector(postLoaded) withObject:nil afterDelay:0.15];
    }
}

- (BOOL)isFetching:(int)archiveID
{
    for (HLIconFetch *f in _fetches)
        if (f->archiveID == archiveID)
            return YES;
    return NO;
}

- (void)pump
{
    while ([_fetches count] < MAX_FETCHES && [_queue count]) {
        NSNumber *key = [[[_queue lastObject] retain] autorelease];
        int archiveID = [key intValue];
        NSURL *url;
        NSURLRequest *req;
        HLIconFetch *f;

        [_queue removeLastObject];
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%d.png", _baseURL, archiveID]];
        if (!url)
            continue;
        req = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                           timeoutInterval:30.0];
        f = [[[HLIconFetch alloc] init] autorelease];
        f->store = self;
        f->archiveID = archiveID;
        f->data = [[NSMutableData alloc] init];
        [_fetches addObject:f];
        f->conn = [[NSURLConnection alloc] initWithRequest:req delegate:f];
        if (!f->conn) {
            [_fetches removeObject:f];
            [_missing setObject:[NSDate dateWithTimeIntervalSinceNow:RETRY_SECONDS] forKey:key];
        }
    }
}

- (void)enqueue:(int)archiveID
{
    NSNumber *key = [NSNumber numberWithInt:archiveID];

    if ([self isFetching:archiveID])
        return;
    // Newest requests first: what's on screen now matters more than what scrolled past.
    [_queue removeObject:key];
    [_queue addObject:key];
    while ([_queue count] > MAX_QUEUED)
        [_queue removeObjectAtIndex:0];
    [self pump];
}

- (NSImage *)imageForArchiveID:(int)archiveID
{
    NSNumber *key = [NSNumber numberWithInt:archiveID];
    NSImage *image = [_images objectForKey:key];
    NSDate *retry;
    NSString *path;

    if (image)
        return image;
    retry = [_missing objectForKey:key];
    if (retry && [retry timeIntervalSinceNow] > 0)
        return nil;
    path = [self pathForArchiveID:archiveID];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        if ([self installData:[NSData dataWithContentsOfFile:path] forArchiveID:archiveID])
            return [_images objectForKey:key];
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    }
    [self enqueue:archiveID];
    return nil;
}

- (NSImage *)imageForIconID:(unsigned short)iconID
{
    return [self imageForArchiveID:[HLIconStore archiveIDForIconID:iconID]];
}

- (BOOL)isDarkBehindNameForArchiveID:(int)archiveID
{
    return [[_dark objectForKey:[NSNumber numberWithInt:archiveID]] boolValue];
}

- (void)fetchFinished:(HLIconFetch *)f ok:(BOOL)ok
{
    NSNumber *key = [NSNumber numberWithInt:f->archiveID];

    [[f retain] autorelease];
    if (f->archiveID == INDEX_FETCH_ID) {
        [self indexFetchFinished:f ok:ok];
        return;
    }
    [_fetches removeObject:f];
    if (ok && f->status == 200 && [self installData:f->data forArchiveID:f->archiveID]) {
        [f->data writeToFile:[self pathForArchiveID:f->archiveID] atomically:YES];
        [self noteLoaded:f->archiveID];
    } else if (ok && f->status == 404) {
        [_missing setObject:[NSDate distantFuture] forKey:key];     // no such icon, this run
    } else {
        [_missing setObject:[NSDate dateWithTimeIntervalSinceNow:RETRY_SECONDS] forKey:key];
    }
    [self pump];
}

#pragma mark Index

- (NSString *)indexPath
{
    return [_cacheDir stringByAppendingPathComponent:@"ik0ns.csv"];
}

- (NSString *)indexDatePath
{
    return [_cacheDir stringByAppendingPathComponent:@"ik0ns.csv.last-modified"];
}

- (BOOL)indexLoaded
{
    return _indexLoaded;
}

- (NSUInteger)installIndexData:(NSData *)data
{
    NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    NSArray *rows, *header;
    NSUInteger cID, cText, cTags, cColors, i, n;
    NSMutableDictionary *index;
    NSArray *ids;

    if (!text)
        return 0;
    rows = parse_csv(text);
    if ([rows count] < 2)
        return 0;
    header = [rows objectAtIndex:0];
    cID = [header indexOfObject:@"id"];
    cText = [header indexOfObject:@"text"];
    cTags = [header indexOfObject:@"tags"];
    cColors = [header indexOfObject:@"colors"];
    if (cID == NSNotFound)
        return 0;
    index = [NSMutableDictionary dictionaryWithCapacity:[rows count]];
    n = [rows count];
    for (i = 1; i < n; i++) {
        NSArray *row = [rows objectAtIndex:i];
        NSString *idText;
        NSScanner *scan;
        int iconID;
        HLIconInfo *info;

        if (cID >= [row count])
            continue;
        idText = [[row objectAtIndex:cID] stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceCharacterSet]];
        scan = [NSScanner scannerWithString:idText];
        if (![scan scanInt:&iconID] || ![scan isAtEnd])
            continue;
        info = [[HLIconInfo alloc] initWithID:iconID
                                         text:cText < [row count] ? [row objectAtIndex:cText] : @""
                                         tags:split_list(cTags < [row count] ? [row objectAtIndex:cTags] : @"")
                                       colors:split_list(cColors < [row count] ? [row objectAtIndex:cColors] : @"")];
        [index setObject:info forKey:[NSNumber numberWithInt:iconID]];
        [info release];
    }
    if (![index count])
        return 0;
    ids = [[index allKeys] sortedArrayUsingSelector:@selector(compare:)];
    [_index release];
    _index = [index retain];
    [_indexIDs release];
    _indexIDs = [ids retain];
    _indexLoaded = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:HLIconStoreIndexDidLoadNotification object:self];
    return [index count];
}

// Removed icons (the archive drops a few on purpose) go from the disk cache too.
- (void)pruneCache
{
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *name in [fm contentsOfDirectoryAtPath:_cacheDir error:NULL]) {
        NSScanner *scan;
        int iconID;
        if (![[name pathExtension] isEqualToString:@"png"])
            continue;
        scan = [NSScanner scannerWithString:[name stringByDeletingPathExtension]];
        if (![scan scanInt:&iconID] || ![scan isAtEnd])
            continue;
        if (![_index objectForKey:[NSNumber numberWithInt:iconID]]) {
            [fm removeItemAtPath:[_cacheDir stringByAppendingPathComponent:name] error:NULL];
            [_images removeObjectForKey:[NSNumber numberWithInt:iconID]];
        }
    }
}

- (void)loadIndex
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attrs;
    NSDate *modified;
    NSMutableURLRequest *req;
    NSString *since;
    HLIconFetch *f;

    if (_indexFetch)
        return;
    if (!_indexLoaded && [fm fileExistsAtPath:[self indexPath]])
        [self installIndexData:[NSData dataWithContentsOfFile:[self indexPath]]];
    attrs = [fm attributesOfItemAtPath:[self indexPath] error:NULL];
    modified = [attrs fileModificationDate];
    if (_indexLoaded && modified && -[modified timeIntervalSinceNow] < INDEX_MAX_AGE)
        return;     // fresh enough: the site asks for once a day at most

    req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[_baseURL stringByAppendingString:@"ik0ns.csv"]]
                                  cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                              timeoutInterval:60.0];
    since = [NSString stringWithContentsOfFile:[self indexDatePath] encoding:NSUTF8StringEncoding error:NULL];
    if (_indexLoaded && [since length])
        [req setValue:since forHTTPHeaderField:@"If-Modified-Since"];
    f = [[[HLIconFetch alloc] init] autorelease];
    f->store = self;
    f->archiveID = INDEX_FETCH_ID;
    f->data = [[NSMutableData alloc] init];
    f->conn = [[NSURLConnection alloc] initWithRequest:req delegate:f];
    if (f->conn)
        _indexFetch = [f retain];
}

- (void)indexFetchFinished:(HLIconFetch *)f ok:(BOOL)ok
{
    NSFileManager *fm = [NSFileManager defaultManager];

    if (ok && f->status == 200 && [self installIndexData:f->data] > 0) {
        [f->data writeToFile:[self indexPath] atomically:YES];
        if (f->lastModified)
            [f->lastModified writeToFile:[self indexDatePath] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        if ([_index count] > 1000)      // a sane list, not a truncated one
            [self pruneCache];
    } else if (ok && f->status == 304) {
        [fm setAttributes:[NSDictionary dictionaryWithObject:[NSDate date] forKey:NSFileModificationDate]
             ofItemAtPath:[self indexPath] error:NULL];
    }
    [_indexFetch release];
    _indexFetch = nil;
}

- (HLIconInfo *)infoForArchiveID:(int)archiveID
{
    return [_index objectForKey:[NSNumber numberWithInt:archiveID]];
}

- (NSArray *)archiveIDsMatching:(NSString *)query showNSFW:(BOOL)showNSFW
{
    NSString *q = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *out = [NSMutableArray array];
    BOOL digits = all_digits(q);
    NSArray *words = digits ? nil : search_words(q);

    if (!digits && [q length] && ![words count])
        return out;
    for (NSNumber *key in _indexIDs) {
        HLIconInfo *info = [_index objectForKey:key];
        if ([info isNSFW] && !showNSFW)
            continue;
        if ([q length] == 0)
            [out addObject:key];
        else if (digits) {
            if ([[key stringValue] hasPrefix:q])
                [out addObject:key];
        } else if ([info matchesWords:words])
            [out addObject:key];
    }
    return out;
}

#pragma mark Drawing

+ (void)drawIcon:(NSImage *)image inRect:(NSRect)rect fraction:(CGFloat)fraction
{
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    NSSize size = [image size];
    NSRect dst;
    CGFloat scale = 1.0;

    if (!image || size.width <= 0 || size.height <= 0)
        return;
    if (size.height > NSHeight(rect))
        scale = NSHeight(rect) / size.height;
    dst.size = NSMakeSize(floor(size.width * scale), floor(size.height * scale));
    dst.origin = NSMakePoint(NSMinX(rect), floor(NSMinY(rect) + (NSHeight(rect) - dst.size.height) / 2.0));

    [ctx saveGraphicsState];
    NSRectClip(rect);
    if ([ctx isFlipped]) {
        // NSImage draws upside down in flipped views on 10.5; flip around the icon's rect.
        NSAffineTransform *t = [NSAffineTransform transform];
        [t translateXBy:0.0 yBy:NSMaxY(dst) + NSMinY(dst)];
        [t scaleXBy:1.0 yBy:-1.0];
        [t concat];
    }
    [ctx setImageInterpolation:scale < 1.0 ? NSImageInterpolationHigh : NSImageInterpolationNone];
    [image drawInRect:dst fromRect:NSMakeRect(0, 0, size.width, size.height)
            operation:NSCompositeSourceOver fraction:fraction];
    [ctx restoreGraphicsState];
}

+ (void)drawUserRowInRect:(NSRect)rect iconID:(unsigned short)iconID name:(NSString *)name
                    admin:(BOOL)admin away:(BOOL)away
{
    HLIconStore *store = [HLIconStore sharedStore];
    int archiveID = [HLIconStore archiveIDForIconID:iconID];
    NSImage *icon = [store imageForArchiveID:archiveID];
    BOOL dark = icon && [store isDarkBehindNameForArchiveID:archiveID];
    NSColor *color;
    NSFont *font = [NSFont boldSystemFontOfSize:11.0];
    NSDictionary *attrs;
    NSSize textSize;
    NSRect textRect;

    [self drawIcon:icon inRect:rect fraction:away ? 0.55 : 1.0];
    if (admin)
        color = dark ? [NSColor colorWithDeviceRed:1.0 green:0.50 blue:0.50 alpha:1.0]
                     : [NSColor colorWithDeviceRed:0.80 green:0.05 blue:0.05 alpha:1.0];
    else
        color = dark ? [NSColor whiteColor] : [NSColor blackColor];
    if (away)
        color = [color colorWithAlphaComponent:0.55];
    attrs = [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName,
             color, NSForegroundColorAttributeName, nil];
    textSize = [name sizeWithAttributes:attrs];
    textRect = NSMakeRect(NSMinX(rect) + HL_NAME_OFFSET,
                          floor(NSMinY(rect) + (NSHeight(rect) - textSize.height) / 2.0),
                          MAX(0.0, NSWidth(rect) - HL_NAME_OFFSET - 2.0), textSize.height);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(rect);
    [name drawInRect:textRect withAttributes:attrs];
    [NSGraphicsContext restoreGraphicsState];
}

@end
