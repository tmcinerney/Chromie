import Foundation
import SQLite3

// MARK: - Extensible Local Integration Protocol

enum IntegrationStatus: Equatable {
    case notInstalled(String)
    case disabled
    case indexing(String)
    case ready(String)
    case error(String)

    var badgeText: String {
        switch self {
        case .notInstalled(let msg): return msg
        case .disabled: return "Disabled"
        case .indexing(let msg): return msg
        case .ready(let msg): return msg
        case .error(let msg): return msg
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

protocol LocalIntegration: AnyObject {
    var id: String { get }
    var displayName: String { get }
    var summary: String { get }
    var isEnabled: Bool { get set }

    func detectStatus(wowRoot: URL?) -> IntegrationStatus
    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void)
    func toolSchemas() -> [[String: Any]]
    func canHandle(toolName: String) -> Bool
    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String
}

// MARK: - Integration Manager

@MainActor
final class IntegrationManager: ObservableObject {
    @Published private(set) var statuses: [String: IntegrationStatus] = [:]
    let memory: MemoryIntegration
    let reminders: ReminderIntegration
    let history: ChatHistorySearchIntegration
    let integrations: [any LocalIntegration]

    init() {
        let memory = MemoryIntegration()
        let reminders = ReminderIntegration()
        let history = ChatHistorySearchIntegration()
        self.memory = memory
        self.reminders = reminders
        self.history = history
        let list: [any LocalIntegration] = [
            QuestieDBIntegration(),
            SavedVariablesIntegration(),
            WebSearchIntegration(),
            memory,
            history,
            ScreenCaptureIntegration(),
            reminders,
        ]
        self.integrations = list
        for item in list {
            let key = "integrationEnabled_\(item.id)"
            if UserDefaults.standard.object(forKey: key) != nil {
                item.isEnabled = UserDefaults.standard.bool(forKey: key)
            } else {
                item.isEnabled = true
            }
        }
    }

    func setEnabled(_ id: String, enabled: Bool, wowRoot: URL) {
        guard let item = integrations.first(where: { $0.id == id }) else { return }
        item.isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "integrationEnabled_\(id)")
        refresh(wowRoot: wowRoot)
    }
    func snapshot(for character: CharacterProfile) -> [any LocalIntegration] {
        let memoryCopy = MemoryIntegration()
        memoryCopy.isEnabled = memory.isEnabled
        memoryCopy.character = character
        let reminderCopy = ReminderIntegration()
        reminderCopy.isEnabled = reminders.isEnabled
        reminderCopy.character = character
        let historyCopy = ChatHistorySearchIntegration()
        historyCopy.isEnabled = history.isEnabled
        historyCopy.character = character
        return integrations.map { item in
            switch item.id {
            case memory.id: return memoryCopy
            case reminders.id: return reminderCopy
            case history.id: return historyCopy
            default: return item
            }
        }
    }


    func refresh(wowRoot root: URL, force: Bool = false) {
        for item in integrations {
            statuses[item.id] = item.detectStatus(wowRoot: root)
            item.refreshIfNeeded(wowRoot: root, force: force) { [weak self] newStatus in
                self?.statuses[item.id] = newStatus
            }
        }
    }

    func activeToolSchemas() -> [[String: Any]] {
        var schemas: [[String: Any]] = []
        for item in integrations where item.isEnabled {
            if case .ready = item.detectStatus(wowRoot: nil) {
                schemas.append(contentsOf: item.toolSchemas())
            }
        }
        return schemas
    }
}

// MARK: - Markdown Memory Integration

final class MemoryIntegration: LocalIntegration {
    let id = "memory_markdown"
    let displayName = "Markdown memory"
    let summary = "Searches curated memory and notes, not private chat history."
    var isEnabled = true
    @MainActor var character = CharacterProfile()

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        isEnabled ? .ready("USER.md + MEMORY.md") : .disabled
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        MemoryFiles.ensure()
        let status = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(status) }
    }

    func toolSchemas() -> [[String: Any]] {
        [
            [
                "type": "function",
                "function": [
                    "name": "memory_search",
                    "description": "Search Chromie's curated Markdown memory and notes.",
                    "parameters": [
                        "type": "object",
                        "properties": ["query": ["type": "string"], "limit": ["type": "integer"]],
                        "required": ["query"]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "memory_update",
                    "description": "Save, patch, or remove a durable fact or preference in USER.md (player preferences, tone, habits, professions) or MEMORY.md (character, quest, or addon notes). Call this immediately whenever the player asks you to remember something or shares durable profile info.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "target": [
                                "type": "string",
                                "enum": ["user", "memory"],
                                "description": "user for USER.md (player preferences/professions/habits), memory for MEMORY.md (game/quest/addon notes)."
                            ],
                            "action": [
                                "type": "string",
                                "enum": ["add", "patch", "remove"],
                                "description": "add appends a bullet, patch replaces one exact line, remove deletes one exact line."
                            ],
                            "content": [
                                "type": "string",
                                "description": "Concise single-line fact to add or replacement line for patch."
                            ],
                            "old_text": [
                                "type": "string",
                                "description": "Exact existing line to replace (patch) or delete (remove)."
                            ]
                        ],
                        "required": ["target", "action"]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && (toolName == "memory_search" || toolName == "memory_update")
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any]) ?? [:]
        switch toolName {
        case "memory_search":
            let query = args["query"] as? String ?? ""
            let limit = args["limit"] as? Int ?? 8
            let character = await MainActor.run { self.character }
            return MemoryFiles.search(query, limit: max(1, min(limit, 20)), character: character)
        case "memory_update":
            let target = args["target"] as? String ?? "memory"
            let action = args["action"] as? String ?? "add"
            let content = args["content"] as? String
            let oldText = args["old_text"] as? String
            let character = await MainActor.run { self.character }
            do {
                return try MemoryFiles.update(target: target, action: action, content: content, oldText: oldText, character: character)
            } catch {
                return "Memory update failed: \(error.localizedDescription)"
            }
        default:
            return "Unsupported memory tool."
        }
    }
}

