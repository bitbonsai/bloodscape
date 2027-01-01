// The Metal side of pkg/compositor: a device, a table of textures, a ring of IOSurfaces and a loop that runs the
// passes plan.blood made. It decides nothing about layers. Only what needs Objective-C messages or CoreFoundation
// objects is here, because Blood's FFI calls plain C functions.
//
// One thread calls it for one handle at a time. Metal's completion handler runs elsewhere and touches only `Turns`.
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#include <malloc/malloc.h>
#include <stdatomic.h>
#include <time.h>
#import <objc/runtime.h>

// As in plan.blood.
enum { FIRST_TARGET = 1025, SLOTS = FIRST_TARGET + 32, RING = 3, PIPES = 4, QUAD_BYTES = 224, CLIP_BYTES = 80, VAL_BYTES = 16 };
typedef struct { uint32_t pipe, source, quad, pad, cut[4]; } Cmd;
typedef struct { uint32_t slot, clear, first, count; float ink[4]; } Pass;
_Static_assert(sizeof(Cmd) == 32 && sizeof(Pass) == 32, "plan.blood");

// As in gl.blood.
enum { GL_SLOTS = 1025, GL_DEPTH = 1, GL_STENCIL = 2, GL_SMOOTH = 4, GL_KEEP = 8, UNIFORMS = 16, SHAPES = 4, KINDS = 4, GL_TEXTURE = 2, GL_RENDER = 3, GL_TRANSIENT = 1, GL_OPAQUE = 2 };
#define GL_EXTRA UINT32_MAX
typedef struct { uint32_t w, h, d, shape, format, levels; } GlTexture;
typedef struct { uint32_t w, h, format, samples, flags; } GlRender;
typedef struct { uint32_t color, slot, level, layer, depth, depth_slot, depth_level, depth_layer, w, h, samples, flags; } GlTarget;
typedef struct { uint32_t target, first, count, clear; float color[4]; float depth; uint32_t stencil, pad[2]; } GlPass;
typedef struct { uint32_t location, slot, offset, stride, divisor, kind, size, flags, value[4]; } GlAttr;
typedef struct { uint32_t vertex, index, slot, min, mag, wrap_s, wrap_t, wrap_r, compare, what, pad; float min_lod, max_lod; } GlLook;
typedef struct {
    uint32_t clear, program, mode, first, count, instances, index, index_slot, attrs, attr_count, looks, look_count, words, word_count;
    uint32_t state[45], target, blit, from, smooth, pad;
} GlCmd;
typedef struct { uint32_t fresh, stencil; float depth; uint32_t pad; float color[4]; } GlStart;
_Static_assert(sizeof(GlAttr) == 48 && sizeof(GlLook) == 52 && sizeof(GlCmd) == 256 && sizeof(GlStart) == 32, "gl.blood");
_Static_assert(sizeof(GlRender) == 20 && sizeof(GlTarget) == 48 && sizeof(GlPass) == 48, "gl.blood");

#define BUSY 0uLL
#define FAILED UINT64_MAX

// The last turn the GPU is through with, the last one that worked, and how long that took.
@interface BloodscapeTurns : NSObject {
@public
    _Atomic uint64_t done, good, gpu_ns;
    // The same for the frames of WebGL canvases.
    _Atomic uint64_t gl_done, gl_ns;
}
@end
@implementation BloodscapeTurns
@end

@interface BloodscapeProgram : NSObject {
@public
    id<MTLFunction> vertex, fragment;
    uint32_t uniforms;
    // It reads what gl.blood says and no more: looked at with its first pipeline.
    bool checked, bad;
}
@end
@implementation BloodscapeProgram
@end

// A WebGL canvas. What it shows is the texture in its slot.
@interface BloodscapeCanvas : NSObject {
@public
    uint32_t w, h, flags;
    // The GPU gave up on an upload or a frame, so what is in here isn't what the page has sent.
    _Atomic bool broken;
    id<MTLTexture> smooth, depth;
    id<MTLBuffer> buffers[GL_SLOTS];
    id<MTLTexture> textures[GL_SLOTS];
    // A depth texture as shaders read it. What is drawn on can't have its channels in another order.
    id<MTLTexture> views[GL_SLOTS];
    id<MTLTexture> rbs[GL_SLOTS];
    NSMutableDictionary<NSNumber *, BloodscapeProgram *> *programs;
    NSMutableDictionary<NSData *, id<MTLRenderPipelineState>> *pipes;
    NSMutableDictionary<NSData *, id<MTLDepthStencilState>> *depths;
    NSMutableDictionary<NSData *, id<MTLSamplerState>> *samplers;
}
@end
@implementation BloodscapeCanvas
@end

@interface BloodscapeGpu : NSObject {
@public
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLRenderPipelineState> pipes[PIPES];
    id<MTLTexture> slots[SLOTS];
    IOSurfaceRef surfaces[RING];
    id<MTLTexture> frames[RING];
    uint64_t turn[RING];
    uint64_t next;
    id<MTLCommandBuffer> last, uploads;
    id<MTLBlitCommandEncoder> blit;
    BloodscapeTurns *turns;
    NSMutableDictionary<NSNumber *, BloodscapeCanvas *> *canvases;
    uint64_t gl_next;
    id<MTLLibrary> gl_clear;
    // By shape, then by what a texel is: a float, an integer, one without sign, a depth.
    id<MTLTexture> black[SHAPES * KINDS];
    id<MTLCommandBuffer> gl_last;
    uint64_t last_purge_ns;
}
@end
@implementation BloodscapeGpu
- (void)dealloc {
    for (int i = 0; i < RING; i++) if (surfaces[i]) CFRelease(surfaces[i]);
}
@end

// A frame that another set of frames reads. It counts as in use for as long.
@interface BloodscapeLoan : NSObject {
    IOSurfaceRef surface;
}
- (instancetype)initWith:(IOSurfaceRef)s;
@end
@implementation BloodscapeLoan
- (instancetype)initWith:(IOSurfaceRef)s {
    if ((self = [super init])) {
        surface = (IOSurfaceRef)CFRetain(s);
        IOSurfaceIncrementUseCount(s);
    }
    return self;
}
- (void)dealloc {
    IOSurfaceDecrementUseCount(surface);
    CFRelease(surface);
}
@end

static BloodscapeGpu *gpu_of(uint64_t g) { return (__bridge BloodscapeGpu *)(void *)(uintptr_t)g; }

// Returns freed large/small empty malloc magazines to macOS at most once every 2s so
// one-shot page-load bursts (images, layer uploads, media decode) don't stay resident.
static void maybe_purge_malloc(BloodscapeGpu *g, bool force) {
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!force && g->last_purge_ns != 0 && now - g->last_purge_ns < 2000000000ULL) return;
    g->last_purge_ns = now;
    malloc_zone_pressure_relief(NULL, 0);
}

static void raise_to(_Atomic uint64_t *at, uint64_t turn) {
    uint64_t was = atomic_load(at);
    while (was < turn && !atomic_compare_exchange_weak(at, &was, turn)) {}
}

static void settle(BloodscapeTurns *t, id<MTLCommandBuffer> cb, uint64_t turn) {
    if (cb.status != MTLCommandBufferStatusError) {
        atomic_store(&t->gpu_ns, (uint64_t)((cb.GPUEndTime - cb.GPUStartTime) * 1e9));
        raise_to(&t->good, turn);
    }
    raise_to(&t->done, turn);
}

// What was there is multiplied with `kept`. Zero leaves the blending to the shader.
static id<MTLRenderPipelineState> make_pipe(BloodscapeGpu *g, id<MTLLibrary> lib, NSString *name, MTLBlendFactor kept, NSError **error) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"quad_vs"];
    d.fragmentFunction = [lib newFunctionWithName:name];
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.pixelFormat = MTLPixelFormatBGRA8Unorm;
    if (kept != MTLBlendFactorZero) {
        c.blendingEnabled = YES;
        // Of a mask only its alpha counts.
        c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = kept == MTLBlendFactorSourceAlpha ? MTLBlendFactorZero : MTLBlendFactorOne;
        c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = kept;
    }
    return [g->device newRenderPipelineStateWithDescriptor:d error:error];
}

// A handle, or 0 with the reason in `why`.
uint64_t bloodscape_gpu_open(const uint8_t *msl, size_t msl_len, uint8_t *why, size_t why_len) {
    @autoreleasepool {
        NSError *error = nil;
        BloodscapeGpu *g = [BloodscapeGpu new];
        g->device = MTLCreateSystemDefaultDevice();
        g->queue = [g->device newCommandQueue];
        g->turns = [BloodscapeTurns new];
        g->next = 1;
        g->gl_next = 1;
        g->canvases = [NSMutableDictionary new];
        if (g->queue) {
            NSString *text = [[NSString alloc] initWithBytes:msl length:msl_len encoding:NSUTF8StringEncoding];
            id<MTLLibrary> lib = text ? [g->device newLibraryWithSource:text options:nil error:&error] : nil;
            if (lib) {
                g->pipes[0] = make_pipe(g, lib, @"over_fs", MTLBlendFactorOneMinusSourceAlpha, &error);
                // Reading the pixel below takes an Apple GPU. Others blend everything as `normal`.
                NSError *skip = nil;
                g->pipes[1] = [g->device supportsFamily:MTLGPUFamilyApple1] ? make_pipe(g, lib, @"blend_fs", MTLBlendFactorZero, &skip) : g->pipes[0];
                g->pipes[2] = make_pipe(g, lib, @"blur_fs", MTLBlendFactorZero, &error);
                g->pipes[3] = make_pipe(g, lib, @"over_fs", MTLBlendFactorSourceAlpha, &error);
                if (g->pipes[0] && g->pipes[1] && g->pipes[2] && g->pipes[3]) return (uint64_t)(uintptr_t)CFBridgingRetain(g);
                if (!error) error = skip;
            }
        }
        const char *text = error ? error.localizedDescription.UTF8String : "no Metal device";
        if (why && why_len) strlcpy((char *)why, text ? text : "", why_len);
        return 0;
    }
}

