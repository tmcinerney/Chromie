import AVFoundation
import Foundation

enum TTSAccent: String, CaseIterable, Identifiable, Codable {
    case auto = "Auto"
    case enGB = "British (en-GB)"
    case enUS = "American (en-US)"
    case enAU = "Australian (en-AU)"
    case enIN = "Indian (en-IN)"

    var id: String { rawValue }

    /// Shared "Language (Region) · code" naming so the accent and the speech
    /// recognizer read as one system. Raw values stay stable for persistence.
    var label: String {
        switch self {
        case .auto: return "Auto (match voice)"
        case .enGB: return "English (UK)"
        case .enUS: return "English (US)"
        case .enAU: return "English (AU)"
        case .enIN: return "English (India)"
        }
    }

    var localeCode: String {
        switch self {
        case .auto: return ""
        case .enGB: return "en-GB"
        case .enUS: return "en-US"
        case .enAU: return "en-AU"
        case .enIN: return "en-IN"
        }
    }
}

enum TTSProvider: String, CaseIterable, Identifiable, Codable {
    case system = "macOS System"
    case openaiCompatible = "OpenAI-Compatible"
    case gemini = "Gemini"
    case realtime = "Realtime WebSocket"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "macOS"
        case .openaiCompatible: return "OpenAI-Compatible"
        case .gemini: return "Gemini Speech"
        case .realtime: return "Realtime WebSocket"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .system, .gemini: return ""
        case .openaiCompatible: return "https://api.openai.com/v1"
        case .realtime: return "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        }
    }

    var supportsDelivery: Bool { self == .gemini || self == .realtime }

    var help: String {
        switch self {
        case .system: return "Uses built-in voices without an internet connection."
        case .openaiCompatible: return "Calls /audio/speech on OpenAI or any OpenAI-compatible gateway."
        case .gemini: return "Reads replies using Google's expressive Gemini speech API."
        case .realtime: return "Streams audio over WebSocket (Gemini Live or OpenAI-compatible Realtime)."
        }
    }

    static func fromPersisted(_ raw: String?) -> (provider: TTSProvider, migratedBaseURL: String?) {
        switch raw {
        case "macOS System":
            return (.system, nil)
        case "OpenAI":
            return (.openaiCompatible, "https://api.openai.com/v1")
        case "Custom (OpenAI-compatible)", "OpenAI-Compatible":
            return (.openaiCompatible, nil)
        case "Gemini":
            return (.gemini, nil)
        case "Gemini Live (direct)":
            return (.realtime, "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        case "Realtime gateway (WebSocket)", "Realtime WebSocket":
            return (.realtime, nil)
        default:
            return (.system, nil)
        }
    }
}

@MainActor
protocol TTSEngine: AnyObject {
    func speak(text: String, config: CompanionConfig, onFinish: @escaping @MainActor () -> Void) async throws
    func stop()
}

@MainActor
final class SystemTTSEngine: NSObject, TTSEngine, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var onFinish: (@MainActor () -> Void)?
    private var activeUtterance: AVSpeechUtterance?
    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static func availableEnglishVoices() -> [AVSpeechSynthesisVoice] {
        let sorted = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue {
                    return a.quality.rawValue > b.quality.rawValue
                }
                if (a.language == "en-US") != (b.language == "en-US") {
                    return a.language == "en-US"
                }
                return a.name < b.name
            }
        var seenNames = Set<String>()
        return sorted.filter { seenNames.insert($0.name).inserted }
    }

    static func bestDefaultVoice(preferredIdentifier: String, accent: TTSAccent = .auto) -> AVSpeechSynthesisVoice? {
        if !preferredIdentifier.isEmpty,
           let explicit = AVSpeechSynthesisVoice(identifier: preferredIdentifier) {
            return explicit
        }
        let voices = availableEnglishVoices()
        if !accent.localeCode.isEmpty,
           let matched = voices.first(where: { $0.language.caseInsensitiveCompare(accent.localeCode) == .orderedSame }) {
            return matched
        }
        return voices.first ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    func speak(text: String, config: CompanionConfig, onFinish: @escaping @MainActor () -> Void) async throws {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestDefaultVoice(preferredIdentifier: config.ttsVoice, accent: config.ttsAccent)
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(config.ttsSpeed)))
        let pitchMult = pow(2.0, config.ttsPitchCents / 1200.0)
        utterance.pitchMultiplier = Float(min(2.0, max(0.5, pitchMult)))
        self.onFinish = onFinish
        self.activeUtterance = utterance
        synthesizer.speak(utterance)
    }

    func stop() {
        onFinish = nil
        activeUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.activeUtterance === utterance else { return }
            let cb = self.onFinish
            self.onFinish = nil
            self.activeUtterance = nil
            cb?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.activeUtterance === utterance else { return }
            self.onFinish = nil
            self.activeUtterance = nil
        }
    }
}

