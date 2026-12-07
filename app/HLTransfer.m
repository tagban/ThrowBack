//
//  HLTransfer.m - One file download or upload over a server's transfer port.
//

#import "HLTransfer.h"
#import "HLClient.h"
#include "hlconn.h"
#include "hlformat.h"
#include "hlproto.h"

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

NSString *const HLTransferDidChangeNotification = @"HLTransferDidChange";

#define CONNECT_TIMEOUT_MS  15000
#define STALL_SECONDS       60
#define CHUNK               (64 * 1024)
#define MAX_INFO_FORK       (64 * 1024)

@interface HLTransfer ()
- (void)dealloc;
- (id)copyWithZone:(NSZone *)zone;
- (void)changed;
- (void)progress:(NSNumber *)done;
- (void)finished:(NSString *)error;
- (void)note:(unsigned long long)done force:(BOOL)force;
- (NSString *)receive:(int)fd count:(unsigned long long)n into:(int)dest done:(unsigned long long *)done;
- (NSString *)download:(int)fd;
- (NSString *)send:(int)fd file:(const char *)path count:(unsigned long long)n done:(unsigned long long *)done;
- (NSString *)upload:(int)fd;
- (void)run;
@end

// Hotline dates carry no time zone: they are the local wall-clock time (as the original
// server and mobius write them, and as the file list shows them).
static int64_t wall_clock(NSDate *date)
{
    if (!date)
        return 0;
    return (int64_t)[date timeIntervalSince1970] + [[NSTimeZone localTimeZone] secondsFromGMTForDate:date];
}

@implementation HLTransfer

- (id)initDownloadOf:(NSString *)name server:(NSString *)server toPath:(NSString *)localPath
{
    if (!(self = [super init]))
        return nil;
    _name = [name copy];
    _server = [server copy];
    _localPath = [localPath copy];
    _fd = -1;
    return self;
}

- (id)initUploadOf:(NSString *)localPath as:(NSString *)name server:(NSString *)server
{
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:localPath error:NULL];
    NSData *nameData = [HLClient hotlineDataFromString:name];
    NSString *rsrc = [localPath stringByAppendingPathComponent:@"..namedfork/rsrc"];
    struct stat st;
    hl_file_info info;
    NSMutableData *fork;
    NSDate *created, *modified;

    if (!(self = [super init]))
        return nil;
    if (!attrs || ![[attrs fileType] isEqualToString:NSFileTypeRegular]) {
        [self release];
        return nil;
    }
    _upload = YES;
    _name = [name copy];
    _server = [server copy];
    _localPath = [localPath copy];
    _fd = -1;
    _dataSize = [attrs fileSize];
    if (stat([rsrc fileSystemRepresentation], &st) == 0 && st.st_size > 0)
        _rsrcSize = (unsigned long long)st.st_size;
    if (_dataSize > 0xFFFFFFFFull || _rsrcSize > 0xFFFFFFFFull) {
        [self release];     // forks are sized in 32 bits
        return nil;
    }

    memset(&info, 0, sizeof info);
    info.platform = HL_PLATFORM_AMAC;
    info.type = [attrs fileHFSTypeCode];
    info.creator = [attrs fileHFSCreatorCode];
    if (!info.type)
        info.type = HL_FOURCC('B', 'I', 'N', 'A');
    if (!info.creator)
        info.creator = HL_FOURCC('?', '?', '?', '?');
    created = [attrs fileCreationDate];
    modified = [attrs fileModificationDate];
    hl_date_from_unix(wall_clock(created), info.create_date);
    hl_date_from_unix(wall_clock(modified), info.modify_date);
    info.name = (const uint8_t *)[nameData bytes];
    info.name_len = [nameData length];
    fork = [NSMutableData dataWithLength:hl_info_fork_size(&info)];
    hl_build_info_fork((uint8_t *)[fork mutableBytes], [fork length], &info);
    _infoFork = [fork copy];
    _total = [self uploadSize];
    return self;
}

