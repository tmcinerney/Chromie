import AppKit
import AVFoundation
import SwiftUI

struct SlashCommandItem: Identifiable {
    let cmd: String
    let usage: String
    let description: String
    var id: String { cmd }

    static let all: [SlashCommandItem] = [
        SlashCommandItem(cmd: "/next",    usage: "/next",             description: "Where to quest or grind next"),
        SlashCommandItem(cmd: "/dun",     usage: "/dun",              description: "Dungeons for your level & quests"),
        SlashCommandItem(cmd: "/new",     usage: "/new",              description: "Start a new chat session"),
        SlashCommandItem(cmd: "/rename",  usage: "/rename <title>",   description: "Rename current chat"),
        SlashCommandItem(cmd: "/compact", usage: "/compact",          description: "Compact conversation memory"),
        SlashCommandItem(cmd: "/snap",    usage: "/snap",             description: "Capture WoW screenshot"),
        SlashCommandItem(cmd: "/style",   usage: "/style <mode>",     description: "brief | normal | detailed"),
        SlashCommandItem(cmd: "/clear",   usage: "/clear",            description: "Clear current chat"),
        SlashCommandItem(cmd: "/help",    usage: "/help",             description: "List all commands"),
    ]
}

@MainActor
final class CompanionState: ObservableObject {
    @Published var sessions: [ChatSession] = []
    @Published var activeSessionID: UUID = UUID()
    @Published var character: CharacterProfile = CharacterProfile()
    @Published var availableCharacters: [CharacterProfile] = []
    @Published var isVisible: Bool = true
    @Published var isWatching: Bool = true
    @Published var isWoWRunning: Bool = CompanionState.checkWoWRunning()
    @Published var isWoWActive: Bool = CompanionState.checkWoWActive()
    @Published var isClickThrough: Bool = false
    @Published var showSettings: Bool = false
    @Published var isPinnedVisible: Bool = false
    @Published var focusedEntryIndex: Int = -1
    @Published var activeHelpID: String?
    @Published var isHoveringOverlay: Bool = false
    @Published var showMemorySummary: Bool = false
    @Published var settingsTab: SettingsTab = .persona
    @Published var isRenamingChat: Bool = false
    @Published var renameDraft: String = ""
    @Published var draftQuestion: String = ""
    @Published var pendingImage: NSImage?
    @Published var pendingImageBase64: String?
    @Published var isCompacting: Bool = false
    @Published var isTestingConnection: Bool = false
    @Published var connectionTestResult: String?
    @Published var connectionTestSuccess: Bool = false
    @Published var isTestingVoice: Bool = false
    @Published var voiceTestResult: String?
    @Published var voiceTestSuccess: Bool = false
    @Published var showVoiceBrowser: Bool = false
    @Published var isFetchingVoices: Bool = false
    @Published var availableTTSVoices: [TTSVoiceOption] = TTSVoiceCatalog.classicGeminiVoices
    @Published var ttsVoiceCatalogNote: String?
    @Published var ttsVoiceSearch: String = ""
    @Published var logDetectStatus: String?
    @Published var hasScreenPermission: Bool = ScreenCapture.hasPermission()
    @Published var pixelBridgeStatus: String = "Idle"
    @Published var speakingEntryID: UUID?
    @Published var copiedWayLabel: String?
    @Published var config: CompanionConfig = .load() {
        didSet {
            config.save()
            applyOverlayVisibility()
        }
    }

    private var watcher: LogWatcher?
    private var pixelWatcher: PixelBridgeWatcher?
    private var hotkeyManager: HotkeyManager?
    private var panel: FloatingPanel?
    private var refreshTimer: Timer?
    private var lastSeenWTFAskTime: String = ""
    private var lastPixelQuestion: String = ""
    private var lastPixelTime: Date = .distantPast
    private let speechQueue = SpeechQueue()
    private var testVoiceEngine: (any TTSEngine)?
    private var testVoiceProvider: TTSProvider?

    var activeSessionIndex: Int? {
        sessions.firstIndex(where: { $0.id == activeSessionID })
    }

    var activeSession: ChatSession {
        if let idx = activeSessionIndex {
            return sessions[idx]
        }
        return ChatSession()
    }

    var entries: [QAEntry] {
        activeSession.entries
    }

    var summary: String {
        activeSession.summary
    }

    var estimatedTokens: Int {
        let historyChars = entries.suffix(6).reduce(0) { $0 + $1.question.count + $1.answer.count }
        return max(0, (summary.count + historyChars) / 4)
    }

    init() {
        LegacyMigration.runIfNeeded()
        let mem = MemoryStore.load()
        self.sessions = mem.sessions
        self.activeSessionID = mem.activeSessionID ?? mem.sessions.first?.id ?? UUID()
        let initialConfig = CompanionConfig.load()
        self.config = initialConfig
        self.availableCharacters = MemoryStore.listCharactersFromWTF(logPath: initialConfig.logPath)
        self.character = MemoryStore.loadCharacterFromWTF(logPath: initialConfig.logPath) ?? mem.character
        let savedAskTime = UserDefaults.standard.string(forKey: "lastHandledWTFAskTime") ?? ""
        let currentWTFTime = MemoryStore.loadLastAskFromWTF(logPath: initialConfig.logPath)?.time ?? ""
        self.lastSeenWTFAskTime = savedAskTime.isEmpty ? currentWTFTime : savedAskTime
        if savedAskTime.isEmpty && !currentWTFTime.isEmpty {
            UserDefaults.standard.set(currentWTFTime, forKey: "lastHandledWTFAskTime")
        }

        startWatcher()
        let hk = HotkeyManager(
            onToggleOverlay: { [weak self] in self?.toggleOverlay() },
            onToggleLock: { [weak self] in self?.toggleClickThrough() }
        )
        hk.register()
        hotkeyManager = hk

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.applyOverlayVisibility()
        }

