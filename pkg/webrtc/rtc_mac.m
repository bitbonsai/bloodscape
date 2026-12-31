// Loads libdatachannel.dylib when a page makes its first connection, and keeps what its threads tell in a queue for each
// page until the window asks. Blood can't be called from those threads. No socket and no thread exists before that.
#import "rtc_mac.h"
#include <dlfcn.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>

typedef void (*Callback)(int pc, int kind, int number, int64_t a, const void *data, size_t len);
#define CALLS(X) \
    X(int, start, (Callback)) \
    X(int, error, (char *, size_t)) \
    X(int, peer, (const char *, size_t, int)) \
    X(int, peer_close, (int)) \
    X(int, describe, (int, int, char *, size_t)) \
    X(int, local, (int, const char *)) \
    X(int, remote, (int, const char *, size_t, const char *)) \
    X(int, check, (int, const char *, size_t, const char *)) \
    X(int, candidate, (int, const char *, const char *)) \
    X(int, wants_offer, (int)) \
    X(int, channel, (int, const char *, size_t, const char *, size_t, int, int, int, int, int)) \
    X(int, channel_send, (int, const char *, size_t, int)) \
    X(int, queued, (int, uint64_t *)) \
    X(int, channel_stream, (int)) \
    X(int, channel_close, (int, int)) \
    X(int, track, (int, const char *, size_t)) \
    X(int, track_describe, (int, const char *, size_t)) \
    X(int, track_codec, (int, uint32_t, int, const char *)) \
    X(int, track_send, (int, const void *, size_t, uint32_t)) \
    X(int, track_open, (int)) \
    X(int, track_keyframe, (int)) \
    X(int, track_bitrate, (int, uint32_t)) \
    X(int, track_close, (int)) \
    X(int, stats, (int, double *)) \
    X(int, pair, (int, char *, size_t))
#define FIELD(R, name, args) R(*name) args;
static struct { CALLS(FIELD) } lib;
static BOOL ready;

// Messages wait for the window up to here. More means that the other side sends faster than the page can hear, and ends
// that connection. What tells of devices and states is few and never dropped: a camera would stay on unseen.
static const size_t MOST_WAITING = 32 << 20, MOST_EVENTS = 65536;

@interface RtcEvent : NSObject {
@public
    uint32_t kind;
    int pc, number;
    int64_t a;
    NSData *data;
}
@end
@implementation RtcEvent
@end

static os_unfair_lock table = OS_UNFAIR_LOCK_INIT;
static uint64_t last_context;
static int last_source;
static NSMutableDictionary<NSNumber *, RtcContext *> *contexts, *peers;
static NSMutableDictionary<NSNumber *, RtcTrack *> *tracks;
static NSMutableDictionary<NSNumber *, NSNumber *> *track_peer;
static NSMutableDictionary<NSNumber *, RtcSource *> *sources;
static NSMutableDictionary<NSString *, NSString *> *names, *addresses;
// Tracks for m-lines that the window had no use for: it places all it wants before a description goes in.
static NSMutableArray<NSNumber *> *refused;

static void make_tables(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        contexts = [NSMutableDictionary new];
        peers = [NSMutableDictionary new];
        tracks = [NSMutableDictionary new];
        track_peer = [NSMutableDictionary new];
        sources = [NSMutableDictionary new];
        refused = [NSMutableArray new];
        names = [NSMutableDictionary new];
        addresses = [NSMutableDictionary new];
    });
}

static id look(NSDictionary *all, uint64_t number) {
    make_tables();
    os_unfair_lock_lock(&table);
    id found = all[@(number)];
    os_unfair_lock_unlock(&table);
    return found;
}

static void put(NSMutableDictionary *all, uint64_t number, id value) {
    os_unfair_lock_lock(&table);
    if (value) all[@(number)] = value;
    else [all removeObjectForKey:@(number)];
    os_unfair_lock_unlock(&table);
}

