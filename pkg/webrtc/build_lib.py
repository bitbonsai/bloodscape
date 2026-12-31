#!/usr/bin/env python3
"""Builds out/libdatachannel.dylib, the WebRTC transport that the window loads when a page starts a call.

    python3 pkg/webrtc/build_lib.py [--out DIR]

The sources are fetched with git into third_party/checkouts and pinned by commit. Everything that isn't part of macOS
(libjuice, usrsctp, libSRTP, Mbed TLS) is linked in statically, so the result depends on system libraries only. It
exports the calls of shim.cpp and nothing else.
CMake is taken from PATH, or run through `uvx` when there is none. Nothing gets installed.
"""
import argparse
import os
import pathlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CHECKOUTS = ROOT / "third_party/checkouts"
WORK = ROOT / "target/webrtc"
SOURCES = {
    "libdatachannel": ("https://github.com/paullouisageneau/libdatachannel", "v0.25.0", "af4d275e6a61ba3da7ed83dec8d2edb63f51a2bc"),
    "mbedtls": ("https://github.com/Mbed-TLS/mbedtls", "v3.6.5", "e185d7fd85499c8ce5ca2a54f5cf8fe7dbe3f8df"),
}
# The only changes to the sources. The first two are for data that is added to a call that had none.
# - The library starts SCTP at the other side's offer, finds no answer of ours to go by, and ends the connection. It has to
#   wait for the answer.
# - What the other side sent before that is replayed as soon as we listen, and waits there for our own first packet, which
#   is only sent after that, by the same thread: that thread, the window's, would stand still forever. We send first. What
#   comes in between is kept for us.
# - Its queue for data channels has no limit and can't be looked at. `queued` tells how many messages wait in it, and their
#   bytes. It counts all kinds of them: what opens and closes channels takes room too.
# - usrsctp below it says that it is full only by bytes and by chunks that are ready to go. Messages that aren't chunks yet
#   are forgotten there, though its own blocking calls count them, so it took a million short ones. Now they count, and the
#   queue above, which has our limit, gets the rest.
PATCHES = {
    "deps/usrsctp/usrsctplib/netinet/sctp_output.c": [
        ("""		if ((SCTP_SB_LIMIT_SND(so) < (amount + inqueue_bytes + asoc->sb_send_resv)) ||
		    (asoc->chunks_on_out_queue >= SCTP_BASE_SYSCTL(sctp_max_chunks_on_queue))) {""", """		if ((SCTP_SB_LIMIT_SND(so) < (amount + inqueue_bytes + asoc->sb_send_resv)) ||
		    ((asoc->chunks_on_out_queue + asoc->stream_queue_cnt) >= SCTP_BASE_SYSCTL(sctp_max_chunks_on_queue))) {"""),
    ],
    "include/rtc/peerconnection.hpp": [
        ("""	size_t bytesSent();
""", """	size_t bytesSent();
	std::pair<size_t, size_t> queued();
"""),
    ],
    "src/peerconnection.cpp": [
        ("""size_t PeerConnection::bytesSent() {""", """std::pair<size_t, size_t> PeerConnection::queued() {
	auto sctpTransport = impl()->getSctpTransport();
	return sctpTransport ? sctpTransport->queued() : std::make_pair(size_t(0), size_t(0));
}

size_t PeerConnection::bytesSent() {"""),
    ],
    "src/impl/sctptransport.hpp": [
        ("""	size_t bytesSent();
""", """	size_t bytesSent();
	std::pair<size_t, size_t> queued() const { return {mSendQueue.size(), mSendQueue.amount()}; }
"""),
    ],
    "src/impl/sctptransport.cpp": [
        ("""mSendQueue(0, message_size_func),""", """mSendQueue(0, [](const message_ptr &m) { return m->size(); }),"""),
        ("""	registerIncoming();
	connect();
}""", """	connect();
	registerIncoming();
}"""),
    ],
    "src/impl/peerconnection.cpp": [
        ("""		if (!sctpTransport && dtlsTransport &&
		    dtlsTransport->state() == Transport::State::Connected)
			initSctpTransport();
	} else {""", """		auto ours = localDescription();
		if (!sctpTransport && dtlsTransport && ours && ours->hasApplication() &&
		    dtlsTransport->state() == Transport::State::Connected)
			initSctpTransport();
	} else {"""),
        ("""	mProcessor.enqueue(&PeerConnection::trigger<Description>, shared_from_this(),
	                   &localDescriptionCallback, std::move(description));
}""", """	if (description.type() != Description::Type::Offer && description.hasApplication()) {
		auto theirs = remoteDescription();
		auto dtlsTransport = std::atomic_load(&mDtlsTransport);
		if (theirs && theirs->hasApplication() && !std::atomic_load(&mSctpTransport) && dtlsTransport &&
		    dtlsTransport->state() == Transport::State::Connected)
			initSctpTransport();
	}

	mProcessor.enqueue(&PeerConnection::trigger<Description>, shared_from_this(),
	                   &localDescriptionCallback, std::move(description));
}"""),
    ],
}
# Mbed TLS leaves both out by default: DTLS-SRTP carries the media keys, and calls use several threads.
MBEDTLS_CONFIG = """#define MBEDTLS_SSL_DTLS_SRTP
#define MBEDTLS_THREADING_C
#define MBEDTLS_THREADING_PTHREAD
"""


