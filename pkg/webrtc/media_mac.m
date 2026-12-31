// Camera, microphone, H.264 and Opus, all of them parts of macOS: AVFoundation, VideoToolbox and AudioToolbox.
// They need Objective-C objects and blocks. This runs in the window's process; page processes can't reach any of it.
#import "rtc_mac.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CommonCrypto/CommonDigest.h>
#import <CoreAudio/CoreAudio.h>
#import <VideoToolbox/VideoToolbox.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>

static const double RATE = 48000;
static const uint32_t OPUS_FRAMES = 960; // 20 ms
static const uint32_t START_BITRATE = 1200000, MOST_BITRATE = 2500000, LEAST_BITRATE = 100000;
// Sound that waits to be played: it starts with this much and is cut back to it when more than the limit came.
static const size_t EARLY = 2880, LATE = 19200, RING = 48000;

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static CVPixelBufferRef black(size_t w, size_t h) CF_RETURNS_RETAINED;
static CVPixelBufferRef black(size_t w, size_t h) {
    CVPixelBufferRef p = NULL;
    NSDictionary *want = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
    if (CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)want, &p) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(p, 0);
    uint8_t *at = CVPixelBufferGetBaseAddress(p);
    size_t n = CVPixelBufferGetBytesPerRow(p) * h;
    const uint32_t ink = 0xff000000;
    memset_pattern4(at, &ink, n);
    CVPixelBufferUnlockBaseAddress(p, 0);
    return p;
}

// ---- devices ----

// Opening can take a second, and the window must not wait for it. One queue for all of it: a device that is told to stop
// while it starts is stopped after that, never halfway.
static dispatch_queue_t owner(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("bloodscape.devices", DISPATCH_QUEUE_SERIAL); });
    return q;
}
void rtc_own(void (^work)(void)) { dispatch_async(owner(), ^{ @autoreleasepool { work(); } }); }
void rtc_own_wait(void) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(owner(), ^{ dispatch_semaphore_signal(done); });
    // A device that hangs must not hang the window. It is stopped all the same once it answers.
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
}

// Stands in for a device in tests: it only takes its time.
static _Atomic int pretended;
int rtc_pretended(void) { return atomic_load(&pretended); }
@interface RtcPretended : NSObject
@property BOOL on;
@property(weak) RtcSource *source;
@property(strong) dispatch_source_t timer;
@end
@implementation RtcPretended
- (void)startAfter:(uint32_t)ms {
    usleep(ms * 1000);
    self.on = YES;
    atomic_fetch_add(&pretended, 1);
    // From a thread of its own and faster than any device, to get in the way of whatever else goes on.
    self.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_queue_create("bloodscape.pretended", DISPATCH_QUEUE_SERIAL));
    dispatch_source_set_timer(self.timer, DISPATCH_TIME_NOW, 2 * NSEC_PER_MSEC, 0);
    __weak RtcSource *to = self.source;
    dispatch_source_set_event_handler(self.timer, ^{
        RtcSource *s = to;
        if (!s.video) {
            float quiet[480] = { 0 };
            [s hearMono:quiet count:480];
            return;
        }
        CVPixelBufferRef p = black(64, 64);
        if (p) [s showPixels:p];
        if (p) CVPixelBufferRelease(p);
    });
    dispatch_resume(self.timer);
}
- (void)stop {
    if (!self.on) return;
    self.on = NO;
    dispatch_source_cancel(self.timer);
    self.timer = nil;
    usleep(2000);
    atomic_fetch_sub(&pretended, 1);
}
@end

