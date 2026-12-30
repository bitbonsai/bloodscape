# Roadmap

What Bloodscape still needs, roughly in the order it matters. These are goals without dates. [What works and what doesn't](docs/SUPPORT.md) lists what's there today.

## Before you can trust it with real accounts

- **One site per process.** Pages from different sites can share a process today, including frames. A page that breaks out of the engine could ask for another site's data in the same Profile.
- **Certificates checked by macOS.** That adds revocation. HSTS belongs here too.
- **An outside security review.** The engine and its TLS code are new, and only the project has looked at them.

## Before you can download it

- **Notarized builds.** The app can be signed with a Developer ID, but it isn't notarized yet.
- **Updates.** The app has to update itself from a signed file.
- **Passkeys on real sites.** The code is in place and has unit tests. Nobody has signed in to a real site with it yet.

## Everyday browsing

- **Typing in every language.** Web pages can't show text while it's being composed, which Japanese, Chinese and Korean need.
- **VoiceOver.** The window has to pass a page's content on to screen readers.
- **Closer to Chrome.** Many pages still differ in layout or detail. The [conformance results](docs/CONFORMANCE.md) show where.
- **Heavy web apps.** JavaScript runs in an interpreter, so large apps are slower than in Chrome.
- **Calls.** WebRTC is in place with Opus and H.264. It hasn't been in a call on a real site yet, and VP8, screen sharing and more than four videos are missing.

## Agents beside you

Agents already have a browser of their own, outside the window. The next step is to give an agent a Profile inside the window, where you can watch it, share one tab with it, and stop it.

## Linux

The engine builds and runs on Linux, and the window's code compiles for it. The window itself needs drawing, media and a sandbox there.

## Help out

Reduced test cases and site reports help most. See [CONTRIBUTING.md](CONTRIBUTING.md).
