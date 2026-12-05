import Foundation

enum LLMProvider: String, CaseIterable, Identifiable {
    case anthropic = "Anthropic"
    case openai = "OpenAI"
    case gemini = "Gemini"
    case ollama = "Ollama"
    case custom = "Custom"

    var id: String { rawValue }

    var label: String { self == .custom ? "Custom (OpenAI-compatible)" : rawValue }

    var defaultModel: String {
        switch self {
        case .anthropic: return "claude-sonnet-4-20250514"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .ollama: return "llama3.2"
        case .custom: return "openai/gpt-4o-mini"
        }
    }
}

enum ResponseStyle: String, CaseIterable, Identifiable {
    case brief = "Brief"
    case normal = "Normal"
    case detailed = "Detailed"

    var id: String { rawValue }

    var instruction: String {
        PromptStore.readInstruction(for: self)
    }
}

enum ToolBridgeMode: String, CaseIterable, Identifiable, Codable {
    case auto = "Auto (Bifrost /mcp)"
    case bifrost = "Bifrost MCP"
    case disabled = "Disabled"

    var id: String { rawValue }
}

protocol ToolExecutor {
    func execute(toolCalls: [[String: Any]], baseURL: String, apiKey: String) async throws -> [String]
}

struct BifrostMCPToolExecutor: ToolExecutor {
    let gracefulFallbackOn404: Bool

    func execute(toolCalls: [[String: Any]], baseURL: String, apiKey: String) async throws -> [String] {
        let url = try LLMClient.openAIEndpoint(baseURL: baseURL, suffix: "/mcp/tool/execute")
        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }

        var results: [String] = []
        results.reserveCapacity(toolCalls.count)

        for tc in toolCalls {
            let req = try LLMClient.makeRequest(url: url, headers: headers, body: tc)
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                if gracefulFallbackOn404 && (status == 404 || status == 405) {
                    results.append("Tool execution endpoint not available on this gateway (HTTP \(status)). Answer directly without tool execution.")
                    continue
                }
                let text = String(data: data, encoding: .utf8) ?? "Tool execution failed"
                results.append("Tool error (HTTP \(status)): \(String(text.prefix(300)))")
                continue
            }

            guard let obj = try? JSONSerialization.jsonObject(with: data) else {
                results.append(String(data: data, encoding: .utf8) ?? "OK")
                continue
            }

            if let dict = obj as? [String: Any] {
                if let content = dict["content"] as? String {
                    results.append(content)
                } else if let result = dict["result"] as? String {
                    results.append(result)
                } else if let d = try? JSONSerialization.data(withJSONObject: dict),
                          let s = String(data: d, encoding: .utf8) {
                    results.append(s)
                } else {
                    results.append("OK")
                }
            } else if let arr = obj as? [[String: Any]], let first = arr.first {
                if let content = first["content"] as? String {
                    results.append(content)
                } else if let result = first["result"] as? String {
                    results.append(result)
                } else if let d = try? JSONSerialization.data(withJSONObject: arr),
                          let s = String(data: d, encoding: .utf8) {
                    results.append(s)
                } else {
                    results.append("OK")
                }
            } else {
                results.append(String(data: data, encoding: .utf8) ?? "OK")
            }
        }

        return results
    }
}

struct DisabledToolExecutor: ToolExecutor {
    func execute(toolCalls: [[String: Any]], baseURL: String, apiKey: String) async throws -> [String] {
        toolCalls.map { _ in "Client-side tool execution is disabled. Answer directly without tools." }
    }
}

struct CompositeToolExecutor: ToolExecutor {
    let integrations: [any LocalIntegration]
    let config: CompanionConfig
    let remote: any ToolExecutor

    func execute(toolCalls: [[String: Any]], baseURL: String, apiKey: String) async throws -> [String] {
        var results = [String](repeating: "OK", count: toolCalls.count)
        var remoteIndices: [Int] = []
        var remoteCalls: [[String: Any]] = []

        for (idx, tc) in toolCalls.enumerated() {
            let fn = tc["function"] as? [String: Any]
            let name = (fn?["name"] as? String) ?? ""
            let args = (fn?["arguments"] as? String) ?? "{}"
            if let handler = integrations.first(where: { $0.canHandle(toolName: name) }) {
                results[idx] = await handler.execute(toolName: name, argumentsJSON: args, config: config)
            } else {
                remoteIndices.append(idx)
                remoteCalls.append(tc)
            }
        }

        if !remoteCalls.isEmpty {
            let remoteOut = try await remote.execute(toolCalls: remoteCalls, baseURL: baseURL, apiKey: apiKey)
            for (rIdx, origIdx) in remoteIndices.enumerated() where rIdx < remoteOut.count {
                results[origIdx] = remoteOut[rIdx]
            }
        }
        return results
    }
}

