import AVFoundation
import CoreAudio
import FluidAudio
import Foundation
import os
import Speech

enum STTProvider: String, CaseIterable, Identifiable {
    case apple = "Apple (on-device)"
    case parakeet = "Parakeet (local, FluidAudio)"
    case localWhisper = "Local Whisper (whisper.cpp)"
    case openaiCompatible = "OpenAI-Compatible"
    case gemini = "Google Gemini"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: return "macOS"
        case .parakeet: return "Local (Parakeet)"
        case .localWhisper: return "Local (Whisper)"
        case .openaiCompatible: return "OpenAI-Compatible"
        case .gemini: return "Gemini"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openaiCompatible: return "https://api.openai.com/v1"
        case .apple, .parakeet, .localWhisper, .gemini: return ""
        }
    }

    var help: String {
        switch self {
        case .apple: return "Uses macOS on-device speech recognition with no setup."
        case .parakeet: return "Uses FluidAudio Parakeet locally when downloaded on disk."
        case .localWhisper: return "Runs offline with whisper.cpp and a downloaded ggml .bin model."
        case .openaiCompatible: return "Posts audio to /audio/transcriptions on OpenAI or a compatible endpoint."
        case .gemini: return "Sends audio directly to Gemini for transcription."
        }
    }

    static func fromPersisted(_ raw: String?) -> (provider: STTProvider, migratedBaseURL: String?) {
        switch raw {
        case "Apple (on-device)": return (.apple, nil)
        case "Parakeet (local, FluidAudio)": return (.parakeet, nil)
        case "Local Whisper (whisper.cpp)": return (.localWhisper, nil)
        case "OpenAI": return (.openaiCompatible, "https://api.openai.com/v1")
        case "Custom (OpenAI-compatible)", "OpenAI-Compatible": return (.openaiCompatible, nil)
        case "Google Gemini": return (.gemini, nil)
        default: return (.apple, nil)
        }
    }
}

struct SpeechLanguage: Identifiable, Hashable {
    let id: String
    let name: String
    var label: String { name }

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
    @Published var isTranscribing = false

    var onTranscript: ((String) -> Void)?
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    private var wavFile: AVAudioFile?
    private var fileURL: URL?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var latestPartial: String = ""
    private var recognizerRef: SFSpeechRecognizer?
    private var analyzerStorage: Any?
    private var analyzerTask: Task<Void, Never>?
    private var analyzerInputContinuation: Any?
    private var streamingGeneration = 0
    private var isStarting = false
    private var cachedParakeetManager: AsrManager?
    private var cachedParakeetVersion: AsrModelVersion?
    private static let fillerRegex = try? NSRegularExpression(
        pattern: "\\b(?:um+|uh+|erm?|ah+|hmm+|mhm|you know|I mean)\\b[,.]?",
        options: [.caseInsensitive]
    )
    private static let repeatRegex = try? NSRegularExpression(
        pattern: "\\b(\\w+)(?:\\s+\\1\\b)+",
        options: [.caseInsensitive]
    )

    static func cleanup(_ raw: String, removeFillers: Bool, appendPeriod: Bool = true) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        if removeFillers {
            if let r = fillerRegex {
                s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
            }
            if let r = repeatRegex {
                s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
            }
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = s.first { s = String(first).uppercased() + s.dropFirst() }
        if appendPeriod, let last = s.last, !".!?".contains(last) { s += "." }
        return s
    }

    func toggle(config: CompanionConfig) {
        if isRecording {
            if wavFile != nil {
                finishRecording(config: config)
            } else if analyzerStorage != nil || audioEngine != nil {
                stopAppleStreaming(emit: true, config: config)
            }
        } else {
            guard !isStarting else { return }
            Task { await start(config: config) }
        }
    }

    func startDictation(config: CompanionConfig) {
        guard !isRecording, !isStarting, !isTranscribing else { return }
        Task { await start(config: config) }
    }

