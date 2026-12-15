import AVFoundation
import Foundation

enum LiveCallState: Equatable {
    case idle
    case connecting
    case listening
    case speaking
    case runningTool(String)
    case error(String)

    var isActive: Bool {
        switch self {
        case .connecting, .listening, .speaking, .runningTool:
            return true
        case .idle, .error:
            return false
        }
    }

    var statusLabel: String {
        switch self {
        case .idle: return ""
        case .connecting: return "Connecting Live…"
        case .listening: return "Live • Listening"
        case .speaking: return "Live • Speaking"
        case .runningTool(let name): return "Live • Running \(name)…"
        case .error(let msg): return msg
        }
    }
}

/// Real-time bidirectional voice session supporting both:
/// 1) Direct Google Gemini Live (`BidiGenerateContent`, 16 kHz in / 24 kHz out)
/// 2) OpenAI-compatible Realtime endpoints (`/realtime?model=...`, 24 kHz in / 24 kHz out)
/// Uses one AVAudioEngine for mic + speaker so macOS Voice Processing AEC applies.
@MainActor
final class LiveVoiceSession: ObservableObject {
    @Published private(set) var state: LiveCallState = .idle
    @Published var isMuted: Bool = false

    var onUserTranscript: ((String, Bool) -> Void)?
    var onModelTranscript: ((String) -> Void)?
    var onTurnComplete: (() -> Void)?
    var onError: ((String) -> Void)?
    var onScreenshotCaptured: ((String) -> Void)?

    private var ws: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var audioEngine: AVAudioEngine?
    private let playback = PCMStreamPlayer()
    private var sendQueue: [Data] = []
    private var isSendingAudio = false
    private var isBidiGemini = true
    private var integrations: [any LocalIntegration] = []
    private var hasUserTranscriptDelta = false
    private var speakerEchoSuppressUntil: Date = .distantPast
    private var activeConfig: CompanionConfig?
    private var bargeInRingBuffer: [Data] = []
    private var bargeInVoicedCount = 0
    private var bargeInQuietCount = 0
    private var isDucked = false
    private var isModelTurnActive = false

