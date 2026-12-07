//
//  HLClient.m - One connection to a Hotline server, for the Cocoa app.
//

#import "HLClient.h"
#include "hlproto.h"
#include "hlconn.h"
#include "hlformat.h"
#include <stdlib.h>
#include <string.h>

#define HL_CONNECT_TIMEOUT_MS   15000
#define HL_KEEPALIVE_SECONDS    180.0

#pragma mark - HLUser

@interface HLUser ()
- (id)copyWithZone:(NSZone *)zone;
- (void)dealloc;
@end

@implementation HLUser
@synthesize userID = _userID, iconID = _iconID, flags = _flags, name = _name;

- (id)copyWithZone:(NSZone *)zone
{
    return [self retain];   // shared, so table cells see later changes
}

- (BOOL)isAway  { return (_flags & HL_USER_FLAG_AWAY) != 0; }
- (BOOL)isAdmin { return (_flags & HL_USER_FLAG_ADMIN) != 0; }

- (NSString *)description
{
    return [NSString stringWithFormat:@"<HLUser %u \"%@\" icon %u flags %u>",
            _userID, _name, _iconID, _flags];
}

- (void)dealloc
{
    [_name release];
    [super dealloc];
}
@end

#pragma mark - HLTransaction

@interface HLTransaction ()
+ (HLTransaction *)transactionWithTx:(const hl_tx *)tx;
- (void)dealloc;
@end

@implementation HLTransaction

// Copies a received transaction out of the C buffer so it can cross to the main thread.
+ (HLTransaction *)transactionWithTx:(const hl_tx *)tx
{
    HLTransaction *t = [[[HLTransaction alloc] init] autorelease];
    unsigned i;

    t->type = tx->type;
    t->txID = tx->id;
    t->error = tx->error;
    t->isReply = tx->is_reply != 0;
    t->fieldIDs = [[NSMutableArray alloc] initWithCapacity:tx->nfields];
    t->fieldData = [[NSMutableArray alloc] initWithCapacity:tx->nfields];
    for (i = 0; i < tx->nfields; i++) {
        [t->fieldIDs addObject:[NSNumber numberWithUnsignedInt:tx->fields[i].id]];
        [t->fieldData addObject:[NSData dataWithBytes:tx->fields[i].data length:tx->fields[i].len]];
    }
    return t;
}

- (unsigned)type          { return type; }
- (BOOL)failed            { return error != 0; }
- (NSString *)errorText   { return errorText; }
- (HLRequest *)request    { return request; }

- (NSData *)dataForField:(unsigned)fid
{
    NSUInteger i, n = [fieldIDs count];
    for (i = 0; i < n; i++)
        if ([[fieldIDs objectAtIndex:i] unsignedIntValue] == fid)
            return [fieldData objectAtIndex:i];
    return nil;
}

- (NSArray *)allDataForField:(unsigned)fid
{
    NSMutableArray *all = [NSMutableArray array];
    NSUInteger i, n = [fieldIDs count];
    for (i = 0; i < n; i++)
        if ([[fieldIDs objectAtIndex:i] unsignedIntValue] == fid)
            [all addObject:[fieldData objectAtIndex:i]];
    return all;
}

- (BOOL)hasField:(unsigned)fid
{
    return [self dataForField:fid] != nil;
}

- (unsigned)intForField:(unsigned)fid defaultValue:(unsigned)dflt
{
    NSData *d = [self dataForField:fid];
    hl_field f;
    uint32_t v;

    if (!d)
        return dflt;
    f.id = (uint16_t)fid;
    f.len = (uint16_t)[d length];
    f.data = (const uint8_t *)[d bytes];
    if (hl_field_uint(&f, &v) != 0)
        return dflt;
    return v;
}

- (unsigned long long)int64ForField:(unsigned)fid defaultValue:(unsigned long long)dflt
{
    NSData *d = [self dataForField:fid];
    const unsigned char *p = (const unsigned char *)[d bytes];
    unsigned long long v = 0;
    NSUInteger i, n = [d length];

    if (!d || (n != 1 && n != 2 && n != 4 && n != 8))
        return dflt;
    for (i = 0; i < n; i++)
        v = (v << 8) | p[i];
    return v;
}

- (NSString *)stringForField:(unsigned)fid
{
    return [HLClient stringFromHotlineData:[self dataForField:fid]];
}