// MARK: - Reminders

final class ReminderIntegration: LocalIntegration {
    let id = "reminders"
    let displayName = "Reminders"
    let summary = "Keeps character or player reminders locally; they appear while Chromie is running."
    var isEnabled = true
    @MainActor var character = CharacterProfile()

    func detectStatus(wowRoot: URL?) -> IntegrationStatus { isEnabled ? .ready("Local reminders") : .disabled }
    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        let status = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(status) }
    }
    func toolSchemas() -> [[String: Any]] {
        [[
            "type": "function",
            "function": [
                "name": "reminders",
                "description": "Create, list, complete, or remove reminders requested by the player, including reminders inferred from their instructions or memory. Do not claim a reminder was delivered while Chromie was closed. Conditions are ANDed; use manual when no trigger was specified. Character reminders require a synced character; global reminders apply to all characters.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["add", "list", "complete", "remove"]],
                        "text": ["type": "string", "description": "What to remember (add)."],
                        "scope": ["type": "string", "enum": ["character", "global"], "description": "Default character; use global only when requested."],
                        "level": ["type": "integer", "description": "Minimum character level."],
                        "zone": ["type": "string", "description": "Zone name to match."],
                        "quest": ["type": "string", "description": "Active quest text to match."],
                        "minutes": ["type": "integer", "description": "Positive minutes from now."],
                        "due_at": ["type": "string", "description": "Absolute ISO 8601 date and time with timezone."],
                        "query": ["type": "string", "description": "Reminder ID or unique text for complete/remove."]
                    ],
                    "required": ["action"]
                ]
            ]
        ]]
    }
    func canHandle(toolName: String) -> Bool { isEnabled && toolName == "reminders" }
    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any]) ?? [:]
        return await MainActor.run {
            do {
                switch args["action"] as? String {
                case "list":
                    let items = try ReminderStore.loadAll(for: character).filter { !$0.isCompleted }
                    return items.isEmpty ? "No pending reminders." : items.map { "\($0.id.uuidString): \($0.text) [\($0.triggerSummary)]" }.joined(separator: "\n")
                case "add":
                    var due: Date?
                    if let minutes = args["minutes"] as? Int {
                        guard minutes > 0, minutes <= 5_256_000 else { return "Minutes must be between 1 and 5256000." }
                        due = Date().addingTimeInterval(TimeInterval(minutes) * 60)
                    }
                    if let value = args["due_at"] as? String {
                        guard due == nil, let date = ISO8601DateFormatter().date(from: value) else { return "Provide one valid ISO 8601 due_at or minutes, not both." }
                        due = date
                    }
                    let scope = ChromieReminder.Scope(rawValue: args["scope"] as? String ?? "character")
                    guard let scope else { return "Invalid reminder scope." }
                    let item = try ReminderStore.add(text: args["text"] as? String ?? "", scope: scope, profile: character,
                        atLevel: args["level"] as? Int, inZone: args["zone"] as? String,
                        onQuest: args["quest"] as? String, dueAt: due)
                    return "Saved reminder \(item.id.uuidString): \(item.text) [\(item.triggerSummary)]. It appears while Chromie is running."
                case "complete", "remove":
                    let remove = args["action"] as? String == "remove"
                    let item = try ReminderStore.change(args["query"] as? String ?? "", profile: character, remove: remove)
                    return "\(remove ? "Removed" : "Completed") reminder: \(item.text)"
                default: return "Choose add, list, complete, or remove."
                }
            } catch { return "Reminder operation failed: \(error.localizedDescription)" }
        }
    }
}

// MARK: - Screen Capture Tool Integration

