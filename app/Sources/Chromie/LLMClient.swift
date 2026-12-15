import Foundation

enum LLMProvider: String, CaseIterable, Identifiable {
    case openai = "OpenAI"
    case gemini = "Gemini"
    case anthropic = "Anthropic"
    case ollama = "Ollama"
    case lmStudio = "LM Studio"
    case custom = "Custom"

    var id: String { rawValue }

    var label: String {
        self == .custom ? "Custom (OpenAI-Compatible)" : rawValue
    }

    var isAnthropic: Bool { self == .anthropic }

    var requiresAPIKey: Bool {
        self == .openai || self == .gemini || self == .anthropic
    }

    var presetBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .lmStudio: return "http://localhost:1234/v1"
        case .custom: return ""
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

enum OverlayStyle: String, CaseIterable, Identifiable {
    case glass = "Glass"
    case wowTracker = "WoW Tracker"

    var id: String { rawValue }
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
    var voice: String = ""

    init(apiKey: String = "", model: String = "", baseURL: String = "", voice: String = "") {
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL
        self.voice = voice
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? ""
    }
}

struct CustomSlashCommand: Identifiable, Codable, Equatable {
    var id = UUID()
    var command: String
    var prompt: String
    var parameters: [String] = []

    init(id: UUID = UUID(), command: String, prompt: String, parameters: [String] = []) {
        self.id = id
        self.command = command
        self.prompt = prompt
        self.parameters = parameters
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        command = try container.decode(String.self, forKey: .command)
        prompt = try container.decode(String.self, forKey: .prompt)
        parameters = try container.decodeIfPresent([String].self, forKey: .parameters) ?? []
    }

    static func validParameters(_ names: [String]) -> Bool {
        var seen = Set<String>()
        return names.allSatisfy { name in
            guard name != "args", let first = name.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) || first == 95,
                  name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 })
            else { return false }
            return seen.insert(name).inserted
        }
    }

    var usage: String {
        if !parameters.isEmpty {
            return ([normalizedCommand] + parameters.map { "<\($0)>" }).joined(separator: " ")
        }
        return prompt.contains("{{args}}") ? "\(normalizedCommand) <args>" : normalizedCommand
    }


    var normalizedCommand: String {
        let clean = command.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .first ?? ""
        guard !clean.isEmpty else { return "" }
        return (clean.hasPrefix("/") ? clean : "/\(clean)").lowercased()
    }

    func expanded(with arg: String) -> String {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if parameters.isEmpty {
            if p.contains("{{args}}") {
                return p.replacingOccurrences(of: "{{args}}", with: arg)
            }
            return arg.isEmpty ? p : "\(p)\n\nAdditional context: \(arg)"
        }
        let values = arg.split(
            maxSplits: parameters.count - 1,
            omittingEmptySubsequences: true,
            whereSeparator: { $0.isWhitespace }
        ).map(String.init)
        var substitutions = ["args": arg]
        for (index, name) in parameters.enumerated() {
            substitutions[name] = index < values.count ? values[index] : ""
        }

        var result = ""
        var cursor = p.startIndex
        var substituted = false
        while let open = p.range(of: "{{", range: cursor..<p.endIndex),
              let close = p.range(of: "}}", range: open.upperBound..<p.endIndex) {
            result += p[cursor..<open.lowerBound]
            let name = String(p[open.upperBound..<close.lowerBound])
            if let value = substitutions[name] {
                result += value
                substituted = true
            } else {
                result += p[open.lowerBound..<close.upperBound]
            }
            cursor = close.upperBound
        }
        result += p[cursor...]
        if substituted { return result }
        return arg.isEmpty ? p : "\(p)\n\nAdditional context: \(arg)"
    }

    static let defaults: [CustomSlashCommand] = [
        CustomSlashCommand(
            command: "/next",
            prompt: "Based on my level, zone, and active quests, where should I quest or grind next?"
        ),
        CustomSlashCommand(
            command: "/dun",
            prompt: "What dungeons fit my level right now, and where do I pick up their quests?"
        ),
    ]
}

