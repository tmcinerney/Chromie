# Changelog


## 0.1.36 — 2026-12-05

- **Chromie chat tab (WoW Forever 1.60.1):** Switched chat interception to `EventRegistry` `"ChatFrame.OnEditBoxPreSendText"` so plain text in the Chromie tab no longer leaks to `/say` and stays untainted.
- **Live quest & zone sync:** Added `[ChromieSync]` / `[ChromieSync+]` PixelBridge sync with 2.5s event batching and `wow_get_quest_log` live memory support.
- **Live Voice:** Added barge-in ring-buffer ducking/interrupt, Skip button, mute flush (`audioStreamEnd` / `input_audio_buffer.commit`), and fixed orphan `(Voice)` / blank bubbles across tool calls.
- **Tools & Search:** Added `web_search` (Bifrost `BraveSearch-brave_web_search` → direct Brave Search → Warcraft Wiki), `chat_history_search` (Bifrost `gemini-embedding-001` + Apple `NLEmbedding` hybrid), `memory_read`, and `wow_capture_screenshot` with inline chat thumbnails.
- **Clipboard & UI:** Added Copy buttons on fenced code blocks, chat responses, and inline screenshots, plus numeric addon version comparison.
## 0.1.33 — 2026-09-05

- Markdown memory: `USER.md`, `MEMORY.md`, daily notes and per-session transcripts under `~/Library/Application Support/Chromie/memory`; curated files injected at session start; `memory_search` / `memory_write` tools; session mirroring on every save; "Open memory folder" in settings; `--memory-add` / `--memory-search` CLI helpers.

## 0.1.32 — 2026-09-05

- Realtime TTS no longer sends an instruction prefix as part of the spoken text; the reader framing lives only in the session instruction, so Gemini can't read the guidance aloud.
- Voice input appends to the existing draft instead of replacing it, and the Ask field is multiline (1–4 lines).
- Voice tab logs the exact text sent to the engine (`~/Library/Application Support/Chromie/tts.log`) with an "Open TTS log" button.

## 0.1.31 — 2026-09-05

- Tool use no longer appears as a chat line: the `_Running …_` marker is gone, tool rounds fall back to a final no-tool answer instead of failing with "Exceeded maximum tool-call rounds", and status/error text is never spoken.
- TTS deduplicates repeated sentences within an answer (Gemini occasionally re-sent lines).

## 0.1.30 — 2026-09-05

- Local STT is self-contained: Parakeet downloads its own FluidAudio model on first use; whisper.cpp looks in Chromie's own model folder. No dependency on any other app's caches.

## 0.1.29 — 2026-09-05

- STT settings are provider-specific: Parakeet shows a v2/v3 picker, Local Whisper a model path, hosted providers a model field; switching provider clears stale models; the TTS/live-model warning only applies to hosted endpoints.

## 0.1.28 — 2026-09-05

- Speech guard no longer mis-classifies compressed/decodable audio as silence; verified Parakeet local transcription end to end (`--stt-test` CLI added).

## 0.1.27 — 2026-09-05

- New local STT provider: Parakeet TDT via FluidAudio's CoreML models, reusing VoiceInk's downloaded Parakeet V3 cache. Offline, no key, multilingual.
- CI skips dependabot PR builds (they only bump action pins).

## 0.1.26 — 2026-09-05

- New local STT provider: "Local Whisper (whisper.cpp)" runs `whisper-cli` against a ggml model, auto-detecting VoiceInk's large-v3-turbo models. Offline, no key; requires `brew install whisper-cpp`.

## 0.1.25 — 2026-09-05

- Speech-to-text warns when the configured model is a TTS/live model (Bifrost has no one-shot transcription) and offers a one-click "Use Apple" switch.

## 0.1.24 — 2026-09-05

- Screen Recording row has a draggable Chromie icon (drag straight into System Settings) instead of requiring "browse for app".

## 0.1.23 — 2026-09-05

- Permissions rows use one contextual action (Allow / Open Settings / Recheck) instead of a duplicate Settings button.

## 0.1.22 — 2026-09-05

- Minimal HUD no longer reflows: header, session bar, and composer stay laid out and fade in/out on hover, so text stops jumping/scrolling when chrome hides.