@implementation RtcContext {
    os_unfair_lock _lock;
    NSMutableArray<RtcEvent *> *_waiting;
    NSMutableSet<NSNumber *> *_requests, *_flooded;
    size_t _bytes;
    _Atomic int _mics, _cameras;
}
- (_Atomic int *)mics { return &_mics; }
- (_Atomic int *)cameras { return &_cameras; }
- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _waiting = [NSMutableArray new];
        _requests = [NSMutableSet new];
        _flooded = [NSMutableSet new];
        uint8_t salt[16];
        arc4random_buf(salt, sizeof salt);
        _salt = [NSData dataWithBytes:salt length:sizeof salt];
    }
    return self;
}
- (void)say:(uint32_t)kind pc:(int)pc id:(int)number a:(int64_t)a data:(NSData *)data {
    RtcEvent *e = [RtcEvent new];
    e->kind = kind;
    e->pc = pc;
    e->number = number;
    e->a = a;
    e->data = data;
    BOOL message = kind == MESSAGE || kind == SENT;
    os_unfair_lock_lock(&_lock);
    if (message && [_flooded containsObject:@(pc)]) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    if (message && (_bytes + data.length > MOST_WAITING || _waiting.count >= MOST_EVENTS)) {
        [_flooded addObject:@(pc)];
        e->kind = FLOODED;
        e->data = nil;
    }
    [_waiting addObject:e];
    _bytes += e->data.length;
    os_unfair_lock_unlock(&_lock);
}
- (void)expect:(uint64_t)request {
    os_unfair_lock_lock(&_lock);
    [_requests addObject:@(request)];
    os_unfair_lock_unlock(&_lock);
}
- (BOOL)wants:(uint64_t)request {
    os_unfair_lock_lock(&_lock);
    BOOL yes = [_requests containsObject:@(request)];
    os_unfair_lock_unlock(&_lock);
    return yes;
}
- (BOOL)take:(uint64_t)request {
    os_unfair_lock_lock(&_lock);
    BOOL yes = [_requests containsObject:@(request)];
    [_requests removeObject:@(request)];
    os_unfair_lock_unlock(&_lock);
    return yes;
}
- (void)forget {
    os_unfair_lock_lock(&_lock);
    [_requests removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}
- (RtcEvent *)next {
    os_unfair_lock_lock(&_lock);
    RtcEvent *e = _waiting.firstObject;
    if (e) {
        [_waiting removeObjectAtIndex:0];
        _bytes -= e->data.length;
    }
    os_unfair_lock_unlock(&_lock);
    return e;
}
@end

static void told(int pc, int kind, int number, int64_t a, const void *data, size_t len) {
    @autoreleasepool {
        if (kind == FRAME || kind == KEYFRAME || kind == BITRATE) {
            RtcTrack *t = look(tracks, (uint64_t)number);
            if (kind == FRAME) [t receive:data length:len timestamp:(uint32_t)a];
            else if (kind == KEYFRAME) [t needKeyframe];
            else t.bitrate = (uint32_t)a;
            return;
        }
        if (kind == TRACK) {
            os_unfair_lock_lock(&table);
            [refused addObject:@(number)];
            os_unfair_lock_unlock(&table);
            return;
        }
        RtcContext *c = look(peers, (uint64_t)pc);
        while (kind == MESSAGE && c.stalls) usleep(1000);
        [c say:(uint32_t)kind pc:pc id:number a:a data:len ? [NSData dataWithBytes:data length:len] : nil];
    }
}

// 1 when calls can be made. `path` ends with a zero byte.
uint32_t bloodscape_rtc_load(const char *path) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        make_tables();
        void *so = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!so) return;
#define FIND(R, name, args) if (!(lib.name = (R(*) args)dlsym(so, "bsrtc_" #name))) return;
        CALLS(FIND)
        ready = lib.start(told) >= 0;
    });
    return ready;
}

uint64_t bloodscape_rtc_now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

uint32_t bloodscape_rtc_random(void) { return arc4random(); }

uint64_t bloodscape_rtc_open(void) {
    @autoreleasepool {
        make_tables();
        RtcContext *c = [RtcContext new];
        os_unfair_lock_lock(&table);
        c.number = ++last_context;
        contexts[@(c.number)] = c;
        os_unfair_lock_unlock(&table);
        return c.number;
    }
}

static void drop_track(int number) {
    RtcTrack *t = look(tracks, (uint64_t)number);
    if (!t) return;
    put(tracks, (uint64_t)number, nil);
    put(track_peer, (uint64_t)number, nil);
    [t stop];
    put(sources, (uint64_t)t.remote.number, nil);
}