def run(*args, cwd=None):
    subprocess.run([str(a) for a in args], cwd=cwd, check=True)


def fetch(name):
    url, tag, commit = SOURCES[name]
    where = CHECKOUTS / name
    if not where.exists():
        CHECKOUTS.mkdir(parents=True, exist_ok=True)
        run("git", "clone", "--quiet", "--depth", "1", "--branch", tag, "--recurse-submodules", "--shallow-submodules", url, where)
    head = subprocess.run(["git", "-C", str(where), "rev-parse", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()
    if head != commit:
        sys.exit(f"{where} is at {head}, not at the pinned {commit}")
    print(name, head)
    return where


def patch(where):
    for name, changes in PATCHES.items():
        path = where / name
        text = path.read_text()
        for old, new in changes:
            if new in text:
                continue
            if text.count(old) != 1:
                sys.exit(f"{path} isn't what the patch was made for")
            text = text.replace(old, new)
        if text != path.read_text():
            path.write_text(text)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=pathlib.Path, default=ROOT / "out")
    out = ap.parse_args().out.resolve()
    if sys.platform != "darwin":
        sys.exit("WebRTC is for the macOS window only")
    cmake = [shutil.which("cmake")] if shutil.which("cmake") else ["uvx", "--from", "cmake", "cmake"]
    jobs = str(max(1, (os.cpu_count() or 4) // 2))
    rtc, tls = fetch("libdatachannel"), fetch("mbedtls")
    patch(rtc)
    WORK.mkdir(parents=True, exist_ok=True)
    config = WORK / "mbedtls_user_config.h"
    config.write_text(MBEDTLS_CONFIG)
    prefix = WORK / "prefix"
    common = ["-DCMAKE_BUILD_TYPE=MinSizeRel", "-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"]
    run(*cmake, "-S", tls, "-B", WORK / "mbedtls", *common, f"-DCMAKE_INSTALL_PREFIX={prefix}", "-DENABLE_PROGRAMS=OFF", "-DENABLE_TESTING=OFF",
        f"-DMBEDTLS_USER_CONFIG_FILE={config}")
    run(*cmake, "--build", WORK / "mbedtls", "--target", "install", "-j", jobs)
    run(*cmake, "-S", rtc, "-B", WORK / "libdatachannel", *common, f"-DCMAKE_PREFIX_PATH={prefix}", "-DUSE_MBEDTLS=ON", "-DNO_WEBSOCKET=ON",
        "-DNO_EXAMPLES=ON", "-DNO_TESTS=ON", "-DBUILD_SHARED_LIBS=OFF", f"-DCMAKE_C_FLAGS=-DMBEDTLS_USER_CONFIG_FILE='\"{config}\"'",
        f"-DCMAKE_CXX_FLAGS=-DMBEDTLS_USER_CONFIG_FILE='\"{config}\"'")
    run(*cmake, "--build", WORK / "libdatachannel", "--target", "datachannel-static", "-j", jobs)
    parts = sorted((WORK / "libdatachannel").rglob("*.a")) + [prefix / "lib" / f"lib{n}.a" for n in ("mbedtls", "mbedx509", "mbedcrypto")]
    out.mkdir(parents=True, exist_ok=True)
    lib = out / "libdatachannel.dylib"
    run("xcrun", "clang++", "-std=c++17", "-Os", "-fvisibility=hidden", "-mmacosx-version-min=13.0", "-Wall", "-Wextra", "-Wno-unused-parameter",
        "-DRTC_STATIC", "-DRTC_ENABLE_MEDIA=1", "-DRTC_ENABLE_WEBSOCKET=0", f"-I{rtc / 'include'}", "-dynamiclib", "-Wl,-dead_strip",
        "-Wl,-exported_symbol,_bsrtc_*", "-install_name", "@loader_path/libdatachannel.dylib", HERE / "shim.cpp", *parts, "-o", lib)
    run("strip", "-x", lib)
    run("codesign", "--force", "--sign", "-", lib)
    texts = [rtc / "LICENSE", *(rtc / "deps" / d / f for d, f in (("libjuice", "LICENSE"), ("usrsctp", "LICENSE.md"), ("libsrtp", "LICENSE"), ("plog", "LICENSE"))), tls / "LICENSE"]
    (out / "libdatachannel-licenses.txt").write_text("\n\n".join(f"==== {t.parent.name} ====\n\n{t.read_text()}" for t in texts))
    needs = subprocess.run(["otool", "-L", str(lib)], check=True, capture_output=True, text=True).stdout.splitlines()[2:]
    if any(not n.strip().startswith(("/usr/lib/", "/System/")) for n in needs):
        sys.exit("it needs more than the system has:\n" + "\n".join(needs))
    print(f"{lib}: {lib.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
