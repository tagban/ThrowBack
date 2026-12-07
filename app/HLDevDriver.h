//
//  HLDevDriver.h - A scripted UI driver for testing Debug builds over ssh (HL_DEV_HOOKS only).
//
//  Steps come from the HLDevActions default (an array of strings) and run one at a time,
//  HLDevActionGap seconds apart (default 1.5). Results go to the file named by HLDevLog.
//  WIN matches a window title: a case-insensitive substring, "^Prefix" for a title that
//  starts with Prefix, or "*" for the key window (else the main window, else the frontmost).
//  N counts table or field views in window order, from 0.
//
//    wait:SECONDS              pause longer before the next step
//    wake                      move the mouse out and back (ends an idle screensaver)
//    windows                   log every window's title
//    menu:Top/Item             perform a main-menu item (titles match by prefix; "App" is the
//                              application menu)
//    row:WIN:N:ROW             select a row in table N
//    pick:WIN:N:TEXT           select the first row of table N whose text contains TEXT
//    open:WIN:N:TEXT           the same, then send the double-click action
//    front:WIN                 bring a window to the front and make it key
//    expand:WIN:N:ROW          expand an outline row
//    double:WIN:N:ROW          select a row and send the table's double-click action
//    tab:WIN:N                 select tab N of the window's first tab view
//    button:WIN:TITLE          click a button (also looks in the window's sheet)
//    field:WIN:N:TEXT          set editable text field N
//    enter:WIN:N:TEXT          set editable text field N and send its action
//    textview:WIN:N:TEXT       set editable text view N ("\r" for line breaks)
//    stab:WIN:TITLE            select the server tab whose title starts with TITLE
//    ptab:WIN:TITLE            select the selected server's inner tab (Chat, News, ...)
//    xtab:WIN:BAR:TITLE        close a tab (bar 0: servers, 1: the server's inner tabs)
//    call:WIN:SELECTOR[:ARG]   send a message (write send: as send), with a string argument, to the first of the
//                              window controller, the selected server tab and its pane on
//                              screen, and the window's delegate that responds
//    upload:WIN:PATH           upload a local file into the folder the Files view shows
//    dump:WIN                  log the window's tab bars, tables, fields, text and buttons
//    shot:PATH                 take a screenshot of the whole screen now
//    wshot:WIN:PATH            draw just the window (and any sheet on it) into a PNG
//    close:WIN                 close a window
//

#import <Cocoa/Cocoa.h>

#ifdef HL_DEV_HOOKS
@interface HLDevDriver : NSObject {
    NSArray *_steps;
    NSUInteger _next;
    NSString *_logPath;
    double _gap;
}

+ (void)startFromDefaults;

@end
#endif
