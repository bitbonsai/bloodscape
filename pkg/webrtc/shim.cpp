// A flat C interface over the C++ one of libdatachannel, built into libdatachannel.dylib by build_lib.py.
// The library's own C interface can't put a packetizer and a depacketizer on one track, which every two-way call needs.
//
// Objects have numbers, given out here and never used twice. All that happens is told to one callback, on threads of
// the library. Every call returns below zero when it fails, and `bsrtc_error` says why on the same thread.
#include "rtc/rtc.hpp"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <map>
#include <mutex>

#define API extern "C" __attribute__((visibility("default")))

using std::make_shared;
using std::shared_ptr;
using std::string;

typedef void (*Callback)(int pc, int kind, int id, int64_t a, const void *data, size_t len);

// Kinds of the callback. rtc_mac.h has the same list.
enum { CANDIDATE = 1, STATE, ICE, GATHERING, SIGNALING, CHANNEL, OPEN, MESSAGE, CLOSED, FAILED, SENT, TRACK, FRAME, KEYFRAME, BITRATE };

namespace {
constexpr size_t LOW_WATER = 65536;
Callback tell = nullptr;
std::mutex lock;
std::atomic<int> last{0};
std::map<int, shared_ptr<rtc::PeerConnection>> peers;
std::map<int, shared_ptr<rtc::DataChannel>> channels;
std::map<int, int> channel_peer;
struct Media {
    int pc;
    bool video;
    shared_ptr<rtc::Track> track;
    // Codec threads send while the window negotiates: `out` and what it counts belong to whoever holds `turn`.
    std::mutex turn;
    shared_ptr<rtc::RtpPacketizationConfig> out;
};
std::map<int, shared_ptr<Media>> tracks;
thread_local string why;

template <typename T> T find(std::map<int, T> &all, int id) {
    std::lock_guard<std::mutex> hold(lock);
    auto it = all.find(id);
    if (it == all.end()) throw std::invalid_argument("It is closed");
    return it->second;
}

template <typename F> int guard(F f) {
    try {
        return f();
    } catch (const std::exception &e) {
        why = e.what();
        return -1;
    } catch (...) {
        why = "Unknown error";
        return -1;
    }
}

int copy(const string &s, char *into, size_t room) {
    if (s.size() > room) throw std::length_error("The text is too long");
    memcpy(into, s.data(), s.size());
    return int(s.size());
}

// Whether something new may still belong to connection `pc`. Under `lock`, together with putting it in the table:
// what comes in while the connection closes would be left there for good.
bool lives(int pc) { return peers.find(pc) != peers.end(); }

// `first` hears of the number before anything about the channel is told.
template <typename F> int keep(int pc, shared_ptr<rtc::DataChannel> dc, F first) {
    int id = ++last;
    {
        std::lock_guard<std::mutex> hold(lock);
        if (!lives(pc)) throw std::logic_error("The connection is closed");
        channels[id] = dc;
        channel_peer[id] = pc;
    }
    first(id);
    dc->setBufferedAmountLowThreshold(LOW_WATER);
    std::weak_ptr<rtc::DataChannel> weak = dc;
    dc->onOpen([=] { tell(pc, OPEN, id, 0, nullptr, 0); });
    dc->onClosed([=] { tell(pc, CLOSED, id, 0, nullptr, 0); });
    dc->onError([=](string e) { tell(pc, FAILED, id, 0, e.data(), e.size()); });
    dc->onBufferedAmountLow([=] { if (auto x = weak.lock()) tell(pc, SENT, id, int64_t(x->bufferedAmount()), nullptr, 0); });
    dc->onMessage([=](rtc::binary b) { tell(pc, MESSAGE, id, 1, b.data(), b.size()); },
                  [=](string s) { tell(pc, MESSAGE, id, 0, s.data(), s.size()); });
    return id;
}

int keep(int pc, shared_ptr<rtc::Track> track) {
    int id = ++last;
    auto m = make_shared<Media>();
    m->pc = pc;
    m->video = track->description().type() == "video";
    m->track = std::move(track);
    std::lock_guard<std::mutex> hold(lock);
    if (!lives(pc)) throw std::logic_error("The connection is closed");
    tracks[id] = m;
    return id;
}
} // namespace

API int bsrtc_start(Callback cb) {
    return guard([&] {
        tell = cb;
        rtc::InitLogger(rtc::LogLevel::None);
        rtc::SetThreadPoolSize(2);
        return 0;
    });
}

API int bsrtc_error(char *into, size_t room) {
    size_t n = std::min(room, why.size());
    memcpy(into, why.data(), n);
    return int(n);
}