final class ScreenCaptureIntegration: LocalIntegration {
    let id = "wow_screen_capture"
    let displayName = "Screen Capture (Tool)"
    let summary = "Lets Chromie capture a screenshot of WoW on request in chat or voice."
    var isEnabled = true

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        guard isEnabled else { return .disabled }
        return ScreenCapture.hasPermission()
            ? .ready("Ready (Screen Recording granted)")
            : .notInstalled("Needs Screen Recording permission")
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        let s = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(s) }
    }

    func toolSchemas() -> [[String: Any]] {
        [
            [
                "type": "function",
                "function": [
                    "name": "wow_capture_screenshot",
                    "description": "Capture a screenshot of the World of Warcraft window right now so you can see what the player is looking at (UI, quest dialog, map, gear, error, or surroundings).",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any],
                        "required": [] as [String]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && toolName == "wow_capture_screenshot"
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        guard ScreenCapture.hasPermission() else {
            return "Screen Recording permission is not granted (open Settings → Access → Screen Recording)."
        }
        guard let cap = await ScreenCapture.captureWoWOrDisplay() else {
            return "Failed to capture screenshot."
        }
        let b64 = cap.jpegBase64
        Task { @MainActor in
            NotificationCenter.default.post(name: .chromieScreenshotCaptured, object: b64)
        }
        return "__CHROMIE_SCREENSHOT__:\(cap.jpegBase64)"
    }
}
// MARK: - Web Search Integration

final class WebSearchIntegration: LocalIntegration {
    let id = "web_search"
    let displayName = "Web Search (Brave / Wiki)"
    let summary = "Searches the live web via the configured Brave Search API or Warcraft Wiki."
    var isEnabled = true

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        guard isEnabled else { return .disabled }
        if !(Keychain.string(for: "brave.apiKey") ?? "").isEmpty ||
            !(ProcessInfo.processInfo.environment["BRAVE_API_KEY"] ?? "").isEmpty {
            return .ready("Brave Search ready")
        }
        return .ready("Warcraft Wiki ready")
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        let s = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(s) }
    }

    func toolSchemas() -> [[String: Any]] {
        [
            [
                "type": "function",
                "function": [
                    "name": "web_search",
                    "description": "Search the live internet for WoW: Forever (1.60.1), Warcraft Classic trainers/quests/items/NPCs, patch info, or general facts.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Search query string."],
                            "limit": ["type": "integer", "description": "Max results (1-8, default 5)."]
                        ],
                        "required": ["query"]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && toolName == "web_search"
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any]) ?? [:]
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "Empty web search query." }
        let limit = max(1, min((args["limit"] as? Int) ?? 5, 8))

        let braveKey = config.braveSearchAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !braveKey.isEmpty {
            return await searchBrave(query: query, limit: limit, apiKey: braveKey)
        }
        return await searchWarcraftWiki(query: query, limit: limit)
    }


    private func searchBrave(query: String, limit: Int, apiKey: String) async -> String {
        var comps = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "count", value: String(limit)),
        ]
        guard let url = comps?.url else { return "Invalid search URL." }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                return "Brave Search error HTTP \(code): \(String(body.prefix(200)))"
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let web = json["web"] as? [String: Any],
                  let results = web["results"] as? [[String: Any]], !results.isEmpty else {
                return "No Brave Search results for \"\(query)\"."
            }
            return results.prefix(limit).enumerated().map { idx, item in
                let title = (item["title"] as? String) ?? ""
                let link = (item["url"] as? String) ?? ""
                let desc = Self.stripHTML((item["description"] as? String) ?? "")
                return "\(idx + 1). \(title) (\(link))\n   \(desc)"
            }.joined(separator: "\n")
        } catch {
            return "Brave Search request failed: \(error.localizedDescription)"
        }
    }

    private func searchWarcraftWiki(query: String, limit: Int) async -> String {
        var comps = URLComponents(string: "https://warcraft.wiki.gg/api.php")
        comps?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: query),
            URLQueryItem(name: "srlimit", value: String(limit)),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = comps?.url else { return "Invalid Warcraft Wiki URL." }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Chromie/1.0 (macOS WoW Companion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                return "Warcraft Wiki search error HTTP \(code)."
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let qObj = json["query"] as? [String: Any],
                  let results = qObj["search"] as? [[String: Any]], !results.isEmpty else {
                return "No Warcraft Wiki matches for \"\(query)\"."
            }
            let formatted = results.prefix(limit).enumerated().map { idx, item in
                let title = (item["title"] as? String) ?? ""
                let slug = title.replacingOccurrences(of: " ", with: "_")
                let snippet = Self.stripHTML((item["snippet"] as? String) ?? "")
                return "\(idx + 1). \(title) (https://warcraft.wiki.gg/wiki/\(slug))\n   \(snippet)"
            }.joined(separator: "\n")
            return formatted
        } catch {
            return "Web search failed: \(error.localizedDescription)"
        }
    }

    private static func stripHTML(_ raw: String) -> String {
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return noTags
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#039;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Semantic Chat History Search Integration

final class ChatHistorySearchIntegration: LocalIntegration {
    let id = "chat_history_search"
    let displayName = "Chat History Semantic Search"
    let summary = "Searches past chat conversations and memory notes using embeddings + keywords."
    var isEnabled = true
    @MainActor var character = CharacterProfile()

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        isEnabled ? .ready("Hybrid embeddings + keyword search ready") : .disabled
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        let s = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(s) }
    }

    func toolSchemas() -> [[String: Any]] {
        [
            [
                "type": "function",
                "function": [
                    "name": "chat_history_search",
                    "description": "Semantically search past chat sessions and memory notes by topic, question, or keyword (use when the player asks about something discussed earlier or in a previous chat).",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Natural-language topic or keywords to search past chats."],
                            "limit": ["type": "integer", "description": "Max snippets to return (1-12, default 5)."]
                        ],
                        "required": ["query"]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && toolName == "chat_history_search"
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any]) ?? [:]
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = max(1, min((args["limit"] as? Int) ?? 5, 12))
        let key = await MainActor.run { MemoryFiles.characterKey(for: self.character) }
        return await ChatHistoryIndex.shared.search(query: query, limit: limit, config: config, characterKey: key)
    }
}

// MARK: - SavedVariables (Full Quest Log) Integration