## 0.1.21 — 2026-09-05

- Narration: list markers, numbering, headings, blockquotes, code fences, emphasis, URLs, and written shorthand (e.g./i.e./%/&) are rewritten into flowing speech; line breaks become sentence pauses; realtime/Gemini-Live prompts explicitly forbid reading markup or announcing bullets.

## 0.1.20 — 2026-09-05

- Permissions: all three rows share the same glyph size and Recheck/Settings buttons; Screen Recording no longer uses the app icon.
- Addon: clicking the Chromie chat tab now marks it focused (plain text is captured instead of falling through to /say); the success line no longer echoes the question.
- Voice: speech errors surface the recognizer message; audio level/duration shown when nothing is detected.

## 0.1.19 — 2026-09-05

- Permissions UI: Microphone and Speech Recognition status/request rows; permission buttons now deep-link to the matching System Settings pane when already denied; screen-recording button opens the pane and refreshes.

## 0.1.18 — 2026-09-05

- Add-ons actions menu no longer nests submenus (submenu opened then closed immediately); actions are flat and name the client.
- Header glyphs use per-symbol sizes so the chat/gear icon no longer looks oversized next to the lock and close buttons.

## 0.1.17 — 2026-09-05

- Voice input shows the macOS default input device with a Sound Settings shortcut; silence threshold relaxed (0.2 s / RMS 0.001) after "No speech detected" false negatives.

## 0.1.16 — 2026-09-05

- Add-ons: "Disable for all characters" action (writes `Chromie: disabled`) and a QuestieDB detection row showing whether the model can call wow_lookup_quest/npc/item.

## 0.1.15 — 2026-09-05

- Add-ons: ellipsis actions moved to the section header (top-right); Rescan and the status column line up on the right.
- Settings warns when a Custom speech-to-text model is realtime/conversational (HTTP 400 cause).
- Repo: branch/tag rulesets, environment-scoped signing secrets, SHA-pinned actions, Dependabot, private vulnerability reporting, SECURITY.md.

## 0.1.14 — 2026-09-05

- Voice input: Apple Speech now streams partial transcripts into the Ask field as you speak; clips under 0.35s or below the loudness floor are rejected before a model can hallucinate text; Gemini prompt returns NO_SPEECH on silence; optional filler/repetition cleanup.
- Mic can be toggled with ⌘⇧M (global) or the mic button; the transcript lands in the field for review unless "Send as soon as transcription finishes" is on.
- TTS: realtime sessions get an explicit text-to-speech-reader framing so Gemini Live reads the reply instead of answering it; accent support is documented per provider.

## 0.1.13 — 2026-09-05

- Waypoint pills: parentheses are consumed (no stray "(" around a pill), restyled as arcane-blue capsules with a gold pin instead of solid gold, and "Copied /way …" feedback is scoped to the entry that was clicked.
- Speech: clicking a speaker button now resolves the answer from the current session by id, and the speech queue drops its engine on stop so a stale buffer can't read a previous reply.

## 0.1.12 — 2026-09-05

- Coordinates render as inline gold pills inside answers ("📍 36, 44") with a real button hit target, wrapping with the text instead of plain cyan links.
- Provider pickers unified: same labels across inference, TTS, and STT; Custom (OpenAI-compatible) is last everywhere; TTS providers explain System vs Gemini (HTTP) vs Gemini Live (direct WebSocket) vs Realtime gateway vs Custom.
- Defaults are explicit: model/voice fields show "Default: …" and a "Use default" action instead of relying on blank placeholders.

## 0.1.11 — 2026-09-05