// `servers` has a line for each address: the URL, the user name and the password, with tabs between. Of `how`, 1 is to go
// through relays only, and 2 to stay on the loopback interface: tests must not depend on a firewall or a VPN.
API int bsrtc_peer(const char *servers, size_t len, int how) {
    return guard([&] {
        rtc::Configuration c;
        c.disableAutoNegotiation = true;
        c.maxMessageSize = 262144;
        // Media can come later than data, over the same transport.
        c.forceMediaTransport = true;
        if (how & 1) c.iceTransportPolicy = rtc::TransportPolicy::Relay;
        if (how & 2) c.bindAddress = "127.0.0.1";
        string all(servers, len);
        for (size_t at = 0; at < all.size();) {
            size_t end = std::min(all.find('\n', at), all.size());
            string line = all.substr(at, end - at);
            at = end + 1;
            size_t a = line.find('\t'), b = a == string::npos ? a : line.find('\t', a + 1);
            if (b == string::npos) continue;
            rtc::IceServer s(line.substr(0, a));
            // libjuice reaches relays over UDP only.
            if (s.type == rtc::IceServer::Type::Turn && s.relayType != rtc::IceServer::RelayType::TurnUdp) continue;
            s.username = line.substr(a + 1, b - a - 1);
            s.password = line.substr(b + 1);
            c.iceServers.push_back(s);
        }
        auto pc = make_shared<rtc::PeerConnection>(c);
        int id = ++last;
        pc->onLocalCandidate([id](rtc::Candidate x) {
            string s = x.mid() + "\n" + x.candidate();
            tell(id, CANDIDATE, id, 0, s.data(), s.size());
        });
        pc->onStateChange([id](rtc::PeerConnection::State s) { tell(id, STATE, id, int(s), nullptr, 0); });
        pc->onIceStateChange([id](rtc::PeerConnection::IceState s) { tell(id, ICE, id, int(s), nullptr, 0); });
        pc->onGatheringStateChange([id](rtc::PeerConnection::GatheringState s) { tell(id, GATHERING, id, int(s), nullptr, 0); });
        pc->onSignalingStateChange([id](rtc::PeerConnection::SignalingState s) { tell(id, SIGNALING, id, int(s), nullptr, 0); });
        pc->onDataChannel([id](shared_ptr<rtc::DataChannel> dc) {
            auto r = dc->reliability();
            string s = dc->label() + "\n" + dc->protocol();
            guard([&] {
            int64_t about = int64_t(dc->id().value_or(0)) | (r.unordered ? 0 : 65536) | int64_t(dc->label().size()) << 32;
            return keep(id, dc, [&](int number) { tell(id, CHANNEL, number, about, s.data(), s.size()); });
            });
        });
        pc->onTrack([id](shared_ptr<rtc::Track> t) {
            guard([&] {
                string mid = t->mid();
                int number = keep(id, t);
                tell(id, TRACK, number, 0, mid.data(), mid.size());
                return number;
            });
        });
        std::lock_guard<std::mutex> hold(lock);
        peers[id] = pc;
        return id;
    });
}

// Ends a connection with all its channels and tracks. The sockets close at once; nothing is told any more.
API int bsrtc_peer_close(int id) {
    return guard([&] {
        auto pc = find(peers, id);
        std::map<int, shared_ptr<Media>> gone;
        std::map<int, shared_ptr<rtc::DataChannel>> quiet;
        // Waits for a callback that runs now. What that one still brought is in the tables after this, and none follows.
        pc->resetCallbacks();
        {
            std::lock_guard<std::mutex> hold(lock);
            peers.erase(id);
            for (auto &t : tracks) if (t.second->pc == id) gone.insert(t);
            for (auto &c : channel_peer) if (c.second == id) quiet[c.first] = channels[c.first];
        }
        for (auto &dc : quiet) dc.second->resetCallbacks();
        for (auto &m : gone) m.second->track->resetCallbacks();
        {
            std::lock_guard<std::mutex> hold(lock);
            for (auto &t : gone) tracks.erase(t.first);
            for (auto &c : quiet) { channels.erase(c.first); channel_peer.erase(c.first); }
        }
        for (auto &m : gone) {
            std::lock_guard<std::mutex> hold(m.second->turn);
            m.second->out = nullptr;
            m.second->track->close();
        }
        pc->close();
        return 0;
    });
}

