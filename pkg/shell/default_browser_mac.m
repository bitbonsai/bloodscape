// Native macOS default-browser, kAEGetURL, window-activation, and single-instance
// Unix-socket handoff helper for Bloodscape.
//
// Minimal Objective-C is required here because Blood FFI cannot send Objective-C
// messages, instantiate an NSObject receiver for NSAppleEventManager (kAEGetURL),
// invoke NSWorkspace's default-application APIs, or activate NSApp windows directly.
#import <AppKit/AppKit.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

enum {
    BLOODSCAPE_DEFAULT_OK = 0,
    BLOODSCAPE_DEFAULT_ALREADY = 1,
    BLOODSCAPE_DEFAULT_NOT_BUNDLED = 2,
    BLOODSCAPE_DEFAULT_FAILED = 4,
};

// Hard C-side bounds (Blood enforces MAX_ADDRESS = 8192 and strict http/https allowlist).
static const NSUInteger kMaxQueuedUrls = 64;
static const NSUInteger kMaxRawUrlBytes = 16384;

@interface BloodscapeUrlHandler : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *queue;
@property (nonatomic, assign) int wakeWriteFd;
- (void)handleGetURLEvent:(NSAppleEventDescriptor *)event
           withReplyEvent:(NSAppleEventDescriptor *)replyEvent;
@end

@implementation BloodscapeUrlHandler
- (instancetype)initWithWakeFd:(int)wakeWriteFd {
    self = [super init];
    if (self) {
        _queue = [[NSMutableArray alloc] init];
        _wakeWriteFd = wakeWriteFd;
    }
    return self;
}

- (void)handleGetURLEvent:(NSAppleEventDescriptor *)event
           withReplyEvent:(NSAppleEventDescriptor *)replyEvent {
    (void)replyEvent;
    @autoreleasepool {
        NSString *url = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
        if (!url || url.length == 0) return;
        NSUInteger utf8Len = [url lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (utf8Len == 0 || utf8Len > kMaxRawUrlBytes) return;
        @synchronized(self.queue) {
            if (self.queue.count < kMaxQueuedUrls) {
                [self.queue addObject:url];
            }
        }
        if (self.wakeWriteFd >= 0) {
            uint8_t b = 1;
            ssize_t ignored = write(self.wakeWriteFd, &b, 1);
            (void)ignored;
        }
    }
}
@end

static BloodscapeUrlHandler *gUrlHandler = nil;
static int gWakeReadFd = -1;
static int gWakeWriteFd = -1;

static void set_cloexec_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
}

// Installs the macOS kAEGetURL Apple Event handler (idempotent) and returns the
// non-blocking read end of a wake pipe (>= 0) for the UI event loop, or -1 on error.
int32_t bloodscape_url_handler_install(void) {
    @autoreleasepool {
        if (gUrlHandler != nil) {
            return (int32_t)gWakeReadFd;
        }
        int fds[2] = {-1, -1};
        if (pipe(fds) != 0) {
            return -1;
        }
        set_cloexec_nonblock(fds[0]);
        set_cloexec_nonblock(fds[1]);
        gWakeReadFd = fds[0];
        gWakeWriteFd = fds[1];
        gUrlHandler = [[BloodscapeUrlHandler alloc] initWithWakeFd:gWakeWriteFd];
        [[NSAppleEventManager sharedAppleEventManager]
            setEventHandler:gUrlHandler
                andSelector:@selector(handleGetURLEvent:withReplyEvent:)
              forEventClass:kInternetEventClass
                 andEventID:kAEGetURL];
        return (int32_t)gWakeReadFd;
    }
}

// Pops the next URL received via kAEGetURL into `buf` (up to `cap` bytes).
// Returns the UTF-8 byte length (> 0), or 0 if the queue is empty or the URL exceeds `cap`.
uint64_t bloodscape_url_handler_pop(uint8_t *buf, uint64_t cap) {
    @autoreleasepool {
        if (gWakeReadFd >= 0) {
            uint8_t drain[64];
            while (read(gWakeReadFd, drain, sizeof(drain)) > 0) {}
        }
        if (!gUrlHandler || !buf || cap == 0) return 0;
        NSString *next = nil;
        @synchronized(gUrlHandler.queue) {
            if (gUrlHandler.queue.count > 0) {
                next = gUrlHandler.queue[0];
                [gUrlHandler.queue removeObjectAtIndex:0];
            }
        }
        if (!next) return 0;
        NSData *utf8 = [next dataUsingEncoding:NSUTF8StringEncoding];
        if (!utf8 || utf8.length == 0 || utf8.length > (NSUInteger)cap) return 0;
        memcpy(buf, utf8.bytes, utf8.length);
        return (uint64_t)utf8.length;
    }
}