void bloodscape_gpu_close(uint64_t handle) {
    if (!handle) return;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        [g->last waitUntilCompleted];
        [g->gl_last waitUntilCompleted];
        CFRelease((void *)(uintptr_t)handle);
    }
}

// Makes the texture of a slot, or frees it when w is 0. Work the GPU still has keeps the old one.
// Kind: 0 RGBA, 1 BGRA, 2 a target.
uint64_t bloodscape_gpu_texture(uint64_t handle, uint32_t slot, uint32_t w, uint32_t h, uint32_t kind) {
    if (!handle || slot == 0 || slot >= SLOTS || w > 16384 || h > 16384) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        g->slots[slot] = nil;
        [g->canvases removeObjectForKey:@(slot)];
        if (w == 0 || h == 0) return 1;
        MTLTextureDescriptor *d = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:kind == 0 ? MTLPixelFormatRGBA8Unorm : MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
        d.usage = kind == 2 ? MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget : MTLTextureUsageShaderRead;
        d.storageMode = MTLStorageModePrivate;
        g->slots[slot] = [g->device newTextureWithDescriptor:d];
        return g->slots[slot] ? 1 : 0;
    }
}

// Command buffers retain the texture. Pin its decoder buffer until the last GPU reader finishes.
uint64_t bloodscape_gpu_video(uint64_t handle, uint32_t slot, uint64_t pixel) {
    if (!handle || !pixel || !slot || slot >= FIRST_TARGET) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        CVPixelBufferRef p = (CVPixelBufferRef)(uintptr_t)pixel;
        IOSurfaceRef surface = CVPixelBufferGetIOSurface(p);
        if (!surface || CVPixelBufferGetPixelFormatType(p) != kCVPixelFormatType_32BGRA) return 0;
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:CVPixelBufferGetWidth(p) height:CVPixelBufferGetHeight(p) mipmapped:NO];
        d.storageMode = g->device.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged;
        d.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> t = [g->device newTextureWithDescriptor:d iosurface:surface plane:0];
        if (!t) return 0;
        static char key;
        objc_setAssociatedObject(t, &key, (__bridge id)p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        g->slots[slot] = t;
        maybe_purge_malloc(g, false);
        return 1;
    }
}

// Another set of frames on the same device and queue, with the shaders that are there already: for what the window draws of its own.
uint64_t bloodscape_gpu_beside(uint64_t handle) {
    if (!handle) return 0;
    @autoreleasepool {
        BloodscapeGpu *of = gpu_of(handle), *g = [BloodscapeGpu new];
        g->device = of->device;
        g->queue = of->queue;
        for (int i = 0; i < PIPES; i++) g->pipes[i] = of->pipes[i];
        g->turns = [BloodscapeTurns new];
        g->next = 1;
        g->gl_next = 1;
        g->canvases = [NSMutableDictionary new];
        return (uint64_t)(uintptr_t)CFBridgingRetain(g);
    }
}

// A batch retains each staging buffer and the exact texture it writes, even if a later note replaces its slot.
void bloodscape_gpu_finish_uploads(uint64_t handle) {
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        if (!g || !g->blit) return;
        [g->blit endEncoding];
        g->blit = nil;
        [g->uploads commit];
        g->uploads = nil;
    }
}

// Copies pixels into a texture after the frames already sent, which still show the old ones.
uint64_t bloodscape_gpu_upload(uint64_t handle, uint32_t slot, uint32_t x, uint32_t y, uint32_t w, uint32_t h, const uint8_t *px, size_t len, uint32_t batch) {
    if (!handle || slot == 0 || slot >= FIRST_TARGET || !px || w == 0 || h == 0 || w > 16384 || h > 16384 || len != (size_t)w * h * 4) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        id<MTLTexture> t = g->slots[slot];
        if (!t || x > t.width || y > t.height || w > t.width - x || h > t.height - y) return 0;
        id<MTLBuffer> b = [g->device newBufferWithBytes:px length:len options:MTLResourceStorageModeShared];
        if (!b) return 0;
        if (!g->blit) {
            g->uploads = [g->queue commandBuffer];
            g->blit = [g->uploads blitCommandEncoder];
            if (!g->blit) { g->uploads = nil; return 0; }
        }
        [g->blit copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:(NSUInteger)w * 4 sourceBytesPerImage:len sourceSize:MTLSizeMake(w, h, 1)
                toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(x, y, 0)];
        if (!batch) bloodscape_gpu_finish_uploads(handle);
        if (len >= 1048576) maybe_purge_malloc(g, false);
        return 1;
    }
}

// The newest finished frame, or -1. A frame that failed is never it.
static int newest(BloodscapeGpu *g) {
    uint64_t good = atomic_load(&g->turns->good);
    for (int i = 0; i < RING; i++) if (good && g->turn[i] == good) return i;
    return -1;
}

// Puts the newest finished frame of `from` in a slot, without a copy. Its width and height, or 0 when there is none. Command buffers retain
// the texture, and that the loan, so `from` doesn't draw on the surface before the last one that reads it is through.
uint64_t bloodscape_gpu_borrow(uint64_t handle, uint32_t slot, uint64_t from) {
    if (!handle || !from || !slot || slot >= FIRST_TARGET) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle), *o = gpu_of(from);
        g->slots[slot] = nil;
        int i = newest(o);
        if (i < 0 || !o->frames[i] || o->device != g->device) return 0;
        id<MTLTexture> t = [o->frames[i] newTextureViewWithPixelFormat:o->frames[i].pixelFormat];
        if (!t) return 0;
        static char key;
        objc_setAssociatedObject(t, &key, [[BloodscapeLoan alloc] initWith:o->surfaces[i]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        g->slots[slot] = t;
        return (uint64_t)t.width << 32 | t.height;
    }
}

static bool make_frame(BloodscapeGpu *g, int i, uint32_t w, uint32_t h) {
    if (g->surfaces[i]) CFRelease(g->surfaces[i]);
    g->surfaces[i] = NULL;
    g->frames[i] = nil;
    g->turn[i] = 0;
    size_t row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (size_t)w * 4);
    NSDictionary *want = @{
        (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
        (id)kIOSurfaceBytesPerRow: @(row), (id)kIOSurfacePixelFormat: @(kCVPixelFormatType_32BGRA),
    };
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)want);
    if (!s) return false;
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    // A backdrop blur reads the frame while it is being made.
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    d.storageMode = g->device.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged;
    g->frames[i] = [g->device newTextureWithDescriptor:d iosurface:s plane:0];
    g->surfaces[i] = s;
    return g->frames[i] != nil;
}

static id<MTLBuffer> buffer_of(BloodscapeGpu *g, const void *at, size_t len) {
    static const uint8_t none[256];
    return len ? [g->device newBufferWithBytes:at length:len options:MTLResourceStorageModeShared]
               : [g->device newBufferWithBytes:none length:sizeof none options:MTLResourceStorageModeShared];
}

// Runs a frame on a surface nobody uses. Its turn, BUSY when every surface is still in use, or FAILED.
uint64_t bloodscape_gpu_render(uint64_t handle, uint32_t w, uint32_t h, const Pass *passes, size_t n_passes, const Cmd *cmds, size_t n_cmds,
                           const void *quads, size_t n_quads, const void *clips, size_t n_clips, const void *vals, size_t n_vals) {
    if (!handle || w == 0 || h == 0 || w > 16384 || h > 16384) return FAILED;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        uint64_t done = atomic_load(&g->turns->done);
        // Not the newest: the caller may be about to show it. The window's renderer marks the one it shows in use.
        int keep = newest(g), at = -1;
        for (int i = 0; i < RING && at < 0; i++) {
            if (i == keep || g->turn[i] > done || (g->surfaces[i] && IOSurfaceIsInUse(g->surfaces[i]))) continue;
            at = i;
        }
        if (at < 0) return BUSY;
        id<MTLTexture> frame = g->frames[at];
        if (!frame || frame.width != w || frame.height != h) {
            if (!make_frame(g, at, w, h)) return FAILED;
            frame = g->frames[at];
        }
        id<MTLBuffer> qb = buffer_of(g, quads, n_quads * QUAD_BYTES), kb = buffer_of(g, clips, n_clips * CLIP_BYTES), vb = buffer_of(g, vals, n_vals * VAL_BYTES);
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        if (!qb || !kb || !vb || !cb) return FAILED;
        for (size_t i = 0; i < n_passes; i++) {
            Pass p = passes[i];
            id<MTLTexture> to = p.slot == 0 ? frame : (p.slot >= FIRST_TARGET && p.slot < SLOTS ? g->slots[p.slot] : nil);
            if (!to || p.first > n_cmds || p.count > n_cmds - p.first) return FAILED;
            MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor new];
            d.colorAttachments[0].texture = to;
            d.colorAttachments[0].loadAction = p.clear ? MTLLoadActionClear : MTLLoadActionLoad;
            d.colorAttachments[0].storeAction = MTLStoreActionStore;
            d.colorAttachments[0].clearColor = MTLClearColorMake(p.ink[0], p.ink[1], p.ink[2], p.ink[3]);
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d];
            if (!e) return FAILED;
            [e setVertexBuffer:qb offset:0 atIndex:0];
            [e setFragmentBuffer:qb offset:0 atIndex:0];
            [e setFragmentBuffer:kb offset:0 atIndex:1];
            [e setFragmentBuffer:vb offset:0 atIndex:2];
            uint32_t pipe = PIPES;
            for (uint32_t k = p.first; k < p.first + p.count; k++) {
                Cmd c = cmds[k];
                // The plan is ours and right. A wrong one would end the process inside Metal, so look anyway.
                if (c.pipe >= PIPES || c.quad >= n_quads || c.cut[0] >= to.width || c.cut[1] >= to.height || c.cut[2] == 0 || c.cut[3] == 0) continue;
                id<MTLTexture> from = c.source == 0 ? frame : (c.source < SLOTS ? g->slots[c.source] : nil);
                if (!from || (from == to && c.source != 0)) continue;
                if (c.pipe != pipe) { [e setRenderPipelineState:g->pipes[c.pipe]]; pipe = c.pipe; }
                [e setVertexBufferOffset:c.quad * QUAD_BYTES atIndex:0];
                [e setFragmentBufferOffset:c.quad * QUAD_BYTES atIndex:0];
                [e setFragmentTexture:from == to ? nil : from atIndex:0];
                [e setScissorRect:(MTLScissorRect){ c.cut[0], c.cut[1], MIN(c.cut[2], to.width - c.cut[0]), MIN(c.cut[3], to.height - c.cut[1]) }];
                [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
            }
            [e endEncoding];
        }
        if (!g->device.hasUnifiedMemory) {
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            [b synchronizeResource:frame];
            [b endEncoding];
        }
        uint64_t turn = g->next++;
        g->turn[at] = turn;
        g->last = cb;
        BloodscapeTurns *turns = g->turns;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { settle(turns, b, turn); }];
        [cb commit];
        maybe_purge_malloc(g, false);
        return turn;
    }
}