@interface RtcCamera : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property(weak) RtcSource *source;
@property(strong) AVCaptureSession *session;
@property(strong) id gone;
@end
@implementation RtcCamera
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample fromConnection:(AVCaptureConnection *)connection {
    CVPixelBufferRef p = CMSampleBufferGetImageBuffer(sample);
    if (p) [self.source showPixels:p];
}
- (BOOL)startWith:(AVCaptureDevice *)device w:(uint32_t)w h:(uint32_t)h fps:(uint32_t)fps {
    AVCaptureDeviceInput *in = [AVCaptureDeviceInput deviceInputWithDevice:device error:NULL];
    AVCaptureVideoDataOutput *out = [AVCaptureVideoDataOutput new];
    AVCaptureSession *s = [AVCaptureSession new];
    if (!in || ![s canAddInput:in] || ![s canAddOutput:out]) return NO;
    [s beginConfiguration];
    AVCaptureSessionPreset small = AVCaptureSessionPreset640x480, large = AVCaptureSessionPreset1280x720;
    AVCaptureSessionPreset preset = (w && w <= 640) || (h && h <= 480) ? small : large;
    [s addInput:in];
    if ([s canSetSessionPreset:preset]) s.sessionPreset = preset;
    out.videoSettings = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferMetalCompatibilityKey: @YES,
                           (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    out.alwaysDiscardsLateVideoFrames = YES;
    [out setSampleBufferDelegate:self queue:dispatch_queue_create("bloodscape.camera", DISPATCH_QUEUE_SERIAL)];
    [s addOutput:out];
    [s commitConfiguration];
    double rate = fps ? MIN(fps, 30) : 30;
    for (AVFrameRateRange *r in device.activeFormat.videoSupportedFrameRateRanges) {
        if (rate < r.minFrameRate || rate > r.maxFrameRate || ![device lockForConfiguration:NULL]) continue;
        device.activeVideoMinFrameDuration = CMTimeMake(1, (int32_t)rate);
        [device unlockForConfiguration];
        break;
    }
    self.session = s;
    __weak RtcCamera *me = self;
    self.gone = [NSNotificationCenter.defaultCenter addObserverForName:AVCaptureDeviceWasDisconnectedNotification object:device queue:nil usingBlock:^(NSNotification *n) {
        RtcSource *of = me.source;
        of.ended = YES;
        [of.context say:ENDED pc:0 id:of.number a:0 data:nil];
    }];
    [s startRunning];
    return s.running;
}
- (void)stop {
    if (self.gone) [NSNotificationCenter.defaultCenter removeObserver:self.gone];
    self.gone = nil;
    for (AVCaptureOutput *o in self.session.outputs)
        if ([o isKindOfClass:AVCaptureVideoDataOutput.class]) [(AVCaptureVideoDataOutput *)o setSampleBufferDelegate:nil queue:NULL];
    [self.session stopRunning];
    for (AVCaptureInput *i in self.session.inputs) [self.session removeInput:i];
    self.session = nil;
}
@end

static AudioDeviceID audio_device(NSString *uid) {
    AudioDeviceID found = kAudioObjectUnknown;
    CFStringRef name = (__bridge CFStringRef)uid;
    UInt32 size = sizeof found;
    AudioObjectPropertyAddress at = { kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &at, sizeof name, &name, &size, &found);
    return found;
}

#define HEARD 65536
// One writer, the audio thread, and one reader, the timer. The audio thread's block holds it, so it is there for as long as
// a callback can still run, whatever became of the microphone.
@interface RtcRing : NSObject {
@public
    float samples[HEARD];
    _Atomic uint64_t written;
}
@end
@implementation RtcRing
@end

@interface RtcMicrophone : NSObject
@property(weak) RtcSource *source;
@end
@implementation RtcMicrophone {
    AVAudioEngine *_engine;
    AVAudioSinkNode *_sink;
    dispatch_source_t _timer;
    dispatch_queue_t _queue;
    AudioConverterRef _to48;
    double _rate;
    id _changed;
    RtcRing *_ring;
    uint64_t _read;
}
- (BOOL)startWith:(AVCaptureDevice *)device {
    _engine = [AVAudioEngine new];
    AVAudioInputNode *in = _engine.inputNode;
    AudioDeviceID which = device ? audio_device(device.uniqueID) : kAudioObjectUnknown;
    if (which != kAudioObjectUnknown)
        AudioUnitSetProperty(in.audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &which, sizeof which);
    // Echo and noise go here. Without it the others hear themselves; a device that can't do it still works.
    if ([in setVoiceProcessingEnabled:YES error:NULL]) {
        if (@available(macOS 14.0, *)) {
            // Or macOS turns down the voices of the others while a person talks.
            AVAudioVoiceProcessingOtherAudioDuckingConfiguration duck = { .enableAdvancedDucking = NO, .duckingLevel = AVAudioVoiceProcessingOtherAudioDuckingLevelMin };
            in.voiceProcessingOtherAudioDuckingConfiguration = duck;
        }
    }
    AVAudioFormat *format = [in outputFormatForBus:0];
    if (format.sampleRate < 8000 || !format.channelCount) return NO;
    _rate = format.sampleRate;
    AVAudioFormat *mono = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:_rate channels:format.channelCount interleaved:NO];
    if (!mono) mono = format;
    RtcRing *ring = _ring = [RtcRing new];
    _sink = [[AVAudioSinkNode alloc] initWithReceiverBlock:^OSStatus(const AudioTimeStamp *time, AVAudioFrameCount frames, const AudioBufferList *data) {
        const float *from = data->mBuffers[0].mData;
        uint32_t step = data->mBuffers[0].mNumberChannels ?: 1;
        uint64_t at = atomic_load_explicit(&ring->written, memory_order_relaxed);
        for (uint32_t i = 0; from && i < frames; i++) ring->samples[(at + i) % HEARD] = from[i * step];
        atomic_store_explicit(&ring->written, at + frames, memory_order_release);
        return noErr;
    }];
    [_engine attachNode:_sink];
    [_engine connect:in to:_sink format:mono];
    if (_rate != RATE) {
        AudioStreamBasicDescription a = { _rate, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 4, 1, 4, 1, 32, 0 }, b = a;
        b.mSampleRate = RATE;
        if (AudioConverterNew(&a, &b, &_to48) != noErr) return NO;
    }
    if (![_engine startAndReturnError:NULL]) return NO;
    _queue = dispatch_queue_create("bloodscape.microphone", DISPATCH_QUEUE_SERIAL);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC, NSEC_PER_MSEC);
    __weak RtcMicrophone *me = self;
    dispatch_source_set_event_handler(_timer, ^{ [me drain]; });
    dispatch_resume(_timer);
    // Headphones came or went. The engine stops then and has to be started again.
    _changed = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification object:_engine queue:nil usingBlock:^(NSNotification *n) {
        rtc_own(^{
            RtcMicrophone *self = me;
            if (!self || !self->_engine || [self->_engine startAndReturnError:NULL]) return;
            RtcSource *of = self.source;
            of.ended = YES;
            [of.context say:ENDED pc:0 id:of.number a:0 data:nil];
        });
    }];
    return YES;
}
typedef struct { const float *at; UInt32 left; } Piece;
static OSStatus piece_feed(AudioConverterRef c, UInt32 *packets, AudioBufferList *data, AudioStreamPacketDescription **about, void *user) {
    Piece *p = user;
    if (!p->left) { *packets = 0; return 'none'; }
    UInt32 n = MIN(*packets, p->left);
    data->mBuffers[0].mData = (void *)p->at;
    data->mBuffers[0].mDataByteSize = n * 4;
    data->mBuffers[0].mNumberChannels = 1;
    p->at += n;
    p->left -= n;
    *packets = n;
    return noErr;
}
- (void)drain {
    uint64_t end = atomic_load_explicit(&_ring->written, memory_order_acquire);
    if (end - _read > HEARD / 2) _read = end - HEARD / 2;
    while (_read < end) {
        float in[1024], out[8192];
        UInt32 n = (UInt32)MIN(end - _read, 1024);
        for (UInt32 i = 0; i < n; i++) in[i] = _ring->samples[(_read + i) % HEARD];
        _read += n;
        RtcSource *s = self.source;
        if (!_to48) { [s hearMono:in count:n]; continue; }
        Piece p = { in, n };
        UInt32 got = 8192;
        AudioBufferList list = { 1, { { 1, sizeof out, out } } };
        OSStatus st = AudioConverterFillComplexBuffer(_to48, piece_feed, &p, &got, &list, NULL);
        if ((st == noErr || st == 'none') && got) [s hearMono:out count:got];
    }
}
- (void)stop {
    if (_changed) [NSNotificationCenter.defaultCenter removeObserver:_changed];
    _changed = nil;
    if (_timer) dispatch_source_cancel(_timer);
    if (_queue) dispatch_sync(_queue, ^{});
    _timer = nil;
    [_engine stop];
    _engine = nil;
    _sink = nil;
    if (_to48) AudioConverterDispose(_to48);
    _to48 = NULL;
}
@end

