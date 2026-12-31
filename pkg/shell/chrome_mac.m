// The top of the window for a location bar that lies where macOS has its title bar, the window's corners, and what its glass is made of.
// Minimal Objective-C is required here because pkg/ui has no way to say which part of its view moves the window, how round it is or which
// material it has, and Blood FFI cannot answer an Objective-C message.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdint.h>

static BOOL never(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }
static NSEvent *g_down;

// macOS 26 rounds a window by what is at its top: 26 points with a toolbar, 16 without. pkg/ui needs one to open a window that is glass, but not
// after that. The window's buttons are held where it had put them, which macOS would undo if they were only moved.
static BOOL tighten(NSWindow *win) {
    Class view = NSClassFromString(@"UiMetalView");
    if (!view || !win.toolbar) return NO;
    BOOL ours = NO;
    for (NSView *v in win.contentView.subviews) ours |= [v isKindOfClass:view];
    if (!ours) return NO;
    NSPoint at[3];
    [win layoutIfNeeded];
    for (NSUInteger i = 0; i < 3; i++) {
        NSView *b = [win standardWindowButton:(NSWindowButton)i], *bar = b.superview;
        if (!bar) return NO;
        CGFloat y = NSMidY(b.frame);
        at[i] = NSMakePoint(NSMidX(b.frame), bar.flipped ? y : NSHeight(bar.bounds) - y);
    }
    // pkg/ui's glass is that of a sidebar, which hides most of the desktop on a dark system and all of it on a light one. Only this one and
    // HUDWindow show its colours on both, and on this one words can still be read over a white desktop. pkg/ui keeps the rest: it blurs what is
    // behind the window, and goes flat while another window is in front.
    // Beside its glass it lays an opaque view, which begins at the window's right edge and is 0 points wide, as the glass has all of the width.
    // Constraints like those below have macOS hold every view here by such rules too, and none can be narrower than 0: with a fixed left margin
    // the width of the window would be the least it may have from then on, so that it could only grow. pkg/ui places the view anew for each
    // size, so it need only keep to the right edge.
    for (NSView *v in win.contentView.subviews) {
        if ([v isKindOfClass:NSVisualEffectView.class]) ((NSVisualEffectView *)v).material = NSVisualEffectMaterialFullScreenUI;
        else if ([v isMemberOfClass:NSView.class]) v.autoresizingMask = NSViewMinXMargin | NSViewHeightSizable;
    }
    win.toolbar = nil;
    for (NSUInteger i = 0; i < 3; i++) {
        NSView *b = [win standardWindowButton:(NSWindowButton)i], *bar = b.superview;
        if (!bar) continue;
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [b.centerXAnchor constraintEqualToAnchor:bar.leftAnchor constant:at[i].x].active = YES;
        [b.centerYAnchor constraintEqualToAnchor:bar.topAnchor constant:at[i].y].active = YES;
    }
    [win layoutIfNeeded];
    return YES;
}

// macOS takes every click beneath the title bar to move the window by, unless the view there says it doesn't want that.
void bloodscape_take_window_edge(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class view = NSClassFromString(@"UiMetalView");
        if (view) class_addMethod(view, @selector(mouseDownCanMoveWindow), (IMP)never, "c@:");
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:^NSEvent *(NSEvent *e) {
            g_down = e;
            return e;
        }];
        // The first comes before the window is on the screen. Once it is done nothing listens any more.
        __block id seen = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidUpdateNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            if (!seen || !tighten(n.object)) return;
            [NSNotificationCenter.defaultCenter removeObserver:seen];
            seen = nil;
        }];
    });
}

// Whether the person asked macOS for less motion.
int32_t bloodscape_less_motion(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0; }

// Moves the window with the press that is going on, or zooms it for a double click.
void bloodscape_move_window(uint32_t clicks) {
    @autoreleasepool {
        NSEvent *down = g_down;
        NSWindow *win = down.window;
        g_down = nil;
        if (!win) return;
        if (clicks == 2) { [win performZoom:nil]; return; }
        if (!([NSEvent pressedMouseButtons] & 1)) return;
        [win performWindowDragWithEvent:down];
        // The window server keeps the release to itself, and the view would wait for it.
        [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:down.locationInWindow modifierFlags:0
                                           timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:win.windowNumber context:nil
                                         eventNumber:down.eventNumber clickCount:1 pressure:0]
                 atStart:NO];
    }
}
