//
//  hlobjc_test - drive HLClient against a server and print what the delegate sees.
//
//    hlobjc_test host[:port] nick [seconds] [pm-target-nick]
//
//  Logs in as guest, sends a chat line and an emote, optionally a private message
//  to the named user, waits, then disconnects. Builds on this Mac (clang, MRC) and
//  on the G5 (Apple gcc), against Foundation only.
//
#import <Foundation/Foundation.h>
#import "HLClient.h"

@interface Probe : NSObject <HLClientDelegate> {
@public
    HLClient *client;
    NSString *pmTarget;
    BOOL done;
    int seconds;
}
@end

@implementation Probe

- (void)clientDidConnect:(HLClient *)c
{
    printf("connected to %s:%u\n", [[c host] UTF8String], [c port]);
}

- (void)client:(HLClient *)c didReceiveAgreement:(NSString *)text
{
    printf("agreement (%lu chars), accepting\n", (unsigned long)[text length]);
    [c acceptAgreement];
}

- (void)clientDidLogIn:(HLClient *)c
{
    printf("logged in to \"%s\" (version %u), %lu users:\n", [[c serverName] UTF8String],
           [c serverVersion], (unsigned long)[[c users] count]);
    for (HLUser *u in [c users])
        printf("  %s\n", [[u description] UTF8String]);
    [c sendChat:@"hello from HLClient (Objective-C)"];
    [c sendEmote:@"tests the Cocoa layer"];
    if (pmTarget) {
        for (HLUser *u in [c users])
            if ([[u name] isEqualToString:pmTarget])
                [c sendPrivateMessage:@"a private hello from HLClient" toUser:[u userID]];
    }
    [c performSelector:@selector(disconnect) withObject:nil afterDelay:seconds];
}

- (void)client:(HLClient *)c didReceiveChat:(NSString *)line chatID:(unsigned)chatID
{
    printf("chat%s: %s\n", chatID ? " (private room)" : "", [line UTF8String]);
}

- (void)client:(HLClient *)c userDidJoin:(HLUser *)u
{
    printf("joined: %s\n", [[u description] UTF8String]);
}

- (void)client:(HLClient *)c userDidChange:(HLUser *)u oldName:(NSString *)oldName
{
    printf("changed: %s (was \"%s\")\n", [[u description] UTF8String], [oldName UTF8String]);
}

- (void)client:(HLClient *)c userDidLeave:(HLUser *)u
{
    printf("left: %s\n", [[u description] UTF8String]);
}

- (void)client:(HLClient *)c didReceivePrivateMessage:(NSString *)text from:(HLUser *)u
{
    printf("private message from %s: %s\n", [[u name] UTF8String], [text UTF8String]);
}

- (void)client:(HLClient *)c didReceiveServerMessage:(NSString *)text
{
    printf("server message: %s\n", [text UTF8String]);
}

- (void)client:(HLClient *)c didFailWithError:(NSString *)message
{
    printf("failed: %s\n", [message UTF8String]);
}

- (void)clientDidDisconnect:(HLClient *)c
{
    printf("disconnected\n");
    done = YES;
}

@end

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    Probe *probe;
    NSString *host;
    unsigned port = 5500;
    NSRange colon;

    if (argc < 3) {
        fprintf(stderr, "usage: %s host[:port] nick [seconds] [pm-target-nick]\n", argv[0]);
        return 2;
    }
    host = [NSString stringWithUTF8String:argv[1]];
    colon = [host rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound) {
        port = (unsigned)[[host substringFromIndex:colon.location + 1] intValue];
        host = [host substringToIndex:colon.location];
    }

    probe = [[Probe alloc] init];
    probe->seconds = argc > 3 ? atoi(argv[3]) : 3;
    probe->pmTarget = argc > 4 ? [[NSString alloc] initWithUTF8String:argv[4]] : nil;
    probe->client = [[HLClient alloc] init];
    [probe->client setDelegate:probe];
    [probe->client setNick:[NSString stringWithUTF8String:argv[2]]];
    [probe->client setIconID:2000];
    [probe->client connectToHost:host port:(unsigned short)port login:nil password:nil];

    while (!probe->done) {
        NSAutoreleasePool *inner = [[NSAutoreleasePool alloc] init];
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        [inner release];
    }
    [probe->client release];
    [probe release];
    [pool release];
    return 0;
}