@interface RtcSource ()
@property(strong) RtcCamera *camera;
@property(strong) RtcMicrophone *microphone;
@property(strong) RtcPretended *pretended;
// Where its device is counted, until that is off.
@property(strong) RtcContext *counted;
@end

@implementation RtcSource {
    os_unfair_lock _lock;
    CVPixelBufferRef _latest, _shown;
    BOOL _off, _over;
    size_t _w, _h;
    NSHashTable<RtcTrack *> *_to;
    float *_ring;
    size_t _at, _count;
    BOOL _plays;
}
- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _to = [NSHashTable weakObjectsHashTable];
    }
    return self;
}
- (void)dealloc {
    if (_latest) CVPixelBufferRelease(_latest);
    if (_shown) CVPixelBufferRelease(_shown);
    free(_ring);
}
- (void)turn:(BOOL)on {
    os_unfair_lock_lock(&_lock);
    _off = !on;
    os_unfair_lock_unlock(&_lock);
}
- (void)silence {
    os_unfair_lock_lock(&_lock);
    _over = YES;
    [_to removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}
- (void)feed:(RtcTrack *)track {
    os_unfair_lock_lock(&_lock);
    [_to addObject:track];
    os_unfair_lock_unlock(&_lock);
}
- (void)unfeed:(RtcTrack *)track {
    os_unfair_lock_lock(&_lock);
    [_to removeObject:track];
    os_unfair_lock_unlock(&_lock);
}
- (void)showPixels:(CVPixelBufferRef)given {
    size_t w = CVPixelBufferGetWidth(given), h = CVPixelBufferGetHeight(given);
    os_unfair_lock_lock(&_lock);
    if (_over) { os_unfair_lock_unlock(&_lock); return; }
    BOOL off = _off, grown = w != _w || h != _h;
    _w = w;
    _h = h;
    NSArray<RtcTrack *> *to = _to.allObjects;
    os_unfair_lock_unlock(&_lock);
    CVPixelBufferRef p = off ? black(w, h) : CVPixelBufferRetain(given);
    if (!p) return;
    os_unfair_lock_lock(&_lock);
    CVPixelBufferRef old = _latest;
    _latest = CVPixelBufferRetain(p);
    os_unfair_lock_unlock(&_lock);
    if (old) CVPixelBufferRelease(old);
    if (grown) [self.context say:SIZE pc:0 id:self.number a:(int64_t)(w << 32 | h) data:nil];
    for (RtcTrack *t in to) [t sendPixels:p];
    CVPixelBufferRelease(p);
}
- (CVPixelBufferRef)takePixels {
    os_unfair_lock_lock(&_lock);
    CVPixelBufferRef old = NULL, p = _latest;
    if (p) { old = _shown; _shown = p; _latest = NULL; }
    os_unfair_lock_unlock(&_lock);
    if (old) CVPixelBufferRelease(old);
    return p;
}
- (void)hearMono:(const float *)samples count:(size_t)count {
    os_unfair_lock_lock(&_lock);
    if (_over) { os_unfair_lock_unlock(&_lock); return; }
    BOOL off = _off;
    NSArray<RtcTrack *> *to = _to.allObjects;
    os_unfair_lock_unlock(&_lock);
    float some[1024];
    for (size_t at = 0; at < count; at += 512) {
        size_t n = MIN(count - at, 512);
        for (size_t i = 0; i < n; i++) some[i] = off || !isfinite(samples[at + i]) ? 0 : MAX(-1, MIN(1, samples[at + i]));
        for (RtcTrack *t in to) [t sendMono:some count:n];
        for (size_t i = n; i-- > 0;) some[i * 2] = some[i * 2 + 1] = some[i];
        [self hearStereo:some frames:n];
    }
}
- (void)store:(const float *)samples frames:(size_t)frames {
    os_unfair_lock_lock(&_lock);
    if (!_ring) _ring = calloc(RING * 2, sizeof(float));
    if (_ring) {
        for (size_t i = 0; i < frames; i++) {
            size_t to = (_at + _count) % RING;
            _ring[to * 2] = samples && !_off ? samples[i * 2] : 0;
            _ring[to * 2 + 1] = samples && !_off ? samples[i * 2 + 1] : 0;
            if (_count < RING) _count++;
            else _at = (_at + 1) % RING;
        }
        if (_count > LATE) {
            _at = (_at + _count - EARLY) % RING;
            _count = EARLY;
        }
    }
    os_unfair_lock_unlock(&_lock);
}
- (void)hearStereo:(const float *)samples frames:(size_t)frames { [self store:samples frames:frames]; }
- (void)silence:(size_t)frames { [self store:NULL frames:frames]; }
- (size_t)take:(float *)stereo frames:(size_t)frames {
    os_unfair_lock_lock(&_lock);
    size_t n = 0;
    if (_count >= EARLY) _plays = YES;
    if (_plays) {
        n = MIN(frames, _count);
        for (size_t i = 0; i < n; i++) {
            stereo[i * 2] = _ring[_at * 2];
            stereo[i * 2 + 1] = _ring[_at * 2 + 1];
            _at = (_at + 1) % RING;
        }
        _count -= n;
        if (n < frames) _plays = NO;
    }
    os_unfair_lock_unlock(&_lock);
    return n;
}
- (void)stop {
    [self silence];
    [self.camera stop];
    [self.microphone stop];
    [self.pretended stop];
    self.camera = nil;
    self.microphone = nil;
    self.pretended = nil;
    if (self.counted) atomic_fetch_sub(self.video ? self.counted.cameras : self.counted.mics, 1);
    self.counted = nil;
}
@end

// A page sees no serial numbers: what it gets is another name for the device on each visit.
static NSString *alias(RtcContext *c, NSString *uid) {
    NSMutableData *d = [c.salt mutableCopy];
    [d appendData:[uid dataUsingEncoding:NSUTF8StringEncoding]];
    uint8_t sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, sum);
    NSMutableString *s = [NSMutableString new];
    for (int i = 0; i < 16; i++) [s appendFormat:@"%02x", sum[i]];
    return s;
}

