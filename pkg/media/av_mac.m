// Blood calls C. AVPlayer, its asynchronous resource delegate and the VideoToolbox-backed
// video output require Objective-C messages and ARC lifetimes. No URL comes from the page.
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <Metal/Metal.h>
#include <stdatomic.h>

@interface NavitaMedia : NSObject <AVAssetResourceLoaderDelegate> {
@public
    NSData *body;
    NSString *type;
    AVPlayer *player;
    AVPlayerItemVideoOutput *output;
    CVPixelBufferRef frame;
    double seekTarget;
    uint64_t seekSerial;
    _Atomic uint64_t pendingSeek;
}
@end
@implementation NavitaMedia
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
    if (![r.request.URL.scheme isEqualToString:@"navita-media"]) return NO;
    r.contentInformationRequest.contentType = type;
    r.contentInformationRequest.contentLength = body.length;
    r.contentInformationRequest.byteRangeAccessSupported = YES;
    AVAssetResourceLoadingDataRequest *d = r.dataRequest;
    if (d) {
        NSUInteger start = d.currentOffset;
        if (start > body.length) return NO;
        NSUInteger size = body.length - start;
        if (!d.requestsAllDataToEndOfResource) size = MIN(size, (NSUInteger)d.requestedLength);
        [d respondWithData:[body subdataWithRange:NSMakeRange(start, size)]];
    }
    [r finishLoading];
    return YES;
}
- (void)dealloc { if (frame) CVPixelBufferRelease(frame); }
@end

uint64_t navita_media_open(const uint8_t *bytes, size_t len, uint32_t kind) {
    @autoreleasepool {
        NavitaMedia *m = [NavitaMedia new];
        m->body = [NSData dataWithBytes:bytes length:len];
        m->type = kind == 1 ? @"public.mpeg-4" : kind == 2 ? @"com.microsoft.waveform-audio" : @"public.mp3";
        NSURL *url = [NSURL URLWithString:kind == 1 ? @"navita-media://local/item.mp4" : kind == 2 ? @"navita-media://local/item.wav" : @"navita-media://local/item.mp3"];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetReferenceRestrictionsKey:@(AVAssetReferenceRestrictionForbidAll)}];
        [asset.resourceLoader setDelegate:m queue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0)];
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
        return (uint64_t)(__bridge_retained void *)m;
    }
}

void navita_media_close(uint64_t handle) {
    @autoreleasepool {
        NavitaMedia *m = (__bridge_transfer NavitaMedia *)(void *)handle;
        [m->player pause];
        [m->player replaceCurrentItemWithPlayerItem:nil];
    }
}

typedef struct { double duration, time; uint64_t pixel; uint32_t w, h, playing, ended, seeking; } State;
void navita_media_tick(uint64_t handle, double rate, double volume, double seek, State *s) {
    @autoreleasepool {
        NavitaMedia *m = (__bridge NavitaMedia *)(void *)handle;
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
            __weak NavitaMedia *owner = m;
            [p seekToTime:CMTimeMakeWithSeconds(m->seekTarget, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero
                completionHandler:^(BOOL finished) {
                    // A cancelled seek may finish after its replacement was submitted.
                    NavitaMedia *current = owner;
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