struct CompanionConfig {
    var provider: LLMProvider
    var profiles: [String: ProviderProfile]
    var wowRoot: URL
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
    var ttsProfiles: [String: ProviderProfile]
    var ttsAutoSpeak: Bool
    var ttsConversational: Bool
    var ttsStyle: String
    var ttsPitchCents: Double
    var ttsSpeed: Double
    var ttsAccent: TTSAccent
    var sttProvider: STTProvider
    var sttProfiles: [String: ProviderProfile]
    var sttAutoSend: Bool
    var sttLanguage: String
    var sttCleanup: Bool
    var liveProfile: ProviderProfile
    var dictationTriggerMode: DictationTriggerMode
    var dictationShortcut: HotkeyShortcut
    var liveCallShortcut: HotkeyShortcut
    var overlayShortcut: HotkeyShortcut
    var lockShortcut: HotkeyShortcut
    var customCommands: [CustomSlashCommand]
    var overlayStyle: OverlayStyle

    static func envFallbackKey(for target: LLMProvider) -> String? {
        let env = ProcessInfo.processInfo.environment
        switch target {
        case .anthropic: return env["ANTHROPIC_API_KEY"].flatMap { $0.isEmpty ? nil : $0 }
        case .openai: return env["OPENAI_API_KEY"].flatMap { $0.isEmpty ? nil : $0 }
        case .gemini: return env["GEMINI_API_KEY"].flatMap { $0.isEmpty ? nil : $0 }
        case .ollama, .lmStudio, .custom: return nil
        }
    }

    var micDeviceUID: String
    var micChannel: Int
    var liveEchoGuard: Bool
    var embeddingModel: String = ""
    var apiKey: String {
        get { key(for: provider) }
        set {
            var p = profiles[provider.rawValue] ?? ProviderProfile()
            if Keychain.set(newValue, for: "llm.\(provider.rawValue)") {
                p.apiKey = ""
            } else {
                p.apiKey = newValue
            }
            profiles[provider.rawValue] = p
        }
    }

    /// Key for a *specific* target provider. Never falls back to the active chat
    /// provider's key, so a voice/STT request can't leak another vendor's secret.
    func key(for target: LLMProvider) -> String {
        let legacy = profiles[target.rawValue]?.apiKey ?? ""
        if !legacy.isEmpty { return legacy }
        if let stored = Keychain.string(for: "llm.\(target.rawValue)"), !stored.isEmpty { return stored }
        return Self.envFallbackKey(for: target) ?? ""
    }

    var model: String {
        get { profiles[provider.rawValue]?.model ?? "" }
        set {
            var p = profiles[provider.rawValue] ?? ProviderProfile()
            p.model = newValue
            profiles[provider.rawValue] = p
        }
    }