// Brings the running Bloodscape window to the front cleanly.
void bloodscape_activate_window(void) {
    @autoreleasepool {
        if (!NSApp) return;
        [NSApp activateIgnoringOtherApps:YES];
        NSWindow *win = [NSApp keyWindow];
        if (!win) win = [NSApp mainWindow];
        if (!win && [NSApp windows].count > 0) win = [NSApp windows][0];
        if (win) {
            if ([win isMiniaturized]) [win deminiaturize:nil];
            [win makeKeyAndOrderFront:nil];
        }
    }
}

static BOOL url_matches_bundle(NSURL *handlerUrl, NSURL *bundleUrl) {
    if (!handlerUrl || !bundleUrl) return NO;
    return [handlerUrl.URLByStandardizingPath isEqual:bundleUrl.URLByStandardizingPath];
}

// Requests macOS to register Bloodscape.app as the default handler for http and https.
// Returns BLOODSCAPE_DEFAULT_* status code.
int32_t bloodscape_set_default_browser(void) {
    @autoreleasepool {
        NSBundle *bundle = [NSBundle mainBundle];
        NSURL *bundleUrl = bundle ? bundle.bundleURL : nil;
        NSString *bundleId = bundle ? bundle.bundleIdentifier : nil;
        if (!bundleUrl || !bundleId || bundleId.length == 0 ||
            ![bundleUrl.pathExtension.lowercaseString isEqualToString:@"app"]) {
            return BLOODSCAPE_DEFAULT_NOT_BUNDLED;
        }

        NSWorkspace *ws = [NSWorkspace sharedWorkspace];
        NSURL *httpProbe = [NSURL URLWithString:@"http://example.com"];
        NSURL *httpsProbe = [NSURL URLWithString:@"https://example.com"];
        NSURL *curHttp = httpProbe ? [ws URLForApplicationToOpenURL:httpProbe] : nil;
        NSURL *curHttps = httpsProbe ? [ws URLForApplicationToOpenURL:httpsProbe] : nil;
        if (url_matches_bundle(curHttp, bundleUrl) && url_matches_bundle(curHttps, bundleUrl)) {
            return BLOODSCAPE_DEFAULT_ALREADY;
        }

        if (@available(macOS 12.0, *)) {
            [ws setDefaultApplicationAtURL:bundleUrl
                      toOpenURLsWithScheme:@"http"
                         completionHandler:^(NSError * _Nullable err) {
                if (err != nil) return;
                NSURL *afterHttps = httpsProbe ? [ws URLForApplicationToOpenURL:httpsProbe] : nil;
                if (!url_matches_bundle(afterHttps, bundleUrl)) {
                    [ws setDefaultApplicationAtURL:bundleUrl
                              toOpenURLsWithScheme:@"https"
                                 completionHandler:^(NSError * _Nullable _e) { (void)_e; }];
                }
            }];
            return BLOODSCAPE_DEFAULT_OK;
        }
        return BLOODSCAPE_DEFAULT_FAILED;
    }
}

// ---- Single-instance local Unix-domain socket handoff (strictly under user profile dir, 0600)

static int fill_sockaddr_un(struct sockaddr_un *addr, const uint8_t *path, uint64_t path_len) {
    if (!addr || !path || path_len == 0 || path_len >= sizeof(addr->sun_path)) return -1;
    for (uint64_t i = 0; i < path_len; i++) {
        if (path[i] == 0) return -1;
    }
    memset(addr, 0, sizeof(*addr));
    addr->sun_family = AF_UNIX;
    memcpy(addr->sun_path, path, (size_t)path_len);
    addr->sun_path[path_len] = '\0';
    return 0;
}

static void ensure_parent_dir_0700(const char *sock_path) {
    const char *slash = strrchr(sock_path, '/');
    if (!slash || slash == sock_path) return;
    size_t dir_len = (size_t)(slash - sock_path);
    if (dir_len >= 1024) return;
    char dir[1024];
    memcpy(dir, sock_path, dir_len);
    dir[dir_len] = '\0';
    struct stat st;
    if (stat(dir, &st) != 0) {
        (void)mkdir(dir, 0700);
    }
}