- (void)dealloc
{
    [_name release];
    [_server release];
    [_localPath release];
    [_host release];
    [_message release];
    [_started release];
    [_lastPost release];
    [_infoFork release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    return [self retain];   // table cells hold the live transfer
}

- (unsigned long long)uploadSize
{
    return HL_FILP_HEADER_SIZE + HL_FORK_HEADER_SIZE + [_infoFork length] +
           HL_FORK_HEADER_SIZE + _dataSize + (_rsrcSize ? HL_FORK_HEADER_SIZE + _rsrcSize : 0);
}

- (BOOL)isUpload                    { return _upload; }

- (NSString *)description
{
    static NSString *const names[] = { @"waiting", @"connecting", @"running", @"done", @"failed", @"stopped" };
    NSString *state = (unsigned)_state < sizeof names / sizeof names[0] ? names[_state] : @"?";
    return [NSString stringWithFormat:@"<HLTransfer %@ %@ %@ %llu/%llu%@%@>", _upload ? @"up" : @"down", _name, state,
            _done, _total, _message ? @" " : @"", _message ? _message : @""];
}
- (NSString *)name                  { return _name; }
- (NSString *)server                { return _server; }
- (NSString *)localPath             { return _localPath; }
- (HLTransferState)state            { return _state; }
- (unsigned long long)total         { return _total; }
- (unsigned long long)done          { return _done; }
- (NSString *)message               { return _message; }

- (BOOL)isActive
{
    return _state == HLTransferWaiting || _state == HLTransferConnecting || _state == HLTransferRunning;
}

- (double)bytesPerSecond
{
    NSTimeInterval t = _started ? -[_started timeIntervalSinceNow] : 0;
    return t > 0.5 ? (double)_done / t : 0.0;
}

- (void)changed
{
    [[NSNotificationCenter defaultCenter] postNotificationName:HLTransferDidChangeNotification object:self];
}

- (void)failWithMessage:(NSString *)message
{
    if (![self isActive])
        return;
    _state = HLTransferFailed;
    [_message release];
    _message = [message copy];
    [self changed];
}

- (void)startWithHost:(NSString *)host port:(unsigned short)port ref:(unsigned)ref
                 size:(unsigned long long)size
{
    if (_state != HLTransferWaiting)
        return;
    _host = [host copy];
    _port = port;
    _ref = ref;
    if (!_upload)
        _total = size;
    _state = HLTransferConnecting;
    [self changed];
    [NSThread detachNewThreadSelector:@selector(run) toTarget:self withObject:nil];
}

- (void)cancel
{
    int fd;

    if (![self isActive])
        return;
    @synchronized(self) {
        _cancelled = YES;
        fd = _fd;
    }
    if (fd >= 0)
        shutdown(fd, SHUT_RDWR);
    if (_state == HLTransferWaiting) {
        _state = HLTransferCancelled;
        [self changed];
    }
}

#pragma mark Thread

// Main thread: progress and the end.
- (void)progress:(NSNumber *)done
{
    if (_state == HLTransferConnecting) {
        _state = HLTransferRunning;
        [_started release];
        _started = [[NSDate alloc] init];
    }
    _done = [done unsignedLongLongValue];
    [self changed];
}

- (void)finished:(NSString *)error
{
    BOOL cancelled;

    @synchronized(self) {
        cancelled = _cancelled;
    }
    if (error == nil) {
        _state = HLTransferDone;
        _done = _total;
        if (!_upload && (_type || _creator)) {
            NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
            if (_type)
                [attrs setObject:[NSNumber numberWithUnsignedLong:_type] forKey:NSFileHFSTypeCode];
            if (_creator)
                [attrs setObject:[NSNumber numberWithUnsignedLong:_creator] forKey:NSFileHFSCreatorCode];
            [[NSFileManager defaultManager] setAttributes:attrs ofItemAtPath:_localPath error:NULL];
        }
    } else {
        _state = cancelled ? HLTransferCancelled : HLTransferFailed;
        [_message release];
        _message = [error copy];
        if (!_upload)
            [[NSFileManager defaultManager] removeItemAtPath:_localPath error:NULL];   // no partial files
    }
    [self changed];
}

// Thread: report progress at most a few times a second.
- (void)note:(unsigned long long)done force:(BOOL)force
{
    NSDate *now = [NSDate date];
    if (!force && _lastPost && [now timeIntervalSinceDate:_lastPost] < 0.25)
        return;
    [_lastPost release];
    _lastPost = [now retain];
    [self performSelectorOnMainThread:@selector(progress:)
                           withObject:[NSNumber numberWithUnsignedLongLong:done] waitUntilDone:NO];
}

// Writes all of buf to a file. (hl_write_all is for sockets: it uses send().)
static int file_write_all(int fd, const char *buf, size_t len)
{
    while (len > 0) {
        ssize_t n = write(fd, buf, len);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

static NSString *sys_error(NSString *what)
{
    return [NSString stringWithFormat:@"%@: %s", what, strerror(errno)];
}

// Copies n bytes from the socket into dest (or drops them when dest < 0).
- (NSString *)receive:(int)fd count:(unsigned long long)n into:(int)dest done:(unsigned long long *)done
{
    char *buf = (char *)malloc(CHUNK);
    NSString *err = nil;

    if (!buf)
        return @"out of memory";
    while (n > 0) {
        size_t want = n > CHUNK ? CHUNK : (size_t)n;
        ssize_t got = recv(fd, buf, want, 0);
        if (got == 0) {
            err = @"the server closed the connection early";
            break;
        }
        if (got < 0) {
            if (errno == EINTR)
                continue;
            err = errno == EAGAIN ? @"the transfer stalled" : sys_error(@"receive");
            break;
        }
        if (dest >= 0 && file_write_all(dest, buf, (size_t)got) != 0) {
            err = sys_error(@"write");
            break;
        }
        n -= (unsigned long long)got;
        *done += (unsigned long long)got;
        [self note:*done force:NO];
    }
    free(buf);
    return err;
}

- (NSString *)download:(int)fd
{
    uint8_t head[HL_FILP_HEADER_SIZE], fork[HL_FORK_HEADER_SIZE];
    unsigned forks, i;
    unsigned long long done = 0;
    int dest = -1;
    NSString *err = nil;
    const char *path = [_localPath fileSystemRepresentation];

    if (hl_read_all(fd, head, sizeof head) != 0)
        return @"no file came back";
    if (hl_parse_filp_header(head, &forks) != 0)
        return @"the server sent something other than a file";
    done += sizeof head;
    dest = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (dest < 0)
        return sys_error(@"can't create the file");
    for (i = 0; i < forks && !err; i++) {
        uint32_t type, size;
        if (hl_read_all(fd, fork, sizeof fork) != 0) {
            err = @"the server closed the connection early";
            break;
        }
        done += sizeof fork;
        hl_parse_fork_header(fork, &type, &size);
        if (type == HL_FORK_INFO && size <= MAX_INFO_FORK) {
            NSMutableData *d = [NSMutableData dataWithLength:size];
            hl_file_info info;
            if (size && hl_read_all(fd, [d mutableBytes], size) != 0) {
                err = @"the server closed the connection early";
                break;
            }
            done += size;
            if (hl_parse_info_fork((const uint8_t *)[d bytes], size, &info) == 0) {
                _type = info.type;
                _creator = info.creator;
            }
        } else if (type == HL_FORK_DATA) {
            err = [self receive:fd count:size into:dest done:&done];
        } else if (type == HL_FORK_MACR) {
            // The resource fork, where the disk keeps one (HFS+ does).
            NSString *rsrc = [_localPath stringByAppendingPathComponent:@"..namedfork/rsrc"];
            int r = open([rsrc fileSystemRepresentation], O_WRONLY | O_CREAT | O_TRUNC, 0644);
            err = [self receive:fd count:size into:r done:&done];
            if (r >= 0)
                close(r);
        } else {
            err = [self receive:fd count:size into:-1 done:&done];
        }
    }
    if (close(dest) != 0 && !err)
        err = sys_error(@"write");
    return err;
}

- (NSString *)send:(int)fd file:(const char *)path count:(unsigned long long)n done:(unsigned long long *)done
{
    int src = open(path, O_RDONLY);
    char *buf;
    NSString *err = nil;

    if (src < 0)
        return sys_error(@"can't read the file");
    buf = (char *)malloc(CHUNK);
    while (buf && n > 0) {
        size_t want = n > CHUNK ? CHUNK : (size_t)n;
        ssize_t got = read(src, buf, want);
        if (got < 0 && errno == EINTR)
            continue;
        if (got <= 0) {
            err = @"the file changed while it was being sent";
            break;
        }
        if (hl_write_all(fd, buf, (size_t)got) != 0) {
            err = sys_error(@"send");
            break;
        }
        n -= (unsigned long long)got;
        *done += (unsigned long long)got;
        [self note:*done force:NO];
    }
    if (!buf)
        err = @"out of memory";
    free(buf);
    close(src);
    return err;
}

- (NSString *)upload:(int)fd
{
    uint8_t head[HL_FILP_HEADER_SIZE], fork[HL_FORK_HEADER_SIZE];
    unsigned long long done = 0;
    NSString *err;
    char sink[256];

    hl_build_filp_header(head, _rsrcSize ? 3 : 2);
    hl_build_fork_header(fork, HL_FORK_INFO, (uint32_t)[_infoFork length]);
    if (hl_write_all(fd, head, sizeof head) != 0 || hl_write_all(fd, fork, sizeof fork) != 0 ||
        hl_write_all(fd, [_infoFork bytes], [_infoFork length]) != 0)
        return sys_error(@"send");
    done += sizeof head + sizeof fork + [_infoFork length];
    hl_build_fork_header(fork, HL_FORK_DATA, (uint32_t)_dataSize);
    if (hl_write_all(fd, fork, sizeof fork) != 0)
        return sys_error(@"send");
    done += sizeof fork;
    err = [self send:fd file:[_localPath fileSystemRepresentation] count:_dataSize done:&done];
    if (!err && _rsrcSize) {
        NSString *rsrc = [_localPath stringByAppendingPathComponent:@"..namedfork/rsrc"];
        hl_build_fork_header(fork, HL_FORK_MACR, (uint32_t)_rsrcSize);
        if (hl_write_all(fd, fork, sizeof fork) != 0)
            return sys_error(@"send");
        done += sizeof fork;
        err = [self send:fd file:[rsrc fileSystemRepresentation] count:_rsrcSize done:&done];
    }
    if (err)
        return err;
    // Done sending; wait for the server to close its side, so we know it has everything.
    shutdown(fd, SHUT_WR);
    while (recv(fd, sink, sizeof sink, 0) > 0)
        ;
    return nil;
}

- (void)run
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    char errbuf[HL_ERROR_SIZE];
    uint8_t htxf[HL_HTXF_SIZE];
    NSString *err = nil;
    struct timeval tv;
    BOOL cancelled;
    int fd;

    [self retain];
    fd = hl_tcp_connect([_host UTF8String], _port, CONNECT_TIMEOUT_MS, errbuf);
    @synchronized(self) {
        _fd = fd;
        cancelled = _cancelled;
    }
    if (fd < 0) {
        err = [NSString stringWithFormat:@"Couldn't reach the transfer port: %s", errbuf];
    } else if (cancelled) {
        err = @"Cancelled.";
    } else {
        tv.tv_sec = STALL_SECONDS;
        tv.tv_usec = 0;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
        hl_build_htxf(htxf, _ref, _upload ? (uint32_t)_total : 0);
        if (hl_write_all(fd, htxf, sizeof htxf) != 0)
            err = sys_error(@"send");
        else {
            [self note:0 force:YES];
            err = _upload ? [self upload:fd] : [self download:fd];
        }
    }
    @synchronized(self) {
        if (_fd >= 0)
            close(_fd);
        _fd = -1;
        if (_cancelled)
            err = @"Cancelled.";
    }
    [self performSelectorOnMainThread:@selector(finished:) withObject:err waitUntilDone:YES];
    [self release];
    [pool release];
}

@end
