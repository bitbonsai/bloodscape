# Navita

**A new Navigator, for humans and agents.**

*Navita* is a poetic Latin word for "sailor". Netscape Navigator made the web feel like somewhere you could go. Navita wants to bring that back, in a browser that people and their agents can use side by side.

> **Status: day one.** There is no Navita app to download yet. This repository is a fork of [Blood Browser](https://github.com/context-dot-dev/blood-browser), a headless browser engine, and today it still builds and runs as `blood-browser`. Don't use it for real accounts, passwords or private data.

## The idea

- **For humans:** a real desktop browser with windows, tabs, history and an address bar.
- **For agents:** the same browser through a CLI, MCP and the automation tools people already use.
- **Together:** watch an agent work, take over, and hand the page back. You decide what it can see and do.
- **Independent:** its own engine, without Chromium inside.
- **Yours:** no account needed to browse.

## What exists today

Everything below comes from Blood Browser:

- HTML, CSS, layout, painting and JavaScript, written from scratch in [Blood](https://blood-lang.org)
- Screenshots, PDF, Markdown and structured extraction
- Playwright, Puppeteer, Selenium and MCP support

## What's missing

- A desktop window, tabs and everything around them
- An operating system sandbox and an outside security audit
- Audio, video and calls
- Pages that look the same as they do in Chrome, more of the time
- Speed on heavy web apps, since JavaScript runs in an interpreter

[What works and what doesn't](docs/SUPPORT.md) and the [conformance results](docs/CONFORMANCE.md) have the details for the engine.

## Where it's going

1. **See a page.** A native window that shows one live page, with mouse, keyboard and scrolling.
2. **Browse.** Tabs, history, an address bar, downloads and saved sessions.
3. **Share the wheel.** A person and an agent in one window, with clear permissions and handover.
4. **Make it safe.** Sandboxed page processes and a security review, before anyone is asked to log in to anything.
5. **Make it everyday.** Media, accessibility, text input for every language, and steady compatibility work.

These are goals, not dates.

### JavaScript engine experiment

We're looking at [Boomkat](https://github.com/ricardobeat/boomkat), a small JavaScript engine by Ricardo Tomasi, as an optional engine for Navita. **It isn't included here.** Boomkat uses the Business Source License 1.1, not MIT, so its license has to be settled as well as the engineering.

## Build it

Building needs about 20 GB of memory. This produces the upstream `blood-browser` program:

```sh
git clone https://github.com/bitbonsai/navita.git
cd navita
./install.sh doctor
./install.sh build
```

The [upstream README](docs/UPSTREAM-README.md) explains how to use it. Its install commands download Blood Browser releases, not Navita.

## Credits

Navita exists because [Context.dev](https://context.dev) and the Blood Browser contributors released their engine under the MIT License. Navita is an independent project. It is not affiliated with or endorsed by Context.dev, Netscape or Mozilla.

## License

[MIT](LICENSE). Third-party files keep [their own terms](THIRD-PARTY.md).