// Waits for the last frame sent. Gives the newest finished turn, which is lower when that one failed.
uint64_t bloodscape_gpu_wait(uint64_t handle) {
    if (!handle) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        if (g->last) {
            [g->last waitUntilCompleted];
            settle(g->turns, g->last, g->next - 1);
        }
        int i = newest(g);
        return i < 0 ? 0 : g->turn[i];
    }
}

// After unbinding, even in-flight frames can go: command buffers and loans own their references.
void bloodscape_gpu_trim(uint64_t handle, uint32_t all) {
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        if (!g || (!all && atomic_load(&g->turns->done) != g->next - 1)) return;
        g->last = nil;
        if (all) g->gl_last = nil;
        int keep = all ? -1 : newest(g);
        for (int i = 0; i < RING; i++) {
            if (i == keep || !g->surfaces[i] || (!all && IOSurfaceIsInUse(g->surfaces[i]))) continue;
            g->frames[i] = nil;
            CFRelease(g->surfaces[i]);
            g->surfaces[i] = NULL;
            g->turn[i] = 0;
        }
        maybe_purge_malloc(g, true);
    }
}

// The newest finished frame's IOSurfaceRef, still ours, and its turn. 0 when there is none.
uint64_t bloodscape_gpu_surface(uint64_t handle, uint64_t *turn) {
    if (!handle) return 0;
    BloodscapeGpu *g = gpu_of(handle);
    int i = newest(g);
    *turn = i < 0 ? 0 : g->turn[i];
    return i < 0 ? 0 : (uint64_t)(uintptr_t)g->surfaces[i];
}

// How long the GPU took for the last frame it finished.
uint64_t bloodscape_gpu_time(uint64_t handle) { return handle ? atomic_load(&gpu_of(handle)->turns->gpu_ns) : 0; }

// Copies the newest finished frame, BGRA rows without gaps. For tests and captures. The bytes written, or 0.
uint64_t bloodscape_gpu_read(uint64_t handle, uint8_t *into, size_t len) {
    if (!handle) return 0;
    BloodscapeGpu *g = gpu_of(handle);
    int i = newest(g);
    if (i < 0 || !into) return 0;
    IOSurfaceRef s = g->surfaces[i];
    size_t row = IOSurfaceGetWidth(s) * 4, h = IOSurfaceGetHeight(s);
    if (len < row * h || IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return 0;
    const uint8_t *from = IOSurfaceGetBaseAddress(s);
    size_t pitch = IOSurfaceGetBytesPerRow(s);
    for (size_t y = 0; y < h; y++) memcpy(into + y * row, from + y * pitch, row);
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    return row * h;
}

// WebGL canvases. gl.blood has checked every number that comes here against what the page has sent, so nothing below
// can reach outside a buffer. The shaders are the page's: `program_ok` looks at what they bind.

static BloodscapeCanvas *canvas_of(BloodscapeGpu *g, uint32_t slot) { return g->canvases[@(slot)]; }

static void gl_ended(BloodscapeCanvas *c, bool failed) { if (failed) atomic_store(&c->broken, true); }
static void gl_watch(BloodscapeCanvas *c, id<MTLCommandBuffer> cb) {
    [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { gl_ended(c, b.status == MTLCommandBufferStatusError); }];
}

// Whether something the GPU did for a canvas has failed since. Known once the work is done.
uint64_t bloodscape_gpu_gl_broken(uint64_t handle, uint32_t slot) {
    if (!handle) return 0;
    BloodscapeCanvas *c = canvas_of(gpu_of(handle), slot);
    return c && atomic_load(&c->broken) ? 1 : 0;
}
// For tests: as if its last command buffer had ended in an error.
void bloodscape_gpu_gl_break(uint64_t handle, uint32_t slot) {
    if (!handle) return;
    BloodscapeCanvas *c = canvas_of(gpu_of(handle), slot);
    if (c) gl_ended(c, true);
}
// Whether samples and depth of a canvas that doesn't keep them take no memory of their own.
static bool tiled(BloodscapeGpu *g) { return [g->device supportsFamily:MTLGPUFamilyApple1]; }
uint64_t bloodscape_gpu_gl_tiled(uint64_t handle) { return handle && tiled(gpu_of(handle)) ? 1 : 0; }

// Makes the canvas of a slot, or gives it another size. It is blank until its first frame.
uint64_t bloodscape_gpu_gl_canvas(uint64_t handle, uint32_t slot, uint32_t w, uint32_t h, uint32_t flags) {
    if (!handle || slot == 0 || slot >= FIRST_TARGET || w == 0 || h == 0 || w > 16384 || h > 16384) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        if (!c) {
            c = [BloodscapeCanvas new];
            c->programs = [NSMutableDictionary new];
            c->pipes = [NSMutableDictionary new];
            c->depths = [NSMutableDictionary new];
            c->samplers = [NSMutableDictionary new];
            g->canvases[@(slot)] = c;
        } else if (c->flags != flags) {
            [c->pipes removeAllObjects];
        }
        c->w = w; c->h = h; c->flags = flags;
        c->smooth = c->depth = nil;
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModePrivate;
        id<MTLTexture> shown = [g->device newTextureWithDescriptor:d];
        g->slots[slot] = shown;
        // Samples and depth that no later frame needs stay in the tile memory of an Apple GPU.
        MTLStorageMode mode = !(flags & GL_KEEP) && tiled(g) ? MTLStorageModeMemoryless : MTLStorageModePrivate;
        d.usage = MTLTextureUsageRenderTarget;
        d.storageMode = mode;
        if (flags & GL_SMOOTH) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; }
        if (flags & GL_SMOOTH) c->smooth = [g->device newTextureWithDescriptor:d];
        if (flags & (GL_DEPTH | GL_STENCIL)) {
            d.pixelFormat = flags & GL_STENCIL ? MTLPixelFormatDepth32Float_Stencil8 : MTLPixelFormatDepth32Float;
            c->depth = [g->device newTextureWithDescriptor:d];
        }
        if (!shown || ((flags & GL_SMOOTH) && !c->smooth) || ((flags & (GL_DEPTH | GL_STENCIL)) && !c->depth)) return 0;
        // Fresh memory may hold what another page has drawn.
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
        p.colorAttachments[0].texture = shown;
        p.colorAttachments[0].loadAction = MTLLoadActionClear;
        p.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        if (!e) return 0;
        [e endEncoding];
        gl_watch(c, cb);
        [cb commit];
        return 1;
    }
}

// Writes bytes of a buffer, after the frames already sent. `fresh` makes it anew, and size 0 frees it.
uint64_t bloodscape_gpu_gl_buffer(uint64_t handle, uint32_t slot, uint32_t id_, uint32_t size, uint32_t from, uint32_t fresh, const uint8_t *px, size_t len) {
    if (!handle || id_ == 0 || id_ >= GL_SLOTS) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        if (!c) return 0;
        if (size == 0) { c->buffers[id_] = nil; return 1; }
        if (!px || len == 0 || len > size || from > size - len) return 0;
        if (fresh) {
            id<MTLBuffer> b = [g->device newBufferWithLength:size options:MTLResourceStorageModeShared];
            if (!b) return 0;
            if (len != size) memset(b.contents, 0, size);
            memcpy((uint8_t *)b.contents + from, px, len);
            c->buffers[id_] = b;
            return 1;
        }
        id<MTLBuffer> to = c->buffers[id_];
        if (!to || to.length != size) return 0;
        id<MTLBuffer> b = [g->device newBufferWithBytes:px length:len options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        if (!b || !e) return 0;
        [e copyFromBuffer:b sourceOffset:0 toBuffer:to destinationOffset:from size:len];
        [e endEncoding];
        gl_watch(c, cb);
        [cb commit];
        return 1;
    }
}