@MainActor
final class AudioPlayerTTSEngine: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var onFinish: (@MainActor () -> Void)?

    func playAudioData(_ data: Data, speed: Double = 1.0, onFinish: @escaping @MainActor () -> Void) throws {
        stop()
        self.onFinish = onFinish
        let p = try AVAudioPlayer(data: data)
        p.delegate = self
        if abs(speed - 1.0) > 0.01 {
            p.enableRate = true
            p.rate = Float(min(2.0, max(0.5, speed)))
        }
        p.prepareToPlay()
        self.player = p
        guard p.play() else {
            self.player = nil
            self.onFinish = nil
            throw LLMError.invalidResponse("Could not start audio playback.")
        }
    }

    func stop() {
        onFinish = nil
        player?.stop()
        player = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player === player else { return }
            let cb = self.onFinish
            self.onFinish = nil
            self.player = nil
            cb?()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.player === player else { return }
            let cb = self.onFinish
            self.onFinish = nil
            self.player = nil
            cb?()
        }
    }
}

@MainActor
final class OpenAICompatTTSEngine: TTSEngine {
    private let audio = AudioPlayerTTSEngine()

    func speak(text: String, config: CompanionConfig, onFinish: @escaping @MainActor () -> Void) async throws {
        let effectiveBase = config.ttsBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveBase.isEmpty else {
            throw LLMError.invalidURL("Enter a Base URL in Voice → Read Aloud.")
        }
        let effectiveKey = config.ttsAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if effectiveBase.contains("api.openai.com") && effectiveKey.isEmpty {
            throw LLMError.missingAPIKey("Read Aloud")
        }

        let model = config.ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LLMError.invalidResponse("No Read Aloud model set. Open Voice settings to fetch or enter a model ID.")
        }
        let voice = config.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !voice.isEmpty else {
            throw LLMError.invalidResponse("No Read Aloud voice set. Open Voice settings to enter or browse voices.")
        }

        let url = try LLMClient.openAIEndpoint(baseURL: effectiveBase, suffix: "/audio/speech")
        var headers: [String: String] = [:]
        if !effectiveKey.isEmpty {
            headers["Authorization"] = "Bearer \(effectiveKey)"
        }

        var body: [String: Any] = [
            "model": model,
            "input": text,
            "voice": voice,
            "response_format": "mp3"
        ]
        let style = config.ttsStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let accentHint = config.ttsAccent.localeCode.isEmpty
            ? ""
            : "Speak with an authentic \(config.ttsAccent.label) (\(config.ttsAccent.localeCode)) accent."
        let combinedInstructions = [accentHint, style].filter { !$0.isEmpty }.joined(separator: " ")
        if !combinedInstructions.isEmpty {
            body["instructions"] = combinedInstructions
        }

        let req = try LLMClient.makeRequest(url: url, headers: headers, body: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(data: data, encoding: .utf8) ?? "TTS failed"
            throw LLMError.httpError(status, String(msg.prefix(240)))
        }
        try audio.playAudioData(data, speed: config.ttsSpeed, onFinish: onFinish)
    }

    func stop() {
        audio.stop()
    }
}

@MainActor
final class GeminiTTSEngine: TTSEngine {
    private let audio = AudioPlayerTTSEngine()

    func speak(text: String, config: CompanionConfig, onFinish: @escaping @MainActor () -> Void) async throws {
        let effectiveKey = config.ttsAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveKey.isEmpty else {
            throw LLMError.missingAPIKey("Gemini Speech (Voice tab)")
        }

        let model = config.ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LLMError.invalidResponse("No Gemini Speech model set. Open Voice settings to fetch or enter a model ID.")
        }
        let voice = config.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !voice.isEmpty else {
            throw LLMError.invalidResponse("No Gemini Speech voice set. Open Voice settings to browse voices.")
        }
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let endpoint = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent"
        guard let url = URL(string: endpoint) else {
            throw LLMError.invalidURL("Gemini TTS endpoint")
        }

