// Blood calls C. AVPlayer and the VideoToolbox-backed video output require Objective-C messages
// and ARC lifetimes. Media bytes are staged in a private 0600 temp file so neither Foundation
// nor CoreMedia's HTTP cache keeps duplicate multi-megabyte copies resident in RAM.
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <Metal/Metal.h>
#include <errno.h>
#include <fcntl.h>
#include <malloc/malloc.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

@interface BloodscapeMedia : NSObject {
@public
    NSString *tempPath;
    AVPlayer *player;
    AVPlayerItemVideoOutput *output;
    CVPixelBufferRef frame;
    double seekTarget;
    uint64_t seekSerial;
    _Atomic uint64_t pendingSeek;
}
@end
@implementation BloodscapeMedia
- (void)dealloc {
    if (frame) CVPixelBufferRelease(frame);
    if (tempPath) {
        unlink(tempPath.fileSystemRepresentation);
        tempPath = nil;
    }
}
@end

static NSString *stage_media_file(const uint8_t *bytes, size_t len, uint32_t kind) {
    const char *ext = kind == 1 ? ".mp4" : kind == 2 ? ".wav" : ".mp3";
    NSString *dir = NSTemporaryDirectory();
    if (!dir || dir.length == 0) dir = @"/tmp/";
    NSString *tmpl = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"bloodscape-media-XXXXXX%s", ext]];
    const char *cpath = tmpl.fileSystemRepresentation;
    size_t n = strlen(cpath);
    char *buf = malloc(n + 1);
    if (!buf) return nil;
    memcpy(buf, cpath, n + 1);
    int fd = mkstemps(buf, (int)strlen(ext));
    if (fd < 0) {
        free(buf);
        return nil;
    }
    fchmod(fd, 0600);
    size_t off = 0;
    while (off < len) {
        ssize_t w = write(fd, bytes + off, len - off);
        if (w < 0) {
            if (errno == EINTR) continue;
            close(fd);
            unlink(buf);
            free(buf);
            return nil;
        }
        off += (size_t)w;
    }
    close(fd);
    NSString *result = [NSString stringWithUTF8String:buf];
    free(buf);
    return result;
}

uint64_t bloodscape_media_open(const uint8_t *bytes, size_t len, uint32_t kind) {
    @autoreleasepool {
        NSString *path = stage_media_file(bytes, len, kind);
        if (!path) return 0;
        BloodscapeMedia *m = [BloodscapeMedia new];
        m->tempPath = path;
        NSURL *url = [NSURL fileURLWithPath:path];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetReferenceRestrictionsKey:@(AVAssetReferenceRestrictionForbidAll)}];
        AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
        m->output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferIOSurfacePropertiesKey:@{}, (id)kCVPixelBufferMetalCompatibilityKey:@YES }];
        [item addOutput:m->output];
        m->player = [AVPlayer new];
        // There is no presenting CALayer for AVPlayer to infer GPU affinity from.
        if (kind == 1 && (VTIsHardwareDecodeSupported(kCMVideoCodecType_H264) || VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)))
            m->player.preferredVideoDecoderGPURegistryID = MTLCreateSystemDefaultDevice().registryID;
        [m->player replaceCurrentItemWithPlayerItem:item];
        malloc_zone_pressure_relief(NULL, 0);
        return (uint64_t)(__bridge_retained void *)m;
    }
}

void bloodscape_media_close(uint64_t handle) {
    @autoreleasepool {
        BloodscapeMedia *m = (__bridge_transfer BloodscapeMedia *)(void *)handle;
        [m->player pause];
        [m->player replaceCurrentItemWithPlayerItem:nil];
        if (m->tempPath) {
            unlink(m->tempPath.fileSystemRepresentation);
            m->tempPath = nil;
        }
    }
}

typedef struct { double duration, time; uint64_t pixel; uint32_t w, h, playing, ended, seeking; } State;
void bloodscape_media_tick(uint64_t handle, double rate, double volume, double seek, State *s) {
    @autoreleasepool {
        BloodscapeMedia *m = (__bridge BloodscapeMedia *)(void *)handle;
        // The headless Metal probe has no AppKit event loop to deliver AVPlayer callbacks.
        if ([NSThread isMainThread]) {
            CFStringRef mode = CFRunLoopCopyCurrentMode(CFRunLoopGetCurrent());
            if (mode) CFRelease(mode);
            else CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
        }
        AVPlayer *p = m->player;
        AVPlayerItem *item = p.currentItem;
        if (item.status == AVPlayerItemStatusFailed || p.status == AVPlayerStatusFailed) return;
        s->duration = 0;
        if (item.status != AVPlayerItemStatusReadyToPlay) return;
        double duration = CMTimeGetSeconds(item.duration);
        if (!isfinite(duration) || duration <= 0) { s->duration = -1; return; }
        s->duration = duration;
        if (seek >= 0) {
            m->seekTarget = MIN(duration, seek);
            uint64_t serial = ++m->seekSerial;
            atomic_store(&m->pendingSeek, serial);
            __weak BloodscapeMedia *owner = m;
            [p seekToTime:CMTimeMakeWithSeconds(m->seekTarget, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero
                completionHandler:^(BOOL finished) {
                    // A cancelled seek may finish after its replacement was submitted.
                    BloodscapeMedia *current = owner;
                    uint64_t expected = serial;
                    if (current) atomic_compare_exchange_strong(&current->pendingSeek, &expected, 0);
                }];
        }
        s->seeking = atomic_load(&m->pendingSeek) != 0;
        CMTime at = item.currentTime;
        double now = CMTimeGetSeconds(at);
        s->time = s->seeking ? m->seekTarget : isfinite(now) ? now : 0;
        s->ended = !s->seeking && seek < 0 && s->time >= duration && rate > 0;
        if (p.volume != (float)volume) p.volume = volume;
        if (!s->ended && p.rate != (float)rate) p.rate = rate;
        s->playing = p.timeControlStatus == AVPlayerTimeControlStatusPlaying;
        if (!s->seeking && [m->output hasNewPixelBufferForItemTime:at]) {
            CVPixelBufferRef next = [m->output copyPixelBufferForItemTime:at itemTimeForDisplay:NULL];
            if (next) {
                if (m->frame) CVPixelBufferRelease(m->frame);
                m->frame = next;
                s->pixel = (uint64_t)next;
            }
        }
        if (m->frame) { s->w = (uint32_t)CVPixelBufferGetWidth(m->frame); s->h = (uint32_t)CVPixelBufferGetHeight(m->frame); }
        else {
            CGSize size = item.presentationSize;
            if (size.width > 0 && size.width <= 8192 && size.height > 0 && size.height <= 8192) {
                s->w = (uint32_t)size.width;
                s->h = (uint32_t)size.height;
            }
        }
    }
}
