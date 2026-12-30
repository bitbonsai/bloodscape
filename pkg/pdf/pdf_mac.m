// One PDF of the window. Blood calls C; PDFDocument needs Objective-C messages. PDFKit rather than plain
// CGPDFDocument, because only PDFKit draws annotations: filled form fields, highlights, stamps.
//
// Everything that parses or draws runs on the document's own serial queue, so a slow or hostile file
// never holds up the window. Closing doesn't wait: what is queued finds `gone` set and returns.
#import <PDFKit/PDFKit.h>
#include <dlfcn.h>
#include <os/lock.h>
#include <stdatomic.h>

enum { OPENING, READY, LOCKED, BROKEN };
// More pages than this aren't shown.
enum { MAX_PAGES = 100000 };

@interface BloodscapePdf : NSObject {
@public
    NSData *body;
    PDFDocument *doc;
    dispatch_queue_t line;
    double *sizes;
    uint32_t pages;
    _Atomic uint32_t state;
    _Atomic bool gone;
    // Tiles asked for before the last `forget` are of an old zoom level.
    _Atomic uint64_t turn;
    os_unfair_lock lock;
    NSMutableArray<NSArray *> *done;
}
@end
@implementation BloodscapePdf
- (void)dealloc { free(sizes); }
@end

// Nil for no handle. Every function below takes that as a document without anything in it.
static BloodscapePdf *of(uint64_t handle) { return (__bridge BloodscapePdf *)(void *)handle; }

static uint32_t load(BloodscapePdf *m) {
    // Loaded on first use: a window that never shows a PDF doesn't pay for PDFKit.
    dlopen("/System/Library/Frameworks/PDFKit.framework/PDFKit", RTLD_LAZY);
    Class kind = NSClassFromString(@"PDFDocument");
    m->doc = kind ? [(PDFDocument *)[kind alloc] initWithData:m->body] : nil;
    if (!m->doc) return BROKEN;
    if (m->doc.isLocked && ![m->doc unlockWithPassword:@""]) return LOCKED;
    CGPDFDocumentRef raw = m->doc.documentRef;
    size_t count = MIN(m->doc.pageCount, (NSUInteger)MAX_PAGES);
    if (!raw || count == 0) return BROKEN;
    m->sizes = calloc(count * 2, sizeof(double));
    if (!m->sizes) return BROKEN;
    for (size_t i = 0; i < count; i++) {
        if (atomic_load(&m->gone)) return BROKEN;
        CGPDFPageRef page = CGPDFDocumentGetPage(raw, i + 1);
        if (!page) continue;
        CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
        bool turned = CGPDFPageGetRotationAngle(page) % 180 != 0;
        m->sizes[i * 2] = turned ? box.size.height : box.size.width;
        m->sizes[i * 2 + 1] = turned ? box.size.width : box.size.height;
    }
    m->pages = (uint32_t)count;
    return READY;
}

uint64_t bloodscape_pdf_open(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        BloodscapePdf *m = [BloodscapePdf new];
        m->body = bytes && len ? [NSData dataWithBytes:bytes length:len] : [NSData data];
        m->done = [NSMutableArray new];
        m->lock = OS_UNFAIR_LOCK_INIT;
        m->line = dispatch_queue_create("org.bloodscape.pdf",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        dispatch_async(m->line, ^{ @autoreleasepool { atomic_store(&m->state, load(m)); } });
        return (uint64_t)(__bridge_retained void *)m;
    }
}

void bloodscape_pdf_close(uint64_t handle) {
    if (!handle) return;
    BloodscapePdf *m = (__bridge_transfer BloodscapePdf *)(void *)handle;
    atomic_store(&m->gone, true);
}

uint32_t bloodscape_pdf_state(uint64_t handle) { return handle ? atomic_load(&of(handle)->state) : BROKEN; }
// The queue writes pages and sizes before it says READY, and never after.
static bool ready(BloodscapePdf *m) { return m && atomic_load(&m->state) == READY && m->sizes && m->pages; }
uint64_t bloodscape_pdf_pages(uint64_t handle) { return ready(of(handle)) ? of(handle)->pages : 0; }
uint64_t bloodscape_pdf_length(uint64_t handle) { return handle ? of(handle)->body.length : 0; }