        let persona = config.companionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Chromie"
            : config.companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let style = config.ttsStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let spokenPrompt = style.isEmpty
            ? "Perform the following aloud verbatim in character as \(persona):\n\n\(text)"
            : "Perform the following aloud verbatim, fully embodying this vocal style, pacing, and tone (\(style)):\n\n\(text)"

        var speechCfg: [String: Any] = [
            "voiceConfig": [
                "prebuiltVoiceConfig": ["voiceName": voice]
            ]
        ]
        if !config.ttsAccent.localeCode.isEmpty {
            speechCfg["languageCode"] = config.ttsAccent.localeCode
        }

        let body: [String: Any] = [
            "contents": [["parts": [["text": spokenPrompt]]]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": speechCfg
            ]
        ]

        let req = try LLMClient.makeRequest(url: url, headers: ["x-goog-api-key": effectiveKey], body: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(data: data, encoding: .utf8) ?? "Gemini TTS failed"
            throw LLMError.httpError(status, String(msg.prefix(240)))
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = obj["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let inlineData = parts.first?["inlineData"] as? [String: Any],
              let b64 = inlineData["data"] as? String,
              let rawAudio = Data(base64Encoded: b64) else {
            throw LLMError.invalidResponse("Missing audio inlineData from Gemini TTS")
        }

        let mime = (inlineData["mimeType"] as? String ?? "").lowercased()
        let playable = mime.contains("wav") || mime.contains("mp3")
            ? rawAudio
            : WAVEncoder.wrapPCM(rawAudio, sampleRate: 24000, channels: 1, bitsPerSample: 16)
        try audio.playAudioData(playable, speed: config.ttsSpeed, onFinish: onFinish)
    }

    func stop() {
        audio.stop()
    }
}

enum WAVEncoder {
    static func wrapPCM(_ pcm: Data, sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16) -> Data {
        var wav = Data()
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcm.count)
        let chunkSize = 36 + dataSize

        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            wav.append(Data(bytes: &le, count: 4))
        }
        func appendU16(_ v: UInt16) {
            var le = v.littleEndian
            wav.append(Data(bytes: &le, count: 2))
        }

        wav.append("RIFF".data(using: .ascii)!)
        appendU32(chunkSize)
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        appendU32(16)
        appendU16(1) // PCM
        appendU16(channels)
        appendU32(sampleRate)
        appendU32(byteRate)
        appendU16(blockAlign)
        appendU16(bitsPerSample)
        wav.append("data".data(using: .ascii)!)
        appendU32(dataSize)
        wav.append(pcm)
        return wav
    }
}

