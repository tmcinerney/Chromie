import AppKit
import AVFoundation
import Combine
import Speech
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
    @Published var isCollapsed: Bool = false
    @Published var isRecordingVoice: Bool = false
    @Published var voiceStatus: String?
    @Published var wowClients: [WoWClient] = []
    @Published var addonNotice: String?
    @Published var pendingAddonRemoval: WoWClient?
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
    @Published var micPermission: String = CompanionState.micStatus()
    @Published var speechPermission: String = CompanionState.speechStatus()
    @Published var pixelBridgeStatus: String = "Idle"
    @Published var speakingEntryID: UUID?
    @Published var copiedWayLabel: String?
    @Published var copiedWayEntry: UUID?
    @Published var config: CompanionConfig = .load() {
        didSet {
            config.save()
            applyOverlayVisibility()
        }
    }

    private var watcher: LogWatcher?
    private var pixelWatcher: PixelBridgeWatcher?
    private var wtfWatcher: PathWatcher?
    private var logsWatcher: PathWatcher?
    private var hotkeyManager: HotkeyManager?
    private var panel: FloatingPanel?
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
        MemoryFiles.ensure()
        MemoryFiles.syncSessions(MemoryStore.load().sessions)
        speechInput.$isRecording
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.isRecordingVoice = $0 }
            .store(in: &speechCancellables)
        speechInput.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.voiceStatus = $0 }
            .store(in: &speechCancellables)
        wowClients = AddonInstaller.detectedClients()
        speechInput.onPartial = { [weak self] text in
            guard let self else { return }
            self.draftQuestion = Self.joinDictation(base: self.voiceBaseText, addition: text)
        }
        speechInput.onTranscript = { [weak self] text in
            guard let self else { return }
            self.draftQuestion = Self.joinDictation(base: self.voiceBaseText, addition: text)
            if self.config.sttAutoSend {
                self.sendDraft()
            } else {
                self.voiceStatus = "Transcribed — review, then press Ask."
            }
        }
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
            onToggleLock: { [weak self] in self?.toggleClickThrough() },
            onToggleVoice: { [weak self] in self?.toggleVoiceInput() }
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

    private var expandedHeight: CGFloat?
    let speechInput = SpeechInput()
    private var voiceBaseText = ""
    private var speechCancellables = Set<AnyCancellable>()

    func refreshWoWClients() {
        wowClients = AddonInstaller.detectedClients()
        addonNotice = wowClients.isEmpty ? "No World of Warcraft installs detected." : nil
    }

    func installAddon(_ client: WoWClient) {
        do {
            let version = try AddonInstaller.install(client)
            let enabled = (try? AddonInstaller.enableForAllCharacters(client)) ?? 0
            addonNotice = "Installed Chromie \(version) in \(client.name)" + (enabled > 0 ? " (enabled for \(enabled) character(s))" : "")
        } catch {
            addonNotice = "Install failed: \(error.localizedDescription)"
        }
    }

    func removeAddon(_ client: WoWClient, deleteSavedVariables: Bool) {
        do {
            let removed = try AddonInstaller.remove(client, deleteSavedVariables: deleteSavedVariables)
            addonNotice = removed ? "Removed Chromie from \(client.name)." : "Nothing to remove in \(client.name)."
        } catch {
            addonNotice = "Remove failed: \(error.localizedDescription)"
        }
    }

    func toggleVoiceInput() {
        if !speechInput.isRecording {
            voiceBaseText = draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        Task { @MainActor in
            speechInput.toggle(config: config)
        }
    }

    private static func joinDictation(base: String, addition: String) -> String {
        let add = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !add.isEmpty else { return base }
        guard !base.isEmpty else { return add }
        return base + " " + add
    }

    func toggleCollapsed() {
        guard let panel else {
            isCollapsed.toggle()
            return
        }
        let collapsedHeight = Chrome.headerHeight + 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isCollapsed.toggle() }

        // Resize instantly: animating an NSPanel while SwiftUI swaps its content
        // produced a visible pre-jump. The content swap is the animation.
        let target = isCollapsed ? collapsedHeight : max(expandedHeight ?? 490, 280)
        if !isCollapsed { expandedHeight = nil } else { expandedHeight = max(panel.frame.height, 280) }

        panel.minSize.height = isCollapsed ? collapsedHeight : 280
        FloatingPanel.suppressFrameSave = true
        var frame = panel.frame
        frame.origin.y = frame.maxY - target
        frame.size.height = target
        panel.setFrame(frame, display: true)
        FloatingPanel.suppressFrameSave = false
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
            wtfWatcher?.stop()
            wtfWatcher = nil
            logsWatcher?.stop()
            logsWatcher = nil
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
        wtfWatcher?.stop()
        wtfWatcher = nil
        logsWatcher?.stop()
        logsWatcher = nil
        pixelWatcher?.stop()
        pixelWatcher = nil
        if isWatching {
            startWatcher()
        }
    }

    static func micStatus() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "Granted"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }

    static func speechStatus() -> String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "Granted"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }

    func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor in self?.micPermission = Self.micStatus() }
        }
    }

    func requestSpeechPermission() {
        SFSpeechRecognizer.requestAuthorization { [weak self] _ in
            Task { @MainActor in self?.speechPermission = Self.speechStatus() }
        }
    }

    func refreshPermissions() {
        let wasGranted = hasScreenPermission
        hasScreenPermission = ScreenCapture.hasPermission()
        micPermission = Self.micStatus()
        speechPermission = Self.speechStatus()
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
        // Speak from the authoritative entry in the current session; a stale
        // SwiftUI view can otherwise hand us text from a previous session.
        guard let current = entries.first(where: { $0.id == entry.id }) else { return }
        testVoiceEngine?.stop()
        let targetID = current.id
        speakingEntryID = targetID
        speechQueue.replaceAndSpeak(current.answer, config: config) { [weak self] in
            if self?.speakingEntryID == targetID {
                self?.speakingEntryID = nil
            }
        }
    }

    func copyWay(x: String, y: String, entryID: UUID? = nil) {
        let cmd = "/way \(x) \(y)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedWayLabel = cmd
        copiedWayEntry = entryID
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            if self?.copiedWayLabel == cmd {
                self?.copiedWayLabel = nil
                self?.copiedWayEntry = nil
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
            // The addon never writes the marker to chat, so a chat-log match means
            // another player typed it: opt-in only, to avoid prompt injection.
            guard let self, self.config.allowChatLogAsks else { return }
            self.handleIncomingPayload(payload)
        }
        logWatcher.start()
        watcher = logWatcher

        // Chat log appends → tail immediately instead of every 250 ms.
        let logsWatcher = PathWatcher(paths: [logURL.deletingLastPathComponent().path]) { [weak self] in
            self?.watcher?.pollNow()
        }
        logsWatcher.start()
        self.logsWatcher = logsWatcher

        // SavedVariables writes (login, /rl, logout) → refresh character + policy state.
        if let accountRoot = MemoryStore.wtfAccountRoot(logPath: config.logPath) {
            let wtfWatcher = PathWatcher(paths: [accountRoot.path]) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if self.config.autoRefreshCharacter { self.refreshCharacterFromWTF() }
                    self.isWoWRunning = CompanionState.checkWoWRunning()
                    self.isWoWActive = CompanionState.checkWoWActive()
                    self.applyOverlayVisibility()
                }
            }
            wtfWatcher.start()
            self.wtfWatcher = wtfWatcher
        }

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
                       !partial.hasPrefix("_"),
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
                if activeConfig.ttsAutoSpeak,
                   !answer.hasPrefix("_"),
                   !answer.contains("Exceeded maximum tool-call") {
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

