//
//  HLNewsPane.h - A server's news: threaded news (bundles, categories,
//  threads of articles) and the older flat message board.
//

#import "HLPane.h"

@class HLNewsNode;

@interface HLNewsPane : HLPane {
    NSTabView *_tabs;
    NSTextView *_board;
    NSOutlineView *_cats;
    NSOutlineView *_arts;
    NSTextView *_article;
    NSMutableArray *_rootCats;             // HLNewsNode
    HLNewsNode *_currentCat;               // the category whose articles are listed
    NSMutableArray *_threads;              // HLNewsArticle, top level
    NSButton *_post, *_reply, *_delete, *_refresh;
    NSTextField *_status;
    NSDateFormatter *_dates;
    // Compose sheet
    NSWindow *_compose;
    NSTextField *_composeTitle;
    NSTextView *_composeText;
    BOOL _composeBoard;                    // posting to the message board, not threaded news
    unsigned _composeParent;               // article being replied to, or 0
}

- (void)messageBoardPost:(NSString *)text;  // the server announced a new board post

@end