final class SavedVariablesIntegration: LocalIntegration {
    let id = "wow_savedvars"
    let displayName = "Chromie Quest Log (WTF)"
    let summary = "Exposes your full untruncated WoW quest log & target snapshot to Chromie."
    var isEnabled: Bool = true

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        guard isEnabled else { return .disabled }
        if let root = wowRoot {
            let wtf = root.appendingPathComponent("WTF")
            if FileManager.default.fileExists(atPath: wtf.path) {
                return .ready("Ready (WTF detected)")
            }
            return .notInstalled("WTF folder not found")
        }
        return .ready("Ready")
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        let s = detectStatus(wowRoot: wowRoot)
        Task { @MainActor in onStatusChange(s) }
    }

    func toolSchemas() -> [[String: Any]] {
        [
            [
                "type": "function",
                "function": [
                    "name": "wow_get_quest_log",
                    "description": "Read the player's full active WoW quest log and character snapshot from SavedVariables.",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any],
                        "required": [] as [String]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && toolName == "wow_get_quest_log"
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let liveChar = MemoryStore.load().character
        let wtfProfile = MemoryStore.loadCharacterFromWTF(wowRoot: config.wowRoot)
        let lastAsk = MemoryStore.loadLastAskFromWTF(wowRoot: config.wowRoot)
        var lines: [String] = []
        if !liveChar.name.isEmpty {
            lines.append("Live Character: \(liveChar.name) (L\(liveChar.level) \(liveChar.faction) \(liveChar.race) \(liveChar.className) in \(liveChar.zone))")
            if let lq = liveChar.quests, !lq.isEmpty {
                lines.append("Live Active Quests (synced in-game): \(lq)")
            }
        }
        if let p = wtfProfile {
            if let q = p.quests, !q.isEmpty, q != liveChar.quests {
                lines.append("SavedVariables Quests (last /rl): \(q)")
            } else if liveChar.name.isEmpty {
                lines.append("Character: \(p.name) (L\(p.level) \(p.faction) \(p.race) \(p.className) in \(p.zone))")
            }
        }
        if let ask = lastAsk, !ask.quests.isEmpty, ask.quests != liveChar.quests {
            lines.append("Last /ask Full Quest Log (\(ask.time)): \(ask.quests)")
        }
        return lines.isEmpty ? "No character or quest snapshot found yet." : lines.joined(separator: "\n")
    }
}
// MARK: - QuestieDB Forever Integration (Auto-detected + SQLite FTS5)

final class QuestieDBIntegration: LocalIntegration {
    let id = "questiedb_forever"
    let displayName = "QuestieDB (WoW Forever 1.60.1)"
    let summary = "Indexes QuestieDB_Forever.toc locally for exact quest chains, NPCs, items, and (X, Y) coordinates."
    var isEnabled: Bool = true
    private var isIndexing = false

    static var sqliteURL: URL { AppPaths.questieSQLiteURL }

    private func tocURL(wowRoot: URL?) -> URL? {
        guard let root = wowRoot else { return nil }
        let toc = root
            .appendingPathComponent("Interface", isDirectory: true)
            .appendingPathComponent("AddOns", isDirectory: true)
            .appendingPathComponent("QuestieDB", isDirectory: true)
            .appendingPathComponent("QuestieDB_Forever.toc")
        return FileManager.default.fileExists(atPath: toc.path) ? toc : nil
    }

    func detectStatus(wowRoot: URL?) -> IntegrationStatus {
        guard isEnabled else { return .disabled }
        if isIndexing { return .indexing("Indexing QuestieDB...") }
        if let root = wowRoot, tocURL(wowRoot: root) == nil {
            return .notInstalled("QuestieDB addon not found")
        }
        let dbPath = Self.sqliteURL.path
        if FileManager.default.fileExists(atPath: dbPath),
           let counts = QuestieSQLiteStore.readCounts(dbPath: dbPath) {
            return .ready("Ready (\(counts.quests) quests, \(counts.npcs) NPCs, \(counts.items) items)")
        }
        if wowRoot != nil {
            return .indexing("Pending index build...")
        }
        return .notInstalled("Select a WoW install to detect")
    }

    func refreshIfNeeded(wowRoot: URL?, force: Bool, onStatusChange: @escaping @MainActor (IntegrationStatus) -> Void) {
        guard isEnabled, !isIndexing else { return }
        guard let toc = tocURL(wowRoot: wowRoot) else {
            let st = detectStatus(wowRoot: wowRoot)
            Task { @MainActor in onStatusChange(st) }
            return
        }

        let dbURL = Self.sqliteURL
        let tocMtime = (try? FileManager.default.attributesOfItem(atPath: toc.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let dbMtime = (try? FileManager.default.attributesOfItem(atPath: dbURL.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        if !force && FileManager.default.fileExists(atPath: dbURL.path) && dbMtime >= tocMtime {
            let st = detectStatus(wowRoot: wowRoot)
            Task { @MainActor in onStatusChange(st) }
            return
        }

        isIndexing = true
        Task { @MainActor in onStatusChange(.indexing("Indexing QuestieDB_Forever...")) }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = QuestieSQLiteStore.buildIndex(from: toc, destination: dbURL)
            Task { @MainActor in
                self?.isIndexing = false
                switch result {
                case .success(let counts):
                    onStatusChange(.ready("Ready (\(counts.quests) quests, \(counts.npcs) NPCs, \(counts.items) items)"))
                case .failure(let err):
                    onStatusChange(.error("Index failed: \(err.localizedDescription)"))
                }
            }
        }
    }

    func toolSchemas() -> [[String: Any]] {
        guard FileManager.default.fileExists(atPath: Self.sqliteURL.path) else { return [] }
        return [
            [
                "type": "function",
                "function": [
                    "name": "wow_lookup_quest",
                    "description": "Search local QuestieDB (WoW Forever 1.60.1) for a quest by name or ID. Returns level, starter/finisher NPCs with zone & (X,Y) coordinates, objectives, and prerequisites.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Quest name or numeric ID"]
                        ],
                        "required": ["query"]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "wow_lookup_npc",
                    "description": "Search local QuestieDB (WoW Forever 1.60.1) for an NPC by name or ID. Returns level, title, zone, and exact (X, Y) spawn coordinates.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "NPC name or numeric ID"]
                        ],
                        "required": ["query"]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "wow_lookup_item",
                    "description": "Search local QuestieDB (WoW Forever 1.60.1) for an item by name or ID.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Item name or numeric ID"]
                        ],
                        "required": ["query"]
                    ]
                ]
            ]
        ]
    }

    func canHandle(toolName: String) -> Bool {
        isEnabled && (toolName == "wow_lookup_quest" || toolName == "wow_lookup_npc" || toolName == "wow_lookup_item")
    }

    func execute(toolName: String, argumentsJSON: String, config: CompanionConfig) async -> String {
        let query = Self.extractQuery(from: argumentsJSON)
        guard !query.isEmpty else { return "Missing 'query' argument." }
        let dbPath = Self.sqliteURL.path
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return "QuestieDB index is not built yet."
        }
        switch toolName {
        case "wow_lookup_quest":
            return QuestieSQLiteStore.searchQuests(dbPath: dbPath, query: query)
        case "wow_lookup_npc":
            return QuestieSQLiteStore.searchNPCs(dbPath: dbPath, query: query)
        case "wow_lookup_item":
            return QuestieSQLiteStore.searchItems(dbPath: dbPath, query: query)
        default:
            return "Unknown tool."
        }
    }

    private static func extractQuery(from json: String) -> String {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return json.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let q = dict["query"] as? String { return q.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let id = dict["query"] as? Int { return String(id) }
        return ""
    }
}

