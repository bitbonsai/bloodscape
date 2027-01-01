// The top of the window for a location bar that lies where macOS has its title bar, the window's corners, and what its glass is made of.
// Minimal Objective-C is required here because pkg/ui has no way to say which part of its view moves the window, how round it is or which
// material it has, and Blood FFI cannot answer an Objective-C message.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdint.h>

static BOOL never(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }
static NSEvent *g_down;

static NSView *ours_in(NSWindow *win) {
    Class view = NSClassFromString(@"UiMetalView");
    if (view) for (NSView *v in win.contentView.subviews) if ([v isKindOfClass:view]) return v;
    return nil;
}

// How high the line with the buttons of a window is, 0 for as high as pkg/ui makes it: what each window was given, and what the next one gets.
static const char g_head;
static double g_next_head;

// macOS 26 rounds a window by what is at its top: 26 points with a toolbar, 16 without. pkg/ui needs one to open a window that is glass, but not
// after that. The window's buttons are held where it had put them, which macOS would undo if they were only moved.
static BOOL tighten(NSWindow *win) {
    if (!win.toolbar || !ours_in(win)) return NO;
    NSPoint at[3];
    [win layoutIfNeeded];
    for (NSUInteger i = 0; i < 3; i++) {
        NSView *b = [win standardWindowButton:(NSWindowButton)i], *bar = b.superview;
        if (!bar) return NO;
        CGFloat y = NSMidY(b.frame);
        at[i] = NSMakePoint(NSMidX(b.frame), bar.flipped ? y : NSHeight(bar.bounds) - y);
    }
    NSNumber *given = objc_getAssociatedObject(win, &g_head);
    CGFloat head = given ? given.doubleValue : g_next_head;
    if (head > 0) {
        // As far from the left as from the top.
        CGFloat left = at[0].x - head / 2;
        for (NSUInteger i = 0; i < 3; i++) at[i] = NSMakePoint(at[i].x - left, head / 2);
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

// AppKit can notify several times in one turn. Read the main window's final state after the poll.
static BOOL g_visibility_dirty = YES;

int32_t bloodscape_window_occluded(uint64_t host) {
    if (!host || !g_visibility_dirty) return -1;
    @autoreleasepool {
        g_visibility_dirty = NO;
        for (NSWindow *win in NSApp.windows) {
            NSView *v = ours_in(win);
            if (v && [[v valueForKey:@"shellHandle"] unsignedLongLongValue] == host)
                return win.miniaturized || !(win.occlusionState & NSWindowOcclusionStateVisible);
        }
        return -1; // Headless shells have no NSWindow.
    }
}

static id g_seen;

// Tightens each new window. Its first update comes before it is on the screen. Once none is left nothing listens any more.
static void watch_windows(void) {
    if (g_seen) return;
    g_seen = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidUpdateNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!g_seen || !tighten(n.object)) return;
        for (NSWindow *win in NSApp.windows) if (win.toolbar && ours_in(win)) return;
        [NSNotificationCenter.defaultCenter removeObserver:g_seen];
        g_seen = nil;
    }];
}

