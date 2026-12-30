# How a page and the window talk about calls

A page process has no sockets, no camera and no microphone. Its `RTCPeerConnection` and `MediaStreamTrack` objects
only hold state; the work is done by `pkg/webrtc` in the window's process. Both sides speak JSON over the DevTools pipe.

- The page sends the event `Page.bloodscapeRtc` with `{"page":N,"ops":[OP,...]}`.
- The window sends the command `Page.bloodscapeRtc` with `{"page":N,"events":[EVENT,...]}`.

`page` counts the top documents of the page process up from 1. A higher number ends all calls of the document before it,
and a message under an older one is dropped by either side. The DevTools session says which tab it is. None of this
depends on the screencast: a call goes on while its tab is in the background.
The window treats every op as input from a stranger, and takes the origin from its own address bar, never from an op.
The window passes `--webrtc` to the browser when `webrtc.library()` finds libdatachannel.dylib. Without the flag pages have none of
the interfaces, and `getUserMedia` answers as on a machine without devices.

Numbers: the page counts `pc`, `dc`, `tr` and `req` up from 1. What the window makes (`dc` and `tr` that the other side
opened) counts up from 1048576. `src` names a source of sound or pictures, a local device or a remote track; the window
gives them out and they are never used twice.

## Ops, page to window

| op | fields |
|---|---|
| `pc` | `pc`, `ice`: `[{"urls":[str],"username":str,"credential":str}]`, `relay`: bool |
| `offer`, `answer` | `pc`, `req`: `createOffer` and `createAnswer`. `offer` may carry `restart`: true, which the window ignores: libdatachannel can't restart ICE |
| `local`, `remote` | `pc`, `req`, `type`: offer, answer, pranswer or rollback, `sdp`. For `local` the window makes the description itself and doesn't read `sdp` |
| `cand` | `pc`, `req`, `cand`, `mid`: `addIceCandidate`; an empty `cand` ends them |
| `close` | `pc` |
| `dc` | `pc`, `dc`, `label`, `protocol`, `ordered`: bool, `life`, `retx`, `id`: number or -1, `negotiated`: bool |
| `send` | `dc`, `bin`: bool, `data`: base64 (UTF-8 bytes for text) |
| `dcclose` | `dc` |
| `track` | `pc`, `tr`, `kind`: audio or video, `dir`: sendrecv, sendonly, recvonly or inactive, `src`: 0 for none, `stream`: the stream's id, `id`: the track's id |
| `feed` | `tr`, `src`: `replaceTrack`, 0 for none |
| `dir` | `tr`, `dir` |
| `stats` | `pc`, `req` |
| `media` | `req`, `audio`, `video`: bool, `w`, `h`, `fps`: number or 0, `mic`, `cam`: device id or "" |
| `devices` | `req` |
| `enable` | `src`, `on`: bool |
| `stop` | `src`: the last track of a local source ended, the device goes off |
| `view` | `slot`, `src`: show the pictures of `src` in this texture slot; `src` 0 frees the slot |
| `hear` | `src`, `volume`: 0 to 1, what the media elements of the page play of it |

## Events, window to page

| ev | fields |
|---|---|
| `done` | `req`, `ok`: true, and by op: `type` and `sdp` (`offer`, `answer`, `local`, `remote`), `tracks`: `[{"src","kind","label","device"}]` (`media`), `devices`: `[{"kind","device","label","group"}]` (`devices`), `stats`: `[{...}]` (`stats`) |
| `done` | `req`, `ok`: false, `error`: a `DOMException` name, `message` |
| `cand` | `pc`, `cand`, `mid`, `sdp`: the local description now; an empty `cand` when gathering is over |
| `state` | `pc`, `what`: connection, ice, gathering or signaling, `value`: the standard's word |
| `need` | `pc`: `negotiationneeded` |
| `track` | `pc`, `tr`, `mid`, `kind`, `src`, `dir`, `streams`: `[str]`, `id`: from `a=msid` |
| `mid` | `tr`, `mid`: a transceiver got its `mid` |
| `dc` | `pc`, `dc`, `label`, `protocol`, `id`, `ordered`: the other side opened one |
| `dcopen` | `dc`, `id` |
| `dcmsg` | `dc`, `bin`: bool, `data`: base64 |
| `dcsent` | `dc`, `buffered`: bytes still waiting |
| `dcclosed` | `dc` |
| `dcerror` | `dc`, `message` |
| `ended` | `src`: the device went away or the person took the permission back |
| `size` | `src`, `w`, `h`: pictures arrive, in this size |

Remote tracks are announced before the `done` of the `remote` op that brought them, and a `mid` before the `done` of the
`local` or `remote` op that settled it. The page works out `signalingState` from `done` and doesn't use `state` for it.
A message with no ops and a higher `page` only ends the calls of the document before.

Limits, checked by the window: 16 connections, 64 tracks and 256 data channels to a page, 256 KiB to a message and to
an `sdp`, 32 ICE server addresses.