static NSArray<AVCaptureDevice *> *devices(AVMediaType type) {
    NSMutableArray *kinds = [NSMutableArray new];
    if (type == AVMediaTypeAudio) {
        if (@available(macOS 14.0, *)) [kinds addObject:AVCaptureDeviceTypeMicrophone];
        else [kinds addObject:@"AVCaptureDeviceTypeBuiltInMicrophone"];
    } else {
        [kinds addObject:AVCaptureDeviceTypeBuiltInWideAngleCamera];
        if (@available(macOS 14.0, *)) [kinds addObjectsFromArray:@[AVCaptureDeviceTypeExternal, AVCaptureDeviceTypeContinuityCamera]];
        else [kinds addObject:@"AVCaptureDeviceTypeExternalUnknown"];
    }
    return [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:kinds mediaType:type position:AVCaptureDevicePositionUnspecified].devices;
}

static AVCaptureDevice *pick(RtcContext *c, AVMediaType type, NSString *wanted) {
    if (wanted.length)
        for (AVCaptureDevice *d in devices(type)) if ([alias(c, d.uniqueID) isEqualToString:wanted]) return d;
    return [AVCaptureDevice defaultDeviceWithMediaType:type];
}

NSData *rtc_devices(RtcContext *c) {
    NSMutableArray *all = [NSMutableArray new];
    for (AVMediaType type in @[AVMediaTypeAudio, AVMediaTypeVideo])
        for (AVCaptureDevice *d in devices(type))
            [all addObject:@{ @"kind": type == AVMediaTypeAudio ? @"audioinput" : @"videoinput", @"device": alias(c, d.uniqueID), @"label": d.localizedName ?: @"",
                              @"group": alias(c, d.modelID ?: @"") }];
    return [NSJSONSerialization dataWithJSONObject:all options:0 error:NULL];
}

