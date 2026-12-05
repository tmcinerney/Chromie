import AVFoundation
import CoreAudio
import FluidAudio
import Foundation
import Speech

enum STTProvider: String, CaseIterable, Identifiable {
    case apple = "Apple (on-device)"
    case gemini = "Google Gemini"
    case openai = "OpenAI"
    case parakeet = "Parakeet (local, FluidAudio)"
    case localWhisper = "Local Whisper (whisper.cpp)"
    case custom = "Custom (OpenAI-compatible)"

    var id: String { rawValue }

    var label: String { rawValue }

    var defaultModel: String {
        switch self {
        case .apple: return ""
        case .gemini: return "gemini-3.5-flash-lite"
        case .openai: return "whisper-1"
        case .parakeet: return ""
        case .localWhisper: return ""
        case .custom: return "whisper-1"
        }
    }

    var help: String {
        switch self {
        case .apple:
            return "Uses the macOS Speech framework. Free, offline (when the locale supports on-device recognition), no API key. Needs Microphone + Speech Recognition permission."
        case .gemini:
            return "Records a WAV clip and sends it to Gemini as inline audio. Reuses your Gemini API key (Voice tab override wins)."
        case .openai:
            return "Uploads the clip to /audio/transcriptions (Whisper-compatible). Reuses your OpenAI key."
        case .parakeet:
            return "NVIDIA Parakeet TDT via FluidAudio's CoreML models. Fast, offline, multilingual; downloads the model on first use, no API key."
        case .localWhisper:
            return "Runs your local whisper.cpp CLI against a ggml model of your choosing. Install the CLI with `brew install whisper-cpp`; no API key, offline."
        case .custom:
            return "Any OpenAI-compatible /audio/transcriptions endpoint (Bifrost, llama.cpp server, vLLM)."
        }
    }
}

struct SpeechLanguage: Identifiable, Hashable {
    let id: String
    let name: String
    var label: String { "\(name) · \(id)" }

    static let all: [SpeechLanguage] = [
        .init(id: "en-US", name: "English (US)"),
        .init(id: "en-GB", name: "English (UK)"),
        .init(id: "en-AU", name: "English (AU)"),
        .init(id: "en-IN", name: "English (India)"),
        .init(id: "es-ES", name: "Spanish (Spain)"),
        .init(id: "fr-FR", name: "French"),
        .init(id: "de-DE", name: "German"),
        .init(id: "it-IT", name: "Italian"),
        .init(id: "pt-BR", name: "Portuguese (Brazil)"),
        .init(id: "ja-JP", name: "Japanese"),
        .init(id: "ko-KR", name: "Korean"),
        .init(id: "zh-CN", name: "Chinese (Simplified)"),
    ]
}

