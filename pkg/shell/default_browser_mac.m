// Native macOS default-browser, kAEGetURL, window-activation, and single-instance
// Unix-socket handoff helper for Bloodscape.
//
// Minimal Objective-C is required here because Blood FFI cannot send Objective-C
// messages, instantiate an NSObject receiver for NSAppleEventManager (kAEGetURL),
// read which process sent an Apple Event and what that app is called (NSRunningApplication),
// invoke NSWorkspace's default-application APIs, or activate NSApp windows directly.
#import <AppKit/AppKit.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

enum {
    BLOODSCAPE_DEFAULT_OK = 0,
    BLOODSCAPE_DEFAULT_ALREADY = 1,
    BLOODSCAPE_DEFAULT_NOT_BUNDLED = 2,
    BLOODSCAPE_DEFAULT_FAILED = 4,
};

enum {
    BLOODSCAPE_HANDOFF_NO_PRIMARY = 0,
    BLOODSCAPE_HANDOFF_DELIVERED = 1,
    BLOODSCAPE_HANDOFF_BUSY = 2,
};

enum {
    BLOODSCAPE_HANDOFF_LISTEN_ERROR = -1,
    BLOODSCAPE_HANDOFF_LISTEN_LOCK_HELD = -2,
};

// Hard C-side bounds (Blood enforces MAX_ADDRESS = 8192 and strict http/https allowlist).
static const NSUInteger kMaxQueuedUrls = 64;
static const NSUInteger kMaxRawUrlBytes = 16384;
static const int64_t kSenderTimeoutMs = 500;
static const int64_t kReceiverTimeoutMs = 200;

// The name of the app with `pid`, or of the one in front when that isn't an app (as with `open` in a
// terminal). Never our own.
static NSString *source_app(pid_t pid) {
    NSRunningApplication *app = pid > 0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:pid] : nil;
    if (!app) app = [NSWorkspace sharedWorkspace].frontmostApplication;
    return app && app.processIdentifier != getpid() && app.localizedName ? app.localizedName : @"";
}

// Writes `name` with a final zero into `out`. One that doesn't fit is left out.
static void put_name(NSString *name, uint8_t *out, uint64_t cap) {
    if (!out || cap == 0) return;
    if (![name getCString:(char *)out maxLength:(NSUInteger)cap encoding:NSUTF8StringEncoding]) out[0] = 0;
}

@interface BloodscapeUrlHandler : NSObject
// Each has the URL and the name of the app it came from.
@property (nonatomic, strong) NSMutableArray<NSArray<NSString *> *> *queue;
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
        NSString *source = source_app([[event attributeDescriptorForKeyword:keySenderPIDAttr] int32Value]);
        @synchronized(self.queue) {
            if (self.queue.count < kMaxQueuedUrls) {
                [self.queue addObject:@[ url, source ]];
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

static void set_nosigpipe(int fd) {
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
}

static void set_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
}

static void set_nonblock(int fd, BOOL nonblock) {
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl < 0) return;
    if (nonblock) {
        fcntl(fd, F_SETFL, fl | O_NONBLOCK);
    } else {
        fcntl(fd, F_SETFL, fl & ~O_NONBLOCK);
    }
}

static void set_cloexec_nonblock(int fd) {
    set_cloexec(fd);
    set_nonblock(fd, YES);
}

static int64_t monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