        NotificationCenter.default.addObserver(
            forName: Notification.Name("ChromieReopen"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPinnedVisible = true
                self?.setOverlayVisible(true)
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
                if self?.config.autoRefreshCharacter == true {
                    self?.refreshCharacterFromWTF()
                }
            }
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.isWoWRunning = CompanionState.checkWoWRunning()
                self?.isWoWActive = CompanionState.checkWoWActive()
                self?.applyOverlayVisibility()
                if self?.config.autoRefreshCharacter == true {
                    self?.refreshCharacterFromWTF()
                }
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isWoWRunning = CompanionState.checkWoWRunning() }
        }
        wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isWoWRunning = CompanionState.checkWoWRunning()
                self?.isWoWActive = CompanionState.checkWoWActive()
                self?.applyOverlayVisibility()
            }
        }
        wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isWoWActive = CompanionState.checkWoWActive()
                self?.applyOverlayVisibility()
            }
        }
    }

    static func checkWoWRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            let name = app.localizedName ?? ""
            let bid = app.bundleIdentifier ?? ""
            return name.localizedCaseInsensitiveContains("World of Warcraft")
                || bid.localizedCaseInsensitiveContains("worldofwarcraft")
        }
    }

    static func checkWoWActive() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let name = app.localizedName ?? ""
        let bid = app.bundleIdentifier ?? ""
        return name.localizedCaseInsensitiveContains("World of Warcraft")
            || bid.localizedCaseInsensitiveContains("worldofwarcraft")
    }

    func persistMemory() {
        MemoryStore.save(
            PersistedMemory(
                activeSessionID: activeSessionID,
                sessions: sessions,
                character: character
            )
        )
    }

    func newChat() {
        let session = ChatSession()
        sessions.insert(session, at: 0)
        activeSessionID = session.id
        showSettings = false
        persistMemory()
    }

    func selectSession(_ id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        activeSessionID = id
        isRenamingChat = false
        persistMemory()
    }

    func beginRenameActiveSession() {
        renameDraft = activeSession.title
        isRenamingChat = true
    }

    func commitRenameActiveSession() {
        guard let idx = activeSessionIndex else {
            isRenamingChat = false
            return
        }
        let cleaned = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        sessions[idx].title = cleaned.isEmpty ? "New Chat" : cleaned
        sessions[idx].updatedAt = Date()
        isRenamingChat = false
        persistMemory()
    }

    func deleteActiveSession() {
        guard sessions.count > 1, let idx = activeSessionIndex else {
            clearHistory()
            return
        }
        sessions.remove(at: idx)
        activeSessionID = sessions.first?.id ?? UUID()
        persistMemory()
    }

    func attachPanelIfNeeded() {
        guard panel == nil else { return }
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultRect = NSRect(
            x: screenFrame.maxX - 410 - 24,
            y: screenFrame.maxY - 490 - 24,
            width: 410,
            height: 490
        )
        let rect = FloatingPanel.loadSavedFrame() ?? defaultRect
        let newPanel = FloatingPanel(contentRect: rect)
        newPanel.contentView = NSHostingView(rootView: OverlayView(state: self))
        panel = newPanel
        if shouldShowOverlay {
            newPanel.orderFrontRegardless()
        }
    }

    var shouldShowOverlay: Bool {
        isVisible && (!config.hideOutsideWoW || isWoWActive || showSettings || isPinnedVisible)
    }

    private var lastAppliedVisibility: Bool?

    func applyOverlayVisibility() {
        let show = shouldShowOverlay
        guard show != lastAppliedVisibility else { return }
        lastAppliedVisibility = show
        guard show else {
            panel?.orderOut(nil)
            return
        }
        attachPanelIfNeeded()
        panel?.orderFrontRegardless()
    }

    func setOverlayVisible(_ visible: Bool) {
        isVisible = visible
        applyOverlayVisibility()
    }

    func toggleOverlay() {
        if shouldShowOverlay {
            isPinnedVisible = false
            isVisible = false
        } else {
            isVisible = true
            isPinnedVisible = true
        }
        applyOverlayVisibility()
    }

    func toggleClickThrough() {
        isClickThrough.toggle()
        panel?.ignoresMouseEvents = isClickThrough
    }

    func toggleWatching() {
        if isWatching {
            watcher?.stop()
            watcher = nil
            pixelWatcher?.stop()
            pixelWatcher = nil
            isWatching = false
        } else {
            startWatcher()
            isWatching = true
        }
    }

    func restartWatcher() {
        watcher?.stop()
        watcher = nil
        pixelWatcher?.stop()
        pixelWatcher = nil
        if isWatching {
            startWatcher()
        }
    }

    func refreshPermissions() {
        let wasGranted = hasScreenPermission
        hasScreenPermission = ScreenCapture.hasPermission()
        if hasScreenPermission && (!wasGranted || pixelBridgeStatus.hasPrefix("Halted")) {
            restartWatcher()
        }
    }

    func refreshCharacterFromWTF() {
        let discovered = MemoryStore.listCharactersFromWTF(logPath: config.logPath)
        if availableCharacters != discovered {
            availableCharacters = discovered
        }
        if let wtfChar = MemoryStore.loadCharacterFromWTF(logPath: config.logPath), wtfChar != character {
            character = wtfChar
            persistMemory()
        }
        if isWatching, let ask = MemoryStore.loadLastAskFromWTF(logPath: config.logPath),
           ask.time != lastSeenWTFAskTime {
            lastSeenWTFAskTime = ask.time
            UserDefaults.standard.set(ask.time, forKey: "lastHandledWTFAskTime")
            let parts = ask.payload.components(separatedBy: " :: Q: ")
            let q = parts.count > 1 ? parts[1] : ask.payload
            let recentlyHandledByPixel = (q == lastPixelQuestion && Date().timeIntervalSince(lastPixelTime) < 300)
            if !recentlyHandledByPixel {
                handleIncomingPayload(ask.payload)
            }
        }
    }

    func selectCharacter(_ profile: CharacterProfile) {
        character = profile
        persistMemory()
    }

    func resetCharacter() {
        character = CharacterProfile()
        persistMemory()
    }

    func detectLogPath() {
        if let found = LogWatcher.detectChatLogPath() {
            config.logPath = found.path
            restartWatcher()
            logDetectStatus = found.exists
                ? "✓ Found active WoWChatLog.txt"
                : "✓ Found Logs folder (run /chatlog in WoW to create file)"
        } else {
            logDetectStatus = "✗ No WoW Logs folder found in /Applications"
        }
    }

    func toggleSpeak(entry: QAEntry) {
        if speakingEntryID == entry.id {
            speechQueue.stop()
            testVoiceEngine?.stop()
            speakingEntryID = nil
            return
        }
        testVoiceEngine?.stop()
        let targetID = entry.id
        speakingEntryID = targetID
        speechQueue.replaceAndSpeak(entry.answer, config: config) { [weak self] in
            if self?.speakingEntryID == targetID {
                self?.speakingEntryID = nil
            }
        }
    }

    func copyWay(x: String, y: String) {
        let cmd = "/way \(x) \(y)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedWayLabel = cmd
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            if self?.copiedWayLabel == cmd {
                self?.copiedWayLabel = nil
            }
        }
    }

    func clearHistory() {
        guard let idx = activeSessionIndex else { return }
        sessions[idx].entries.removeAll()
        sessions[idx].summary = ""
        sessions[idx].title = "New Chat"
        sessions[idx].updatedAt = Date()
        persistMemory()
    }

    private func startWatcher() {
        let logURL = URL(fileURLWithPath: config.logPath)
        let logWatcher = LogWatcher(logURL: logURL) { [weak self] payload in
            self?.handleIncomingPayload(payload)
        }
        logWatcher.start()
        watcher = logWatcher

        let pWatcher = PixelBridgeWatcher(
            onPayload: { [weak self] payload in
                let clean = payload.replacingOccurrences(of: "[ChromieAsk] ", with: "")
                let sep = clean.contains(" :: Q: ") ? " :: Q: " : " | Q: "
                let parts = clean.components(separatedBy: sep)
                if parts.count > 1 {
                    self?.lastPixelQuestion = parts[1]
                    self?.lastPixelTime = Date()
                }
                self?.handleIncomingPayload(clean)
            },
            onStatus: { [weak self] status in
                self?.pixelBridgeStatus = status
            }
        )
        pWatcher.start()
        pixelWatcher = pWatcher
    }

    func handleIncomingPayload(_ payload: String) {
        let sep = payload.contains(" :: Q: ") ? " :: Q: " : " | Q: "
        let parts = payload.components(separatedBy: sep)
        let context = parts.count > 1 ? parts[0] : "In-Game"
        let question = parts.count > 1 ? parts[1] : payload

        if let parsed = CharacterProfile.parse(from: context) {
            character = parsed
        }

        if config.autoShowOnAsk {
            showSettings = false
            setOverlayVisible(true)
        }
        submit(question: question, context: context, fullPrompt: payload, imageBase64: nil)
    }

    func snapScreenshot() {
        Task {
            if let result = await ScreenCapture.captureWoWOrRegion() {
                pendingImage = result.image
                pendingImageBase64 = result.jpegBase64
                setOverlayVisible(true)
            }
        }
    }

    func clearPendingImage() {
        pendingImage = nil
        pendingImageBase64 = nil
    }

    func sendDraft() {
        let q = draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty || pendingImageBase64 != nil else { return }

        if q.hasPrefix("/") && pendingImageBase64 == nil {
            draftQuestion = ""
            if handleSlashCommand(q) {
                return
            }
        }

        let finalQ = q.isEmpty ? "What am I looking at here? Give concise advice." : q
        let imgB64 = pendingImageBase64
        draftQuestion = ""
        clearPendingImage()
        submit(question: finalQ, context: character.name, fullPrompt: finalQ, imageBase64: imgB64)
    }

    private func handleSlashCommand(_ raw: String) -> Bool {
        let parts = raw.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let cmd = parts.first?.lowercased() else { return false }
        let arg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        switch cmd {
        case "/next":
            let q = "Based on my level, zone, and active quests, where should I quest or grind next?"
            submit(question: q, context: character.name, fullPrompt: q, imageBase64: nil)
            return true
        case "/dun":
            let q = "What dungeons fit my level right now, and where do I pick up their quests?"
            submit(question: q, context: character.name, fullPrompt: q, imageBase64: nil)
            return true
        case "/new":
            newChat()
            return true
        case "/clear":
            clearHistory()
            return true
        case "/compact":
            compactMemory()
            return true
        case "/snap":
            snapScreenshot()
            return true
        case "/rename":
            if !arg.isEmpty, let idx = activeSessionIndex {
                sessions[idx].title = arg
                sessions[idx].updatedAt = Date()
                persistMemory()
            } else {
                beginRenameActiveSession()
            }
            return true
        case "/style":
            if let style = ResponseStyle.allCases.first(where: { $0.rawValue.lowercased() == arg.lowercased() }) {
                config.responseStyle = style
                appendLocalNote(question: raw, answer: "Response style set to **\(style.rawValue)**.")
            } else {
                appendLocalNote(question: raw, answer: "Usage: `/style brief | normal | detailed`")
            }
            return true
        case "/help":
            let helpText = """
            **Overlay Commands**
            * `/new` — Start a new chat
            * `/rename <title>` — Rename current chat
            * `/compact` — Compact memory summary
            * `/snap` — Capture WoW screenshot
            * `/style brief | normal | detailed` — Set response length
            * `/clear` — Clear current chat
            """
            appendLocalNote(question: raw, answer: helpText)
            return true
        default:
            return false
        }
    }

    private func appendLocalNote(question: String, answer: String) {
        guard let sIdx = activeSessionIndex else { return }
        let note = QAEntry(
            question: question,
            context: "System",
            provider: "local",
            answer: answer,
            isLoading: false
        )
        sessions[sIdx].entries.append(note)
        persistMemory()
    }

    func compactMemory() {
        guard !isCompacting, let sIdx = activeSessionIndex, sessions[sIdx].entries.count > 2 else { return }
        isCompacting = true

        let targetSessionID = sessions[sIdx].id
        let currentEntries = sessions[sIdx].entries
        let currentSummary = sessions[sIdx].summary
        let splitIndex = max(0, currentEntries.count - 2)
        let toCompact = Array(currentEntries.prefix(splitIndex))
        let kept = Array(currentEntries.suffix(currentEntries.count - splitIndex))
        guard !toCompact.isEmpty else {
            isCompacting = false
            return
        }

        let transcript = toCompact.map { "Q: \($0.question)\nA: \($0.answer)" }.joined(separator: "\n\n")
        let prompt = """
        Condense the following WoW Classic companion conversation into a brief 2-4 sentence memory summary \
        (character progress, completed quests, current goals). Existing summary: \(currentSummary.isEmpty ? "None" : currentSummary)

        Recent turns:
        \(transcript)
        """
        let activeConfig = config

        Task {
            do {
                let (_, condensed) = try await LLMClient.ask(
                    messages: [LLMMessage(role: "user", content: prompt)],
                    config: activeConfig
                )
                if let idx = sessions.firstIndex(where: { $0.id == targetSessionID }) {
                    sessions[idx].summary = condensed
                    sessions[idx].entries = kept
                    sessions[idx].updatedAt = Date()
                    persistMemory()
                }
            } catch {
                // Keep existing entries if compaction fails
            }
            isCompacting = false
        }
    }

    func testConnection() {
        guard !isTestingConnection else { return }
        isTestingConnection = true
        connectionTestResult = nil
        let activeConfig = config
        let start = Date()

        Task {
            do {
                let (provider, reply) = try await LLMClient.ask(
                    messages: [LLMMessage(role: "user", content: "Reply with just: OK")],
                    config: activeConfig
                )
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                connectionTestSuccess = true
                connectionTestResult = "✓ Connected (\(provider), \(ms)ms): \(reply.prefix(40))"
            } catch {
                connectionTestSuccess = false
                connectionTestResult = "✗ \(error.localizedDescription)"
            }
            isTestingConnection = false
        }
    }

    func testVoice() {
        guard !isTestingVoice else { return }
        isTestingVoice = true
        voiceTestResult = nil
        speechQueue.stop()
        testVoiceEngine?.stop()
        speakingEntryID = nil
        if testVoiceEngine == nil || testVoiceProvider != config.ttsProvider {
            testVoiceEngine = TTSEngineFactory.makeEngine(for: config.ttsProvider)
            testVoiceProvider = config.ttsProvider
        }
        let activeConfig = config
        let start = Date()
        let sample = "Time flies when you're having fun in Azeroth!"

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.testVoiceEngine?.speak(text: sample, config: activeConfig) {}
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                self.voiceTestSuccess = true
                self.voiceTestResult = "✓ Playing (\(activeConfig.ttsProvider.rawValue), \(ms)ms)"
            } catch {
                self.voiceTestSuccess = false
                self.voiceTestResult = "✗ \(error.localizedDescription)"
            }
            self.isTestingVoice = false
        }
    }

    func fetchTTSVoices() {
        guard !isFetchingVoices else { return }
        isFetchingVoices = true
        let activeConfig = config
        Task { [weak self] in
            guard let self else { return }
            let result = await TTSVoiceCatalog.fetchVoices(config: activeConfig)
            self.availableTTSVoices = result.voices
            self.ttsVoiceCatalogNote = result.sourceNote
            self.isFetchingVoices = false
        }
    }

    private func submit(question: String, context: String, fullPrompt: String, imageBase64: String?) {
        if activeSessionIndex == nil {
            let fresh = ChatSession()
            sessions.insert(fresh, at: 0)
            activeSessionID = fresh.id
        }
        guard let sIdx = activeSessionIndex else { return }

        let targetSessionID = sessions[sIdx].id
        var history: [LLMMessage] = []
        if !sessions[sIdx].summary.isEmpty {
            history.append(LLMMessage(role: "user", content: "[Memory Summary]\n\(sessions[sIdx].summary)"))
            history.append(LLMMessage(role: "assistant", content: "Understood, I have your progress context."))
        }
        for item in sessions[sIdx].entries.suffix(4) where !item.isLoading && item.provider != "Error" {
            history.append(LLMMessage(role: "user", content: item.question))
            history.append(LLMMessage(role: "assistant", content: item.answer))
        }
        history.append(LLMMessage(role: "user", content: fullPrompt, imageBase64: imageBase64))

        let entry = QAEntry(question: question, context: context, hasScreenshot: imageBase64 != nil)
        sessions[sIdx].entries.append(entry)
        if sessions[sIdx].title == "New Chat" {
            let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
            sessions[sIdx].title = trimmed.count > 34 ? String(trimmed.prefix(34)) + "…" : trimmed
        }
        sessions[sIdx].updatedAt = Date()
        persistMemory()

        let entryID = entry.id
        let activeConfig = config
        let activeCharacter = character
        var spokenOffset = 0
        if activeConfig.ttsAutoSpeak {
            testVoiceEngine?.stop()
            speechQueue.stop()
            speechQueue.onAllFinished = { [weak self] in
                if self?.speakingEntryID == entryID {
                    self?.speakingEntryID = nil
                }
            }
        }

        Task {
            do {
                let (provider, answer) = try await LLMClient.askStream(
                    messages: history,
                    config: activeConfig,
                    character: activeCharacter
                ) { partial in
                    self.updateStreamingEntry(sessionID: targetSessionID, entryID: entryID, partial: partial)
                    if activeConfig.ttsAutoSpeak,
                       !partial.hasPrefix("_Running "),
                       partial.count > spokenOffset {
                        let unspoken = String(partial.dropFirst(spokenOffset))
                        if let boundary = Self.lastSentenceEnd(in: unspoken), boundary >= 60 {
                            let idx = unspoken.index(unspoken.startIndex, offsetBy: boundary)
                            let chunk = String(unspoken[..<idx])
                            spokenOffset += boundary
                            self.speakingEntryID = entryID
                            self.speechQueue.enqueue(chunk, config: activeConfig)
                        }
                    }
                }
                updateEntry(sessionID: targetSessionID, entryID: entryID, provider: provider, answer: answer)
                if activeConfig.ttsAutoSpeak {
                    let tail = answer.count > spokenOffset ? String(answer.dropFirst(spokenOffset)) : ""
                    if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        speakingEntryID = entryID
                        speechQueue.enqueue(tail, config: activeConfig)
                    } else if spokenOffset == 0 {
                        speakingEntryID = nil
                    }
                }
                if estimatedTokens > 5500 && entries.count > 5 {
                    compactMemory()
                }
            } catch {
                updateEntry(sessionID: targetSessionID, entryID: entryID, provider: "Error", answer: error.localizedDescription)
                if speakingEntryID == entryID {
                    speakingEntryID = nil
                }
            }
        }
    }

    private static func lastSentenceEnd(in text: String) -> Int? {
        let delimiters = [". ", "! ", "? ", ".\n", "!\n", "?\n", "\n\n"]
        var best: Int?
        for delim in delimiters {
            if let range = text.range(of: delim, options: .backwards) {
                let offset = text.distance(from: text.startIndex, to: range.upperBound)
                if best == nil || offset > best! {
                    best = offset
                }
            }
        }
        return best
    }

    private func updateStreamingEntry(sessionID: UUID, entryID: UUID, partial: String) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }),
              let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == entryID }) else { return }
        sessions[sIdx].entries[eIdx].answer = partial
        sessions[sIdx].entries[eIdx].isLoading = false
    }

    private func updateEntry(sessionID: UUID, entryID: UUID, provider: String, answer: String) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }),
              let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == entryID }) else { return }
        sessions[sIdx].entries[eIdx].provider = provider
        sessions[sIdx].entries[eIdx].answer = answer
        sessions[sIdx].entries[eIdx].isLoading = false
        sessions[sIdx].updatedAt = Date()
        persistMemory()
    }
}