void bloodscape_rtc_peer_close(int32_t pc) {
    @autoreleasepool {
        if (!ready) return;
        NSMutableArray<NSNumber *> *gone = [NSMutableArray new];
        os_unfair_lock_lock(&table);
        [peers removeObjectForKey:@((uint64_t)pc)];
        [track_peer enumerateKeysAndObjectsUsingBlock:^(NSNumber *t, NSNumber *of, BOOL *stop) { if (of.intValue == pc) [gone addObject:t]; }];
        os_unfair_lock_unlock(&table);
        lib.peer_close(pc);
        for (NSNumber *t in gone) drop_track(t.intValue);
    }
}

void bloodscape_rtc_stop(int32_t source) {
    @autoreleasepool {
        RtcSource *s = look(sources, (uint64_t)source);
        put(sources, (uint64_t)source, nil);
        [s silence];
        if (s.local) rtc_own(^{ [s stop]; });
    }
}

// Requests for devices that the window hasn't had an answer to: nothing opens for them any more, and what has is closed,
// also when the window hasn't heard of it yet. With `all` the devices it knows close as well.
void bloodscape_rtc_cancel(uint64_t context, uint32_t all) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        if (!c) return;
        // An open that ends after this closes its devices itself. One that ended before has published them.
        [c forget];
        NSMutableArray<NSNumber *> *off = [NSMutableArray new];
        os_unfair_lock_lock(&table);
        [sources enumerateKeysAndObjectsUsingBlock:^(NSNumber *n, RtcSource *s, BOOL *stop) { if (s.context == c && s.local && (all || !s.claimed)) [off addObject:n]; }];
        os_unfair_lock_unlock(&table);
        for (NSNumber *n in off) bloodscape_rtc_stop(n.intValue);
    }
}
void bloodscape_rtc_claim(int32_t source) { @autoreleasepool { ((RtcSource *)look(sources, (uint64_t)source)).claimed = YES; } }

// 1 while a microphone is open, 2 while a camera is, from before it starts until it is off.
uint32_t bloodscape_rtc_using(uint64_t context) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        return c ? (atomic_load(c.mics) > 0) | (uint32_t)(atomic_load(c.cameras) > 0) << 1 : 0;
    }
}

// Devices, sockets and codecs of a page end before this returns.
void bloodscape_rtc_close(uint64_t context) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        if (!c) return;
        NSMutableArray<NSNumber *> *ended = [NSMutableArray new], *off = [NSMutableArray new];
        [c forget];
        os_unfair_lock_lock(&table);
        [contexts removeObjectForKey:@(context)];
        [sources enumerateKeysAndObjectsUsingBlock:^(NSNumber *n, RtcSource *s, BOOL *stop) { if (s.context == c && s.local) [off addObject:n]; }];
        [peers enumerateKeysAndObjectsUsingBlock:^(NSNumber *n, RtcContext *of, BOOL *stop) { if (of == c) [ended addObject:n]; }];
        os_unfair_lock_unlock(&table);
        for (NSNumber *n in off) bloodscape_rtc_stop(n.intValue);
        for (NSNumber *n in ended) bloodscape_rtc_peer_close(n.intValue);
        if (atomic_load(c.mics) || atomic_load(c.cameras)) rtc_own_wait();
    }
}

int32_t bloodscape_rtc_error(uint8_t *into, size_t room) { return ready ? lib.error((char *)into, room) : 0; }

int32_t bloodscape_rtc_peer(uint64_t context, const uint8_t *servers, size_t len, uint32_t how) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        if (!ready || !c) return -1;
        int pc = lib.peer((const char *)servers, len, (int)how);
        if (pc > 0) put(peers, (uint64_t)pc, c);
        return pc;
    }
}

