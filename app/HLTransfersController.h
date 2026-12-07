//
//  HLTransfersController.h - The app-wide list of downloads and uploads, with progress
//  (Hotline's "Tasks" window), shown in a panel along the bottom of the main window.
//

#import <Cocoa/Cocoa.h>

@class HLTransfer;

#define HL_TRANSFERS_PANEL_HEIGHT 150.0

// Posted when a transfer joins the list (object: the HLTransfer), so the panel can show.
extern NSString *const HLTransferWasAddedNotification;

// "12.3 KB" and the like.
extern NSString *HLFormatBytes(unsigned long long n);

@interface HLTransfersController : NSObject {
    NSView *_view;
    NSTableView *_table;
    NSMutableArray *_transfers;     // HLTransfer, newest last
    NSButton *_stop, *_reveal, *_clear;
}

+ (HLTransfersController *)sharedController;
- (NSView *)view;
- (void)addTransfer:(HLTransfer *)transfer;
- (NSArray *)transfers;

@end
