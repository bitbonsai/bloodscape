# Bloodscape DevTools Live-Edit Spec (Design Handoff)

Reference prototype: `.rex/mockups/devtools-edit-mockup.html`

## Core Principle

Preview-first live editing. DevTools stays out of the way of the rendered page while making CSS, HTML, and copy tweaks instant, reversible, and exportable as a clean diff.

## Validated Interactions (from mockup)

### 1. Preview Area (Unobstructed by Default)
- **No sticky selection overlay**: Opening DevTools starts with no element selected. No permanent outline covers the page while editing.
- **Hover corner dot**: Hovering any page element shows a small accent dot at its bottom-right corner (higher opacity on the currently selected element, softer on others).
- **Floating Element Info HUD**: Hovering the corner dot opens a compact HUD showing `<tag.class>`, `W×H`, font family/size, text color, background color, padding, radius, and highlights the element while inspecting.
  - Clicking the dot selects and scrolls to that node in the DOM tree below.
  - Clicking **Styles**, **HTML**, or **Edit Text** in the HUD jumps straight into that action.
- **Direct canvas copy editing**: Double-clicking text on the page activates `contenteditable` in place (green outline) and syncs edits live to the DOM tree, HTML view, and Diff.
- **Pick mode**: Toolbar `⌖ Pick` toggles crosshair inspection (`Esc` exits). Clicking empty tree space or pressing `Esc` deselects.

### 2. Multi-Format Color Picker (HUD + Styles Pane)
- Opens from `Color` / `Bg` in the floating HUD (pins the HUD open while picking) and from any color swatch in the Styles pane.
- **Controls**: 2D SV square + Hue slider + Alpha slider with live preview and live page updates.
- **Inline `▸` / `▾` format expansion**:
  - Collapsed: `▸ [HEX] [#dfdfdf] ⎘` (clicking format pill cycles `HEX` -> `RGB` -> `HSL` -> `OKLCH`).
  - Expanded (`▾`): shows all four formats (`HEX`, `RGB`, `HSL`, `OKLCH`) simultaneously. Editing any input keeps all others synced; clicking a format pill sets the active CSS output format; `⎘` copies that format.

### 3. Smart DOM Tree (Left Pane)
- Expandable `▸` / `▾` disclosure arrows on containers and text-bearing nodes (click `▸` or double-click row).
- Picking a nested element auto-expands its ancestor chain.
- Expanding a leaf text node reveals click-to-edit text inline inside the tree, live-synced to preview/HTML/Diff.
- Hovering a tree row or the inspector `<tag>` header temporarily highlights the element on the page.
- Shows an `edited` badge on modified nodes.

### 4. Always-Live Inspector (Right Pane)
- **No Edit mode toggle**: Styles and HTML are immediately editable.
- **Styles tab (default)**:
  - Filter input + `+ Style` button.
  - `element.style { }` + matched CSS rules.
  - Each matched rule shows `N matches`; hovering the selector header renders dashed amber outlines on every matching element on the page (blast-radius preview).
  - Per-declaration checkbox to toggle on/off without deleting.
  - Keyboard flow: `:` / `Tab` / `Enter` moves property -> value -> next/new row; `Backspace` on empty row removes it; `↑`/`↓` nudges numeric values (`Shift` ±10, `Alt` ±0.1).
  - Property autocomplete (`<datalist>` or native completion) and inline color swatches opening the multi-format picker.
- **HTML tab**:
  - Auto-formatted `outerHTML` in a syntax-highlighted live editor (stacked `<pre>` + transparent `<textarea>` with synced scroll).
  - Uses `nue-glow` (bundled locally in Bloodscape) with lightweight HTML tokenizer fallback.
- **Diff / Revert / Copy Diff**:
  - Tracks both HTML/inline edits and matched CSS rule edits in memory (zero disk writes).
  - Top bar shows dirty count badge, **Revert All** / **Reload (Discard Temp)**, **Revert Node**, and **Copy Diff** (clipboard).

## Docked prototype

Open button-levels.html and select Network. The list uses synthetic data. Translucent status pills show successes in green and errors in red. Durations of one second or more use amber. Select the footer error count to filter failures. The toolbar eraser clears the active log. Network remains empty until reload. Expand a row to inspect JSON or copy the example request as cURL.

Console previews console.log and alert with plain text, JSON or a supported expression. `alert('HA')` opens a glass dialog with the site name and HA. OK, Enter or Escape dismisses it. Bare words print literally. clear, clear() and console.clear() clear output and preserve history. Pick an element, enter $0 in Console, then enter inspect($0) to return to Elements. Arrow keys recall previous commands. Repeated output collapses into a count.

Copy for agent writes the selected sample to the clipboard. Elements includes editable HTML, matching CSS and the node diff. Review user-edited text before sharing. Native exports require credential and sensitive-field redaction.

## Real-App Implementation Notes

1. **Overlay isolation**: Mount highlight box, blast-radius outlines, corner dot, floating HUD, and color picker in a closed/isolated Shadow DOM (or native overlay layer) so page CSS never leaks into Bloodscape UI and Bloodscape overlays never appear in the DOM tree.
2. **Cross-origin stylesheets**: Reading/mutating `sheet.cssRules` throws `SecurityError` on cross-origin `<link>` stylesheets in WebKit. Use an injected `<style data-bloodscape-override>` layer (or WebKit Inspector protocol) to apply and track rule overrides cleanly without mutating cross-origin sheets.
3. **Syntax highlighting**: Bundle `nue-glow` locally (avoid CDN runtime import) so HTML highlighting works offline and under strict page CSP.
4. **Future-ready hooks** (optional follow-up, not required for v1): Hold-to-peek Original button, responsive width pills (`Full | 768 | 390`), Firefox-style `grid`/`flex` tree pills, inactive CSS hints.
