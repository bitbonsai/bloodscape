// Native macOS context menu helper for Bloodscape.
// Minimal Objective-C is required here because Blood FFI cannot send Objective-C
// messages or instantiate an NSMenuItem target/action receiver directly.
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <stdlib.h>

@interface BloodscapeMenuTarget : NSObject
@property (nonatomic, assign) uint32_t chosen;
- (void)onItem:(NSMenuItem *)sender;
@end

@implementation BloodscapeMenuTarget
- (void)onItem:(NSMenuItem *)sender {
    self.chosen = (uint32_t)sender.tag;
}
@end

// Displays a synchronous native NSMenu at the current mouse location inside the key window.
// `spec` is UTF-8 newline-delimited rows: either "-" for a separator or "<id>\t<0|1>\t<label>".
// Returns the chosen item's id (> 0), or 0 if dismissed.
uint32_t bloodscape_show_context_menu(const uint8_t *spec, uint64_t spec_len) {
    @autoreleasepool {
        if (!spec || spec_len == 0) return 0;
        NSWindow *win = [NSApp keyWindow];
        if (!win) win = [NSApp mainWindow];
        NSView *view = win ? [win contentView] : nil;
        if (!view) return 0;

        NSString *raw = [[NSString alloc] initWithBytes:spec
                                                 length:(NSUInteger)spec_len
                                               encoding:NSUTF8StringEncoding];
        if (!raw || raw.length == 0) return 0;

        BloodscapeMenuTarget *target = [[BloodscapeMenuTarget alloc] init];
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        menu.autoenablesItems = NO;

        NSArray<NSString *> *lines = [raw componentsSeparatedByString:@"\n"];
        for (NSString *line in lines) {
            if (line.length == 0) continue;
            if ([line isEqualToString:@"-"]) {
                [menu addItem:[NSMenuItem separatorItem]];
                continue;
            }
            NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
            if (parts.count < 3) continue;
            long itemId = strtol(parts[0].UTF8String, NULL, 10);
            if (itemId <= 0) continue;
            BOOL enabled = [parts[1] isEqualToString:@"1"];
            NSString *label = parts[2];

            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:label
                                                          action:@selector(onItem:)
                                                   keyEquivalent:@""];
            item.tag = (NSInteger)itemId;
            item.target = target;
            item.enabled = enabled;
            [menu addItem:item];
        }

        if (menu.numberOfItems == 0) return 0;

        NSPoint screenPt = [NSEvent mouseLocation];
        NSPoint winPt = [win convertPointFromScreen:screenPt];
        NSPoint viewPt = [view convertPoint:winPt fromView:nil];
        [menu popUpMenuPositioningItem:nil atLocation:viewPt inView:view];
        return target.chosen;
    }
}
