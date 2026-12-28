// The Metal side of pkg/compositor: a device, a table of textures, a ring of IOSurfaces and a loop that runs the
// passes plan.blood made. It decides nothing about layers. Only what needs Objective-C messages or CoreFoundation
// objects is here, because Blood's FFI calls plain C functions.
//
// One thread calls it for one handle at a time. Metal's completion handler runs elsewhere and touches only `Turns`.
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#include <stdatomic.h>

// As in plan.blood.
enum { FIRST_TARGET = 1025, SLOTS = FIRST_TARGET + 32, RING = 4, PIPES = 3, QUAD_BYTES = 224, CLIP_BYTES = 80, VAL_BYTES = 16 };
typedef struct { uint32_t pipe, source, quad, pad, cut[4]; } Cmd;
typedef struct { uint32_t slot, clear, first, count; float ink[4]; } Pass;
_Static_assert(sizeof(Cmd) == 32 && sizeof(Pass) == 32, "plan.blood");

#define BUSY 0uLL
#define FAILED UINT64_MAX

// The last turn the GPU is through with, the last one that worked, and how long that took.
@interface NavitaTurns : NSObject {
@public
    _Atomic uint64_t done, good, gpu_ns;
}
@end
@implementation NavitaTurns
@end

@interface NavitaGpu : NSObject {
@public
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLRenderPipelineState> pipes[PIPES];
    id<MTLTexture> slots[SLOTS];
    IOSurfaceRef surfaces[RING];
    id<MTLTexture> frames[RING];
    uint64_t turn[RING];
    uint64_t next;
    id<MTLCommandBuffer> last;
    NavitaTurns *turns;
}
@end
@implementation NavitaGpu
- (void)dealloc {
    for (int i = 0; i < RING; i++) if (surfaces[i]) CFRelease(surfaces[i]);
}
@end

static NavitaGpu *gpu_of(uint64_t g) { return (__bridge NavitaGpu *)(void *)(uintptr_t)g; }

static void raise_to(_Atomic uint64_t *at, uint64_t turn) {
    uint64_t was = atomic_load(at);
    while (was < turn && !atomic_compare_exchange_weak(at, &was, turn)) {}
}

static void settle(NavitaTurns *t, id<MTLCommandBuffer> cb, uint64_t turn) {
    if (cb.status != MTLCommandBufferStatusError) {
        atomic_store(&t->gpu_ns, (uint64_t)((cb.GPUEndTime - cb.GPUStartTime) * 1e9));
        raise_to(&t->good, turn);
    }
    raise_to(&t->done, turn);
}

static id<MTLRenderPipelineState> make_pipe(NavitaGpu *g, id<MTLLibrary> lib, NSString *name, bool over, NSError **error) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"quad_vs"];
    d.fragmentFunction = [lib newFunctionWithName:name];
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.pixelFormat = MTLPixelFormatBGRA8Unorm;
    if (over) {
        c.blendingEnabled = YES;
        c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne;
        c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    }
    return [g->device newRenderPipelineStateWithDescriptor:d error:error];
}

// A handle, or 0 with the reason in `why`.
uint64_t navita_gpu_open(const uint8_t *msl, size_t msl_len, uint8_t *why, size_t why_len) {
    @autoreleasepool {
        NSError *error = nil;
        NavitaGpu *g = [NavitaGpu new];
        g->device = MTLCreateSystemDefaultDevice();
        g->queue = [g->device newCommandQueue];
        g->turns = [NavitaTurns new];
        g->next = 1;
        if (g->queue) {
            NSString *text = [[NSString alloc] initWithBytes:msl length:msl_len encoding:NSUTF8StringEncoding];
            id<MTLLibrary> lib = text ? [g->device newLibraryWithSource:text options:nil error:&error] : nil;
            if (lib) {
                g->pipes[0] = make_pipe(g, lib, @"over_fs", true, &error);
                // Reading the pixel below takes an Apple GPU. Others blend everything as `normal`.
                NSError *skip = nil;
                g->pipes[1] = [g->device supportsFamily:MTLGPUFamilyApple1] ? make_pipe(g, lib, @"blend_fs", false, &skip) : g->pipes[0];
                g->pipes[2] = make_pipe(g, lib, @"blur_fs", false, &error);
                if (g->pipes[0] && g->pipes[1] && g->pipes[2]) return (uint64_t)(uintptr_t)CFBridgingRetain(g);
                if (!error) error = skip;
            }
        }
        const char *text = error ? error.localizedDescription.UTF8String : "no Metal device";
        if (why && why_len) strlcpy((char *)why, text ? text : "", why_len);
        return 0;
    }
}

void navita_gpu_close(uint64_t handle) {
    if (!handle) return;
    @autoreleasepool {
        NavitaGpu *g = gpu_of(handle);
        [g->last waitUntilCompleted];
        CFRelease((void *)(uintptr_t)handle);
    }
}