    func stopDictation(config: CompanionConfig) {
        guard isRecording else { return }
        if wavFile != nil {
            finishRecording(config: config)
        } else if analyzerStorage != nil || audioEngine != nil {
            stopAppleStreaming(emit: true, config: config)
        }
    }
    func cancel() {
        streamingGeneration += 1
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        finishModernAnalyzer(cancel: true)
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        recognizerRef = nil
        latestPartial = ""
        wavFile = nil
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }
        isRecording = false
        isTranscribing = false
        status = nil
    }

    private func fail(_ message: String) {
        status = message
        onError?(message)
    }

    private func start(config: CompanionConfig) async {
        guard !isStarting, !isRecording else { return }
        isStarting = true
        defer { isStarting = false }
        status = nil
        let granted = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
        }
        guard granted else {
            fail("Microphone access denied (System Settings → Privacy & Security → Microphone).")
            return
        }
        if config.sttProvider == .apple {
#if compiler(>=6.2)
            if #available(macOS 26.0, *), SpeechTranscriber.isAvailable {
                await startModernAppleStreaming(config: config)
                return
            }
#endif
            let speechGranted = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
            guard speechGranted else {
                fail("Speech Recognition access denied (System Settings → Privacy & Security → Speech Recognition).")
                return
            }
            startAppleStreaming(config: config)
            return
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chromie-input-\(UUID().uuidString).wav")
        let wavSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let engine = AVAudioEngine()
            AudioInputHelper.applyInputDevice(uid: config.micDeviceUID, to: engine)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail("No usable microphone input. Pick an input in Settings → Voice → Microphone.")
                return
            }
            let outFile = try AVAudioFile(forWriting: url, settings: wavSettings)
            let procFmt = outFile.processingFormat
            guard let monoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
                  let converter = AVAudioConverter(from: monoFmt, to: procFmt) else {
                fail("Could not initialize WAV recorder format.")
                return
            }
            let preferredChannel = config.micChannel
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
                guard let mono = AudioInputHelper.extractMonoFloat32(from: buffer, preferredChannel: preferredChannel),
                      let pcm = Self.convertBuffer(mono, using: converter, targetFormat: procFmt) else { return }
                try? outFile.write(from: pcm)
            }
            try engine.start()
            self.audioEngine = engine
            self.wavFile = outFile
            self.fileURL = url
            self.isRecording = true
            self.status = "Listening…"
        } catch {
            try? FileManager.default.removeItem(at: url)
            fail("Recorder error: \(error.localizedDescription)")
        }
    }

    private func startAppleStreaming(config: CompanionConfig) {
        let locale = Locale(identifier: config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            fail("Speech recognition unavailable for \(locale.identifier).")
            return
        }
        do {
            recognizerRef = recognizer
            let engine = AVAudioEngine()
            AudioInputHelper.applyInputDevice(uid: config.micDeviceUID, to: engine)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            let input = engine.inputNode
            var format = input.outputFormat(forBus: 0)
            if format.sampleRate <= 0 || format.channelCount == 0 {
                format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) ?? format
            }
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail("No usable microphone input. Pick an input in Settings → Voice → Microphone.")
                return
            }
            let preferredChannel = config.micChannel
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                if let mono = AudioInputHelper.extractMonoFloat32(from: buffer, preferredChannel: preferredChannel) {
                    request.append(mono)
                }
            }
            engine.prepare()
            try engine.start()

            latestPartial = ""
            streamingGeneration += 1
            let gen = streamingGeneration
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.streamingGeneration == gen else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.latestPartial = text
                        if !text.isEmpty {
                            self.onPartial?(Self.cleanup(text, removeFillers: config.sttCleanup, appendPeriod: false))
                        }
                        if result.isFinal {
                            self.stopAppleStreaming(emit: true, config: config)
                            return
                        }
                    }
                    if let error {
                        if self.latestPartial.isEmpty {
                            self.fail("Speech error: \(error.localizedDescription)")
                            self.stopAppleStreaming(emit: false, config: config)
                        } else {
                            self.stopAppleStreaming(emit: true, config: config)
                        }
                    }
                }
            }
            audioEngine = engine
            recognitionRequest = request
            isRecording = true
            status = "Listening…"
        } catch {
            fail("Microphone error: \(error.localizedDescription)")
        }
    }