/// Records a short WAV clip and transcribes it with the configured provider.
@MainActor
final class SpeechInput: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var status: String?

    var onTranscript: ((String) -> Void)?
    var onPartial: ((String) -> Void)?

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var latestPartial: String = ""
    private var recognizerRef: SFSpeechRecognizer?
    private var lastRMS: Float = 0
    private var lastDuration: Double = 0
    private var streamingFinalPending = false

    static func cleanup(_ raw: String, removeFillers: Bool) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        if removeFillers {
            let filler = "\\b(?:um+|uh+|erm?|ah+|hmm+|mhm|you know|I mean)\\b[,.]?"
            if let r = try? NSRegularExpression(pattern: filler, options: [.caseInsensitive]) {
                s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
            }
            // collapse immediate word repetitions ("the the", "we we")
            if let r = try? NSRegularExpression(pattern: "\\b(\\w+)(?:\\s+\\1\\b)+", options: [.caseInsensitive]) {
                s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
            }
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = s.first { s = String(first).uppercased() + s.dropFirst() }
        if let last = s.last, !".!?".contains(last) { s += "." }
        return s
    }

    func toggle(config: CompanionConfig) {
        if isRecording {
            if config.sttProvider == .apple, audioEngine != nil {
                stopAppleStreaming(emit: true, config: config)
            } else {
                finishRecording(config: config)
            }
        } else {
            Task { await start(config: config) }
        }
    }

    private func start(config: CompanionConfig) async {
        status = nil
        let granted = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
        }
        guard granted else {
            status = "Microphone access denied (System Settings → Privacy & Security → Microphone)."
            return
        }

        if config.sttProvider == .apple {
            let speechGranted = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
            guard speechGranted else {
                status = "Speech Recognition access denied (System Settings → Privacy & Security → Speech Recognition)."
                return
            }
        }

        if config.sttProvider == .apple {
            startAppleStreaming(config: config)
            return
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chromie-input-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.prepareToRecord()
            recorder.record()
            self.recorder = recorder
            self.fileURL = url
            self.isRecording = true
            self.status = "Listening…"
        } catch {
            status = "Recorder error: \(error.localizedDescription)"
        }
    }

    private func startAppleStreaming(config: CompanionConfig) {
        let locale = Locale(identifier: config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            status = "Speech recognition unavailable for \(locale.identifier)."
            return
        }
        do {
            recognizerRef = recognizer
            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            let input = engine.inputNode
            var format = input.outputFormat(forBus: 0)
            if format.sampleRate <= 0 || format.channelCount == 0 {
                format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) ?? format
            }
            guard format.sampleRate > 0, format.channelCount > 0 else {
                status = "No usable microphone input. Pick an input in System Settings → Sound."
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()

            latestPartial = ""
            streamingFinalPending = false
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.latestPartial = text
                        if !text.isEmpty {
                            self.onPartial?(Self.cleanup(text, removeFillers: config.sttCleanup))
                        }
                        if result.isFinal {
                            self.finishStreaming(emit: true, config: config)
                        }
                    }
                    if let error {
                        if self.latestPartial.isEmpty {
                            self.status = "Speech error: \(error.localizedDescription)"
                            self.stopAppleStreaming(emit: false, config: config)
                        } else {
                            self.finishStreaming(emit: true, config: config)
                        }
                    }
                }
            }
            audioEngine = engine
            recognitionRequest = request
            isRecording = true
            status = "Listening…"
        } catch {
            status = "Microphone error: \(error.localizedDescription)"
        }
    }

    private func stopAppleStreaming(emit: Bool, config: CompanionConfig) {
        audioEngine?.stop()
        if let input = audioEngine?.inputNode {
            input.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        audioEngine = nil
        recognitionRequest = nil
        isRecording = false
        if emit { finishStreaming(emit: true, config: config) }
    }

    private func finishStreaming(emit: Bool, config: CompanionConfig) {
        guard emit else { return }
        let text = Self.cleanup(latestPartial, removeFillers: config.sttCleanup)
        recognitionTask?.cancel()
        recognitionTask = nil
        latestPartial = ""
        if text.isEmpty {
            status = String(format: "No speech detected (level %.4f, %.2fs).", lastRMS, lastDuration)
        } else {
            status = nil
            onTranscript?(text)
        }
    }

    private func finishRecording(config: CompanionConfig) {
        recorder?.stop()
        recorder = nil
        isRecording = false
        guard let url = fileURL else { return }
        fileURL = nil
        status = "Transcribing…"

        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let text = try await transcribe(file: url, config: config)
                let clean = Self.cleanup(text, removeFillers: config.sttCleanup)
                status = clean.isEmpty ? "No speech detected." : nil
                if !clean.isEmpty { onTranscript?(clean) }
            } catch {
                status = "Transcription failed: \(error.localizedDescription)"
            }
        }
    }

    static func defaultInputDeviceName() -> String? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return nil }

        var name: CFString = "" as CFString
        var nameSize = UInt32(MemoryLayout<CFString>.size)
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, &name) == noErr else { return nil }
        return name as String
    }

    /// Rejects very short or silent clips before they reach a model that would
    /// otherwise hallucinate a transcript from noise.
    private static func hasAudibleSpeech(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return true }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0 else { return false }
        let duration = Double(frames) / file.fileFormat.sampleRate
        guard duration >= 0.2 else { return false }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: buffer)) != nil,
              let channel = buffer.floatChannelData?[0] else { return true }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += channel[i] * channel[i] }
        let rms = sqrt(sum / Float(max(1, buffer.frameLength)))
        return rms > 0.001
    }

    /// Headless helper for `--stt-test`.
    func transcribeForTest(file: URL, config: CompanionConfig) async throws -> String {
        try await transcribe(file: file, config: config)
    }

    private func transcribe(file: URL, config: CompanionConfig) async throws -> String {
        guard Self.hasAudibleSpeech(file) else { throw STTError.badResponse("No speech detected.") }
        switch config.sttProvider {
        case .apple:
            return try await transcribeApple(file: file, language: config.sttLanguage)
        case .gemini:
            return try await transcribeGemini(file: file, config: config)
        case .openai, .custom:
            return try await transcribeOpenAI(file: file, config: config)
        case .parakeet:
            return try await transcribeParakeet(file: file, config: config)
        case .localWhisper:
            return try transcribeLocalWhisper(file: file, config: config)
        }
    }

    // MARK: - Apple

    private func transcribeApple(file: URL, language: String) async throws -> String {
        let locale = Locale(identifier: language.isEmpty ? "en-US" : language)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw STTError.unavailable("Speech recognition unavailable for \(locale.identifier)")
        }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let error {
                    finished = true
                    continuation.resume(throwing: error)
                } else if let result, result.isFinal {
                    finished = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }

    // MARK: - Gemini (inline audio)

    private func transcribeGemini(file: URL, config: CompanionConfig) async throws -> String {
        let key = sttKey(config) ?? config.key(for: .gemini)
        guard !key.isEmpty else { throw STTError.missingKey("Gemini") }
        let model = config.sttModel.isEmpty ? STTProvider.gemini.defaultModel : config.sttModel
        let data = try Data(contentsOf: file)

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw STTError.badResponse("Invalid Gemini model \(model)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        let body: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": "Transcribe this audio verbatim. Reply with only the transcript, no commentary. If there is no clear speech, reply exactly NO_SPEECH."],
                    ["inline_data": ["mime_type": "audio/wav", "data": data.base64EncodedString()]],
                ],
            ]],
            "generationConfig": ["temperature": 0],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (responseData, response) = try await URLSession.shared.data(for: request)
        try validate(response, responseData)
        guard let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] else {
            throw STTError.badResponse("Gemini returned no candidates")
        }
        let text = parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.caseInsensitiveCompare("NO_SPEECH") == .orderedSame ? "" : text
    }

    // MARK: - OpenAI-compatible

    private func transcribeOpenAI(file: URL, config: CompanionConfig) async throws -> String {
        let provider = config.sttProvider == .custom ? LLMProvider.custom : .openai
        let key = sttKey(config) ?? config.key(for: provider)
        guard !key.isEmpty else { throw STTError.missingKey(provider == .custom ? "custom endpoint" : "OpenAI") }

        let defaultBase = provider == .custom
            ? (config.sttBaseURL.isEmpty ? config.customBaseURL : config.sttBaseURL)
            : "https://api.openai.com/v1"
        let base = defaultBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let model = config.sttModel.isEmpty ? (provider == .custom ? "whisper-1" : STTProvider.openai.defaultModel) : config.sttModel

        guard let url = URL(string: "\(base)/audio/transcriptions") else {
            throw STTError.badResponse("Invalid transcription endpoint \(base)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let boundary = "chromie-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let audio = try Data(contentsOf: file)
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        field("model", model)
        if !config.sttLanguage.isEmpty { field("language", String(config.sttLanguage.prefix(2))) }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(audio)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["text"] as? String {
            return text
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - Parakeet (FluidAudio)

    private func transcribeParakeet(file: URL, config: CompanionConfig) async throws -> String {
        let version: AsrModelVersion = config.sttModel.lowercased().contains("v2") ? .v2 : .v3
        let directory = AsrModels.defaultCacheDirectory(for: version)
        let models: AsrModels
        if AsrModels.modelsExist(at: directory, version: version) {
            models = try await AsrModels.load(from: directory, configuration: nil, version: version, encoderPrecision: .int8)
        } else {
            status = "Downloading Parakeet \(version) models…"
            models = try await AsrModels.downloadAndLoad(version: version, encoderPrecision: .int8)
            status = nil
        }
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let language = Language(rawValue: String((config.sttLanguage.isEmpty ? "en" : config.sttLanguage).prefix(2)))
        let result = try await manager.transcribe(file, decoderState: &state, language: language)
        return result.text
    }

    // MARK: - Local whisper.cpp

    static func findWhisperCLI() -> String? {
        let fm = FileManager.default
        for path in ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli", "/opt/homebrew/bin/whisper"] {
            if fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    static func defaultWhisperModel() -> String? {
        let fm = FileManager.default
        var roots: [URL] = []
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            roots.append(support.appendingPathComponent("Chromie/Models", isDirectory: true))
        }
        roots.append(URL(fileURLWithPath: "/opt/homebrew/share/whisper-cpp/models", isDirectory: true))
        for root in roots {
            let contents = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            if let match = contents.first(where: { $0.pathExtension == "bin" && $0.lastPathComponent.hasPrefix("ggml") }) {
                return match.path
            }
        }
        return nil
    }

    private func transcribeLocalWhisper(file: URL, config: CompanionConfig) throws -> String {
        guard let binary = Self.findWhisperCLI() else {
            throw STTError.unavailable("whisper-cli not found. Install with `brew install whisper-cpp`.")
        }
        let model = config.sttModel.isEmpty
            ? (Self.defaultWhisperModel() ?? "")
            : config.sttModel
        guard !model.isEmpty, FileManager.default.fileExists(atPath: model) else {
            throw STTError.unavailable("No ggml Whisper model found. Set the Model path to a .bin file.")
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("chromie-whisper-\(UUID().uuidString)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = [
            "-m", model, "-f", file.path, "-nt",
            "-l", String((config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage).prefix(2)),
            "-otxt", "-of", base.path,
        ]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        defer { try? FileManager.default.removeItem(at: base.appendingPathExtension("txt")) }
        guard process.terminationStatus == 0 else {
            let log = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw STTError.badResponse("whisper-cli failed: \(log.prefix(200))")
        }
        let textURL = base.appendingPathExtension("txt")
        return (try? String(contentsOf: textURL, encoding: .utf8)) ?? ""
    }

    // MARK: - Helpers

    private func sttKey(_ config: CompanionConfig) -> String? {
        let override = Keychain.string(for: "stt") ?? ""
        return override.isEmpty ? nil : override
    }

    private func keychainKey(_ account: String) -> String? {
        Keychain.string(for: account)
    }

    private func validate(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? "unknown error"
            throw STTError.http(http.statusCode, String(text.prefix(300)))
        }
    }
}

enum STTError: LocalizedError {
    case unavailable(String)
    case missingKey(String)
    case http(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let m), .badResponse(let m): return m
        case .missingKey(let p): return "No API key configured for \(p) voice input."
        case .http(let code, let body): return "HTTP \(code): \(body)"
        }
    }
}