static int wait_fd_until(int fd, short events, int64_t deadline_ms) {
    while (1) {
        int64_t rem = deadline_ms - monotonic_ms();
        if (rem <= 0) return 0;
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = events;
        pfd.revents = 0;
        int rc = poll(&pfd, 1, (int)rem);
        if (rc < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (rc == 0) return 0;
        return 1;
    }
}

static BOOL write_all_until(int fd, const uint8_t *data, uint64_t len, int64_t deadline_ms) {
    uint64_t off = 0;
    while (off < len) {
        if (wait_fd_until(fd, POLLOUT, deadline_ms) <= 0) return NO;
        ssize_t n = send(fd, data + off, (size_t)(len - off), 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return NO;
        }
        if (n == 0) return NO;
        off += (uint64_t)n;
    }
    return YES;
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

// Pops the next URL received via kAEGetURL into `buf` (up to `cap` bytes), and the name of the app it
// came from into `source`, with a final zero.
// Returns the UTF-8 byte length (> 0), or 0 if the queue is empty or the URL exceeds `cap`.
uint64_t bloodscape_url_handler_pop(uint8_t *buf, uint64_t cap, uint8_t *source, uint64_t source_cap) {
    @autoreleasepool {
        put_name(@"", source, source_cap);
        if (gWakeReadFd >= 0) {
            uint8_t drain[64];
            while (read(gWakeReadFd, drain, sizeof(drain)) > 0) {}
        }
        if (!gUrlHandler || !buf || cap == 0) return 0;
        NSArray<NSString *> *next = nil;
        @synchronized(gUrlHandler.queue) {
            if (gUrlHandler.queue.count > 0) {
                next = gUrlHandler.queue[0];
                [gUrlHandler.queue removeObjectAtIndex:0];
            }
        }
        if (!next) return 0;
        NSData *utf8 = [next[0] dataUsingEncoding:NSUTF8StringEncoding];
        if (!utf8 || utf8.length == 0 || utf8.length > (NSUInteger)cap) return 0;
        memcpy(buf, utf8.bytes, utf8.length);
        put_name(next[1], source, source_cap);
        return (uint64_t)utf8.length;
    }
}

// The name of the app in front into `source`, with a final zero. Empty for our own.
void bloodscape_front_app(uint8_t *source, uint64_t cap) {
    @autoreleasepool {
        put_name(source_app(0), source, cap);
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
                NSWorkspace *innerWs = [NSWorkspace sharedWorkspace];
                NSURL *afterHttps = httpsProbe ? [innerWs URLForApplicationToOpenURL:httpsProbe] : nil;
                if (!url_matches_bundle(afterHttps, bundleUrl)) {
                    [innerWs setDefaultApplicationAtURL:bundleUrl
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

typedef struct {
    int listen_fd;
    int lock_fd;
} HandoffSlot;

static pthread_mutex_t gHandoffMu = PTHREAD_MUTEX_INITIALIZER;
static HandoffSlot gHandoffSlots[16];
static BOOL gHandoffInited = NO;

static void handoff_slots_init_locked(void) {
    if (gHandoffInited) return;
    for (int i = 0; i < 16; i++) {
        gHandoffSlots[i].listen_fd = -1;
        gHandoffSlots[i].lock_fd = -1;
    }
    gHandoffInited = YES;
}

static BOOL handoff_slot_register(int listen_fd, int lock_fd) {
    pthread_mutex_lock(&gHandoffMu);
    handoff_slots_init_locked();
    BOOL ok = NO;
    for (int i = 0; i < 16; i++) {
        if (gHandoffSlots[i].listen_fd < 0) {
            gHandoffSlots[i].listen_fd = listen_fd;
            gHandoffSlots[i].lock_fd = lock_fd;
            ok = YES;
            break;
        }
    }
    pthread_mutex_unlock(&gHandoffMu);
    return ok;
}

// Removes `listen_fd` from the ownership table and returns its `lock_fd`, or -1 if unowned.
static int handoff_slot_take(int listen_fd) {
    if (listen_fd < 0) return -1;
    pthread_mutex_lock(&gHandoffMu);
    handoff_slots_init_locked();
    int lock_fd = -1;
    for (int i = 0; i < 16; i++) {
        if (gHandoffSlots[i].listen_fd == listen_fd) {
            lock_fd = gHandoffSlots[i].lock_fd;
            gHandoffSlots[i].listen_fd = -1;
            gHandoffSlots[i].lock_fd = -1;
            break;
        }
    }
    pthread_mutex_unlock(&gHandoffMu);
    return lock_fd;
}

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

static int build_lock_path(char *out, size_t out_cap, const char *sock_path) {
    size_t n = strlen(sock_path);
    if (n + 6 > out_cap) return -1;
    memcpy(out, sock_path, n);
    memcpy(out + n, ".lock", 6);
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

// Attempts to send `payload` (a validated http(s) URL or "ACTIVATE") to an already-running
// instance listening on `sock_path`.
// Returns:
//   BLOODSCAPE_HANDOFF_NO_PRIMARY (0): nobody listening (ENOENT / ECONNREFUSED)
//   BLOODSCAPE_HANDOFF_DELIVERED  (1): delivered and acked with "OK"
//   BLOODSCAPE_HANDOFF_BUSY       (2): connected to primary (or primary holds lock) but no ack in time
int32_t bloodscape_handoff_try_send(const uint8_t *sock_path, uint64_t path_len,
                                    const uint8_t *payload, uint64_t payload_len) {
    if (!payload || payload_len == 0 || payload_len > kMaxRawUrlBytes) {
        return BLOODSCAPE_HANDOFF_NO_PRIMARY;
    }
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) != 0) {
        return BLOODSCAPE_HANDOFF_NO_PRIMARY;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return BLOODSCAPE_HANDOFF_NO_PRIMARY;
    set_cloexec(fd);
    set_nosigpipe(fd);

    if (connect(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        int err = errno;
        close(fd);
        if (err == ENOENT || err == ECONNREFUSED) {
            // Check if a primary already holds the lockfile (e.g. mid-startup before listen).
            char lock_path[256];
            if (build_lock_path(lock_path, sizeof(lock_path), addr.sun_path) == 0) {
                int lfd = open(lock_path, O_RDONLY | O_CLOEXEC);
                if (lfd >= 0) {
                    if (flock(lfd, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK) {
                        close(lfd);
                        return BLOODSCAPE_HANDOFF_BUSY;
                    }
                    close(lfd);
                }
            }
            return BLOODSCAPE_HANDOFF_NO_PRIMARY;
        }
        return BLOODSCAPE_HANDOFF_BUSY;
    }

    // Connected to a live primary: from here on, never report NO_PRIMARY.
    int64_t deadline_ms = monotonic_ms() + kSenderTimeoutMs;
    uint8_t nl = '\n';
    if (!write_all_until(fd, payload, payload_len, deadline_ms) ||
        !write_all_until(fd, &nl, 1, deadline_ms)) {
        close(fd);
        return BLOODSCAPE_HANDOFF_BUSY;
    }

    // Wait until deadline for "OK" ack from the primary instance.
    char ack[8];
    size_t ack_len = 0;
    while (ack_len < 2) {
        if (wait_fd_until(fd, POLLIN, deadline_ms) <= 0) {
            close(fd);
            return BLOODSCAPE_HANDOFF_BUSY;
        }
        ssize_t n = read(fd, ack + ack_len, sizeof(ack) - ack_len);
        if (n < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return BLOODSCAPE_HANDOFF_BUSY;
        }
        if (n == 0) {
            close(fd);
            return BLOODSCAPE_HANDOFF_BUSY;
        }
        ack_len += (size_t)n;
    }
    close(fd);
    return (ack[0] == 'O' && ack[1] == 'K') ? BLOODSCAPE_HANDOFF_DELIVERED : BLOODSCAPE_HANDOFF_BUSY;
}

// Acquires an exclusive non-blocking flock on `<sock_path>.lock`, then binds and listens on a
// 0600 Unix-domain socket at `sock_path` (inside user's profile dir).
// Never unlinks an existing socket without holding the exclusive lock.
// Returns:
//   >= 0: non-blocking listening fd
//   BLOODSCAPE_HANDOFF_LISTEN_LOCK_HELD (-2): another primary already holds the exclusive lock
//   BLOODSCAPE_HANDOFF_LISTEN_ERROR     (-1): non-lock error (e.g. path too long for sun_path)
int32_t bloodscape_handoff_listen(const uint8_t *sock_path, uint64_t path_len) {
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) != 0) return BLOODSCAPE_HANDOFF_LISTEN_ERROR;

    char lock_path[256];
    if (build_lock_path(lock_path, sizeof(lock_path), addr.sun_path) != 0) {
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }

    ensure_parent_dir_0700(addr.sun_path);

    int lock_fd = open(lock_path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lock_fd < 0) return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    (void)fchmod(lock_fd, 0600);
    if (flock(lock_fd, LOCK_EX | LOCK_NB) != 0) {
        int err = errno;
        close(lock_fd);
        return (err == EWOULDBLOCK || err == EAGAIN)
            ? BLOODSCAPE_HANDOFF_LISTEN_LOCK_HELD
            : BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }

    // Holding exclusive flock: safe to remove a stale socket from a crashed prior instance.
    struct stat st;
    if (lstat(addr.sun_path, &st) == 0) {
        if (!S_ISSOCK(st.st_mode)) {
            close(lock_fd);
            return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
        }
        if (unlink(addr.sun_path) != 0) {
            close(lock_fd);
            return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
        }
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        close(lock_fd);
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }
    set_cloexec_nonblock(fd);

    if (bind(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        close(fd);
        close(lock_fd);
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }
    // Enforce owner-only 0600 permissions before accepting any connections.
    if (chmod(addr.sun_path, 0600) != 0) {
        close(fd);
        unlink(addr.sun_path);
        close(lock_fd);
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }
    if (listen(fd, 16) != 0) {
        close(fd);
        unlink(addr.sun_path);
        close(lock_fd);
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }
    if (!handoff_slot_register(fd, lock_fd)) {
        close(fd);
        unlink(addr.sun_path);
        close(lock_fd);
        return BLOODSCAPE_HANDOFF_LISTEN_ERROR;
    }
    return (int32_t)fd;
}

// Accepts one pending handoff connection on `listen_fd` (non-blocking), verifies same-UID peer,
// clears O_NONBLOCK on the accepted socket, enforces a total read deadline, and reads one
// newline-terminated payload into `buf` (up to `cap` bytes).
// Sends "OK\n" ONLY after receiving a complete newline-terminated in-bounds payload.
// Returns payload length (> 0) on success, or 0 otherwise.
uint64_t bloodscape_handoff_accept(int32_t listen_fd, uint8_t *buf, uint64_t cap) {
    if (listen_fd < 0 || !buf || cap == 0) return 0;
    int client = accept(listen_fd, NULL, NULL);
    if (client < 0) return 0;

    set_cloexec(client);
    set_nosigpipe(client);
    // macOS inherits O_NONBLOCK from listen_fd; clear it and drive reads with a total poll deadline.
    set_nonblock(client, NO);

    // Defense-in-depth alongside 0600 socket permissions: verify peer effective UID matches ours.
    uid_t peer_uid = (uid_t)-1;
    gid_t peer_gid = (gid_t)-1;
    if (getpeereid(client, &peer_uid, &peer_gid) != 0 || peer_uid != geteuid()) {
        close(client);
        return 0;
    }

    int64_t deadline_ms = monotonic_ms() + kReceiverTimeoutMs;
    uint64_t total = 0;
    BOOL oversized = NO;
    BOOL saw_newline = NO;

    while (!saw_newline && !oversized) {
        if (wait_fd_until(client, POLLIN, deadline_ms) <= 0) {
            break;
        }
        uint8_t chunk[256];
        ssize_t n = read(client, chunk, sizeof(chunk));
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (n == 0) break;
        for (ssize_t i = 0; i < n; i++) {
            if (chunk[i] == '\n') {
                saw_newline = YES;
                break;
            }
            if (total < cap) {
                buf[total++] = chunk[i];
            } else {
                oversized = YES;
                break;
            }
        }
    }

    if (!saw_newline || oversized || total == 0) {
        close(client);
        return 0;
    }

    const uint8_t ok[] = {'O', 'K', '\n'};
    // Best-effort ack: sender may have already timed out and closed the socket.
    struct pollfd pfd;
    pfd.fd = client;
    pfd.events = POLLOUT;
    pfd.revents = 0;
    if (poll(&pfd, 1, 0) > 0 && !(pfd.revents & (POLLHUP | POLLERR | POLLNVAL))) {
        (void)write_all_until(client, ok, 3, monotonic_ms() + kReceiverTimeoutMs);
    }
    close(client);
    return total;
}

// Closes the listening handoff socket, unlinks `sock_path`, and releases the exclusive flock,
// ONLY if this process owns the lock for `listen_fd`.
void bloodscape_handoff_close(int32_t listen_fd, const uint8_t *sock_path, uint64_t path_len) {
    int lock_fd = handoff_slot_take(listen_fd);
    if (lock_fd < 0) return;
    close(listen_fd);
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) == 0) {
        struct stat st;
        if (lstat(addr.sun_path, &st) == 0 && S_ISSOCK(st.st_mode)) {
            (void)unlink(addr.sun_path);
        }
    }
    close(lock_fd);
}

// Raw client helper for unit tests: connects to `sock_path`, optionally sleeps `delay_ms`,
// writes `payload` verbatim (without appending a newline), and returns 1 if "OK" is received,
// 0 otherwise.
int32_t bloodscape_handoff_raw_send(const uint8_t *sock_path, uint64_t path_len,
                                    const uint8_t *payload, uint64_t payload_len,
                                    uint32_t delay_ms) {
    struct sockaddr_un addr;
    if (fill_sockaddr_un(&addr, sock_path, path_len) != 0) return 0;

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    set_cloexec(fd);
    set_nosigpipe(fd);

    if (connect(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        close(fd);
        return 0;
    }
    if (delay_ms > 0) {
        usleep((useconds_t)delay_ms * 1000);
    }
    int64_t deadline_ms = monotonic_ms() + kSenderTimeoutMs;
    if (payload && payload_len > 0) {
        if (!write_all_until(fd, payload, payload_len, deadline_ms)) {
            close(fd);
            return 0;
        }
    }
    // Signal EOF on our write side so a missing-newline test completes promptly.
    (void)shutdown(fd, SHUT_WR);

    char ack[8];
    size_t ack_len = 0;
    while (ack_len < 2) {
        if (wait_fd_until(fd, POLLIN, deadline_ms) <= 0) {
            close(fd);
            return 0;
        }
        ssize_t n = read(fd, ack + ack_len, sizeof(ack) - ack_len);
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            close(fd);
            return 0;
        }
        ack_len += (size_t)n;
    }
    close(fd);
    return (ack[0] == 'O' && ack[1] == 'K') ? 1 : 0;
}
