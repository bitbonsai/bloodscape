# Bloodscape desktop UI

> Bloodscape should feel like a thin, warm layer of glass between you and the web. Everything should earn its visibility.

[Interactive reference](button-levels.html) · [Local preview](http://127.0.0.1:8787/button-levels.html) · [Approved landing screen](../../landing/HERO.md)

This document describes the intended desktop experience. The HTML study demonstrates layout and interactions. Its wallpaper controls, preview selector, footer, sample sites, simulated actions and reset-on-reload behavior belong to the lab. `onboarding-v4.html` reveals the live `button-levels.html?onboarding` browser inside the film window. This mode hides lab controls and starts with Settings closed. Onboarding places controls directly over the film. Use one frost layer per control with a fixed top highlight. Start browsing uses the 38 px primary shape, medium ivory text, a 14% ivory base and 18 px blur. A diffuse top highlight replaces the rim. A 15 px curved SVG Return arrow sits directly on the glass. Hover fades the fill over 300 ms and sends a single 720 ms glint across the topmost pixel. Reduced motion skips the glint. Other intro controls use 9 px blur. Sound and Skip use a faint glass fill. Keep the browser inside the original intro window over the same wallpaper. Wait for the embedded browser to load before handoff. Never redirect the outer page. The Slow motion checkbox above the browser stretches Profile and Space transitions, location bar moves and simulated page loads to five times their normal duration. Earlier button studies and screenshots are historical references.

**Decision status:** the visual principles, sidebar organization, live Settings drawer and names Peek and Drop are the design direction. Adaptive Space thresholds, routing defaults and download interactions remain prototypes. Measurements below are starting values in logical pixels, taken from the current study. Native platform metrics take precedence for window controls and accessibility.

[Visual design system](design.html) · [UI Lab](button-levels.html)

## Material and type

- **One glass layer per surface.** Browser chrome samples the desktop. Web content stays opaque. A floating panel samples what lies behind it once. Children use translucent fills and thin edges. Applying blur again inside a glass panel made Cancel look disabled.
- Default backdrop blur: **9 px**. Window saturation 1.2, floating panels 1.45, toast 1.4. Standalone marketing buttons can own a blur. The native target is the feel of **myArc**. Its AppKit materials have no fixed CSS radius. Bloodscape already blurs behind DevTools on the GPU. Compare visually before choosing renderer parameters.
- Warm, dark chrome: 125° gradient from `#251c24a1` to `#15151bc4`. Text `#faf1e8`, muted `#c5b9b6`, hairline `#fff1df21`, hover `#fff5e612`. The active Space’s effective tint covers the whole window. Red signals danger or error in controls.
- Bright or white backdrop: light glass `#ede7e5a8` to `#f7f5f4b0`, near-black text and icons `#161415`, muted `#514b4c`. Use the resulting surface brightness when choosing foregrounds. The lab uses wallpaper presets. Test busy backgrounds, increased contrast and reduced transparency separately.
- System UI for chrome, 13 px regular. Space names and command rows 14 px, selected names semibold. Secondary labels 12 px. Menlo 11–12 px for quiet metadata. Standard outline icons 16–17 px, stroke around 1.5 px. Baskerville or Georgia only for brand and editorial content.
- Use opacity for hierarchy. Keep icons and labels still on hover and press. Hover transitions last 120 ms except on primary buttons, which use the glass treatment below. Avoid pointer-following shine, lifted icons, pill buttons and heavy outlines. Respect reduced motion.

## Window and sidebar

The page is the largest uninterrupted surface. The mock window has a 17 px outer radius. Content has an 8 px outer inset and 10 px corners. Sidebar starts at 276 px with 10 px side padding.

**Top to bottom:** native traffic lights, sidebar toggle immediately beside them, optional location bar, Profile Favorites, Space selector, Space pins and folders, New tab, temporary tabs, then a fixed utility row. Downloads sits at bottom left and Settings at bottom right. Keep utilities reachable while scrolling. When collapsed, leave a way to restore the sidebar. ⌘S toggles it.

**Page loading.** A 3 pt deep ruby line (`#680e2c` to `#941337`) hugs the page card’s top edge, clipped by its corners. Keep the line horizontal at a constant 3 pt with a rounded leading edge and soft ruby glow. Ease forward with navigation progress, finish at 100% in 96 ms, then fade over 240 ms. Reduced motion uses a stationary line. No idle timers. The prototype updates the address immediately and replaces the page content after a 500 ms simulated load, then fades the line.

**Location bar.** Top placement spans the full content width, aligned to the page edges. Use only a translucent fill for the bar in both placements. Keep the edges free of strokes and inset shadows. Bar height 35 px, radius 8 px, 8 px gap below. Back, Forward and Reload live inside its leading edge. Center the site relative to the whole bar. In Sidebar placement, move that same bar below traffic lights, left-align the site, truncate long URLs and return the full height to the page. Collapsing the sidebar hides its location bar with it. The page retains full height. Reveal the reopen button on hover or keyboard focus. Top placement stays visible on collapse. Animate placement changes over 240 ms while preserving the address, focus and selection. Split View remains available in Commands, without a dedicated toolbar button.

**Split View.** ⌘D replaces the shared location bar with a 35 px header per pane. Keep the host centered, with navigation on the left and Close on the right. Focus brightens the blue tint and reveals reload, settings and keep-pane controls. The lab opens National Geographic beside AllTrails. Both tabs share one sidebar row with equal widths and truncated titles. Selecting either half focuses its pane. Only the focused half has the brighter fill. History controls are placeholders.

**Local development.** Mark localhost and its subdomains, *.local, 127.0.0.0/8, 0.0.0.0 and [::1]. Show a quiet port badge on sidebar tabs and an amber port button in the location bar when a port is present. Clicking the button toggles the 1 px amber page outline across panes. Filled means on, outlined means off. The lab simulates local pages without connecting.

**Favorites.** Distribute icons evenly across the top row. With the location bar on top, align the Favorites hover targets with the top edge of the page card. Each favicon displays at 32 px in a 64 px tall target. Bare at rest, faint ghost fill on hover. A small dot identifies the open favorite. Provide accessible site names and tooltips. Personal shows Gmail, Wolfskine and Google Maps. Work shows Slack, GitHub, Calendar and Linear. Native UI uses actual site favicons. For verified monochrome marks with transparency, use the alpha mask and choose black or white by higher contrast against local composited glass. Preserve multicolor artwork. The prototype estimates the backdrop under Wolfskine and GitHub from wallpaper brightness and local tint. The Wolfskine Favorite fades from full opacity to 67% at the bottom. Its preview uses the locally cached landing image, scaled to cover and anchored bottom right.

**Tabs and folders.** 32 px rows, 2 px gaps, 17 px favicon, 10 px label gap. Truncate long titles. Selected row has a faint translucent fill. Sample tabs use real site names and locally cached favicons. The page content remains a fixture. Extend the 18 px soft shadow between pins and temporary tabs to both sidebar edges. Use this same edge-to-edge shadow below the DevTools toolbar, command bar input and dialog headers. Keep rows inset 10 px. Mask the top 26 px or bottom 42 px of the scrolling region only when more content exists in that direction. Never fade the fixed utility row.

Folders have a thin outline at 55% opacity, brighter on hover. Distinguish open and closed states with the folder itself. No disclosure chevron. Whole row toggles expansion. Indent nested rows 17 px per level and expose expanded state to assistive technology.

## Spaces and Profiles

A Profile is a local browsing environment with separate logins and storage. It can own several Spaces. Favorites belong to the Profile. Spaces inherit the Profile’s window color, gradient and tint opacity until customized. Use Profile color removes the override. Blur, grain and layout apply globally. Pins, folders and temporary tabs follow the Space. Browser Profiles have no account avatar or sign-in requirement. Hide Profile labels when there is only one. Avoid redundant headings like “Personal Default.”

Below Favorites, keep Profiles and Spaces on one line in stable order. The 40 px Profile selector is a pill with a 20 px radius and circular Space buttons. The active group contains the Profile icon, Profile name and Space icons. Inactive Profiles show only their icon. Switching restores the last selected Space while the previous group contracts and the next expands. On Profile changes, the group slides over 340 ms while Favorites and tab rows stay stationary. A wide, feathered transition blends the two Profile tints directly, with no bright center line. The wipe always starts at the sidebar edge. With a left sidebar, it travels left to right in 560 ms with `cubic-bezier(.32,.16,.68,.84)` for every Profile change. The wipe has a vertical edge (90° mask). Solid carries one color. Gradient preserves its angle, stops and alpha in either direction. Keep the transition behind the controls and page. Blend only the two tints, without refraction or a trailing glow. Skip it for Space changes and reduced motion. Within a Profile, Space content enters from 42 px over 340 ms. Both slides use `cubic-bezier(.33,0,.2,1)`. A Profile with one Space uses that Space’s icon before the name, without repeating it. With only one Profile, show just its Spaces. Swipes stay within the active Profile. Keep window controls and page geometry stationary. Skip motion for reduced motion.

### Adaptive selector

| Spaces | Presentation |
| --- | --- |
| 1 | Hide the switcher. |
| 2–4 | Show the active Profile’s Space icons with names in tooltips. Give the selected Space full opacity and a subtle fill. |
| 5–6 | Compact aperture, tighter gaps and 14 px icons. Keep hit targets usable. |
| 7+ | Current name and icon with `+N` remaining. Group search results by Profile. |

Thresholds use total Space count. Default study: Personal (Home, Travel) and Work (Projects, Research). Eight and thirty are stress cases. Thresholds are design hypotheses, not usage statistics. Search matches Profile and Space names. Arrow keys move through results, Return selects, Esc dismisses. A horizontal trackpad gesture over the selector changes one Space per gesture. Preserve vertical scrolling.

Personal opens the Fieldwork story under a National Geographic sample tab. AllTrails and Google Maps use a local illustrated map with Natural Earth coastlines. Favorites, pins and tabs show local sample pages. Gmail and Calendar use separate Personal and Work examples. Home pins Gmail, Calendar and HEY. Projects pins Linear and Figma. Selecting a pin highlights only that row, even when the site also appears in Favorites.

## Controls and overlays

Rounded rectangles, usually 7 px radius. Standard target height 32 px. Dialog actions 38 px minimum, 8 px block padding, 15 px inline, 17 px inline for primary. Use 9 px between icon, label and shortcut. Optional 15 px icon on the left. Show the real keyboard shortcut on the right whenever assigned. A shortcut is a hint, never a separate button: 12 px text, 21 px minimum square, 5 px corners, translucent fill `#fff5ed0e`, no border. Use `#35261f12` on light glass. Show keyboard focus with a contrasting fill.

| Role | Rest | Hover |
| --- | --- | --- |
| Primary | Translucent glass `#fff2df24` (14%), ivory text `#fff8ee`, weight 600 | `#fff2df34` (20%); pressed `#fff2df1c` (11%) |
| Secondary | `#fff5ed19`, fine inner edge | `#fff5ed30` |
| Quiet action with icon and shortcut | `#fff5ed14` to group the contents | `#fff5ed26` |
| Ghost | Transparent | Faint tonal fill |
| Danger | Translucent ruby `#ca254344`, pale red text `#ffc8c6`, rim `#ff73794a` | `#df264c77`, white label |

**Primary buttons** in Settings, dialogs and alerts follow Download on the landing page. Keep the underlying surface visible in every state. Solid ivory fills are prohibited. Layer a diffuse `#fff9ee0f` to transparent gradient over the fill. On hover, ease the fill over 300 ms and sweep a single 1 px glint across the top edge over 720 ms. Reduced motion skips both animations. Buttons inside glass panels share the panel’s blur. Secondary actions stay quieter, without the glint.

On light glass use dark text over a translucent dark tint at the same opacities. Use dark red on pale translucent red for danger. Disabled state uses 36% opacity and ignores activation. Use a single strong action per decision. Keep destructive confirmation explicit and focus Cancel initially. Never bind plain Return to an unfocused destructive action.

**Restore tabs:** Use a 400 px panel with Settings glass, a 40 px header with a 14 px semibold title and the soft shadow directly below it. Align the title, message and actions to 16 px side insets. Start fresh is a quiet action. Restore tabs is primary.

**Dialogs and alerts:** 445 px wide, capped at 94% of available width. 16 px radius, 22 px content padding, 19 px semibold heading, 7 px gap to body. Remove trailing paragraph margin. Right-align actions with 10 px gaps and 16 × 22 px vertical/horizontal footer padding. Dim the page with `#140b1238`. Return focus to the opener on close.

All search fields start with a magnifying glass. Bloodscape draws tooltips on translucent glass with 12 px backdrop blur. Tooltips center above the control, align to its left or right edge near panel boundaries and flip below when space above runs short. Hover or keyboard focus reveals them after 350 ms. Escape dismisses them.

**Command bar:** ⌘T, New tab and the location bar open the same surface. Show open tabs with their icons and a Switch to tab action. Selection follows the active Space tint, including gradient direction and stops. Layer it at 36% opacity in command results and 28% on sidebar rows and Space pickers. Drop uses its destination Profile tint. The Actions chip follows the active Space tint and gradient. Site Search chips and glow retain their site color. Keep the title bright and trailing action text at 56% opacity. Arrow keys move selection, Return runs it, Escape closes. Tab in an empty field or ⌘⇧P enters Actions. Tab again or empty Backspace leaves Actions. Typing / lists actions. Include Settings and Split View.

**Site Search:** Match a shortcut or site name before handling Tab. Show the matched site next to the Tab hint. Tab scopes the field to that site. The solid chip keeps the full site name visible. The input shrinks first. The site-colored glow appears immediately on Tab with a 60 px blur and fades over 2 seconds with ease-out. Reduced motion skips the pulse. For YouTube, type yt or you and press Tab. A soft shadow separates the input from results. Keep the top edge fixed while results resize over 240 ms. Reduced motion skips resizing animation. Empty Backspace removes the scope. Example: gh → Tab → bloodscape → Return. The lab previews the encoded destination locally. Native search should resolve custom templates with an encoded query. Settings → Search lists nine built-in sites. Select a row to edit it or + to add one. Each entry has a name, unique case-insensitive shortcut, HTTP(S) URL with %s and a chip color. Delete requires confirmation. Cancel and Escape discard edits. Saved changes apply immediately to the command bar. The lab resets on reload. Exact shortcuts win over name, shortcut and host prefixes. History ranking remains pending.

**DevTools:** ⌘K toggles DevTools. The lab opens with Console over a copy of the active sample page. Opening or resizing DevTools must preserve page dimensions, typography and scroll position. The [live editing study](devtools-edit-mockup.html) docks at the bottom or either side, or floats. One toolbar button shows the current dock position. Hover for 120 ms to open the dark glass picker. Leave both surfaces for 220 ms to dismiss. Click or keyboard activation keeps it open until selection or dismissal. Dock changes animate position and dimensions over 260 ms. The panel slides up on open and down on close over 220 ms. Drag and resize follow the pointer. Reduced motion skips transitions. Console previews read-only expressions, console.log(value), alert(value) and clear. Alerts use a centered translucent glass panel. The site name forms the title. Use the Settings drop shadow below the title. OK uses the primary glass treatment with the tab row radius. Keyboard focus brightens the fill. OK, Enter or Escape returns focus to Console. Clear console removes output and returns focus to the prompt without clearing draft input. Network shows synthetic requests with translucent status pills (11 px, weight 400), green for success and red for errors. Mute directory paths to 60% and truncate them before the filename or endpoint. Show muted method labels except for GET. Use muted italics for cached responses and a 4% white hover fill. Filter by URL, API or Errors. The footer error count opens Errors. Console and Network share an eraser button beside the dock picker, labeled Clear console or Clear requests. Expand a row for Response, Payload when present and Headers. HTML responses use syntax highlighting. A single Copy menu sits beside these tabs. The expanded row scrolls into view. Hover the sample SVG for a preview. Console supports history, expandable objects, repeat counts, $0 and inspect($0). Copy for agent writes context to the clipboard only. Native exports must redact credentials and sensitive fields before copying. Elements supports picking and editing. The inspection label uses dark glass with 12 px blur, a peach tag and muted sand dimensions. Inspector buttons share the toolbar’s translucent ivory hover. The Styles filter uses a bright placeholder and a brighter fill on focus. CSS rules sit on a 48% dark tint over the panel glass. Closing hides the copy; changing tabs discards it. Native DevTools targets the active page. See [interaction spec](devtools-edit-spec.md).

**Toasts:** bottom center, 23 px from edge, 10 × 20 px padding, 10 px corners. Route changes should identify the destination with an Undo action where reversible.

## Live Settings

The drawer opens with Search settings above General, Appearance, Spaces & Profiles, Search, Routing, Keyboard Shortcuts and Privacy & Security, in that order.

- General previews the default browser, hold ⌘Q to quit and update checks. System actions are simulated.
- Spaces & Profiles groups Sleep after (10 minutes), Auto-archive after (12 hours) and Restore tabs on startup under Tabs. Downloads uses one Save to setting across all Profiles and Spaces. Each 38 px glass row has a leading icon and a right-aligned value or action. The entire row opens the menu.
- Search uses the current Profile’s default engine for unscoped queries. Site shortcuts take precedence.
- Keyboard Shortcuts previews recording, conflict handling and reset. The lab’s own bindings stay active.
- Privacy & Security scopes Shields, permissions, exceptions and sample data to the current Profile. Clearing sample data requires confirmation.

Settings disclosures use a right-facing SVG chevron. It rotates 90° as the content expands and reverses on collapse. Both transitions take 180 ms. Reduced motion switches states immediately.

The Settings icon and ⌘, are **toggles**. A second activation or a click outside closes the drawer from any level. The same click activates the target. Routing preview controls belong to the drawer. Slide the whole drawer in from the right and back out over 220 ms, `cubic-bezier(.22,.7,.25,1)`. No opacity fade. Keep it inert when closed. In reduced motion, switch immediately.

Overlay content without resizing it. Keep the sidebar and page visible as the preview. Width 385 px, 8 px inset on three edges, 14 px radius. DevTools and dark Settings share a 155° gradient from `#241a20dc` to `#121219e6`, with 9 px default blur and 1.25 saturation. A 160 ms horizontal transition connects categories. Search matches individual settings, category names, aliases and site shortcuts. Arrow keys move through results. Return opens the control. Escape clears the query first. Use the sidebar’s soft edge-to-edge shadows at panel boundaries. Keep the Settings header 56 px tall across panes. Align the root title with the search field at a 20 px inset. Use 16 px semibold with normal tracking. Omit the Esc hint. Esc backs up one level, then closes. Done dismisses. Changes apply immediately. Explicit Save applies to rule editing only.

| Appearance | Initial | Study range |
| --- | --- | --- |
| Location bar | Top | Top / Sidebar |
| Sidebar width | 276 px | 240–350 px |
| Window color | Personal: Garnet at 24%. Work: blue `#2465ee` at 52%. Studio: Iris at 24%. | Solid or gradient with movable stops |
| Tint opacity | 24% | 0–100% for the whole color layer |
| Alpha | 100% | 0–100% per stop, inside the custom picker |
| Grain | 8% | 0–60% texture opacity |
| Background blur | 9 px | 0–36 px |
| Roundness | 0% | 0–100% above the designed minimum |

Roundness interpolates linearly: page 10–22 px, dialogs 16–24 px, drawer 14–22 px, buttons 7–12 px, location bar 8–14 px, sidebar rows 7–11 px. The native window frame, favicon artwork and circular controls stay fixed. A tighter and a softer corner mark the ends of the slider.

Each Appearance slider uses the full row as a drag target. Double-click resets only that slider to its default. Its tooltip names the default value. A leading icon identifies the setting. Values align on the right. Window color groups tint opacity, blur and grain. Layout groups location, sidebar width and roundness. Favorites stay at 32 px as the sidebar changes width. Reset appearance and Done remain in the footer.

Solid and Gradient share a segmented icon control above the canvas. Each remembers its own colors and alpha. Switching back to Gradient restores stop positions and selection. The first gradient starts with the current solid color. Double-clicking the canvas activates Gradient or adds another stop. The rainbow swatch opens the inline picker for the selected color. Esc closes the picker first. The first two stops define the gradient axis. Snap every 15° within 4.5°, release past 7°. Shift forces snapping; Option bypasses it. The dark translucent guide is dashed throughout the drag. Snapping thickens the dashes and adds a check to the degree badge. Each stop has a single ivory rim. Selection increases its diameter from 25 to 29 px. Grain is static and confined to chrome.

Reset appearance restores this table. Spaces & Profiles groups Spaces on glass tinted by each Profile. Space icons open the icon and emoji picker. Editable names gain a faint glass fill on hover or focus. Profile and Space icons gain a faint background only on hover or keyboard focus. Color and Delete appear beside each Space icon on hover or keyboard focus. A filled droplet marks a color override. The sidebar handles Space selection. Each Profile keeps at least one Space. New Space opens an inline name field within that Profile. Click the icon to search for an icon or emoji. Return creates the Space and Escape cancels. New Profile accepts a name, starting color and first Space. A circled i beside each creation title shows a translucent tooltip with 12 px backdrop blur and a 57% dark tint in dark mode and no top highlight on hover, focus or click. Escape dismisses the tooltip without closing the editor. Both name fields use 46 px glass rows. The icon and curved Return arrow sit directly on the glass, with 38 px targets that brighten on hover. Creating a Space leaves the current Space open. Back from Profile Appearance returns to the same scroll position in Spaces & Profiles. Each Profile header has an editable icon and name, plus controls for Appearance and deletion. Deletion requires inline confirmation and removes associated Spaces and routing rules. At least one Profile must remain. Restore tabs on startup is a visible switch below Profiles. The lab’s Restore session scene previews the one-time restore dialog. Preview controls start collapsed. Routing contains editable rules and a local test field. The lab also exposes tab count and Space count. Its opening directly to Settings is for review only.

## Routing, Peek and Drop

Each rule reads left to right: domain or source app, then destination Space with its Profile and opening mode. The destination tint carries through to the inline editor and link tester. Back or Escape cancels the edit. Segmented controls pair each opening mode with an icon and set defaults for external websites and links from apps. Hover or keyboard focus on Peek, Tab or Drop shows a frosted tooltip explaining where the link opens. Try a link highlights the matching arrow as the address changes. Return runs the local simulation. Tab opens the sample page in the destination sidebar and selects it. For an unknown site, Tab reports the matching rule and destination without opening a page.

**Proposed routing order:** explicit destination match, source application match, then default behavior. A rule has optional source app, destination domain, target Space and opening mode. The Space determines its Profile. `*.slack.com` includes `slack.com` and its subdomains, excludes `notslack.com`. Blank domain requires a specific source. A source of Slack means any link clicked in Slack. A destination of Slack means a link to that site, regardless of source. The lab sends both to Work / Projects.

Resolve before the first navigation request. Keep cookies, history and site data in the destination Profile. Treat application attribution as a platform capability. Test links must stay local. The mockup accepts HTTP(S) and demonstrates Tab, Peek and Drop without loading the submitted address. Rule priority for overlapping domains and source identification need native review.

- **Peek:** contained preview for external websites. Same-site navigation stays in place. Keep the original page visible under a softly blurred scrim. The page fills a frameless card. Close and Open in tab float outside its upper-right edge. Further navigation stays within one preview. Esc or outside click dismisses. Open in tab promotes it. Proposed overrides: Shift-click forces Peek; ⌘-click opens a background tab. Review search results, redirects, authentication, payment flows, forms and downloads before enabling automatic Peek broadly.
- **Drop:** independent 960 × 600 window for links from other apps, capped to the work area. Center horizontally and place a quarter of the remaining height above it. The frame uses the destination Profile tint. The 40 px header shows the Space and host. Open in moves the page into that Space. Its chevron opens a glass picker grouped by Profile, with the current destination checked. The lab simulates one window over the viewport. Native windows cascade 22 px down and right.
- **Downloads (draft):** Recent downloads shares the dark Settings background and blur, with a soft shadow below the title. Keep 4 px between rows. Row highlights and Save a copy fade in over 120 ms. Pointer hover takes precedence over keyboard focus for the row highlight. Hover the bottom-left control for 100 ms to see three recent sample files. Leave for 350 ms to dismiss. Click to keep the list open. Select a thumbnail to preview it or use Save a copy. Library navigation and transfer progress remain open decisions.

## Persistence and handoff boundaries

Local SQLite storage and portable export are product requirements. Current [`pkg/workspace/profile_db.blood`](../../pkg/workspace/profile_db.blood) uses `profiles.json` for the registry, `profiles/<id>/spaces.json` for workspace data and `profiles/<id>/profile.sqlite` for browsing state. [`pkg/shell/profiles.blood`](../../pkg/shell/profiles.blood) uses Keychain-backed keys on macOS. A storage migration is a separate engineering decision. Define a versioned export of non-secret workspace data. Exclude credentials, cookie values, keys and site storage by default. Review data scope and recovery before migration. The lab persists nothing.

**Marketing:** use the same control hierarchy. Navigation CTA 36 px high; hero CTA 42 px high, 14 px label, 22 px inline padding. Keep warm ivory, garnet atmosphere and serif brand typography. `landing/HERO.md` governs the approved hero. Its liquid effect belongs to the badge. The Marketing scene is a control study, not a replacement landing page.

## Acceptance checks

- Compare both location placements with sidebar open and collapsed. Verify URL, focus and page state survive transitions.
- Exercise 1, 3, 6, 7 and 30 Spaces. Confirm Profile isolation and shared Favorites within a Profile. Test search with zero results and keyboard selection.
- Scroll sample tabs, Profile Favorites and nested folders. The lab adds enough sample tabs for one to two rows of overflow. Check both edge fades at the beginning, middle and end. Keep utilities reachable.
- Check bright white, warm, dark and busy wallpapers. Check focus, hover, disabled states, reduced motion and keyboard-only use.
- Toggle Settings from Appearance and from the root. Check slide direction and intermediate states. Test Esc from rule editor, Routing and root.
- Route a Slack URL from Mail, an unrelated URL from Slack and a lookalike domain from the browser. Confirm each destination before any real navigation. Test dismissal and promotion separately.
