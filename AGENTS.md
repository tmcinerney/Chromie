# AGENTS.md

Guidance for coding agents working in this repo. User-facing docs live in `README.md`.

## What this is

Two deliverables that ship together:

- `app/` — SwiftUI/AppKit macOS menu-bar + floating overlay app (Swift package, macOS 14+, `sh.trav.chromie`).
- `addon/` — World of Warcraft addon (`Chromie`) that owns the in-game chat tab, `/ask`, `/way`, the pixel bridge, and `ChromieDB` SavedVariables.

They talk through two channels: SavedVariables (`WTF/Account/<account>/SavedVariables/Chromie.lua`) and a pixel-encoded frame captured with ScreenCaptureKit. The marker string is always `[ChromieAsk]`; the SavedVariables table is `ChromieDB`.

## Layout

```
app/Sources/Chromie/
  App/ChromieApp.swift          @main, AppDelegate, SlimScrollbars
  State/CompanionState.swift    ObservableObject: sessions, config, panel, watchers
  Views/OverlayView.swift       chat UI, inline waypoint chips, header
  Views/OverlayWindow.swift     FloatingPanel (NSPanel), drag/resize helpers
  Views/SettingsView.swift      5-tab settings (Persona, AI, Voice, HUD, WoW)
  DesignSystem.swift            Chrome metrics/colors, GoldProminentButtonStyle
  LLMClient.swift               providers, tool loop, CompanionConfig (UserDefaults)
  Keychain.swift                API keys (never in UserDefaults)
  PathWatcher.swift             FSEvents (SavedVariables + chat log)
  LogWatcher.swift              chat-log tail for [ChromieAsk]
  PixelBridge.swift             ScreenCaptureKit pixel decode
  MarkdownView.swift            block parser + inline linkify for (X, Y)
  MemoryStore.swift             sessions.json, WTF/SavedVariables parsing, realm helpers
addon/Chromie/                  Core.lua, Modules/Companion.lua, Modules/Coords.lua
scripts/                        build-app.sh, package-release.sh, setup-notarization.sh, install-addon.sh
```

## Commands

```bash
swift build --package-path app                     # typecheck/build
./scripts/build-app.sh release 0.1.2               # build/Chromie.app (ad-hoc)
./scripts/package-release.sh 0.1.2                 # universal DMG + sha256
./scripts/install-addon.sh                         # symlink addon into WoW AddOns
luajit -bl addon/Chromie/*.lua addon/Chromie/Modules/*.lua   # Lua syntax check
```

No test target yet; adding one under `app/Tests/ChromieTests` is welcome (pure parsers first: `linkifiedCoords`, `MarkdownBlocksView.parse`, `MemoryStore` WTF parsing).

## Release

- Version comes from the **git tag** (`v0.1.2` → `0.1.2`); `app/Info.plist.template` holds `@VERSION@`.
- CI (`.github/workflows/ci-release.yml`) builds both arches, signs with Developer ID when secrets exist, notarizes + staples the `.app`, then signs/notarizes/staples the DMG, and publishes a GitHub release with the addon zip. `spctl` checks: `--type exec` for the app, `--type open --context context:primary-signature` for the DMG. Signed builds abort if `NOTARY_PROFILE` is missing.
- Required repo secrets: `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `DEVELOPER_TEAM_ID`. Team is `KMWQ959CHU`; identity string `Developer ID Application: Travers McInerney (KMWQ959CHU)`.
- Local signing is optional; this Mac has no installed identity by default. `scripts/setup-notarization.sh <apple-id> <team-id>` stores a `notarytool` profile.
- Homebrew: cask lives in `tmcinerney/homebrew-tap` (`Casks/chromie.rb`), bumped by `.github/workflows/update-chromie-cask.yml` from release digests.

## Conventions and gotchas

- **Never** move the repo root: `Bespoke` is symlinked into WoW's `Interface/AddOns` and users symlink `Chromie` the same way (`scripts/install-addon.sh`).
- Addon folder name must equal the TOC name (`Addon/Chromie/Chromie.toc`).
- Keep `Chrome.*` design tokens for all chrome: header height 40, row height 32, icon frame 24, h-padding 12. Don't reintroduce raw `.cyan` accents; use `Chrome.gold` (interactive) and `Chrome.arcane` (links/coords).
- Settings UI: `SettingsSection(title:helpID:helpText:helpState:)` renders a help badge; prefer it over inline tip paragraphs. Model pickers hide themselves for providers without models (Apple Speech).
- Voice input: `SpeechInput.swift` records 16 kHz mono WAV with `AVAudioRecorder`, then transcribes via `STTProvider` (`.apple` SFSpeech, `.gemini` inline audio, `.openai`/`.custom` multipart `/audio/transcriptions`). Mic + Speech permission strings live in `Info.plist.template`; never hardcode keys (keychain `stt` override + provider keys).
- Secrets: API keys go through `Keychain.swift`; `CompanionConfig.save()` must strip keys from the `providerProfiles` JSON.
- SavedVariables contract: `ChromieDB.lastAsk = { question, context, quests, time }`, `ChromieDB.character = { name, realm, level, class, classFile, race, faction, zone, sex, quests }`. Changing either requires updating `MemoryStore` parsing.
- Plain-text chat input is a `ChatEdit_SendText` wrapper; always let text starting with `/` through unchanged.
- `hideOutsideWoW` (HUD tab) hides the panel when WoW isn't frontmost; `isPinnedVisible` / `showSettings` are the overrides. Don't hide the panel while settings are open.
- The panel is a non-activating `NSPanel`; clicking it must not steal frontmost from WoW.
- Swift concurrency: state lives on `@MainActor`; watchers hop with `Task { @MainActor in … }`. Fix Swift 6 isolation warnings rather than silencing them.
- Build products (`build/`, `app/.build/`) are gitignored; never commit DMGs or certs.