- (void)dealloc
{
    [fieldIDs release];
    [fieldData release];
    [errorText release];
    [request release];
    [super dealloc];
}
@end

#pragma mark - HLRequest

@interface HLRequest ()
- (void)dealloc;
@end

@implementation HLRequest

+ (HLRequest *)requestWithType:(unsigned)type
{
    HLRequest *r = [[[HLRequest alloc] init] autorelease];
    r->_type = type;
    r->_fieldIDs = [[NSMutableArray alloc] init];
    r->_fieldData = [[NSMutableArray alloc] init];
    return r;
}

- (void)dealloc
{
    [_fieldIDs release];
    [_fieldData release];
    [_target release];
    [_context release];
    [super dealloc];
}

- (unsigned)type          { return _type; }
- (NSArray *)fieldIDs     { return _fieldIDs; }
- (NSArray *)fieldData    { return _fieldData; }
- (id)target              { return _target; }
- (SEL)action             { return _action; }
- (id)context             { return _context; }

- (void)addData:(NSData *)data forField:(unsigned)fid
{
    [_fieldIDs addObject:[NSNumber numberWithUnsignedInt:fid]];
    [_fieldData addObject:data ? data : [NSData data]];
}

- (void)addInt:(unsigned)value forField:(unsigned)fid
{
    unsigned char b[4];
    if (value <= 0xFFFF) {
        b[0] = (unsigned char)(value >> 8); b[1] = (unsigned char)value;
        [self addData:[NSData dataWithBytes:b length:2] forField:fid];
    } else {
        b[0] = (unsigned char)(value >> 24); b[1] = (unsigned char)(value >> 16);
        b[2] = (unsigned char)(value >> 8);  b[3] = (unsigned char)value;
        [self addData:[NSData dataWithBytes:b length:4] forField:fid];
    }
}

- (void)addString:(NSString *)string forField:(unsigned)fid
{
    [self addData:[HLClient hotlineDataFromString:string ? string : @""] forField:fid];
}

- (void)setTarget:(id)target action:(SEL)action
{
    [target retain];
    [_target release];
    _target = target;
    _action = action;
}

- (void)setContext:(id)context
{
    [context retain];
    [_context release];
    _context = context;
}
@end

#pragma mark - HLClient

@interface HLClient ()
- (void)setState:(HLClientState)state;
- (void)finishWithFailure:(NSString *)message;
@end

@interface HLClient ()
- (id)init;
- (void)dealloc;
- (BOOL)sendTx:(hl_txbuf *)b type:(unsigned)type txID:(uint32_t)txID wantReply:(BOOL)wantReply;
- (BOOL)sendTx:(hl_txbuf *)b request:(HLRequest *)pending txID:(uint32_t)txID;
- (uint32_t)beginTx:(hl_txbuf *)b type:(unsigned)type;
- (void)sendSimple:(unsigned)type wantReply:(BOOL)wantReply;
- (void)sendLogin;
- (void)sendChatData:(NSString *)text emote:(BOOL)emote;
- (void)keepAlive:(NSTimer *)timer;
- (void)networkThread:(NSArray *)args;
- (void)didConnect;
- (void)readerFinished:(NSString *)why;
- (HLUser *)userFromTransaction:(HLTransaction *)t;
- (void)loadUserList:(HLTransaction *)t;
- (void)handleReply:(HLTransaction *)t;
- (void)handleTransaction:(HLTransaction *)t;
@end

@implementation HLClient
@synthesize delegate = _delegate, state = _state, host = _host, port = _port;
@synthesize serverName = _serverName, serverVersion = _serverVersion;
@synthesize nick = _nick, iconID = _iconID;

- (id)init
{
    if ((self = [super init])) {
        _users = [[NSMutableArray alloc] init];
        _pending = [[NSMutableDictionary alloc] init];
        _nick = [@"unnamed" copy];
        _iconID = 414;
    }
    return self;
}

- (void)dealloc
{
    [_keepAlive invalidate];
    [_host release];
    [_login release];
    [_password release];
    [_nick release];
    [_serverName release];
    [_users release];
    [_pending release];
    [_access release];
    [_failure release];
    [super dealloc];
}

- (void)setState:(HLClientState)state
{
    _state = state;
}

- (NSArray *)users
{
    return [[_users copy] autorelease];
}

- (HLUser *)userWithID:(unsigned short)userID
{
    for (HLUser *u in _users)
        if ([u userID] == userID)
            return u;
    return nil;
}

#pragma mark Text