// macOS ends a program that opens a device without saying in its Info.plist what for.
static BOOL explained(AVMediaType type) {
    NSBundle *b = NSBundle.mainBundle;
    return !b.bundleIdentifier || [b objectForInfoDictionaryKey:type == AVMediaTypeAudio ? @"NSMicrophoneUsageDescription" : @"NSCameraUsageDescription"];
}

static void allowed(AVMediaType type, BOOL wanted, void (^then)(BOOL)) {
    if (!wanted) { then(YES); return; }
    if (!explained(type)) { then(NO); return; }
    [AVCaptureDevice requestAccessForMediaType:type completionHandler:then];
}

// Starts one device for `s`. It counts as open from before this, so the window's marks can't be late.
static BOOL start(RtcSource *s, RtcContext *c, AVCaptureDevice *d, uint32_t w, uint32_t h, uint32_t fps, BOOL chosen) {
    s.counted = c;
    atomic_fetch_add(s.video ? c.cameras : c.mics, 1);
    if (c.pretends) {
        s.label = s.device = @"pretended";
        s.pretended = [RtcPretended new];
        s.pretended.source = s;
        [s.pretended startAfter:c.pretends];
        return YES;
    }
    s.label = d.localizedName;
    s.device = alias(c, d.uniqueID);
    if (s.video) {
        s.camera = [RtcCamera new];
        s.camera.source = s;
        return [s.camera startWith:d w:w h:h fps:fps];
    }
    s.microphone = [RtcMicrophone new];
    s.microphone.source = s;
    return [s.microphone startWith:chosen ? d : nil];
}

void rtc_capture(RtcContext *c, uint64_t request, uint32_t want, uint32_t w, uint32_t h, uint32_t fps, NSString *mic, NSString *camera) {
    BOOL sound = want & 1, sight = want & 2;
    [c expect:request];
    void (^fail)(NSString *) = ^(NSString *why) {
        if ([c take:request]) [c say:CAPTURED pc:0 id:0 a:(int64_t)request data:[why dataUsingEncoding:NSUTF8StringEncoding]];
    };
    // The person can take it back at any point of this. Each step looks, and the last one closes what is open by then.
    void (^open)(void) = ^{
        if (![c wants:request]) return;
        AVCaptureDevice *hears = sound && !c.pretends ? pick(c, AVMediaTypeAudio, mic) : nil, *sees = sight && !c.pretends ? pick(c, AVMediaTypeVideo, camera) : nil;
        if (!c.pretends && ((sound && !hears) || (sight && !sees))) { fail(@"NotFoundError\nRequested device not found"); return; }
        NSMutableArray<RtcSource *> *opened = [NSMutableArray new];
        NSMutableArray *tracks = [NSMutableArray new];
        BOOL runs = YES;
        for (int video = 0; video < 2 && runs; video++) {
            if (!(video ? sight : sound)) continue;
            if (![c wants:request]) break;
            RtcSource *s = rtc_source_new(c, video, YES);
            [opened addObject:s];
            runs = start(s, c, video ? sees : hears, w, h, fps, mic.length > 0) && !s.ended;
            [tracks addObject:@{ @"src": @(s.number), @"kind": video ? @"video" : @"audio", @"label": s.label ?: @"", @"device": s.device ?: @"" }];
        }
        if (!runs) {
            for (RtcSource *s in opened) [s stop];
            fail(@"NotReadableError\nCould not start the device");
            return;
        }
        // Published first: once the window hears of a source it must be able to stop it.
        for (RtcSource *s in opened) rtc_publish(s);
        if ([c take:request]) {
            [c say:CAPTURED pc:0 id:1 a:(int64_t)request data:[NSJSONSerialization dataWithJSONObject:tracks options:0 error:NULL]];
            return;
        }
        // Here and now: whoever waits for this queue counts on it.
        for (RtcSource *s in opened) { rtc_unpublish(s); [s stop]; }
    };
    if (c.pretends) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, c.pretends * (int64_t)NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ rtc_own(open); });
        return;
    }
    allowed(AVMediaTypeVideo, sight, ^(BOOL yes) {
        if (!yes) { fail(@"NotAllowedError\nmacOS doesn't let the browser use the camera"); return; }
        if (![c wants:request]) return;
        allowed(AVMediaTypeAudio, sound, ^(BOOL also) {
            if (!also) { fail(@"NotAllowedError\nmacOS doesn't let the browser use the microphone"); return; }
            rtc_own(open);
        });
    });
}