#if compiler(>=6.2)
    @available(macOS 26.0, *)
    private func startModernAppleStreaming(config: CompanionConfig) async {
        let requested = Locale(identifier: config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            startAppleStreaming(config: config)
            return
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let assetStatus = await AssetInventory.status(forModules: [transcriber])
        if assetStatus == .unsupported {
            startAppleStreaming(config: config)
            return
        }
        if assetStatus == .supported {
            status = "Preparing macOS speech model…"
            if let installReq = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try? await installReq.downloadAndInstall()
            }
        }

        do {
            let engine = AVAudioEngine()
            AudioInputHelper.applyInputDevice(uid: config.micDeviceUID, to: engine)
            let input = engine.inputNode
            var format = input.outputFormat(forBus: 0)
            if format.sampleRate <= 0 || format.channelCount == 0 {
                format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) ?? format
            }
            guard format.sampleRate > 0, format.channelCount > 0,
                  let monoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false) else {
                fail("No usable microphone input. Pick an input in Settings → Voice → Microphone.")
                return
            }
            let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: monoFmt) ?? monoFmt
            let converter = targetFormat == monoFmt ? nil : AVAudioConverter(from: monoFmt, to: targetFormat)

            var streamContinuation: AsyncStream<AnalyzerInput>.Continuation?
            let stream = AsyncStream<AnalyzerInput> { streamContinuation = $0 }
            guard let continuation = streamContinuation else { return }

            let analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber])
            try await analyzer.prepareToAnalyze(in: targetFormat)

            let preferredChannel = config.micChannel
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
                guard let mono = AudioInputHelper.extractMonoFloat32(from: buffer, preferredChannel: preferredChannel) else { return }
                if let converter,
                   let converted = Self.convertBuffer(mono, using: converter, targetFormat: targetFormat) {
                    continuation.yield(AnalyzerInput(buffer: converted))
                } else if converter == nil {
                    continuation.yield(AnalyzerInput(buffer: mono))
                }
            }
            engine.prepare()
            try engine.start()

            latestPartial = ""
            streamingGeneration += 1
            let gen = streamingGeneration
            analyzerStorage = analyzer
            analyzerInputContinuation = continuation
            audioEngine = engine
            isRecording = true
            status = "Listening…"

            analyzerTask = Task { @MainActor [weak self] in
                var finalizedText = ""
                do {
                    for try await result in transcriber.results {
                        guard let self, self.streamingGeneration == gen else { break }
                        let chunk = String(result.text.characters)
                        if result.isFinal {
                            finalizedText = Self.appendSegment(finalizedText, chunk)
                            self.latestPartial = finalizedText
                        } else {
                            self.latestPartial = Self.appendSegment(finalizedText, chunk)
                        }
                        if !self.latestPartial.isEmpty {
                            self.onPartial?(Self.cleanup(self.latestPartial, removeFillers: config.sttCleanup, appendPeriod: false))
                        }
                    }
                } catch {
                    if let self, self.streamingGeneration == gen, self.latestPartial.isEmpty {
                        self.fail("Speech error: \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            fail("Speech analyzer error: \(error.localizedDescription)")
        }
    }

#endif
    private static func appendSegment(_ base: String, _ segment: String) -> String {
        let seg = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !seg.isEmpty else { return base }
        guard !base.isEmpty else { return seg }
        return base + " " + seg
    }

    private static func convertBuffer(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter, targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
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
        return err == nil && out.frameLength > 0 ? out : nil
    }

    private func finishModernAnalyzer(cancel: Bool) {
#if compiler(>=6.2)
        if #available(macOS 26.0, *),
           let cont = analyzerInputContinuation as? AsyncStream<AnalyzerInput>.Continuation {
            cont.finish()
        }
        analyzerInputContinuation = nil
        let task = analyzerTask
        analyzerTask = nil
        if cancel {
            task?.cancel()
            if #available(macOS 26.0, *), let analyzer = analyzerStorage as? SpeechAnalyzer {
                Task { await analyzer.cancelAndFinishNow() }
            }
            analyzerStorage = nil
            return
        }
        if #available(macOS 26.0, *), let analyzer = analyzerStorage as? SpeechAnalyzer {
            analyzerStorage = nil
            Task {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
            }
        } else {
            analyzerStorage = nil
        }
#else
        analyzerInputContinuation = nil
        analyzerTask?.cancel()
        analyzerTask = nil
        analyzerStorage = nil
#endif
    }

    private func stopAppleStreaming(emit: Bool, config: CompanionConfig) {
        let wasModern = analyzerStorage != nil
        streamingGeneration += 1
        audioEngine?.stop()
        if let input = audioEngine?.inputNode {
            input.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        audioEngine = nil
        recognitionRequest = nil
        isRecording = false

        if wasModern {
#if compiler(>=6.2)
            let taskToWait = analyzerTask
            if #available(macOS 26.0, *),
               let cont = analyzerInputContinuation as? AsyncStream<AnalyzerInput>.Continuation {
                cont.finish()
            }
            analyzerInputContinuation = nil
            let analyzerBox = analyzerStorage
            analyzerStorage = nil
            analyzerTask = nil
            if emit {
                isTranscribing = true
                status = "Finalizing…"
                Task { @MainActor in
                    if #available(macOS 26.0, *), let analyzer = analyzerBox as? SpeechAnalyzer {
                        try? await analyzer.finalizeAndFinishThroughEndOfInput()
                    }
                    _ = await taskToWait?.value
                    self.isTranscribing = false
                    let finalText = Self.cleanup(self.latestPartial, removeFillers: config.sttCleanup)
                    self.latestPartial = ""
                    if finalText.isEmpty {
                        self.fail("No speech detected.")
                    } else {
                        self.status = nil
                        self.onTranscript?(finalText)
                    }
                }
            } else {
                taskToWait?.cancel()
                if #available(macOS 26.0, *), let analyzer = analyzerBox as? SpeechAnalyzer {
                    Task { await analyzer.cancelAndFinishNow() }
                }
                latestPartial = ""
            }
            return
#endif
        }

        let finalText = Self.cleanup(latestPartial, removeFillers: config.sttCleanup)
        recognitionTask?.cancel()
        recognitionTask = nil
        latestPartial = ""
        recognizerRef = nil
        guard emit else { return }
        if finalText.isEmpty {
            fail("No speech detected.")
        } else {
            status = nil
            onTranscript?(finalText)
        }
    }

    private func finishRecording(config: CompanionConfig) {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        wavFile = nil
        isRecording = false
        guard let url = fileURL else { return }
        fileURL = nil
        isTranscribing = true
        status = "Transcribing…"

        Task {
            defer {
                try? FileManager.default.removeItem(at: url)
                self.isTranscribing = false
            }
            do {
                let text = try await transcribe(file: url, config: config)
                let clean = Self.cleanup(text, removeFillers: config.sttCleanup)
                if clean.isEmpty {
                    fail("No speech detected.")
                } else {
                    status = nil
                    onTranscript?(clean)
                }
            } catch {
                fail("Transcription failed: \(error.localizedDescription)")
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

        var name: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, &name) == noErr,
              let cfName = name?.takeRetainedValue() else { return nil }
        return cfName as String
    }

    /// Rejects very short or silent clips before they reach a model that would
    /// otherwise hallucinate a transcript from noise.
    private static func hasAudibleSpeech(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return true }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0 else { return false }
        guard file.fileFormat.sampleRate > 0 else { return true }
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
        case .openaiCompatible:
            return try await transcribeOpenAI(file: file, config: config)
        case .parakeet:
            return try await transcribeParakeet(file: file, config: config)
        case .localWhisper:
            return try await transcribeLocalWhisper(file: file, config: config)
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
            let finished = OSAllocatedUnfairLock(initialState: false)
            recognizer.recognitionTask(with: request) { result, error in
                let isDone = (error != nil || result?.isFinal == true || (result == nil && error == nil))
                let shouldResume = finished.withLock { flag -> Bool in
                    guard !flag, isDone else { return false }
                    flag = true
                    return true
                }
                guard shouldResume else { return }
                if let error {
                    continuation.resume(throwing: error)
                } else if let result, result.isFinal {
                    continuation.resume(returning: result.bestTranscription.formattedString)
                } else {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    // MARK: - Gemini (inline audio)

    private func transcribeGemini(file: URL, config: CompanionConfig) async throws -> String {
        let key = config.sttAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw STTError.missingKey("Gemini (Dictation)") }
        let model = config.sttModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw STTError.unavailable("No Gemini dictation model set. Open Voice → Dictation to fetch or enter a model ID.")
        }
        let data = try Data(contentsOf: file)

        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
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
        let effectiveBase = config.sttBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveBase.isEmpty else {
            throw STTError.unavailable("No Base URL set. Enter one in Voice → Dictation.")
        }
        let key = config.sttAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if effectiveBase.contains("api.openai.com") && key.isEmpty {
            throw STTError.missingKey("OpenAI (Dictation)")
        }
        let model = config.sttModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw STTError.unavailable("No dictation model set. Open Voice → Dictation to fetch or enter a model ID.")
        }
        let url = try LLMClient.openAIEndpoint(baseURL: effectiveBase, suffix: "/audio/transcriptions")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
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
        let version: AsrModelVersion = .v3
        let manager: AsrManager
        if let cached = cachedParakeetManager, cachedParakeetVersion == version {
            manager = cached
        } else {
            let directory = AsrModels.defaultCacheDirectory(for: version)
            guard AsrModels.modelsExist(at: directory, version: version) else {
                throw STTError.unavailable("Parakeet model is not downloaded yet. Open Voice → Dictation to download it.")
            }
            let models = try await AsrModels.load(from: directory, configuration: nil, version: version, encoderPrecision: .int8)
            let loaded = AsrManager(config: .default)
            try await loaded.loadModels(models)
            cachedParakeetManager = loaded
            cachedParakeetVersion = version
            manager = loaded
        }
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
        LocalSpeechModels.discoverWhisperModels().first?.path
    }

    private func transcribeLocalWhisper(file: URL, config: CompanionConfig) async throws -> String {
        guard let binary = Self.findWhisperCLI() else {
            throw STTError.unavailable("whisper-cli not found. Install with `brew install whisper-cpp`.")
        }
        let model = config.sttModel.isEmpty
            ? (Self.defaultWhisperModel() ?? "")
            : config.sttModel
        guard !model.isEmpty, FileManager.default.fileExists(atPath: model) else {
            throw STTError.unavailable("No ggml Whisper model found. Download or pick a .bin model in Voice → Dictation.")
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("chromie-whisper-\(UUID().uuidString)")
        let textURL = base.appendingPathExtension("txt")
        let lang = String((config.sttLanguage.isEmpty ? "en-US" : config.sttLanguage).prefix(2))

        return try await Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: textURL) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = [
                "-m", model, "-f", file.path, "-nt",
                "-l", lang,
                "-otxt", "-of", base.path,
            ]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let msg = String(data: outData, encoding: .utf8) ?? "whisper-cli failed"
                throw STTError.badResponse(String(msg.prefix(240)))
            }
            return (try? String(contentsOf: textURL, encoding: .utf8)) ?? ""
        }.value
    }

    // MARK: - Helpers

    private func sttKey(_ config: CompanionConfig) -> String? {
        let override = config.sttAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !override.isEmpty { return override }
        let stored = Keychain.string(for: "stt") ?? ""
        return stored.isEmpty ? nil : stored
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