static id<MTLTexture> gl_make_texture(BloodscapeGpu *g, GlTexture t) {
    static const MTLPixelFormat formats[7] = { MTLPixelFormatRGBA8Unorm, MTLPixelFormatRGBA8Unorm_sRGB, MTLPixelFormatRGBA16Float, MTLPixelFormatRGBA32Float, MTLPixelFormatDepth32Float, MTLPixelFormatRGBA32Sint, MTLPixelFormatRGBA32Uint };
    static const MTLTextureType types[SHAPES] = { MTLTextureType2D, MTLTextureTypeCube, MTLTextureType3D, MTLTextureType2DArray };
    if (t.shape >= SHAPES || t.format >= 7 || !t.w || !t.h || !t.d || !t.levels) return nil;
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = types[t.shape];
    d.pixelFormat = formats[t.format];
    d.width = t.w;
    d.height = t.h;
    d.depth = t.shape == 2 ? t.d : 1;
    d.arrayLength = t.shape == 3 ? t.d : 1;
    d.mipmapLevelCount = t.levels;
    d.usage = MTLTextureUsageShaderRead;
    // Framebuffers may draw on all but integers and volumes.
    if (t.format <= 4 && t.shape != 2) d.usage |= MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModePrivate;
    return [g->device newTextureWithDescriptor:d];
}
// What shaders read of it. WebGL has a depth in red alone, and Apple's GPUs would give it in green and blue too.
static id<MTLTexture> gl_view(id<MTLTexture> t, GlTexture of) {
    if (!t || of.format != 4) return t;
    return [t newTextureViewWithPixelFormat:t.pixelFormat textureType:t.textureType levels:NSMakeRange(0, t.mipmapLevelCount)
                                     slices:NSMakeRange(0, t.textureType == MTLTextureTypeCube ? 6 : t.arrayLength)
                                    swizzle:MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleZero, MTLTextureSwizzleZero, MTLTextureSwizzleOne)];
}
// Copies `n` layers of a level from `z` on. The command buffer is on its way then, or nil.
static id<MTLCommandBuffer> gl_fill(BloodscapeGpu *g, id<MTLTexture> to, GlTexture t, uint32_t level, uint32_t z, uint32_t n, const uint8_t *px, size_t len) {
    static const uint32_t texels[7] = { 4, 4, 8, 16, 4, 16, 16 };
    if (!to || !px || t.format >= 7 || t.shape >= SHAPES || level >= t.levels) return nil;
    size_t w = MAX(t.w >> level, 1u), h = MAX(t.h >> level, 1u), layers = t.shape == 2 ? MAX(t.d >> level, 1u) : t.d;
    size_t row = w * texels[t.format], one = row * h;
    if (n == 0 || n > layers || z > layers - n || len != one * n) return nil;
    id<MTLBuffer> b = [g->device newBufferWithBytes:px length:len options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [g->queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    if (!e) return nil;
    if (b && t.shape == 2) {
        [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:one sourceSize:MTLSizeMake(w, h, n)
                toTexture:to destinationSlice:0 destinationLevel:level destinationOrigin:MTLOriginMake(0, 0, z)];
    } else if (b) {
        for (uint32_t i = 0; i < n; i++)
            [e copyFromBuffer:b sourceOffset:one * i sourceBytesPerRow:row sourceBytesPerImage:one sourceSize:MTLSizeMake(w, h, 1)
                    toTexture:to destinationSlice:z + i destinationLevel:level destinationOrigin:MTLOriginMake(0, 0, 0)];
    }
    [e endEncoding];
    return b ? cb : nil;
}

// Writes layers of a level of a texture. The first of level 0 make it anew, and w 0 frees it.
uint64_t bloodscape_gpu_gl_texture(uint64_t handle, uint32_t slot, uint32_t id_, const GlTexture *image, uint32_t level, uint32_t z, uint32_t n, const uint8_t *px, size_t len) {
    if (!handle || !image || id_ == 0 || id_ >= GL_SLOTS) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        GlTexture t = *image;
        if (!c) return 0;
        if (t.w == 0) { c->textures[id_] = c->views[id_] = nil; return 1; }
        if (level == 0 && z == 0) {
            c->textures[id_] = gl_make_texture(g, t);
            c->views[id_] = gl_view(c->textures[id_], t);
        }
        id<MTLTexture> to = c->textures[id_];
        if (!to || to.width != t.w || to.height != t.h || to.mipmapLevelCount != t.levels) return 0;
        id<MTLCommandBuffer> cb = gl_fill(g, to, t, level, z, n, px, len);
        if (!cb) return 0;
        gl_watch(c, cb);
        [cb commit];
        return 1;
    }
}

static bool gl_is_depth(MTLPixelFormat f) { return f == MTLPixelFormatDepth32Float || f == MTLPixelFormatDepth32Float_Stencil8; }
// Clears all of it. Fresh memory may hold what another page has drawn. The command buffer is on its way then, or nil.
static id<MTLCommandBuffer> gl_wipe(BloodscapeGpu *g, id<MTLTexture> t, bool opaque, double far) {
    id<MTLCommandBuffer> cb = [g->queue commandBuffer];
    NSUInteger slices = t.textureType == MTLTextureTypeCube ? 6 : t.arrayLength;
    for (NSUInteger level = 0; level < t.mipmapLevelCount; level++) {
        for (NSUInteger slice = 0; slice < slices; slice++) {
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
            bool deep = gl_is_depth(t.pixelFormat);
            MTLRenderPassAttachmentDescriptor *a = deep ? (MTLRenderPassAttachmentDescriptor *)p.depthAttachment : p.colorAttachments[0];
            a.texture = t;
            a.level = level;
            a.slice = slice;
            a.loadAction = MTLLoadActionClear;
            a.storeAction = MTLStoreActionStore;
            if (deep) p.depthAttachment.clearDepth = far;
            else p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, opaque ? 1 : 0);
            if (t.pixelFormat == MTLPixelFormatDepth32Float_Stencil8) {
                p.stencilAttachment.texture = t;
                p.stencilAttachment.loadAction = MTLLoadActionClear;
                p.stencilAttachment.storeAction = MTLStoreActionStore;
            }
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
            if (!e) return nil;
            [e endEncoding];
        }
    }
    return cb;
}

// Makes a texture that holds nothing yet, for a framebuffer to draw on.
uint64_t bloodscape_gpu_gl_blank(uint64_t handle, uint32_t slot, uint32_t id_, const GlTexture *image, uint32_t opaque) {
    if (!handle || !image || id_ == 0 || id_ >= GL_SLOTS || image->format > 4 || image->shape == 2) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        if (!c) return 0;
        id<MTLTexture> t = c->textures[id_] = gl_make_texture(g, *image);
        c->views[id_] = gl_view(t, *image);
        id<MTLCommandBuffer> cb = t ? gl_wipe(g, t, opaque, 0) : nil;
        if (!cb) return 0;
        gl_watch(c, cb);
        [cb commit];
        return 1;
    }
}

// Makes a renderbuffer, or frees it with w 0.
uint64_t bloodscape_gpu_gl_render(uint64_t handle, uint32_t slot, uint32_t id_, const GlRender *r) {
    static const MTLPixelFormat formats[8] = { MTLPixelFormatRGBA8Unorm, MTLPixelFormatRGBA8Unorm_sRGB, MTLPixelFormatRGBA16Float, MTLPixelFormatRGBA32Float, MTLPixelFormatDepth32Float, 0, 0, MTLPixelFormatDepth32Float_Stencil8 };
    if (!handle || !r || id_ == 0 || id_ >= GL_SLOTS) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        if (!c) return 0;
        c->rbs[id_] = nil;
        if (r->w == 0) return 1;
        if (r->format >= 8 || !formats[r->format] || (r->samples != 1 && r->samples != 4)) return 0;
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[r->format] width:r->w height:r->h mipmapped:NO];
        if (r->samples == 4) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; }
        // Every pass clears it and no pass needs it afterwards, so it stays in the tile memory of an Apple GPU.
        bool passing = (r->flags & GL_TRANSIENT) && tiled(g);
        d.storageMode = passing ? MTLStorageModeMemoryless : MTLStorageModePrivate;
        d.usage = MTLTextureUsageRenderTarget | (passing ? 0 : MTLTextureUsageShaderRead);
        id<MTLTexture> t = [g->device newTextureWithDescriptor:d];
        if (!t) return 0;
        if (!passing) {
            id<MTLCommandBuffer> cb = gl_wipe(g, t, r->flags & GL_OPAQUE, 1);
            if (!cb) return 0;
            gl_watch(c, cb);
            [cb commit];
        }
        c->rbs[id_] = t;
        return 1;
    }
}

// What a sampler without a texture reads. A comparison with it never holds, by the sampler.
static id<MTLTexture> gl_black(BloodscapeGpu *g, uint32_t what) {
    if (what >= SHAPES * KINDS) return nil;
    if (g->black[what]) return g->black[what];
    static const uint32_t formats[KINDS] = { 0, 5, 6, 4 };
    static const uint32_t words[KINDS][4] = { { 0xFF000000 }, { 0, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0 } };
    static const size_t sizes[KINDS] = { 4, 16, 16, 4 };
    uint32_t shape = what % SHAPES, kind = what / SHAPES;
    GlTexture t = { 1, 1, shape == 1 ? 6 : 1, shape, formats[kind], 1 };
    uint8_t px[6 * 16];
    for (int i = 0; i < 6; i++) memcpy(px + i * sizes[kind], words[kind], sizes[kind]);
    id<MTLTexture> made = gl_make_texture(g, t);
    id<MTLCommandBuffer> cb = gl_fill(g, made, t, 0, 0, t.d, px, sizes[kind] * t.d);
    if (!cb) return nil;
    [cb commit];
    return g->black[what] = gl_view(made, t);
}