// ---- codecs ----

typedef struct { const void *data; UInt32 bytes, packets, channels; AudioStreamPacketDescription about; BOOL given; } Packet;
static OSStatus packet_feed(AudioConverterRef c, UInt32 *packets, AudioBufferList *data, AudioStreamPacketDescription **about, void *user) {
    Packet *p = user;
    if (p->given) { *packets = 0; return 'none'; }
    p->given = YES;
    data->mBuffers[0].mData = (void *)p->data;
    data->mBuffers[0].mDataByteSize = p->bytes;
    data->mBuffers[0].mNumberChannels = p->channels;
    *packets = p->packets;
    if (about) {
        p->about = (AudioStreamPacketDescription){ 0, 0, p->bytes };
        *about = &p->about;
    }
    return noErr;
}

// Frames at 48 kHz in an Opus packet (RFC 6716, 3.1), 0 when it isn't one.
static uint32_t opus_frames(const uint8_t *d, size_t n) {
    if (!n) return 0;
    uint32_t config = d[0] >> 3, code = d[0] & 3, each;
    if (config < 12) each = (uint32_t[]){ 480, 960, 1920, 2880 }[config & 3];
    else if (config < 16) each = config & 1 ? 960 : 480;
    else each = (uint32_t[]){ 120, 240, 480, 960 }[config & 3];
    uint32_t count = code == 0 ? 1 : code < 3 ? 2 : n > 1 ? d[1] & 63 : 0;
    return each * count <= 5760 ? each * count : 0;
}

@implementation RtcTrack {
    // Outgoing pictures.
    VTCompressionSessionRef _press;
    size_t _w, _h;
    uint32_t _pressing;
    uint64_t _began;
    _Atomic BOOL _key;
    // Incoming pictures.
    VTDecompressionSessionRef _open;
    CMVideoFormatDescriptionRef _format;
    NSData *_sps, *_pps;
    uint64_t _asked;
    BOOL _limited, _broken;
    // Outgoing sound.
    AudioConverterRef _toOpus;
    float _some[960];
    uint32_t _have, _clock;
    // Incoming sound.
    AudioConverterRef _fromOpus;
    uint32_t _each, _expect;
    BOOL _hears, _ended;
}
- (void)needKeyframe { atomic_store(&_key, YES); }

