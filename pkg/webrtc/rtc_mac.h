// Shared by rtc_mac.m (transport and events) and media_mac.m (devices and codecs).
#pragma once
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <stdint.h>

// What `bsrtc_start` of shim.cpp tells, and after it what media_mac.m adds. rtc.blood has the same numbers.
enum { CANDIDATE = 1, STATE, ICE, GATHERING, SIGNALING, CHANNEL, OPEN, MESSAGE, CLOSED, FAILED, SENT, TRACK, FRAME, KEYFRAME, BITRATE,
       CAPTURED = 32, ENDED, SIZE };

@class RtcTrack;

// All that happens for one page, until the window asks for it.
@interface RtcContext : NSObject
@property uint64_t number;
@property(strong) NSData *salt;
- (void)say:(uint32_t)kind pc:(int)pc id:(int)number a:(int64_t)a data:(NSData *)data;
@end

// Sound or pictures: a device of ours, or what a track brings.
@interface RtcSource : NSObject
@property int number;
@property BOOL video, local;
@property(weak) RtcContext *context;
@property(copy) NSString *label, *device;
- (void)showPixels:(CVPixelBufferRef)pixels;
- (void)hearMono:(const float *)samples count:(size_t)count;
- (void)hearStereo:(const float *)samples frames:(size_t)frames;
- (void)silence:(size_t)frames;
// The source keeps the picture until the next call.
- (CVPixelBufferRef)takePixels;
- (size_t)take:(float *)stereo frames:(size_t)frames;
- (void)turn:(BOOL)on;
- (void)feed:(RtcTrack *)track;
- (void)unfeed:(RtcTrack *)track;
- (void)stop;
@end

// The codecs of one m-line: what goes out comes from `source`, what comes in goes to `remote`.
@interface RtcTrack : NSObject
@property int number;
@property BOOL video, sends;
@property(strong) RtcSource *source, *remote;
@property uint32_t bitrate;
@property uint64_t bytesIn, bytesOut, framesIn, framesOut;
- (void)sendPixels:(CVPixelBufferRef)pixels;
- (void)sendMono:(const float *)samples count:(size_t)count;
- (void)receive:(const uint8_t *)data length:(size_t)length timestamp:(uint32_t)timestamp;
- (void)needKeyframe;
- (void)stop;
@end

RtcSource *rtc_source_new(RtcContext *c, BOOL video, BOOL local);
void rtc_capture(RtcContext *c, uint64_t request, uint32_t want, uint32_t w, uint32_t h, uint32_t fps, NSString *mic, NSString *camera);
NSData *rtc_devices(RtcContext *c);
// To the library. Below zero when it failed.
int rtc_send(int track, const void *data, size_t length, uint32_t timestamp);
BOOL rtc_track_open(int track);
void rtc_ask_keyframe(int track);
void rtc_ask_bitrate(int track, uint32_t most);
