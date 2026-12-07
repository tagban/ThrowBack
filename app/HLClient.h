//
//  HLClient.h - One connection to a Hotline server, for the Cocoa app.
//
//  Objective-C 2.0 for Mac OS X 10.5 (manual retain/release, no blocks or GCD).
//  The network runs on a background thread (blocking reads in the C core);
//  every delegate call arrives on the main thread.
//

#import <Foundation/Foundation.h>

// A user on the server.
@interface HLUser : NSObject <NSCopying> {
    unsigned short _userID;
    unsigned short _iconID;
    unsigned short _flags;
    NSString *_name;
}
@property (nonatomic, assign) unsigned short userID;
@property (nonatomic, assign) unsigned short iconID;
@property (nonatomic, assign) unsigned short flags;
@property (nonatomic, copy) NSString *name;
- (BOOL)isAway;
- (BOOL)isAdmin;
@end

// A transaction from the server: a reply to a request, or one the server started.
@class HLRequest;
@interface HLTransaction : NSObject {
@public
    unsigned type;
    unsigned txID;
    unsigned error;
    BOOL isReply;
    NSMutableArray *fieldIDs;    // NSNumber
    NSMutableArray *fieldData;   // NSData, same order
    NSString *errorText;         // replies with an error: the server's text (or a generic one)
    HLRequest *request;          // replies: the request this answers
}
- (unsigned)type;
- (BOOL)failed;                  // an error reply
- (NSString *)errorText;
- (HLRequest *)request;
- (NSData *)dataForField:(unsigned)fid;
- (NSArray *)allDataForField:(unsigned)fid;
- (BOOL)hasField:(unsigned)fid;
- (unsigned)intForField:(unsigned)fid defaultValue:(unsigned)dflt;
- (unsigned long long)int64ForField:(unsigned)fid defaultValue:(unsigned long long)dflt;
- (NSString *)stringForField:(unsigned)fid;   // Hotline text -> NSString ("" if absent)
@end

// A request to send. With a target and action, the reply (an HLTransaction, possibly an
// error) is delivered as [target action:reply] on the main thread; the target is retained
// until then or until -cancelRequestsForTarget:.
@interface HLRequest : NSObject {
    unsigned _type;
    NSMutableArray *_fieldIDs;
    NSMutableArray *_fieldData;
    id _target;
    SEL _action;
    id _context;
}
+ (HLRequest *)requestWithType:(unsigned)type;
- (unsigned)type;
- (void)addInt:(unsigned)value forField:(unsigned)fid;          // 2 or 4 bytes, as the protocol wants
- (void)addData:(NSData *)data forField:(unsigned)fid;
- (void)addString:(NSString *)string forField:(unsigned)fid;   // as Hotline text (Mac Roman)
- (void)setTarget:(id)target action:(SEL)action;
- (id)target;
- (SEL)action;
- (void)setContext:(id)context;
- (id)context;
- (NSArray *)fieldIDs;
- (NSArray *)fieldData;
@end

// Access privilege bits (User Access, 354), numbered as in the protocol.
enum {
    HLAccessDeleteFile = 0, HLAccessUploadFile = 1, HLAccessDownloadFile = 2, HLAccessRenameFile = 3,
    HLAccessMoveFile = 4, HLAccessCreateFolder = 5, HLAccessDeleteFolder = 6, HLAccessRenameFolder = 7,
    HLAccessMoveFolder = 8, HLAccessReadChat = 9, HLAccessSendChat = 10, HLAccessOpenChat = 11,
    HLAccessNewsReadArticle = 20, HLAccessNewsPostArticle = 21, HLAccessDisconnectUser = 22,
    HLAccessGetClientInfo = 24, HLAccessUploadAnywhere = 25, HLAccessNewsDeleteArticle = 33,
    HLAccessNewsCreateCategory = 34, HLAccessNewsDeleteCategory = 35, HLAccessNewsCreateFolder = 36,
    HLAccessNewsDeleteFolder = 37
};

typedef enum {
    HLClientDisconnected = 0,
    HLClientConnecting,
    HLClientLoggingIn,
    HLClientWaitingForAgreement,   // the delegate must call -acceptAgreement or -disconnect
    HLClientLoggedIn
} HLClientState;

