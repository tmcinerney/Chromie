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

- **Ask from the game** — type in the Chromie tab, `/ask <question>`, `/next`, `/dun`, or use your voice hotkey (`⌘⇧M` dictation or `⌘⇧G` two-way Live Conversation).
- **Answers with context** — character, class, race, faction, zone/subzone, coordinates, target rarity, and a trimmed quest log.
- **Clickable waypoints** — coordinates render as inline pills; clicking copies `/way X Y`.
- **Voice in, out, & live** — dictate with macOS (`SpeechAnalyzer`), cached local Parakeet, downloaded Whisper models, or cloud endpoints; read replies aloud (conversational rewrite or verbatim); or start a real-time two-way **Live Conversation**.
- **Any model** — OpenAI, Gemini, Anthropic, Ollama, LM Studio, or any OpenAI-compatible gateway (`Fetch` pulls available models from `/models`—no hardcoded stale defaults).
- **Local tools** — `wow_lookup_quest`, `wow_lookup_npc`, `wow_lookup_item`, `wow_get_quest_log`, `memory_search`, backed by your installed QuestieDB, SavedVariables, and Markdown memory.
- **Custom slash commands** — trigger built-in commands (`/next`, `/dun`, `/new`, `/rename`, `/compact`, `/snap`, `/style`, `/clear`, `/help`) or define your own in **Persona → Slash Commands**.
- **Overlay ergonomics** — collapse to a title bar, click-through lock, borderless minimal in-game HUD, font scaling, opacity, hide-when-WoW-isn't-focused, customizable shortcuts, and Toggle or Push-to-Talk dictation.
- **In-app Add-ons tab** — detects WoW installs, installs/updates the bundled Chromie addon, enables it per character, and removes it (optionally with SavedVariables).
## Install

```bash
brew install --cask tmcinerney/tap/chromie
```

Or download the DMG from [Releases](https://github.com/tmcinerney/Chromie/releases/latest) and drag Chromie into Applications. Builds are Developer ID signed, hardened-runtime, notarized and stapled.

Open **Settings → Access**:

- **Screen Recording** lets Chromie receive live in-game questions and take snapshots. If Chromie is missing from System Settings, drag in the app icon from the permission row.
- **Microphone** is needed for dictation. **Speech Recognition** is needed only with the macOS dictation option.

Restart Chromie after changing Screen Recording.

## Addon

Settings → **WoW → Add-ons** detects WoW Forever, Classic Era, Classic, Retail, and Anniversary installs, copies the bundled add-on, and enables it per character.

Manual install: unzip `Chromie-addon-<version>.zip` into `World of Warcraft/<client>/Interface/AddOns/Chromie`, enable it at Character Select, and log in. The addon creates the **Chromie** chat tab and stores `ChromieDB` in `SavedVariables/Chromie.lua`.

## Use

| Where | Do |
|---|---|
| Chromie chat tab | type a question, press Enter |
| In game | `/ask why is my DPS low at level 20?`, `/next`, `/dun` |
| Waypoints | `/way [Zone] <x> <y> [note]`, `/way clear` |
| Diagnostics | `/chromie` (tab/SavedVariables/last ask), `/chromie test` |
| Overlay shortcuts | `⌘⇧B` show/hide, `⌘⇧M` dictate (Toggle or Push-to-Talk), `⌘⇧G` Live Call, `⌘⇧L` click-through (all customizable in Settings) |

### Overlay Slash Commands

| Command | Action |
|---|---|
| `/next` | Ask where to quest or grind next based on your character, zone, and quests |
| `/dun` | List level-appropriate dungeons and where to pick up their quests |
| `/snap` | Capture a WoW window or region screenshot |
| `/new` | Start a new chat session |
| `/rename <title>` | Rename the current chat |
| `/compact` | Condense older chat history into the session summary |
| `/style <mode>` | Switch response length (`brief`, `normal`, `detailed`) |
| `/clear` | Clear the current chat |
| `/help` | Show all built-in and custom commands |

Define your own slash commands (with optional `{{args}}` substitution) in **Settings → Persona → Slash Commands**.

## Providers

| Layer | Options |
|---|---|
| Chat | OpenAI, Gemini, Anthropic, Ollama, LM Studio, Custom (OpenAI-compatible) |
| Read Aloud | macOS, OpenAI-Compatible, Gemini Speech, Realtime WebSocket |
| Live Conversation | Two-way voice call over Bifrost/OpenAI Realtime or direct Gemini Live (all-in-one while active) |
| Dictation | macOS (`SpeechAnalyzer`), Local (Parakeet — detect-only + optional download), Local (Whisper — auto-discovered or downloaded), OpenAI-Compatible, Gemini |

Each section keeps its own explicit URL, API key (stored in the macOS login keychain), and model list (`Fetch` queries `/models` or `/api/tags`). There is no Chromie server.

Set **Spoken delivery** in **Persona**, switch Read Aloud **Delivery** between **Conversational** and **Verbatim**, and inspect read-aloud logs from **About Chromie → Speech Diagnostics**.

## Memory

Chromie keeps a plain-Markdown memory next to its JSON session log (`~/Library/Application Support/Chromie/memory`):

```
USER.md        preferences and tone (capped ~1.4k chars, injected every session)
MEMORY.md      legacy shared memory, kept in place
characters/    character-specific memory and reminders, keyed by name and realm
notes/         shared notes
```

Open **Settings → Memory** to search chats locally or open the memory folder. Chat history lives in the local JSON store, not in duplicate Markdown transcripts. Clearing or deleting a chat removes it from search; approved memories are separate.

Chat search uses an in-memory, on-device index by default. For a custom OpenAI-compatible endpoint, setting an embedding model opts in to sending chat and memory excerpts to that endpoint. Older versions may have left a separate `history_embeddings.json` in the Chromie application-support folder; it is no longer used and can be deleted manually.

**Review Memory** sends only the chosen recent text excerpts and curated memory to your configured chat provider after confirmation. It proposes additions, merges, and retirements. Review output is neither a chat nor a new memory until you approve a proposal.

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