enum ToolExecutorFactory {
    static func executor(for mode: ToolBridgeMode) -> any ToolExecutor {
        switch mode {
        case .auto:
            return BifrostMCPToolExecutor(gracefulFallbackOn404: true)
        case .bifrost:
            return BifrostMCPToolExecutor(gracefulFallbackOn404: false)
        case .disabled:
            return DisabledToolExecutor()
        }
    }
}

struct ProviderProfile: Codable, Equatable {
    var apiKey: String = ""
    var model: String = ""
    var baseURL: String = ""
}

struct CompanionConfig {
    var provider: LLMProvider
    var profiles: [String: ProviderProfile]
    var logPath: String
    var opacity: Double
    var fontScale: Double
    var autoShowOnAsk: Bool
    var useStreaming: Bool
    var responseStyle: ResponseStyle
    var customSystemPrompt: String
    var companionName: String
    var companionIcon: String
    var autoRefreshCharacter: Bool
    var opacityOnlyInWoW: Bool
    var minimalInGame: Bool
    var hideOutsideWoW: Bool
    var toolBridgeMode: ToolBridgeMode
    var ttsProvider: TTSProvider
    var ttsVoice: String
    var ttsModel: String
    var ttsBaseURL: String
    var ttsAPIKey: String
    var ttsAutoSpeak: Bool
    var ttsStyle: String
    var ttsPitchCents: Double
    var ttsSpeed: Double
    var ttsAccent: TTSAccent
    var sttProvider: STTProvider
    var sttModel: String
    var sttBaseURL: String
    var sttAPIKey: String
    var sttAutoSend: Bool
    var sttLanguage: String
    var allowChatLogAsks: Bool
    var sttCleanup: Bool

    var apiKey: String {
        get {
            let stored = profiles[provider.rawValue]?.apiKey ?? ""
            if !stored.isEmpty { return stored } // legacy value, migrated on save
            return Keychain.string(for: "llm.\(provider.rawValue)") ?? ""
        }
        set {
            Keychain.set(newValue, for: "llm.\(provider.rawValue)")
            var p = profiles[provider.rawValue] ?? ProviderProfile()
            p.apiKey = ""
            profiles[provider.rawValue] = p
        }
    }

    /// Key for a *specific* target provider. Never falls back to the active chat
    /// provider's key, so a voice/STT request can't leak another vendor's secret.
    func key(for target: LLMProvider) -> String {
        if target == provider { return apiKey }
        let legacy = profiles[target.rawValue]?.apiKey ?? ""
        if !legacy.isEmpty { return legacy }
        return Keychain.string(for: "llm.\(target.rawValue)") ?? ""
    }

    var model: String {
        get { profiles[provider.rawValue]?.model ?? "" }
        set {
            var p = profiles[provider.rawValue] ?? ProviderProfile()
            p.model = newValue
            profiles[provider.rawValue] = p
        }
    }

