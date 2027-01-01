# Native UI handoff · January 1, 2027

Lead: implement the desktop changes below in `pkg/shell` and the engine where required. Compare each item with current native behavior first. Preserve existing native work. Settings and Downloads are design-complete. The current design system is the baseline. Native parity still needs verification.

## Reference build

From the merged checkout, serve `.rex/mockups/` on localhost. Open [UI Lab](button-levels.html) for behavior, [Design](design.html) for components and [design.md](design.md) for measurements and persistence scope. Use [DevTools interactions](devtools-edit-spec.md) for inspection. Keep `switch.css`, `lab-visuals.js`, `context-menu.js` and `view-source.{css,js}` with those pages. The landing demo is an older snapshot.

The preview selector, fixtures, simulated timers and Slow motion switch belong to the lab. Keep the existing onboarding handoff into the live browser. Use the same revision for all references.

## Implementation order and acceptance checks

1. **Shared controls and sidebar.** Match [colors](design.html#color), [icons](design.html#icons), [variables](design.html#variables) and [popovers](design.html#help). Use one glass layer per surface, 9 px default blur, 180% saturation and soft shadow dividers. Match control levels, 1.8 px key spacing and keyboard focus. Test sidebar overflow and both location placements with the sidebar expanded and collapsed. Keep utilities reachable and preserve page position. Check Space tint, split focus, Profile Favorites, Peek promotion and Drop’s destination picker against the [routing contract](design.md#routing-peek-and-drop).

2. **Settings.** Follow [Live Settings](design.md#live-settings) for drawer navigation, searchable panels and appearance defaults. Exercise numeric edits, reset, Profile inheritance and overrides. Test Site Search with Tab and Return. Check shortcut recording, conflicts, reset, website precedence and Developer bindings. Keep search and download preferences global. Confirm Privacy exceptions and permission defaults separately from Profile-scoped site data. Cancel must receive focus before a wipe. Test destructive paths only in disposable Profiles.

3. **Context menus and View Source.** Use [menu definitions](context-menu.js) for ordering, separators, Option alternates and keyboard selection. Preserve native text editing menus. Verify page menu and ⌥⌘U open full-width source for the focused pane. Prefix the existing address with `view-source:` and add a monospace Source badge. Format starts on, Wrap and Split off. Show original response text as inert text, independent of DOM edits. Verify line numbers, ⌘F, Return, Shift-Return, Split and close. Closing restores the original address and page. Test after modifying the DOM in Elements.

4. **Developer tools.** Verify ⌘K command ranking, ⌥⌘I toggle, ⌥⌘J Console and focus-sensitive ⇧⌘C. Check dock changes, inspection, live edits, revert, syntax highlighting, alerts and Network detail controls. Preserve viewport, typography and scroll. The lab edits a copy and simulates Console and requests. Native tools target the selected page. Redact secrets before clipboard export. See [DevTools spec](devtools-edit-spec.md).

5. **Toasts and updates.** Follow [Toasts](design.md#toasts). Clip the moving pill and shadow at the page edge under the toolbar. Check entry and exit frame by frame. Morph a single anchored pill through checking, success, available, downloading and Update ready. Show Restart only when the updater reports readiness. Drive progress with real bytes. Confirm clipboard writes and background tab creation before reporting success. Test interrupted transitions and reduced motion.

6. **Downloads.** Try Show → Downloads and Downloads · Empty. Keep five visible rows including the pinned transfer. Hold the header and footer still while history scrolls. Verify search, keyboard preview, Save a copy, Cancel, and Clear history without deleting files. Reveal each file in its actual containing folder. Open Downloads Folder must work with zero entries. Lab Finder is simulated. Match the 3 px flat ruby bar and icon (#FF5564). A 60 BPM highlight crosses only the downloaded portion for 800 ms and rests for 200 ms. Keep the underlying fill steady. Stop motion when inactive or reduced motion is enabled.

## Report back

For each area, identify existing parity, changes made, checks run and remaining gaps. Compare light and dark surfaces at normal and reduced motion. Record native discrepancies separately from design decisions. UI Lab checks cover browser fixtures only. RSS discovery, Live Folders, Reader, multi-selection and unresolved preview-only menu actions remain future design work.
