# AGENTS.md

Guidance for coding agents. User-facing docs live in `README.md`.

## What this is

Two deliverables shipped together:

- `app/` — SwiftUI/AppKit menu-bar + floating overlay app (Swift package, macOS 14+, bundle id `sh.trav.chromie`).
- `addon/Chromie/` — WoW addon: chat tab, `/ask`, `/next`, `/dun`, `/way`, pixel bridge, `ChromieDB` SavedVariables.

Transport between them: SavedVariables (`WTF/Account/<account>/SavedVariables/Chromie.lua`), a pixel-encoded frame read with ScreenCaptureKit, and the WoW chat log (`[ChromieAsk]` marker, opt-in only).

## Layout

```
app/Sources/Chromie/
  App/ChromieApp.swift            @main, AppDelegate, SlimScrollbars, menu bar
  State/CompanionState.swift      sessions, config, panel, speech, add-on install actions
  Views/OverlayView.swift         chat UI, header/composer, waypoint pills
  Views/OverlayWindow.swift       FloatingPanel (NSPanel), drag/resize helpers
  Views/InlineRichText.swift      flow layout that renders coords as pills
  Views/SettingsView.swift        tabs: Persona, AI, Voice, HUD, WoW
  Views/AboutView.swift           version, links, diagnostics
  DesignSystem.swift              Chrome metrics/colors, button styles
  LLMClient.swift                 providers, tool loop, CompanionConfig (UserDefaults)
  SpeechInput.swift               STT engines (Apple/Parakeet/whisper.cpp/Gemini/OpenAI)
  TTSClient.swift                 TTS engines, speech queue, markdown→speech cleanup
  AddonInstaller.swift            WoW client detection, install/enable/disable/remove
  Keychain.swift                  API keys (never in UserDefaults)
  PathWatcher.swift               FSEvents for SavedVariables + chat log
  LogWatcher.swift                chat-log tail
  PixelBridge.swift               ScreenCaptureKit pixel decode
  MarkdownView.swift              block parser, inline linkify for coordinates
  MemoryStore.swift               sessions.json, WTF parsing, log path detection
  MemoryFiles.swift               USER.md/MEMORY.md, notes, session transcripts, search/write
addon/Chromie/                     Core.lua, Modules/Companion.lua, Modules/Coords.lua
scripts/                           build-app.sh, package-release.sh, setup-notarization.sh, install-addon.sh
docs/                              hero.png, screenshot.png, settings.png
```

## Commands

```bash
swift build --package-path app                          # build (FluidAudio dependency)
./scripts/build-app.sh release 0.1.29                   # build/Chromie.app (ad-hoc)
./scripts/package-release.sh 0.1.29                     # universal DMG + sha256
./scripts/install-addon.sh                               # dev symlink into WoW
luajit -bl addon/Chromie/Core.lua addon/Chromie/Modules/*.lua   # Lua parse check
```

Headless helpers in the built app:

```bash
build/Chromie.app/Contents/MacOS/Chromie --install-addon "/Applications/World of Warcraft/_forever_"
build/Chromie.app/Contents/MacOS/Chromie --stt-test /tmp/16k-mono.wav
```

There is no test target yet. Best first additions: `linkifiedCoords`, `MarkdownBlocksView.parse`, `SpeechInput.cleanup`, `MemoryStore` WTF parsing, `AddonInstaller.enableForAllCharacters`.

## Providers

| Layer | Cases | Notes |
|---|---|---|
| `LLMProvider` | anthropic, openai, gemini, ollama, custom | keys in keychain `llm.<provider>`; never fall back across providers |
| `TTSProvider` | system, openai, gemini, geminiLive, realtime, custom | `realtime` = gateway `/v1/realtime` (OpenAI shape); Gemini Live direct = BidiGenerateContent |
| `STTProvider` | apple, parakeet, localWhisper, gemini, openai, custom | Parakeet uses FluidAudio's model cache; whisper needs `whisper-cli` |

Bifrost facts that matter: `/v1/realtime` works with `gemini/gemini-4-live`; `/v1/audio/speech` works with `gemini/gemini-3.1-flash-tts-preview`; `/v1/audio/transcriptions` rejects live-only models (400), so there is no gateway STT.

## Release

- Version comes from the git tag; `app/Info.plist.template` holds `@VERSION@`.
- CI builds both arches; **only tagged runs sign/notarize**. The app is notarized and stapled first, then the DMG is signed, notarized, stapled, and `spctl`-checked (`--type exec` for the app, `--type open --context context:primary-signature` for the DMG).
- Signing secrets are environment-scoped (`release`): `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `DEVELOPER_TEAM_ID`. Team `KMWQ959CHU`.
- `main` is protected (PR + required "Build, Sign & Package (macOS)" check, admin bypass); `v*` tags are protected; actions are SHA-pinned with pinning required.
- Homebrew cask: `tmcinerney/homebrew-tap` (`Casks/chromie.rb`), bumped from release digests.

## Conventions and gotchas

- **Never** move the repo root; users symlink `Chromie` into `Interface/AddOns` (`scripts/install-addon.sh`). Addon folder name must equal the toc name.
- Chrome tokens (`Chrome.headerHeight/rowHeight/iconFrame/pickerWidth/gold/arcane`) are the only layout/color primitives. Primary buttons use `GoldProminentButtonStyle`, secondary `ChromeSecondaryButtonStyle`; no raw `.cyan` or system accent for chrome.
- Settings sections take `helpID/helpText/helpState` for the `?` badge and `trailing` for header actions.
- API keys: keychain only; `CompanionConfig.save()` must strip keys from `providerProfiles` and legacy `apiKey`/`ttsAPIKey`/`sttAPIKey`.
- Memory: `MemoryFiles` owns `~/Library/Application Support/Chromie/memory` — USER.md (1375 chars), MEMORY.md (2200), `notes/YYYY-MM-DD.md`, `sessions/<slug>-<id>.md`. `MemoryStore.save` mirrors sessions to Markdown. Prompt injection happens in `LLMClient.systemPrompt` via `curatedBlock()`; tools `memory_search`/`memory_write` live in `MemoryIntegration`.
- SavedVariables contract: `ChromieDB.lastAsk = { question, context, quests, time }`, `ChromieDB.character = { name, realm, level, class, classFile, race, faction, zone, sex, quests }`. Parsing lives in `MemoryStore`.
- Chat input is a `ChatEdit_SendText` wrapper plus tab focus hook; `/`-prefixed text must pass through untouched. Never echo the question into chat (it gets read aloud by accessibility TTS).
- TTS must narrate, not recite markdown: `SpeechQueue.cleanForSpeech` strips list markers/headings/code/URLs and rewrites line breaks into sentences. Realtime engines get an explicit "read aloud, never answer" instruction.
- STT runs from a 16 kHz mono WAV; silence guard only rejects very short/quiet clips, and must not reject decodable compressed audio.
- Permissions are TCC: screen recording needs a drag into System Settings; mic/speech prompt once. Deep links use `x-apple.systempreferences:com.apple.preference.security?Privacy_*`.
- Build products (`build/`, `app/.build/`) are gitignored; never commit DMGs or certificates.