// Makes the texture of a slot, or frees it when w is 0. Work the GPU still has keeps the old one.
// Kind: 0 RGBA, 1 BGRA, 2 a target.
uint64_t navita_gpu_texture(uint64_t handle, uint32_t slot, uint32_t w, uint32_t h, uint32_t kind) {
    if (!handle || slot == 0 || slot >= SLOTS || w > 16384 || h > 16384) return 0;
    @autoreleasepool {
        NavitaGpu *g = gpu_of(handle);
        g->slots[slot] = nil;
        if (w == 0 || h == 0) return 1;
        MTLTextureDescriptor *d = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:kind == 0 ? MTLPixelFormatRGBA8Unorm : MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
        d.usage = kind == 2 ? MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget : MTLTextureUsageShaderRead;
        d.storageMode = MTLStorageModePrivate;
        g->slots[slot] = [g->device newTextureWithDescriptor:d];
        return g->slots[slot] ? 1 : 0;
    }
}

// Copies pixels into a texture after the frames already sent, which still show the old ones.
uint64_t navita_gpu_upload(uint64_t handle, uint32_t slot, uint32_t x, uint32_t y, uint32_t w, uint32_t h, const uint8_t *px, size_t len) {
    if (!handle || slot == 0 || slot >= FIRST_TARGET || !px || w == 0 || h == 0 || w > 16384 || h > 16384 || len != (size_t)w * h * 4) return 0;
    @autoreleasepool {
        NavitaGpu *g = gpu_of(handle);
        id<MTLTexture> t = g->slots[slot];
        if (!t || x > t.width || y > t.height || w > t.width - x || h > t.height - y) return 0;
        id<MTLBuffer> b = [g->device newBufferWithBytes:px length:len options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        if (!b || !e) return 0;
        [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:(NSUInteger)w * 4 sourceBytesPerImage:len sourceSize:MTLSizeMake(w, h, 1)
                toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(x, y, 0)];
        [e endEncoding];
        [cb commit];
        return 1;
    }
}

// The newest finished frame, or -1. A frame that failed is never it.
static int newest(NavitaGpu *g) {
    uint64_t good = atomic_load(&g->turns->good);
    for (int i = 0; i < RING; i++) if (good && g->turn[i] == good) return i;
    return -1;
}

static bool make_frame(NavitaGpu *g, int i, uint32_t w, uint32_t h) {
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

static id<MTLBuffer> buffer_of(NavitaGpu *g, const void *at, size_t len) {
    static const uint8_t none[256];
    return len ? [g->device newBufferWithBytes:at length:len options:MTLResourceStorageModeShared]
               : [g->device newBufferWithBytes:none length:sizeof none options:MTLResourceStorageModeShared];
}

// Runs a frame on a surface nobody uses. Its turn, BUSY when every surface is still in use, or FAILED.
uint64_t navita_gpu_render(uint64_t handle, uint32_t w, uint32_t h, const Pass *passes, size_t n_passes, const Cmd *cmds, size_t n_cmds,
                           const void *quads, size_t n_quads, const void *clips, size_t n_clips, const void *vals, size_t n_vals) {
    if (!handle || w == 0 || h == 0 || w > 16384 || h > 16384) return FAILED;
    @autoreleasepool {
        NavitaGpu *g = gpu_of(handle);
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
        NavitaTurns *turns = g->turns;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { settle(turns, b, turn); }];
        [cb commit];
        return turn;
    }
}

// Waits for the last frame sent. Gives the newest finished turn, which is lower when that one failed.
uint64_t navita_gpu_wait(uint64_t handle) {
    if (!handle) return 0;
    @autoreleasepool {
        NavitaGpu *g = gpu_of(handle);
        if (g->last) {
            [g->last waitUntilCompleted];
            settle(g->turns, g->last, g->next - 1);
        }
        int i = newest(g);
        return i < 0 ? 0 : g->turn[i];
    }
}

// The newest finished frame's IOSurfaceRef, still ours, and its turn. 0 when there is none.
uint64_t navita_gpu_surface(uint64_t handle, uint64_t *turn) {
    if (!handle) return 0;
    NavitaGpu *g = gpu_of(handle);
    int i = newest(g);
    *turn = i < 0 ? 0 : g->turn[i];
    return i < 0 ? 0 : (uint64_t)(uintptr_t)g->surfaces[i];
}

// How long the GPU took for the last frame it finished.
uint64_t navita_gpu_time(uint64_t handle) { return handle ? atomic_load(&gpu_of(handle)->turns->gpu_ns) : 0; }

// Copies the newest finished frame, BGRA rows without gaps. For tests and captures. The bytes written, or 0.
uint64_t navita_gpu_read(uint64_t handle, uint8_t *into, size_t len) {
    if (!handle) return 0;
    NavitaGpu *g = gpu_of(handle);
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
