import Foundation

struct ChromieReminder: Identifiable, Codable, Equatable {
    enum Scope: String, Codable, CaseIterable { case character, global }

    var id: UUID = UUID()
    var text: String
    var scope: Scope = .character
    var characterKey: String? = nil
    var triggerAtLevel: Int? = nil
    var triggerZone: String? = nil
    var triggerQuest: String? = nil
    var dueAt: Date? = nil
    var createdAt: Date = Date()
    var completedAt: Date? = nil

    var isCompleted: Bool { completedAt != nil }

    var triggerSummary: String {
        var parts: [String] = []
        if let level = triggerAtLevel { parts.append("level \(level)") }
        if let zone = triggerZone { parts.append("in \(zone)") }
        if let quest = triggerQuest { parts.append("quest \"\(quest)\"") }
        if let due = dueAt { parts.append("at \(due.formatted(date: .abbreviated, time: .shortened))") }
        if parts.isEmpty { parts.append("manual") }
        if scope == .global { parts.append("all characters") }
        return parts.joined(separator: " • ")
    }

    func shouldTrigger(for profile: CharacterProfile, now: Date = Date()) -> Bool {
        guard !isCompleted, triggerAtLevel != nil || triggerZone != nil || triggerQuest != nil || dueAt != nil else { return false }
        if let level = triggerAtLevel, profile.level < level { return false }
        if let zone = triggerZone, !profile.zone.localizedCaseInsensitiveContains(zone) { return false }
        if let quest = triggerQuest, !(profile.quests ?? "").localizedCaseInsensitiveContains(quest) { return false }
        if let due = dueAt, now < due { return false }
        return true
    }
}

enum ReminderStore {
    enum StoreError: LocalizedError {
        case missingCharacter, invalid(String), notFound, ambiguous
        var errorDescription: String? {
            switch self {
            case .missingCharacter: return "Select a synced character before creating a character reminder."
            case .invalid(let message): return message
            case .notFound: return "No matching reminder was found."
            case .ambiguous: return "Multiple reminders match; use the reminder ID."
            }
        }
    }

    static var globalURL: URL { AppPaths.memoryDirectory.appendingPathComponent("REMINDERS.json") }
    static func characterURL(for key: String) -> URL {
        MemoryFiles.characterDirectory(for: key).appendingPathComponent("REMINDERS.json")
    }

    private static func urls(for profile: CharacterProfile) -> [URL] {
        var urls = [globalURL]
        if let key = MemoryFiles.characterKey(for: profile) { urls.insert(characterURL(for: key), at: 0) }
        return urls
    }

    private static func readFile(_ url: URL) throws -> [ChromieReminder] {
        do { return try JSONDecoder().decode([ChromieReminder].self, from: Data(contentsOf: url)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return [] }
    }

    private static func writeFile(_ items: [ChromieReminder], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(items).write(to: url, options: .atomic)
        NotificationCenter.default.post(name: .chromieRemindersChanged, object: nil)
    }

    static func loadAll(for profile: CharacterProfile) throws -> [ChromieReminder] {
        try urls(for: profile).flatMap { try readFile($0) }.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            return $0.createdAt > $1.createdAt
        }
    }

    @discardableResult
    static func add(text: String, scope: ChromieReminder.Scope, profile: CharacterProfile,
                    atLevel: Int? = nil, inZone: String? = nil, onQuest: String? = nil,
                    dueAt: Date? = nil) throws -> ChromieReminder {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw StoreError.invalid("Reminder text cannot be empty.") }
        if let level = atLevel, level < 1 { throw StoreError.invalid("Level must be positive.") }
        func clean(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        let key = MemoryFiles.characterKey(for: profile)
        if scope == .character && key == nil { throw StoreError.missingCharacter }
        let reminder = ChromieReminder(text: text, scope: scope, characterKey: scope == .character ? key : nil,
                                       triggerAtLevel: atLevel, triggerZone: clean(inZone), triggerQuest: clean(onQuest), dueAt: dueAt)
        let url = scope == .character ? characterURL(for: key!) : globalURL
        var items = try readFile(url)
        items.insert(reminder, at: 0)
        try writeFile(items, to: url)
        return reminder
    }

    @discardableResult
    static func change(_ query: String, profile: CharacterProfile, remove: Bool) throws -> ChromieReminder {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw StoreError.notFound }
        var matches: [(URL, ChromieReminder)] = []
        for url in urls(for: profile) {
            for item in try readFile(url) where (remove || !item.isCompleted) &&
                (item.id.uuidString.lowercased().hasPrefix(query.lowercased()) || item.text.localizedCaseInsensitiveContains(query)) {
                matches.append((url, item))
            }
        }
        guard !matches.isEmpty else { throw StoreError.notFound }
        guard matches.count == 1 else { throw StoreError.ambiguous }
        let (url, item) = matches[0]
        var items = try readFile(url)
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { throw StoreError.notFound }
        if remove { items.remove(at: index) } else { items[index].completedAt = Date() }
        try writeFile(items, to: url)
        return item
    }
}

extension Notification.Name {
    static let chromieRemindersChanged = Notification.Name("chromieRemindersChanged")
}