    var customBaseURL: String {
        get {
            let val = profiles[LLMProvider.custom.rawValue]?.baseURL ?? ""
            return val.isEmpty ? "http://localhost:8080/v1" : val
        }
        set {
            var p = profiles[LLMProvider.custom.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            profiles[LLMProvider.custom.rawValue] = p
        }
    }

    var ollamaHost: String {
        get {
            let val = profiles[LLMProvider.ollama.rawValue]?.baseURL ?? ""
            return val.isEmpty ? "http://localhost:11434" : val
        }
        set {
            var p = profiles[LLMProvider.ollama.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            profiles[LLMProvider.ollama.rawValue] = p
        }
    }

    static func load() -> CompanionConfig {
        let d = UserDefaults.standard
        let env = ProcessInfo.processInfo.environment

        let defaultProvider: LLMProvider
        if let saved = d.string(forKey: "provider"), let p = LLMProvider(rawValue: saved) {
            defaultProvider = p
        } else if !(env["BESPOKE_BASE_URL"] ?? "").isEmpty {
            defaultProvider = .custom
        } else if !(env["ANTHROPIC_API_KEY"] ?? "").isEmpty {
            defaultProvider = .anthropic
        } else if !(env["OPENAI_API_KEY"] ?? "").isEmpty {
            defaultProvider = .openai
        } else if !(env["GEMINI_API_KEY"] ?? "").isEmpty {
            defaultProvider = .gemini
        } else {
            defaultProvider = .ollama
        }

        var loadedProfiles: [String: ProviderProfile] = [:]
        if let data = d.data(forKey: "providerProfiles"),
           let decoded = try? JSONDecoder().decode([String: ProviderProfile].self, from: data) {
            loadedProfiles = decoded
        } else {
            // Migrate legacy flat keys into the active provider's profile
            let legacyKey = d.string(forKey: "apiKey") ?? ""
            let legacyModel = d.string(forKey: "model") ?? env["BESPOKE_MODEL"] ?? ""
            let legacyCustomURL = d.string(forKey: "customBaseURL") ?? env["BESPOKE_BASE_URL"] ?? "http://localhost:8080/v1"
            let legacyOllama = d.string(forKey: "ollamaHost") ?? env["OLLAMA_HOST"] ?? "http://localhost:11434"

            loadedProfiles[defaultProvider.rawValue] = ProviderProfile(
                apiKey: legacyKey,
                model: legacyModel,
                baseURL: defaultProvider == .custom ? legacyCustomURL : (defaultProvider == .ollama ? legacyOllama : "")
            )
            if defaultProvider != .custom {
                loadedProfiles[LLMProvider.custom.rawValue] = ProviderProfile(baseURL: legacyCustomURL)
            }
            if defaultProvider != .ollama {
                loadedProfiles[LLMProvider.ollama.rawValue] = ProviderProfile(baseURL: legacyOllama)
            }
        }

        // Fill empty keys from environment variables if not explicitly saved
        let envMap: [(LLMProvider, String?)] = [
            (.anthropic, env["ANTHROPIC_API_KEY"]),
            (.openai, env["OPENAI_API_KEY"]),
            (.gemini, env["GEMINI_API_KEY"]),
        ]
        for (prov, envVal) in envMap {
            if let envVal, !envVal.isEmpty {
                var p = loadedProfiles[prov.rawValue] ?? ProviderProfile()
                if p.apiKey.isEmpty {
                    p.apiKey = envVal
                    loadedProfiles[prov.rawValue] = p
                }
            }
        }

        let style = ResponseStyle(rawValue: d.string(forKey: "responseStyle") ?? "") ?? .brief
        let bridgeMode = ToolBridgeMode(rawValue: d.string(forKey: "toolBridgeMode") ?? "") ?? .auto
        let ttsProv = TTSProvider(rawValue: d.string(forKey: "ttsProvider") ?? "") ?? .system

        let ttsAcc = TTSAccent(rawValue: d.string(forKey: "ttsAccent") ?? "") ?? .auto

        for (key, profile) in loadedProfiles where !profile.apiKey.isEmpty {
            Keychain.set(profile.apiKey, for: "llm.\(key)")
            loadedProfiles[key]?.apiKey = ""
        }
        d.removeObject(forKey: "apiKey")
        d.removeObject(forKey: "ttsAPIKey")
        d.removeObject(forKey: "sttAPIKey")
        if let sanitized = try? JSONEncoder().encode(loadedProfiles) {
            d.set(sanitized, forKey: "providerProfiles")
        }

        return CompanionConfig(
            provider: defaultProvider,
            profiles: loadedProfiles,
            logPath: d.string(forKey: "logPath") ?? MemoryStore.detectChatLogPath() ?? "/Applications/World of Warcraft/_retail_/Logs/WoWChatLog.txt",
            opacity: d.object(forKey: "opacity") != nil ? d.double(forKey: "opacity") : 0.92,
            fontScale: d.object(forKey: "fontScale") != nil ? d.double(forKey: "fontScale") : 1.0,
            autoShowOnAsk: d.object(forKey: "autoShowOnAsk") != nil ? d.bool(forKey: "autoShowOnAsk") : true,
            useStreaming: d.object(forKey: "useStreaming") != nil ? d.bool(forKey: "useStreaming") : true,
            responseStyle: style,
            customSystemPrompt: d.string(forKey: "customSystemPrompt") ?? "",
            companionName: d.string(forKey: "companionName") ?? "Chromie",
            companionIcon: d.string(forKey: "companionIcon") ?? "hourglass.circle.fill",
            autoRefreshCharacter: d.object(forKey: "autoRefreshCharacter") != nil ? d.bool(forKey: "autoRefreshCharacter") : true,
            opacityOnlyInWoW: d.object(forKey: "opacityOnlyInWoW") != nil ? d.bool(forKey: "opacityOnlyInWoW") : true,
            minimalInGame: d.object(forKey: "minimalInGame") != nil ? d.bool(forKey: "minimalInGame") : true,
            hideOutsideWoW: d.object(forKey: "hideOutsideWoW") != nil ? d.bool(forKey: "hideOutsideWoW") : true,
            toolBridgeMode: bridgeMode,
            ttsProvider: ttsProv,
            ttsVoice: d.string(forKey: "ttsVoice") ?? "",
            ttsModel: d.string(forKey: "ttsModel") ?? "",
            ttsBaseURL: d.string(forKey: "ttsBaseURL") ?? "",
            ttsAPIKey: Keychain.string(for: "tts") ?? d.string(forKey: "ttsAPIKey") ?? "",
            ttsAutoSpeak: d.object(forKey: "ttsAutoSpeak") != nil ? d.bool(forKey: "ttsAutoSpeak") : false,
            ttsStyle: d.string(forKey: "ttsStyle") ?? "",
            ttsPitchCents: d.object(forKey: "ttsPitchCents") != nil ? d.double(forKey: "ttsPitchCents") : 0.0,
            ttsSpeed: d.object(forKey: "ttsSpeed") != nil ? d.double(forKey: "ttsSpeed") : 1.0,
            ttsAccent: ttsAcc,
            sttProvider: STTProvider(rawValue: d.string(forKey: "sttProvider") ?? "") ?? .apple,
            sttModel: d.string(forKey: "sttModel") ?? "",
            sttBaseURL: d.string(forKey: "sttBaseURL") ?? "",
            sttAPIKey: Keychain.string(for: "stt") ?? d.string(forKey: "sttAPIKey") ?? "",
            sttAutoSend: d.object(forKey: "sttAutoSend") != nil ? d.bool(forKey: "sttAutoSend") : false,
            sttLanguage: d.string(forKey: "sttLanguage") ?? "en-US",
            allowChatLogAsks: d.object(forKey: "allowChatLogAsks") != nil ? d.bool(forKey: "allowChatLogAsks") : false,
            sttCleanup: d.object(forKey: "sttCleanup") != nil ? d.bool(forKey: "sttCleanup") : true
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(provider.rawValue, forKey: "provider")
        var sanitized = profiles
        for (key, profile) in sanitized where !profile.apiKey.isEmpty {
            Keychain.set(profile.apiKey, for: "llm.\(key)")
            sanitized[key]?.apiKey = ""
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            d.set(data, forKey: "providerProfiles")
        }
        d.set(logPath, forKey: "logPath")
        d.set(opacity, forKey: "opacity")
        d.set(fontScale, forKey: "fontScale")
        d.set(autoShowOnAsk, forKey: "autoShowOnAsk")
        d.set(useStreaming, forKey: "useStreaming")
        d.set(responseStyle.rawValue, forKey: "responseStyle")
        d.set(customSystemPrompt, forKey: "customSystemPrompt")
        d.set(companionName, forKey: "companionName")
        d.set(companionIcon, forKey: "companionIcon")
        d.set(autoRefreshCharacter, forKey: "autoRefreshCharacter")
        d.set(opacityOnlyInWoW, forKey: "opacityOnlyInWoW")
        d.set(minimalInGame, forKey: "minimalInGame")
        d.set(hideOutsideWoW, forKey: "hideOutsideWoW")
        d.set(toolBridgeMode.rawValue, forKey: "toolBridgeMode")
        d.set(ttsProvider.rawValue, forKey: "ttsProvider")
        d.set(ttsVoice, forKey: "ttsVoice")
        d.set(ttsModel, forKey: "ttsModel")
        d.set(ttsBaseURL, forKey: "ttsBaseURL")
        Keychain.set(ttsAPIKey, for: "tts")
        d.removeObject(forKey: "ttsAPIKey")
        d.set(ttsAutoSpeak, forKey: "ttsAutoSpeak")
        d.set(ttsStyle, forKey: "ttsStyle")
        d.set(ttsPitchCents, forKey: "ttsPitchCents")
        d.set(ttsSpeed, forKey: "ttsSpeed")
        d.set(ttsAccent.rawValue, forKey: "ttsAccent")
        d.set(sttProvider.rawValue, forKey: "sttProvider")
        d.set(sttModel, forKey: "sttModel")
        d.set(sttBaseURL, forKey: "sttBaseURL")
        Keychain.set(sttAPIKey, for: "stt")
        d.removeObject(forKey: "sttAPIKey")
        d.set(sttAutoSend, forKey: "sttAutoSend")
        d.set(sttLanguage, forKey: "sttLanguage")
        d.set(allowChatLogAsks, forKey: "allowChatLogAsks")
        d.set(sttCleanup, forKey: "sttCleanup")
    }
}

enum LLMError: LocalizedError {
    case invalidResponse(String)
    case httpError(Int, String)
    case missingAPIKey(String)
    case invalidURL(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let msg): return msg
        case .httpError(let code, let body): return "HTTP \(code): \(body)"
        case .missingAPIKey(let provider): return "No API key set for \(provider). Open Settings (gear icon) to add one."
        case .invalidURL(let url): return "Invalid endpoint URL: \(url)"
        }
    }
}

struct LLMMessage {
    let role: String // "user" or "assistant"
    let content: String
    var imageBase64: String? = nil
}

struct LLMClient {
    static func defaultBasePrompt(for config: CompanionConfig) -> String {
        let name = config.companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let persona = name.isEmpty ? "Chromie" : name
        return PromptStore.readBase(persona: persona)
    }