int32_t bloodscape_rtc_describe(int32_t pc, uint32_t what, uint8_t *into, size_t room) { return ready ? lib.describe(pc, (int)what, (char *)into, room) : -1; }
int32_t bloodscape_rtc_local(int32_t pc, const char *type) { return ready ? lib.local(pc, type) : -1; }
static void refuse_tracks(void) {
    os_unfair_lock_lock(&table);
    NSArray<NSNumber *> *all = refused.count ? refused.copy : nil;
    if (all) [refused removeAllObjects];
    os_unfair_lock_unlock(&table);
    for (NSNumber *n in all) lib.track_close(n.intValue);
}
int32_t bloodscape_rtc_remote(int32_t pc, const uint8_t *sdp, size_t len, const char *type) {
    @autoreleasepool {
        if (!ready) return -1;
        int done = lib.remote(pc, (const char *)sdp, len, type);
        // Before anybody answers, or the answer would take part in them.
        refuse_tracks();
        return done;
    }
}
int32_t bloodscape_rtc_check(int32_t pc, const uint8_t *sdp, size_t len, const char *type) { return ready ? lib.check(pc, (const char *)sdp, len, type) : -1; }
int32_t bloodscape_rtc_candidate(int32_t pc, const char *text, const char *mid) { return ready ? lib.candidate(pc, text, mid) : -1; }

int32_t bloodscape_rtc_channel(int32_t pc, const uint8_t *label, size_t label_len, const uint8_t *protocol, size_t protocol_len, uint32_t ordered,
                               uint32_t negotiated, int32_t life, int32_t tries, int32_t stream) {
    return ready ? lib.channel(pc, (const char *)label, label_len, (const char *)protocol, protocol_len, (int)ordered, (int)negotiated, life, tries, stream) : -1;
}
int32_t bloodscape_rtc_channel_send(int32_t dc, const uint8_t *data, size_t len, uint32_t binary) { return ready ? lib.channel_send(dc, (const char *)data, len, (int)binary) : -1; }
typedef struct { uint64_t messages, bytes; } Queued;
void bloodscape_rtc_queued(int32_t pc, Queued *q) {
    uint64_t two[2] = { 0, 0 };
    if (ready) lib.queued(pc, two);
    *q = (Queued){ two[0], two[1] };
}
// While `on`, the first message that comes holds up the library's thread, so nothing more is read from the connection and
// the other side soon can't send. Only between two connections of one test, and off again before anything is closed.
void bloodscape_rtc_stall(uint64_t context, uint32_t on) { @autoreleasepool { ((RtcContext *)look(contexts, context)).stalls = on != 0; } }
int32_t bloodscape_rtc_channel_stream(int32_t dc) { return ready ? lib.channel_stream(dc) : -1; }
void bloodscape_rtc_channel_close(int32_t dc, uint32_t drop) { if (ready) lib.channel_close(dc, (int)drop); }

RtcSource *rtc_source_new(RtcContext *c, BOOL video, BOOL local) {
    make_tables();
    RtcSource *s = [RtcSource new];
    s.video = video;
    s.local = local;
    s.context = c;
    os_unfair_lock_lock(&table);
    s.number = ++last_source;
    os_unfair_lock_unlock(&table);
    return s;
}
void rtc_publish(RtcSource *s) { put(sources, (uint64_t)s.number, s); }
void rtc_unpublish(RtcSource *s) { put(sources, (uint64_t)s.number, nil); }

static int32_t adopt(int32_t pc, int32_t number, BOOL video) {
    RtcContext *c = look(peers, (uint64_t)pc);
    if (!c) return -1;
    RtcTrack *t = [RtcTrack new];
    t.number = number;
    t.video = video;
    t.remote = rtc_source_new(c, video, NO);
    rtc_publish(t.remote);
    put(tracks, (uint64_t)number, t);
    put(track_peer, (uint64_t)number, @(pc));
    return number;
}

int32_t bloodscape_rtc_track(int32_t pc, const uint8_t *media, size_t len, uint32_t video) {
    @autoreleasepool {
        int number = ready ? lib.track(pc, (const char *)media, len) : -1;
        return number > 0 ? adopt(pc, number, video != 0) : number;
    }
}
int32_t bloodscape_rtc_track_describe(int32_t track, const uint8_t *media, size_t len) { return ready ? lib.track_describe(track, (const char *)media, len) : -1; }
int32_t bloodscape_rtc_track_codec(int32_t track, uint32_t ssrc, uint32_t payload, const char *cname) {
    @autoreleasepool {
        if (!ready) return -1;
        ((RtcTrack *)look(tracks, (uint64_t)track)).sends = ssrc != 0;
        return lib.track_codec(track, ssrc, (int)payload, cname);
    }
}
int32_t bloodscape_rtc_track_source(int32_t track) { @autoreleasepool { return ((RtcTrack *)look(tracks, (uint64_t)track)).remote.number; } }
void bloodscape_rtc_track_close(int32_t track) {
    @autoreleasepool {
        if (!ready) return;
        drop_track(track);
        lib.track_close(track);
    }
}

