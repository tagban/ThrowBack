//
//  HLFilesPane.h - Browsing a server's files: folders, download, upload,
//  new folder, delete, and file info.
//

#import "HLPane.h"

@interface HLFilesPane : HLPane {
    NSMutableArray *_path;                 // folder names from the top
    NSMutableArray *_entries;              // HLFileEntry
    NSTableView *_table;
    NSButton *_up;
    NSTextField *_where;
    NSTextField *_status;
    NSButton *_download, *_upload, *_newFolder, *_delete, *_info, *_refresh;
    NSTextField *_folderName;              // in the New Folder sheet
}

- (void)uploadFiles:(NSArray *)files;    // into the folder on screen

@end