final class FloatingPanel: NSPanel, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private static let frameKey = "overlayWindowFrame"

    static func loadSavedFrame() -> NSRect? {
        guard let str = UserDefaults.standard.string(forKey: frameKey) else { return nil }
        let rect = NSRectFromString(str)
        guard rect.width >= 340, rect.height >= 280 else { return nil }
        return rect
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        minSize = NSSize(width: 340, height: 280)
        delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    func windowDidResize(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DraggableNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct WindowResizeGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ResizeNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ResizeNSView: NSView {
        private var initialFrame: NSRect = .zero
        private var initialMouse: NSPoint = .zero

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            initialFrame = window.frame
            initialMouse = NSEvent.mouseLocation
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let current = NSEvent.mouseLocation
            let dx = current.x - initialMouse.x
            let dy = current.y - initialMouse.y

            let minW = window.minSize.width
            let minH = window.minSize.height
            let newWidth = max(minW, initialFrame.width + dx)
            let newHeight = max(minH, initialFrame.height - dy)
            let newY = initialFrame.origin.y + (initialFrame.height - newHeight)

            window.setFrame(
                NSRect(x: initialFrame.origin.x, y: newY, width: newWidth, height: newHeight),
                display: true
            )
        }
    }
}

struct CharacterAvatarView: View {
    let profile: CharacterProfile
    var size: CGFloat = 26

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(profile.classColor.opacity(0.22))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: profile.classSymbol)
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundColor(profile.classColor)
                )
                .overlay(
                    Circle().stroke(profile.faction.isEmpty ? profile.classColor : profile.factionColor, lineWidth: 1.75)
                )

            if profile.level > 0 {
                Text("\(profile.level)")
                    .font(.system(size: max(8, size * 0.32), weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 3)
                    .background(Color(red: 1.0, green: 0.82, blue: 0.25))
                    .clipShape(Capsule())
                    .offset(x: 3, y: 2)
            }
        }
    }
}

