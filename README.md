<p align="center">
  <img src="docs/hero.png" alt="Chromie — a lore-grounded World of Warcraft companion for macOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/tmcinerney/Chromie/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/tmcinerney/Chromie?style=flat-square"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-66ccff?style=flat-square"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple">
</p>

Chromie is a floating macOS overlay that answers World of Warcraft questions in context: your character, level, zone, coordinates, target, and active quests travel with every question. It ships with a matching in-game addon so a question typed in the **Chromie** chat tab (or with `/ask`) lands in the overlay almost instantly.

Works with **World of Warcraft: Forever (1.60.1, `_forever_`)** out of the box, and with any classic/retail client once you point it at the right chat log.

<p align="center">
  <img src="docs/screenshot.png" alt="Chromie overlay" width="380">
</p>

## Features

- **Ask from inside the game** — type in the Chromie chat tab, or use `/ask <question>`, `/next`, `/dun`.
- **Context-aware answers** — character, class, race, faction, zone/subzone, `(X, Y)` coordinates, target rarity, and a trimmed quest log are attached automatically.
- **Clickable waypoints** — any `(45.2, 68.9)` in an answer becomes an inline chip; clicking copies `/way 45.2 68.9` for paste in game.
- **Streaming Markdown answers** with inline images, code blocks, and per-answer read-aloud.
- **Voice output** via Gemini/OpenAI-compatible TTS, with voice browser, speed/pitch, and auto-speak.
- **Any model** — Anthropic, OpenAI, Gemini, Ollama, or any OpenAI-compatible endpoint (LM Studio, llama.cpp, vLLM).
- **Local tools** — quest/NPC/item lookups over your installed QuestieDB, plus your SavedVariables snapshot.
- **Overlay ergonomics** — Cmd+Shift+B show/hide, Cmd+Shift+L click-through, font scaling, opacity, minimal in-game HUD, optional hide when WoW isn't focused.

## Install

### App

```bash
brew install --cask tmcinerney/tap/chromie
```

Or download the DMG from [Releases](https://github.com/tmcinerney/Chromie/releases/latest), drag Chromie to Applications, and launch it. Grant **Screen Recording** in System Settings when prompted (used for Snap and the in-game question bridge).

### Addon

Copy `Chromie/` from the release's `Chromie-addon-<version>.zip` into:

```
World of Warcraft/_forever_/Interface/AddOns/Chromie
```

Enable it at Character Select → AddOns, set Display Mode to **Fullscreen (Windowed)** or **Windowed**, and log in. The addon creates a **Chromie** chat tab and writes `WTF/Account/<account>/SavedVariables/Chromie.lua`.

## Use

| Where | Do |
|---|---|
| Chromie chat tab | type a question, press Enter |
| Anywhere in game | `/ask why is my DPS low at level 20?` |
| Presets | `/next`, `/dun` |
| Waypoints | `/way [Zone] <x> <y> [note]`, `/way clear` |
| Overlay | Cmd+Shift+B toggle, Cmd+Shift+L click-through |

## How it works

```
WoW client ── Chromie addon ──┬─ SavedVariables (Chromie.lua)  → polled by the app
                             └─ pixel bridge frame (0/1 pixels) → ScreenCaptureKit read
                                   │
                            Chromie.app (SwiftUI) ── your LLM/TTS provider
```

The SavedVariables path is the reliable one; the pixel bridge is a low-latency shortcut that works without restarting the UI.

## Build from source

```bash
swift build --package-path app          # debug
./scripts/build-app.sh release 0.1.0    # build/Chromie.app (ad-hoc signed)
./scripts/package-release.sh 0.1.0      # universal DMG + sha256
```

Signing and notarization (requires a paid Apple Developer account and a *Developer ID Application* certificate):

```bash
./scripts/setup-notarization.sh you@example.com TEAMID Chromie-Notary
CODESIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
NOTARY_PROFILE='Chromie-Notary' ./scripts/package-release.sh 0.1.0
```

CI does the same on `v*` tags when these repository secrets exist: `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `DEVELOPER_TEAM_ID`. Without them, CI still builds an unsigned DMG.

## Layout

```
app/        SwiftUI menu-bar/overlay app (Swift package, macOS 14+)
addon/      Chromie WoW addon (Lua) — chat tab, /ask, pixel bridge, /way
scripts/    build, package, notarization setup
docs/       README assets
```

## Privacy

Chromie talks directly to the provider you configure — there is no Chromie server. Questions, character context, and optional screenshots are sent only to that endpoint. API keys are stored in the app's preferences on your Mac.

## License

MIT — see [LICENSE](LICENSE).
