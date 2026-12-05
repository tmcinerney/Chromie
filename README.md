<p align="center">
  <img src="docs/hero.png" alt="Chromie — World of Warcraft answers in character" width="100%">
</p>

<p align="center">
  <a href="https://github.com/tmcinerney/Chromie/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/tmcinerney/Chromie?style=flat-square"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-66ccff?style=flat-square"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple">
  <img alt="Signed & notarized" src="https://img.shields.io/badge/signed-%26%20notarized-2ea44f?style=flat-square">
</p>

Chromie is a floating macOS companion for World of Warcraft. Ask a question in the **Chromie** chat tab (or `/ask`), and the overlay answers in character with your real level, zone, active quests, target, and coordinates attached. Every `(X, Y)` in an answer becomes a clickable waypoint pill that copies `/way` for you.

Built for **World of Warcraft: Forever (1.60.1, `_forever_`)**, and works with other clients once the addon is installed there.

<p align="center">
  <img src="docs/screenshot.png" alt="Chromie answering a leveling question with inline waypoint pills" width="390">
  &nbsp;&nbsp;
  <img src="docs/settings.png" alt="Chromie settings" width="390">
</p>

## What it does

- **Ask from the game** — type in the Chromie tab, `/ask <question>`, `/next`, `/dun`, or use the ⌘⇧M mic hotkey.
- **Answers with context** — character, class, race, faction, zone/subzone, coordinates, target rarity, and a trimmed quest log.
- **Clickable waypoints** — coordinates render as inline pills; clicking copies `/way X Y`.
- **Voice in and out** — local speech-to-text (Parakeet via FluidAudio, whisper.cpp, or Apple Speech) and text-to-speech (macOS voices, Gemini, Gemini Live, OpenAI-compatible, or a realtime gateway such as Bifrost).
- **Any model** — Anthropic, OpenAI, Gemini, Ollama, or any OpenAI-compatible endpoint (LM Studio, llama.cpp, vLLM, Bifrost).
- **Local tools** — `wow_lookup_quest`, `wow_lookup_npc`, `wow_lookup_item`, `wow_get_quest_log`, backed by your installed QuestieDB and SavedVariables.
- **Overlay ergonomics** — collapse to a title bar, click-through lock, minimal in-game HUD that no longer reflows, font scaling, opacity, hide-when-WoW-isn't-focused with pin/settings overrides.
- **In-app Add-ons tab** — detects WoW installs, installs/updates the bundled Chromie addon, enables it per character, and removes it (optionally with SavedVariables).

## Install

```bash
brew install --cask tmcinerney/tap/chromie
```

Or download the DMG from [Releases](https://github.com/tmcinerney/Chromie/releases/latest) and drag Chromie into Applications. Builds are Developer ID signed, hardened-runtime, notarized and stapled.

Then open **Settings → WoW** and grant:

- **Screen Recording** — drag the Chromie icon into the System Settings list (macOS will not add a denied app automatically).
- **Microphone** and **Speech Recognition** — needed only for voice input.

Restart Chromie after changing Screen Recording.

## Addon

Settings → **WoW → Add-ons** detects `_forever_`, `_classic_era_`, `_classic_`, `_retail_`, and `_anniversary_` installs, copies the bundled addon, and writes `Chromie: enabled` into each character's `AddOns.txt`.

Manual install: unzip `Chromie-addon-<version>.zip` into `World of Warcraft/<client>/Interface/AddOns/Chromie`, enable it at Character Select, and log in. The addon creates the **Chromie** chat tab and stores `ChromieDB` in `SavedVariables/Chromie.lua`.

## Use

| Where | Do |
|---|---|
| Chromie chat tab | type a question, press Enter |
| In game | `/ask why is my DPS low at level 20?`, `/next`, `/dun` |
| Waypoints | `/way [Zone] <x> <y> [note]`, `/way clear` |
| Diagnostics | `/chromie` (tab/SavedVariables/last ask), `/chromie test` |
| Overlay | ⌘⇧B show/hide, ⌘⇧M voice input, ⌘⇧L click-through, minus to collapse |

## Providers

| Layer | Options |
|---|---|
| Chat | Anthropic, OpenAI, Gemini, Ollama, Custom (OpenAI-compatible) |
| TTS | macOS System, OpenAI, Gemini (HTTP), Gemini Live (direct WebSocket), Realtime gateway, Custom |
| STT | Apple Speech (on-device), **Parakeet** (local, FluidAudio), **Local Whisper** (whisper.cpp), Gemini (direct), OpenAI/Custom transcription |

Local STT notes: Parakeet downloads its CoreML model into FluidAudio's cache (`~/Library/Application Support/FluidAudio/Models`); whisper.cpp needs `brew install whisper-cpp` and a ggml model under `~/Library/Application Support/Chromie/Models`. Gateway note: Bifrost's `/v1/realtime` proxies Gemini Live for speech output, but it has **no one-shot transcription** endpoint — use a local engine or a direct Gemini key for STT.

API keys live in the macOS login keychain. Questions and context go only to the provider you configure; there is no Chromie server.

## Memory

Chromie keeps a plain-Markdown memory next to its JSON session log (`~/Library/Application Support/Chromie/memory`):

```
USER.md        preferences and tone (capped ~1.4k chars, injected every session)
MEMORY.md      durable facts, addon quirks, decisions (capped ~2.2k chars)
notes/         daily notes, appended as things are learned
sessions/      one Markdown transcript per chat
```

`USER.md` + `MEMORY.md` are injected at session start; older material is reached with the `memory_search` tool, which greps all of the above plus session transcripts. The model can write with `memory_write` (`add` / `patch` / `remove`). Everything is editable in your editor — open Settings → WoW → *Open memory folder*.

## Development

```bash
swift build --package-path app
./scripts/build-app.sh release <version>
./scripts/package-release.sh <version>     # universal DMG, signs/notarizes when configured
./scripts/install-addon.sh                 # dev symlink into WoW
```

See [AGENTS.md](AGENTS.md) for architecture, release/signing flow, and conventions.

## License

MIT.