    static func systemPrompt(for config: CompanionConfig, character: CharacterProfile? = nil) -> String {
        var charLine = ""
        if let c = character, !c.name.isEmpty, c.name != "Adventurer" {
            var details = [c.name]
            if c.level > 0 { details.append("Level \(c.level)") }
            if !c.faction.isEmpty { details.append(c.faction) }
            if !c.race.isEmpty { details.append(c.race) }
            if !c.className.isEmpty && c.level > 0 { details.append(c.className) }
            if !c.zone.isEmpty { details.append("in \(c.zone)") }
            charLine = "\nCurrent player character: \(details.joined(separator: " "))."
            if let q = c.quests, !q.isEmpty {
                charLine += "\nActive quests: \(q)."
            }
        }
        let custom = config.customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = custom.isEmpty ? defaultBasePrompt(for: config) : custom
        let memory = MemoryFiles.curatedBlock()
        return "\(base)\(charLine)\(memory)\n\nFormatting: \(config.responseStyle.instruction)"
    }

    private static func resolvedModel(for config: CompanionConfig) -> String {
        let trimmed = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? config.provider.defaultModel : trimmed
    }

    static func ask(messages: [LLMMessage], config: CompanionConfig, character: CharacterProfile? = nil) async throws -> (provider: String, answer: String) {
        var nonStreamConfig = config
        nonStreamConfig.useStreaming = false
        return try await askStream(messages: messages, config: nonStreamConfig, character: character) { _ in }
    }

