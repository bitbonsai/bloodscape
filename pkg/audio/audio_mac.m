// Minimal macOS CoreAudio/AudioQueue PCM output + ExtAudioFile memory decoder.
// Compiled only on macOS via pkg/audio/package.blood.

#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define AUDIO_RING_CAPACITY (48000 * 2 * 2) // ~2 seconds of stereo 48kHz float32
#define AUDIO_QUEUE_BUFFERS 3
#define AUDIO_QUEUE_FRAMES 1024

typedef struct {
    AudioQueueRef queue;
    AudioQueueBufferRef buffers[AUDIO_QUEUE_BUFFERS];
    pthread_mutex_t lock;
    float *ring;
    size_t capacity;
    size_t read_pos;
    size_t write_pos;
    size_t count;
    uint32_t channels;
    int running;
    int closed;
} BloodscapeAudioOut;

static void audio_queue_cb(void *inUserData, AudioQueueRef inAQ, AudioQueueBufferRef inBuffer) {
    BloodscapeAudioOut *out = (BloodscapeAudioOut *)inUserData;
    size_t samples_needed = inBuffer->mAudioDataBytesCapacity / sizeof(float);
    float *dst = (float *)inBuffer->mAudioData;

    pthread_mutex_lock(&out->lock);
    size_t avail = out->count;
    size_t to_copy = avail < samples_needed ? avail : samples_needed;
    for (size_t i = 0; i < to_copy; i++) {
        dst[i] = out->ring[out->read_pos];
        out->read_pos = (out->read_pos + 1) % out->capacity;
    }
    out->count -= to_copy;
    int closed = out->closed;
    pthread_mutex_unlock(&out->lock);

    if (to_copy < samples_needed) {
        memset(dst + to_copy, 0, (samples_needed - to_copy) * sizeof(float));
    }
    inBuffer->mAudioDataByteSize = (UInt32)(samples_needed * sizeof(float));
    if (!closed) {
        AudioQueueEnqueueBuffer(inAQ, inBuffer, 0, NULL);
    }
}

uint64_t bloodscape_audio_open(double sample_rate, uint32_t channels) {
    if (sample_rate < 3000.0 || sample_rate > 384000.0 || channels == 0 || channels > 8) {
        return 0;
    }
    BloodscapeAudioOut *out = (BloodscapeAudioOut *)calloc(1, sizeof(BloodscapeAudioOut));
    if (!out) return 0;
    out->capacity = AUDIO_RING_CAPACITY;
    out->ring = (float *)calloc(out->capacity, sizeof(float));
    if (!out->ring) {
        free(out);
        return 0;
    }
    out->channels = channels;
    pthread_mutex_init(&out->lock, NULL);

    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = sample_rate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    fmt.mBitsPerChannel = 32;
    fmt.mChannelsPerFrame = channels;
    fmt.mBytesPerFrame = channels * sizeof(float);
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerPacket = fmt.mBytesPerFrame;

    OSStatus st = AudioQueueNewOutput(&fmt, audio_queue_cb, out, NULL, NULL, 0, &out->queue);
    if (st != noErr || !out->queue) {
        pthread_mutex_destroy(&out->lock);
        free(out->ring);
        free(out);
        return 0;
    }

    UInt32 buf_bytes = AUDIO_QUEUE_FRAMES * fmt.mBytesPerFrame;
    for (int i = 0; i < AUDIO_QUEUE_BUFFERS; i++) {
        st = AudioQueueAllocateBuffer(out->queue, buf_bytes, &out->buffers[i]);
        if (st != noErr) {
            AudioQueueDispose(out->queue, true);
            pthread_mutex_destroy(&out->lock);
            free(out->ring);
            free(out);
            return 0;
        }
        memset(out->buffers[i]->mAudioData, 0, buf_bytes);
        out->buffers[i]->mAudioDataByteSize = buf_bytes;
        AudioQueueEnqueueBuffer(out->queue, out->buffers[i], 0, NULL);
    }

    return (uint64_t)(uintptr_t)out;
}

