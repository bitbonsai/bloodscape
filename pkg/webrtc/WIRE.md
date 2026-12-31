# How a page and the window talk about calls

A page process has no sockets, no camera and no microphone. Its `RTCPeerConnection` and `MediaStreamTrack` objects
only hold state; the work is done by `pkg/webrtc` in the window's process. Both sides speak JSON over the DevTools pipe.

- The page tells the browser process `{"page":N,"ops":[OP,...]}`, as the text of an `rtc` control frame. One is about
  1 MiB at most; more goes out in several.
- The browser process alone makes the event `Page.bloodscapeRtc` for the window:
  `{"key":K,"origin":O,"alone":B,"doc":N,"text":"..."}`. The text is the page's, quoted, so that it can't change the rest.
- The window answers the page with the command `Page.bloodscapeRtc` and `{"page":N,"events":[EVENT,...]}`.

`key` is a secret that the window gives the browser process with `Browser.bloodscapeCalls` before a page opens. No page
process sees it, and an event without it is dropped: page processes write their own events, and could write this one.
`origin` is that of the tab's document if the last top document that the network process served to this page process came
from there, else "": one from before proves nothing, and with several windows in one process only the newest is known.
`alone` says that it has served top documents of no other origin. `doc` counts them; when it changes the event comes without
a text. `"over":true` in place of the text says that the page sent too much, and ends its call.

`page` is the page's own count of its top documents, from 1. A higher number ends all calls of the document before it, and
a message under an older one is dropped by either side. The DevTools session says which tab it is. None of this depends on
the screencast: a call goes on while its tab is in the background.
The window treats every op as input from a stranger. Devices open only for the origin the browser process vouches for, and
an answer that was stored counts without asking only while `alone` is true. When the stamp changes, whatever `page` says,
all that was asked for under the old one is refused, and with another `origin` the devices close.
The window passes `--webrtc` to the browser when `webrtc.library()` finds libdatachannel.dylib. Without the flag pages have none of
the interfaces, and `getUserMedia` answers as on a machine without devices.

Numbers: the page counts `pc`, `dc`, `tr` and `req` up from 1. What the window makes (`dc` and `tr` that the other side
opened) counts up from 1048576. `src` names a source of sound or pictures, a local device or a remote track; the window
gives them out and they are never used twice.

## Ops, page to window

| op | fields |
|---|---|
| `pc` | `pc`, `ice`: `[{"urls":[str],"username":str,"credential":str}]`, `relay`: bool |
| `offer`, `answer` | `pc`, `req`: `createOffer` and `createAnswer`. libdatachannel can't restart ICE, so the page refuses to ask for it |
| `local`, `remote` | `pc`, `req`, `type`: offer, answer, pranswer or rollback, `sdp`. The window makes local descriptions itself. A `local` whose `sdp` isn't "" and says something else than that, candidates aside, gets `InvalidModificationError` and changes nothing |
| `cand` | `pc`, `req`, `cand`, `mid`: `addIceCandidate`; an empty `cand` ends them |
| `close` | `pc` |
| `dc` | `pc`, `dc`, `label`, `protocol`, `ordered`: bool, `life`, `retx`, `id`: number or -1, `negotiated`: bool |
| `send` | `dc`, `bin`: bool, `data`: base64 (UTF-8 bytes for text) |
| `dcclose` | `dc` |
| `track` | `pc`, `tr`, `kind`: audio or video, `dir`: sendrecv, sendonly, recvonly or inactive, `src`: 0 for none, `stream`: the stream's id, `id`: the track's id |
| `feed` | `tr`, `src`: `replaceTrack`, 0 for none; `stream`, `id`: when `addTrack` takes a line of the other side, else absent |
| `dir` | `tr`, `dir` |
| `end` | `tr`: the transceiver stopped. Its feed and its native track go at once; the next offer says so |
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
| `dcsent` | `dc`, `buffered`: bytes still waiting. One answers each `send`; with `low` it tells that the queue has run down |
| `stopped` | `tr`: the other side gave up this m-line |
| `dcclosed` | `dc` |
| `dcerror` | `dc`, `message` |
| `ended` | `src`: the device went away or the person took the permission back |
| `size` | `src`, `w`, `h`: pictures arrive, in this size |

Remote tracks are announced before the `done` of the `remote` op that brought them, and a `mid` before the `done` of the
`local` or `remote` op that settled it. The page works out `signalingState` from `done` and doesn't use `state` for it.
A message with no ops and a higher `page` only ends the calls of the document before.

Limits, checked by the window: 16 connections, 64 tracks and 256 data channels to a page, 256 KiB to a message and to
an `sdp`, 32 ICE server addresses. A turn of the window takes at most 512 events or 1 MiB of a call, and what waits for a
page beyond 32 MiB ends the connection it came from. Events about devices and states are never dropped.
The window keeps about 1 MiB of answers that it can't pass on. Until it can, it only does what ends something (`close`,
`dcclose`, `end`, `stop`, `enable` off); the rest waits in order, 16 MiB at most. Of what a page sends, 16 MiB and
65536 messages may wait to leave over all its channels, those that open and close one included; more ends the
connection. Closing never has to wait for room.