- (BOOL)pressFor:(size_t)w h:(size_t)h {
    if (_press && w == _w && h == _h) return YES;
    [self dropPress];
    NSDictionary *spec = @{ (id)kVTVideoEncoderSpecification_EnableLowLatencyRateControl: @YES };
    if (VTCompressionSessionCreate(NULL, (int32_t)w, (int32_t)h, kCMVideoCodecType_H264, (__bridge CFDictionaryRef)spec, NULL, NULL, NULL, NULL, &_press) != noErr) {
        _press = NULL;
        if (VTCompressionSessionCreate(NULL, (int32_t)w, (int32_t)h, kCMVideoCodecType_H264, NULL, NULL, NULL, NULL, NULL, &_press) != noErr) { _press = NULL; return NO; }
    }
    VTSessionSetProperty(_press, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    VTSessionSetProperty(_press, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    if (VTSessionSetProperty(_press, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel) != noErr)
        VTSessionSetProperty(_press, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Baseline_AutoLevel);
    VTSessionSetProperty(_press, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFNumberRef)@30);
    VTSessionSetProperty(_press, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, (__bridge CFNumberRef)@10);
    _w = w;
    _h = h;
    _pressing = 0;
    atomic_store(&_key, YES);
    return YES;
}
- (void)dropPress {
    if (!_press) return;
    VTCompressionSessionInvalidate(_press);
    CFRelease(_press);
    _press = NULL;
}
- (void)sendPixels:(CVPixelBufferRef)pixels {
    @synchronized(self) {
        if (_ended || !self.sends || !rtc_track_open(self.number)) return;
        if (![self pressFor:CVPixelBufferGetWidth(pixels) h:CVPixelBufferGetHeight(pixels)]) return;
        uint32_t rate = self.bitrate ? MAX(LEAST_BITRATE, MIN(MOST_BITRATE, self.bitrate)) : START_BITRATE;
        if (rate != _pressing) {
            VTSessionSetProperty(_press, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(rate));
            _pressing = rate;
        }
        uint64_t t = now();
        if (!_began) _began = t;
        uint64_t ticks = (t - _began) * 9 / 100000;
        BOOL key = atomic_exchange(&_key, NO);
        NSDictionary *how = key ? @{ (id)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES } : nil;
        __weak RtcTrack *me = self;
        OSStatus st = VTCompressionSessionEncodeFrameWithOutputHandler(_press, pixels, CMTimeMake((int64_t)ticks, 90000), kCMTimeInvalid, (__bridge CFDictionaryRef)how, NULL,
            ^(OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
                if (status == noErr && sample && CMSampleBufferDataIsReady(sample)) [me pressed:sample at:(uint32_t)ticks];
                else if (key) [me needKeyframe];
            });
        if (st != noErr) { [self dropPress]; atomic_store(&_key, YES); }
    }
}
- (void)pressed:(CMSampleBufferRef)sample at:(uint32_t)ticks {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    if (!block) return;
    size_t n = CMBlockBufferGetDataLength(block);
    NSMutableData *frame = [NSMutableData dataWithCapacity:n + 128];
    CFArrayRef list = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    BOOL key = !list || !CFArrayGetCount(list) || !CFDictionaryContainsKey(CFArrayGetValueAtIndex(list, 0), kCMSampleAttachmentKey_NotSync);
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    if (key && format) {
        for (size_t i = 0, count = 1; i < count; i++) {
            const uint8_t *set;
            size_t len;
            if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, i, &set, &len, &count, NULL) != noErr) break;
            uint32_t be = CFSwapInt32HostToBig((uint32_t)len);
            [frame appendBytes:&be length:4];
            [frame appendBytes:set length:len];
        }
    }
    size_t at = frame.length;
    frame.length = at + n;
    if (CMBlockBufferCopyDataBytes(block, 0, n, (uint8_t *)frame.mutableBytes + at) != noErr) return;
    if (rtc_send(self.number, frame.bytes, frame.length, ticks) > 0) { self.framesOut++; self.bytesOut += frame.length; }
}

- (void)sendMono:(const float *)samples count:(size_t)count {
    @synchronized(self) {
        if (_ended || !self.sends) return;
        BOOL open = rtc_track_open(self.number);
        if (!_toOpus) {
            AudioStreamBasicDescription pcm = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 4, 1, 4, 1, 32, 0 };
            AudioStreamBasicDescription opus = { .mSampleRate = RATE, .mFormatID = kAudioFormatOpus, .mFramesPerPacket = OPUS_FRAMES, .mChannelsPerFrame = 1 };
            if (AudioConverterNew(&pcm, &opus, &_toOpus) != noErr) { _toOpus = NULL; return; }
            UInt32 rate = 32000;
            AudioConverterSetProperty(_toOpus, kAudioConverterEncodeBitRate, sizeof rate, &rate);
        }
        for (size_t i = 0; i < count; i++) {
            _some[_have++] = samples[i];
            if (_have < OPUS_FRAMES) continue;
            _have = 0;
            _clock += OPUS_FRAMES;
            if (!open) continue;
            uint8_t out[1500];
            Packet p = { .data = _some, .bytes = sizeof _some, .packets = OPUS_FRAMES, .channels = 1 };
            UInt32 packets = 1;
            AudioStreamPacketDescription about = { 0 };
            AudioBufferList into = { 1, { { 1, sizeof out, out } } };
            OSStatus st = AudioConverterFillComplexBuffer(_toOpus, packet_feed, &p, &packets, &into, &about);
            if ((st != noErr && st != 'none') || !packets) continue;
            size_t n = about.mDataByteSize ? about.mDataByteSize : into.mBuffers[0].mDataByteSize;
            if (rtc_send(self.number, out + about.mStartOffset, n, _clock) > 0) { self.framesOut++; self.bytesOut += n; }
        }
    }
}

- (void)receive:(const uint8_t *)data length:(size_t)length timestamp:(uint32_t)timestamp {
    @synchronized(self) {
        if (_ended) return;
        self.framesIn++;
        self.bytesIn += length;
        if (self.video) [self see:data length:length];
        else [self hear:data length:length timestamp:timestamp];
    }
}