uint32_t bloodscape_audio_write(uint64_t handle, const float *samples, size_t len) {
    if (!handle || !samples || len == 0) return 0;
    BloodscapeAudioOut *out = (BloodscapeAudioOut *)(uintptr_t)handle;
    pthread_mutex_lock(&out->lock);
    size_t free_space = out->capacity - out->count;
    size_t to_write = len < free_space ? len : free_space;
    for (size_t i = 0; i < to_write; i++) {
        out->ring[out->write_pos] = samples[i];
        out->write_pos = (out->write_pos + 1) % out->capacity;
    }
    out->count += to_write;
    pthread_mutex_unlock(&out->lock);
    return (uint32_t)to_write;
}

void bloodscape_audio_set_running(uint64_t handle, uint32_t running) {
    if (!handle) return;
    BloodscapeAudioOut *out = (BloodscapeAudioOut *)(uintptr_t)handle;
    pthread_mutex_lock(&out->lock);
    int was_running = out->running;
    out->running = running ? 1 : 0;
    pthread_mutex_unlock(&out->lock);
    if (running && !was_running) {
        AudioQueueStart(out->queue, NULL);
    } else if (!running && was_running) {
        AudioQueuePause(out->queue);
    }
}

void bloodscape_audio_close(uint64_t handle) {
    if (!handle) return;
    BloodscapeAudioOut *out = (BloodscapeAudioOut *)(uintptr_t)handle;
    pthread_mutex_lock(&out->lock);
    out->closed = 1;
    pthread_mutex_unlock(&out->lock);
    AudioQueueStop(out->queue, true);
    AudioQueueDispose(out->queue, true);
    pthread_mutex_destroy(&out->lock);
    free(out->ring);
    free(out);
}

// --- Optional ExtAudioFile memory decoder for MP3/AAC/M4A/AIFF ---

typedef struct {
    const uint8_t *bytes;
    size_t len;
} MemAudioSource;

static OSStatus mem_read_cb(void *inClientData, SInt64 inPosition, UInt32 requestCount, void *buffer, UInt32 *actualCount) {
    MemAudioSource *src = (MemAudioSource *)inClientData;
    if (inPosition < 0 || (size_t)inPosition >= src->len) {
        *actualCount = 0;
        return noErr;
    }
    size_t avail = src->len - (size_t)inPosition;
    size_t n = requestCount < avail ? requestCount : avail;
    memcpy(buffer, src->bytes + inPosition, n);
    *actualCount = (UInt32)n;
    return noErr;
}

static SInt64 mem_size_cb(void *inClientData) {
    MemAudioSource *src = (MemAudioSource *)inClientData;
    return (SInt64)src->len;
}

typedef struct {
    float *samples;
    size_t count;
} DecodedResult;