@class HLClient;

@protocol HLClientDelegate <NSObject>
@optional
- (void)clientDidConnect:(HLClient *)client;                       // handshake done, logging in
- (void)client:(HLClient *)client didReceiveAgreement:(NSString *)text;  // nil text: none to show
- (void)clientDidLogIn:(HLClient *)client;                         // user list received
- (void)client:(HLClient *)client didReceiveChat:(NSString *)line chatID:(unsigned)chatID;
- (void)client:(HLClient *)client userDidJoin:(HLUser *)user;
- (void)client:(HLClient *)client userDidChange:(HLUser *)user oldName:(NSString *)oldName;
- (void)client:(HLClient *)client userDidLeave:(HLUser *)user;
- (void)client:(HLClient *)client didReceivePrivateMessage:(NSString *)text from:(HLUser *)user;
- (void)client:(HLClient *)client didReceiveServerMessage:(NSString *)text;
- (void)client:(HLClient *)client didReceiveNewsPost:(NSString *)text;   // message board (102)
- (void)client:(HLClient *)client didFailWithError:(NSString *)message;  // then disconnected
- (void)clientDidDisconnect:(HLClient *)client;
@end

@interface HLClient : NSObject {
    id<HLClientDelegate> _delegate;      // not retained
    HLClientState _state;
    NSString *_host;
    unsigned short _port;
    NSString *_login;
    NSString *_password;
    NSString *_nick;
    unsigned short _iconID;
    NSString *_serverName;
    unsigned _serverVersion;
    NSMutableArray *_users;              // HLUser, in server order
    NSMutableDictionary *_pending;       // transaction ID -> HLRequest awaiting a reply
    NSData *_access;                     // User Access bits, if the server sent them
    NSTimer *_keepAlive;
    void *_conn;                         // hl_conn *, owned; freed when the reader thread ends
    BOOL _closing;
    NSString *_failure;                  // why the reader stopped, if not by us
}

@property (nonatomic, assign) id<HLClientDelegate> delegate;
@property (nonatomic, readonly) HLClientState state;
@property (nonatomic, readonly, copy) NSString *host;
@property (nonatomic, readonly) unsigned short port;
@property (nonatomic, readonly, copy) NSString *serverName;
@property (nonatomic, readonly) unsigned serverVersion;
@property (nonatomic, copy) NSString *nick;
@property (nonatomic, assign) unsigned short iconID;

// Users in the order the server listed them (then join order).
- (NSArray *)users;
- (HLUser *)userWithID:(unsigned short)userID;

// Connect and log in. login/password may be nil or empty for guest access.
- (void)connectToHost:(NSString *)host port:(unsigned short)port
                login:(NSString *)login password:(NSString *)password;
- (void)acceptAgreement;
- (void)disconnect;

- (void)sendChat:(NSString *)text;
- (void)sendEmote:(NSString *)text;
- (void)sendPrivateMessage:(NSString *)text toUser:(unsigned short)userID;

// Any request; see HLRequest. Returns NO when not connected.
- (BOOL)sendRequest:(HLRequest *)request;
- (void)cancelRequestsForTarget:(id)target;
// Whether the account may do something (YES when the server sent no access bits).
- (BOOL)hasAccess:(unsigned)bit;
// Send the current nick and icon to the server (after changing them while connected).
- (void)sendUserInfo;

// A File Path (202) or News Path (325) field from folder names, outermost first.
+ (NSData *)pathDataFromComponents:(NSArray *)names;

// Hotline text (Mac Roman, \r line breaks) <-> NSString (\n line breaks). Text that is
// valid UTF-8 with non-ASCII bytes is read as UTF-8, as some modern servers send it.
+ (NSString *)stringFromHotlineData:(NSData *)data;
// Mac Roman only, line breaks untouched: for names that go back to the server (files,
// folders, news categories) and must convert back to the same bytes.
+ (NSString *)exactStringFromHotlineData:(NSData *)data;
+ (NSData *)hotlineDataFromString:(NSString *)string;

@end