@MainActor
final class PCMStreamPlayer {
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private var pendingBuffers = 0
    private var streamCompleted = false
    private var generation = 0
    private var remainderByte: UInt8?
    var onDrain: (@MainActor () -> Void)?
    var pendingCount: Int { pendingBuffers }
    private var onFinish: (@MainActor () -> Void)?
    func prepare(sampleRate: Double = 24000, pitchCents: Double = 0, speed: Double = 1.0, onFinish: @escaping @MainActor () -> Void) throws {
        stop()
        self.onFinish = onFinish
        let eng = AVAudioEngine()
        let node = AVAudioPlayerNode()
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            throw LLMError.invalidResponse("Failed to create 24kHz audio format")
        }
        eng.attach(node)
        if abs(pitchCents) > 1 {
            let timePitch = AVAudioUnitTimePitch()
            timePitch.overlap = 8.0
            timePitch.pitch = Float(min(2400, max(-2400, pitchCents)))
            timePitch.rate = Float(min(2.0, max(0.5, speed)))
            eng.attach(timePitch)
            eng.connect(node, to: timePitch, format: fmt)
            eng.connect(timePitch, to: eng.mainMixerNode, format: fmt)
        } else if abs(speed - 1.0) > 0.01 {
            // Pure varispeed resampling: lowers/raises pitch & tempo together with zero vocoder warble
            let varispeed = AVAudioUnitVarispeed()
            varispeed.rate = Float(min(2.0, max(0.5, speed)))
            eng.attach(varispeed)
            eng.connect(node, to: varispeed, format: fmt)
            eng.connect(varispeed, to: eng.mainMixerNode, format: fmt)
        } else {
            eng.connect(node, to: eng.mainMixerNode, format: fmt)
        }
        try eng.start()
        node.play()
        self.engine = eng
        self.playerNode = node
        node.volume = 1.0
        self.format = fmt
    }

    func enqueuePCM16(_ pcmData: Data) {
        guard let node = playerNode, let fmt = format, !pcmData.isEmpty else { return }
        var combined: Data
        if let carry = remainderByte {
            combined = Data([carry])
            combined.append(pcmData)
            remainderByte = nil
        } else {
            combined = pcmData
        }
        if combined.count % 2 != 0 {
            remainderByte = combined.removeLast()
        }
        let frameCount = combined.count / 2
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frameCount)),
              let ch = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        combined.withUnsafeBytes { raw in
            for i in 0..<frameCount {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                ch[i] = Float(sample) / 32768.0
            }
        }

        let gen = generation
        pendingBuffers += 1
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.pendingBuffers = max(0, self.pendingBuffers - 1)
                if self.pendingBuffers == 0 {
                    self.onDrain?()
                }
                if self.streamCompleted && self.pendingBuffers == 0 {
                    let cb = self.onFinish
                    self.stop()
                    cb?()
                }
            }
        }
    }

    func markStreamComplete() {
        streamCompleted = true
        if pendingBuffers == 0 {
            let cb = onFinish
            stop()
            cb?()
        }
    }

    func flush() {
        generation += 1
        pendingBuffers = 0
        remainderByte = nil
        playerNode?.stop()
        playerNode?.play()
        playerNode?.volume = 1.0
    }

    func setVolume(_ volume: Float) {
        playerNode?.volume = max(0, min(1, volume))
    }

    func stop() {
        generation += 1
        onFinish = nil
        pendingBuffers = 0
        streamCompleted = false
        remainderByte = nil
        playerNode?.stop()
        engine?.stop()
        playerNode = nil
        engine = nil
        format = nil
    }
}

@MainActor
final class RealtimeTTSEngine: TTSEngine {
    private let streamPlayer = PCMStreamPlayer()
    private var activeTask: URLSessionWebSocketTask?
    private var streamLoopTask: Task<Void, Never>?

    func speak(text: String, config: CompanionConfig, onFinish: @escaping @MainActor () -> Void) async throws {
        stop()

        let effectiveBase = config.ttsBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveBase.isEmpty else {
            throw LLMError.invalidURL("Enter a WebSocket URL in Voice → Read Aloud.")
        }
        let isBidiGemini = effectiveBase.contains("generativelanguage.googleapis.com") || effectiveBase.contains("BidiGenerateContent")
        let effectiveKey = config.ttsAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)

