import FluidAudio
import Foundation

struct WhisperModelPreset: Identifiable, Hashable {
    let id: String
    let label: String
    let filename: String
    let sizeLabel: String

    var downloadURL: URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(filename)")!
    }

    static let presets: [WhisperModelPreset] = [
        WhisperModelPreset(id: "tiny.en", label: "Tiny (English)", filename: "ggml-tiny.en.bin", sizeLabel: "~75 MB"),
        WhisperModelPreset(id: "base.en", label: "Base (English)", filename: "ggml-base.en.bin", sizeLabel: "~142 MB"),
        WhisperModelPreset(id: "small.en", label: "Small (English)", filename: "ggml-small.en.bin", sizeLabel: "~466 MB"),
        WhisperModelPreset(id: "large-v3-turbo-q5_0", label: "Large v3 Turbo (q5_0)", filename: "ggml-large-v3-turbo-q5_0.bin", sizeLabel: "~547 MB"),
    ]
}

enum ModelDiscovery {
    static func fetchChatModels(provider: LLMProvider, baseURL: String, apiKey: String) async throws -> [String] {
        if provider == .anthropic {
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw LLMError.missingAPIKey("Anthropic") }
            guard let url = URL(string: "https://api.anthropic.com/v1/models?limit=100") else {
                throw LLMError.invalidURL("Anthropic models")
            }
            return try await fetchJSONModels(url: url, headers: [
                "x-api-key": key,
                "anthropic-version": "2023-06-01",
            ])
        }

        let cleanedBase = normalizeOpenAIBase(baseURL, provider: provider)
        let url = try LLMClient.openAIEndpoint(baseURL: cleanedBase, suffix: "/models")
        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }
        do {
            let ids = try await fetchJSONModels(url: url, headers: headers)
            if !ids.isEmpty { return ids }
        } catch {
            // Fall back to Ollama native /api/tags when pointing at a bare Ollama host
            if provider == .ollama || cleanedBase.contains("11434") {
                if let ollamaModels = try? await fetchOllamaTags(baseURL: cleanedBase), !ollamaModels.isEmpty {
                    return ollamaModels
                }
            }
            throw error
        }
        return []
    }

    static func fetchTTSModels(provider: TTSProvider, baseURL: String, apiKey: String, fallbackGeminiKey: String) async throws -> [String] {
        switch provider {
        case .system:
            return []
        case .gemini:
            let key = apiKey.isEmpty ? fallbackGeminiKey : apiKey
            let models = try await fetchGeminiModels(apiKey: key)
            return prioritize(models, matching: ["tts", "speech", "audio"])
        case .realtime:
            let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.contains("generativelanguage.googleapis.com") {
                let key = apiKey.isEmpty ? fallbackGeminiKey : apiKey
                let models = try await fetchGeminiModels(apiKey: key)
                return prioritize(models, matching: ["live", "native-audio", "audio", "2.5", "2.0", "4"])
            }
            let httpBase = websocketToHTTPBase(trimmed)
            let models = try await fetchOpenAIModels(baseURL: httpBase, apiKey: apiKey)
            return prioritize(models, matching: ["live", "realtime", "audio", "tts"])
        case .openaiCompatible:
            let models = try await fetchOpenAIModels(baseURL: baseURL, apiKey: apiKey)
            return prioritize(models, matching: ["tts", "speech", "audio"])
        }
    }

    static func fetchSTTModels(provider: STTProvider, baseURL: String, apiKey: String, fallbackGeminiKey: String) async throws -> [String] {
        switch provider {
        case .apple, .parakeet, .localWhisper:
            return []
        case .gemini:
            let key = apiKey.isEmpty ? fallbackGeminiKey : apiKey
            let models = try await fetchGeminiModels(apiKey: key)
            return prioritize(models, matching: ["flash", "lite", "pro"])
        case .openaiCompatible:
            let models = try await fetchOpenAIModels(baseURL: baseURL, apiKey: apiKey)
            return prioritize(models, matching: ["whisper", "transcribe", "stt", "asr", "audio", "parakeet"])
        }
    }

    static func normalizeOpenAIBase(_ raw: String, provider: LLMProvider? = nil) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty, let provider {
            return provider.presetBaseURL
        }
        if (provider == .ollama || s.contains(":11434")) && !s.hasSuffix("/v1") && !s.contains("/v1/") {
            s += "/v1"
        }
        return s
    }

    static func websocketToHTTPBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasPrefix("wss://") {
            s = "https://" + s.dropFirst("wss://".count)
        } else if s.hasPrefix("ws://") {
            s = "http://" + s.dropFirst("ws://".count)
        }
        if let idx = s.range(of: "/realtime") {
            s = String(s[..<idx.lowerBound])
        }
        return s
    }

    private static func fetchOpenAIModels(baseURL: String, apiKey: String) async throws -> [String] {
        let cleanedBase = normalizeOpenAIBase(baseURL)
        guard !cleanedBase.isEmpty else {
            throw LLMError.invalidURL("Enter a Base URL first")
        }
        let url = try LLMClient.openAIEndpoint(baseURL: cleanedBase, suffix: "/models")
        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }
        return try await fetchJSONModels(url: url, headers: headers)
    }

    private static func fetchGeminiModels(apiKey: String) async throws -> [String] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw LLMError.missingAPIKey("Gemini") }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200") else {
            throw LLMError.invalidURL("Gemini models")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(data: data, encoding: .utf8) ?? "Failed to list Gemini models"
            throw LLMError.httpError(status, String(msg.prefix(240)))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["models"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { item -> String? in
            guard let name = item["name"] as? String else { return nil }
            return name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name
        }
        .sorted()
    }

    private static func fetchOllamaTags(baseURL: String) async throws -> [String] {
        var root = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/v1") { root = String(root.dropLast(3)) }
        guard let url = URL(string: "\(root)/api/tags") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            return []
        }
        return models.compactMap { $0["name"] as? String }.sorted()
    }

    private static func fetchJSONModels(url: URL, headers: [String: String]) async throws -> [String] {
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(data: data, encoding: .utf8) ?? "Failed to fetch models"
            throw LLMError.httpError(status, String(msg.prefix(240)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse("Invalid /models JSON response")
        }
        if let list = json["data"] as? [[String: Any]] {
            return list.compactMap { $0["id"] as? String }.sorted()
        }
        if let list = json["models"] as? [[String: Any]] {
            return list.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }.sorted()
        }
        return []
    }

    private static func prioritize(_ models: [String], matching keywords: [String]) -> [String] {
        let preferred = models.filter { id in
            let low = id.lowercased()
            return keywords.contains { low.contains($0) }
        }
        let rest = models.filter { !preferred.contains($0) }
        return preferred + rest
    }
}