// The windows from here on have a line `head` points high at their top.
void bloodscape_await_window(double head) {
    @autoreleasepool {
        for (NSWindow *win in NSApp.windows)
            if (ours_in(win) && !objc_getAssociatedObject(win, &g_head)) objc_setAssociatedObject(win, &g_head, @(g_next_head), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        g_next_head = head;
        watch_windows();
    }
}

// Brings the window that pkg/ui knows as `host` to the front.
void bloodscape_front_window(uint64_t host) {
    @autoreleasepool {
        for (NSWindow *win in NSApp.windows) {
            NSView *v = ours_in(win);
            if (!v || [[v valueForKey:@"shellHandle"] unsignedLongLongValue] != host) continue;
            if (win.miniaturized) [win deminiaturize:nil];
            [NSApp activateIgnoringOtherApps:YES];
            [win makeKeyAndOrderFront:nil];
            return;
        }
    }
}

// While the person drags the window's edge, macOS stays in a loop of its own until the button is up, and nothing else of the app runs: the page
// would keep its old size until then. So macOS only says that a press is on an edge. Its loop ends at once, and the drag goes on as ordinary
// events, each of which gives the window its next size.
enum { LEFT = 1, RIGHT = 2, BOTTOM = 4, TOP = 8 };
static struct { __weak NSWindow *win; NSRect from; NSPoint at, to; NSUInteger sides; BOOL sized, late; } g_edge;
// The number of an event of ours that only says to go on. macOS keeps 16 bits of it.
static const NSInteger AGAIN = 0x5E1F;

// Where on the screens, which only the event itself knows for sure once the window has moved under it.
static NSPoint place_of(NSEvent *e) {
    CGEventRef c = e.CGEvent;
    if (!c) return e.window ? [e.window convertPointToScreen:e.locationInWindow] : e.locationInWindow;
    CGPoint p = CGEventGetLocation(c);
    return NSMakePoint(p.x, NSMaxY(NSScreen.screens.firstObject.frame) - p.y);
}

// The sides that a press at `p` in a window of `size` moves. The last 17 points of a side are its corner's, as in macOS.
static NSUInteger sides_at(NSPoint p, NSSize size) {
    const CGFloat edge = 4, corner = 17;
    BOOL side = p.x <= edge || p.x >= size.width - edge, level = p.y <= edge || p.y >= size.height - edge;
    // Neither: in the curve of a round corner.
    CGFloat x = level ? corner : edge, y = side ? corner : edge;
    if (!side && !level) { x = size.width / 2; y = size.height / 2; }
    return (p.x <= x ? LEFT : p.x >= size.width - x ? RIGHT : 0) | (p.y <= y ? BOTTOM : p.y >= size.height - y ? TOP : 0);
}

static void begin_edge(NSWindow *win) {
    NSEvent *down = g_down, *now = NSApp.currentEvent;
    // Not when the window gets another size without a press. A double click and the modifier keys mean more to macOS, which keeps those.
    if (!down || down.window != win || down.clickCount != 1 || (now.type != NSEventTypeLeftMouseDown && now.type != NSEventTypeLeftMouseDragged) ||
        now.eventNumber != down.eventNumber || (down.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagShift))) return;
    g_edge.win = win;
    g_edge.from = win.frame;
    g_edge.at = g_edge.to = place_of(down);
    g_edge.sized = g_edge.late = NO;
    g_edge.sides = sides_at(down.locationInWindow, win.frame.size);
    [win disableCursorRects];
    [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:down.locationInWindow modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:win.windowNumber context:nil
                                     eventNumber:down.eventNumber clickCount:1 pressure:0]
             atStart:YES];
}

static void end_edge(void) {
    g_edge.sized = g_edge.late = NO;
    if (!g_edge.win) return;
    [g_edge.win enableCursorRects];
    [g_edge.win resetCursorRects];
    g_edge.win = nil;
}

static BOOL goes_on(NSEvent *e) {
    return e.type == NSEventTypeLeftMouseDragged && e.eventNumber == AGAIN && NSEqualPoints(e.locationInWindow, NSZeroPoint);
}