// Attempts to send `url` to an already-running instance listening on `sock_path`.
// Returns 1 if handed off cleanly, 0 if no instance is listening or handoff failed.
int32_t bloodscape_handoff_try_send(const uint8_t *sock_path, uint64_t path_len,
                                    const uint8_t *url, uint64_t url_len) {
    if (!url || url_len == 0 || url_len > kMaxRawUrlBytes) return 0;
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) != 0) return 0;

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) fcntl(fd, F_SETFD, flags | FD_CLOEXEC);

    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 500000;
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    if (connect(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        close(fd);
        return 0;
    }

    uint64_t off = 0;
    while (off < url_len) {
        ssize_t n = write(fd, url + off, (size_t)(url_len - off));
        if (n < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return 0;
        }
        off += (uint64_t)n;
    }
    uint8_t nl = '\n';
    while (write(fd, &nl, 1) < 0) {
        if (errno != EINTR) {
            close(fd);
            return 0;
        }
    }

    // Wait briefly for "OK\n" ack from the primary instance.
    char ack[8];
    ssize_t got = read(fd, ack, sizeof(ack));
    close(fd);
    return (got >= 2 && ack[0] == 'O' && ack[1] == 'K') ? 1 : 0;
}

// Binds and listens on a 0600 Unix-domain socket at `sock_path` (inside user's profile dir).
// Returns non-blocking listening fd (>= 0), or -1 on error.
int32_t bloodscape_handoff_listen(const uint8_t *sock_path, uint64_t path_len) {
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) != 0) return -1;

    ensure_parent_dir_0700(addr.sun_path);

    // Only remove a pre-existing stale socket entry (never unlink regular files or symlinks).
    struct stat st;
    if (lstat(addr.sun_path, &st) == 0) {
        if (!S_ISSOCK(st.st_mode)) return -1;
        if (unlink(addr.sun_path) != 0) return -1;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    set_cloexec_nonblock(fd);

    if (bind(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    // Enforce owner-only 0600 permissions before accepting any connections.
    if (chmod(addr.sun_path, 0600) != 0) {
        close(fd);
        unlink(addr.sun_path);
        return -1;
    }
    if (listen(fd, 16) != 0) {
        close(fd);
        unlink(addr.sun_path);
        return -1;
    }
    return (int32_t)fd;
}

// Accepts one pending handoff connection on `listen_fd` (non-blocking), verifies same-UID peer,
// reads one newline-delimited URL into `buf` (up to `cap` bytes), sends "OK\n", and returns length.
// Returns 0 if no connection is pending, peer UID mismatches, or payload is empty/oversized.
uint64_t bloodscape_handoff_accept(int32_t listen_fd, uint8_t *buf, uint64_t cap) {
    if (listen_fd < 0 || !buf || cap == 0) return 0;
    int client = accept(listen_fd, NULL, NULL);
    if (client < 0) return 0;

    int flags = fcntl(client, F_GETFD, 0);
    if (flags >= 0) fcntl(client, F_SETFD, flags | FD_CLOEXEC);

    // Defense-in-depth alongside 0600 socket permissions: verify peer effective UID matches ours.
    uid_t peer_uid = (uid_t)-1;
    gid_t peer_gid = (gid_t)-1;
    if (getpeereid(client, &peer_uid, &peer_gid) != 0 || peer_uid != geteuid()) {
        close(client);
        return 0;
    }

    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 200000;
    (void)setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    (void)setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    uint64_t total = 0;
    BOOL oversized = NO;
    BOOL done = NO;
    while (!done) {
        uint8_t chunk[256];
        ssize_t n = read(client, chunk, sizeof(chunk));
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (n == 0) break;
        for (ssize_t i = 0; i < n; i++) {
            if (chunk[i] == '\n') {
                done = YES;
                break;
            }
            if (total < cap) {
                buf[total++] = chunk[i];
            } else {
                oversized = YES;
                done = YES;
                break;
            }
        }
    }

    const char ok[] = "OK\n";
    ssize_t ignored = write(client, ok, 3);
    (void)ignored;
    close(client);

    if (oversized || total == 0) return 0;
    return total;
}

// Closes the listening handoff socket and unlinks `sock_path` (only if it is still a socket).
void bloodscape_handoff_close(int32_t listen_fd, const uint8_t *sock_path, uint64_t path_len) {
    if (listen_fd >= 0) close(listen_fd);
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) == 0) {
        struct stat st;
        if (lstat(addr.sun_path, &st) == 0 && S_ISSOCK(st.st_mode)) {
            (void)unlink(addr.sun_path);
        }
    }
}