// Width and height of each page in points, as it is shown. Nothing before the state is READY.
void bloodscape_pdf_sizes(uint64_t handle, double *out, size_t n) {
    BloodscapePdf *m = of(handle);
    if (!out || !ready(m)) return;
    memcpy(out, m->sizes, MIN(n, (size_t)m->pages * 2) * sizeof(double));
}

void bloodscape_pdf_bytes(uint64_t handle, uint8_t *out, size_t n) {
    if (!handle || !out || of(handle)->body.length == 0) return;
    NSData *body = of(handle)->body;
    memcpy(out, body.bytes, MIN(n, body.length));
}

// A tile: `w` by `h` pixels from `x`, `y` of a page that is `high` pixels tall.
typedef struct { uint64_t key; double kx, ky; int64_t high, x, y; uint32_t page, w, h, pad; } Ask;

// More than a tile may have on a side.
enum { MAX_TILE = 4096 };

// False when there is no such tile to draw, and then none comes. One that can't be drawn comes without pixels.
bool bloodscape_pdf_draw(uint64_t handle, const Ask *ask) {
    BloodscapePdf *m = of(handle);
    if (!ask || !ready(m)) return false;
    Ask a = *ask;
    if (a.key == 0 || a.w == 0 || a.h == 0 || a.w > MAX_TILE || a.h > MAX_TILE || a.page >= m->pages) return false;
    uint64_t turn = atomic_load(&m->turn);
    dispatch_async(m->line, ^{ @autoreleasepool {
        if (atomic_load(&m->gone) || atomic_load(&m->turn) != turn) return;
        NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)a.w * a.h * 4];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef g = !pixels ? NULL : CGBitmapContextCreate(pixels.mutableBytes, a.w, a.h, 8, (size_t)a.w * 4, space,
            (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(space);
        if (g) {
            CGContextSetRGBFillColor(g, 1, 1, 1, 1);
            CGContextFillRect(g, CGRectMake(0, 0, a.w, a.h));
            // CoreGraphics counts from the bottom, tiles from the top.
            CGContextTranslateCTM(g, (CGFloat)-a.x, (CGFloat)(a.y + (int64_t)a.h - a.high));
            CGContextScaleCTM(g, a.kx, a.ky);
            CGContextSetShouldSmoothFonts(g, false);
            CGContextSetInterpolationQuality(g, kCGInterpolationHigh);
            [[m->doc pageAtIndex:a.page] drawWithBox:kPDFDisplayBoxCropBox toContext:g];
            CGContextRelease(g);
        }
        // Without a context there is no blank tile either: whoever asked hears that it failed.
        NSData *made = g ? pixels : [NSData data];
        os_unfair_lock_lock(&m->lock);
        if (atomic_load(&m->turn) == turn) [m->done addObject:@[@(a.key), made]];
        os_unfair_lock_unlock(&m->lock);
    } });
    return true;
}

// The key of the oldest finished tile, 0 for none.
uint64_t bloodscape_pdf_ready(uint64_t handle) {
    BloodscapePdf *m = of(handle);
    if (!m) return 0;
    os_unfair_lock_lock(&m->lock);
    uint64_t key = [m->done.firstObject.firstObject unsignedLongLongValue];
    os_unfair_lock_unlock(&m->lock);
    return key;
}

// Moves its pixels to `out`. False when they don't fit exactly; the tile is gone either way.
bool bloodscape_pdf_take(uint64_t handle, uint8_t *out, size_t n) {
    BloodscapePdf *m = of(handle);
    if (!m) return false;
    os_unfair_lock_lock(&m->lock);
    NSData *pixels = m->done.firstObject.lastObject;
    if (pixels) [m->done removeObjectAtIndex:0];
    os_unfair_lock_unlock(&m->lock);
    if (!out || !pixels || n == 0 || pixels.length != n) return false;
    memcpy(out, pixels.bytes, n);
    return true;
}

void bloodscape_pdf_forget(uint64_t handle) {
    BloodscapePdf *m = of(handle);
    if (!m) return;
    os_unfair_lock_lock(&m->lock);
    atomic_fetch_add(&m->turn, 1);
    [m->done removeAllObjects];
    os_unfair_lock_unlock(&m->lock);
}