    var baseURL: String {
        get {
            let stored = profiles[provider.rawValue]?.baseURL ?? ""
            return stored.isEmpty ? provider.presetBaseURL : stored
        }
        set {
            var p = profiles[provider.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            profiles[provider.rawValue] = p
        }
    }

    var effectiveBaseURL: String {
        ModelDiscovery.normalizeOpenAIBase(baseURL, provider: provider)
    }

    var customBaseURL: String {
        get { profiles[LLMProvider.custom.rawValue]?.baseURL ?? "" }
        set {
            var p = profiles[LLMProvider.custom.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            profiles[LLMProvider.custom.rawValue] = p
        }
    }

    // MARK: - Per-provider TTS profile proxies

    var ttsVoice: String {
        get { ttsProfiles[ttsProvider.rawValue]?.voice ?? "" }
        set {
            var p = ttsProfiles[ttsProvider.rawValue] ?? ProviderProfile()
            p.voice = newValue
            ttsProfiles[ttsProvider.rawValue] = p
        }
    }

    var ttsModel: String {
        get { ttsProfiles[ttsProvider.rawValue]?.model ?? "" }
        set {
            var p = ttsProfiles[ttsProvider.rawValue] ?? ProviderProfile()
            p.model = newValue
            ttsProfiles[ttsProvider.rawValue] = p
        }
    }

    var ttsBaseURL: String {
        get {
            let stored = ttsProfiles[ttsProvider.rawValue]?.baseURL ?? ""
            return stored.isEmpty ? ttsProvider.defaultBaseURL : stored
        }
        set {
            var p = ttsProfiles[ttsProvider.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            ttsProfiles[ttsProvider.rawValue] = p
        }
    }

    var ttsAPIKey: String {
        get { ttsKey(for: ttsProvider) }
        set {
            var p = ttsProfiles[ttsProvider.rawValue] ?? ProviderProfile()
            if Keychain.set(newValue, for: "tts.\(ttsProvider.rawValue)") {
                p.apiKey = ""
            } else {
                p.apiKey = newValue
            }
            ttsProfiles[ttsProvider.rawValue] = p
        }
    }

    func ttsKey(for target: TTSProvider) -> String {
        let inline = ttsProfiles[target.rawValue]?.apiKey ?? ""
        if !inline.isEmpty { return inline }
        return Keychain.string(for: "tts.\(target.rawValue)") ?? ""
    }

    // MARK: - Per-provider STT profile proxies

    var sttModel: String {
        get { sttProfiles[sttProvider.rawValue]?.model ?? "" }
        set {
            var p = sttProfiles[sttProvider.rawValue] ?? ProviderProfile()
            p.model = newValue
            sttProfiles[sttProvider.rawValue] = p
        }
    }

    var sttBaseURL: String {
        get {
            let stored = sttProfiles[sttProvider.rawValue]?.baseURL ?? ""
            return stored.isEmpty ? sttProvider.defaultBaseURL : stored
        }
        set {
            var p = sttProfiles[sttProvider.rawValue] ?? ProviderProfile()
            p.baseURL = newValue
            sttProfiles[sttProvider.rawValue] = p
        }
    }

    var sttAPIKey: String {
        get { sttKey(for: sttProvider) }
        set {
            var p = sttProfiles[sttProvider.rawValue] ?? ProviderProfile()
            if Keychain.set(newValue, for: "stt.\(sttProvider.rawValue)") {
                p.apiKey = ""
            } else {
                p.apiKey = newValue
            }
            sttProfiles[sttProvider.rawValue] = p
        }
    }

    func sttKey(for target: STTProvider) -> String {
        let inline = sttProfiles[target.rawValue]?.apiKey ?? ""
        if !inline.isEmpty { return inline }
        return Keychain.string(for: "stt.\(target.rawValue)") ?? ""
    }

    // MARK: - Live Two-Way Conversation profile proxies (explicit per-section values)

    var liveBaseURL: String {
        get {
            let stored = liveProfile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return stored.isEmpty ? TTSProvider.realtime.defaultBaseURL : liveProfile.baseURL
        }
        set { liveProfile.baseURL = newValue }
    }

    var liveModel: String {
        get { liveProfile.model }
        set { liveProfile.model = newValue }
    }

    var liveVoice: String {
        get { liveProfile.voice }
        set { liveProfile.voice = newValue }
    }

    var liveAPIKey: String {
        get {
            if !liveProfile.apiKey.isEmpty { return liveProfile.apiKey }
            return Keychain.string(for: "live.apiKey") ?? ""
        }
        set {
            if Keychain.set(newValue, for: "live.apiKey") {
                liveProfile.apiKey = ""
            } else {
                liveProfile.apiKey = newValue
            }
        }
    }

    var braveSearchAPIKey: String {
        get {
            if let stored = Keychain.string(for: "brave.apiKey"), !stored.isEmpty { return stored }
            if let envKey = ProcessInfo.processInfo.environment["BRAVE_API_KEY"], !envKey.isEmpty { return envKey }
            return ""
        }
        set {
            _ = Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "brave.apiKey")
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
            let legacyKey = d.string(forKey: "apiKey") ?? ""
            let legacyModel = d.string(forKey: "model") ?? env["BESPOKE_MODEL"] ?? ""
            let legacyCustomURL = d.string(forKey: "customBaseURL") ?? env["BESPOKE_BASE_URL"] ?? ""
            let legacyOllama = d.string(forKey: "ollamaHost") ?? env["OLLAMA_HOST"] ?? "http://localhost:11434/v1"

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

        // Migrate old Ollama host URL lacking /v1
        if var ollama = loadedProfiles[LLMProvider.ollama.rawValue],
           !ollama.baseURL.isEmpty,
           !ollama.baseURL.hasSuffix("/v1"),
           !ollama.baseURL.contains("/v1/") {
            ollama.baseURL = ModelDiscovery.normalizeOpenAIBase(ollama.baseURL, provider: .ollama)
            loadedProfiles[LLMProvider.ollama.rawValue] = ollama
        }

        let style = ResponseStyle(rawValue: d.string(forKey: "responseStyle") ?? "") ?? .brief
        let bridgeMode = ToolBridgeMode(rawValue: d.string(forKey: "toolBridgeMode") ?? "") ?? .auto
        let ttsAcc = TTSAccent(rawValue: d.string(forKey: "ttsAccent") ?? "") ?? .auto

        let (ttsProv, ttsMigratedURL) = TTSProvider.fromPersisted(d.string(forKey: "ttsProvider"))
        var loadedTTSProfiles: [String: ProviderProfile] = [:]
        if let data = d.data(forKey: "ttsProfiles"),
           let decoded = try? JSONDecoder().decode([String: ProviderProfile].self, from: data) {
            loadedTTSProfiles = decoded
        } else {
            let oldBase = d.string(forKey: "ttsBaseURL") ?? ""
            loadedTTSProfiles[ttsProv.rawValue] = ProviderProfile(
                model: d.string(forKey: "ttsModel") ?? "",
                baseURL: oldBase.isEmpty ? (ttsMigratedURL ?? "") : oldBase,
                voice: d.string(forKey: "ttsVoice") ?? ""
            )
        }
        let legacyTTSKey = d.string(forKey: "ttsAPIKey") ?? Keychain.string(for: "tts") ?? ""
        if !legacyTTSKey.isEmpty, (Keychain.string(for: "tts.\(ttsProv.rawValue)") ?? "").isEmpty {
            if Keychain.set(legacyTTSKey, for: "tts.\(ttsProv.rawValue)") {
                Keychain.set("", for: "tts")
            } else {
                loadedTTSProfiles[ttsProv.rawValue, default: ProviderProfile()].apiKey = legacyTTSKey
            }
        }

        let (sttProv, sttMigratedURL) = STTProvider.fromPersisted(d.string(forKey: "sttProvider"))
        var loadedSTTProfiles: [String: ProviderProfile] = [:]
        if let data = d.data(forKey: "sttProfiles"),
           let decoded = try? JSONDecoder().decode([String: ProviderProfile].self, from: data) {
            loadedSTTProfiles = decoded
        } else {
            let oldBase = d.string(forKey: "sttBaseURL") ?? ""
            loadedSTTProfiles[sttProv.rawValue] = ProviderProfile(
                model: d.string(forKey: "sttModel") ?? "",
                baseURL: oldBase.isEmpty ? (sttMigratedURL ?? "") : oldBase
            )
        }
        let legacySTTKey = d.string(forKey: "sttAPIKey") ?? Keychain.string(for: "stt") ?? ""
        if !legacySTTKey.isEmpty, (Keychain.string(for: "stt.\(sttProv.rawValue)") ?? "").isEmpty {
            if Keychain.set(legacySTTKey, for: "stt.\(sttProv.rawValue)") {
                Keychain.set("", for: "stt")
            } else {
                loadedSTTProfiles[sttProv.rawValue, default: ProviderProfile()].apiKey = legacySTTKey
            }
        }

        for (key, profile) in loadedProfiles where !profile.apiKey.isEmpty {
            if Keychain.set(profile.apiKey, for: "llm.\(key)") {
                loadedProfiles[key]?.apiKey = ""
            }
        }
        d.removeObject(forKey: "apiKey")
        d.removeObject(forKey: "ttsAPIKey")
        d.removeObject(forKey: "sttAPIKey")
        if let sanitized = try? JSONEncoder().encode(loadedProfiles) {
            d.set(sanitized, forKey: "providerProfiles")
        }
        var loadedLiveProfile = ProviderProfile()
        if let data = d.data(forKey: "liveProfile"),
           let decoded = try? JSONDecoder().decode(ProviderProfile.self, from: data) {
            loadedLiveProfile = decoded
        }
        if !loadedLiveProfile.apiKey.isEmpty, Keychain.set(loadedLiveProfile.apiKey, for: "live.apiKey") {
            loadedLiveProfile.apiKey = ""
        }
        func decodeShortcut(_ key: String, default fallback: HotkeyShortcut) -> HotkeyShortcut {
            guard let data = d.data(forKey: key),
                  let decoded = try? JSONDecoder().decode(HotkeyShortcut.self, from: data) else {
                return fallback
            }
            return decoded
        }
        let triggerMode = DictationTriggerMode(rawValue: d.string(forKey: "dictationTriggerMode") ?? "") ?? .toggle
        var loadedCommands: [CustomSlashCommand] = []
        if let data = d.data(forKey: "customSlashCommands"),
           let decoded = try? JSONDecoder().decode([CustomSlashCommand].self, from: data) {
            loadedCommands = decoded
        }
        if !d.bool(forKey: "seededDefaultCommands") {
            for def in CustomSlashCommand.defaults where !loadedCommands.contains(where: { $0.normalizedCommand == def.normalizedCommand }) {
                loadedCommands.append(def)
            }
            d.set(true, forKey: "seededDefaultCommands")
        }
        let ovStyle = OverlayStyle(rawValue: d.string(forKey: "overlayStyle") ?? "") ?? .glass



        return CompanionConfig(
            provider: defaultProvider,
            profiles: loadedProfiles,
            wowRoot: AddonInstaller.preferredRoot(defaults: d),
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
            ttsProfiles: loadedTTSProfiles,
            ttsAutoSpeak: d.object(forKey: "ttsAutoSpeak") != nil ? d.bool(forKey: "ttsAutoSpeak") : false,
            ttsConversational: d.object(forKey: "ttsConversational") != nil ? d.bool(forKey: "ttsConversational") : true,
            ttsStyle: d.string(forKey: "ttsStyle") ?? "",
            ttsPitchCents: d.object(forKey: "ttsPitchCents") != nil ? d.double(forKey: "ttsPitchCents") : 0.0,
            ttsSpeed: d.object(forKey: "ttsSpeed") != nil ? d.double(forKey: "ttsSpeed") : 1.0,
            ttsAccent: ttsAcc,
            sttProvider: sttProv,
            sttProfiles: loadedSTTProfiles,
            sttAutoSend: d.object(forKey: "sttAutoSend") != nil ? d.bool(forKey: "sttAutoSend") : false,
            sttLanguage: d.string(forKey: "sttLanguage") ?? "en-US",
            sttCleanup: d.object(forKey: "sttCleanup") != nil ? d.bool(forKey: "sttCleanup") : true,
            liveProfile: loadedLiveProfile,
            dictationTriggerMode: triggerMode,
            dictationShortcut: decodeShortcut("dictationShortcut", default: .defaultDictation),
            liveCallShortcut: decodeShortcut("liveCallShortcut", default: .defaultLiveCall),
            overlayShortcut: decodeShortcut("overlayShortcut", default: .defaultOverlay),
            lockShortcut: decodeShortcut("lockShortcut", default: .defaultLock),
            customCommands: loadedCommands,
            overlayStyle: ovStyle,
            micDeviceUID: d.string(forKey: "micDeviceUID") ?? "",
            micChannel: d.object(forKey: "micChannel") != nil ? d.integer(forKey: "micChannel") : 0,
            liveEchoGuard: d.object(forKey: "liveEchoGuard") != nil ? d.bool(forKey: "liveEchoGuard") : true,
            embeddingModel: d.string(forKey: "embeddingModel") ?? ""
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(embeddingModel, forKey: "embeddingModel")
        if let data = try? JSONEncoder().encode(customCommands) {
            d.set(data, forKey: "customSlashCommands")
        }
        d.set(provider.rawValue, forKey: "provider")
        var sanitized = profiles
        for (key, profile) in sanitized where !profile.apiKey.isEmpty {
            if Keychain.set(profile.apiKey, for: "llm.\(key)") {
                sanitized[key]?.apiKey = ""
            }
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            d.set(data, forKey: "providerProfiles")
        }
        d.set(wowRoot.path, forKey: "wowRootPath")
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
        var sanitizedTTS = ttsProfiles
        for (key, profile) in sanitizedTTS where !profile.apiKey.isEmpty {
            if Keychain.set(profile.apiKey, for: "tts.\(key)") {
                sanitizedTTS[key]?.apiKey = ""
            }
        }
        if let data = try? JSONEncoder().encode(sanitizedTTS) {
            d.set(data, forKey: "ttsProfiles")
        }
        d.set(ttsAutoSpeak, forKey: "ttsAutoSpeak")
        d.set(ttsConversational, forKey: "ttsConversational")
        d.set(ttsStyle, forKey: "ttsStyle")
        d.set(ttsPitchCents, forKey: "ttsPitchCents")
        d.set(ttsSpeed, forKey: "ttsSpeed")
        d.set(ttsAccent.rawValue, forKey: "ttsAccent")

        d.set(sttProvider.rawValue, forKey: "sttProvider")
        var sanitizedSTT = sttProfiles
        for (key, profile) in sanitizedSTT where !profile.apiKey.isEmpty {
            if Keychain.set(profile.apiKey, for: "stt.\(key)") {
                sanitizedSTT[key]?.apiKey = ""
            }
        }
        if let data = try? JSONEncoder().encode(sanitizedSTT) {
            d.set(data, forKey: "sttProfiles")
        }
        d.set(sttAutoSend, forKey: "sttAutoSend")
        d.set(sttLanguage, forKey: "sttLanguage")
        d.set(sttCleanup, forKey: "sttCleanup")
        var sanitizedLive = liveProfile
        if !sanitizedLive.apiKey.isEmpty, Keychain.set(sanitizedLive.apiKey, for: "live.apiKey") {
            sanitizedLive.apiKey = ""
        }
        if let data = try? JSONEncoder().encode(sanitizedLive) {
            d.set(data, forKey: "liveProfile")
        }
        d.set(dictationTriggerMode.rawValue, forKey: "dictationTriggerMode")
        if let data = try? JSONEncoder().encode(dictationShortcut) { d.set(data, forKey: "dictationShortcut") }
        if let data = try? JSONEncoder().encode(liveCallShortcut) { d.set(data, forKey: "liveCallShortcut") }
        if let data = try? JSONEncoder().encode(overlayShortcut) { d.set(data, forKey: "overlayShortcut") }
        if let data = try? JSONEncoder().encode(lockShortcut) { d.set(data, forKey: "lockShortcut") }
        d.set(overlayStyle.rawValue, forKey: "overlayStyle")
        d.set(micDeviceUID, forKey: "micDeviceUID")
        d.set(micChannel, forKey: "micChannel")
        d.set(liveEchoGuard, forKey: "liveEchoGuard")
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

    static func systemPrompt(for config: CompanionConfig, character: CharacterProfile? = nil, isWoWRunning: Bool = false) -> String {
        let wowStateLine = isWoWRunning
            ? "\nWorld of Warcraft status: Online (the player is currently in-game)."
            : "\nWorld of Warcraft status: OFFLINE (the game client is currently closed; the character snapshot below is from their last saved session, NOT live in-game telemetry — if asked where they are right now, note that WoW is offline and cite their last saved location)."
        var charLine = ""
        if let c = character, !c.name.isEmpty, c.name != "Adventurer" {
            var details = [c.name]
            if c.level > 0 { details.append("Level \(c.level)") }
            if !c.faction.isEmpty { details.append(c.faction) }
            if !c.race.isEmpty { details.append(c.race) }
            if !c.className.isEmpty && c.level > 0 { details.append(c.className) }
            if !c.zone.isEmpty { details.append("last seen in \(c.zone)") }
            charLine = "\nPlayer character: \(details.joined(separator: " "))."
            if let q = c.quests, !q.isEmpty {
                charLine += "\nSaved active quests: \(q)."
            }
        }
        let custom = config.customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = custom.isEmpty ? defaultBasePrompt(for: config) : custom
        let memory = MemoryFiles.curatedBlock(character: character)
        return "\(base)\(wowStateLine)\(charLine)\(memory)\n\nFormatting: \(config.responseStyle.instruction)"
    }

    private static func resolvedModel(for config: CompanionConfig) throws -> String {
        let trimmed = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LLMError.invalidResponse("No chat model set for \(config.provider.label). Open AI settings to fetch or enter a model ID.")
        }
        return trimmed
    }

    static func ask(messages: [LLMMessage], config: CompanionConfig, character: CharacterProfile? = nil, isWoWRunning: Bool = false) async throws -> (provider: String, answer: String) {
        var nonStreamConfig = config
        nonStreamConfig.useStreaming = false
        return try await askStream(messages: messages, config: nonStreamConfig, character: character, isWoWRunning: isWoWRunning) { _ in }
    }

    static func reviewMemory(_ input: MemoryReviewInput, config: CompanionConfig) async throws -> [MemoryProposal] {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Chromie_Chromie.bundle")
        let resources = Bundle.main.bundleURL.pathExtension == "app"
            ? packaged.flatMap(Bundle.init(url:))
            : Bundle.module
        guard let url = resources?.url(forResource: "memory-review", withExtension: "md"),
              let instructions = try? String(contentsOf: url, encoding: .utf8),
              !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MemoryError.invalid("The bundled memory review prompt is missing or empty.")
        }
        var request = config
        request.useStreaming = false
        let message = LLMMessage(role: "user", content: String(decoding: try JSONEncoder().encode(input), as: UTF8.self))
        let response = try await askStream(messages: [message], config: request, systemOverride: instructions) { _ in }
        var text = response.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...].dropLast(3))
        }
        guard let decoded = try? JSONDecoder().decode(MemoryProposal.Response.self, from: Data(text.utf8)) else {
            throw MemoryError.invalid("The model did not return a valid memory review.")
        }
        let sources = Set(input.turns.map(\.id))
        var userDraft = input.user
        var memoryDraft = input.memory
        var valid: [MemoryProposal] = []
        for proposal in decoded.proposals.prefix(5) {
            guard sources.contains(proposal.source) else { continue }
            switch proposal.target {
            case .user:
                guard let next = try? proposal.revised(userDraft) else { continue }
                userDraft = next
            case .memory:
                guard let next = try? proposal.revised(memoryDraft) else { continue }
                memoryDraft = next
            }
            valid.append(proposal)
        }
        return valid
    }