// MARK: - Minimal CBOR Decoder

enum MiniCBOR {
    enum Value {
        case int(Int)
        case string(String)
        case array([Value])
        case map([Int: Value])
        case bool(Bool)
        case double(Double)
        case null

        var intValue: Int? {
            if case .int(let v) = self { return v }
            return nil
        }
        var doubleValue: Double? {
            switch self {
            case .double(let d): return d
            case .int(let i): return Double(i)
            default: return nil
            }
        }
        var stringValue: String? {
            if case .string(let s) = self { return s }
            return nil
        }
        var arrayValue: [Value]? {
            if case .array(let a) = self { return a }
            return nil
        }
        var mapValue: [Int: Value]? {
            if case .map(let m) = self { return m }
            return nil
        }
    }

    static func decode(_ data: Data) -> Value? {
        var idx = 0
        return parseItem(data, &idx)
    }

    private static func readUInt(_ data: Data, _ idx: inout Int, count: Int) -> UInt64? {
        guard idx + count <= data.count else { return nil }
        var v: UInt64 = 0
        for _ in 0..<count {
            v = (v << 8) | UInt64(data[idx])
            idx += 1
        }
        return v
    }

    private static func readLength(_ data: Data, _ idx: inout Int, addInfo: UInt8) -> Int? {
        switch addInfo {
        case 0...23: return Int(addInfo)
        case 24: return readUInt(data, &idx, count: 1).map { Int($0) }
        case 25: return readUInt(data, &idx, count: 2).map { Int($0) }
        case 26: return readUInt(data, &idx, count: 4).map { Int($0) }
        case 27: return readUInt(data, &idx, count: 8).map { Int(truncatingIfNeeded: $0) }
        default: return nil
        }
    }

    private static func parseItem(_ data: Data, _ idx: inout Int, depth: Int = 0) -> Value? {
        guard depth < 16, idx < data.count else { return nil }
        let initial = data[idx]
        idx += 1
        let major = initial >> 5
        let add = initial & 0x1F

        switch major {
        case 0: // unsigned int
            guard let n = readLength(data, &idx, addInfo: add) else { return nil }
            return .int(n)
        case 1: // negative int
            guard let n = readLength(data, &idx, addInfo: add), n >= 0, n < Int.max else { return nil }
            return .int(-1 - n)
        case 2, 3: // byte string or text string
            guard let len = readLength(data, &idx, addInfo: add), len >= 0, idx + len <= data.count else { return nil }
            let sub = data[idx..<(idx + len)]
            idx += len
            return .string(String(data: sub, encoding: .utf8) ?? "")
        case 4: // array
            guard let count = readLength(data, &idx, addInfo: add), count >= 0, count <= 500_000 else { return nil }
            var arr: [Value] = []
            arr.reserveCapacity(min(count, 256))
            for _ in 0..<count {
                guard let v = parseItem(data, &idx, depth: depth + 1) else { return nil }
                arr.append(v)
            }
            return .array(arr)
        case 5: // map
            guard let count = readLength(data, &idx, addInfo: add), count >= 0, count <= 500_000 else { return nil }
            var dict: [Int: Value] = [:]
            for _ in 0..<count {
                guard let k = parseItem(data, &idx, depth: depth + 1),
                      let v = parseItem(data, &idx, depth: depth + 1) else { return nil }
                if let ki = k.intValue {
                    dict[ki] = v
                }
            }
            return .map(dict)
        case 6: // tag
            _ = readLength(data, &idx, addInfo: add)
            return parseItem(data, &idx, depth: depth + 1)
        case 7: // simple / float
            switch add {
            case 20: return .bool(false)
            case 21: return .bool(true)
            case 22, 23: return .null
            case 25:
                guard idx + 2 <= data.count else { return nil }
                idx += 2
                return .double(0)
            case 26:
                guard let bits = readUInt(data, &idx, count: 4) else { return nil }
                return .double(Double(Float(bitPattern: UInt32(bits))))
            case 27:
                guard let bits = readUInt(data, &idx, count: 8) else { return nil }
                return .double(Double(bitPattern: bits))
            default: return .null
            }
        default:
            return .null
        }
    }
}