+ (NSString *)exactStringFromHotlineData:(NSData *)data
{
    // Every byte is defined in Mac Roman, so this cannot fail, and it converts back to
    // the same bytes (file and folder names have to).
    NSString *s = data ? [[[NSString alloc] initWithData:data encoding:NSMacOSRomanStringEncoding] autorelease] : nil;
    return s ? s : @"";
}

+ (NSString *)stringFromHotlineData:(NSData *)data
{
    NSString *s = nil;
    NSMutableString *m;
    const uint8_t *p = [data bytes];
    NSUInteger i, n = [data length];

    if (!data)
        return @"";
    // Hotline text is Mac Roman, but some modern servers and clients send UTF-8. Text with
    // bytes above 0x7F that is also valid UTF-8 is read as UTF-8: real Mac Roman text
    // almost never forms valid multi-byte UTF-8 sequences.
    for (i = 0; i < n; i++)
        if (p[i] >= 0x80) {
            s = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
            break;
        }
    if (!s)
        s = [HLClient exactStringFromHotlineData:data];
    m = [[s mutableCopy] autorelease];
    [m replaceOccurrencesOfString:@"\r\n" withString:@"\n" options:0 range:NSMakeRange(0, [m length])];
    [m replaceOccurrencesOfString:@"\r" withString:@"\n" options:0 range:NSMakeRange(0, [m length])];
    return m;
}

+ (NSData *)pathDataFromComponents:(NSArray *)names
{
    unsigned count = (unsigned)[names count], i;
    const uint8_t **ptrs;
    size_t *lens, size;
    NSMutableArray *datas = [NSMutableArray arrayWithCapacity:count];
    NSMutableData *out;

    if (count == 0)
        return nil;
    ptrs = (const uint8_t **)malloc(count * sizeof *ptrs);
    lens = (size_t *)malloc(count * sizeof *lens);
    for (i = 0; i < count; i++) {
        NSData *d = [HLClient hotlineDataFromString:[names objectAtIndex:i]];
        [datas addObject:d];
        ptrs[i] = (const uint8_t *)[d bytes];
        lens[i] = [d length];
    }
    size = hl_path_size(lens, count);
    out = [NSMutableData dataWithLength:size];
    hl_path_build((uint8_t *)[out mutableBytes], size, ptrs, lens, count);
    free(ptrs);
    free(lens);
    return out;
}

+ (NSData *)hotlineDataFromString:(NSString *)string
{
    NSMutableString *m = [[string mutableCopy] autorelease];

    [m replaceOccurrencesOfString:@"\r\n" withString:@"\r" options:0 range:NSMakeRange(0, [m length])];
    [m replaceOccurrencesOfString:@"\n" withString:@"\r" options:0 range:NSMakeRange(0, [m length])];
    // Characters Mac Roman lacks become '?' (lossy), as classic clients would show anyway.
    return [m dataUsingEncoding:NSMacOSRomanStringEncoding allowLossyConversion:YES];
}

#pragma mark Sending

// Sends a built transaction; records it as pending a reply when wantReply.
- (BOOL)sendTx:(hl_txbuf *)b type:(unsigned)type txID:(uint32_t)txID wantReply:(BOOL)wantReply
{
    return [self sendTx:b request:wantReply ? [HLRequest requestWithType:type] : nil txID:txID];
}

- (BOOL)sendTx:(hl_txbuf *)b request:(HLRequest *)pending txID:(uint32_t)txID
{
    hl_conn *c = (hl_conn *)_conn;

    if (!c || hl_tx_end(b) != HL_OK) {
        hl_txbuf_free(b);
        return NO;
    }
    if (pending)
        [_pending setObject:pending forKey:[NSNumber numberWithUnsignedInt:txID]];
    if (hl_conn_send(c, b) != 0) {
        NSString *err = [NSString stringWithUTF8String:c->error];
        hl_txbuf_free(b);
        [_pending removeObjectForKey:[NSNumber numberWithUnsignedInt:txID]];
        [self finishWithFailure:err];
        return NO;
    }
    hl_txbuf_free(b);
    return YES;
}

static void add_data(hl_txbuf *b, unsigned fid, NSData *d)
{
    hl_tx_add(b, (uint16_t)fid, [d bytes], [d length]);
}

- (uint32_t)beginTx:(hl_txbuf *)b type:(unsigned)type
{
    uint32_t txID = hl_conn_next_id((hl_conn *)_conn);
    hl_txbuf_init(b);
    hl_tx_begin(b, (uint16_t)type, txID, 0, 0);
    return txID;
}