// Compiles a program. 0 when Metal can't.
uint64_t bloodscape_gpu_gl_program(uint64_t handle, uint32_t slot, uint32_t id_, uint32_t uniforms, const uint8_t *msl, size_t len) {
    if (!handle || !msl || id_ == 0) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        if (!c) return 0;
        [c->programs removeObjectForKey:@(id_)];
        [c->pipes removeAllObjects];
        NSString *text = [[NSString alloc] initWithBytes:msl length:len encoding:NSUTF8StringEncoding];
        id<MTLLibrary> lib = text ? [g->device newLibraryWithSource:text options:nil error:nil] : nil;
        BloodscapeProgram *p = [BloodscapeProgram new];
        p->vertex = [lib newFunctionWithName:@"nv_vertex"];
        p->fragment = [lib newFunctionWithName:@"nv_fragment"];
        p->uniforms = uniforms;
        if (!p->vertex || !p->fragment || p->vertex.functionType != MTLFunctionTypeVertex || p->fragment.functionType != MTLFunctionTypeFragment) return 0;
        c->programs[@(id_)] = p;
        return 1;
    }
}

static MTLBlendFactor gl_factor(uint32_t x) {
    switch (x) {
        case 0: return MTLBlendFactorZero;
        case 768: return MTLBlendFactorSourceColor;
        case 769: return MTLBlendFactorOneMinusSourceColor;
        case 770: return MTLBlendFactorSourceAlpha;
        case 771: return MTLBlendFactorOneMinusSourceAlpha;
        case 772: return MTLBlendFactorDestinationAlpha;
        case 773: return MTLBlendFactorOneMinusDestinationAlpha;
        case 774: return MTLBlendFactorDestinationColor;
        case 775: return MTLBlendFactorOneMinusDestinationColor;
        case 776: return MTLBlendFactorSourceAlphaSaturated;
        case 32769: return MTLBlendFactorBlendColor;
        case 32770: return MTLBlendFactorOneMinusBlendColor;
        case 32771: return MTLBlendFactorBlendAlpha;
        case 32772: return MTLBlendFactorOneMinusBlendAlpha;
        default: return MTLBlendFactorOne;
    }
}
static MTLBlendOperation gl_equation(uint32_t x) {
    switch (x) {
        case 32775: return MTLBlendOperationMin;
        case 32776: return MTLBlendOperationMax;
        case 32778: return MTLBlendOperationSubtract;
        case 32779: return MTLBlendOperationReverseSubtract;
        default: return MTLBlendOperationAdd;
    }
}
static MTLCompareFunction gl_compare(uint32_t x) {
    switch (x) {
        case 512: return MTLCompareFunctionNever;
        case 513: return MTLCompareFunctionLess;
        case 514: return MTLCompareFunctionEqual;
        case 515: return MTLCompareFunctionLessEqual;
        case 516: return MTLCompareFunctionGreater;
        case 517: return MTLCompareFunctionNotEqual;
        case 518: return MTLCompareFunctionGreaterEqual;
        default: return MTLCompareFunctionAlways;
    }
}
static MTLStencilOperation gl_stencil(uint32_t x) {
    switch (x) {
        case 0: return MTLStencilOperationZero;
        case 7681: return MTLStencilOperationReplace;
        case 7682: return MTLStencilOperationIncrementClamp;
        case 7683: return MTLStencilOperationDecrementClamp;
        case 5386: return MTLStencilOperationInvert;
        case 34055: return MTLStencilOperationIncrementWrap;
        case 34056: return MTLStencilOperationDecrementWrap;
        default: return MTLStencilOperationKeep;
    }
}
static MTLVertexFormat gl_format(GlAttr a) {
    static const MTLVertexFormat table[10][4] = {
        { MTLVertexFormatUCharNormalized, MTLVertexFormatUChar2Normalized, MTLVertexFormatUChar3Normalized, MTLVertexFormatUChar4Normalized },
        { MTLVertexFormatCharNormalized, MTLVertexFormatChar2Normalized, MTLVertexFormatChar3Normalized, MTLVertexFormatChar4Normalized },
        { MTLVertexFormatUShortNormalized, MTLVertexFormatUShort2Normalized, MTLVertexFormatUShort3Normalized, MTLVertexFormatUShort4Normalized },
        { MTLVertexFormatShortNormalized, MTLVertexFormatShort2Normalized, MTLVertexFormatShort3Normalized, MTLVertexFormatShort4Normalized },
        { MTLVertexFormatUChar, MTLVertexFormatUChar2, MTLVertexFormatUChar3, MTLVertexFormatUChar4 },
        { MTLVertexFormatChar, MTLVertexFormatChar2, MTLVertexFormatChar3, MTLVertexFormatChar4 },
        { MTLVertexFormatUShort, MTLVertexFormatUShort2, MTLVertexFormatUShort3, MTLVertexFormatUShort4 },
        { MTLVertexFormatShort, MTLVertexFormatShort2, MTLVertexFormatShort3, MTLVertexFormatShort4 },
        { MTLVertexFormatHalf, MTLVertexFormatHalf2, MTLVertexFormatHalf3, MTLVertexFormatHalf4 },
        { MTLVertexFormatFloat, MTLVertexFormatFloat2, MTLVertexFormatFloat3, MTLVertexFormatFloat4 },
    };
    uint32_t n = (a.size - 1) & 3, whole = a.flags == 2 ? 4 : 0;
    switch (a.kind) {
        case 5121: return table[whole + 0][n];
        case 5120: return table[whole + 1][n];
        case 5123: return table[whole + 2][n];
        case 5122: return table[whole + 3][n];
        case 5131: case 36193: return table[8][n];
        case 5126: return table[9][n];
        case 5125: return (MTLVertexFormat)(MTLVertexFormatUInt + n);
        case 5124: return (MTLVertexFormat)(MTLVertexFormatInt + n);
        case 36255: return MTLVertexFormatInt1010102Normalized;
        case 33640: return MTLVertexFormatUInt1010102Normalized;
        default: return MTLVertexFormatInvalid;
    }
}

// The type of texture that a sampler has to read, by `GlLook.what`.
static bool texture_ok(id<MTLTextureBinding> t, uint32_t what) {
    static const MTLTextureType types[SHAPES] = { MTLTextureType2D, MTLTextureTypeCube, MTLTextureType3D, MTLTextureType2DArray };
    static const MTLDataType kinds[KINDS] = { MTLDataTypeFloat, MTLDataTypeInt, MTLDataTypeUInt, MTLDataTypeFloat };
    return what < SHAPES * KINDS && t.textureType == types[what % SHAPES] && t.textureDataType == kinds[what / SHAPES] && t.depthTexture == (what / SHAPES == 3) && t.arrayLength <= 1;
}

// Whether the shaders bind only what gl.blood has checked: the uniforms at their size, vertex buffers by way of the
// descriptor, and textures of the kinds it says at their places. The window has written them, so this finds only its
// own mistakes.
static bool stage_ok(NSArray<id<MTLBinding>> *list, uint32_t uniforms, uint32_t inputs, uint32_t looks, const uint32_t *whats) {
    for (id<MTLBinding> b in list) {
        if (!b.used) continue;
        if (b.type == MTLBindingTypeBuffer) {
            if (b.index == UNIFORMS) { if (((id<MTLBufferBinding>)b).bufferDataSize > uniforms) return false; }
            else if (b.index >= 16 || !(inputs & (1u << b.index))) return false;
        } else if (b.type == MTLBindingTypeTexture) {
            if (b.index >= 16 || !(looks & (1u << b.index)) || !texture_ok((id<MTLTextureBinding>)b, whats[b.index])) return false;
        } else if (b.type == MTLBindingTypeSampler) {
            if (b.index >= 16 || !(looks & (1u << b.index))) return false;
        } else {
            return false;
        }
    }
    return true;
}

// What a pass draws on.
typedef struct { uint32_t w, h, samples; MTLPixelFormat color, depth; bool deep, stencil; } Surface;

typedef struct { uint32_t program, color, depth, samples, how, src, dst, src_a, dst_a, eq, eq_a; struct { uint32_t kind, size, flags, stride, divisor; } in[16]; } PipeKey;