    static func rewriteForSpeech(question: String, answer: String, config: CompanionConfig) async throws -> String {
        let name = config.companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let persona = name.isEmpty ? "Chromie" : name
        let style = config.ttsStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let styleLine = style.isEmpty ? "" : "\nVocal tone & style: \(style)."
        let instructions = """
        You are \(persona), speaking directly to the player over voice.\(styleLine)
        Rewrite the written guide reply below into 2–4 natural, conversational spoken sentences.
        Rules:
        - Lead with the direct action or core answer first.
        - Keep exact quest, NPC, zone, spell, and item names.
        - Drop Markdown, bullet lists, tables, parenthetical coordinates like (69, 86), URLs, and filler.
        - Speak naturally as \(persona) without meta commentary, quotes, or stage directions.
        """
        var reqConfig = config
        reqConfig.useStreaming = false
        let prompt = "Player asked: \(question)\n\nWritten reply:\n\(answer)"
        let result = try await askStream(
            messages: [LLMMessage(role: "user", content: prompt)],
            config: reqConfig,
            systemOverride: instructions
        ) { _ in }
        return result.answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func askStream(
        messages: [LLMMessage],
        config: CompanionConfig,
        character: CharacterProfile? = nil,
        integrations: [any LocalIntegration] = [],
        isWoWRunning: Bool = false,
        systemOverride: String? = nil,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> (provider: String, answer: String) {
        let model = try resolvedModel(for: config)
        let sys = systemOverride ?? systemPrompt(for: config, character: character, isWoWRunning: isWoWRunning)

        if config.provider.isAnthropic {
            guard !config.apiKey.isEmpty else { throw LLMError.missingAPIKey("Anthropic") }
            if config.useStreaming {
                let text = try await streamAnthropic(messages: messages, system: sys, apiKey: config.apiKey, model: model, onChunk: onChunk)
                return (model, text)
            } else {
                let text = try await callAnthropic(messages: messages, system: sys, apiKey: config.apiKey, model: model)
                await onChunk(text)
                return (model, text)
            }
        }

        if config.provider.requiresAPIKey && config.apiKey.isEmpty {
            throw LLMError.missingAPIKey(config.provider.label)
        }
        let baseURL = config.effectiveBaseURL
        guard !baseURL.isEmpty else {
            throw LLMError.invalidURL("Enter a Base URL in AI settings")
        }
        let localTools = systemOverride == nil ? integrations.filter { $0.isEnabled }.flatMap { $0.toolSchemas() } : []
        let remoteExecutor = (systemOverride == nil && config.provider == .custom)
            ? ToolExecutorFactory.executor(for: config.toolBridgeMode)
            : DisabledToolExecutor()
        let executor = CompositeToolExecutor(integrations: integrations, config: config, remote: remoteExecutor)
        let streaming = systemOverride == nil && config.useStreaming
        let text = try await runOpenAIToolLoop(
            messages: messages,
            system: sys,
            baseURL: baseURL,
            apiKey: config.apiKey,
            model: model,
            streaming: streaming,
            tools: localTools,
            toolExecutor: executor,
            onChunk: onChunk
        )
        if !streaming { await onChunk(text) }
        let tag = config.provider == .custom ? "custom:\(model)" : (config.provider == .ollama ? "ollama:\(model)" : model)
        return (tag, text)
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
        guard let url = URL(string: endpointString), let scheme = url.scheme, !scheme.isEmpty, url.host != nil else {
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

            var pendingScreenshotB64: String?
            for (idx, tc) in toolCalls.enumerated() {
                let callID = (tc["id"] as? String) ?? "call_\(idx)"
                let rawOutput = idx < toolOutputs.count ? toolOutputs[idx] : "Tool executed."
                if rawOutput.hasPrefix("__CHROMIE_SCREENSHOT__:") {
                    pendingScreenshotB64 = String(rawOutput.dropFirst("__CHROMIE_SCREENSHOT__:".count))
                    rawMessages.append([
                        "role": "tool",
                        "tool_call_id": callID,
                        "content": "Screenshot captured and attached in the following user message."
                    ])
                } else {
                    rawMessages.append([
                        "role": "tool",
                        "tool_call_id": callID,
                        "content": rawOutput
                    ])
                }
            }
            if let b64 = pendingScreenshotB64 {
                rawMessages.append([
                    "role": "user",
                    "content": [
                        ["type": "text", "text": "Here is the current screenshot you captured."],
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                    ]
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
        if !content.isEmpty {
            await onChunk(content)
            return content
        }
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
            throw LLMError.httpError(status, await readErrorSnippet(from: bytes))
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
        if !trimmedReasoning.isEmpty {
            await onChunk(trimmedReasoning)
            return (trimmedReasoning, [])
        }
        throw LLMError.invalidResponse("Model returned an empty response")
    }

    private static func readErrorSnippet(from bytes: URLSession.AsyncBytes, maxBytes: Int = 16_384) async -> String {
        var errData = Data()
        errData.reserveCapacity(min(maxBytes, 1024))
        do {
            for try await b in bytes {
                errData.append(b)
                if errData.count >= maxBytes { break }
            }
        } catch {}
        let text = String(data: errData, encoding: .utf8) ?? "Unknown error"
        return String(text.prefix(300))
    }
    private static func callAnthropic(messages: [LLMMessage], system: String, apiKey: String, model: String) async throws -> String {
        let formatted = anthropicMessageArray(messages: messages)
        let json = try await postJSON(
            url: URL(string: "https://api.anthropic.com/v1/messages")!,
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
            body: ["model": model, "max_tokens": 2500, "system": system, "messages": formatted]
        )
        guard let content = json["content"] as? [[String: Any]] else {
            throw LLMError.invalidResponse("Unexpected Anthropic payload")
        }
        let text = content.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw LLMError.invalidResponse("Anthropic returned an empty response")
        }
        return text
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
            throw LLMError.httpError(status, await readErrorSnippet(from: bytes))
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
            if let type = json["type"] as? String, type == "error",
               let err = json["error"] as? [String: Any],
               let msg = err["message"] as? String {
                throw LLMError.invalidResponse(msg)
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

}
