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
        if let classWord = words.first(where: { !$0.hasPrefix("(") && $0 != words.first && $0 != profile.faction && ["Warrior","Paladin","Hunter","Rogue","Priest","Shaman","Mage","Warlock","Druid"].contains($0) }) {
            profile.className = classWord
            if profile.classFile == "WARRIOR" && classWord != "Warrior" {
                profile.classFile = classWord.uppercased()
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
    var provider: String = ""
    var answer: String = "Thinking..."
    var isLoading: Bool = true
    var timestamp: Date = Date()
}

struct ChatSession: Identifiable, Codable {
    var id = UUID()
    var title: String = "New Chat"
    var summary: String = ""
    var entries: [QAEntry] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

struct PersistedMemory: Codable {
    var activeSessionID: UUID?
    var sessions: [ChatSession] = []
    var character: CharacterProfile = CharacterProfile()
    // Legacy migration fields
    var summary: String?
    var entries: [QAEntry]?
}

enum MemoryStore {
    static func wtfAccountRoot(logPath: String) -> URL? {
        let logURL = URL(fileURLWithPath: logPath)
        let root = logURL.deletingLastPathComponent().deletingLastPathComponent()
        let accountRoot = root.appendingPathComponent("WTF/Account", isDirectory: true)
        return FileManager.default.fileExists(atPath: accountRoot.path) ? accountRoot : nil
    }

    static func detectChatLogPath() -> String? {
        let base = URL(fileURLWithPath: "/Applications/World of Warcraft")
        for flavor in ["_forever_", "_classic_era_", "_classic_", "_retail_", "_anniversary_"] {
            let candidate = base
                .appendingPathComponent(flavor)
                .appendingPathComponent("Logs")
                .appendingPathComponent("WoWChatLog.txt")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate.path }
        }
        return nil
    }

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Chromie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("memory.json")
    }

    static func load() -> PersistedMemory {
        guard let data = try? Data(contentsOf: fileURL),
              var decoded = try? JSONDecoder().decode(PersistedMemory.self, from: data) else {
            let initial = ChatSession()
            return PersistedMemory(activeSessionID: initial.id, sessions: [initial])
        }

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

    static func save(_ memory: PersistedMemory) {
        guard let data = try? JSONEncoder().encode(memory) else { return }
        try? data.write(to: fileURL, options: .atomic)
        MemoryFiles.syncSessions(memory.sessions)
    }

    static func listCharactersFromWTF(logPath: String) -> [CharacterProfile] {
        let logURL = URL(fileURLWithPath: logPath)
        let flavorRoot = logURL.deletingLastPathComponent().deletingLastPathComponent()
        let wtfAccountDir = flavorRoot.appendingPathComponent("WTF/Account", isDirectory: true)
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
                    let cleanName = rawName.components(separatedBy: "-").first ?? rawName
                    let modDate = (try? charDir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                    results.append((modDate, CharacterProfile(name: cleanName, level: 0)))
                }
            }
        }
        return results.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    static func loadCharacterFromWTF(logPath: String) -> CharacterProfile? {
        // Derive _forever_ (or flavor) root from logPath: .../Logs/WoWChatLog.txt -> .../WTF
        let logURL = URL(fileURLWithPath: logPath)
        let flavorRoot = logURL.deletingLastPathComponent().deletingLastPathComponent()
        let wtfAccountDir = flavorRoot.appendingPathComponent("WTF/Account", isDirectory: true)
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

        if let file = latestFile, let text = try? String(contentsOf: file, encoding: .utf8) {
            func extractString(_ key: String) -> String? {
                let pattern = "\\[\"\(key)\"\\]\\s*=\\s*\"([^\"]*)\""
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let range = Range(match.range(at: 1), in: text) else {
                    return nil
                }
                return String(text[range])
            }

            func extractInt(_ key: String) -> Int? {
                let pattern = "\\[\"\(key)\"\\]\\s*=\\s*(\\d+)"
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let range = Range(match.range(at: 1), in: text) else {
                    return nil
                }
                return Int(text[range])
            }

            if let name = extractString("name"), !name.isEmpty {
                return CharacterProfile(
                    name: name,
                    level: extractInt("level") ?? 1,
                    race: extractString("race") ?? "",
                    className: extractString("class") ?? "Warrior",
                    classFile: extractString("classFile") ?? "WARRIOR",
                    faction: extractString("faction") ?? "",
                    zone: extractString("zone") ?? "",
                    quests: extractString("quests")
                )
            }
        }

        return listCharactersFromWTF(logPath: logPath).first
    }

    static func loadLastAskFromWTF(logPath: String) -> (time: String, payload: String, quests: String)? {
        let logURL = URL(fileURLWithPath: logPath)
        let flavorRoot = logURL.deletingLastPathComponent().deletingLastPathComponent()
        let wtfAccountDir = flavorRoot.appendingPathComponent("WTF/Account", isDirectory: true)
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

        guard let file = latestFile, let text = try? String(contentsOf: file, encoding: .utf8) else {
            return nil
        }

        func extractLastAskString(_ key: String) -> String? {
            guard let askRange = text.range(of: "[\"lastAsk\"]") else { return nil }
            let sub = String(text[askRange.lowerBound...])
            let pattern = "\\[\"\(key)\"\\]\\s*=\\s*\"([^\"]*)\""
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: sub, range: NSRange(sub.startIndex..., in: sub)),
                  let range = Range(match.range(at: 1), in: sub) else {
                return nil
            }
            return String(sub[range])
        }

        guard let time = extractLastAskString("time"), !time.isEmpty,
              let context = extractLastAskString("context"), !context.isEmpty,
              let question = extractLastAskString("question"), !question.isEmpty else {
            return nil
        }
        let quests = extractLastAskString("quests") ?? ""
        let cleanContext = context.replacingOccurrences(of: "[ChromieAsk] ", with: "")
        let payload = quests.isEmpty
            ? "\(cleanContext) :: Q: \(question)"
            : "\(cleanContext) :: Quests: \(quests) :: Q: \(question)"
        return (time, payload, quests)
    }
}