static id<MTLRenderPipelineState> gl_pipe(BloodscapeGpu *g, BloodscapeCanvas *c, const GlCmd *m, const GlAttr *attrs, const GlLook *looks, Surface u) {
    const uint32_t *s = m->state;
    PipeKey key;
    memset(&key, 0, sizeof key);
    key.color = (uint32_t)u.color;
    key.depth = (uint32_t)u.depth;
    key.samples = u.samples;
    // Clears have no program: `how` keeps the colour mask and what else goes into a pipeline.
    key.how = s[10] & 0xF81;
    if (m->clear) {
        key.how = m->clear & 16384 ? s[10] & 0xF00 : 0;
    } else {
        key.program = m->program;
        if (s[10] & 1) { key.src = s[13]; key.dst = s[14]; key.src_a = s[15]; key.dst_a = s[16]; key.eq = s[17]; key.eq_a = s[18]; }
        for (uint32_t i = 0; i < m->attr_count; i++) {
            GlAttr a = attrs[i];
            if (a.location >= 16) return nil;
            if (a.slot) { key.in[a.location].kind = a.kind; key.in[a.location].size = a.size; key.in[a.location].flags = a.flags; key.in[a.location].stride = a.stride; key.in[a.location].divisor = a.divisor; }
        }
    }
    NSData *name = [NSData dataWithBytes:&key length:sizeof key];
    id<MTLRenderPipelineState> had = c->pipes[name];
    if (had) return had;
    BloodscapeProgram *p = m->clear ? nil : c->programs[@(m->program)];
    if (!m->clear && (!p || p->bad)) return nil;
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = p ? p->vertex : [g->gl_clear newFunctionWithName:@"clear_vs"];
    d.fragmentFunction = p ? p->fragment : [g->gl_clear newFunctionWithName:@"clear_fs"];
    d.rasterSampleCount = u.samples;
    d.depthAttachmentPixelFormat = u.depth;
    if (u.depth == MTLPixelFormatDepth32Float_Stencil8) d.stencilAttachmentPixelFormat = u.depth;
    MTLRenderPipelineColorAttachmentDescriptor *a = d.colorAttachments[0];
    a.pixelFormat = u.color;
    a.writeMask = (key.how & 0x100 ? MTLColorWriteMaskRed : 0) | (key.how & 0x200 ? MTLColorWriteMaskGreen : 0) | (key.how & 0x400 ? MTLColorWriteMaskBlue : 0) | (key.how & 0x800 ? MTLColorWriteMaskAlpha : 0);
    uint32_t inputs = 0;
    if (p) {
        d.alphaToCoverageEnabled = (key.how & 0x80) && u.samples > 1;
        if (key.how & 1) {
            a.blendingEnabled = YES;
            a.sourceRGBBlendFactor = gl_factor(key.src);
            a.destinationRGBBlendFactor = gl_factor(key.dst);
            a.sourceAlphaBlendFactor = gl_factor(key.src_a);
            a.destinationAlphaBlendFactor = gl_factor(key.dst_a);
            a.rgbBlendOperation = gl_equation(key.eq);
            a.alphaBlendOperation = gl_equation(key.eq_a);
        }
        MTLVertexDescriptor *v = [MTLVertexDescriptor vertexDescriptor];
        for (uint32_t i = 0; i < m->attr_count; i++) {
            GlAttr x = attrs[i];
            uint32_t n = x.location;
            inputs |= 1u << n;
            v.attributes[n].bufferIndex = n;
            v.attributes[n].offset = 0;
            if (x.slot) {
                v.attributes[n].format = gl_format(x);
                v.layouts[n].stride = x.stride;
                v.layouts[n].stepFunction = x.divisor ? MTLVertexStepFunctionPerInstance : MTLVertexStepFunctionPerVertex;
                v.layouts[n].stepRate = x.divisor ? x.divisor : 1;
            } else {
                // The program says of which kind the value is.
                v.attributes[n].format = x.kind == 5124 ? MTLVertexFormatInt4 : x.kind == 5125 ? MTLVertexFormatUInt4 : MTLVertexFormatFloat4;
                v.layouts[n].stride = 16;
                v.layouts[n].stepFunction = MTLVertexStepFunctionConstant;
                v.layouts[n].stepRate = 0;
            }
        }
        if (m->attr_count) d.vertexDescriptor = v;
    }
    NSError *error = nil;
    id<MTLRenderPipelineState> made = nil;
    if (p && !p->checked) {
        MTLRenderPipelineReflection *seen = nil;
        made = [g->device newRenderPipelineStateWithDescriptor:d options:MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo reflection:&seen error:&error];
        if (made) {
            uint32_t reads[2] = { 0, 0 }, whats[2][16] = { { 0 } };
            for (uint32_t i = 0; i < m->look_count; i++) {
                if (looks[i].index >= 16) continue;
                reads[looks[i].vertex & 1] |= 1u << looks[i].index;
                whats[looks[i].vertex & 1][looks[i].index] = looks[i].what;
            }
            p->checked = true;
            p->bad = !seen || !stage_ok(seen.vertexBindings, p->uniforms, inputs, reads[1], whats[1]) || !stage_ok(seen.fragmentBindings, p->uniforms, 0, reads[0], whats[0]);
            if (p->bad) return nil;
        }
    } else {
        made = [g->device newRenderPipelineStateWithDescriptor:d error:&error];
    }
    if (!made) return nil;
    // A page can ask for any number of them.
    if (c->pipes.count >= 512) [c->pipes removeAllObjects];
    c->pipes[name] = made;
    return made;
}

static MTLStencilDescriptor *gl_side(const uint32_t *s) {
    MTLStencilDescriptor *d = [MTLStencilDescriptor new];
    d.stencilCompareFunction = gl_compare(s[0]);
    d.readMask = s[2];
    d.writeMask = s[3];
    d.stencilFailureOperation = gl_stencil(s[4]);
    d.depthFailureOperation = gl_stencil(s[5]);
    d.depthStencilPassOperation = gl_stencil(s[6]);
    return d;
}

static id<MTLDepthStencilState> gl_depth(BloodscapeGpu *g, BloodscapeCanvas *c, const GlCmd *m, Surface u) {
    const uint32_t *s = m->state;
    uint32_t key[16] = { 0 };
    if (m->blit) {
        key[0] = 4 | (m->blit & 256);
    } else if (m->clear) {
        key[0] = 1 | (m->clear & 1280);
        key[1] = m->clear & 1024 ? s[28] : 0;
    } else {
        key[0] = 2 | (s[10] & 14) << 4;
        key[1] = s[10] & 2 ? s[11] : 0;
        if (s[10] & 8) for (int i = 0; i < 7; i++) { key[2 + i] = s[25 + i]; key[9 + i] = s[32 + i]; }
        // The reference isn't part of the state object.
        key[3] = key[10] = 0;
    }
    key[0] |= (u.deep ? 1u << 16 : 0) | (u.stencil ? 1u << 17 : 0);
    NSData *name = [NSData dataWithBytes:key length:sizeof key];
    id<MTLDepthStencilState> had = c->depths[name];
    if (had) return had;
    MTLDepthStencilDescriptor *d = [MTLDepthStencilDescriptor new];
    if (m->blit) {
        d.depthWriteEnabled = u.deep && m->blit & 256;
    } else if (m->clear) {
        d.depthWriteEnabled = u.deep && m->clear & 256;
        if (u.stencil && m->clear & 1024) {
            uint32_t set[7] = { 519, 0, 255, s[28], 7681, 7681, 7681 };
            d.frontFaceStencil = d.backFaceStencil = gl_side(set);
        }
    } else {
        if (u.deep && s[10] & 2) {
            d.depthCompareFunction = gl_compare(s[11]);
            d.depthWriteEnabled = (s[10] & 4) != 0;
        }
        if (u.stencil && s[10] & 8) {
            d.frontFaceStencil = gl_side(s + 25);
            d.backFaceStencil = gl_side(s + 32);
        }
    }
    id<MTLDepthStencilState> made = [g->device newDepthStencilStateWithDescriptor:d];
    if (made) {
        if (c->depths.count >= 512) [c->depths removeAllObjects];
        c->depths[name] = made;
    }
    return made;
}

static MTLSamplerAddressMode gl_wrap(uint32_t x) {
    return x == 33071 ? MTLSamplerAddressModeClampToEdge : x == 33648 ? MTLSamplerAddressModeMirrorRepeat : MTLSamplerAddressModeRepeat;
}

static id<MTLSamplerState> gl_sampler(BloodscapeGpu *g, BloodscapeCanvas *c, GlLook l) {
    GlLook key = l;
    key.vertex = key.index = key.slot = key.what = key.pad = 0;
    NSData *name = [NSData dataWithBytes:&key length:sizeof key];
    id<MTLSamplerState> had = c->samplers[name];
    if (had) return had;
    MTLSamplerDescriptor *d = [MTLSamplerDescriptor new];
    d.minFilter = l.min == 9728 || l.min == 9984 || l.min == 9986 ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    d.magFilter = l.mag == 9728 ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    d.mipFilter = l.min < 9984 ? MTLSamplerMipFilterNotMipmapped : l.min < 9986 ? MTLSamplerMipFilterNearest : MTLSamplerMipFilterLinear;
    d.sAddressMode = gl_wrap(l.wrap_s);
    d.tAddressMode = gl_wrap(l.wrap_t);
    d.rAddressMode = gl_wrap(l.wrap_r);
    if (l.compare) d.compareFunction = gl_compare(l.compare);
    d.lodMinClamp = MAX(l.min_lod, 0);
    d.lodMaxClamp = MAX(l.max_lod, d.lodMinClamp);
    id<MTLSamplerState> made = [g->device newSamplerStateWithDescriptor:d];
    if (made) {
        if (c->samplers.count >= 256) [c->samplers removeAllObjects];
        c->samplers[name] = made;
    }
    return made;
}

