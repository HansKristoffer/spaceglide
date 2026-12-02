# SpaceGlide

Snappy, reactive macOS Space switching built with **Tauri 2**, **React 19**, **HeroUI v3**, **taurio**, and a native **SkyLight / WindowManagement** Objective-C bridge.

## Why SpaceGlide feels reactive

macOS's native Space switch is driven by the Dock, which plays a ~350–500 ms slide and holds input/focus until the transition finishes. SpaceGlide bypasses the Dock's animation entirely (with **SIP enabled** and **no Screen Recording permission required**):

1. At **t = 0 ms**, SpaceGlide makes the destination Space active immediately via `SLSBridgedManagedDisplaySetCurrentSpaceOperation`, so keyboard focus and clicks land on the new desktop right away.
2. Simultaneously, a 120 Hz native timer updates both Spaces' GPU transforms via `SLSBridgedSpaceSetTransformOperation` to perform a customizable **zoom-out → slide → zoom-in** transition.
3. Mid-animation switches cleanly settle and chain into the next Space with zero lockup.

## Features

- **Zoom + Slide transition** (plus pure Slide, Cross-Fade, or 0 ms Instant)
- **Live tuning**: speed (`0–450 ms`), zoom-out depth (`0–18%`), desktop gap (`0–64 pt`), and easing curve (`Snappy`, `Spring`, `Smooth`), with an interactive live preview + 0.25× slow-mo toggle
- **Global keyboard shortcuts** (`⌃←/→` and `⌃1–9`, configurable modifiers, Carbon `RegisterEventHotKey` — no Accessibility required) with macOS shortcut conflict detection
- **Trackpad 3/4-finger swipe interception** (`CGEventTap` before the Dock; requires Accessibility permission; respects App Exposé & natural scrolling)
- **Optional ⌘Tab app-activation following**
- **Menu-bar tray indicator** showing the current Space number; closing the window keeps SpaceGlide running in the menu bar

## Running locally

```sh
bun install
bun run dev
```

## Checks

```sh
bun run check
bun run build
```