- (void)sendSimple:(unsigned)type wantReply:(BOOL)wantReply
{
    hl_txbuf b;
    uint32_t txID;

    if (!_conn)
        return;
    txID = [self beginTx:&b type:type];
    [self sendTx:&b type:type txID:txID wantReply:wantReply];
}

- (void)sendLogin
{
    hl_txbuf b;
    uint32_t txID = [self beginTx:&b type:HL_TRAN_LOGIN];
    NSData *login = [HLClient hotlineDataFromString:_login ? _login : @""];
    NSData *pass = [HLClient hotlineDataFromString:_password ? _password : @""];

    hl_tx_add_obfuscated(&b, HL_FIELD_USER_LOGIN, [login bytes], [login length]);
    hl_tx_add_obfuscated(&b, HL_FIELD_USER_PASSWORD, [pass bytes], [pass length]);
    hl_tx_add_int(&b, HL_FIELD_VERSION, HL_CLIENT_VERSION);
    [self sendTx:&b type:HL_TRAN_LOGIN txID:txID wantReply:YES];
}

- (void)acceptAgreement
{
    hl_txbuf b;
    uint32_t txID;

    if (!_conn || _state != HLClientWaitingForAgreement)
        return;
    [self setState:HLClientLoggingIn];
    txID = [self beginTx:&b type:HL_TRAN_AGREED];
    add_data(&b, HL_FIELD_USER_NAME, [HLClient hotlineDataFromString:_nick]);
    hl_tx_add_int(&b, HL_FIELD_USER_ICON_ID, _iconID);
    hl_tx_add_int(&b, HL_FIELD_OPTIONS, 0);
    [self sendTx:&b type:HL_TRAN_AGREED txID:txID wantReply:YES];
}

- (void)sendUserInfo
{
    hl_txbuf b;
    uint32_t txID;

    if (!_conn)
        return;
    txID = [self beginTx:&b type:HL_TRAN_SET_CLIENT_USER_INFO];
    add_data(&b, HL_FIELD_USER_NAME, [HLClient hotlineDataFromString:_nick]);
    hl_tx_add_int(&b, HL_FIELD_USER_ICON_ID, _iconID);
    [self sendTx:&b type:HL_TRAN_SET_CLIENT_USER_INFO txID:txID wantReply:NO];
}

- (void)sendChatData:(NSString *)text emote:(BOOL)emote
{
    hl_txbuf b;
    uint32_t txID;

    if (!_conn || _state != HLClientLoggedIn || [text length] == 0)
        return;
    txID = [self beginTx:&b type:HL_TRAN_CHAT_SEND];
    if (emote)
        hl_tx_add_int(&b, HL_FIELD_CHAT_OPTIONS, 1);
    add_data(&b, HL_FIELD_DATA, [HLClient hotlineDataFromString:text]);
    [self sendTx:&b type:HL_TRAN_CHAT_SEND txID:txID wantReply:NO];
}

- (void)sendChat:(NSString *)text  { [self sendChatData:text emote:NO]; }
- (void)sendEmote:(NSString *)text { [self sendChatData:text emote:YES]; }

- (void)sendPrivateMessage:(NSString *)text toUser:(unsigned short)userID
{
    hl_txbuf b;
    uint32_t txID;

    if (!_conn || _state != HLClientLoggedIn || [text length] == 0)
        return;
    txID = [self beginTx:&b type:HL_TRAN_SEND_INSTANT_MSG];
    hl_tx_add_int(&b, HL_FIELD_USER_ID, userID);
    hl_tx_add_int(&b, HL_FIELD_OPTIONS, 1);
    add_data(&b, HL_FIELD_DATA, [HLClient hotlineDataFromString:text]);
    [self sendTx:&b type:HL_TRAN_SEND_INSTANT_MSG txID:txID wantReply:YES];
}

- (BOOL)sendRequest:(HLRequest *)request
{
    hl_txbuf b;
    uint32_t txID;
    NSArray *ids = [request fieldIDs], *data = [request fieldData];
    NSUInteger i, n = [ids count];

    if (!_conn || _state != HLClientLoggedIn)
        return NO;
    txID = [self beginTx:&b type:[request type]];
    for (i = 0; i < n; i++)
        add_data(&b, [[ids objectAtIndex:i] unsignedIntValue], [data objectAtIndex:i]);
    return [self sendTx:&b request:request txID:txID];
}

