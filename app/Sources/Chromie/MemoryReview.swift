import Foundation
import SQLite3

struct ChatSearchHit: Identifiable {
    let sessionID: UUID
    let title: String
    let excerpt: String
    var id: UUID { sessionID }
}

/// Derived and disposable: no second transcript store is written to disk.
final class ChatSearchIndex {
    private let db: OpaquePointer
    private var chatIDs: [UUID] = []

    init?(sessions: [ChatSession]) {
        var handle: OpaquePointer?
        guard sqlite3_open(":memory:", &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            return nil
        }
        db = handle
        guard sqlite3_exec(db, "CREATE VIRTUAL TABLE chats USING fts5(title, body)", nil, nil, nil) == SQLITE_OK else { return nil }
        var insert: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO chats(rowid, title, body) VALUES (?, ?, ?)", -1, &insert, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(insert) }
        for chat in sessions {
            let entries = chat.entries.filter { !$0.isLoading && $0.provider != "Error" }
            guard !entries.isEmpty || !chat.summary.isEmpty else { continue }
            chatIDs.append(chat.id)
            let content = ([chat.summary] + entries.map { "\(Self.plainText($0.question))\n\(Self.plainText($0.answer))" }).joined(separator: "\n")
            sqlite3_bind_int64(insert, 1, Int64(chatIDs.count))
            Self.bind(chat.title, at: 2, to: insert)
            Self.bind(content, at: 3, to: insert)
            guard sqlite3_step(insert) == SQLITE_DONE else { return nil }
            sqlite3_reset(insert)
        }
    }

    deinit { sqlite3_close(db) }

    func search(_ query: String) -> [ChatSearchHit] {
        let tokens = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(12)
        guard !tokens.isEmpty else { return [] }
        let match = tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid, title, COALESCE(NULLIF(snippet(chats, 1, '', '', '…', 14), ''), title) FROM chats WHERE chats MATCH ? ORDER BY rank LIMIT 30", -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        Self.bind(match, at: 1, to: statement)
        var hits: [ChatSearchHit] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let index = Int(sqlite3_column_int64(statement, 0)) - 1
            guard let title = sqlite3_column_text(statement, 1), let passage = sqlite3_column_text(statement, 2) else { continue }
            hits.append(.init(sessionID: chatIDs[index], title: String(cString: title), excerpt: String(cString: passage)))
        }
        return hits
    }

    private static func bind(_ text: String, at column: Int32, to statement: OpaquePointer?) {
        _ = sqlite3_bind_text(statement, column, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private static let mdLinkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^\\)]+\\)")

    private static func plainText(_ raw: String) -> String {
        var s = raw
        if let r = mdLinkRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
        }
        return s
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "(?m)^#{1,6}\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^\\s*[-*+•]\\s+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct MemoryReviewInput: Encodable {
    struct Turn: Encodable {
        let id: UUID
        let chat: String
        let question: String
        let answer: String
    }

    let user: String
    let memory: String
    let turns: [Turn]
    let characterKey: String?

    enum CodingKeys: String, CodingKey { case user, memory, turns }

    init(sessions: [ChatSession], character: CharacterProfile?) throws {
        user = try String(contentsOf: MemoryFiles.userURL, encoding: .utf8)
        let key = character.flatMap { MemoryFiles.characterKey(for: $0) }
        characterKey = key
        if key != nil {
            let url = try MemoryFiles.ensureCharacterMemory(for: character)
            memory = try String(contentsOf: url, encoding: .utf8)
        } else {
            memory = ""
        }
        turns = sessions.flatMap { chat in
            chat.entries.filter { key != nil && $0.characterKey == key && !$0.isLoading && $0.provider != "Error" }.suffix(8).map {
                Turn(id: $0.id, chat: chat.title, question: String($0.question.prefix(800)), answer: String($0.answer.prefix(1200)))
            }
        }
    }
}

struct MemoryProposal: Decodable, Identifiable {
    enum Action: String, Decodable { case add, merge, retire }
    enum Target: String, Decodable { case user, memory }
    struct Response: Decodable { let proposals: [MemoryProposal] }

    let id = UUID()
    let action: Action
    let target: Target
    let source: UUID
    let previous: String?
    var text: String?
    let reason: String

    enum CodingKeys: String, CodingKey { case action, target, source, previous, text, reason }

    func revised(_ original: String) throws -> String {
        let failure = MemoryError.invalid("The proposal no longer matches a single memory line. Refresh the review.")
        let limit = target == .user ? MemoryFiles.userLimit : MemoryFiles.memoryLimit
        let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if action != .retire {
            guard !cleaned.isEmpty, !cleaned.contains(where: \.isNewline) else {
                throw MemoryError.invalid("Enter one nonempty line of memory.")
            }
        }
        var lines = original.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let replacement = "- \(cleaned)"
        switch action {
        case .add:
            guard !lines.contains(replacement) else { throw failure }
            if lines.last == "" { lines.removeLast() }
            lines.append(replacement)
            lines.append("")
        case .merge, .retire:
            guard let previous, previous.hasPrefix("- "),
                  let index = lines.firstIndex(of: previous), index == lines.lastIndex(of: previous) else { throw failure }
            if action == .retire { lines.remove(at: index) } else { lines[index] = replacement }
        }
        let revised = lines.joined(separator: "\n")
        guard revised.count <= limit else { throw MemoryError.invalid("This change exceeds the \(limit)-character memory budget.") }
        return revised
    }
}
