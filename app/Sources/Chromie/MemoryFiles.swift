import Foundation

/// Markdown-first memory: curated USER/MEMORY files, daily notes, per-session
/// transcripts, all searchable on disk. The JSON store remains the runtime
/// source for live sessions, but is no longer the only copy.
enum MemoryFiles {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Chromie/memory", isDirectory: true)
    }
    static var userURL: URL { root.appendingPathComponent("USER.md") }
    static var memoryURL: URL { root.appendingPathComponent("MEMORY.md") }
    static var notesDir: URL { root.appendingPathComponent("notes", isDirectory: true) }
    static var sessionsDir: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    static let userLimit = 1_375
    static let memoryLimit = 2_200

    static func ensure() {
        let fm = FileManager.default
        for dir in [root, notesDir, sessionsDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: userURL.path) {
            try? "# User profile\n\nPreferences, tone, and habits worth carrying between sessions.\n".write(to: userURL, atomically: true, encoding: .utf8)
        }
        if !fm.fileExists(atPath: memoryURL.path) {
            try? "# Memory\n\nDurable facts, decisions, and addon quirks.\n".write(to: memoryURL, atomically: true, encoding: .utf8)
        }
    }

    static func readCurated() -> (user: String, memory: String) {
        ensure()
        let user = (try? String(contentsOf: userURL, encoding: .utf8)) ?? ""
        let memory = (try? String(contentsOf: memoryURL, encoding: .utf8)) ?? ""
        return (user, memory)
    }

    static func curatedBlock() -> String {
        let (user, memory) = readCurated()
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = memory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(u.isEmpty && m.isEmpty) else { return "" }
        return """

        Persistent memory (from disk, use it; don't recite it verbatim):
        <user_profile>
        \(String(u.prefix(userLimit)))
        </user_profile>
        <memory>
        \(String(m.prefix(memoryLimit)))
        </memory>
        Use memory_search to look up older notes or past sessions when the answer isn't in this block.
        """
    }

    static func appendNote(_ text: String) {
        ensure()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let file = notesDir.appendingPathComponent("\(formatter.string(from: Date())).md")
        let line = "- \(text.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? ("# \(formatter.string(from: Date()))\n" + line).write(to: file, atomically: true, encoding: .utf8)
        }
    }

    @discardableResult
    static func update(target: String, action: String, content: String?, oldText: String?) throws -> String {
        ensure()
        let isUser = target.lowercased() == "user"
        let url = isUser ? userURL : memoryURL
        let limit = isUser ? userLimit : memoryLimit
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""

        switch action.lowercased() {
        case "add":
            guard let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MemoryError.invalid("add needs content")
            }
            if text.contains(content.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return "Already remembered."
            }
            if !text.hasSuffix("\n") { text += "\n" }
            text += "- \(content.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        case "patch":
            guard let content, let oldText, text.contains(oldText) else {
                throw MemoryError.invalid("patch needs old_text that exists")
            }
            text = text.replacingOccurrences(of: oldText, with: content)
        case "remove":
            guard let oldText, text.contains(oldText) else {
                throw MemoryError.invalid("remove needs old_text that exists")
            }
            text = text.replacingOccurrences(of: oldText, with: "")
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        default:
            throw MemoryError.invalid("unknown action \(action)")
        }

        guard text.count <= limit else {
            throw MemoryError.invalid("\(isUser ? "USER" : "MEMORY") would be \(text.count)/\(limit) chars; remove or shorten entries first.")
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return "Saved to \(isUser ? "USER.md" : "MEMORY.md") (\(text.count)/\(limit) chars)."
    }

    static func search(_ query: String, limit: Int = 8) -> String {
        ensure()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return "Empty query." }
        let fm = FileManager.default
        var results: [String] = []
        let files = [userURL, memoryURL] + ((try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil)) ?? []) + ((try? fm.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? [])
        for file in files where file.pathExtension == "md" {
            guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let lines = content.components(separatedBy: .newlines)
            for (idx, line) in lines.enumerated() where line.lowercased().contains(q) {
                results.append("\(file.lastPathComponent):\(idx + 1): \(line.trimmingCharacters(in: .whitespaces))")
                if results.count >= limit { break }
            }
            if results.count >= limit { break }
        }
        return results.isEmpty ? "No matches for \(query)." : results.joined(separator: "\n")
    }

    static func syncSessions(_ sessions: [ChatSession]) {
        ensure()
        let fm = FileManager.default
        for session in sessions where !session.entries.isEmpty {
            let slug = session.title
                .lowercased()
                .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let name = "\(slug.isEmpty ? "session" : slug)-\(session.id.uuidString.prefix(8)).md"
            var text = """
            ---
            title: \(session.title)
            id: \(session.id.uuidString)
            updated: \(ISO8601DateFormatter().string(from: session.updatedAt))
            ---

            """
            for entry in session.entries {
                text += "## Q: \(entry.question)\n\n\(entry.answer)\n\n"
            }
            try? text.write(to: sessionsDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            _ = fm
        }
    }
}

enum MemoryError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let m): return m }
    }
}
