import Foundation
import SwiftUI

struct CharacterProfile: Codable, Equatable {
    var name: String = "Adventurer"
    var level: Int = 1
    var race: String = ""
    var className: String = "Warrior"
    var classFile: String = "WARRIOR"
    var faction: String = ""
    var zone: String = ""
    var quests: String? = nil
    var realm: String? = nil

    var classColor: Color {
        switch classFile.uppercased() {
        case "WARRIOR": return Color(red: 0.78, green: 0.61, blue: 0.43)
        case "PALADIN": return Color(red: 0.96, green: 0.55, blue: 0.73)
        case "HUNTER": return Color(red: 0.67, green: 0.83, blue: 0.45)
        case "ROGUE": return Color(red: 1.00, green: 0.96, blue: 0.41)
        case "PRIEST": return Color(red: 1.00, green: 1.00, blue: 1.00)
        case "SHAMAN": return Color(red: 0.00, green: 0.44, blue: 0.87)
        case "MAGE": return Color(red: 0.25, green: 0.78, blue: 0.92)
        case "WARLOCK": return Color(red: 0.53, green: 0.53, blue: 0.93)
        case "DRUID": return Color(red: 1.00, green: 0.49, blue: 0.04)
        default: return .cyan
        }
    }

    var factionColor: Color {
        switch faction.lowercased() {
        case "horde": return Color(red: 0.82, green: 0.20, blue: 0.20)
        case "alliance": return Color(red: 0.22, green: 0.52, blue: 0.90)
        default: return classColor
        }
    }

    var raceSymbol: String {
        switch race.lowercased() {
        case "orc": return "flame.fill"
        case "tauren": return "hare.fill"
        case "troll": return "bolt.trianglebadge.exclamationmark.fill"
        case "undead", "scourge": return "moon.stars.fill"
        case "night elf": return "leaf.fill"
        case "dwarf": return "hammer.fill"
        case "gnome": return "gearshape.fill"
        case "human": return "crown.fill"
        default: return classSymbol
        }
    }

    var summaryLabel: String {
        var parts: [String] = []
        if level > 0 { parts.append("L\(level)") }
        if !race.isEmpty { parts.append(race) }
        if !className.isEmpty && (level > 0 || !race.isEmpty) { parts.append(className) }
        if !faction.isEmpty { parts.append("• \(faction)") }
        if !zone.isEmpty { parts.append("• \(zone)") }
        return parts.joined(separator: " ")
    }
    var classSymbol: String {
        switch classFile.uppercased() {
        case "WARRIOR": return "shield.lefthalf.filled"
        case "PALADIN": return "hammer.fill"
        case "HUNTER": return "scope"
        case "ROGUE": return "eye.slash.fill"
        case "PRIEST": return "sun.max.fill"
        case "SHAMAN": return "bolt.fill"
        case "MAGE": return "snowflake"
        case "WARLOCK": return "flame.fill"
        case "DRUID": return "leaf.fill"
        default: return "person.fill"
        }
    }

    static func parse(from contextLine: String) -> CharacterProfile? {
        let sep = contextLine.contains(" :: ") ? " :: " : " | "
        let segments = contextLine.components(separatedBy: sep)
        guard segments.count >= 2 else { return nil }

        var profile = CharacterProfile()
        let first = segments[0].trimmingCharacters(in: .whitespaces)
        let second: String
        let third: String?

        if first.hasPrefix("L") && first.dropFirst().prefix(while: { $0.isNumber }).count > 0 && segments.count == 2 {
            profile.name = "Adventurer"
            second = first
            third = segments[1]
        } else {
            profile.name = first
            second = segments[1]
            third = segments.count > 2 ? segments[2] : nil
        }

        if let parenStart = second.lastIndex(of: "("), let parenEnd = second.lastIndex(of: ")"), parenStart < parenEnd {
            profile.classFile = String(second[second.index(after: parenStart)..<parenEnd])
        }

        let words = second.split(separator: " ").map(String.init)
        if let lvlStr = words.first, lvlStr.hasPrefix("L"), let lvl = Int(lvlStr.dropFirst()) {
            profile.level = lvl
        }
        if words.count >= 2 { profile.faction = words[1] }
        let knownClasses = ["Death Knight", "Demon Hunter", "Warrior", "Paladin", "Hunter", "Rogue", "Priest", "Shaman", "Mage", "Warlock", "Druid", "Monk", "Evoker"]
        if let classWord = knownClasses.first(where: { second.contains($0) }) {
            profile.className = classWord
            if profile.classFile == "WARRIOR" && classWord != "Warrior" {
                profile.classFile = classWord.replacingOccurrences(of: " ", with: "").uppercased()
            }
        }
        if let third {
            profile.zone = third.components(separatedBy: " @ ").first ?? third
        }
        return profile
    }
}