uint64_t bloodscape_audio_decode_open(const uint8_t *bytes, size_t len, uint32_t *out_rate, uint32_t *out_channels, uint32_t *out_frames) {
    if (!bytes || len == 0 || !out_rate || !out_channels || !out_frames) return 0;
    MemAudioSource src = { bytes, len };
    AudioFileID af = NULL;
    OSStatus st = AudioFileOpenWithCallbacks(&src, mem_read_cb, NULL, mem_size_cb, NULL, 0, &af);
    if (st != noErr || !af) return 0;

    ExtAudioFileRef ext = NULL;
    st = ExtAudioFileWrapAudioFileID(af, false, &ext);
    if (st != noErr || !ext) {
        AudioFileClose(af);
        return 0;
    }

    AudioStreamBasicDescription in_fmt;
    UInt32 prop_size = sizeof(in_fmt);
    st = ExtAudioFileGetProperty(ext, kExtAudioFileProperty_FileDataFormat, &prop_size, &in_fmt);
    if (st != noErr || in_fmt.mChannelsPerFrame == 0 || in_fmt.mChannelsPerFrame > 32 || in_fmt.mSampleRate < 3000.0) {
        ExtAudioFileDispose(ext);
        AudioFileClose(af);
        return 0;
    }

    AudioStreamBasicDescription out_fmt;
    memset(&out_fmt, 0, sizeof(out_fmt));
    out_fmt.mSampleRate = in_fmt.mSampleRate;
    out_fmt.mFormatID = kAudioFormatLinearPCM;
    out_fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    out_fmt.mBitsPerChannel = 32;
    out_fmt.mChannelsPerFrame = in_fmt.mChannelsPerFrame;
    out_fmt.mBytesPerFrame = in_fmt.mChannelsPerFrame * sizeof(float);
    out_fmt.mFramesPerPacket = 1;
    out_fmt.mBytesPerPacket = out_fmt.mBytesPerFrame;

    st = ExtAudioFileSetProperty(ext, kExtAudioFileProperty_ClientDataFormat, sizeof(out_fmt), &out_fmt);
    if (st != noErr) {
        ExtAudioFileDispose(ext);
        AudioFileClose(af);
        return 0;
    }

    const size_t max_samples = 16 * 1024 * 1024;
    size_t cap = 4096 * out_fmt.mChannelsPerFrame;
    float *buf = (float *)malloc(cap * sizeof(float));
    if (!buf) {
        ExtAudioFileDispose(ext);
        AudioFileClose(af);
        return 0;
    }
    size_t total_frames = 0;
    float chunk[4096];
    UInt32 chunk_frames = 4096 / out_fmt.mChannelsPerFrame;

    for (;;) {
        AudioBufferList abl;
        abl.mNumberBuffers = 1;
        abl.mBuffers[0].mNumberChannels = out_fmt.mChannelsPerFrame;
        abl.mBuffers[0].mDataByteSize = chunk_frames * out_fmt.mBytesPerFrame;
        abl.mBuffers[0].mData = chunk;
        UInt32 n_frames = chunk_frames;
        st = ExtAudioFileRead(ext, &n_frames, &abl);
        if (st != noErr || n_frames == 0) break;
        size_t needed = (total_frames + n_frames) * out_fmt.mChannelsPerFrame;
        if (needed > max_samples) {
            free(buf);
            ExtAudioFileDispose(ext);
            AudioFileClose(af);
            return 0;
        }
        if (needed > cap) {
            while (cap < needed) cap *= 2;
            float *nb = (float *)realloc(buf, cap * sizeof(float));
            if (!nb) {
                free(buf);
                ExtAudioFileDispose(ext);
                AudioFileClose(af);
                return 0;
            }
            buf = nb;
        }
        memcpy(buf + total_frames * out_fmt.mChannelsPerFrame, chunk, n_frames * out_fmt.mBytesPerFrame);
        total_frames += n_frames;
    }

    ExtAudioFileDispose(ext);
    AudioFileClose(af);

    if (total_frames == 0) {
        free(buf);
        return 0;
    }
    DecodedResult *res = (DecodedResult *)malloc(sizeof(DecodedResult));
    if (!res) {
        free(buf);
        return 0;
    }
    res->samples = buf;
    res->count = total_frames * out_fmt.mChannelsPerFrame;
    *out_rate = (uint32_t)out_fmt.mSampleRate;
    *out_channels = out_fmt.mChannelsPerFrame;
    *out_frames = (uint32_t)total_frames;
    return (uint64_t)(uintptr_t)res;
}

uint32_t bloodscape_audio_decode_copy(uint64_t handle, float *dst, size_t len) {
    if (!handle || !dst) return 0;
    DecodedResult *res = (DecodedResult *)(uintptr_t)handle;
    size_t n = len < res->count ? len : res->count;
    memcpy(dst, res->samples, n * sizeof(float));
    return (uint32_t)n;
}

void bloodscape_audio_decode_close(uint64_t handle) {
    if (!handle) return;
    DecodedResult *res = (DecodedResult *)(uintptr_t)handle;
    free(res->samples);
    free(res);
}