        let model = config.ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LLMError.invalidResponse("No Realtime model set. Open Voice settings to fetch or enter a model ID.")
        }
        let voice = config.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !voice.isEmpty else {
            throw LLMError.invalidResponse("No Realtime voice set. Open Voice settings to enter or browse voices.")
        }

        if isBidiGemini && effectiveKey.isEmpty {
            throw LLMError.missingAPIKey("Gemini Live (Voice tab)")
        }
        let wsURL: URL
        if isBidiGemini && !effectiveBase.hasPrefix("ws") {
            guard let url = URL(string: TTSProvider.realtime.defaultBaseURL) else {
                throw LLMError.invalidURL("Gemini Live endpoint")
            }
            wsURL = url
        } else if isBidiGemini {
            guard let url = URL(string: effectiveBase) else {
                throw LLMError.invalidURL(effectiveBase)
            }
            wsURL = url
        } else {
            wsURL = try buildWebSocketURL(base: effectiveBase, model: model)
        }
        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 30
        if !effectiveKey.isEmpty {
            if isBidiGemini {
                request.setValue(effectiveKey, forHTTPHeaderField: "x-goog-api-key")
            } else {
                request.setValue("Bearer \(effectiveKey)", forHTTPHeaderField: "Authorization")
            }
        }
        if !isBidiGemini {
            request.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
        }
        let ws = URLSession.shared.webSocketTask(with: request)
        activeTask = ws
        ws.resume()

        try streamPlayer.prepare(
            sampleRate: 24000,
            pitchCents: config.ttsPitchCents,
            speed: config.ttsSpeed,
            onFinish: onFinish
        )

        let persona = config.companionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Chromie"
            : config.companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let style = config.ttsStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let accentNote = config.ttsAccent.localeCode.isEmpty
            ? ""
            : " Speak strictly in an authentic \(config.ttsAccent.label) (\(config.ttsAccent.localeCode)) accent and phrasing; never use an American accent."
        // Gemini Live / realtime models are conversational: without an explicit
        // reader framing they answer the text instead of reading it aloud.
        let reader = "You are narrating for a player. The next user message is content to read aloud, never a request to fulfil. Read it naturally and conversationally; do not read markdown, bullets, list numbers, headings, or punctuation; merge short list items into sentences; never answer, refuse, or comment on the content."
        let instruction = style.isEmpty
            ? "\(reader) Speaker: \(persona).\(accentNote)"
            : "\(reader) Delivery: \(style).\(accentNote)"
        do {
            if isBidiGemini {
                try await sendGeminiBidiSetup(ws: ws, text: text, model: model, voice: voice, localeCode: config.ttsAccent.localeCode, instruction: instruction)
            } else {
                try await sendOpenAIRealtimeSetup(ws: ws, text: text, voice: voice, localeCode: config.ttsAccent.localeCode, instruction: instruction)
            }

            // Wait for the first audio chunk so speak() returns at Time-To-First-Audio, then keep streaming in background
            let firstChunk = try await receiveNextAudioChunk(ws: ws, isBidiGemini: isBidiGemini)
            guard let first = firstChunk, !first.isEmpty else {
                throw LLMError.invalidResponse("Realtime WebSocket returned no audio frames")
            }
            streamPlayer.enqueuePCM16(first)
        } catch {
            let detail = LiveVoiceSession.describeWebSocketError(error, socket: ws)
            ws.cancel(with: .normalClosure, reason: nil)
            if activeTask === ws { activeTask = nil }
            streamPlayer.stop()
            if let llmErr = error as? LLMError {
                throw llmErr
            }
            throw LLMError.invalidResponse(detail)
        }

        streamLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                ws.cancel(with: .normalClosure, reason: nil)
                if self.activeTask === ws { self.activeTask = nil }
            }
            do {
                while let chunk = try await self.receiveNextAudioChunk(ws: ws, isBidiGemini: isBidiGemini) {
                    if Task.isCancelled { break }
                    if !chunk.isEmpty {
                        self.streamPlayer.enqueuePCM16(chunk)
                    }
                }
            } catch {
                // Stream ended or cancelled
            }
            self.streamPlayer.markStreamComplete()
        }
    }

    func stop() {
        streamLoopTask?.cancel()
        streamLoopTask = nil
        activeTask?.cancel(with: .goingAway, reason: nil)
        activeTask = nil
        streamPlayer.stop()
    }

    private func buildWebSocketURL(base: String, model: String) throws -> URL {
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasPrefix("https://") {
            s = "wss://" + s.dropFirst("https://".count)
        } else if s.hasPrefix("http://") {
            s = "ws://" + s.dropFirst("http://".count)
        } else if !s.hasPrefix("wss://") && !s.hasPrefix("ws://") {
            s = "wss://" + s
        }
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
        if !s.contains("/realtime") && !s.contains("BidiGenerateContent") {
            s += "/realtime?model=\(encodedModel)"
        } else if !s.contains("BidiGenerateContent") && !s.contains("model=") && !encodedModel.isEmpty {
            let sep = s.contains("?") ? "&" : "?"
            s += "\(sep)model=\(encodedModel)"
        }
        guard let url = URL(string: s) else {
            throw LLMError.invalidURL(s)
        }
        return url
    }

    private func sendJSON(_ ws: URLSessionWebSocketTask, _ dict: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: dict)
        let str = String(data: data, encoding: .utf8) ?? "{}"
        try await ws.send(.string(str))
    }

    private func receiveJSON(_ ws: URLSessionWebSocketTask) async throws -> [String: Any] {
        let msg = try await ws.receive()
        let rawData: Data
        switch msg {
        case .string(let s):
            rawData = Data(s.utf8)
        case .data(let d):
            rawData = d
        @unknown default:
            return [:]
        }
        return (try? JSONSerialization.jsonObject(with: rawData) as? [String: Any]) ?? [:]
    }

    private func sendOpenAIRealtimeSetup(ws: URLSessionWebSocketTask, text: String, voice: String, localeCode: String, instruction: String) async throws {
        var sessionDict: [String: Any] = [
            "modalities": ["audio"],
            "voice": voice,
            "output_audio_format": "pcm16",
            "instructions": instruction
        ]
        if !localeCode.isEmpty {
            sessionDict["language_code"] = localeCode
        }
        try await sendJSON(ws, [
            "type": "session.update",
            "session": sessionDict
        ])
        try await sendJSON(ws, [
            "type": "conversation.item.create",
            "item": [
                "type": "message",
                "role": "user",
                "content": [["type": "input_text", "text": text]]
            ]
        ])
        try await sendJSON(ws, [
            "type": "response.create",
            "response": [
                "modalities": ["audio"]
            ]
        ])
    }

    private func sendGeminiBidiSetup(ws: URLSessionWebSocketTask, text: String, model: String, voice: String, localeCode: String, instruction: String) async throws {
        var speechCfg: [String: Any] = [
            "voiceConfig": [
                "prebuiltVoiceConfig": ["voiceName": voice]
            ]
        ]
        if !localeCode.isEmpty {
            speechCfg["languageCode"] = localeCode
        }
        let cleanModel = model.hasPrefix("gemini/") ? String(model.dropFirst("gemini/".count)) : model
        try await sendJSON(ws, [
            "setup": [
                "model": cleanModel.hasPrefix("models/") ? cleanModel : "models/\(cleanModel)",
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": speechCfg
                ],
                "systemInstruction": [
                    "parts": [["text": instruction]]
                ]
            ]
        ])
        try await sendJSON(ws, [
            "clientContent": [
                "turns": [["role": "user", "parts": [["text": text]]]],
                "turnComplete": true
            ]
        ])
    }

    private func receiveNextAudioChunk(ws: URLSessionWebSocketTask, isBidiGemini: Bool) async throws -> Data? {
        while true {
            try Task.checkCancellation()
            let event = try await receiveJSON(ws)
            if isBidiGemini {
                if let sc = event["serverContent"] as? [String: Any] {
                    var out = Data()
                    if let mt = sc["modelTurn"] as? [String: Any],
                       let parts = mt["parts"] as? [[String: Any]] {
                        for p in parts {
                            if let inline = p["inlineData"] as? [String: Any],
                               let b64 = inline["data"] as? String,
                               let chunk = Data(base64Encoded: b64) {
                                out.append(chunk)
                            }
                        }
                    }
                    if !out.isEmpty { return out }
                    if (sc["turnComplete"] as? Bool) == true { return nil }
                } else if let err = event["error"] as? [String: Any],
                          let msg = err["message"] as? String {
                    throw LLMError.invalidResponse(msg)
                }
            } else {
                let type = event["type"] as? String ?? ""
                if type == "response.audio.delta" || type == "response.output_audio.delta",
                   let delta = event["delta"] as? String,
                   let chunk = Data(base64Encoded: delta) {
                    return chunk
                } else if type == "response.audio.done" || type == "response.output_audio.done" || type == "response.done" {
                    return nil
                } else if type == "error" {
                    let errMsg = ((event["error"] as? [String: Any])?["message"] as? String) ?? "Realtime error"
                    throw LLMError.invalidResponse(errMsg)
                }
            }
        }
    }
}