static NSString *const CLEAR_MSL = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct Clear { float4 color; float depth; };\n"
    "vertex float4 clear_vs(uint v [[vertex_id]], constant Clear &c [[buffer(0)]]) { return float4(v == 1 ? 3 : -1, v == 2 ? 3 : -1, c.depth, 1); }\n"
    "fragment float4 clear_fs(constant Clear &c [[buffer(0)]]) { return c.color; }\n"
    // blitFramebuffer. Pixel centres go back to where they come from, and nothing comes from beside the picture.
    "struct Blit { float2 to, from, scale, size; };\n"
    "struct Deep { float z [[depth(any)]]; };\n"
    "vertex float4 blit_vs(uint v [[vertex_id]]) { return float4(v == 1 ? 3 : -1, v == 2 ? 3 : -1, 0, 1); }\n"
    "static float2 blit_at(float4 at, constant Blit &b) { float2 f = b.from + (at.xy - b.to) * b.scale; if (any(f < 0.0f) || any(f >= b.size)) discard_fragment(); return f; }\n"
    "fragment float4 blit_fs(float4 at [[position]], constant Blit &b [[buffer(0)]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(max(blit_at(at, b), 0.0f))); }\n"
    "fragment float4 blit_smooth_fs(float4 at [[position]], constant Blit &b [[buffer(0)]], texture2d<float> t [[texture(0)]]) {\n"
    "  constexpr sampler s(filter::linear, address::clamp_to_edge); return t.sample(s, blit_at(at, b) / b.size, level(0)); }\n"
    "fragment float4 blit_ms_fs(float4 at [[position]], constant Blit &b [[buffer(0)]], texture2d_ms<float> t [[texture(0)]]) {\n"
    "  uint2 p = uint2(max(blit_at(at, b), 0.0f)); return (t.read(p, 0) + t.read(p, 1) + t.read(p, 2) + t.read(p, 3)) * 0.25; }\n"
    "fragment Deep blit_depth_fs(float4 at [[position]], constant Blit &b [[buffer(0)]], depth2d<float> t [[texture(0)]]) { return { t.read(uint2(max(blit_at(at, b), 0.0f))) }; }\n"
    "fragment Deep blit_depth_ms_fs(float4 at [[position]], constant Blit &b [[buffer(0)]], depth2d_ms<float> t [[texture(0)]]) { return { t.read(uint2(max(blit_at(at, b), 0.0f)), 0) }; }\n";

// The level and layer of a texture, or the renderbuffer, that a target names.
static id<MTLTexture> gl_held(BloodscapeCanvas *c, uint32_t kind, uint32_t slot) {
    return slot == 0 || slot >= GL_SLOTS ? nil : kind == GL_RENDER ? c->rbs[slot] : kind == GL_TEXTURE ? c->textures[slot] : nil;
}

// One plane of a copy, after gl_frame has set the scissor and the viewport.
static bool gl_blit(BloodscapeGpu *g, BloodscapeCanvas *c, id<MTLRenderCommandEncoder> e, const GlCmd *m, const GlTarget *from, Surface u, bool deep) {
    const uint32_t *s = m->state;
    float f[4];
    memcpy(f, s + 39, sizeof f);
    id<MTLTexture> t = deep ? gl_held(c, from->depth, from->depth_slot) : gl_held(c, from->color, from->slot);
    uint32_t level = deep ? from->depth_level : from->level, layer = deep ? from->depth_layer : from->layer;
    if (!t || t.storageMode == MTLStorageModeMemoryless || gl_is_depth(t.pixelFormat) != deep) return false;
    bool ms = t.textureType == MTLTextureType2DMultisample;
    if (!ms && (t.textureType != MTLTextureType2D || t.mipmapLevelCount > 1))
        t = [t newTextureViewWithPixelFormat:t.pixelFormat textureType:MTLTextureType2D levels:NSMakeRange(level, 1) slices:NSMakeRange(layer, 1)];
    if (!t) return false;
    PipeKey key;
    memset(&key, 0, sizeof key);
    key.color = (uint32_t)u.color;
    key.depth = (uint32_t)u.depth;
    key.samples = u.samples;
    key.how = 0x10000 | (deep ? 1 : s[10] & 0xF00) | (ms ? 2 : 0) | (!ms && m->smooth ? 4 : 0);
    NSData *name = [NSData dataWithBytes:&key length:sizeof key];
    id<MTLRenderPipelineState> pipe = c->pipes[name];
    if (!pipe) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [g->gl_clear newFunctionWithName:@"blit_vs"];
        d.fragmentFunction = [g->gl_clear newFunctionWithName:deep ? (ms ? @"blit_depth_ms_fs" : @"blit_depth_fs") : ms ? @"blit_ms_fs" : m->smooth ? @"blit_smooth_fs" : @"blit_fs"];
        d.rasterSampleCount = u.samples;
        d.colorAttachments[0].pixelFormat = u.color;
        d.colorAttachments[0].writeMask = deep ? 0 : (s[10] & 0x100 ? MTLColorWriteMaskRed : 0) | (s[10] & 0x200 ? MTLColorWriteMaskGreen : 0) | (s[10] & 0x400 ? MTLColorWriteMaskBlue : 0) | (s[10] & 0x800 ? MTLColorWriteMaskAlpha : 0);
        d.depthAttachmentPixelFormat = u.depth;
        if (u.depth == MTLPixelFormatDepth32Float_Stencil8) d.stencilAttachmentPixelFormat = u.depth;
        pipe = [g->device newRenderPipelineStateWithDescriptor:d error:nil];
        if (!pipe) return false;
        if (c->pipes.count >= 512) [c->pipes removeAllObjects];
        c->pipes[name] = pipe;
    }
    GlCmd one = *m;
    one.blit = deep ? 256 : 16384;
    id<MTLDepthStencilState> depth = gl_depth(g, c, &one, u);
    if (!depth) return false;
    float x0 = (int32_t)s[19], y0 = (int32_t)s[20], x1 = (int32_t)s[21], y1 = (int32_t)s[22];
    if (x0 == x1 || y0 == y1) return true;
    struct { float to[2], from[2], scale[2], size[2]; } b = { { x0, y0 }, { f[0], f[1] }, { (f[2] - f[0]) / (x1 - x0), (f[3] - f[1]) / (y1 - y0) }, { t.width, t.height } };
    [e setRenderPipelineState:pipe];
    [e setDepthStencilState:depth];
    [e setCullMode:MTLCullModeNone];
    [e setDepthBias:0 slopeScale:0 clamp:0];
    [e setFragmentBytes:&b length:sizeof b atIndex:0];
    [e setFragmentTexture:t atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    return true;
}

// The encoder of a pass, and what it draws on. What a later pass may need is stored.
static id<MTLRenderCommandEncoder> gl_begin(BloodscapeGpu *g, BloodscapeCanvas *c, id<MTLCommandBuffer> cb, id<MTLTexture> shown, const GlPass *p, const GlTarget *t, Surface *u) {
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor new];
    MTLRenderPassColorAttachmentDescriptor *a = d.colorAttachments[0];
    id<MTLTexture> depth = nil;
    bool keep = true;
    if (!t) {
        keep = c->flags & GL_KEEP;
        a.texture = c->smooth ? c->smooth : shown;
        a.resolveTexture = c->smooth ? shown : nil;
        a.storeAction = !c->smooth ? MTLStoreActionStore : keep ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionMultisampleResolve;
        depth = c->depth;
        *u = (Surface){ c->w, c->h, c->smooth ? 4 : 1, MTLPixelFormatRGBA8Unorm, MTLPixelFormatInvalid, c->flags & GL_DEPTH, c->flags & GL_STENCIL };
    } else {
        a.texture = gl_held(c, t->color, t->slot);
        if (!a.texture || a.texture.sampleCount != t->samples || t->level >= a.texture.mipmapLevelCount) return nil;
        if (MAX(a.texture.width >> t->level, 1u) != t->w || MAX(a.texture.height >> t->level, 1u) != t->h) return nil;
        a.level = t->level;
        a.slice = t->layer;
        a.storeAction = MTLStoreActionStore;
        depth = t->depth ? gl_held(c, t->depth, t->depth_slot) : nil;
        if (t->depth && (!depth || depth.sampleCount != t->samples)) return nil;
        keep = depth.storageMode != MTLStorageModeMemoryless;
        if (!keep && !(p->clear & 256)) return nil;
        d.depthAttachment.level = d.stencilAttachment.level = t->depth_level;
        d.depthAttachment.slice = d.stencilAttachment.slice = t->depth_layer;
        *u = (Surface){ t->w, t->h, t->samples, a.texture.pixelFormat, MTLPixelFormatInvalid, t->flags & GL_DEPTH, t->flags & GL_STENCIL };
    }
    a.loadAction = p->clear & 16384 ? MTLLoadActionClear : MTLLoadActionLoad;
    a.clearColor = MTLClearColorMake(p->color[0], p->color[1], p->color[2], p->color[3]);
    if (depth) {
        u->depth = depth.pixelFormat;
        d.depthAttachment.texture = depth;
        d.depthAttachment.loadAction = p->clear & 256 ? MTLLoadActionClear : MTLLoadActionLoad;
        d.depthAttachment.storeAction = keep ? MTLStoreActionStore : MTLStoreActionDontCare;
        d.depthAttachment.clearDepth = p->depth;
        if (depth.pixelFormat == MTLPixelFormatDepth32Float_Stencil8) {
            d.stencilAttachment.texture = depth;
            d.stencilAttachment.loadAction = p->clear & 1024 ? MTLLoadActionClear : MTLLoadActionLoad;
            d.stencilAttachment.storeAction = keep ? MTLStoreActionStore : MTLStoreActionDontCare;
            d.stencilAttachment.clearStencil = p->stencil;
        }
    }
    return [cb renderCommandEncoderWithDescriptor:d];
}