- (void)hear:(const uint8_t *)data length:(size_t)length timestamp:(uint32_t)timestamp {
    uint32_t frames = opus_frames(data, length);
    if (!frames) return;
    int32_t gap = _hears ? (int32_t)(timestamp - _expect) : 0;
    // It came after its turn: silence stands in its place already.
    if (gap < 0 && gap > -(int32_t)RATE) return;
    if (gap > 0 && gap <= 9600) [self.remote silence:(size_t)gap];
    _hears = YES;
    _expect = timestamp + frames;
    if (!_fromOpus || frames != _each) {
        if (_fromOpus) AudioConverterDispose(_fromOpus);
        AudioStreamBasicDescription opus = { .mSampleRate = RATE, .mFormatID = kAudioFormatOpus, .mFramesPerPacket = frames, .mChannelsPerFrame = 2 };
        AudioStreamBasicDescription pcm = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 1, 8, 2, 32, 0 };
        if (AudioConverterNew(&opus, &pcm, &_fromOpus) != noErr) _fromOpus = NULL;
        _each = frames;
    }
    float out[5760 * 2];
    UInt32 got = frames;
    Packet p = { .data = data, .bytes = (UInt32)length, .packets = 1, .channels = 2 };
    AudioBufferList into = { 1, { { 2, sizeof out, out } } };
    OSStatus st = _fromOpus ? AudioConverterFillComplexBuffer(_fromOpus, packet_feed, &p, &got, &into, NULL) : -1;
    if (st != noErr && st != 'none') { [self.remote silence:frames]; return; }
    [self.remote hearStereo:out frames:got];
}

- (void)askKeyframe {
    uint64_t t = now();
    if (_asked && t - _asked < 500000000) return;
    _asked = t;
    rtc_ask_keyframe(self.number);
}
- (void)dropOpen {
    if (_open) {
        VTDecompressionSessionInvalidate(_open);
        CFRelease(_open);
    }
    if (_format) CFRelease(_format);
    _open = NULL;
    _format = NULL;
}
- (void)readSets {
    [self dropOpen];
    const uint8_t *sets[2] = { _sps.bytes, _pps.bytes };
    size_t sizes[2] = { _sps.length, _pps.length };
    if (CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, sets, sizes, 4, &_format) != noErr) { _format = NULL; return; }
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(_format);
    if (size.width < 2 || size.height < 2 || size.width > 4096 || size.height > 4096) { [self dropOpen]; return; }
    NSDictionary *want = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
                            (id)kCVPixelBufferMetalCompatibilityKey: @YES };
    if (VTDecompressionSessionCreate(NULL, _format, NULL, (__bridge CFDictionaryRef)want, NULL, &_open) != noErr) { _open = NULL; return; }
    VTSessionSetProperty(_open, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
}
- (void)see:(const uint8_t *)d length:(size_t)n {
    if (!_limited) _limited = YES, rtc_ask_bitrate(self.number, MOST_BITRATE);
    NSMutableData *frame = [NSMutableData dataWithCapacity:n];
    NSData *sps = _sps, *pps = _pps;
    BOOL key = NO;
    // Units with a start code of four bytes each, as the depacketizer of shim.cpp writes them.
    for (size_t at = 0; at + 4 < n;) {
        size_t end = at + 4;
        while (end < n && !(end + 4 <= n && !d[end] && !d[end + 1] && !d[end + 2] && d[end + 3] == 1)) end++;
        const uint8_t *unit = d + at + 4;
        size_t len = end - at - 4;
        at = end;
        if (!len) continue;
        uint8_t type = unit[0] & 31;
        if (type == 7) sps = [NSData dataWithBytes:unit length:len];
        else if (type == 8) pps = [NSData dataWithBytes:unit length:len];
        else if (type == 1 || type == 5) {
            key |= type == 5;
            uint32_t be = CFSwapInt32HostToBig((uint32_t)len);
            [frame appendBytes:&be length:4];
            [frame appendBytes:unit length:len];
        }
    }
    if (sps && pps && (!_open || ![sps isEqualToData:_sps] || ![pps isEqualToData:_pps])) {
        _sps = sps;
        _pps = pps;
        [self readSets];
    }
    if (!frame.length) return;
    if (key && _open) _broken = NO;
    if (!_open || _broken) { [self askKeyframe]; return; }
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef sample = NULL;
    size_t size = frame.length;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &block) != noErr) return;
    CMBlockBufferReplaceDataBytes(frame.bytes, block, 0, size);
    __block BOOL seen = NO;
    if (CMSampleBufferCreateReady(NULL, block, _format, 1, 0, NULL, 1, &size, &sample) == noErr) {
        RtcSource *to = self.remote;
        // Without flags it is done when the call returns.
        VTDecompressionSessionDecodeFrameWithOutputHandler(_open, sample, 0, NULL, ^(OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime at, CMTime lasts) {
            if (status != noErr || !image) return;
            seen = YES;
            [to showPixels:image];
        });
        VTDecompressionSessionWaitForAsynchronousFrames(_open);
        CFRelease(sample);
    }
    CFRelease(block);
    if (!seen) {
        _broken = YES;
        [self askKeyframe];
    }
}
- (void)stop {
    [self.source unfeed:self];
    @synchronized(self) {
        _ended = YES;
        [self dropPress];
        [self dropOpen];
        if (_toOpus) AudioConverterDispose(_toOpus);
        if (_fromOpus) AudioConverterDispose(_fromOpus);
        _toOpus = _fromOpus = NULL;
    }
}
@end