- (void)cancelRequestsForTarget:(id)target
{
    for (HLRequest *r in [_pending allValues])
        if ([r target] == target)
            [r setTarget:nil action:NULL];
}

- (BOOL)hasAccess:(unsigned)bit
{
    const unsigned char *p = (const unsigned char *)[_access bytes];

    if (!_access)
        return YES;
    if (bit / 8 >= [_access length])
        return NO;
    return (p[bit / 8] & (0x80 >> (bit % 8))) != 0;
}

- (void)keepAlive:(NSTimer *)timer
{
    // 1.8.5+ servers understand Keep Alive; older ones get a user list request instead.
    if (_serverVersion >= 185)
        [self sendSimple:HL_TRAN_KEEP_ALIVE wantReply:YES];
    else
        [self sendSimple:HL_TRAN_GET_USER_NAME_LIST wantReply:YES];
}

#pragma mark Connecting

- (void)connectToHost:(NSString *)host port:(unsigned short)port
                login:(NSString *)login password:(NSString *)password
{
    hl_conn *c;

    if (_state != HLClientDisconnected || _conn)
        return;
    [_host release];
    _host = [host copy];
    _port = port ? port : HL_DEFAULT_PORT;
    [_login release];
    _login = [login copy];
    [_password release];
    _password = [password copy];
    [_serverName release];
    _serverName = nil;
    _serverVersion = 0;
    [_users removeAllObjects];
    [_pending removeAllObjects];
    [_access release];
    _access = nil;
    [_failure release];
    _failure = nil;
    _closing = NO;

    c = (hl_conn *)calloc(1, sizeof(hl_conn));
    hl_conn_init(c);
    _conn = c;
    [self setState:HLClientConnecting];
    // The thread retains self (and its argument) until it ends.
    [NSThread detachNewThreadSelector:@selector(networkThread:) toTarget:self
                           withObject:[NSArray arrayWithObjects:_host,
                                       [NSNumber numberWithUnsignedShort:_port], nil]];
}

- (void)disconnect
{
    if (!_conn)
        return;
    @synchronized(self) {
        _closing = YES;
    }
    hl_conn_shutdown((hl_conn *)_conn);
    // The reader thread notices, then -readerFinished: tidies up on the main thread.
}

// Background thread: connect, then read transactions until the connection ends.
- (void)networkThread:(NSArray *)args
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    hl_conn *c = (hl_conn *)_conn;
    NSString *host = [args objectAtIndex:0];
    unsigned short port = [[args objectAtIndex:1] unsignedShortValue];
    NSString *why = nil;
    BOOL closing;
    hl_tx tx;

    if (hl_conn_open(c, [host UTF8String], port, HL_CONNECT_TIMEOUT_MS) != 0) {
        why = [NSString stringWithUTF8String:c->error];
    } else {
        @synchronized(self) {
            closing = _closing;
        }
        if (!closing) {
            [self performSelectorOnMainThread:@selector(didConnect) withObject:nil waitUntilDone:NO];
            for (;;) {
                NSAutoreleasePool *inner = [[NSAutoreleasePool alloc] init];
                HLTransaction *t;
                if (hl_conn_read(c, &tx) != 0) {
                    why = [[NSString stringWithUTF8String:c->error] retain];
                    [inner release];
                    [why autorelease];
                    break;
                }
                t = [HLTransaction transactionWithTx:&tx];
                hl_tx_free(&tx);
                [self performSelectorOnMainThread:@selector(handleTransaction:) withObject:t
                                    waitUntilDone:NO];
                [inner release];
            }
        }
    }
    [self performSelectorOnMainThread:@selector(readerFinished:) withObject:why waitUntilDone:NO];
    [pool release];
}

- (void)didConnect
{
    if (_closing)
        return;
    [self setState:HLClientLoggingIn];
    if ([_delegate respondsToSelector:@selector(clientDidConnect:)])
        [_delegate clientDidConnect:self];
    [self sendLogin];
}