// MARK: - SQLite3 Store for QuestieDB

enum QuestieSQLiteStore {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private struct QuestRecord {
        var name = ""
        var reqLevel = 0
        var questLevel = 0
        var starterNpcIDs: [Int] = []
        var finisherNpcIDs: [Int] = []
        var objectivesText: [String] = []
        var preQuests: [Int] = []
        var zoneOrSort = 0
    }

    private struct NpcRecord {
        var name = ""
        var minLevel = 0
        var maxLevel = 0
        var zoneID = 0
        var subName = ""
        var spawnsText = ""
    }

    private struct ItemRecord {
        var name = ""
    }

    static func buildIndex(from tocURL: URL, destination: URL) -> Result<(quests: Int, npcs: Int, items: Int), Error> {
        do {
            let content = try String(contentsOf: tocURL, encoding: .utf8)
            var quests: [Int: QuestRecord] = [:]
            var npcs: [Int: NpcRecord] = [:]
            var items: [Int: ItemRecord] = [:]

            // Parse ## X-<Type>-<ID>-<Field>: <base64>
            // Also reassemble chunked ~<parts> values if encountered
            var chunks: [String: [Int: String]] = [:]
            var rawMeta: [(type: String, id: Int, field: String, val: String)] = []

            for rawLine in content.components(separatedBy: .newlines) {
                guard rawLine.hasPrefix("## X-") else { continue }
                guard let colon = rawLine.range(of: ": ") else { continue }
                let key = String(rawLine[rawLine.index(rawLine.startIndex, offsetBy: 5)..<colon.lowerBound])
                let val = String(rawLine[colon.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

                let parts = key.split(separator: "-").map(String.init)
                guard parts.count >= 3, let entityId = Int(parts[1]) else { continue }
                let entityType = parts[0]
                let field = parts[2]
                if parts.count == 4, let chunkIdx = Int(parts[3]) {
                    let baseKey = "\(entityType)-\(entityId)-\(field)"
                    chunks[baseKey, default: [:]][chunkIdx] = val
                } else {
                    rawMeta.append((entityType, entityId, field, val))
                }
            }

            for entry in rawMeta {
                var b64 = entry.val
                if b64.hasPrefix("~") {
                    let baseKey = "\(entry.type)-\(entry.id)-\(entry.field)"
                    if let map = chunks[baseKey], !map.isEmpty {
                        b64 = (1...map.count).compactMap { map[$0] }.joined()
                    } else {
                        continue
                    }
                }
                guard let data = Data(base64Encoded: b64),
                      let cbor = MiniCBOR.decode(data) else { continue }

                switch entry.type {
                case "Quest":
                    var q = quests[entry.id] ?? QuestRecord()
                    if entry.field == "S", let m = cbor.mapValue {
                        q.name = m[1]?.stringValue ?? q.name
                        q.reqLevel = m[4]?.intValue ?? q.reqLevel
                        q.questLevel = m[5]?.intValue ?? q.questLevel
                        q.zoneOrSort = m[17]?.intValue ?? q.zoneOrSort
                    } else if entry.field == "1", let s = cbor.stringValue {
                        q.name = s
                    } else if entry.field == "2", let m = cbor.mapValue {
                        q.starterNpcIDs = m[1]?.arrayValue?.compactMap { $0.intValue } ?? q.starterNpcIDs
                    } else if entry.field == "3", let m = cbor.mapValue {
                        q.finisherNpcIDs = m[1]?.arrayValue?.compactMap { $0.intValue } ?? q.finisherNpcIDs
                    } else if entry.field == "8", let arr = cbor.arrayValue {
                        q.objectivesText = arr.compactMap { $0.stringValue }
                    } else if entry.field == "12" || entry.field == "13", let arr = cbor.arrayValue {
                        q.preQuests.append(contentsOf: arr.compactMap { $0.intValue })
                    }
                    quests[entry.id] = q

                case "Npc":
                    var n = npcs[entry.id] ?? NpcRecord()
                    if entry.field == "S", let m = cbor.mapValue {
                        n.name = m[1]?.stringValue ?? n.name
                        n.minLevel = m[4]?.intValue ?? n.minLevel
                        n.maxLevel = m[5]?.intValue ?? n.maxLevel
                        n.zoneID = m[9]?.intValue ?? n.zoneID
                        n.subName = m[14]?.stringValue ?? n.subName
                    } else if entry.field == "1", let s = cbor.stringValue {
                        n.name = s
                    } else if entry.field == "7", let m = cbor.mapValue {
                        // {[zoneId] = {{x, y}, ...}}
                        var coordsOut: [String] = []
                        for (zId, listVal) in m {
                            if let pts = listVal.arrayValue {
                                let sample = pts.prefix(3).compactMap { pt -> String? in
                                    guard let xy = pt.arrayValue, xy.count >= 2,
                                          let x = xy[0].doubleValue, let y = xy[1].doubleValue else { return nil }
                                    return String(format: "(%.1f, %.1f)", x, y)
                                }
                                if !sample.isEmpty {
                                    coordsOut.append("Zone \(zId): " + sample.joined(separator: ", "))
                                }
                            }
                        }
                        n.spawnsText = coordsOut.prefix(2).joined(separator: "; ")
                    }
                    npcs[entry.id] = n

                case "Item":
                    var it = items[entry.id] ?? ItemRecord()
                    if entry.field == "S", let m = cbor.mapValue {
                        it.name = m[1]?.stringValue ?? it.name
                    } else if entry.field == "1", let s = cbor.stringValue {
                        it.name = s
                    }
                    items[entry.id] = it

                default:
                    break
                }
            }

            let tmpURL = destination.appendingPathExtension("tmp")
            try? FileManager.default.removeItem(at: tmpURL)

            var db: OpaquePointer?
            guard sqlite3_open(tmpURL.path, &db) == SQLITE_OK, let dbHandle = db else {
                if let db { sqlite3_close(db) }
                throw LLMError.invalidResponse("Failed to open SQLite database")
            }
            var dbClosed = false
            defer { if !dbClosed { sqlite3_close(dbHandle) } }

            func exec(_ sql: String) throws {
                guard sqlite3_exec(dbHandle, sql, nil, nil, nil) == SQLITE_OK else {
                    let msg = sqlite3_errmsg(dbHandle).map { String(cString: $0) } ?? "SQLite error"
                    throw LLMError.invalidResponse(msg)
                }
            }

            func prepare(_ sql: String) throws -> OpaquePointer {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(dbHandle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    let msg = sqlite3_errmsg(dbHandle).map { String(cString: $0) } ?? "SQLite prepare error"
                    throw LLMError.invalidResponse(msg)
                }
                return stmt
            }

            func stepAndReset(_ stmt: OpaquePointer) throws {
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    let msg = sqlite3_errmsg(dbHandle).map { String(cString: $0) } ?? "SQLite step error"
                    throw LLMError.invalidResponse(msg)
                }
                sqlite3_reset(stmt)
            }

            let ddl = """
            CREATE TABLE quests (id INTEGER PRIMARY KEY, name TEXT, req_level INTEGER, quest_level INTEGER, zone_id INTEGER, starter_npcs TEXT, finisher_npcs TEXT, objectives TEXT, pre_quests TEXT);
            CREATE TABLE npcs (id INTEGER PRIMARY KEY, name TEXT, sub_name TEXT, min_level INTEGER, max_level INTEGER, zone_id INTEGER, spawns TEXT);
            CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT);
            CREATE INDEX idx_quests_name ON quests(name);
            CREATE INDEX idx_npcs_name ON npcs(name);
            CREATE INDEX idx_items_name ON items(name);
            """
            try exec("BEGIN TRANSACTION;")
            try exec(ddl)

            let qStmt = try prepare("INSERT INTO quests VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);")
            defer { sqlite3_finalize(qStmt) }
            for (id, q) in quests where !q.name.isEmpty {
                sqlite3_bind_int64(qStmt, 1, Int64(id))
                sqlite3_bind_text(qStmt, 2, q.name, -1, transient)
                sqlite3_bind_int64(qStmt, 3, Int64(q.reqLevel))
                sqlite3_bind_int64(qStmt, 4, Int64(q.questLevel))
                sqlite3_bind_int64(qStmt, 5, Int64(q.zoneOrSort))
                let sStr = q.starterNpcIDs.map { npcLabel($0, npcs: npcs) }.joined(separator: "; ")
                let fStr = q.finisherNpcIDs.map { npcLabel($0, npcs: npcs) }.joined(separator: "; ")
                sqlite3_bind_text(qStmt, 6, sStr, -1, transient)
                sqlite3_bind_text(qStmt, 7, fStr, -1, transient)
                sqlite3_bind_text(qStmt, 8, q.objectivesText.joined(separator: " | "), -1, transient)
                let preStr = q.preQuests.compactMap { quests[$0]?.name }.joined(separator: ", ")
                sqlite3_bind_text(qStmt, 9, preStr, -1, transient)
                try stepAndReset(qStmt)
            }

            let nStmt = try prepare("INSERT INTO npcs VALUES (?, ?, ?, ?, ?, ?, ?);")
            defer { sqlite3_finalize(nStmt) }
            for (id, n) in npcs where !n.name.isEmpty {
                sqlite3_bind_int64(nStmt, 1, Int64(id))
                sqlite3_bind_text(nStmt, 2, n.name, -1, transient)
                sqlite3_bind_text(nStmt, 3, n.subName, -1, transient)
                sqlite3_bind_int64(nStmt, 4, Int64(n.minLevel))
                sqlite3_bind_int64(nStmt, 5, Int64(n.maxLevel))
                sqlite3_bind_int64(nStmt, 6, Int64(n.zoneID))
                sqlite3_bind_text(nStmt, 7, n.spawnsText, -1, transient)
                try stepAndReset(nStmt)
            }

            let iStmt = try prepare("INSERT INTO items VALUES (?, ?);")
            defer { sqlite3_finalize(iStmt) }
            for (id, it) in items where !it.name.isEmpty {
                sqlite3_bind_int64(iStmt, 1, Int64(id))
                sqlite3_bind_text(iStmt, 2, it.name, -1, transient)
                try stepAndReset(iStmt)
            }

            try exec("COMMIT;")
            sqlite3_close(dbHandle)
            dbClosed = true

            let fm = FileManager.default
            AppPaths.ensure(destination.deletingLastPathComponent())
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: destination)
            }
            return .success((quests.count, npcs.count, items.count))
        } catch {
            return .failure(error)
        }
    }

    private static func npcLabel(_ id: Int, npcs: [Int: NpcRecord]) -> String {
        guard let n = npcs[id] else { return "NPC#\(id)" }
        if n.spawnsText.isEmpty { return n.name }
        return "\(n.name) [\(n.spawnsText)]"
    }

    private static func openReadOnly(dbPath: String) -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle = db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        return handle
    }

    private static func colText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""
    }

    private static func escapeLike(_ query: String) -> String {
        query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    static func readCounts(dbPath: String) -> (quests: Int, npcs: Int, items: Int)? {
        guard let db = openReadOnly(dbPath: dbPath) else { return nil }
        defer { sqlite3_close(db) }
        func count(_ table: String) -> Int {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table);", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
        return (count("quests"), count("npcs"), count("items"))
    }

    static func searchQuests(dbPath: String, query: String) -> String {
        guard let db = openReadOnly(dbPath: dbPath) else { return "DB open failed." }
        defer { sqlite3_close(db) }
        let qId = Int64(query)
        let sql = qId != nil
            ? "SELECT id, name, req_level, quest_level, starter_npcs, finisher_npcs, objectives, pre_quests FROM quests WHERE id = ? LIMIT 8;"
            : "SELECT id, name, req_level, quest_level, starter_npcs, finisher_npcs, objectives, pre_quests FROM quests WHERE name LIKE ? ESCAPE '\\' ORDER BY quest_level ASC LIMIT 8;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return "Query failed." }
        defer { sqlite3_finalize(stmt) }
        if let qId {
            sqlite3_bind_int64(stmt, 1, qId)
        } else {
            sqlite3_bind_text(stmt, 1, "%\(escapeLike(query))%", -1, transient)
        }
        var rows: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let name = colText(stmt, 1)
            let req = sqlite3_column_int(stmt, 2)
            let lvl = sqlite3_column_int(stmt, 3)
            let starter = colText(stmt, 4)
            let finisher = colText(stmt, 5)
            let obj = colText(stmt, 6)
            let pre = colText(stmt, 7)
            var parts = ["[\(id)] \(name) (Lvl \(lvl), min \(req))"]
            if !starter.isEmpty { parts.append("Start: \(starter)") }
            if !finisher.isEmpty { parts.append("End: \(finisher)") }
            if !pre.isEmpty { parts.append("Prereq: \(pre)") }
            if !obj.isEmpty { parts.append("Obj: \(obj)") }
            rows.append(parts.joined(separator: " | "))
        }
        return rows.isEmpty ? "No matching quests in QuestieDB for '\(query)'." : rows.joined(separator: "\n")
    }

    static func searchNPCs(dbPath: String, query: String) -> String {
        guard let db = openReadOnly(dbPath: dbPath) else { return "DB open failed." }
        defer { sqlite3_close(db) }
        let nId = Int64(query)
        let sql = nId != nil
            ? "SELECT id, name, sub_name, min_level, max_level, spawns FROM npcs WHERE id = ? LIMIT 8;"
            : "SELECT id, name, sub_name, min_level, max_level, spawns FROM npcs WHERE name LIKE ? ESCAPE '\\' LIMIT 8;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return "Query failed." }
        defer { sqlite3_finalize(stmt) }
        if let nId {
            sqlite3_bind_int64(stmt, 1, nId)
        } else {
            sqlite3_bind_text(stmt, 1, "%\(escapeLike(query))%", -1, transient)
        }
        var rows: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let name = colText(stmt, 1)
            let sub = colText(stmt, 2)
            let minL = sqlite3_column_int(stmt, 3)
            let maxL = sqlite3_column_int(stmt, 4)
            let spawns = colText(stmt, 5)
            let titleStr = sub.isEmpty ? "" : " <\(sub)>"
            let lvlStr = minL == maxL ? "L\(minL)" : "L\(minL)-\(maxL)"
            let locStr = spawns.isEmpty ? "" : " @ \(spawns)"
            rows.append("[\(id)] \(name)\(titleStr) (\(lvlStr))\(locStr)")
        }
        return rows.isEmpty ? "No matching NPCs in QuestieDB for '\(query)'." : rows.joined(separator: "\n")
    }

    static func searchItems(dbPath: String, query: String) -> String {
        guard let db = openReadOnly(dbPath: dbPath) else { return "DB open failed." }
        defer { sqlite3_close(db) }
        let iId = Int64(query)
        let sql = iId != nil
            ? "SELECT id, name FROM items WHERE id = ? LIMIT 10;"
            : "SELECT id, name FROM items WHERE name LIKE ? ESCAPE '\\' LIMIT 10;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return "Query failed." }
        defer { sqlite3_finalize(stmt) }
        if let iId {
            sqlite3_bind_int64(stmt, 1, iId)
        } else {
            sqlite3_bind_text(stmt, 1, "%\(escapeLike(query))%", -1, transient)
        }
        var rows: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let name = colText(stmt, 1)
            rows.append("[\(id)] \(name)")
        }
        return rows.isEmpty ? "No matching items in QuestieDB for '\(query)'." : rows.joined(separator: "\n")
    }
}