// 0 is a new offer, 1 a new answer, 2 the local description as it is now, 3 the remote one.
API int bsrtc_describe(int id, int what, char *into, size_t room) {
    return guard([&] {
        auto pc = find(peers, id);
        if (what == 0) return copy(string(pc->createOffer()), into, room);
        if (what == 1) {
            if (pc->signalingState() != rtc::PeerConnection::SignalingState::HaveRemoteOffer) throw std::logic_error("There is no offer to answer");
            return copy(string(pc->createAnswer()), into, room);
        }
        auto d = what == 2 ? pc->localDescription() : pc->remoteDescription();
        return d ? copy(string(*d), into, room) : 0;
    });
}

API int bsrtc_local(int id, const char *type) {
    return guard([&] { find(peers, id)->setLocalDescription(rtc::Description::stringToType(type)); return 0; });
}

API int bsrtc_remote(int id, const char *sdp, size_t len, const char *type) {
    return guard([&] { find(peers, id)->setRemoteDescription(rtc::Description(string(sdp, len), string(type))); return 0; });
}

// Whether `bsrtc_remote` would take this, without changing anything.
API int bsrtc_check(int id, const char *sdp, size_t len, const char *type) {
    return guard([&] {
        using Signaling = rtc::PeerConnection::SignalingState;
        auto state = find(peers, id)->signalingState();
        rtc::Description d(string(sdp, len), string(type));
        bool offer = d.type() == rtc::Description::Type::Offer;
        if (offer ? state != Signaling::Stable && state != Signaling::HaveLocalOffer : state != Signaling::HaveLocalOffer && state != Signaling::HaveRemotePranswer)
            throw std::logic_error("Such a description doesn't fit the signaling state");
        if (!d.iceUfrag() || !d.icePwd()) throw std::invalid_argument("The description has no ICE user name or password");
        if (!d.fingerprint()) throw std::invalid_argument("The description has no fingerprint");
        for (int i = 0; i < d.mediaCount(); i++) {
            auto part = d.media(i);
            auto app = std::get_if<rtc::Description::Application *>(&part);
            if (app ? !(*app)->isRemoved() : !std::get<rtc::Description::Media *>(part)->isRemoved()) return 0;
        }
        throw std::invalid_argument("The description has no m-line that is in use");
    });
}

API int bsrtc_candidate(int id, const char *text, const char *mid) {
    return guard([&] { find(peers, id)->addRemoteCandidate(rtc::Candidate(text, mid)); return 0; });
}

API int bsrtc_wants_offer(int id) {
    return guard([&] { return find(peers, id)->negotiationNeeded() ? 1 : 0; });
}

// Below zero `life`, `tries` and `stream` mean that the page didn't say.
API int bsrtc_channel(int id, const char *label, size_t label_len, const char *protocol, size_t protocol_len, int ordered, int negotiated, int life, int tries, int stream) {
    return guard([&] {
        rtc::DataChannelInit init;
        init.reliability.unordered = !ordered;
        if (life >= 0) init.reliability.maxPacketLifeTime = std::chrono::milliseconds(life);
        if (tries >= 0) init.reliability.maxRetransmits = unsigned(tries);
        init.negotiated = negotiated != 0;
        if (stream >= 0) init.id = uint16_t(stream);
        init.protocol = string(protocol, protocol_len);
        return keep(id, find(peers, id)->createDataChannel(string(label, label_len), init), [](int) {});
    });
}

API int bsrtc_channel_send(int id, const char *data, size_t len, int binary) {
    return guard([&] {
        auto dc = find(channels, id);
        if (binary) dc->send(reinterpret_cast<const rtc::byte *>(data), len);
        else dc->send(string(data, len));
        return int(std::min<size_t>(dc->bufferedAmount(), 0x7fffffff));
    });
}

// Messages and bytes that wait in the connection's queue for data channels: the real ones, of all channels, also closed
// ones, with what opens and closes them. The library takes any number, so whoever sends has to look here first.
API int bsrtc_queued(int id, uint64_t *two) {
    return guard([&] {
        auto q = find(peers, id)->queued();
        two[0] = q.first;
        two[1] = q.second;
        return 0;
    });
}

API int bsrtc_channel_stream(int id) {
    return guard([&] { return int(find(channels, id)->id().value_or(0)); });
}

// `drop` forgets it. Without, it says goodbye and `CLOSED` comes when that is done.
API int bsrtc_channel_close(int id, int drop) {
    return guard([&] {
        auto dc = find(channels, id);
        if (drop) {
            dc->resetCallbacks();
            std::lock_guard<std::mutex> hold(lock);
            channels.erase(id);
            channel_peer.erase(id);
        }
        dc->close();
        return 0;
    });
}