- Security: per-target API keys (a voice/STT request can no longer borrow the active chat provider's key); legacy plaintext keys are scrubbed from UserDefaults and skipped during migration.
- Security: Gemini auth moves from `?key=` query strings to `x-goog-api-key`; markdown image rendering is https-only; chat-log `/ask` injection is opt-in (`allowChatLogAsks`, default off).
- Release: app code-signed with `com.apple.security.device.audio-input`; CI runs with read-only token and publishes from a separate write job; tag releases fail closed without signing secrets; unsafe version strings and shared `/tmp` paths removed from scripts.
- Copy: tagline and hero clarify "answers in character" instead of "lore-grounded"; repo description updated.

## 0.1.10 — 2026-12-05

- Realtime TTS: verified Bifrost proxies Gemini Live through `/v1/realtime`; default model is back to `gemini/gemini-4-live` and the incorrect "gemini unsupported" guard is removed. Direct "Gemini Live" provider retained.
- Settings consistency: one control size, themed primary buttons (Test Connection / Test Voice gold), shared picker width, add-on actions moved to the section header's ellipsis so Rescan and Update align; update label shows the target version.

## 0.1.9 — 2026-12-05

- TTS: new "Gemini Live (direct)" provider (Google BidiGenerateContent WebSocket, Gemini key); Realtime now defaults to `openai/gpt-realtime` and refuses Gemini models with an explanation, since gateway `/v1/realtime` only proxies OpenAI/Azure/Nova Sonic.
- Language naming unified as "English (UK) · en-GB" across TTS accent and speech recognizer, with help badges explaining the difference.
- Add-ons: update affordance shows `v0.1.5 → v0.1.9` and a versioned "Update to 0.1.9" label.

## 0.1.8 — 2026-12-05

- Release: notarize + staple the `.app` before packaging the DMG (offline Gatekeeper for copied-out apps), assert `spctl --assess --type exec` on the app, and fail closed when a signed build has no notary profile.
- About window (menu bar → About Chromie): version/build, bundled addon version, macOS/arch, provider, chat-log and data paths, GitHub/Releases/Issues links, Copy Diagnostics.

## 0.1.7 — 2026-12-04

- Settings cleanup: section help via `SettingsSection` badge slot; Voice Input tip moved to a help badge; model field hidden for Apple Speech; recognizer language is a BCP-47 picker matching the accent picker.
- Gemini speech-to-text default is `gemini-3.5-flash-lite`.
- Add-ons moved into the WoW tab; rows now choose Install/Update/Up-to-date automatically, secondary actions live in an ellipsis menu, and removal (with optional SavedVariables) is confirmed in a dialog.

## 0.1.6 — 2026-12-04

- Fix per-character enabling for nested `WTF/Account/<account>/<realm>/<character>/AddOns.txt`.
- Add `--install-addon <client root>` headless path (used by the Add-ons tab and tests).

## 0.1.5 — 2026-12-04

- In-app Add-ons tab: detects WoW installs, installs/updates the bundled Chromie addon, enables it per character, and removes it (optionally with SavedVariables).
- App bundle now ships `Contents/Resources/Chromie-addon/Chromie` for release-correct installs.

## 0.1.4 — 2026-12-04

- Voice input: mic button in the composer with Apple Speech (on-device), Gemini inline-audio transcription, and OpenAI-compatible `/audio/transcriptions`; auto-send option; Voice tab section with provider/model/language/key override.
- Microphone and Speech Recognition usage strings added; keys stored in the login keychain.

## 0.1.2 — 2026-12-04

- Bronze/arcane theme: gold chrome for controls, arcane blue for links and coordinates; Ask button no longer uses the system blue accent.
- Collapse-to-title-bar control grouped with close; instant resize (removed the pre-jump animation).
- Module split: `App/`, `State/`, `Views/`, `DesignSystem`, `Keychain`, `PathWatcher`.
- FSEvents watchers replace 5 s / 250 ms polling for SavedVariables and chat log.
- API keys move from UserDefaults to the login keychain.
- Addon: `/chromie` status + `/chromie test`, chat-input-ready notice, addon enabled for existing characters.
- README: real app icon hero and in-product screenshot; agent/dev docs split into `AGENTS.md`.

## 0.1.0 — 2026-12-04

First public release.

- Extracted the companion app and its in-game bridge from the private Bespoke addon into a self-contained project (`app/` + `addon/`).
- Renamed the app, module, and bundle identifier to Chromie (`sh.trav.chromie`).
- Addon: dedicated **Chromie** chat tab where plain text is treated as a question; `/ask`, `/next`, `/dun`, `/way`.
- Overlay: inline clickable waypoint chips, thinner scrollbars, overlay hides when WoW isn't focused (with pin/settings override), settings reachable without WoW running.
- Release pipeline: universal build, DMG, optional Developer ID signing + notarization, Homebrew cask.