static void drag_edge(NSEvent *e) {
    // pkg/ui gives the app its turn once no event waits. A size takes longer than the pointer needs for its next step, so with one for each step
    // that would never be. There is one in a turn, for the newest place: `bloodscape_edge_held` brings the rest back in the next.
    if (!goes_on(e)) g_edge.to = place_of(e);
    g_edge.late = e.type == NSEventTypeLeftMouseDragged && g_edge.sized;
    if (g_edge.late) return;
    g_edge.sized = YES;
    NSWindow *win = g_edge.win;
    NSRect f = g_edge.from;
    NSPoint p = g_edge.to;
    CGFloat dx = round(p.x - g_edge.at.x), dy = round(p.y - g_edge.at.y);
    NSSize least = [win frameRectForContentRect:(NSRect){ NSZeroPoint, win.contentMinSize }].size;
    if (g_edge.sides & RIGHT) f.size.width = MAX(least.width, NSWidth(f) + dx);
    if (g_edge.sides & LEFT) { CGFloat w = MAX(least.width, NSWidth(f) - dx); f.origin.x = NSMaxX(f) - w; f.size.width = w; }
    // Not under the menu bar.
    if (g_edge.sides & TOP) f.size.height = MAX(least.height, MIN(NSHeight(f) + dy, MAX(NSHeight(f), NSMaxY(win.screen.visibleFrame) - NSMinY(f))));
    if (g_edge.sides & BOTTOM) { CGFloat h = MAX(least.height, NSHeight(f) - dy); f.origin.y = NSMaxY(f) - h; f.size.height = h; }
    if (!NSEqualRects(f, win.frame)) [win setFrame:f display:NO];
    NSCursorFrameResizePosition at = (g_edge.sides & TOP ? NSCursorFrameResizePositionTop : 0) | (g_edge.sides & LEFT ? NSCursorFrameResizePositionLeft : 0) |
        (g_edge.sides & BOTTOM ? NSCursorFrameResizePositionBottom : 0) | (g_edge.sides & RIGHT ? NSCursorFrameResizePositionRight : 0);
    [[NSCursor frameResizeCursorFromPosition:at inDirections:NSCursorFrameResizeDirectionsAll] set];
}

// Whether the person is dragging an edge, for a turn of the app: the window may have its next size in the one after.
int32_t bloodscape_edge_held(void) {
    NSWindow *win = g_edge.win;
    if (!win) return 0;
    g_edge.sized = NO;
    if (g_edge.late) {
        g_edge.late = NO;
        [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSZeroPoint modifierFlags:0
                                           timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:win.windowNumber context:nil
                                         eventNumber:AGAIN clickCount:1 pressure:1]
                 atStart:NO];
    }
    return 1;
}

// macOS takes every click beneath the title bar to move the window by, unless the view there says it doesn't want that.
void bloodscape_take_window_edge(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class view = NSClassFromString(@"UiMetalView");
        if (view) class_addMethod(view, @selector(mouseDownCanMoveWindow), (IMP)never, "c@:");
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:^NSEvent *(NSEvent *e) {
            g_down = e;
            end_edge();
            return e;
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillStartLiveResizeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            NSWindow *win = n.object;
            for (NSView *v in win.contentView.subviews) if ([v isKindOfClass:view]) { begin_edge(win); break; }
        }];
        for (NSNotificationName name in @[NSWindowDidChangeOcclusionStateNotification, NSWindowDidMiniaturizeNotification, NSWindowDidDeminiaturizeNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
                if (g_visibility_dirty || !ours_in(n.object)) return;
                g_visibility_dirty = YES;
                [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                                  timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
            }];
        // A pointer that moves without a drag has no button down: the release was lost.
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskMouseMoved handler:^NSEvent *(NSEvent *e) {
            // One of ours may still have been on its way when the drag ended. The view must not hear of it.
            if (!g_edge.win) return goes_on(e) ? nil : e;
            if (e.type == NSEventTypeLeftMouseDragged) { drag_edge(e); return nil; }
            if (e.type == NSEventTypeLeftMouseUp) drag_edge(e);
            end_edge();
            return e;
        }];
        // Then the release may go to another app, or to nobody.
        for (NSNotificationName name in @[NSApplicationDidResignActiveNotification, NSWindowDidResignKeyNotification, NSWindowWillCloseNotification,
                                          NSWindowWillMiniaturizeNotification, NSWindowWillEnterFullScreenNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
                if (n.object == NSApp || n.object == g_edge.win) end_edge();
            }];
        watch_windows();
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
