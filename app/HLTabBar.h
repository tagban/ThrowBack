//
//  HLTabBar.h - A strip of tabs: the window's server tabs, and each server's inner tabs
//  (Chat, News, Files, private messages). Drawn in code to suit Leopard.
//
//  Items are dictionaries: "title" (NSString), and optionally "closable" and "attention"
//  (NSNumber booleans; attention draws the title in bold with a dot, for unread messages).
//

#import <Cocoa/Cocoa.h>

@class HLTabBar;

@interface NSObject (HLTabBarDelegate)
- (void)tabBar:(HLTabBar *)bar didSelectIndex:(NSUInteger)index;
- (void)tabBar:(HLTabBar *)bar wantsToCloseIndex:(NSUInteger)index;
- (void)tabBarWantsNewTab:(HLTabBar *)bar;
@end

#define HL_TABBAR_HEIGHT        24.0
#define HL_INNER_TABBAR_HEIGHT  22.0

@interface HLTabBar : NSView {
    NSArray *_items;
    NSUInteger _selected;
    id _delegate;                   // not retained
    BOOL _inner;
    BOOL _showsAddButton;
    NSInteger _closeDown;           // tab whose close box is pressed, or -1
    BOOL _closeHot;
}

- (id)initWithFrame:(NSRect)frame inner:(BOOL)inner;
- (void)setDelegate:(id)delegate;
- (id)delegate;
- (void)setShowsAddButton:(BOOL)shows;
- (void)setItems:(NSArray *)items selectedIndex:(NSUInteger)index;
- (NSArray *)items;
- (NSUInteger)selectedIndex;
// Selects the first tab whose title starts with prefix, as a click would. NO if none does.
- (BOOL)selectTabWithTitlePrefix:(NSString *)prefix;

+ (NSDictionary *)itemWithTitle:(NSString *)title closable:(BOOL)closable attention:(BOOL)attention;

@end