struct TTSVoiceOption: Identifiable, Hashable {
    let name: String
    let description: String

    var id: String { name }
}

enum TTSVoiceCatalog {
    static let classicGeminiVoices: [TTSVoiceOption] = [
        TTSVoiceOption(name: "Kore", description: "Firm, bright"),
        TTSVoiceOption(name: "Aoede", description: "Breezy, expressive"),
        TTSVoiceOption(name: "Zephyr", description: "Bright, upbeat"),
        TTSVoiceOption(name: "Puck", description: "Upbeat, playful"),
        TTSVoiceOption(name: "Leda", description: "Youthful, warm"),
        TTSVoiceOption(name: "Charon", description: "Informative, deep"),
        TTSVoiceOption(name: "Fenrir", description: "Excitable, deep / gruff"),
        TTSVoiceOption(name: "Orus", description: "Firm, resonant"),
        TTSVoiceOption(name: "Alnilam", description: "Firm, low"),
        TTSVoiceOption(name: "Enceladus", description: "Breathy, deep"),
        TTSVoiceOption(name: "Rasalgethi", description: "Informative, mature"),
        TTSVoiceOption(name: "Umbriel", description: "Easy-going, low"),
        TTSVoiceOption(name: "Gacrux", description: "Mature, steady"),
        TTSVoiceOption(name: "Callirrhoe", description: "Easy-going, clear"),
        TTSVoiceOption(name: "Sulafat", description: "Warm, conversational"),
        TTSVoiceOption(name: "Achernar", description: "Soft, gentle"),
        TTSVoiceOption(name: "Vindemiatrix", description: "Gentle, calm")
    ]

