# Bloodscape hero handoff

> Superseded on 31 December 2026. `site.html` now uses the welcome screen of onboarding v4: `site-hero.js` draws it and `site-window.js` puts it in the browser. This file describes the older `gel.html`.

`gel.html` is the approved first screen. Preview it at `/gel.html` with `landing/` as the HTTP root. It runs without a build step. The other studies, including the old `index.html`, are separate experiments.

## Integration

Keep `gel.html` as the visual baseline. Use a copy as the starting point for the full page. Give the hero its own section inside the page's `main`. Scope the existing `main`, `header`, `footer`, `button`, `h1` and `p` styles and the JS element queries to that section. `gel.js` currently changes `main.className` on fallback and hides the first `footer`. Both must affect only the hero.

The hero owns one viewport (`100svh`). Its overflow clipping keeps the film within the hero. Place the next section in normal page flow outside it. Keep the hero's layout stable during playback: `layout()` and `draw()` read the position of `#orb` to frame the pullback. Suspend rendering and audio when the hero scrolls offscreen. Preserve the user's pause and sound choices on return.

## Visual system

- Surface `#0b090a`, deep garnet glow `#58000b`, ivory `#faefdc`, secondary text `#dec6be`, action `#ff545b`, focus `#ff967a`.
- Baskerville with Georgia and serif fallbacks for the wordmark and editorial text. Menlo with monospace fallback for quiet controls. The fluid scales and spacing live in `gel.html`.
- Center the circular badge above the wordmark. Keep the B at half the circle diameter. The warm rim fades in after impact. Reserve liquid effects for the badge.

## Runtime assets and behavior

`gel.js` draws the intro and settled badge with one WebGL canvas. The 5.5-second film supports Skip, Escape and replay. Reduced motion starts paused. WebGL failure falls back to `intro/badge.webp`. The other image inputs are `intro/letter.png` and `gel-edge.png`. Paths resolve relative to the HTML document.

Hover moves light across the ivory and liquid only. Tap blood for a ripple; activate the B for a spin and splash. Sound defaults off and stays switchable after the film. `gel-myarc.m4a` contains the drop and Mauricio's myArc welcome audio. `gel-tap.wav` and `gel-twist.wav` are the interaction effects. The Arc reference recording is not used.
