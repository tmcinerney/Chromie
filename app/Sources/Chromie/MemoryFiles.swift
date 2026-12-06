import Foundation

/// Curated USER/MEMORY Markdown files and optional notes on disk.
enum MemoryFiles {
    static var root: URL { AppPaths.memoryDirectory }
    static var userURL: URL { root.appendingPathComponent("USER.md") }
    static var memoryURL: URL { root.appendingPathComponent("MEMORY.md") }
    static var notesDir: URL { root.appendingPathComponent("notes", isDirectory: true) }

    static let userLimit = 1_375
    static let memoryLimit = 2_200

    static func ensure() {
        let fm = FileManager.default
        for dir in [root, notesDir] {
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
        Use memory_search to look up notes and memory_update to save, patch, or remove durable facts/preferences in USER.md or MEMORY.md (never claim something is saved without calling memory_update).
        """
    }


    @discardableResult
    static func update(target: String, action: String, content: String?, oldText: String?) throws -> String {
        ensure()
        let isUser = target.lowercased() == "user"
        let url = isUser ? userURL : memoryURL
        let limit = isUser ? userLimit : memoryLimit
        let fm = FileManager.default
        var text: String
        if fm.fileExists(atPath: url.path) {
            text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        } else {
            text = ""
        }

        switch action.lowercased() {
        case "add":
            guard let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MemoryError.invalid("add needs content")
            }
            let bullet = "- \(content.trimmingCharacters(in: .whitespacesAndNewlines))"
            if text.components(separatedBy: "\n").contains(bullet) {
                return "Already remembered."
            }
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += "\(bullet)\n"
        case "patch":
            guard let content, let oldText, !oldText.isEmpty else {
                throw MemoryError.invalid("patch needs old_text that exists")
            }
            var lines = text.components(separatedBy: "\n")
            if let first = lines.firstIndex(of: oldText), first == lines.lastIndex(of: oldText) {
                lines[first] = content.trimmingCharacters(in: .newlines)
                text = lines.joined(separator: "\n")
            } else {
                throw MemoryError.invalid("patch needs old_text matching a single unique line")
            }
        case "remove":
            guard let oldText, !oldText.isEmpty else {
                throw MemoryError.invalid("remove needs old_text that exists")
            }
            var lines = text.components(separatedBy: "\n")
            if let first = lines.firstIndex(of: oldText), first == lines.lastIndex(of: oldText) {
                lines.remove(at: first)
                text = lines.joined(separator: "\n")
            } else {
                throw MemoryError.invalid("remove needs old_text matching a single unique line")
            }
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
        let tokens = q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return "Empty query." }
        let fm = FileManager.default
        var results: [String] = []
        let files = [userURL, memoryURL] + ((try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil)) ?? [])
        for file in files where file.pathExtension == "md" {
            guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let lines = content.components(separatedBy: .newlines)
            for (idx, line) in lines.enumerated() {
                let lower = line.lowercased()
                guard tokens.allSatisfy({ lower.contains($0) }) else { continue }
                results.append("\(file.lastPathComponent):\(idx + 1): \(line.trimmingCharacters(in: .whitespaces))")
                if results.count >= limit { break }
            }
            if results.count >= limit { break }
        }
        return results.isEmpty ? "No matches for \(query)." : results.joined(separator: "\n")
    }

    /// Retire generated mirrors; the JSON store already holds the authoritative sessions.
    static func retireTranscriptMirrors(in directory: URL = AppPaths.memoryDirectory.appendingPathComponent("sessions", isDirectory: true)) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for file in files where file.pathExtension == "md" {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 4096) else { continue }
            let header = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
            guard header.count > 4, header[0] == "---", header[1].hasPrefix("title: "),
                  header[2].hasPrefix("id: "), header[3].hasPrefix("updated: "), header[4] == "---",
                  let id = UUID(uuidString: String(header[2].dropFirst(4))),
                  file.deletingPathExtension().lastPathComponent.hasSuffix("-" + id.uuidString.prefix(8))
            else { continue }
            try? fm.removeItem(at: file)
        }
    }
}

enum MemoryError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let m): return m }
    }
}