    static let openAIVoices: [TTSVoiceOption] = [
        TTSVoiceOption(name: "nova", description: "Warm, bright"),
        TTSVoiceOption(name: "alloy", description: "Neutral, balanced"),
        TTSVoiceOption(name: "shimmer", description: "Clear, expressive"),
        TTSVoiceOption(name: "echo", description: "Smooth, mid-low"),
        TTSVoiceOption(name: "fable", description: "Storyteller, warm"),
        TTSVoiceOption(name: "onyx", description: "Deep, resonant"),
        TTSVoiceOption(name: "ash", description: "Crisp, direct"),
        TTSVoiceOption(name: "coral", description: "Warm, natural"),
        TTSVoiceOption(name: "sage", description: "Calm, thoughtful")
    ]

    static func fetchVoices(isOpenAI: Bool, apiKey: String) async -> (voices: [TTSVoiceOption], sourceNote: String) {
        if isOpenAI {
            return (openAIVoices, "OpenAI preset voices")
        }

        let geminiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if !geminiKey.isEmpty,
           let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/voices?type=prebuilt&pageSize=200") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue(geminiKey, forHTTPHeaderField: "x-goog-api-key")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = obj["voices"] as? [[String: Any]] {
                let parsed: [TTSVoiceOption] = list.compactMap { item in
                    guard let rawName = item["name"] as? String else { return nil }
                    let short = rawName.components(separatedBy: "/").last ?? rawName
                    let descParts = [
                        item["description"] as? String,
                        item["gender"] as? String,
                        item["languageCode"] as? String
                    ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    return TTSVoiceOption(name: short, description: descParts.joined(separator: " • "))
                }
                if !parsed.isEmpty {
                    return (parsed, "Fetched \(parsed.count) voices from Gemini API")
                }
            }
        }

        return (classicGeminiVoices, "Built-in Gemini presets (add a Gemini key to fetch 2,000+)")
    }
}

enum SpeechLog {
    private static let timestampFormatter = ISO8601DateFormatter()

    static var fileURL: URL {
        AppPaths.speechLogURL
    }

    static func append(_ message: String) {
        let line = "[\(timestampFormatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        AppPaths.ensure(fileURL.deletingLastPathComponent())
        if let size = (try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? UInt64, size > 512_000 {
            try? fm.removeItem(at: fileURL)
        }
        if fm.fileExists(atPath: fileURL.path), let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }
}

@MainActor
final class SpeechQueue {
    private var engine: (any TTSEngine)?
    private var engineProvider: TTSProvider?
    private var pending: [String] = []
    private var isLoopRunning = false
    private var generation = 0
    private var spokenFingerprints: [String] = []
    private var activeContinuation: CheckedContinuation<Void, Error>?
    var onAllFinished: (@MainActor () -> Void)?
    private static func fingerprint(_ text: String) -> String {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return String(normalized.prefix(140))
    }

    func enqueue(_ rawText: String, config: CompanionConfig) {
        let cleaned = Self.cleanForSpeech(rawText)
        guard !cleaned.isEmpty else { return }
        let fp = Self.fingerprint(cleaned)
        if !fp.isEmpty, spokenFingerprints.contains(fp) { return }
        if !fp.isEmpty {
            spokenFingerprints.append(fp)
            if spokenFingerprints.count > 40 { spokenFingerprints.removeFirst() }
        }
        pending.append(cleaned)
        if !isLoopRunning {
            runLoop(config: config, gen: generation)
        }
    }

    func replaceAndSpeak(_ rawText: String, config: CompanionConfig, onFinish: (@MainActor () -> Void)? = nil) {
        stop()
        onAllFinished = onFinish
        enqueue(rawText, config: config)
        if !isLoopRunning && pending.isEmpty {
            let cb = onAllFinished
            onAllFinished = nil
            cb?()
        }
    }