enum LocalSpeechModels {
    static var whisperModelsDirectory: URL {
        AppPaths.supportDirectory.appendingPathComponent("Models", isDirectory: true)
    }

    static func discoverWhisperModels() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots: [URL] = [
            whisperModelsDirectory,
            home.appendingPathComponent(".cache/whisper", isDirectory: true),
            home.appendingPathComponent(".local/share/whisper", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/share/whisper-cpp/models", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/share/whisper-cpp/models", isDirectory: true),
        ]
        var found: [URL] = []
        var seen = Set<String>()
        for root in roots {
            let contents = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for url in contents where url.pathExtension == "bin" && url.lastPathComponent.hasPrefix("ggml") {
                if seen.insert(url.path).inserted {
                    found.append(url)
                }
            }
        }
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func isParakeetInstalled() -> Bool {
        let dir = AsrModels.defaultCacheDirectory(for: .v3)
        return AsrModels.modelsExist(at: dir, version: .v3)
    }

    static func downloadParakeet() async throws {
        _ = try await AsrModels.download(version: .v3, encoderPrecision: .int8)
    }

    static func downloadWhisperModel(_ preset: WhisperModelPreset) async throws -> URL {
        AppPaths.ensure(whisperModelsDirectory)
        let dest = whisperModelsDirectory.appendingPathComponent(preset.filename)
        if FileManager.default.fileExists(atPath: dest.path) {
            return dest
        }
        let (tmpURL, response) = try await URLSession.shared.download(from: preset.downloadURL)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            try? FileManager.default.removeItem(at: tmpURL)
            throw LLMError.httpError(status, "Failed to download \(preset.filename)")
        }
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: tmpURL, to: dest)
        return dest
    }
}