// `source` 0 sends nothing.
void bloodscape_rtc_track_feed(int32_t track, int32_t source) {
    @autoreleasepool {
        RtcTrack *t = look(tracks, (uint64_t)track);
        RtcSource *s = source ? look(sources, (uint64_t)source) : nil;
        if (!t || t.source == s || (s && s.video != t.video)) return;
        [t.source unfeed:t];
        t.source = s;
        [s feed:t];
        [t needKeyframe];
    }
}

int rtc_send(int track, const void *data, size_t length, uint32_t timestamp) { return ready ? lib.track_send(track, data, length, timestamp) : -1; }
BOOL rtc_track_open(int track) { return ready && lib.track_open(track) > 0; }
void rtc_ask_keyframe(int track) { if (ready) lib.track_keyframe(track); }
void rtc_ask_bitrate(int track, uint32_t most) { if (ready) lib.track_bitrate(track, most); }

typedef struct { uint32_t kind; int32_t pc, number; uint32_t len; int64_t a; } Event;
// The oldest thing that happened: 1, or 0 when there is none. A text longer than `room` is cut.
uint32_t bloodscape_rtc_next(uint64_t context, Event *e, uint8_t *into, size_t room) {
    @autoreleasepool {
        RtcEvent *x = [(RtcContext *)look(contexts, context) next];
        if (!x) return 0;
        size_t n = MIN(room, x->data.length);
        if (n) memcpy(into, x->data.bytes, n);
        *e = (Event){ x->kind, x->pc, x->number, (uint32_t)n, x->a };
        return 1;
    }
}

typedef struct { double sent, received, rtt, frames_in, frames_out, bytes_in, bytes_out; } Stats;
void bloodscape_rtc_stats(int32_t pc, Stats *s) {
    double three[3] = { 0, 0, -1 };
    if (ready) lib.stats(pc, three);
    *s = (Stats){ .sent = three[0], .received = three[1], .rtt = three[2] };
}
void bloodscape_rtc_track_stats(int32_t track, Stats *s) {
    @autoreleasepool {
        RtcTrack *t = look(tracks, (uint64_t)track);
        *s = (Stats){ .rtt = -1, .frames_in = (double)t.framesIn, .frames_out = (double)t.framesOut, .bytes_in = (double)t.bytesIn, .bytes_out = (double)t.bytesOut };
    }
}
int32_t bloodscape_rtc_pair(int32_t pc, uint8_t *into, size_t room) { return ready ? lib.pair(pc, (char *)into, room) : -1; }

// ---- sources ----

void bloodscape_rtc_capture(uint64_t context, uint64_t request, uint32_t want, uint32_t w, uint32_t h, uint32_t fps, const uint8_t *mic, size_t mic_len,
                            const uint8_t *camera, size_t camera_len) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        if (c) rtc_capture(c, request, want, w, h, fps, [[NSString alloc] initWithBytes:mic length:mic_len encoding:NSUTF8StringEncoding] ?: @"",
                           [[NSString alloc] initWithBytes:camera length:camera_len encoding:NSUTF8StringEncoding] ?: @"");
    }
}

int32_t bloodscape_rtc_devices(uint64_t context, uint8_t *into, size_t room) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        NSData *d = c ? rtc_devices(c) : nil;
        if (!d || d.length > room) return -1;
        memcpy(into, d.bytes, d.length);
        return (int32_t)d.length;
    }
}

void bloodscape_rtc_enable(int32_t source, uint32_t on) { @autoreleasepool { [(RtcSource *)look(sources, (uint64_t)source) turn:on != 0]; } }

typedef struct { uint64_t pixel; uint32_t w, h; } Frame;
// A picture that wasn't taken yet, or none. It is ours until the next call for this source or its end.
void bloodscape_rtc_frame(int32_t source, Frame *f) {
    @autoreleasepool {
        *f = (Frame){ 0 };
        RtcSource *s = look(sources, (uint64_t)source);
        CVPixelBufferRef p = [s takePixels];
        if (p) *f = (Frame){ (uint64_t)p, (uint32_t)CVPixelBufferGetWidth(p), (uint32_t)CVPixelBufferGetHeight(p) };
    }
}