// Main thread, after the reader thread has stopped using the connection.
- (void)readerFinished:(NSString *)why
{
    hl_conn *c = (hl_conn *)_conn;
    NSString *failure = nil;

    [_keepAlive invalidate];
    _keepAlive = nil;
    if (c) {
        hl_conn_close(c);
        free(c);
        _conn = NULL;
    }
    // A failure we already reported (e.g. a Disconnect Message) wins over the socket error.
    if (_failure)
        failure = [[_failure retain] autorelease];
    else if (!_closing && why)
        failure = why;
    [self setState:HLClientDisconnected];
    [_users removeAllObjects];
    [_pending removeAllObjects];
    if (failure && [_delegate respondsToSelector:@selector(client:didFailWithError:)])
        [_delegate client:self didFailWithError:failure];
    if ([_delegate respondsToSelector:@selector(clientDidDisconnect:)])
        [_delegate clientDidDisconnect:self];
}

// Record why we are giving up, and close.
- (void)finishWithFailure:(NSString *)message
{
    if (!_failure)
        _failure = [message copy];
    [self disconnect];
}

#pragma mark Receiving (main thread)

- (HLUser *)userFromTransaction:(HLTransaction *)t
{
    HLUser *u = [[[HLUser alloc] init] autorelease];
    [u setUserID:(unsigned short)[t intForField:HL_FIELD_USER_ID defaultValue:0]];
    [u setIconID:(unsigned short)[t intForField:HL_FIELD_USER_ICON_ID defaultValue:0]];
    [u setFlags:(unsigned short)[t intForField:HL_FIELD_USER_FLAGS defaultValue:0]];
    [u setName:[HLClient stringFromHotlineData:[t dataForField:HL_FIELD_USER_NAME]]];
    return u;
}

- (void)loadUserList:(HLTransaction *)t
{
    [_users removeAllObjects];
    for (NSData *d in [t allDataForField:HL_FIELD_USER_NAME_WITH_INFO]) {
        hl_field f;
        hl_user hu;
        HLUser *u;

        f.id = HL_FIELD_USER_NAME_WITH_INFO;
        f.len = (uint16_t)[d length];
        f.data = (const uint8_t *)[d bytes];
        if (hl_parse_user_info(&f, &hu) != 0)
            continue;
        u = [[[HLUser alloc] init] autorelease];
        [u setUserID:hu.id];
        [u setIconID:hu.icon];
        [u setFlags:hu.flags];
        [u setName:[HLClient stringFromHotlineData:[NSData dataWithBytes:hu.name length:hu.name_len]]];
        [_users addObject:u];
    }
}

- (void)handleReply:(HLTransaction *)t
{
    NSNumber *key = [NSNumber numberWithUnsignedInt:t->txID];
    HLRequest *req = [[[_pending objectForKey:key] retain] autorelease];
    unsigned type;

    if (!req)
        return;
    [_pending removeObjectForKey:key];
    type = [req type];
    t->request = [req retain];
    t->type = type;     // replies carry type 0; report what they answer

    if (t->error) {
        NSString *text = [HLClient stringFromHotlineData:[t dataForField:HL_FIELD_ERROR_TEXT]];
        if ([text length] == 0)
            text = [NSString stringWithFormat:@"The server refused the request (error %u).", t->error];
        t->errorText = [text copy];
    }
    if ([req target]) {
        id target = [[[req target] retain] autorelease];
        SEL action = [req action];
        [req setTarget:nil action:NULL];
        [target performSelector:action withObject:t];
        return;
    }
    if (t->error) {
        NSString *text = t->errorText;
        if (type == HL_TRAN_LOGIN || type == HL_TRAN_AGREED) {
            [self finishWithFailure:text];
        } else if ([_delegate respondsToSelector:@selector(client:didReceiveServerMessage:)]) {
            [_delegate client:self didReceiveServerMessage:text];
        }
        return;
    }

    switch (type) {
    case HL_TRAN_LOGIN:
        _serverVersion = [t intForField:HL_FIELD_VERSION defaultValue:0];
        [_serverName release];
        _serverName = [[HLClient stringFromHotlineData:[t dataForField:HL_FIELD_SERVER_NAME]] copy];
        if (_serverVersion < 151) {
            // Old servers: no agreement; announce ourselves and ask for the user list.
            [self sendUserInfo];
            [self sendSimple:HL_TRAN_GET_USER_NAME_LIST wantReply:YES];
        }
        break;
    case HL_TRAN_AGREED:
        [self sendSimple:HL_TRAN_GET_USER_NAME_LIST wantReply:YES];
        break;
    case HL_TRAN_GET_USER_NAME_LIST:
        [self loadUserList:t];
        if (_state != HLClientLoggedIn) {
            [self setState:HLClientLoggedIn];
            [_keepAlive invalidate];
            _keepAlive = [NSTimer scheduledTimerWithTimeInterval:HL_KEEPALIVE_SECONDS target:self
                                                        selector:@selector(keepAlive:)
                                                        userInfo:nil repeats:YES];
            if ([_delegate respondsToSelector:@selector(clientDidLogIn:)])
                [_delegate clientDidLogIn:self];
        }
        break;
    default:
        break;
    }
}