API int bsrtc_track(int id, const char *media, size_t len) {
    return guard([&] {
        auto pc = find(peers, id);
        return keep(id, pc->addTrack(rtc::Description::Media(string(media, len))));
    });
}

API int bsrtc_track_describe(int id, const char *media, size_t len) {
    return guard([&] { find(tracks, id)->track->setDescription(rtc::Description::Media(string(media, len))); return 0; });
}

// What the track sends (`ssrc` 0 for nothing) and that it hears its codec: Opus or H.264.
// Of a chain the last handler sees what comes in first, and the first sees what goes out first.
API int bsrtc_track_codec(int id, uint32_t ssrc, int payload, const char *cname) {
    return guard([&] {
        auto m = find(tracks, id);
        std::lock_guard<std::mutex> hold(m->turn);
        shared_ptr<rtc::MediaHandler> chain;
        if (m->video) chain = make_shared<rtc::H264RtpDepacketizer>(rtc::NalUnit::Separator::LongStartSequence);
        else chain = make_shared<rtc::OpusRtpDepacketizer>();
        m->out = nullptr;
        if (ssrc) {
            uint32_t rate = m->video ? rtc::H264RtpPacketizer::ClockRate : rtc::OpusRtpPacketizer::DefaultClockRate;
            m->out = make_shared<rtc::RtpPacketizationConfig>(ssrc, cname, uint8_t(payload), rate);
            if (m->video) chain->addToChain(make_shared<rtc::H264RtpPacketizer>(rtc::NalUnit::Separator::Length, m->out));
            else chain->addToChain(make_shared<rtc::OpusRtpPacketizer>(m->out));
            chain->addToChain(make_shared<rtc::RtcpSrReporter>(m->out));
            chain->addToChain(make_shared<rtc::RtcpNackResponder>());
            int pc = m->pc;
            if (m->video) {
                chain->addToChain(make_shared<rtc::PliHandler>([=] { tell(pc, KEYFRAME, id, 0, nullptr, 0); }));
                chain->addToChain(make_shared<rtc::RembHandler>([=](unsigned int b) { tell(pc, BITRATE, id, b, nullptr, 0); }));
            }
        }
        chain->addToChain(make_shared<rtc::RtcpReceivingSession>());
        int pc = m->pc;
        m->track->setMediaHandler(chain);
        m->track->onFrame([=](rtc::binary data, rtc::FrameInfo info) { tell(pc, FRAME, id, info.timestamp, data.data(), data.size()); });
        return 0;
    });
}

API int bsrtc_track_send(int id, const void *data, size_t len, uint32_t timestamp) {
    return guard([&] {
        auto m = find(tracks, id);
        std::lock_guard<std::mutex> hold(m->turn);
        if (!m->out || !m->track->isOpen()) return 0;
        m->track->sendFrame(static_cast<const rtc::byte *>(data), len, rtc::FrameInfo(timestamp));
        return 1;
    });
}

API int bsrtc_track_open(int id) { return guard([&] { return find(tracks, id)->track->isOpen() ? 1 : 0; }); }
API int bsrtc_track_keyframe(int id) { return guard([&] { auto t = find(tracks, id)->track; return t->isOpen() && t->requestKeyframe() ? 1 : 0; }); }
API int bsrtc_track_bitrate(int id, uint32_t most) { return guard([&] { auto t = find(tracks, id)->track; return t->isOpen() && t->requestBitrate(most) ? 1 : 0; }); }

API int bsrtc_track_close(int id) {
    return guard([&] {
        auto m = find(tracks, id);
        m->track->resetCallbacks();
        {
            std::lock_guard<std::mutex> hold(lock);
            tracks.erase(id);
        }
        std::lock_guard<std::mutex> hold(m->turn);
        m->out = nullptr;
        m->track->close();
        return 0;
    });
}

// Bytes of data channels sent and received, round trip in ms or -1.
API int bsrtc_stats(int id, double *three) {
    return guard([&] {
        auto pc = find(peers, id);
        three[0] = double(pc->bytesSent());
        three[1] = double(pc->bytesReceived());
        auto rtt = pc->rtt();
        three[2] = rtt ? double(rtt->count()) : -1;
        return 0;
    });
}

// The chosen pair, one candidate to a line; nothing when there is none.
API int bsrtc_pair(int id, char *into, size_t room) {
    return guard([&] {
        rtc::Candidate a, b;
        if (!find(peers, id)->getSelectedCandidatePair(&a, &b)) return 0;
        return copy(a.candidate() + "\n" + b.candidate(), into, room);
    });
}