// Stereo at 48 kHz. How many frames there were; the rest of `into` stays as it is.
uint32_t bloodscape_rtc_sound(int32_t source, float *into, size_t len) {
    @autoreleasepool { return (uint32_t)[(RtcSource *)look(sources, (uint64_t)source) take:into frames:len / 2]; }
}

// A source that the caller fills, for tests: no device is touched.
int32_t bloodscape_rtc_drawn(uint64_t context, uint32_t video) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        if (!c) return 0;
        RtcSource *s = rtc_source_new(c, video != 0, YES);
        s.claimed = YES;
        rtc_publish(s);
        return s.number;
    }
}
// Devices of this page are made up from now on, and take `ms` to be allowed and to start. For tests.
void bloodscape_rtc_pretend(uint64_t context, uint32_t ms) { @autoreleasepool { ((RtcContext *)look(contexts, context)).pretends = ms; } }
// How many made-up devices are on in all of this process.
int32_t bloodscape_rtc_pretended(void) { return rtc_pretended(); }
// As many messages as wait at most, and one more. For tests.
void bloodscape_rtc_flood(uint64_t context, int32_t pc) {
    @autoreleasepool {
        RtcContext *c = look(contexts, context);
        NSData *d = [NSMutableData dataWithLength:1 << 18];
        for (int i = 0; i < 160; i++) [c say:MESSAGE pc:pc id:0 a:1 data:d];
    }
}
void bloodscape_rtc_draw(int32_t source, const uint8_t *bgra, size_t len, uint32_t w, uint32_t h) {
    @autoreleasepool {
        RtcSource *s = look(sources, (uint64_t)source);
        if (!s.video || !w || !h || w > 4096 || h > 4096 || len != (size_t)w * h * 4) return;
        CVPixelBufferRef p = NULL;
        NSDictionary *want = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
        if (CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)want, &p) != kCVReturnSuccess) return;
        CVPixelBufferLockBaseAddress(p, 0);
        uint8_t *to = CVPixelBufferGetBaseAddress(p);
        size_t row = CVPixelBufferGetBytesPerRow(p);
        for (uint32_t y = 0; y < h; y++) memcpy(to + y * row, bgra + (size_t)y * w * 4, (size_t)w * 4);
        CVPixelBufferUnlockBaseAddress(p, 0);
        [s showPixels:p];
        CVPixelBufferRelease(p);
    }
}
void bloodscape_rtc_play(int32_t source, const float *mono, size_t len) { @autoreleasepool { [(RtcSource *)look(sources, (uint64_t)source) hearMono:mono count:len]; } }
// The colour in the middle of a picture as 0xRRGGBB, for tests.
uint32_t bloodscape_rtc_middle(uint64_t pixel) {
    CVPixelBufferRef p = (CVPixelBufferRef)pixel;
    if (!p || CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return 0;
    const uint8_t *at = (const uint8_t *)CVPixelBufferGetBaseAddress(p) + CVPixelBufferGetHeight(p) / 2 * CVPixelBufferGetBytesPerRow(p) + CVPixelBufferGetWidth(p) / 2 * 4;
    uint32_t c = (uint32_t)at[2] << 16 | (uint32_t)at[1] << 8 | at[0];
    CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    return c;
}

// ---- addresses that pages may not see ----

// A page hears a random name in place of an address of this machine. `back` turns such a name into the address again;
// it works between all pages of this window, so two tabs reach each other.
int32_t bloodscape_rtc_alias(const uint8_t *text, size_t len, uint32_t back, uint8_t *into, size_t room) {
    @autoreleasepool {
        make_tables();
        NSString *key = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
        if (!key) return 0;
        os_unfair_lock_lock(&table);
        NSString *found = back ? addresses[key] : names[key];
        if (!found && !back && names.count < 1024) {
            found = [NSUUID.UUID.UUIDString.lowercaseString stringByAppendingString:@".local"];
            names[key] = found;
            addresses[found] = key;
        }
        os_unfair_lock_unlock(&table);
        NSData *d = [found dataUsingEncoding:NSUTF8StringEncoding];
        if (!d || d.length > room) return 0;
        memcpy(into, d.bytes, d.length);
        return (int32_t)d.length;
    }
}