- (void)handleTransaction:(HLTransaction *)t
{
    if (!_conn || _closing)
        return;
    if (t->isReply) {
        [self handleReply:t];
        return;
    }

    switch (t->type) {
    case HL_TRAN_SHOW_AGREEMENT: {
        NSString *text = nil;
        if ([t intForField:HL_FIELD_NO_SERVER_AGREEMENT defaultValue:0] != 1)
            text = [HLClient stringFromHotlineData:[t dataForField:HL_FIELD_DATA]];
        [self setState:HLClientWaitingForAgreement];
        if (text && [_delegate respondsToSelector:@selector(client:didReceiveAgreement:)])
            [_delegate client:self didReceiveAgreement:text];   // delegate accepts or disconnects
        else
            [self acceptAgreement];
        break;
    }
    case HL_TRAN_CHAT_MSG: {
        NSString *line = [HLClient stringFromHotlineData:[t dataForField:HL_FIELD_DATA]];
        if ([line hasPrefix:@"\n"])
            line = [line substringFromIndex:1];
        if ([_delegate respondsToSelector:@selector(client:didReceiveChat:chatID:)])
            [_delegate client:self didReceiveChat:line
                       chatID:[t intForField:HL_FIELD_CHAT_ID defaultValue:0]];
        break;
    }
    case HL_TRAN_SERVER_MSG: {
        NSString *text = [HLClient stringFromHotlineData:[t dataForField:HL_FIELD_DATA]];
        if ([t hasField:HL_FIELD_USER_ID]) {
            HLUser *from = [self userWithID:(unsigned short)[t intForField:HL_FIELD_USER_ID defaultValue:0]];
            if (!from)
                from = [self userFromTransaction:t];
            if ([_delegate respondsToSelector:@selector(client:didReceivePrivateMessage:from:)])
                [_delegate client:self didReceivePrivateMessage:text from:from];
        } else if ([_delegate respondsToSelector:@selector(client:didReceiveServerMessage:)]) {
            [_delegate client:self didReceiveServerMessage:text];
        }
        break;
    }
    case HL_TRAN_NOTIFY_CHANGE_USER: {
        HLUser *u = [self userFromTransaction:t];
        HLUser *old = [self userWithID:[u userID]];
        if (old) {
            NSString *oldName = [[[old name] retain] autorelease];
            [old setIconID:[u iconID]];
            [old setFlags:[u flags]];
            [old setName:[u name]];
            if ([_delegate respondsToSelector:@selector(client:userDidChange:oldName:)])
                [_delegate client:self userDidChange:old oldName:oldName];
        } else {
            [_users addObject:u];
            if ([_delegate respondsToSelector:@selector(client:userDidJoin:)])
                [_delegate client:self userDidJoin:u];
        }
        break;
    }
    case HL_TRAN_NOTIFY_DELETE_USER: {
        HLUser *u = [self userWithID:(unsigned short)[t intForField:HL_FIELD_USER_ID defaultValue:0]];
        if (u) {
            [[u retain] autorelease];
            [_users removeObject:u];
            if ([_delegate respondsToSelector:@selector(client:userDidLeave:)])
                [_delegate client:self userDidLeave:u];
        }
        break;
    }
    case HL_TRAN_USER_ACCESS: {
        NSData *bits = [t dataForField:HL_FIELD_USER_ACCESS];
        if (bits) {
            [_access release];
            _access = [bits copy];
        }
        break;
    }
    case HL_TRAN_NEW_MSG:
        if ([_delegate respondsToSelector:@selector(client:didReceiveNewsPost:)])
            [_delegate client:self didReceiveNewsPost:[t stringForField:HL_FIELD_DATA]];
        break;
    case HL_TRAN_DISCONNECT_MSG: {
        NSString *text = [HLClient stringFromHotlineData:[t dataForField:HL_FIELD_DATA]];
        [self finishWithFailure:[text length] ? text : @"The server disconnected you."];
        break;
    }
    default:
        break;
    }
}

@end
