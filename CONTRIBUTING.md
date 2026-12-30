# Contributing

Thanks for wanting to help. Bug reports, reduced test cases and pull requests
are all welcome.

## Reporting a bug

Open an issue with the version (`blood-browser --version`), whether it happened
in the window or on the command line, what you did, what you expected and what
happened. A small HTML file that
shows the problem is the most useful thing you can send. For anything
security-related, follow [SECURITY.md](SECURITY.md) instead.

## Building and testing

Build the engine and the window as in the [README](README.md#build-it).

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the code is laid
out. Before sending a change, run the smoke test against your build:

```sh
node tests/smoke/smoke.mjs out/blood-browser --js
```

For a change to the window, run its unit tests:

```sh
blood test pkg/shell
```

and the tests next to the code you changed (most directories under `tests/`
have a README that says how to run them). [docs/CONFORMANCE.md](docs/CONFORMANCE.md)
explains the public suites (web-platform-tests, test262, Playwright, Puppeteer,
Selenium).

## Pull requests

- Keep a pull request to one change, with a test when you can.
- Say what you measured if it's about speed or memory, and against which
  Chrome.
- Don't commit fetched test suites, recorded pages or build output.

By contributing you agree that your work is released under the
[MIT licence](LICENSE).