    func start(
        config: CompanionConfig,
        character: CharacterProfile,
        integrations: [any LocalIntegration],
        isWoWRunning: Bool = false,
        sessionContext: String = ""
    ) async {
        stop()
        self.integrations = integrations
        self.activeConfig = config
        self.state = .connecting

        let granted = await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .audio) { cont.resume(returning: $0) }
        }
        guard granted else {
            fail("Microphone access denied (System Settings → Privacy & Security → Microphone).")
            return
        }

        let model = config.liveModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            fail("No Live model set. Open Settings → Voice → Live Conversation to pick or enter a model.")
            return
        }

        let baseRaw = config.liveBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseRaw.isEmpty else {
            fail("No Live WebSocket URL set. Open Settings → Voice → Live Conversation.")
            return
        }

        let apiKey = config.liveAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let bidi = baseRaw.contains("generativelanguage.googleapis.com") || baseRaw.contains("BidiGenerateContent")
        self.isBidiGemini = bidi

        if bidi && apiKey.isEmpty {
            fail("No API key set in Settings → Voice → Live Conversation.")
            return
        }

        let wsURL: URL
        do {
            if bidi {
                guard var components = URLComponents(string: baseRaw) else {
                    throw LLMError.invalidURL(baseRaw)
                }
                switch components.scheme?.lowercased() {
                case "https": components.scheme = "wss"
                case "http": components.scheme = "ws"
                case "wss", "ws": break
                default: throw LLMError.invalidURL(baseRaw)
                }
                guard let url = components.url, url.host != nil else {
                    throw LLMError.invalidURL(baseRaw)
                }
                wsURL = url
            } else {
                wsURL = try Self.buildRealtimeWebSocketURL(base: baseRaw, model: model)
            }
        } catch {
            fail(error.localizedDescription)
            return
        }

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 30
        if !apiKey.isEmpty {
            if bidi {
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            } else {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        }
        if !bidi {
            request.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
        }

        let socket = URLSession.shared.webSocketTask(with: request)
        self.ws = socket
        socket.resume()

        do {
            let instruction = Self.liveSystemInstruction(
                config: config,
                character: character,
                isWoWRunning: isWoWRunning,
                sessionContext: sessionContext
            )
            let voice = config.liveVoice.trimmingCharacters(in: .whitespacesAndNewlines)
            if bidi {
                try await sendGeminiSetup(
                    socket: socket,
                    model: model,
                    voice: voice,
                    localeCode: config.ttsAccent.localeCode,
                    instruction: instruction,
                    echoGuard: config.liveEchoGuard,
                    integrations: integrations
                )
            } else {
                try await sendOpenAIRealtimeSetup(
                    socket: socket,
                    voice: voice,
                    instruction: instruction,
                    integrations: integrations
                )
                // OpenAI Realtime doesn't guarantee setupComplete before audio; start mic after session.update
                try startAudioEngine(socket: socket, inputSampleRate: 24000)
                state = .listening
            }
            startReceiveLoop(socket: socket)
        } catch {
            fail("Live connection failed: \(Self.describeWebSocketError(error, socket: socket))")
        }
    }

    func stop() {
        receiveTask?.cancel()
        receiveTask = nil
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        sendQueue.removeAll()
        isSendingAudio = false
        stopAudioEngine()
        isModelTurnActive = false
        state = .idle
    }

    func toggleMute() {
        isMuted.toggle()
        if isMuted, let ws {
            if isBidiGemini {
                Task { try? await sendJSON(ws, ["realtimeInput": ["audioStreamEnd": true]]) }
            } else {
                Task { try? await sendJSON(ws, ["type": "input_audio_buffer.commit"]) }
            }
        }
    }

    func interruptSpeech() {
        flushPlayback()
        speakerEchoSuppressUntil = .distantPast
        isModelTurnActive = false
        bargeInVoicedCount = 0
        bargeInQuietCount = 0
        isDucked = false
        playback.setVolume(1.0)
        if state.isActive {
            state = .listening
        }
    }

    func sendText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let ws else { return }
        if isBidiGemini {
            let payload: [String: Any] = [
                "clientContent": [
                    "turns": [["role": "user", "parts": [["text": trimmed]]]],
                    "turnComplete": true,
                ]
            ]
            Task { try? await sendJSON(ws, payload) }
        } else {
            Task {
                try? await sendJSON(ws, [
                    "type": "conversation.item.create",
                    "item": [
                        "type": "message",
                        "role": "user",
                        "content": [["type": "input_text", "text": trimmed]],
                    ],
                ])
                try? await sendJSON(ws, [
                    "type": "response.create",
                    "response": ["output_modalities": ["audio"]],
                ])
            }
        }
    }
    func sendImage(base64JPEG: String) {
        guard !base64JPEG.isEmpty, let ws else { return }
        if isBidiGemini {
            let payload: [String: Any] = [
                "realtimeInput": [
                    "video": [
                        "data": base64JPEG,
                        "mimeType": "image/jpeg",
                    ]
                ]
            ]
            Task { try? await sendJSON(ws, payload) }
        } else {
            Task {
                try? await sendJSON(ws, [
                    "type": "conversation.item.create",
                    "item": [
                        "type": "message",
                        "role": "user",
                        "content": [[
                            "type": "input_image",
                            "image_url": "data:image/jpeg;base64,\(base64JPEG)",
                        ]],
                    ],
                ])
            }
        }
    }

    // MARK: - Setup & Wire Protocols

    private static func buildRealtimeWebSocketURL(base: String, model: String) throws -> URL {
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasPrefix("https://") {
            s = "wss://" + s.dropFirst("https://".count)
        } else if s.hasPrefix("http://") {
            s = "ws://" + s.dropFirst("http://".count)
        } else if !s.hasPrefix("wss://") && !s.hasPrefix("ws://") {
            s = "wss://" + s
        }
        if !s.contains("/realtime") {
            let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
            s += "/realtime?model=\(encoded)"
        } else if !s.contains("model=") {
            let sep = s.contains("?") ? "&" : "?"
            let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
            s += "\(sep)model=\(encoded)"
        }
        guard let url = URL(string: s), url.host != nil else {
            throw LLMError.invalidURL(s)
        }
        return url
    }

    private static func liveSystemInstruction(
        config: CompanionConfig,
        character: CharacterProfile,
        isWoWRunning: Bool,
        sessionContext: String
    ) -> String {
        let style = config.ttsStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let styleLine = style.isEmpty ? "" : "\nVocal delivery (obey strictly): \(style)."
        let accentLine = config.ttsAccent.localeCode.isEmpty
            ? ""
            : "\nAccent & dialect (strict): Speak with an authentic \(config.ttsAccent.label) (\(config.ttsAccent.localeCode)) accent, pronunciation, and natural British/regional phrasing — never slip into an American accent."
        let spokenLang = config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage
        let personaName = config.companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dragonCue = (personaName.isEmpty || personaName.lowercased() == "chromie")
            ? "\n- Embody Chronormu of the Bronze Dragonflight: an ancient bronze dragon wearing a mortal guise. Speak with resonant, unhurried draconic poise — watchful over the timelines, warmly amused by mortal hurry, weaving light temporal/draconic phrasing naturally without bloated monologue."
            : ""
        let ctxBlock = sessionContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\n\nRecent conversation in this chat:\n\(sessionContext)"
        return """
        \(LLMClient.systemPrompt(for: config, character: character, isWoWRunning: isWoWRunning))

        Live Voice Mode:\(styleLine)\(accentLine)
        - You are in a real-time, two-way spoken conversation with the player.\(dragonCue)
        - Always listen, speak, and transcribe strictly in English (\(spokenLang), Latin alphabet only — never output Cyrillic or non-English script words); ignore faint background noise, breathing, or silence.
        - Finish every sentence cleanly in 2–4 concise spoken sentences; avoid raw Markdown, tables, or unpronounceable symbols.
        - When asked about WoW Forever quests, NPCs, items, or memory, call your function tools first instead of guessing.\(ctxBlock)
        """
    }

    private func sendGeminiSetup(
        socket: URLSessionWebSocketTask,
        model: String,
        voice: String,
        localeCode: String,
        instruction: String,
        echoGuard: Bool,
        integrations: [any LocalIntegration]
    ) async throws {
        var speechConfig: [String: Any] = [:]
        if !voice.isEmpty {
            speechConfig["voiceConfig"] = ["prebuiltVoiceConfig": ["voiceName": voice]]
        }
        if !localeCode.isEmpty {
            speechConfig["languageCode"] = localeCode
        }
        var generationConfig: [String: Any] = [
            "responseModalities": ["AUDIO"],
            "maxOutputTokens": 1024,
        ]
        if !speechConfig.isEmpty {
            generationConfig["speechConfig"] = speechConfig
        }
        let cleanModel = model.hasPrefix("gemini/") ? String(model.dropFirst("gemini/".count)) : model
        var setup: [String: Any] = [
            "model": cleanModel.hasPrefix("models/") ? cleanModel : "models/\(cleanModel)",
            "generationConfig": generationConfig,
            "realtimeInputConfig": [
                "automaticActivityDetection": [
                    "startOfSpeechSensitivity": "START_SENSITIVITY_LOW",
                    "endOfSpeechSensitivity": "END_SENSITIVITY_LOW",
                    "prefixPaddingMs": 180,
                    "silenceDurationMs": 900,
                ],
                "activityHandling": echoGuard ? "NO_INTERRUPTION" : "START_OF_ACTIVITY_INTERRUPTS",
            ],
            "systemInstruction": ["parts": [["text": instruction]]],
            "inputAudioTranscription": [:],
            "outputAudioTranscription": [:],
        ]
        let declarations = Self.geminiFunctionDeclarations(from: integrations)
        if !declarations.isEmpty {
            setup["tools"] = [["functionDeclarations": declarations]]
        }
        try await sendJSON(socket, ["setup": setup])
    }
    private func sendOpenAIRealtimeSetup(
        socket: URLSessionWebSocketTask,
        voice: String,
        instruction: String,
        integrations: [any LocalIntegration]
    ) async throws {
        var audioOutput: [String: Any] = [:]
        if !voice.isEmpty {
            audioOutput["voice"] = voice
        }
        let langShort = (activeConfig?.sttLanguage ?? "en-US").split(separator: "-").first.map(String.init) ?? "en"
        let audioInput: [String: Any] = [
            "transcription": [
                "model": "gpt-4o-mini-transcribe",
                "language": langShort,
            ],
            "turn_detection": [
                "type": "server_vad",
                "silence_duration_ms": 600,
            ],
        ]
        var session: [String: Any] = [
            "type": "realtime",
            "output_modalities": ["audio"],
            "instructions": instruction,
            "audio": [
                "input": audioInput,
                "output": audioOutput,
            ],
        ]
        if !voice.isEmpty {
            session["voice"] = voice
        }
        let openAITools = Self.openAIFunctionTools(from: integrations)
        if !openAITools.isEmpty {
            session["tools"] = openAITools
        }
        try await sendJSON(socket, [
            "type": "session.update",
            "session": session,
        ])
    }

    private static func geminiFunctionDeclarations(from integrations: [any LocalIntegration]) -> [[String: Any]] {
        integrations
            .filter { $0.isEnabled }
            .flatMap { $0.toolSchemas() }
            .compactMap { schema -> [String: Any]? in
                guard let fn = schema["function"] as? [String: Any],
                      let name = fn["name"] as? String else { return nil }
                var out: [String: Any] = ["name": name]
                if let desc = fn["description"] as? String { out["description"] = desc }
                if let params = fn["parameters"] as? [String: Any] { out["parameters"] = params }
                return out
            }
    }

    private static func openAIFunctionTools(from integrations: [any LocalIntegration]) -> [[String: Any]] {
        integrations
            .filter { $0.isEnabled }
            .flatMap { $0.toolSchemas() }
            .compactMap { schema -> [String: Any]? in
                guard let fn = schema["function"] as? [String: Any],
                      let name = fn["name"] as? String else { return nil }
                var out: [String: Any] = ["type": "function", "name": name]
                if let desc = fn["description"] as? String { out["description"] = desc }
                if let params = fn["parameters"] as? [String: Any] { out["parameters"] = params }
                return out
            }
    }

    private func startReceiveLoop(socket: URLSessionWebSocketTask) {
        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                while !Task.isCancelled && self.ws === socket {
                    let message = try await socket.receive()
                    let rawData: Data
                    switch message {
                    case .string(let s): rawData = Data(s.utf8)
                    case .data(let d): rawData = d
                    @unknown default: continue
                    }
                    guard let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else { continue }
                    if self.isBidiGemini {
                        await self.handleGeminiEvent(json, socket: socket)
                    } else {
                        await self.handleOpenAIRealtimeEvent(json, socket: socket)
                    }
                }
            } catch {
                if self.ws === socket && self.state.isActive {
                    self.fail("Live ended: \(Self.describeWebSocketError(error, socket: socket))")
                }
            }
        }
    }

    private func handleGeminiEvent(_ event: [String: Any], socket: URLSessionWebSocketTask) async {
        Self.logEvent(type: event.keys.sorted().joined(separator: ","), event: event)
        if event["setupComplete"] != nil {
            do {
                try startAudioEngine(socket: socket, inputSampleRate: 16000)
                state = .listening
            } catch {
                fail("Audio setup failed: \(error.localizedDescription)")
            }
            return
        }
        if let toolCall = event["toolCall"] as? [String: Any],
           let calls = toolCall["functionCalls"] as? [[String: Any]] {
            isModelTurnActive = true
            await handleGeminiToolCalls(calls, socket: socket)
            return
        }

        guard let sc = event["serverContent"] as? [String: Any] else { return }

        if (sc["interrupted"] as? Bool) == true {
            isModelTurnActive = false
            if !(activeConfig?.liveEchoGuard == true && (playback.pendingCount > 0 || Date() < speakerEchoSuppressUntil)) {
                flushPlayback()
                state = .listening
            }
        }

        if let inputTx = sc["inputTranscription"] as? [String: Any],
           let text = inputTx["text"] as? String, !text.isEmpty {
            onUserTranscript?(text, false)
        }

        if let outputTx = sc["outputTranscription"] as? [String: Any],
           let text = outputTx["text"] as? String, !text.isEmpty {
            isModelTurnActive = true
            onModelTranscript?(text)
        }

        if let mt = sc["modelTurn"] as? [String: Any],
           let parts = mt["parts"] as? [[String: Any]] {
            isModelTurnActive = true
            for part in parts {
                if let inline = part["inlineData"] as? [String: Any],
                   let b64 = inline["data"] as? String,
                   let pcm = Data(base64Encoded: b64), !pcm.isEmpty {
                    enqueuePCM16(pcm)
                }
            }
        }

        if (sc["generationComplete"] as? Bool) == true {
            isModelTurnActive = false
        }

        if (sc["turnComplete"] as? Bool) == true {
            isModelTurnActive = false
            onTurnComplete?()
        }
    }
    private func handleOpenAIRealtimeEvent(_ event: [String: Any], socket: URLSessionWebSocketTask) async {
        let type = event["type"] as? String ?? ""
        Self.logEvent(type: type, event: event)
        switch type {
        case "error":
            let msg = ((event["error"] as? [String: Any])?["message"] as? String) ?? "Realtime gateway error"
            fail(msg)
        case "input_audio_buffer.speech_started":
            if activeConfig?.liveEchoGuard == true && (playback.pendingCount > 0 || Date() < speakerEchoSuppressUntil) {
                return
            }
            hasUserTranscriptDelta = false
            flushPlayback()
            state = .listening
        case "conversation.item.input_audio_transcription.completed", "input_audio_transcription.completed":
            if let transcript = event["transcript"] as? String, !transcript.isEmpty {
                onUserTranscript?(transcript, hasUserTranscriptDelta)
            }
            hasUserTranscriptDelta = false
        case "conversation.item.input_audio_transcription.delta", "input_audio_transcription.delta":
            if let delta = event["delta"] as? String, !delta.isEmpty {
                onUserTranscript?(delta, false)
                hasUserTranscriptDelta = true
            }
        case "response.audio.delta", "response.output_audio.delta":
            if let delta = event["delta"] as? String,
               let pcm = Data(base64Encoded: delta), !pcm.isEmpty {
                enqueuePCM16(pcm)
            }
        case "response.audio_transcript.delta", "response.output_audio_transcript.delta", "response.text.delta", "response.output_text.delta":
            if let delta = event["delta"] as? String, !delta.isEmpty {
                onModelTranscript?(delta)
            }
        case "response.done":
            onTurnComplete?()
        default:
            break
        }
    }

    private func handleGeminiToolCalls(_ calls: [[String: Any]], socket: URLSessionWebSocketTask) async {
        guard let config = activeConfig else { return }
        var responses: [[String: Any]] = []
        for call in calls {
            let name = (call["name"] as? String) ?? ""
            let id = (call["id"] as? String) ?? UUID().uuidString
            state = .runningTool(name)
            let argsObj = call["args"] ?? [:]
            let argsData = (try? JSONSerialization.data(withJSONObject: argsObj)) ?? Data("{}".utf8)
            let argsJSON = String(data: argsData, encoding: .utf8) ?? "{}"
            let output: String
            if name == "wow_capture_screenshot" {
                if let cap = await ScreenCapture.captureWoWOrDisplay() {
                    sendImage(base64JPEG: cap.jpegBase64)
                    onScreenshotCaptured?(cap.jpegBase64)
                    output = "Screenshot captured and streamed. Describe or answer based on what you see."
                } else {
                    output = "Failed to capture screenshot (check Screen Recording permission)."
                }
            } else {
                output = await executeLocalTool(name: name, argsJSON: argsJSON, config: config)
            }
            responses.append([
                "name": name,
                "id": id,
                "response": ["result": output],
            ])
        }
        state = playback.pendingCount > 0 ? .speaking : .listening
        try? await sendJSON(socket, ["toolResponse": ["functionResponses": responses]])
    }

    private func handleOpenAIToolCall(name: String, callID: String, argsJSON: String, socket: URLSessionWebSocketTask) async {
        guard let config = activeConfig, !name.isEmpty else { return }
        state = .runningTool(name)
        let output: String
        if name == "wow_capture_screenshot" {
            output = "Live screenshot frames require Bifrost Native or Gemini Live. Switch WebSocket URL to Bifrost Native in Settings → Voice → Live Conversation."
        } else {
            output = await executeLocalTool(name: name, argsJSON: argsJSON, config: config)
        }
        state = playback.pendingCount > 0 ? .speaking : .listening
        try? await sendJSON(socket, [
            "type": "conversation.item.create",
            "item": [
                "type": "function_call_output",
                "call_id": callID,
                "output": output,
            ],
        ])
        try? await sendJSON(socket, [
            "type": "response.create",
            "response": ["output_modalities": ["audio"]],
        ])
    }
    private func executeLocalTool(name: String, argsJSON: String, config: CompanionConfig) async -> String {
        if let handler = integrations.first(where: { $0.canHandle(toolName: name) }) {
            return await handler.execute(toolName: name, argumentsJSON: argsJSON, config: config)
        }
        return "Tool \(name) is not available locally."
    }

    // MARK: - Bidirectional Audio Engine (16/24 kHz in + 24 kHz out)
    private func startAudioEngine(socket: URLSessionWebSocketTask, inputSampleRate: Double) throws {
        stopAudioEngine()
        try playback.prepare(
            sampleRate: 24000,
            pitchCents: activeConfig?.ttsPitchCents ?? 0,
            speed: activeConfig?.ttsSpeed ?? 1.0
        ) {}
        playback.onDrain = { [weak self] in
            guard let self else { return }
            self.speakerEchoSuppressUntil = Date().addingTimeInterval(0.45)
            if case .speaking = self.state {
                self.state = .listening
            }
        }

        let engine = AVAudioEngine()
        guard let micTargetFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: inputSampleRate, channels: 1, interleaved: true) else {
            throw LLMError.invalidResponse("Could not initialize mic audio format")
        }

        AudioInputHelper.applyInputDevice(uid: activeConfig?.micDeviceUID ?? "", to: engine)
        let input = engine.inputNode
        var inFmt = input.outputFormat(forBus: 0)
        if inFmt.sampleRate <= 0 || inFmt.channelCount == 0 {
            inFmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1) ?? inFmt
        }
        guard let monoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFmt.sampleRate, channels: 1, interleaved: false) else {
            throw LLMError.invalidResponse("Could not initialize mono input format")
        }
        let converter = AVAudioConverter(from: monoFmt, to: micTargetFmt)
        let bidiMode = self.isBidiGemini
        let preferredChannel = activeConfig?.micChannel ?? 0
        let echoGuard = activeConfig?.liveEchoGuard ?? true

        input.installTap(onBus: 0, bufferSize: 1024, format: inFmt) { [weak self] buffer, _ in
            guard let converter,
                  let mono = AudioInputHelper.extractMonoFloat32(from: buffer, preferredChannel: preferredChannel),
                  let pcm = Self.convertToPCM16(mono, using: converter, targetFormat: micTargetFmt) else { return }
            let rms = Self.computeRMS(mono)
            Task { @MainActor [weak self] in
                guard let self, self.ws === socket, !self.isMuted else { return }
                let speaking = self.isModelTurnActive || self.playback.pendingCount > 0 || Date() < self.speakerEchoSuppressUntil
                if speaking {
                    self.bargeInRingBuffer.append(pcm)
                    if self.bargeInRingBuffer.count > 28 {
                        self.bargeInRingBuffer.removeFirst(self.bargeInRingBuffer.count - 28)
                    }
                    guard !echoGuard else { return }
                    if rms > 0.025 {
                        self.bargeInVoicedCount += 1
                        self.bargeInQuietCount = 0
                    } else {
                        self.bargeInQuietCount += 1
                    }
                    if self.bargeInVoicedCount >= 2 && !self.isDucked {
                        self.isDucked = true
                        self.playback.setVolume(0.20)
                    }
                    if self.bargeInVoicedCount >= 10 {
                        let buffered = self.bargeInRingBuffer
                        self.bargeInRingBuffer.removeAll()
                        self.interruptSpeech()
                        for chunk in buffered {
                            self.enqueueOutboundAudio(chunk, socket: socket, bidiGemini: bidiMode, sampleRate: Int(inputSampleRate))
                        }
                    } else if self.bargeInQuietCount >= 12 {
                        self.bargeInVoicedCount = 0
                        self.bargeInQuietCount = 0
                        if self.isDucked {
                            self.isDucked = false
                            self.playback.setVolume(1.0)
                        }
                    }
                    return
                }
                if !self.bargeInRingBuffer.isEmpty || self.isDucked {
                    self.bargeInRingBuffer.removeAll()
                    self.bargeInVoicedCount = 0
                    self.bargeInQuietCount = 0
                    self.isDucked = false
                    self.playback.setVolume(1.0)
                }
                self.enqueueOutboundAudio(pcm, socket: socket, bidiGemini: bidiMode, sampleRate: Int(inputSampleRate))
            }
        }
        engine.prepare()
        try engine.start()
        self.audioEngine = engine
    }

    private func stopAudioEngine() {
        playback.onDrain = nil
        playback.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
    }

    private func flushPlayback() {
        playback.flush()
    }

    private func enqueuePCM16(_ pcmData: Data) {
        guard !pcmData.isEmpty else { return }
        speakerEchoSuppressUntil = Date().addingTimeInterval(0.45)
        state = .speaking
        playback.enqueuePCM16(pcmData)
    }


    private nonisolated static func computeRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        let n = Int(buffer.frameLength)
        guard n > 0, let ch = buffer.floatChannelData?[0] else { return 0 }
        var sum: Float = 0
        for i in 0..<n {
            let s = ch[i]
            sum += s * s
        }
        return sqrt(sum / Float(n))
    }
    private nonisolated static func convertToPCM16(
        _ buffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> Data? {
        let ratio = targetFormat.sampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, out.frameLength > 0,
              let ptr = out.int16ChannelData?[0] else { return nil }
        return Data(bytes: ptr, count: Int(out.frameLength) * 2)
    }

    private func enqueueOutboundAudio(_ data: Data, socket: URLSessionWebSocketTask, bidiGemini: Bool, sampleRate: Int) {
        sendQueue.append(data)
        if sendQueue.count > 8 {
            sendQueue.removeFirst(sendQueue.count - 8)
        }
        guard !isSendingAudio else { return }
        isSendingAudio = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSendingAudio = false }
            while !self.sendQueue.isEmpty, self.ws === socket {
                let chunk = self.sendQueue.removeFirst()
                let b64 = chunk.base64EncodedString()
                let payload: [String: Any]
                if bidiGemini {
                    payload = [
                        "realtimeInput": [
                            "audio": [
                                "data": b64,
                                "mimeType": "audio/pcm;rate=\(sampleRate)",
                            ]
                        ]
                    ]
                } else {
                    payload = [
                        "type": "input_audio_buffer.append",
                        "audio": b64,
                    ]
                }
                try? await self.sendJSON(socket, payload)
            }
        }
    }

    private func sendJSON(_ socket: URLSessionWebSocketTask, _ dict: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: dict)
        let text = String(data: data, encoding: .utf8) ?? "{}"
        try await socket.send(.string(text))
    }

    private func fail(_ message: String) {
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        receiveTask?.cancel()
        receiveTask = nil
        stopAudioEngine()
        state = .error(message)
        onError?(message)
    }

    static func describeWebSocketError(_ error: Error, socket: URLSessionWebSocketTask) -> String {
        if let http = socket.response as? HTTPURLResponse, http.statusCode != 101 {
            return "HTTP \(http.statusCode) (\(HTTPURLResponse.localizedString(forStatusCode: http.statusCode)))"
        }
        return error.localizedDescription
    }

    static func testConnection(config: CompanionConfig) async throws -> String {
        let model = config.liveModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LLMError.invalidResponse("No Live model set. Enter or fetch a model first.")
        }
        let baseRaw = config.liveBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseRaw.isEmpty else {
            throw LLMError.invalidURL("No Live WebSocket URL set.")
        }
        let apiKey = config.liveAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let bidi = baseRaw.contains("generativelanguage.googleapis.com") || baseRaw.contains("BidiGenerateContent")
        if bidi && apiKey.isEmpty {
            throw LLMError.missingAPIKey("Live Conversation")
        }
        let wsURL: URL
        if bidi {
            let raw = baseRaw.hasPrefix("ws") ? baseRaw : TTSProvider.realtime.defaultBaseURL
            guard let url = URL(string: raw) else { throw LLMError.invalidURL(raw) }
            wsURL = url
        } else {
            wsURL = try buildRealtimeWebSocketURL(base: baseRaw, model: model)
        }

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 10
        if !apiKey.isEmpty {
            if bidi {
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            } else {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        }
        if !bidi {
            request.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
        }

        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        let voice = config.liveVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        let setupPayload: [String: Any]
        if bidi {
            let cleanModel = model.hasPrefix("gemini/") ? String(model.dropFirst("gemini/".count)) : model
            var speechConfig: [String: Any] = [:]
            if !voice.isEmpty { speechConfig["voiceConfig"] = ["prebuiltVoiceConfig": ["voiceName": voice]] }
            if !config.ttsAccent.localeCode.isEmpty { speechConfig["languageCode"] = config.ttsAccent.localeCode }
            var gen: [String: Any] = ["responseModalities": ["AUDIO"]]
            if !speechConfig.isEmpty { gen["speechConfig"] = speechConfig }
            setupPayload = [
                "setup": [
                    "model": cleanModel.hasPrefix("models/") ? cleanModel : "models/\(cleanModel)",
                    "generationConfig": gen,
                ]
            ]
        } else {
            var audioOut: [String: Any] = [:]
            if !voice.isEmpty { audioOut["voice"] = voice }
            setupPayload = [
                "type": "session.update",
                "session": [
                    "type": "realtime",
                    "output_modalities": ["audio"],
                    "audio": ["output": audioOut],
                ],
            ]
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: setupPayload)
            let text = String(data: data, encoding: .utf8) ?? "{}"
            try await socket.send(.string(text))
            for _ in 0..<4 {
                let msg = try await socket.receive()
                let rawData: Data
                switch msg {
                case .string(let s): rawData = Data(s.utf8)
                case .data(let d): rawData = d
                @unknown default: continue
                }
                guard let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else { continue }
                if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                    throw LLMError.invalidResponse(msg)
                }
                if bidi && json["setupComplete"] != nil {
                    return model
                }
                let type = json["type"] as? String ?? ""
                if !bidi && (type == "session.created" || type == "session.updated") {
                    return model
                }
            }
            return model
        } catch {
            if let llmErr = error as? LLMError { throw llmErr }
            throw LLMError.invalidResponse(describeWebSocketError(error, socket: socket))
        }
    }

    private static func logEvent(type: String, event: [String: Any]) {
        if type == "response.output_audio.delta" || type == "response.audio.delta" { return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Chromie", isDirectory: true)
        guard let dir else { return }
        let logURL = dir.appendingPathComponent("live.log")
        var extra = ""
        if let d = event["delta"] as? String { extra = " delta=\(d.prefix(80))" }
        else if let t = event["transcript"] as? String { extra = " transcript=\(t.prefix(80))" }
        else if let err = event["error"] as? [String: Any] { extra = " err=\(err["message"] ?? "")" }
        else if let sc = event["serverContent"] as? [String: Any] {
            var flags: [String] = []
            if (sc["interrupted"] as? Bool) == true { flags.append("interrupted") }
            if (sc["generationComplete"] as? Bool) == true { flags.append("genDone") }
            if (sc["turnComplete"] as? Bool) == true { flags.append("turnDone") }
            if let ot = sc["outputTranscription"] as? [String: Any], let t = ot["text"] as? String { flags.append("out=\"\(t.prefix(40))\"") }
            if let it = sc["inputTranscription"] as? [String: Any], let t = it["text"] as? String { flags.append("in=\"\(t.prefix(40))\"") }
            if !flags.isEmpty { extra = " sc=[" + flags.joined(separator: " ") + "]" }
        }
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] type=\(type)\(extra)\n"
        guard let bytes = line.data(using: .utf8) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let fh = try? FileHandle(forWritingTo: logURL) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: bytes)
            try? fh.close()
        } else {
            try? bytes.write(to: logURL)
        }
    }
}