// Draws a frame of a canvas. Its turn, or FAILED when Metal can't do all of it.
uint64_t bloodscape_gpu_gl_frame(uint64_t handle, uint32_t slot, const GlStart *start, const GlCmd *cmds, size_t n_cmds, const GlAttr *attrs, size_t n_attrs,
                             const GlLook *looks, size_t n_looks, const uint32_t *words, size_t n_words, const uint32_t *extra, size_t n_extra,
                             const GlTarget *targets, size_t n_targets, const GlPass *passes, size_t n_passes) {
    if (!handle || !start) return FAILED;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        id<MTLTexture> shown = slot < FIRST_TARGET ? g->slots[slot] : nil;
        if (!c || !shown || atomic_load(&c->broken)) return FAILED;
        if (!g->gl_clear) g->gl_clear = [g->device newLibraryWithSource:CLEAR_MSL options:nil error:nil];
        id<MTLBuffer> ub = buffer_of(g, words, n_words * 4);
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        // Indices that gl.blood has written.
        id<MTLBuffer> xb = n_extra ? buffer_of(g, extra, n_extra * 4) : nil;
        if (!ub || !cb || !g->gl_clear || (n_extra && !xb)) return FAILED;
        bool whole = true;
        // One command buffer: what a pass has drawn, the next one reads without the CPU.
        for (size_t n = 0; n < n_passes; n++) {
        const GlPass *pass = &passes[n];
        if (pass->target > n_targets || (size_t)pass->first + pass->count > n_cmds) return FAILED;
        Surface u;
        id<MTLRenderCommandEncoder> e = gl_begin(g, c, cb, shown, pass, pass->target ? &targets[pass->target - 1] : NULL, &u);
        if (!e) return FAILED;
        for (size_t k = pass->first; k < (size_t)pass->first + pass->count; k++) {
            const GlCmd *m = &cmds[k];
            const uint32_t *s = m->state;
            float f[45];
            memcpy(f, s, sizeof f);
            // As in the compositor's own frames: checked already, looked at again.
            if (s[6] == 0 || s[7] == 0 || s[4] >= u.w || s[5] >= u.h || s[6] > u.w - s[4] || s[7] > u.h - s[5]) continue;
            if ((size_t)m->attrs + m->attr_count > n_attrs || (size_t)m->looks + m->look_count > n_looks || (size_t)m->words + m->word_count > n_words) continue;
            if (m->blit) {
                if (m->from == 0 || m->from > n_targets) { whole = false; continue; }
                [e setScissorRect:(MTLScissorRect){ s[4], s[5], s[6], s[7] }];
                [e setViewport:(MTLViewport){ 0, 0, u.w, u.h, 0, 1 }];
                const GlTarget *from = &targets[m->from - 1];
                if ((m->blit & 16384) && !gl_blit(g, c, e, m, from, u, false)) whole = false;
                if ((m->blit & 256) && !gl_blit(g, c, e, m, from, u, true)) whole = false;
                continue;
            }
            id<MTLRenderPipelineState> pipe = gl_pipe(g, c, m, attrs + m->attrs, looks + m->looks, u);
            id<MTLDepthStencilState> depth = gl_depth(g, c, m, u);
            if (!pipe || !depth) { whole = false; continue; }
            [e setRenderPipelineState:pipe];
            [e setDepthStencilState:depth];
            [e setScissorRect:(MTLScissorRect){ s[4], s[5], s[6], s[7] }];
            if (m->clear) {
                struct { float color[4], depth, pad[3]; } v = { { f[39], f[40], f[41], f[42] }, f[43], { 0 } };
                [e setViewport:(MTLViewport){ 0, 0, u.w, u.h, 0, 1 }];
                [e setCullMode:MTLCullModeNone];
                [e setDepthBias:0 slopeScale:0 clamp:0];
                [e setStencilReferenceValue:s[44]];
                [e setVertexBytes:&v length:sizeof v atIndex:0];
                [e setFragmentBytes:&v length:sizeof v atIndex:0];
                [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                continue;
            }
            if (s[2] == 0 || s[3] == 0) continue;
            [e setViewport:(MTLViewport){ (int32_t)s[0], (int32_t)s[1], s[2], s[3], f[8], f[9] }];
            // The picture is upside down, which turns the triangles around.
            [e setFrontFacingWinding:s[10] & 32 ? MTLWindingClockwise : MTLWindingCounterClockwise];
            [e setCullMode:!(s[10] & 16) ? MTLCullModeNone : s[12] == 1028 ? MTLCullModeFront : MTLCullModeBack];
            bool offset = (s[10] & 64) && m->mode >= 4;
            [e setDepthBias:offset ? f[24] : 0 slopeScale:offset ? f[23] : 0 clamp:0];
            [e setBlendColorRed:f[19] green:f[20] blue:f[21] alpha:f[22]];
            [e setStencilFrontReferenceValue:s[26] backReferenceValue:s[33]];
            [e setVertexBuffer:ub offset:(NSUInteger)m->words * 4 atIndex:UNIFORMS];
            [e setFragmentBuffer:ub offset:(NSUInteger)m->words * 4 atIndex:UNIFORMS];
            bool ready = true;
            for (uint32_t i = 0; i < m->attr_count; i++) {
                const GlAttr *x = &attrs[m->attrs + i];
                if (x->slot) {
                    id<MTLBuffer> b = x->slot < GL_SLOTS ? c->buffers[x->slot] : nil;
                    if (!b || x->offset >= b.length) { ready = false; break; }
                    [e setVertexBuffer:b offset:x->offset atIndex:x->location];
                } else {
                    [e setVertexBytes:x->value length:16 atIndex:x->location];
                }
            }
            for (uint32_t i = 0; i < m->look_count && ready; i++) {
                GlLook l = looks[m->looks + i];
                id<MTLTexture> t = l.slot == 0 ? gl_black(g, l.what) : l.slot < GL_SLOTS ? c->views[l.slot] : nil;
                id<MTLSamplerState> r = gl_sampler(g, c, l);
                if (!t || !r) { ready = false; break; }
                // Not every GPU can. The page draws this canvas itself then.
                bool smooth = l.mag == 9729 || !(l.min == 9728 || l.min == 9984);
                if (smooth && t.pixelFormat == MTLPixelFormatRGBA32Float && !g->device.supports32BitFloatFiltering) { ready = false; break; }
                if (l.vertex) { [e setVertexTexture:t atIndex:l.index]; [e setVertexSamplerState:r atIndex:l.index]; }
                else { [e setFragmentTexture:t atIndex:l.index]; [e setFragmentSamplerState:r atIndex:l.index]; }
            }
            if (!ready) { whole = false; continue; }
            // Two corners of a triangle, say.
            if (m->count == 0) continue;
            static const MTLPrimitiveType shapes[6] = { MTLPrimitiveTypePoint, MTLPrimitiveTypeLine, MTLPrimitiveTypeLine, MTLPrimitiveTypeLineStrip, MTLPrimitiveTypeTriangle, MTLPrimitiveTypeTriangleStrip };
            MTLPrimitiveType shape = shapes[MIN(m->mode, 5u)];
            if (m->index) {
                id<MTLBuffer> b = m->index_slot == GL_EXTRA ? xb : m->index_slot < GL_SLOTS ? c->buffers[m->index_slot] : nil;
                if (!b || (uint64_t)m->first + (uint64_t)m->count * m->index > b.length) { whole = false; continue; }
                [e drawIndexedPrimitives:shape indexCount:m->count indexType:m->index == 2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                             indexBuffer:b indexBufferOffset:m->first instanceCount:m->instances];
            } else {
                [e drawPrimitives:shape vertexStart:m->first vertexCount:m->count instanceCount:m->instances];
            }
        }
        [e endEncoding];
        }
        uint64_t turn = g->gl_next++;
        g->gl_last = cb;
        BloodscapeTurns *turns = g->turns;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> b) {
            bool failed = b.status == MTLCommandBufferStatusError;
            if (!failed) atomic_store(&turns->gl_ns, (uint64_t)((b.GPUEndTime - b.GPUStartTime) * 1e9));
            // First, so that whoever hears of the turn also finds the error.
            gl_ended(c, failed);
            raise_to(&turns->gl_done, turn);
        }];
        [cb commit];
        return whole ? turn : FAILED;
    }
}

// Copies a canvas once all its frames are done: RGBA rows without gaps, the texture's first row first. The bytes written, or 0.
uint64_t bloodscape_gpu_gl_read(uint64_t handle, uint32_t slot, uint8_t *into, size_t len) {
    if (!handle || !into) return 0;
    @autoreleasepool {
        BloodscapeGpu *g = gpu_of(handle);
        BloodscapeCanvas *c = canvas_of(g, slot);
        id<MTLTexture> from = slot < FIRST_TARGET ? g->slots[slot] : nil;
        if (!c || !from || len != (size_t)c->w * c->h * 4) return 0;
        id<MTLBuffer> b = [g->device newBufferWithLength:len options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        if (!e) return 0;
        if (b) [e copyFromTexture:from sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(c->w, c->h, 1)
                         toBuffer:b destinationOffset:0 destinationBytesPerRow:(NSUInteger)c->w * 4 destinationBytesPerImage:len];
        [e endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        // The frames before it have ended too, and told whether they worked.
        if (!b || cb.status == MTLCommandBufferStatusError || atomic_load(&c->broken)) return 0;
        memcpy(into, b.contents, len);
        return len;
    }
}

// The last turn of a canvas's frame that the GPU is through with, whether it worked or not.
uint64_t bloodscape_gpu_gl_done(uint64_t handle) { return handle ? atomic_load(&gpu_of(handle)->turns->gl_done) : 0; }

// How long the GPU took for it.
uint64_t bloodscape_gpu_gl_time(uint64_t handle) { return handle ? atomic_load(&gpu_of(handle)->turns->gl_ns) : 0; }