struct CompanionAvatarView: View {
    var symbol: String = "hourglass.circle.fill"
    var size: CGFloat = 26

    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color.cyan.opacity(0.35), Color.purple.opacity(0.35)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.56))
                    .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
            )
            .overlay(
                Circle().stroke(Color(red: 1.0, green: 0.84, blue: 0.35).opacity(0.8), lineWidth: 1.5)
            )
    }
}

struct OverlayView: View {
    @ObservedObject var state: CompanionState

    private var showChrome: Bool {
        !state.config.minimalInGame
            || state.showSettings
            || !state.isWoWActive
            || state.isHoveringOverlay
            || !state.draftQuestion.isEmpty
            || state.pendingImageBase64 != nil
            || state.entries.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if showChrome {
                HStack(spacing: 8) {
                HStack(spacing: 6) {
                    CharacterAvatarView(profile: state.character, size: 24)
                    Menu {
                        if !state.availableCharacters.isEmpty {
                            ForEach(state.availableCharacters, id: \.name) { char in
                                Button(char.name) {
                                    state.selectCharacter(char)
                                }
                            }
                            Divider()
                        }
                        Button("Refresh from WoW (WTF)") {
                            state.refreshCharacterFromWTF()
                        }
                        Button("Reset to Adventurer") {
                            state.resetCharacter()
                        }
                    } label: {
                        Text(state.character.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(state.character.classColor)
                            .lineLimit(1)
                        if !state.character.zone.isEmpty {
                            Text("• \(state.character.zone)")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .background(WindowDragArea())

                Button {
                    state.toggleWatching()
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(!state.isWatching ? Color.orange : (state.isWoWRunning ? Color.green : Color.gray))
                            .frame(width: 7, height: 7)
                        Text(!state.isWatching ? "Paused" : (state.isWoWRunning ? "WoW Live" : "WoW Offline"))
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .help(!state.isWatching ? "Resume log watcher" : (state.isWoWRunning ? "WoW running — watching chat log (click to pause)" : "WoW not running — watcher armed (click to pause)"))

                WindowDragArea()
                    .frame(minWidth: 8, maxHeight: 22)

                Button {
                    state.toggleClickThrough()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: state.isClickThrough ? "lock.fill" : "lock.open")
                            .foregroundColor(state.isClickThrough ? .orange : .secondary)
                        if state.isClickThrough {
                            Text("⌘⇧L")
                                .font(.caption2)
                                .foregroundColor(.orange)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(state.isClickThrough ? "Click-through ON (⌘⇧L or menu bar to unlock)" : "Enable click-through mode (⌘⇧L)")

                Button {
                    state.showSettings.toggle()
                } label: {
                    Image(systemName: state.showSettings ? "bubble.left.and.bubble.right" : "gearshape")
                        .foregroundColor(state.showSettings ? .cyan : .secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                .help(state.showSettings ? "Back to chat (⌘,)" : "Settings (⌘,)")

                Button {
                    state.setOverlayVisible(false)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide overlay")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.35))

                Divider().overlay(Color.white.opacity(0.12))
            }

            if state.showSettings {
                SettingsView(state: state)
            } else {
                chatContent
            }
        }
        .background(
            ZStack {
                Color.black.opacity(showChrome ? 0.55 : 0.28)
                if showChrome {
                    Rectangle().fill(.ultraThinMaterial)
                }
            }
        )
        .opacity((!state.config.opacityOnlyInWoW || state.isWoWActive) && !state.isHoveringOverlay ? state.config.opacity : 1.0)
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(showChrome ? 0.15 : 0.05), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            if showChrome {
                ZStack {
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundColor(.white.opacity(0.28))
                        .rotationEffect(.degrees(90))
                    WindowResizeGrip()
                }
                .frame(width: 14, height: 14)
                .padding(3)
                .help("Drag to resize")
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                state.isHoveringOverlay = hovering
            }
        }
    }

    @ViewBuilder
    private var chatContent: some View {
        if showChrome {
            HStack(spacing: 8) {
            if state.isRenamingChat {
                TextField("Chat title...", text: $state.renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .frame(maxWidth: 190)
                    .onSubmit { state.commitRenameActiveSession() }

                Button {
                    state.commitRenameActiveSession()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                .buttonStyle(.plain)

                Button {
                    state.isRenamingChat = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(state.sessions) { session in
                        Button {
                            state.selectSession(session.id)
                        } label: {
                            HStack {
                                Text(session.title)
                                if session.id == state.activeSessionID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Rename Chat...") {
                        state.beginRenameActiveSession()
                    }
                    if state.sessions.count > 1 {
                        Button("Delete Current Chat", role: .destructive) {
                            state.deleteActiveSession()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.caption2)
                        Text(state.activeSession.title)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)

                Button {
                    state.newChat()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.caption)
                        .foregroundColor(.cyan)
                }
                .buttonStyle(.plain)
                .help("New chat session")
            }

            Spacer()

            if !state.entries.isEmpty {
                Text("~\(state.estimatedTokens) tok")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.5))
            }
            if state.entries.count > 2 {
                Button {
                    state.compactMemory()
                } label: {
                    Text(state.isCompacting ? "Compacting..." : "Compact")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.cyan)
                }
                .buttonStyle(.plain)
                .disabled(state.isCompacting)
            }
            if !state.entries.isEmpty {
                Button {
                    state.clearHistory()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear chat history & memory")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.2))

        Divider().overlay(Color.white.opacity(0.08))
        }

        if state.entries.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                CompanionAvatarView(symbol: state.config.companionIcon, size: 42)
                Text("Ask \(state.config.companionName.isEmpty ? "Chromie" : state.config.companionName) anything")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white.opacity(0.9))
                Text("Type in the Chromie WoW tab, use /ask, or snap a screenshot below")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if !state.activeSession.summary.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Button {
                                    state.showMemorySummary.toggle()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "brain.head.profile")
                                            .font(.caption2)
                                            .foregroundColor(.cyan)
                                        Text("Memory Summary")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.cyan)
                                        Spacer()
                                        Image(systemName: state.showMemorySummary ? "chevron.up" : "chevron.down")
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.5))
                                    }
                                }
                                .buttonStyle(.plain)
                                if state.showMemorySummary {
                                    Text(state.activeSession.summary)
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.75))
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(8)
                            .background(Color.cyan.opacity(0.08))
                            .cornerRadius(8)
                        }
                        ForEach(state.entries) { entry in
                            VStack(alignment: .leading, spacing: 8) {
                                // Player message
                                HStack(alignment: .top, spacing: 8) {
                                    CharacterAvatarView(profile: state.character, size: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(state.character.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(state.character.classColor)
                                            if !state.character.summaryLabel.isEmpty {
                                                Text(state.character.summaryLabel)
                                                    .font(.caption2)
                                                    .foregroundColor(state.character.factionColor.opacity(0.85))
                                            }
                                            if entry.hasScreenshot {
                                                Label("Snap", systemImage: "camera.fill")
                                                    .font(.caption2)
                                                    .foregroundColor(.cyan)
                                            }
                                        }
                                        Text(entry.question)
                                            .font(.system(size: 13 * state.config.fontScale))
                                            .foregroundColor(.white)
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.white.opacity(0.05))
                                .cornerRadius(8)

                                // Companion response
                                HStack(alignment: .top, spacing: 8) {
                                    CompanionAvatarView(symbol: state.config.companionIcon, size: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(state.config.companionName.isEmpty ? "Chromie" : state.config.companionName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                                            Spacer()
                                            if !entry.isLoading && !entry.answer.isEmpty && !entry.answer.hasPrefix("_Running ") {
                                                Button {
                                                    state.toggleSpeak(entry: entry)
                                                } label: {
                                                    Image(systemName: state.speakingEntryID == entry.id ? "stop.circle.fill" : "speaker.wave.2")
                                                        .font(.caption2)
                                                        .foregroundColor(state.speakingEntryID == entry.id ? .orange : .white.opacity(0.45))
                                                }
                                                .buttonStyle(.plain)
                                                .help(state.speakingEntryID == entry.id ? "Stop speaking" : "Read aloud")
                                            }
                                        }
                                        if entry.isLoading {
                                            HStack(spacing: 6) {
                                                ProgressView().scaleEffect(0.6)
                                                Text("Thinking...")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                            }
                                        } else {
                                            MarkdownBlocksView(text: entry.answer, fontScale: state.config.fontScale)
                                                .environment(\.openURL, OpenURLAction { url in
                                                    guard url.scheme == "chromie-way" else { return .systemAction }
                                                    let pair = url.absoluteString.replacingOccurrences(of: "chromie-way:", with: "")
                                                    let parts = pair.split(separator: ",")
                                                    guard parts.count == 2 else { return .systemAction }
                                                    state.copyWay(
                                                        x: parts[0].trimmingCharacters(in: .whitespaces),
                                                        y: parts[1].trimmingCharacters(in: .whitespaces)
                                                    )
                                                    return .handled
                                                })

                                            if let copied = state.copiedWayLabel {
                                                Label("Copied \(copied)", systemImage: "mappin.and.ellipse")
                                                    .font(.caption2)
                                                    .foregroundColor(.green)
                                            }

                                            if !entry.provider.isEmpty {
                                                Text(entry.provider)
                                                    .font(.caption2)
                                                    .foregroundColor(.white.opacity(0.5))
                                            }
                                        }
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.cyan.opacity(0.06))
                                .cornerRadius(8)
                            }
                            .id(entry.id)
                        }
                    }
                    .background(SlimScrollbars())
                    .padding(10)
                    .padding(.bottom, (state.entries.count > 1 && showChrome) ? 26 : 0)
                }
                .onAppear {
                    state.focusedEntryIndex = state.entries.count - 1
                    if let last = state.entries.last {
                        DispatchQueue.main.async {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: state.activeSessionID) {
                    state.focusedEntryIndex = state.entries.count - 1
                    if let last = state.entries.last {
                        DispatchQueue.main.async {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: state.entries.count) {
                    state.focusedEntryIndex = state.entries.count - 1
                    if let last = state.entries.last {
                        withAnimation {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: state.entries.last?.answer) {
                    if let last = state.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if state.entries.count > 1 && showChrome {
                        TurnJumperPill(
                            entries: state.entries,
                            focusedIndex: $state.focusedEntryIndex,
                            proxy: proxy
                        )
                    }
                }
            }
        }

        if showChrome {
            Divider().overlay(Color.white.opacity(0.12))

        if state.draftQuestion.hasPrefix("/") && !state.draftQuestion.contains(" ") {
            let query = state.draftQuestion.lowercased()
            let matches = SlashCommandItem.all.filter { $0.cmd.hasPrefix(query) }
            if !matches.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { item in
                        Button {
                            if item.cmd == "/rename" || item.cmd == "/style" {
                                state.draftQuestion = item.cmd + " "
                            } else {
                                state.draftQuestion = item.cmd
                                state.sendDraft()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(item.usage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.cyan)
                                Spacer()
                                Text(item.description)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.65))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.45))
                Divider().overlay(Color.white.opacity(0.12))
            }
        }

        if let img = state.pendingImage {
            HStack(spacing: 8) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 48, height: 32)
                    .clipped()
                    .cornerRadius(4)
                Text("Screenshot attached")
                    .font(.caption)
                    .foregroundColor(.cyan)
                Spacer()
                Button {
                    state.clearPendingImage()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.3))
        }

        HStack(spacing: 6) {
            Button {
                state.snapScreenshot()
            } label: {
                Image(systemName: "camera.fill")
                    .foregroundColor(.cyan)
            }
            .buttonStyle(.plain)
            .help("Snap WoW window (or region)")

            TextField(
                "",
                text: $state.draftQuestion,
                prompt: Text("Ask directly...").foregroundColor(.white.opacity(0.55))
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.38))
            .cornerRadius(6)
            .onSubmit { state.sendDraft() }

            Button("Ask") {
                state.sendDraft()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(
                state.draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && state.pendingImageBase64 == nil
            )
        }
        .padding(.leading, 8)
        .padding(.trailing, 20)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.25))
        }
    }

    private func markdownText(_ raw: String) -> AttributedString {
        MarkdownBlocksView.inlineAttributed(raw)
    }
}

private struct TurnJumperPill: View {
    let entries: [QAEntry]
    @Binding var focusedIndex: Int
    let proxy: ScrollViewProxy

    var body: some View {
        let count = entries.count
        let current = min(max(0, focusedIndex < 0 ? count - 1 : focusedIndex), count - 1)
        HStack(spacing: 4) {
            Button {
                let next = max(0, current - 1)
                focusedIndex = next
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(entries[next].id, anchor: .top)
                }
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(current == 0)
            .opacity(current == 0 ? 0.35 : 0.9)
            .help("Jump to previous turn")

            Text("\(current + 1)/\(count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.65))

            Button {
                let next = min(count - 1, current + 1)
                focusedIndex = next
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(entries[next].id, anchor: next == count - 1 ? .bottom : .top)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(current >= count - 1)
            .opacity(current >= count - 1 ? 0.35 : 0.9)
            .help("Jump to next turn")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial)
        .background(Color.black.opacity(0.45))
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .padding(8)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: Notification.Name("ChromieReopen"), object: nil)
        return true
    }
}

/// Thins the enclosing AppKit scroll view's scroller (system "Always show" bars
/// are the chunky legacy style; the overlay style matches modern macOS).
struct SlimScrollbars: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply(toSuperviews())
        }

        private func toSuperviews() -> NSScrollView? {
            var view: NSView? = superview
            while let current = view {
                if let scrollView = current as? NSScrollView { return scrollView }
                view = current.superview
            }
            return nil
        }

        private func apply(_ scrollView: NSScrollView?) {
            guard let scrollView else { return }
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            scrollView.verticalScroller?.controlSize = .small
            scrollView.horizontalScroller?.controlSize = .small
        }
    }
}

@main
struct ChromieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var state = CompanionState()

    var body: some Scene {
        MenuBarExtra("Chromie", systemImage: "hourglass.circle.fill") {
            Button(state.shouldShowOverlay ? "Hide Overlay (⌘⇧B)" : "Show Overlay (⌘⇧B)") {
                state.toggleOverlay()
            }
            Button(state.isWatching ? "Pause Log Watcher" : "Start Log Watcher") {
                state.toggleWatching()
            }
            Button(state.isClickThrough ? "Disable Click-Through (⌘⇧L)" : "Enable Click-Through (⌘⇧L)") {
                state.toggleClickThrough()
            }
            Button("Snap Screenshot") {
                state.snapScreenshot()
            }
            Button("Settings...") {
                state.showSettings = true
                state.setOverlayVisible(true)
            }
            Button("New Chat") {
                state.newChat()
                state.isPinnedVisible = true
                state.setOverlayVisible(true)
            }
            Divider()
            Button("Clear History") {
                state.clearHistory()
            }
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
