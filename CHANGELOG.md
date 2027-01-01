# Changelog

All notable changes to Blood Browser are documented in this file.

## Unreleased

### Changed

- WebGL framebuffers are drawn by the GPU in the macOS window and with `--gpu`. Bloom, blur, shadows and other effects of
  three.js pages no longer run on the CPU.
- WebGL canvases with a `mask-image`, or inside an element with one, are drawn by the GPU in the macOS window, also together
  with `mix-blend-mode`.
- Pages with web components and many style sheets restyle less. A change in a shadow tree stays inside its host, names
  that selectors look for are looked up around the change, and a new style sheet no longer has all others indexed again.
- Pages that draw with WebGL load faster. After a long task the network goes before the next animation frame until `load`, large
  draws of a page in the browser use several cores, also into float textures, and so do points.
- A WebGL canvas may use 256 MB for its buffers and textures, twice as much as before. Full-screen effects on a Retina
  screen no longer go black on every second frame.
- Methods that only compute with properties, such as those of vector libraries, run without a call frame. That includes
  methods that assign numbers to properties or outer variables and call `Math`.
- Made loops over typed arrays faster, and calls of inherited methods named `length`.
- Pages load faster on macOS: certificates are read once and ahead of time, and pages of one profile pass on
  idle connections and DNS answers. Requests of a public page use the connection its document opened.
- Reduced script memory use by allocating property-key and top-level name
  caches only when needed. Module key tables remain available during linking.
- Made reading and iterating `classList` faster by reusing the element's class tokens.
- Updated the website header and Context.dev links, including a GitHub link and
  a link-preview image.
- Sped up `querySelectorAll('#id')` when an ID is unique or missing.
- Moved the install and `npx` commands earlier in the website command-line
  sample.
- Made `Array.prototype.copyWithin` faster on ordinary arrays, including ones with holes.
- Added Databuddy visit counting to the published site.
- Reduced memory use when `TypedArray.set` copies between views of the same type and buffer.
- Improved the pull request template's proof prompt.
- Sped up `indexOf`, `lastIndexOf` and `includes` on byte arrays.
- Made depth-tested WebGL draws faster: large triangles are shaded in parallel and
  hidden samples are not shaded, so more of a scene fits the unchanged draw limits.

### Added

- WebRTC in the macOS window: `RTCPeerConnection`, data channels, and `getUserMedia` with a question for each site
  and a mark while the camera or microphone is on. Opus and H.264 only.
- WebGL canvases in the macOS window are drawn by its GPU, with smooth edges, at up to 120 frames a second.
  That includes cube, 3D, array, float, integer and depth textures, triangle fans and line loops.
- `--gpu` for page commands on macOS draws the WebGL canvases of screenshots and PDFs on the GPU.
- `--urls-file` for page commands reads URLs from a text file, one per line, or
  from standard input with `-`.
- GitHub community files: issue forms for bugs, features, and site
  compatibility; a Contributor Covenant Code of Conduct; CODEOWNERS;
  Dependabot configuration; and CI checks for repository metadata and the web
  app.

The repository's earlier history does not provide a maintained changelog. See
[GitHub releases](https://github.com/context-dot-dev/blood-browser/releases)
and the commit history for published changes.
