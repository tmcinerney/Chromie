# Changelog

## 0.1.0 — 2026-12-04

First public release.

- Extracted the companion app and its in-game bridge from the private Bespoke addon into a self-contained project (`app/` + `addon/`).
- Renamed the app, module, and bundle identifier to Chromie (`sh.trav.chromie`).
- Addon: dedicated **Chromie** chat tab where plain text is treated as a question; `/ask`, `/next`, `/dun`, `/way`.
- Overlay: inline clickable waypoint chips, thinner scrollbars, overlay hides when WoW isn't focused (with pin/settings override), settings reachable without WoW running.
- Release pipeline: universal build, DMG, optional Developer ID signing + notarization, Homebrew cask.