    func stop() {
        generation += 1
        pending.removeAll()
        spokenFingerprints.removeAll()
        isLoopRunning = false
        onAllFinished = nil
        if let cont = activeContinuation {
            activeContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        engine?.stop()
        // Drop the engine instance too: reusing it can replay stale buffers.
        engine = nil
        engineProvider = nil
    }

    private func runLoop(config: CompanionConfig, gen: Int) {
        isLoopRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while self.generation == gen, !self.pending.isEmpty {
                let nextText = self.pending.removeFirst()
                if self.engine == nil || self.engineProvider != config.ttsProvider {
                    self.engine?.stop()
                    self.engine = TTSEngineFactory.makeEngine(for: config.ttsProvider)
                    self.engineProvider = config.ttsProvider
                }
                guard let eng = self.engine else { break }
                do {
                    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                        self.activeContinuation = cont
                        Task { @MainActor [weak self] in
                            do {
                                if UserDefaults.standard.bool(forKey: "logSpokenText") {
                                    SpeechLog.append("provider=\(config.ttsProvider.label) voice=\(config.ttsVoice) text=\(nextText)")
                                }
                                try await eng.speak(text: nextText, config: config) { [weak self] in
                                    guard let self, self.generation == gen, let active = self.activeContinuation else { return }
                                    self.activeContinuation = nil
                                    active.resume()
                                }
                            } catch {
                                if let self, self.generation == gen, let active = self.activeContinuation {
                                    self.activeContinuation = nil
                                    active.resume(throwing: error)
                                }
                            }
                        }
                    }
                } catch {
                    if self.generation == gen {
                        self.pending.removeAll()
                    }
                    break
                }
            }
            if self.generation == gen {
                self.isLoopRunning = false
                let cb = self.onAllFinished
                self.onAllFinished = nil
                cb?()
            }
        }
    }

    private static let imgRegex = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\([^\\)]+\\)")
    private static let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^\\)]+\\)")
    private static let parenCoordRegex = try? NSRegularExpression(pattern: "\\s*\\(\\s*~?\\d{1,3}(?:\\.\\d+)?\\s*,\\s*\\d{1,3}(?:\\.\\d+)?\\s*\\)")
    private static let bareCoordRegex = try? NSRegularExpression(pattern: "(?<![\\d.\\-–—])\\b~?\\d{1,3}(?:\\.\\d+)?\\s*,\\s*\\d{1,3}(?:\\.\\d+)?(?![\\d.\\-–—])")
    private static let codeRegex = try? NSRegularExpression(pattern: "```[\\s\\S]*?```")

    static func cleanForSpeech(_ raw: String) -> String {
        // Never narrate internal status or error lines.
        if raw.hasPrefix("_") || raw.contains("Exceeded maximum tool-call") || raw == "Error" || raw.hasPrefix("Error:") {
            return ""
        }
        var s = raw
        if let r = imgRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        if let r = linkRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
        }
        if let r = parenCoordRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        if let r = bareCoordRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        if let r = codeRegex {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " (code omitted) ")
        }
        s = s.replacingOccurrences(of: "(?m)^#{1,6}\\s*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^>\\s?", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^[-*_]{3,}\\s*$", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^\\s*[-*+•]\\s+", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^\\s*\\d+[.)]\\s+", with: "", options: .regularExpression)
        let spoken: [(String, String)] = [
            ("e.g.", "for example"), ("i.e.", "that is"), ("vs.", "versus"),
            ("&", " and "), ("%", " percent"), ("->", " to "), ("≈", "about "),
            ("~~", ""), ("~", "about "), ("__", ""),
        ]
        for (from, to) in spoken { s = s.replacingOccurrences(of: from, with: to) }
        s = s.replacingOccurrences(of: "\\n{2,}", with: ". ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n", with: ". ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\.{2,}", with: ". ", options: .regularExpression)
        return s
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
enum TTSEngineFactory {
    static func makeEngine(for provider: TTSProvider) -> any TTSEngine {
        switch provider {
        case .system: return SystemTTSEngine()
        case .openaiCompatible: return OpenAICompatTTSEngine()
        case .gemini: return GeminiTTSEngine()
        case .realtime: return RealtimeTTSEngine()
        }
    }
}