    static func askStream(
        messages: [LLMMessage],
        config: CompanionConfig,
        character: CharacterProfile? = nil,
        integrations: [any LocalIntegration] = [],
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> (provider: String, answer: String) {
        let model = resolvedModel(for: config)

        let sys = systemPrompt(for: config, character: character)

        switch config.provider {
        case .anthropic:
            guard !config.apiKey.isEmpty else { throw LLMError.missingAPIKey("Anthropic") }
            if config.useStreaming {
                let text = try await streamAnthropic(messages: messages, system: sys, apiKey: config.apiKey, model: model, onChunk: onChunk)
                return (model, text)
            } else {
                let text = try await callAnthropic(messages: messages, system: sys, apiKey: config.apiKey, model: model)
                await onChunk(text)
                return (model, text)
            }
        case .openai:
            guard !config.apiKey.isEmpty else { throw LLMError.missingAPIKey("OpenAI") }
            if config.useStreaming {
                let text = try await streamOpenAICompatible(
                    messages: messages,
                    system: sys,
                    baseURL: "https://api.openai.com/v1",
                    apiKey: config.apiKey,
                    model: model,
                    onChunk: onChunk
                )
                return (model, text)
            } else {
                let text = try await callOpenAICompatible(
                    messages: messages,
                    system: sys,
                    baseURL: "https://api.openai.com/v1",
                    apiKey: config.apiKey,
                    model: model
                )
                await onChunk(text)
                return (model, text)
            }
        case .custom:
            let remoteExecutor = ToolExecutorFactory.executor(for: config.toolBridgeMode)
            let executor = CompositeToolExecutor(integrations: integrations, config: config, remote: remoteExecutor)
            let localTools = integrations.filter { $0.isEnabled }.flatMap { $0.toolSchemas() }
            if config.useStreaming {
                let text = try await runOpenAIToolLoop(
                    messages: messages,
                    system: sys,
                    baseURL: config.customBaseURL,
                    apiKey: config.apiKey,
                    model: model,
                    streaming: true,
                    tools: localTools,
                    toolExecutor: executor,
                    onChunk: onChunk
                )
                return ("custom:\(model)", text)
            } else {
                let text = try await runOpenAIToolLoop(
                    messages: messages,
                    system: sys,
                    baseURL: config.customBaseURL,
                    apiKey: config.apiKey,
                    model: model,
                    streaming: false,
                    tools: localTools,
                    toolExecutor: executor,
                    onChunk: onChunk
                )
                await onChunk(text)
                return ("custom:\(model)", text)
            }
        case .gemini:
            guard !config.apiKey.isEmpty else { throw LLMError.missingAPIKey("Gemini") }
            let text = try await callGemini(messages: messages, system: sys, apiKey: config.apiKey, model: model)
            await onChunk(text)
            return (model, text)
        case .ollama:
            if config.useStreaming {
                let text = try await streamOllama(messages: messages, system: sys, host: config.ollamaHost, model: model, onChunk: onChunk)
                return ("ollama:\(model)", text)
            } else {
                let text = try await callOllama(messages: messages, system: sys, host: config.ollamaHost, model: model)
                await onChunk(text)
                return ("ollama:\(model)", text)
            }
        }
    }

    private static func postJSON(url: URL, headers: [String: String], body: [String: Any]) async throws -> [String: Any] {
        let req = try makeRequest(url: url, headers: headers, body: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(text.prefix(300)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse("Invalid JSON response")
        }
        return json
    }

    private static func openAIMessageArray(system: String, messages: [LLMMessage]) -> [[String: Any]] {
        var formatted: [[String: Any]] = [["role": "system", "content": system]]
        for msg in messages {
            if let b64 = msg.imageBase64 {
                formatted.append([
                    "role": msg.role,
                    "content": [
                        ["type": "text", "text": msg.content],
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                    ]
                ])
            } else {
                formatted.append(["role": msg.role, "content": msg.content])
            }
        }
        return formatted
    }

    private static func anthropicMessageArray(messages: [LLMMessage]) -> [[String: Any]] {
        messages.map { msg in
            if let b64 = msg.imageBase64 {
                return [
                    "role": msg.role,
                    "content": [
                        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": b64]],
                        ["type": "text", "text": msg.content]
                    ]
                ]
            }
            return ["role": msg.role, "content": msg.content]
        }
    }

    static func openAIEndpoint(baseURL: String, suffix: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanedBase = trimmed.hasSuffix("/chat/completions")
            ? String(trimmed.dropLast("/chat/completions".count))
            : trimmed
        let endpointString = "\(cleanedBase)\(suffix)"
        guard let url = URL(string: endpointString), url.scheme != nil else {
            throw LLMError.invalidURL(endpointString)
        }
        return url
    }

    private static func runOpenAIToolLoop(
        messages: [LLMMessage],
        system: String,
        baseURL: String,
        apiKey: String,
        model: String,
        streaming: Bool,
        tools: [[String: Any]] = [],
        toolExecutor: any ToolExecutor,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        var rawMessages = openAIMessageArray(system: system, messages: messages)
        let maxRounds = 8

        for _ in 0..<maxRounds {
            let (content, toolCalls) = try await sendOpenAIRound(
                rawMessages: rawMessages,
                baseURL: baseURL,
                apiKey: apiKey,
                model: model,
                streaming: streaming,
                tools: tools,
                onChunk: onChunk
            )

            if toolCalls.isEmpty {
                return content
            }


            rawMessages.append([
                "role": "assistant",
                "content": content,
                "tool_calls": toolCalls
            ])

            let toolOutputs = try await toolExecutor.execute(
                toolCalls: toolCalls,
                baseURL: baseURL,
                apiKey: apiKey
            )

            for (idx, tc) in toolCalls.enumerated() {
                let callID = (tc["id"] as? String) ?? "call_\(idx)"
                let output = idx < toolOutputs.count ? toolOutputs[idx] : "Tool executed."
                rawMessages.append([
                    "role": "tool",
                    "tool_call_id": callID,
                    "content": output
                ])
            }
        }

        // Models sometimes keep calling tools; make one last attempt without tools
        // instead of failing the whole answer.
        let (content, _) = try await sendOpenAIRound(
            rawMessages: rawMessages,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            streaming: false,
            tools: [],
            onChunk: onChunk
        )
        if !content.isEmpty { return content }
        throw LLMError.invalidResponse("The model kept calling tools and returned no answer.")
    }

    private static func sendOpenAIRound(
        rawMessages: [[String: Any]],
        baseURL: String,
        apiKey: String,
        model: String,
        streaming: Bool,
        tools: [[String: Any]] = [],
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> (content: String, toolCalls: [[String: Any]]) {
        let url = try openAIEndpoint(baseURL: baseURL, suffix: "/chat/completions")
        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }

        if !streaming {
            var body: [String: Any] = ["model": model, "max_tokens": 2500, "messages": rawMessages]
            if !tools.isEmpty { body["tools"] = tools }
            let json = try await postJSON(
                url: url,
                headers: headers,
                body: body
            )
            guard let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any] else {
                throw LLMError.invalidResponse("Unexpected OpenAI-compatible payload")
            }
            let toolCalls = msg["tool_calls"] as? [[String: Any]] ?? []
            let rawContent = (msg["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !toolCalls.isEmpty {
                return (rawContent, toolCalls)
            }
            if !rawContent.isEmpty { return (rawContent, []) }
            let reasoning = ((msg["reasoning_content"] as? String) ?? (msg["reasoning"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !reasoning.isEmpty { return (reasoning, []) }
            throw LLMError.invalidResponse("Model returned an empty response")
        }

        var streamBody: [String: Any] = ["model": model, "max_tokens": 2500, "stream": true, "messages": rawMessages]
        if !tools.isEmpty { streamBody["tools"] = tools }
        let req = try makeRequest(
            url: url,
            headers: headers,
            body: streamBody
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            let errText = String(data: errData, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(errText.prefix(300)))
        }

        var contentAcc = ""
        var reasoningAcc = ""
        var toolMap: [Int: (id: String, type: String, name: String, args: String)] = [:]

        for try await line in bytes.lines {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.hasPrefix("data:") else { continue }
            let payload = String(clean.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }

            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let choice = choices.first else {
                continue
            }

            if let delta = choice["delta"] as? [String: Any] {
                if let piece = delta["content"] as? String, !piece.isEmpty {
                    contentAcc += piece
                    await onChunk(contentAcc)
                } else if let rPiece = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String), !rPiece.isEmpty {
                    reasoningAcc += rPiece
                }
                if let tcs = delta["tool_calls"] as? [[String: Any]] {
                    for tc in tcs {
                        let idx = (tc["index"] as? Int) ?? 0
                        var entry = toolMap[idx] ?? (id: "call_\(idx)", type: "function", name: "", args: "")
                        if let id = tc["id"] as? String, !id.isEmpty { entry.id = id }
                        if let t = tc["type"] as? String, !t.isEmpty { entry.type = t }
                        if let fn = tc["function"] as? [String: Any] {
                            if let n = fn["name"] as? String { entry.name += n }
                            if let a = fn["arguments"] as? String { entry.args += a }
                        }
                        toolMap[idx] = entry
                    }
                }
            } else if let msg = choice["message"] as? [String: Any] {
                if let text = msg["content"] as? String, !text.isEmpty {
                    contentAcc = text
                    await onChunk(contentAcc)
                }
            }
        }

        if !toolMap.isEmpty {
            let assembled: [[String: Any]] = toolMap.keys.sorted().compactMap { idx in
                guard let item = toolMap[idx], !item.name.isEmpty else { return nil }
                return [
                    "id": item.id,
                    "type": item.type,
                    "function": [
                        "name": item.name,
                        "arguments": item.args.isEmpty ? "{}" : item.args
                    ]
                ]
            }
            if !assembled.isEmpty {
                return (contentAcc, assembled)
            }
        }

        let trimmedContent = contentAcc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedContent.isEmpty { return (trimmedContent, []) }
        let trimmedReasoning = reasoningAcc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReasoning.isEmpty { return (trimmedReasoning, []) }
        throw LLMError.invalidResponse("Model returned an empty response")
    }

    private static func callOpenAICompatible(
        messages: [LLMMessage],
        system: String,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmed.hasSuffix("/chat/completions") ? trimmed : "\(trimmed)/chat/completions"
        guard let url = URL(string: endpointString), url.scheme != nil else {
            throw LLMError.invalidURL(endpointString)
        }

        let formatted = openAIMessageArray(system: system, messages: messages)

        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }

        let json = try await postJSON(
            url: url,
            headers: headers,
            body: ["model": model, "max_tokens": 2500, "messages": formatted]
        )
        guard let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw LLMError.invalidResponse("Unexpected OpenAI-compatible payload")
        }
        let rawContent = (msg["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !rawContent.isEmpty { return rawContent }
        let reasoning = ((msg["reasoning_content"] as? String) ?? (msg["reasoning"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoning.isEmpty { return reasoning }
        throw LLMError.invalidResponse("Model returned an empty response")
    }

    private static func callAnthropic(messages: [LLMMessage], system: String, apiKey: String, model: String) async throws -> String {
        let formatted = anthropicMessageArray(messages: messages)
        let json = try await postJSON(
            url: URL(string: "https://api.anthropic.com/v1/messages")!,
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
            body: ["model": model, "max_tokens": 2500, "system": system, "messages": formatted]
        )
        guard let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw LLMError.invalidResponse("Unexpected Anthropic payload")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func callOllama(messages: [LLMMessage], system: String, host: String, model: String) async throws -> String {
        let base = host.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let formatted = openAIMessageArray(system: system, messages: messages)
        let json = try await postJSON(
            url: URL(string: "\(base)/api/chat")!,
            headers: [:],
            body: ["model": model, "stream": false, "messages": formatted]
        )
        guard let msg = json["message"] as? [String: Any],
              let text = msg["content"] as? String else {
            throw LLMError.invalidResponse("Unexpected Ollama payload")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func makeRequest(url: URL, headers: [String: String], body: [String: Any]) throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private static func streamOpenAICompatible(
        messages: [LLMMessage],
        system: String,
        baseURL: String,
        apiKey: String,
        model: String,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmed.hasSuffix("/chat/completions") ? trimmed : "\(trimmed)/chat/completions"
        guard let url = URL(string: endpointString), url.scheme != nil else {
            throw LLMError.invalidURL(endpointString)
        }

        let formatted = openAIMessageArray(system: system, messages: messages)

        var headers: [String: String] = [:]
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            headers["Authorization"] = "Bearer \(cleanKey)"
        }

        let req = try makeRequest(
            url: url,
            headers: headers,
            body: [
                "model": model,
                "max_tokens": 2500,
                "stream": true,
                "messages": formatted
            ]
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            let errText = String(data: errData, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(errText.prefix(300)))
        }

        var contentAcc = ""
        var reasoningAcc = ""
        var toolNames: [String] = []

        for try await line in bytes.lines {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.hasPrefix("data:") else { continue }
            let payload = String(clean.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }

            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let choice = choices.first else {
                continue
            }

            if let delta = choice["delta"] as? [String: Any] {
                if let piece = delta["content"] as? String, !piece.isEmpty {
                    contentAcc += piece
                    await onChunk(contentAcc)
                } else if let rPiece = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String), !rPiece.isEmpty {
                    reasoningAcc += rPiece
                }
                if let tcs = delta["tool_calls"] as? [[String: Any]] {
                    for tc in tcs {
                        if let fn = tc["function"] as? [String: Any], let tName = fn["name"] as? String, !tName.isEmpty {
                            if !toolNames.contains(tName) { toolNames.append(tName) }
                        }
                    }
                }
            } else if let msg = choice["message"] as? [String: Any] {
                if let text = msg["content"] as? String, !text.isEmpty {
                    contentAcc = text
                    await onChunk(contentAcc)
                }
            }
        }

        let trimmedContent = contentAcc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedContent.isEmpty {
            return trimmedContent
        }
        if !toolNames.isEmpty {
            return "_Model requested tool call(s): `\(toolNames.joined(separator: ", "))` (client-side tool execution not yet wired)._"
        }
        let trimmedReasoning = reasoningAcc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReasoning.isEmpty {
            return trimmedReasoning
        }
        throw LLMError.invalidResponse("Model returned an empty response")
    }

    private static func streamAnthropic(
        messages: [LLMMessage],
        system: String,
        apiKey: String,
        model: String,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let formatted = anthropicMessageArray(messages: messages)
        let req = try makeRequest(
            url: URL(string: "https://api.anthropic.com/v1/messages")!,
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
            body: [
                "model": model,
                "max_tokens": 2500,
                "stream": true,
                "system": system,
                "messages": formatted
            ]
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            let errText = String(data: errData, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(errText.prefix(300)))
        }

        var acc = ""
        for try await line in bytes.lines {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.hasPrefix("data:") else { continue }
            let payload = String(clean.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let delta = json["delta"] as? [String: Any],
               let piece = delta["text"] as? String, !piece.isEmpty {
                acc += piece
                await onChunk(acc)
            }
        }

        let finalAnswer = acc.trimmingCharacters(in: .whitespacesAndNewlines)
        if finalAnswer.isEmpty {
            throw LLMError.invalidResponse("Anthropic returned an empty response")
        }
        return finalAnswer
    }

    private static func streamOllama(
        messages: [LLMMessage],
        system: String,
        host: String,
        model: String,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let base = host.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let formatted = openAIMessageArray(system: system, messages: messages)

        let req = try makeRequest(
            url: URL(string: "\(base)/api/chat")!,
            headers: [:],
            body: [
                "model": model,
                "stream": true,
                "messages": formatted
            ]
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            let errText = String(data: errData, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(errText.prefix(300)))
        }

        var acc = ""
        for try await line in bytes.lines {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msg = json["message"] as? [String: Any],
                  let piece = msg["content"] as? String, !piece.isEmpty else {
                continue
            }
            acc += piece
            await onChunk(acc)
        }

        let finalAnswer = acc.trimmingCharacters(in: .whitespacesAndNewlines)
        if finalAnswer.isEmpty {
            throw LLMError.invalidResponse("Ollama returned an empty response")
        }
        return finalAnswer
    }

    private static func callGemini(messages: [LLMMessage], system: String, apiKey: String, model: String) async throws -> String {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw LLMError.invalidURL("Gemini model")
        }
        let formatted = messages.map { msg -> [String: Any] in
            var parts: [[String: Any]] = [["text": msg.content]]
            if let b64 = msg.imageBase64 {
                parts.insert(["inline_data": ["mime_type": "image/jpeg", "data": b64]], at: 0)
            }
            return [
                "role": msg.role == "assistant" ? "model" : "user",
                "parts": parts
            ]
        }
        let req = try makeRequest(
            url: url,
            headers: ["x-goog-api-key": apiKey],
            body: [
                "system_instruction": ["parts": [["text": system]]],
                "contents": formatted
            ]
        )
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMError.httpError(status, String(text.prefix(300)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw LLMError.invalidResponse("Unexpected Gemini payload")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
