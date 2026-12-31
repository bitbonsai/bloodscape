// The top of the window for a location bar that lies where macOS has its title bar.
// Minimal Objective-C is required here because pkg/ui has no way to say which part of its view moves the window,
// and Blood FFI cannot answer an Objective-C message.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdint.h>

static BOOL never(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }
static NSEvent *g_down;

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
    });
}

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
