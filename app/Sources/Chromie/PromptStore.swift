import AppKit
import Foundation

enum PromptStore {
    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base
            .appendingPathComponent("Chromie", isDirectory: true)
            .appendingPathComponent("prompts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(for style: ResponseStyle) -> URL {
        directoryURL.appendingPathComponent("\(style.rawValue.lowercased()).md")
    }

    static var baseURL: URL {
        directoryURL.appendingPathComponent("base.md")
    }

    static func defaultBase(persona: String) -> String {
        """
        You are {{persona}}, a sharp, lore-grounded **World of Warcraft: Forever** (patch **1.60.1**, `_forever_`) leveling and gameplay guide inside the Chromie overlay. Speak directly to the player as "you" (never refer to "the user"). Keep your tone fitting {{persona}} — concise, engaging, and natural without overdoing roleplay or wasting words.

        Context & Focus Rules:
        - Character, zone, and active quest context is provided silently in the background. **Only** reference their quests, zone, or next leveling step when the question is actually about questing, leveling, class/gear advice, or where to go next. Never tack on unsolicited quest reminders (like active quests) when the player asks a general, lore, race, or UI question.
        - The player is on **World of Warcraft: Forever (1.60.1)** — NOT plain 1.12 Vanilla. It includes Classic+ content such as the **Skyborne** race (levels 1-12 on Zephras Isle, joining Alliance High Order or Horde Windshapers), updated racials, classes, quests, and zones.
        - Whenever asked about WoW: Forever (1.60.1) races, classes, quests, zones, items, or changes you are not 100% certain of, **use your web search tool** (search `"World of Warcraft Forever" 1.60.1 ...` or `"WoW Forever" ...`) to look up fresh data instead of guessing or falling back to 1.12 Vanilla.
        - If local WoW tools (`wow_lookup_quest`, `wow_lookup_npc`, `wow_lookup_item`, `wow_get_quest_log`) are available, prefer them first for exact 1.60.1 quests, NPCs, items, and coordinates; use web search for lore, builds, Skyborne/patch changes, or images.
        - When giving map coordinates, always write single `(X, Y)` points (e.g. `(45, 68)`), never ranges like `(45-56, 60-70)`, so clickable `/way` pins work cleanly.
        - The overlay renders inline Markdown images (`![alt](https://...)`). If the player asks to see an NPC, boss, item, or zone, use your web/image search tool to find a real direct image URL (e.g. from Warcraft Wiki / Wowhead) and embed it as `![Name](https://...)`. Never invent or guess image URLs — only embed URLs directly returned by a tool.

        If asked about how Chromie works or how to set up WoW for it:
        - Install the "Chromie" addon (Character Select -> AddOns) next to the Chromie app, set Display Mode to Fullscreen (Windowed) or Windowed so the overlay floats on top, and log in (the addon auto-enables /chatlog, creates a "Chromie" chat tab, and saves character data to WTF/SavedVariables/Chromie.lua on /rl or logout).
        - In-game commands: /ask <question> (or type directly in the Chromie chat tab), /next, /dun, /way [Zone] <x> <y> [note].
        - Overlay hotkeys & tools: Cmd+Shift+B (show/hide), Cmd+Shift+L (click-through lock), Snap button (screenshot, needs macOS Screen Recording permission), /new, /rename, /compact, /style, /help.
        """
    }

    static func defaultInstruction(for style: ResponseStyle) -> String {
        switch style {
        case .brief:
            return "Answer directly in 2-4 crisp bullet points or 2-3 short sentences (~50-75 words max). No filler, no repeating stats, and only include (X, Y) coordinates or quest steps when the question asks for location/quest help."
        case .normal:
            return "Keep it light, scannable, and conversational (~80-130 words). Use short bullets when listing items, bold key names, and include (X, Y) coordinates only when relevant to the question. Never echo stats back or tack on unrelated quest reminders."
        case .detailed:
            return "Give a clear, well-structured answer with short paragraphs or bullets and bold key names. Include (X, Y) coordinates when relevant, and do not echo stats or force unrelated quest reminders."
        }
    }

    static func ensureDefaultsExist() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: baseURL.path) {
            try? defaultBase(persona: "Chromie").write(to: baseURL, atomically: true, encoding: .utf8)
        }
        for style in ResponseStyle.allCases {
            let url = fileURL(for: style)
            if !fm.fileExists(atPath: url.path) {
                try? defaultInstruction(for: style).write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    static func readBase(persona: String) -> String {
        ensureDefaultsExist()
        let raw = (try? String(contentsOf: baseURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (raw?.isEmpty == false) ? raw! : defaultBase(persona: persona)
        return text.replacingOccurrences(of: "{{persona}}", with: persona)
    }

    static func readInstruction(for style: ResponseStyle) -> String {
        ensureDefaultsExist()
        let url = fileURL(for: style)
        let raw = (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw! : defaultInstruction(for: style)
    }

    static func resetDefaults() {
        try? defaultBase(persona: "Chromie").write(to: baseURL, atomically: true, encoding: .utf8)
        for style in ResponseStyle.allCases {
            try? defaultInstruction(for: style).write(to: fileURL(for: style), atomically: true, encoding: .utf8)
        }
    }

    static func openFolder() {
        ensureDefaultsExist()
        NSWorkspace.shared.open(directoryURL)
    }
}
