# Security

## Reporting a problem

Please don't open a public issue for a security problem. Report it privately
through GitHub's private vulnerability reporting: on the repository page, open
**Security**, then **Report a vulnerability**. Include the version
(`blood-browser --version`), how you ran it, and a page or script that shows the
problem if you have one. We'll answer there and agree on a date before anything
is made public.

## What to expect

This covers the Bloodscape window and `blood-browser`, the engine it runs:

- **There has been no security audit.** The HTML, CSS, JavaScript, image, font
  and network code is new and hasn't been reviewed by an outside party.
- **Worker processes are not a sandbox.** Pages run in separate processes so
  that one page's crash or memory doesn't take others down. That separation is
  not a security boundary between users. Don't run pages for tenants you don't
  trust in the same service, and don't run it on a machine with secrets you
  can't afford to lose.
- **On macOS pages are locked in, elsewhere they aren't.** There Seatbelt keeps a
  page process from the user's files, other programs and the network, which it
  reaches only through a separate network process. On Linux and Windows the page
  process still has its own network connections.
- **Sites aren't kept apart inside a Profile.** Each Profile has its own network
  process and cookies. Within one, pages and frames from different sites can
  share a process, so one that breaks out of the engine could ask for another
  site's data.
- **Only cookies are encrypted on disk.** The window encrypts their values with a
  key from the macOS Keychain. History and `localStorage` are stored as they are.
- **Pages from the internet can't reach your home network.** Requests from public
  pages to `localhost` and private addresses are blocked, unless you go there
  yourself. A name that only your proxy can look up isn't checked.
- **Calls leave from the window's process.** WebRTC runs there, outside the sandbox, because page processes have no
  sockets and no devices. A site gets the camera or microphone only after you allow it. Which site it is comes from
  the network process, not from the page. If the page's process showed another site before, you are asked again, so
  that a site that breaks out of the engine can't use what you allowed a different one. As in other browsers, a page
  can make a connection to an address on your network without asking.
- **The control ports are trusted.** Anyone who can reach the CDP, WebDriver,
  HTTP or MCP port can drive the browser, read its pages and cookies, and make
  it fetch any address it can reach. Keep them on `127.0.0.1`, set a token
  (`BLOOD_BROWSER_TOKEN`), and never expose them to the internet.

Only the latest release gets fixes.
