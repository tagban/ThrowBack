//
//  HLTransfer.h - One file download or upload over a server's transfer port (base + 1):
//  the HTXF greeting, then a flattened file object (INFO, DATA and, on a Mac, MACR forks).
//  Runs on its own thread; HLTransferDidChangeNotification arrives on the main thread.
//

#import <Foundation/Foundation.h>

extern NSString *const HLTransferDidChangeNotification;     // object: the transfer

typedef enum {
    HLTransferWaiting = 0,      // asked the server, no reference number yet
    HLTransferConnecting,
    HLTransferRunning,
    HLTransferDone,
    HLTransferFailed,
    HLTransferCancelled
} HLTransferState;

@interface HLTransfer : NSObject <NSCopying> {
    BOOL _upload;
    NSString *_name;            // the file's name on the server
    NSString *_server;          // for display
    NSString *_localPath;
    NSString *_host;
    unsigned short _port;       // the transfer port
    unsigned _ref;
    unsigned long long _total;  // bytes on the wire, headers included
    unsigned long long _done;
    HLTransferState _state;
    NSString *_message;         // why it failed
    int _fd;
    BOOL _cancelled;
    NSDate *_started;
    NSDate *_lastPost;
    NSData *_infoFork;          // uploads: built before starting
    unsigned long long _dataSize, _rsrcSize;
    unsigned _type, _creator;   // downloads: from the INFO fork
}

// A download into localPath (a new file; the name is final).
- (id)initDownloadOf:(NSString *)name server:(NSString *)server toPath:(NSString *)localPath;
// An upload of localPath as name. Returns nil when the file can't be read.
- (id)initUploadOf:(NSString *)localPath as:(NSString *)name server:(NSString *)server;

// The total size on the wire for an upload's request (field 108).
- (unsigned long long)uploadSize;

// Once the server replied with a reference number (and, for downloads, the size).
- (void)startWithHost:(NSString *)host port:(unsigned short)port ref:(unsigned)ref
                 size:(unsigned long long)size;
- (void)failWithMessage:(NSString *)message;   // the request itself was refused
- (void)cancel;

- (BOOL)isUpload;
- (NSString *)name;
- (NSString *)server;
- (NSString *)localPath;
- (HLTransferState)state;
- (BOOL)isActive;
- (unsigned long long)total;
- (unsigned long long)done;
- (double)bytesPerSecond;
- (NSString *)message;

@end