struct QAEntry: Identifiable, Codable {
    var id = UUID()
    let question: String
    let context: String
    var hasScreenshot: Bool = false
    var screenshotPath: String? = nil
    var provider: String = ""
    var answer: String = "Thinking..."
    var spokenAnswer: String? = nil
    var isLoading: Bool = true
    var characterKey: String? = nil
    var timestamp: Date = Date()
}

struct ChatSession: Identifiable, Codable {
    var id = UUID()
    var title: String = "New Chat"
    var summary: String = ""
    var entries: [QAEntry] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var summaryCharacterKey: String? = nil
}

struct PersistedMemory: Codable {
    var activeSessionID: UUID?
    var sessions: [ChatSession] = []
    var character: CharacterProfile = CharacterProfile()
    // Legacy migration fields
    var summary: String?
    var entries: [QAEntry]?
}

enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Chromie", isDirectory: true)
    }
    static var capturesDirectory: URL { supportDirectory.appendingPathComponent("captures", isDirectory: true) }
    static var memoryDirectory: URL { supportDirectory.appendingPathComponent("memory", isDirectory: true) }
    static var promptsDirectory: URL { supportDirectory.appendingPathComponent("prompts", isDirectory: true) }
    static var speechLogURL: URL { supportDirectory.appendingPathComponent("tts.log") }
    static var questieSQLiteURL: URL { supportDirectory.appendingPathComponent("questiedb_forever.sqlite") }

    static func ensure(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

enum MemoryStore {
    static func wtfAccountRoot(_ root: URL) -> URL? {
        let accountRoot = root.appendingPathComponent("WTF/Account", isDirectory: true)
        return FileManager.default.fileExists(atPath: accountRoot.path) ? accountRoot : nil
    }

    static var fileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("memory.json")
    }

    static func load() -> PersistedMemory {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            if let data = try? Data(contentsOf: fileURL),
               var decoded = try? JSONDecoder().decode(PersistedMemory.self, from: data) {
                return finalizeLoaded(&decoded)
            }
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("memory.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.copyItem(at: fileURL, to: backup)
        }
        let initial = ChatSession()
        return PersistedMemory(activeSessionID: initial.id, sessions: [initial])
    }

    private static func finalizeLoaded(_ decoded: inout PersistedMemory) -> PersistedMemory {

        // Migrate legacy single-session format if needed
        if decoded.sessions.isEmpty, let legacyEntries = decoded.entries, !legacyEntries.isEmpty {
            let firstTitle = String((legacyEntries.first?.question ?? "Chat").prefix(36))
            let migrated = ChatSession(
                title: firstTitle,
                summary: decoded.summary ?? "",
                entries: legacyEntries
            )
            decoded.sessions = [migrated]
            decoded.activeSessionID = migrated.id
            decoded.entries = nil
            decoded.summary = nil
        }

        if decoded.sessions.isEmpty {
            let initial = ChatSession()
            decoded.sessions = [initial]
            decoded.activeSessionID = initial.id
        }

        for sIdx in decoded.sessions.indices {
            for eIdx in decoded.sessions[sIdx].entries.indices where decoded.sessions[sIdx].entries[eIdx].isLoading {
                decoded.sessions[sIdx].entries[eIdx].isLoading = false
                if decoded.sessions[sIdx].entries[eIdx].answer == "Thinking..." {
                    decoded.sessions[sIdx].entries[eIdx].answer = "(Interrupted)"
                }
            }
        }

        if decoded.activeSessionID == nil || !decoded.sessions.contains(where: { $0.id == decoded.activeSessionID }) {
            decoded.activeSessionID = decoded.sessions.first?.id
        }

        return decoded
    }

    @discardableResult
    static func save(_ memory: PersistedMemory) -> Bool {
        do {
            AppPaths.ensure(fileURL.deletingLastPathComponent())
            try JSONEncoder().encode(memory).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func listCharactersFromWTF(wowRoot: URL) -> [CharacterProfile] {
        guard let wtfAccountDir = wtfAccountRoot(wowRoot) else { return [] }
        let fm = FileManager.default

        guard let accounts = try? fm.contentsOfDirectory(at: wtfAccountDir, includingPropertiesForKeys: nil) else {
            return []
        }

        var results: [(Date, CharacterProfile)] = []
        for account in accounts {
            let name = account.lastPathComponent
            if name == "SavedVariables" || name.hasPrefix(".") { continue }
            guard let realms = try? fm.contentsOfDirectory(at: account, includingPropertiesForKeys: nil) else { continue }
            for realm in realms {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: realm.path, isDirectory: &isDir), isDir.boolValue else { continue }
                if realm.lastPathComponent == "SavedVariables" { continue }

                guard let chars = try? fm.contentsOfDirectory(at: realm, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
                for charDir in chars {
                    var charIsDir: ObjCBool = false
                    guard fm.fileExists(atPath: charDir.path, isDirectory: &charIsDir), charIsDir.boolValue else { continue }
                    let rawName = charDir.lastPathComponent
                    if rawName.hasPrefix(".") { continue }
                    let modDate = (try? charDir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                    let cleanName = rawName.components(separatedBy: "-").first ?? rawName
                    results.append((modDate, CharacterProfile(name: cleanName, level: 0, realm: realm.lastPathComponent)))
                }
            }
        }
        return results.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    static func latestSavedVariablesURL(wowRoot: URL) -> URL? {
        guard let wtfAccountDir = wtfAccountRoot(wowRoot) else { return nil }
        let fm = FileManager.default
        guard let accounts = try? fm.contentsOfDirectory(at: wtfAccountDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        var latestFile: URL?
        var latestDate = Date.distantPast
        for account in accounts {
            let candidate = account.appendingPathComponent("SavedVariables/Chromie.lua")
            if let attrs = try? fm.attributesOfItem(atPath: candidate.path),
               let modDate = attrs[.modificationDate] as? Date,
               modDate > latestDate {
                latestDate = modDate
                latestFile = candidate
            }
        }
        return latestFile
    }

    private static func extractLuaTable(named name: String, from text: String) -> String? {
        guard let marker = text.range(of: "[\"\(name)\"]") else { return nil }
        guard let openBrace = text[marker.upperBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = openBrace
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 { return String(text[openBrace...idx]) }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func extractLuaString(_ key: String, from tableText: String) -> String? {
        let needle = "[\"\(key)\"]"
        var searchStart = tableText.startIndex
        while let range = tableText.range(of: needle, range: searchStart..<tableText.endIndex) {
            var idx = range.upperBound
            while idx < tableText.endIndex && tableText[idx].isWhitespace { idx = tableText.index(after: idx) }
            guard idx < tableText.endIndex && tableText[idx] == "=" else {
                searchStart = range.upperBound
                continue
            }
            idx = tableText.index(after: idx)
            while idx < tableText.endIndex && tableText[idx].isWhitespace { idx = tableText.index(after: idx) }
            guard idx < tableText.endIndex && tableText[idx] == "\"" else { return nil }
            idx = tableText.index(after: idx)
            var out = ""
            var escaped = false
            while idx < tableText.endIndex {
                let ch = tableText[idx]
                if escaped {
                    switch ch {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    default: out.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    return out
                } else {
                    out.append(ch)
                }
                idx = tableText.index(after: idx)
            }
            return nil
        }
        return nil
    }

    private static func extractLuaInt(_ key: String, from tableText: String) -> Int? {
        let pattern = "\\[\"\(NSRegularExpression.escapedPattern(for: key))\"\\]\\s*=\\s*(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tableText, range: NSRange(tableText.startIndex..., in: tableText)),
              let range = Range(match.range(at: 1), in: tableText) else {
            return nil
        }
        return Int(tableText[range])
    }

    static func loadCharacterFromWTF(wowRoot: URL) -> CharacterProfile? {
        if let file = latestSavedVariablesURL(wowRoot: wowRoot),
           let text = try? String(contentsOf: file, encoding: .utf8),
           let charTable = extractLuaTable(named: "character", from: text),
           let name = extractLuaString("name", from: charTable), !name.isEmpty {
            return CharacterProfile(
                name: name,
                level: extractLuaInt("level", from: charTable) ?? 1,
                race: extractLuaString("race", from: charTable) ?? "",
                className: extractLuaString("class", from: charTable) ?? "Warrior",
                classFile: extractLuaString("classFile", from: charTable) ?? "WARRIOR",
                faction: extractLuaString("faction", from: charTable) ?? "",
                zone: extractLuaString("zone", from: charTable) ?? "",
                quests: extractLuaString("quests", from: charTable),
                realm: extractLuaString("realm", from: charTable)
            )
        }
        return nil
    }

    static func loadLastAskFromWTF(wowRoot: URL) -> (time: String, payload: String, quests: String)? {
        guard let file = latestSavedVariablesURL(wowRoot: wowRoot),
              let text = try? String(contentsOf: file, encoding: .utf8),
              let askTable = extractLuaTable(named: "lastAsk", from: text),
              let time = extractLuaString("time", from: askTable), !time.isEmpty,
              let context = extractLuaString("context", from: askTable), !context.isEmpty,
              let question = extractLuaString("question", from: askTable), !question.isEmpty else {
            return nil
        }
        let quests = extractLuaString("quests", from: askTable) ?? ""
        let cleanContext = context.replacingOccurrences(of: "[ChromieAsk] ", with: "")
        let payload = quests.isEmpty
            ? "\(cleanContext) :: Q: \(question)"
            : "\(cleanContext) :: Quests: \(quests) :: Q: \(question)"
        return (time, payload, quests)
    }
}
