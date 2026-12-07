//
//  main.m - ThrowBack Client, a Hotline client for Mac OS X 10.5 (PowerPC).
//
//  No nib: the menu and windows are built in code, so the whole app is plain
//  source that any Xcode 3.1 (or a Makefile) can build.
//

#import <Cocoa/Cocoa.h>
#import "HLAppDelegate.h"

int main(int argc, char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];
    HLAppDelegate *delegate = [[HLAppDelegate alloc] init];

    [app setDelegate:(id)delegate];
    [delegate buildMainMenu];
    [app run];

    [delegate release];
    [pool release];
    return 0;
}
