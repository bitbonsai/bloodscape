// Reads an article aloud with the voices of macOS, for `reader_voice.blood`. One paragraph at a time: the window says which, and hears through a pipe
// when it is over, so nobody has to ask in the meantime. All of it happens on this Mac.
// Minimal Objective-C is required here because the voices are only there as AVSpeechSynthesizer, which answers to a delegate.
#import <AVFoundation/AVFoundation.h>
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

@interface BloodscapeVoice : NSObject <AVSpeechSynthesizerDelegate>
@end

static AVSpeechSynthesizer *g_synth;
static BloodscapeVoice *g_ears;
static int g_pipe[2] = { -1, -1 };
// The paragraph, its number, where in it the utterance that runs began, and the word it is at.
static NSString *g_text, *g_lang;
static AVSpeechUtterance *g_now;
static uint32_t g_id, g_done;
static NSUInteger g_from, g_word;
static float g_rate, g_volume;
// It has another speed since it was paused, so it can't just go on.
static BOOL g_stale;

@implementation BloodscapeVoice
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s willSpeakRangeOfSpeechString:(NSRange)r utterance:(AVSpeechUtterance *)u {
    (void)s;
    if (u == g_now) g_word = g_from + r.location;
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didFinishSpeechUtterance:(AVSpeechUtterance *)u {
    (void)s;
    if (u != g_now) return;
    g_now = nil;
    g_done = g_id;
    ssize_t ignored = write(g_pipe[1], "!", 1);
    (void)ignored;
}
@end

// The voice the person has for that language, and theirs for all else when there is none.
static AVSpeechSynthesisVoice *voice_for(NSString *lang) {
    if (!lang.length) return nil;
    NSString *own = AVSpeechSynthesisVoice.currentLanguageCode;
    NSString *(^base)(NSString *) = ^(NSString *l) { return [l componentsSeparatedByString:@"-"].firstObject.lowercaseString; };
    if ([base(own) isEqualToString:base(lang)] && (![lang containsString:@"-"] || [own caseInsensitiveCompare:lang] == NSOrderedSame)) return nil;
    AVSpeechSynthesisVoice *v = [AVSpeechSynthesisVoice voiceWithLanguage:lang];
    if (v) return v;
    for (AVSpeechSynthesisVoice *x in AVSpeechSynthesisVoice.speechVoices) if ([base(x.language) isEqualToString:base(lang)]) return x;
    return nil;
}

static void speak(NSUInteger from) {
    from = MIN(from, g_text.length);
    g_now = nil;
    if (g_synth.speaking || g_synth.paused) [g_synth stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:[g_text substringFromIndex:from]];
    u.voice = voice_for(g_lang);
    u.rate = g_rate;
    u.volume = g_volume;
    g_from = g_word = from;
    g_stale = NO;
    g_now = u;
    [g_synth speakUtterance:u];
}

static NSString *text_of(const uint8_t *p, uint64_t n) { return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @""; }

// Begins with `text` in place of what was. The end of the pipe that can be read once it is over, -1 when it can't be said.
int32_t bloodscape_voice_say(const uint8_t *text, uint64_t len, const uint8_t *lang, uint64_t lang_len, uint32_t number, float rate, float volume) {
    @autoreleasepool {
        if (g_pipe[0] < 0) {
            if (pipe(g_pipe) != 0) { g_pipe[0] = g_pipe[1] = -1; return -1; }
            for (int i = 0; i < 2; i++) {
                fcntl(g_pipe[i], F_SETFD, FD_CLOEXEC);
                fcntl(g_pipe[i], F_SETFL, O_NONBLOCK);
            }
        }
        if (!g_synth) {
            g_synth = [AVSpeechSynthesizer new];
            g_ears = [BloodscapeVoice new];
            g_synth.delegate = g_ears;
        }
        g_text = text_of(text, len);
        g_lang = text_of(lang, lang_len);
        g_id = number;
        g_rate = rate;
        g_volume = volume;
        speak(0);
        return g_pipe[0];
    }
}

void bloodscape_voice_hold(int32_t on) {
    @autoreleasepool {
        if (!g_now) return;
        if (on) [g_synth pauseSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        else if (g_stale) speak(g_word);
        else [g_synth continueSpeaking];
    }
}

// An utterance keeps the speed it began with, so the rest of the paragraph becomes another one, from the word it is at.
void bloodscape_voice_rate(float rate) {
    @autoreleasepool {
        if (g_rate == rate) return;
        g_rate = rate;
        if (!g_now) return;
        if (g_synth.paused) g_stale = YES;
        else speak(g_word);
    }
}

// Silent at once, and nothing of it is kept.
void bloodscape_voice_stop(void) {
    @autoreleasepool {
        g_now = nil;
        [g_synth stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        g_synth.delegate = nil;
        g_synth = nil;
        g_ears = nil;
        g_text = g_lang = nil;
    }
}

// The number of the last paragraph that was said to its end. macOS tells us on the main thread, as part of AppKit's loop. A window without a screen
// has none, and for that `fetch` lets what waits there come in.
uint32_t bloodscape_voice_done(int32_t fetch) {
    if (fetch) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
    uint8_t drain[16];
    while (g_pipe[0] >= 0 && read(g_pipe[0], drain, sizeof drain) > 0) {}
    return g_done;
}
