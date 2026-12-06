import Foundation
import CryptoKit
import NaturalLanguage

/// Hybrid semantic + keyword index over past Chromie chat history and memory markdown files.
/// Uses Bifrost `/v1/embeddings` (`gemini/gemini-embedding-001`) when configured, falling back
/// cleanly to Apple's on-device `NLEmbedding.sentenceEmbedding` and keyword scoring.
actor ChatHistoryIndex {
    static let shared = ChatHistoryIndex()

    struct IndexedChunk: Codable {
        let id: String
        let source: String
        let text: String
        let hash: String
        let backend: String
        let vector: [Float]
        let updatedAt: TimeInterval
    }

    private struct StoreFile: Codable {
        var version: Int = 1
        var chunks: [IndexedChunk] = []
    }

    private static var indexURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("history_embeddings.json")
    }

    private var chunks: [String: IndexedChunk] = [:]
    private var loaded = false
    private var syncTask: Task<Void, Never>?

    func scheduleSync(sessions: [ChatSession], config: CompanionConfig) {
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await sync(sessions: sessions, config: config)
        }
    }

    func sync(sessions: [ChatSession], config: CompanionConfig) async {
        loadIfNeeded()
        let desired = collectCandidateChunks(sessions: sessions)
        let desiredIDs = Set(desired.map(\.id))

        // Drop stale entries
        var dirty = false
        for existingID in Array(chunks.keys) where !desiredIDs.contains(existingID) {
            chunks.removeValue(forKey: existingID)
            dirty = true
        }

        let endpoint = resolveEmbeddingEndpoint(config: config)
        let targetBackend = endpoint != nil ? "gemini-embedding-001" : "apple-nl"

        let pending = desired.filter { item in
            guard let old = chunks[item.id] else { return true }
            if old.hash != item.hash { return true }
            if old.backend != targetBackend && endpoint != nil { return true }
            return old.vector.isEmpty
        }

        guard !pending.isEmpty else {
            if dirty { save() }
            return
        }

        var embeddedVectors: [[Float]?] = Array(repeating: nil, count: pending.count)
        if let ep = endpoint {
            // Embed in batches of 24 to stay fast and under payload limits
            var start = 0
            while start < pending.count {
                let end = min(start + 24, pending.count)
                let sliceTexts = pending[start..<end].map { String($0.text.prefix(1500)) }
                if let batchVecs = await fetchRemoteEmbeddings(texts: sliceTexts, baseURL: ep.baseURL, apiKey: ep.apiKey) {
                    for i in 0..<min(batchVecs.count, end - start) {
                        embeddedVectors[start + i] = batchVecs[i]
                    }
                }
                start = end
            }
        }

        for (idx, item) in pending.enumerated() {
            if let remoteVec = embeddedVectors[idx], !remoteVec.isEmpty {
                chunks[item.id] = IndexedChunk(
                    id: item.id,
                    source: item.source,
                    text: item.text,
                    hash: item.hash,
                    backend: "gemini-embedding-001",
                    vector: Self.normalize(remoteVec),
                    updatedAt: item.updatedAt
                )
            } else {
                let localVec = Self.localEmbed(item.text)
                chunks[item.id] = IndexedChunk(
                    id: item.id,
                    source: item.source,
                    text: item.text,
                    hash: item.hash,
                    backend: "apple-nl",
                    vector: localVec,
                    updatedAt: item.updatedAt
                )
            }
            dirty = true
        }

        if dirty { save() }
    }

    func search(query: String, limit: Int, config: CompanionConfig) async -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return "Empty search query." }

        let persisted = MemoryStore.load()
        await sync(sessions: persisted.sessions, config: config)

        guard !chunks.isEmpty else {
            return "No chat history or memory notes indexed yet."
        }

        let endpoint = resolveEmbeddingEndpoint(config: config)
        var remoteQueryVec: [Float]?
        if let ep = endpoint {
            remoteQueryVec = await fetchRemoteEmbeddings(texts: [q], baseURL: ep.baseURL, apiKey: ep.apiKey)?.first
        }
        let localQueryVec = Self.localEmbed(q)
        let qTokens = Self.tokenize(q)

        var scored: [(score: Double, chunk: IndexedChunk)] = []
        scored.reserveCapacity(chunks.count)

        for chunk in chunks.values {
            let kw = Self.keywordScore(queryTokens: qTokens, text: chunk.text)
            let sem: Double
            if chunk.backend == "gemini-embedding-001", let rq = remoteQueryVec, rq.count == chunk.vector.count {
                sem = max(0, Self.cosine(rq, chunk.vector))
            } else if chunk.backend == "apple-nl", !localQueryVec.isEmpty, localQueryVec.count == chunk.vector.count {
                sem = max(0, Self.cosine(localQueryVec, chunk.vector))
            } else {
                sem = 0
            }

            let combined = sem > 0 ? (0.72 * sem + 0.28 * kw) : kw
            if combined > 0.14 || kw >= 0.34 {
                scored.append((combined, chunk))
            }
        }

        let top = scored.sorted { $0.score > $1.score }.prefix(max(1, min(limit, 12)))
        guard !top.isEmpty else {
            return "No relevant past conversations or notes found for \"\(q)\"."
        }

        return top.enumerated().map { idx, item in
            let snippet = String(item.chunk.text.prefix(480))
            return "\(idx + 1). [\(item.chunk.source)] (score \(String(format: "%.2f", item.score)))\n\(snippet)"
        }.joined(separator: "\n\n")
    }

    // MARK: - Candidate Collection

    private struct Candidate {
        let id: String
        let source: String
        let text: String
        let hash: String
        let updatedAt: TimeInterval
    }

    private func collectCandidateChunks(sessions: [ChatSession]) -> [Candidate] {
        var out: [Candidate] = []
        let fmt = DateFormatter()
        fmt.dateStyle = .short
        fmt.timeStyle = .short

        for session in sessions {
            for entry in session.entries {
                let q = entry.question.trimmingCharacters(in: .whitespacesAndNewlines)
                let a = entry.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !entry.isLoading, !a.isEmpty, a != "(Interrupted)", !q.isEmpty else { continue }
                let text = "Q: \(q)\nA: \(a)"
                let src = "Chat \"\(session.title)\" • \(fmt.string(from: entry.timestamp))"
                out.append(Candidate(
                    id: "chat:\(entry.id.uuidString)",
                    source: src,
                    text: text,
                    hash: Self.sha256Hex(src + "\n" + text),
                    updatedAt: entry.timestamp.timeIntervalSince1970
                ))
            }
        }

        let fm = FileManager.default
        let memDir = AppPaths.memoryDirectory
        var mdFiles: [URL] = [
            memDir.appendingPathComponent("USER.md"),
            memDir.appendingPathComponent("MEMORY.md"),
        ]
        let notesDir = memDir.appendingPathComponent("notes", isDirectory: true)
        if let noteFiles = try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil) {
            mdFiles.append(contentsOf: noteFiles.filter { $0.pathExtension == "md" })
        }

        for file in mdFiles where fm.fileExists(atPath: file.path) {
            guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let paragraphs = raw.components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for (idx, para) in paragraphs.enumerated() {
                let src = file.lastPathComponent
                out.append(Candidate(
                    id: "md:\(file.lastPathComponent)#\(idx)",
                    source: src,
                    text: para,
                    hash: Self.sha256Hex(para),
                    updatedAt: Date().timeIntervalSince1970
                ))
            }
        }

        return out
    }

    // MARK: - Embedding Backends

    private func resolveEmbeddingEndpoint(config: CompanionConfig) -> (baseURL: String, apiKey: String)? {
        if config.provider == .custom {
            let base = config.effectiveBaseURL
            let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty && !key.isEmpty { return (base, key) }
        }
        let liveBase = config.liveProfile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveKey = config.liveAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if liveBase.lowercased().contains("bifrost"), !liveKey.isEmpty {
            return (ModelDiscovery.normalizeOpenAIBase(liveBase, provider: .custom), liveKey)
        }
        return nil
    }

    private func fetchRemoteEmbeddings(texts: [String], baseURL: String, apiKey: String) async -> [[Float]]? {
        guard !texts.isEmpty,
              let url = try? LLMClient.openAIEndpoint(baseURL: baseURL, suffix: "/embeddings") else {
            return nil
        }
        var headers: [String: String] = ["Content-Type": "application/json"]
        if !apiKey.isEmpty { headers["Authorization"] = "Bearer \(apiKey)" }
        let body: [String: Any] = [
            "model": "gemini/gemini-embedding-001",
            "input": texts,
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = bodyData

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else {
                return nil
            }
            let sorted = rows.sorted { (($0["index"] as? Int) ?? 0) < (($1["index"] as? Int) ?? 0) }
            let vecs: [[Float]] = sorted.compactMap { row in
                guard let nums = row["embedding"] as? [Double] else { return nil }
                return Self.normalize(nums.map { Float($0) })
            }
            return vecs.count == texts.count ? vecs : nil
        } catch {
            return nil
        }
    }

    private static func localEmbed(_ text: String) -> [Float] {
        guard let emb = NLEmbedding.sentenceEmbedding(for: .english),
              let vec = emb.vector(for: String(text.prefix(1200))) else {
            return []
        }
        return normalize(vec.map { Float($0) })
    }

    // MARK: - Math & Persistence

    private static func normalize(_ v: [Float]) -> [Float] {
        let sumSq = v.reduce(Float(0)) { $0 + $1 * $1 }
        let norm = sqrt(sumSq)
        guard norm > 1e-8 else { return v }
        return v.map { $0 / norm }
    }

    private static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return Double(dot)
    }

    private static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }

    private static func keywordScore(queryTokens: [String], text: String) -> Double {
        guard !queryTokens.isEmpty else { return 0 }
        let lower = text.lowercased()
        let hits = queryTokens.filter { lower.contains($0) }.count
        return Double(hits) / Double(queryTokens.count)
    }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: Self.indexURL),
              let store = try? JSONDecoder().decode(StoreFile.self, from: data) else {
            return
        }
        for c in store.chunks { chunks[c.id] = c }
    }

    private func save() {
        AppPaths.ensure(AppPaths.supportDirectory)
        let store = StoreFile(chunks: Array(chunks.values))
        if let data = try? JSONEncoder().encode(store) {
            try? data.write(to: Self.indexURL, options: .atomic)
        }
    }
}
