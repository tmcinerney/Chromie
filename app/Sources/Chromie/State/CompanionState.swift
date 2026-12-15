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
        SlashCommandItem(cmd: "/new",     usage: "/new",             description: "Start a new chat session"),
        SlashCommandItem(cmd: "/rename",  usage: "/rename <title>",  description: "Rename current chat"),
        SlashCommandItem(cmd: "/compact", usage: "/compact",         description: "Compact conversation memory"),
        SlashCommandItem(cmd: "/snap",    usage: "/snap",            description: "Capture WoW screenshot"),
        SlashCommandItem(cmd: "/style",   usage: "/style <mode>",    description: "brief | normal | detailed"),
        SlashCommandItem(cmd: "/clear",   usage: "/clear",           description: "Clear current chat"),
        SlashCommandItem(cmd: "/help",    usage: "/help",            description: "List all commands"),
    ]
}


@MainActor
final class CompanionState: ObservableObject {
    var allSlashCommands: [SlashCommandItem] {
        let custom = config.customCommands.compactMap { item -> SlashCommandItem? in
            let cmd = item.normalizedCommand
            guard !cmd.isEmpty else { return nil }
            let usage = item.usage
            let preview = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            return SlashCommandItem(cmd: cmd, usage: usage, description: preview)
        }
        return SlashCommandItem.all + custom
    }
    @Published var sessions: [ChatSession] = []
    @Published var activeSessionID: UUID = UUID()
    @Published var character: CharacterProfile = CharacterProfile() {
        didSet {
            guard didFinishInit else { return }
            if MemoryFiles.characterKey(for: oldValue) != MemoryFiles.characterKey(for: character), liveCallState.isActive {
                stopLiveCall()
            }
            integrationManager.memory.character = character
            integrationManager.reminders.character = character
            integrationManager.history.character = character
            reminders = []
            refreshReminders()
        }
    }
    @Published var reminders: [ChromieReminder] = []
    @Published var reminderError: String?
    @Published var reminderNow = Date()
    @Published var availableCharacters: [CharacterProfile] = []
    @Published var isVisible: Bool = true
    @Published var isWatching: Bool = true
    @Published var isWoWRunning: Bool = CompanionState.checkWoWRunning()
    @Published var isWoWActive: Bool = CompanionState.checkWoWActive()
    @Published var isClickThrough: Bool = false
    @Published var showSettings: Bool = false
    @Published var memoryReviewChatID: UUID?
    @Published var historySaveFailed = false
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
    @Published var isTestingDictation: Bool = false
    @Published var isTranscribingDictation: Bool = false
    @Published var dictationTestResult: String?
    @Published var dictationTestSuccess: Bool = false
    @Published var showVoiceBrowser: Bool = false
    @Published var isFetchingVoices: Bool = false
    @Published var availableTTSVoices: [TTSVoiceOption] = TTSVoiceCatalog.classicGeminiVoices
    @Published var ttsVoiceCatalogNote: String?
    @Published var ttsVoiceSearch: String = ""
    @Published var discoveredChatModels: [String] = []
    @Published var isFetchingChatModels: Bool = false
    @Published var chatModelsNote: String?
    @Published var discoveredTTSModels: [String] = []
    @Published var isFetchingTTSModels: Bool = false
    @Published var ttsModelsNote: String?
    @Published var discoveredSTTModels: [String] = []
    @Published var isFetchingSTTModels: Bool = false
    @Published var isTestingLive: Bool = false
    @Published var liveTestResult: String?
    @Published var liveTestSuccess: Bool = false
    @Published var audioInputDevices: [AudioInputDevice] = AudioInputHelper.listInputDevices()
    @Published var isTestingMic: Bool = false
    @Published var micTestResult: String?
    @Published var micTestSuccess: Bool = false
    @Published var sttModelsNote: String?
    @Published var discoveredWhisperModels: [URL] = LocalSpeechModels.discoverWhisperModels()
    @Published var whisperCLIPath: String? = SpeechInput.findWhisperCLI()
    @Published var parakeetInstalled: Bool = LocalSpeechModels.isParakeetInstalled()
    @Published var isDownloadingSpeechModel: Bool = false
    @Published var speechModelDownloadNote: String?
    @Published var liveCallState: LiveCallState = .idle
    @Published var isLiveMicMuted: Bool = false
    @Published var discoveredLiveModels: [String] = []
    @Published var isFetchingLiveModels: Bool = false
    @Published var liveModelsNote: String?
    @Published var hasScreenPermission: Bool = ScreenCapture.hasPermission()
    @Published var micPermission: String = CompanionState.micStatus()
    @Published var speechPermission: String = CompanionState.speechStatus()
    @Published var pixelBridgeStatus: String = "Idle"
    @Published var speakingEntryID: UUID?
    @Published var copiedWayLabel: String?
    @Published var copiedWayEntry: UUID?
    @Published var config: CompanionConfig {
        didSet {
            guard didFinishInit else { return }
            config.save()
            applyOverlayVisibility()
            if oldValue.customCommands.map(\.normalizedCommand) != config.customCommands.map(\.normalizedCommand)
                || oldValue.wowRoot != config.wowRoot {
                syncAddonCommands()
            }
            if oldValue.dictationShortcut != config.dictationShortcut
                || oldValue.liveCallShortcut != config.liveCallShortcut
                || oldValue.overlayShortcut != config.overlayShortcut
                || oldValue.lockShortcut != config.lockShortcut {
                registerHotkeys()
            }
        }
    }

    let integrationManager = IntegrationManager()
    private var didFinishInit = false
    private var pixelWatcher: PixelBridgeWatcher?
    private var wtfWatcher: PathWatcher?
    private var hotkeyManager: HotkeyManager?
    private var panel: FloatingPanel?
    private let speechQueue = SpeechQueue()
    private var testVoiceEngine: (any TTSEngine)?
    private var testVoiceProvider: TTSProvider?
    private var speechRewriteTask: Task<Void, Never>?
    private var copyWayTask: Task<Void, Never>?
    private var liveEntryID: UUID?
    private var liveSessionID: UUID?
    private var centerObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var reminderTimer: AnyCancellable?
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
        let mem = MemoryStore.load()
        MemoryFiles.retireTranscriptMirrors()
        self.sessions = mem.sessions
        self.activeSessionID = mem.activeSessionID ?? mem.sessions.first?.id ?? UUID()
        let initialConfig = CompanionConfig.load()
        self.config = initialConfig
        self.didFinishInit = true

        speechInput.$isRecording
            .sink { [weak self] in self?.isRecordingVoice = $0 }
            .store(in: &speechCancellables)
        speechInput.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.voiceStatus = $0 }
            .store(in: &speechCancellables)
        speechInput.$isTranscribing
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.isTranscribingDictation = $0 }
            .store(in: &speechCancellables)
        wowClients = AddonInstaller.detectedClients()
        syncAddonCommands()
        speechInput.onPartial = { [weak self] text in
            guard let self else { return }
            if self.isTestingDictation {
                self.dictationTestResult = "Listening: \(text)"
            } else {
                self.draftQuestion = Self.joinDictation(base: self.voiceBaseText, addition: text)
            }
        }
        speechInput.onTranscript = { [weak self] text in
            guard let self else { return }
            if self.isTestingDictation {
                self.isTestingDictation = false
                self.dictationTestSuccess = true
                let elapsed: String
                if let start = self.dictationTestStart {
                    elapsed = " (\(Int(Date().timeIntervalSince(start) * 1000))ms)"
                } else {
                    elapsed = ""
                }
                self.dictationTestStart = nil
                self.dictationTestResult = "✓ \(self.config.sttProvider.label)\(elapsed): \"\(text)\""
            } else {
                self.draftQuestion = Self.joinDictation(base: self.voiceBaseText, addition: text)
                if self.config.sttAutoSend {
                    self.sendDraft()
                } else {
                    self.voiceStatus = "Transcribed — review, then press Ask."
                }
            }
        }
        speechInput.onError = { [weak self] message in
            guard let self, self.isTestingDictation else { return }
            self.isTestingDictation = false
            self.dictationTestStart = nil
            self.dictationTestSuccess = false
            self.dictationTestResult = "✗ \(message)"
        }
        liveSession.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.liveCallState = $0 }
            .store(in: &speechCancellables)
        liveSession.$isMuted
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.isLiveMicMuted = $0 }
            .store(in: &speechCancellables)
        liveSession.onUserTranscript = { [weak self] delta, replace in
            self?.appendLiveTranscript(isUser: true, delta: delta, replace: replace)
        }
        liveSession.onModelTranscript = { [weak self] delta in
            self?.appendLiveTranscript(isUser: false, delta: delta)
        }
        liveSession.onTurnComplete = { [weak self] in
            self?.finishLiveTurn()
        }
        liveSession.onError = { [weak self] message in
            self?.voiceStatus = message
            self?.finishLiveTurn()
        }
        liveSession.onScreenshotCaptured = { [weak self] base64 in
            self?.attachScreenshotToActiveEntry(base64JPEG: base64)
        }
        NotificationCenter.default.addObserver(
            forName: .chromieScreenshotCaptured,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let base64 = note.object as? String else { return }
            Task { @MainActor in
                self?.attachScreenshotToActiveEntry(base64JPEG: base64)
            }
        }
        self.availableCharacters = MemoryStore.listCharactersFromWTF(wowRoot: initialConfig.wowRoot)
        self.character = MemoryStore.loadCharacterFromWTF(wowRoot: initialConfig.wowRoot) ?? mem.character
        integrationManager.memory.character = character
        integrationManager.reminders.character = character
        integrationManager.history.character = character
        refreshReminders()
        reminderTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { [weak self] now in
            self?.reminderNow = now
            self?.refreshReminders()
        }
        centerObservers.append(NotificationCenter.default.addObserver(
            forName: .chromieRemindersChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshReminders() }
        })
        integrationManager.refresh(wowRoot: initialConfig.wowRoot)
        startWatcher()
        let hk = HotkeyManager(
            onToggleOverlay: { [weak self] in self?.toggleOverlay() },
            onToggleLock: { [weak self] in self?.toggleClickThrough() },
            onDictationPress: { [weak self] in self?.handleDictationHotkeyPress() },
            onDictationRelease: { [weak self] in self?.handleDictationHotkeyRelease() },
            onToggleLiveCall: { [weak self] in self?.toggleLiveCall() }
        )
        hotkeyManager = hk
        registerHotkeys()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.applyOverlayVisibility()
        }

        centerObservers.append(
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
        )

        centerObservers.append(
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
        )

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isWoWRunning = CompanionState.checkWoWRunning() }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isWoWRunning = CompanionState.checkWoWRunning()
                    self?.isWoWActive = CompanionState.checkWoWActive()
                    self?.applyOverlayVisibility()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isWoWActive = CompanionState.checkWoWActive()
                    self?.applyOverlayVisibility()
                }
            }
        )
    }

    deinit {
        let centerObs = centerObservers
        let wsObs = workspaceObservers
        for token in centerObs { NotificationCenter.default.removeObserver(token) }
        for token in wsObs { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        hotkeyManager?.unregister()
        wtfWatcher?.stop()
        pixelWatcher?.stop()
    }

    static func checkWoWRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            WoWProcess.matches(name: app.localizedName, bundleID: app.bundleIdentifier)
        }
    }

    static func checkWoWActive() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        return WoWProcess.matches(name: app.localizedName, bundleID: app.bundleIdentifier)
    }

    func persistMemory() {
        let saved = MemoryStore.save(
            PersistedMemory(
                activeSessionID: activeSessionID,
                sessions: sessions,
                character: character
            )
        )
        let snapshotSessions = sessions
        let snapshotConfig = config
        let snapshotCharacterKey = MemoryFiles.characterKey(for: character)
        Task.detached(priority: .utility) {
            await ChatHistoryIndex.shared.scheduleSync(sessions: snapshotSessions, config: snapshotConfig, characterKey: snapshotCharacterKey)
        }
        historySaveFailed = !saved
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
        var updated = sessions
        updated.remove(at: idx)
        commitHistory(updated, activeID: updated[0].id)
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
    let liveSession = LiveVoiceSession()
    private var voiceBaseText = ""
    private var dictationTestStart: Date?
    private var speechCancellables = Set<AnyCancellable>()

    func refreshWoWClients() {
        wowClients = AddonInstaller.detectedClients()
        if !FileManager.default.fileExists(atPath: config.wowRoot.path), let client = wowClients.first {
            selectWoWClient(client.root)
        } else {
            integrationManager.refresh(wowRoot: config.wowRoot)
        }
        if wowClients.isEmpty {
            addonNotice = "No World of Warcraft installs detected."
        } else {
            syncAddonCommands()
        }
    }

    func selectWoWClient(_ root: URL) {
        guard root != config.wowRoot else { return }
        config.wowRoot = root
        restartWatcher()
        availableCharacters = MemoryStore.listCharactersFromWTF(wowRoot: root)
        character = MemoryStore.loadCharacterFromWTF(wowRoot: root) ?? CharacterProfile()
        integrationManager.refresh(wowRoot: root)
        persistMemory()
    }

    var wowConnectionStatus: String {
        if !isWatching { return "Paused" }
        if !hasScreenPermission { return "Screen Recording needed" }
        if !isWoWRunning { return "Waiting for WoW" }
        if pixelBridgeStatus.hasPrefix("Halted") { return "Screen capture unavailable" }
        if pixelBridgeStatus == "WoW window not visible" { return pixelBridgeStatus }
        return "Listening"
    }

    private func syncAddonCommands() {
        var clients = wowClients
        let root = config.wowRoot.standardizedFileURL
        if !clients.contains(where: { $0.root.standardizedFileURL == root }) {
            clients.append(WoWClient(id: root.path, root: root))
        }
        var changed = false
        var errors: [String] = []
        for client in clients {
            let toc = client.addonURL.appendingPathComponent("Chromie.toc")
            guard FileManager.default.fileExists(atPath: toc.path) else { continue }
            do {
                if try AddonInstaller.syncCustomCommands(config.customCommands, to: client) {
                    changed = true
                }
            } catch {
                errors.append("\(client.name): \(error.localizedDescription)")
            }
        }
        if !errors.isEmpty {
            addonNotice = "Custom command sync failed: " + errors.joined(separator: " ")
                + (changed ? " Reload WoW for successful updates." : "")
        } else if changed {
            addonNotice = "Custom commands synced. Use /reload in WoW to apply changes."
        } else if addonNotice?.hasPrefix("Custom command sync failed:") == true {
            addonNotice = nil
        }
    }

    func installAddon(_ client: WoWClient) {
        do {
            let version = try AddonInstaller.install(client, customCommands: config.customCommands)
            let enabled = (try? AddonInstaller.enableForAllCharacters(client)) ?? 0
            addonNotice = "Installed Chromie \(version) in \(client.name)" + (enabled > 0 ? " (enabled for \(enabled) character(s))" : "") + ". Use /reload in WoW to apply changes."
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


    func registerHotkeys() {
        hotkeyManager?.register(
            overlay: config.overlayShortcut,
            lock: config.lockShortcut,
            dictation: config.dictationShortcut,
            liveCall: config.liveCallShortcut
        )
    }

    func unregisterHotkeys() {
        hotkeyManager?.unregister()
    }

    func handleDictationHotkeyPress() {
        if liveCallState.isActive {
            stopLiveCall()
        }
        if isTestingDictation {
            speechInput.cancel()
            isTestingDictation = false
            dictationTestStart = nil
        }
        if config.dictationTriggerMode == .pushToTalk {
            if !speechInput.isRecording {
                voiceBaseText = draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
                speechInput.startDictation(config: config)
            }
        } else {
            toggleVoiceInput()
        }
    }

    func handleDictationHotkeyRelease() {
        guard config.dictationTriggerMode == .pushToTalk,
              !isTestingDictation,
              speechInput.isRecording else { return }
        speechInput.stopDictation(config: config)
    }
    func toggleVoiceInput() {
        if liveCallState.isActive {
            stopLiveCall()
        }
        if isTestingDictation {
            speechInput.cancel()
            isTestingDictation = false
            dictationTestStart = nil
        }
        if !speechInput.isRecording {
            voiceBaseText = draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        speechInput.toggle(config: config)
    }

    func testDictation() {
        if isTestingDictation && speechInput.isRecording {
            dictationTestStart = Date()
            dictationTestResult = "Transcribing…"
            speechInput.toggle(config: config)
            return
        }
        guard !speechInput.isRecording, !speechInput.isTranscribing else { return }
        isTestingDictation = true
        dictationTestSuccess = false
        dictationTestStart = nil
        dictationTestResult = "Listening — speak now, then click Stop."
        speechInput.toggle(config: config)
    }

    func cancelDictationTest() {
        guard isTestingDictation else { return }
        speechInput.cancel()
        isTestingDictation = false
        dictationTestStart = nil
        dictationTestResult = nil
    }

    func toggleLiveCall() {
        if liveCallState.isActive {
            stopLiveCall()
            return
        }
        if isTestingDictation {
            cancelDictationTest()
        }
        if speechInput.isRecording {
            speechInput.cancel()
        }
        speechRewriteTask?.cancel()
        speechRewriteTask = nil
        speechQueue.stop()
        testVoiceEngine?.stop()
        speakingEntryID = nil
        voiceStatus = nil
        liveEntryID = nil
        liveSessionID = activeSessionID
        let activeConfig = config
        let activeChar = character
        let activeIntegrations = integrationManager.snapshot(for: activeChar)
        let wowOnline = isWoWRunning
        var sessionContext = ""
        if let sIdx = activeSessionIndex {
            var ctxParts: [String] = []
            let key = MemoryFiles.characterKey(for: activeChar)
            if let key, sessions[sIdx].summaryCharacterKey == key, !sessions[sIdx].summary.isEmpty {
                ctxParts.append("Summary: \(sessions[sIdx].summary)")
            }
            let recent = sessions[sIdx].entries.filter { key != nil && $0.characterKey == key && !$0.isLoading && $0.provider != "Error" }.suffix(4)
            for item in recent {
                ctxParts.append("Player: \(item.question)\nChromie: \(item.answer)")
            }
            sessionContext = ctxParts.joined(separator: "\n")
        }
        Task { @MainActor [weak self] in
            await self?.liveSession.start(
                config: activeConfig,
                character: activeChar,
                integrations: activeIntegrations,

                isWoWRunning: wowOnline,
                sessionContext: sessionContext
            )
        }

    }

    func interruptLiveSpeech() {
        liveSession.interruptSpeech()
    }

    func stopLiveCall() {
        liveSession.stop()
        finishLiveTurn(force: true)
        voiceStatus = nil
    }

    func toggleLiveMute() {
        liveSession.toggleMute()
    }

    private func ensureLiveEntry(initialQuestion: String) -> (sessionIdx: Int, entryIdx: Int)? {
        if let sID = liveSessionID,
           let eID = liveEntryID,
           let sIdx = sessions.firstIndex(where: { $0.id == sID }),
           let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == eID }) {
            return (sIdx, eIdx)
        }
        if activeSessionIndex == nil {
            let fresh = ChatSession()
            sessions.insert(fresh, at: 0)
            activeSessionID = fresh.id
        }
        guard let sIdx = activeSessionIndex else { return nil }
        let modelTag = config.liveModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = modelTag.isEmpty ? "live" : "live:\(modelTag)"
        let entry = QAEntry(
            question: initialQuestion,
            context: "\(character.name) • Live",
            hasScreenshot: false,
            provider: label,
            answer: "",
            isLoading: true,
            characterKey: MemoryFiles.characterKey(for: character)
        )
        sessions[sIdx].entries.append(entry)
        if sessions[sIdx].title == "New Chat" && !initialQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = initialQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
            sessions[sIdx].title = trimmed.count > 34 ? String(trimmed.prefix(34)) + "…" : trimmed
        }
        sessions[sIdx].updatedAt = Date()
        liveSessionID = sessions[sIdx].id
        liveEntryID = entry.id
        return (sIdx, sessions[sIdx].entries.count - 1)
    }

    private func appendLiveTranscript(isUser: Bool, delta: String, replace: Bool = false) {
        if isUser {
            let trimmedDelta = delta.trimmingCharacters(in: .whitespacesAndNewlines)
            if liveEntryID == nil && trimmedDelta.isEmpty { return }
            if let sID = liveSessionID, let eID = liveEntryID,
               let sIdx = sessions.firstIndex(where: { $0.id == sID }),
               let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == eID }),
               !sessions[sIdx].entries[eIdx].answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finishLiveTurn(force: true)
            }
            guard let (sIdx, eIdx) = ensureLiveEntry(initialQuestion: "") else { return }
            let current = sessions[sIdx].entries[eIdx].question
            let updatedQ: String
            if replace || current == "(Voice)" {
                updatedQ = trimmedDelta.isEmpty ? current : trimmedDelta
            } else {
                updatedQ = current.isEmpty ? trimmedDelta : current + delta
            }
            let prev = sessions[sIdx].entries[eIdx]
            sessions[sIdx].entries[eIdx] = QAEntry(
                id: prev.id,
                question: updatedQ,
                context: prev.context,
                hasScreenshot: prev.hasScreenshot,
                screenshotPath: prev.screenshotPath,
                provider: prev.provider,
                answer: prev.answer,
                spokenAnswer: prev.spokenAnswer,
                isLoading: prev.isLoading,
                characterKey: prev.characterKey,
                timestamp: prev.timestamp
            )
            if sessions[sIdx].title == "New Chat", updatedQ != "(Voice)", updatedQ.count >= 12 {
                let trimmed = updatedQ.trimmingCharacters(in: .whitespacesAndNewlines)
                sessions[sIdx].title = trimmed.count > 34 ? String(trimmed.prefix(34)) + "…" : trimmed
            }
        } else {
            if liveEntryID == nil && delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return
            }
            guard let (sIdx, eIdx) = ensureLiveEntry(initialQuestion: "(Voice)") else { return }
            sessions[sIdx].entries[eIdx].answer += delta
            sessions[sIdx].entries[eIdx].isLoading = false
            sessions[sIdx].updatedAt = Date()
        }
    }

    private func finishLiveTurn(force: Bool = false) {
        if let sID = liveSessionID, let eID = liveEntryID,
           let sIdx = sessions.firstIndex(where: { $0.id == sID }),
           let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == eID }) {
            let trimmedQ = sessions[sIdx].entries[eIdx].question.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedA = sessions[sIdx].entries[eIdx].answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !force && trimmedA.isEmpty && !trimmedQ.isEmpty && trimmedQ != "(Voice)" {
                return
            }
            if trimmedA.isEmpty && (trimmedQ.isEmpty || trimmedQ == "(Voice)") {
                sessions[sIdx].entries.remove(at: eIdx)
                liveEntryID = nil
                persistMemory()
                return
            }
            sessions[sIdx].entries[eIdx].isLoading = false
            sessions[sIdx].entries[eIdx].answer = trimmedA
            sessions[sIdx].updatedAt = Date()
            persistMemory()
            let targetChars = sessions[sIdx].entries.suffix(6).reduce(0) { $0 + $1.question.count + $1.answer.count }
            let targetTokens = max(0, (sessions[sIdx].summary.count + targetChars) / 4)
            if targetTokens > 5500 && sessions[sIdx].entries.count > 5 {
                compactMemory(sessionID: sID)
            }
        }
        liveEntryID = nil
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
            wtfWatcher?.stop()
            wtfWatcher = nil
            pixelWatcher?.stop()
            pixelWatcher = nil
            isWatching = false
        } else {
            startWatcher()
            isWatching = true
        }
    }

    func restartWatcher() {
        wtfWatcher?.stop()
        wtfWatcher = nil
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

    var dueReminders: [ChromieReminder] {
        reminders.filter { $0.shouldTrigger(for: character, now: reminderNow) }
    }

    func refreshReminders() {
        do {
            reminders = try ReminderStore.loadAll(for: character).filter { !$0.isCompleted }
            reminderError = nil
        } catch {
            reminderError = "Could not load reminders: \(error.localizedDescription)"
        }
    }

    func completeReminder(_ reminder: ChromieReminder) {
        do {
            try ReminderStore.change(reminder.id.uuidString, profile: character, remove: false)
            refreshReminders()
        } catch {
            reminderError = "Could not complete reminder: \(error.localizedDescription)"
        }
    }

    func refreshCharacterFromWTF() {
        let discovered = MemoryStore.listCharactersFromWTF(wowRoot: config.wowRoot)
        if availableCharacters != discovered {
            availableCharacters = discovered
        }
        if let wtfChar = MemoryStore.loadCharacterFromWTF(wowRoot: config.wowRoot), wtfChar != character {
            character = wtfChar
            persistMemory()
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

    func toggleSpeak(entry: QAEntry) {
        if speakingEntryID == entry.id {
            speechRewriteTask?.cancel()
            speechRewriteTask = nil
            speechQueue.stop()
            testVoiceEngine?.stop()
            speakingEntryID = nil
            return
        }
        // Speak from the authoritative entry in the current session; a stale
        // SwiftUI view can otherwise hand us text from a previous session.
        guard let current = entries.first(where: { $0.id == entry.id }) else { return }
        speakReply(
            sessionID: activeSessionID,
            entryID: current.id,
            question: current.question,
            answer: current.answer,
            spokenAnswer: current.spokenAnswer,
            activeConfig: config
        )
    }

    private func speakReply(
        sessionID: UUID,
        entryID: UUID,
        question: String,
        answer: String,
        spokenAnswer: String?,
        activeConfig: CompanionConfig
    ) {
        speechRewriteTask?.cancel()
        speechRewriteTask = nil
        testVoiceEngine?.stop()
        speechQueue.stop()
        speakingEntryID = entryID

        if !activeConfig.ttsConversational {
            speechQueue.replaceAndSpeak(answer, config: activeConfig) { [weak self] in
                if self?.speakingEntryID == entryID {
                    self?.speakingEntryID = nil
                }
            }
            return
        }

        if let cached = spokenAnswer?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
            speechQueue.replaceAndSpeak(cached, config: activeConfig) { [weak self] in
                if self?.speakingEntryID == entryID {
                    self?.speakingEntryID = nil
                }
            }
            return
        }

        speechRewriteTask = Task { [weak self] in
            guard let self else { return }
            let rewritten: String
            if let fresh = try? await LLMClient.rewriteForSpeech(question: question, answer: answer, config: activeConfig),
               !fresh.isEmpty {
                rewritten = fresh
                self.cacheSpokenAnswer(sessionID: sessionID, entryID: entryID, spoken: fresh)
            } else {
                rewritten = answer
            }
            guard !Task.isCancelled, self.speakingEntryID == entryID else { return }
            self.speechRewriteTask = nil
            self.speechQueue.replaceAndSpeak(rewritten, config: activeConfig) { [weak self] in
                if self?.speakingEntryID == entryID {
                    self?.speakingEntryID = nil
                }
            }
        }
    }

    private func cacheSpokenAnswer(sessionID: UUID, entryID: UUID, spoken: String) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }),
              let eIdx = sessions[sIdx].entries.firstIndex(where: { $0.id == entryID }) else { return }
        sessions[sIdx].entries[eIdx].spokenAnswer = spoken
        persistMemory()
    }

    func copyWay(x: String, y: String, entryID: UUID? = nil) {
        let cmd = "/way \(x) \(y)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedWayLabel = cmd
        copiedWayEntry = entryID
        copyWayTask?.cancel()
        copyWayTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if self?.copiedWayLabel == cmd {
                self?.copiedWayLabel = nil
                self?.copiedWayEntry = nil
            }
        }
    }

    func clearHistory() {
        guard let idx = activeSessionIndex else { return }
        var updated = sessions
        let newChat = ChatSession()
        updated[idx] = newChat
        commitHistory(updated, activeID: newChat.id)
    }

    private func commitHistory(_ updated: [ChatSession], activeID: UUID) {
        guard MemoryStore.save(.init(activeSessionID: activeID, sessions: updated, character: character)) else {
            historySaveFailed = true
            return
        }
        historySaveFailed = false
        sessions = updated
        activeSessionID = activeID
    }

    private func startWatcher() {
        // SavedVariables writes (login, /rl, logout) → refresh character + policy state.
        if let accountRoot = MemoryStore.wtfAccountRoot(config.wowRoot) {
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
                guard let self else { return }
                if payload.hasPrefix("[ChromieSync] ") {
                    self.handleSyncPayload(String(payload.dropFirst("[ChromieSync] ".count)), appendQuests: false)
                } else if payload.hasPrefix("[ChromieSync+] ") {
                    self.handleSyncPayload(String(payload.dropFirst("[ChromieSync+] ".count)), appendQuests: true)
                } else if !payload.hasPrefix("[ChromieSync") {
                    self.handleIncomingPayload(payload.replacingOccurrences(of: "[ChromieAsk] ", with: ""))
                }
            },
            onStatus: { [weak self] status in
                self?.pixelBridgeStatus = status
            }
        )
        pWatcher.start()
        pixelWatcher = pWatcher
    }

    func handleSyncPayload(_ payload: String, appendQuests: Bool = false) {
        if appendQuests {
            let extra = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extra.isEmpty else { return }
            var updated = character
            let current = (updated.quests ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !current.contains(extra) {
                updated.quests = current.isEmpty ? extra : "\(current), \(extra)"
                character = updated
                persistMemory()
            }
            return
        }
        let parts = payload.components(separatedBy: " :: Quests: ")
        let (context, realm) = Self.contextAndRealm(parts[0])
        if var merged = CharacterProfile.parse(from: context) {
            merged.realm = realm
            if let key = MemoryFiles.characterKey(for: merged), key == MemoryFiles.characterKey(for: character) {
                if merged.race.isEmpty { merged.race = character.race }
                if merged.faction.isEmpty { merged.faction = character.faction }
                if merged.className == "Warrior" && !character.className.isEmpty && !context.contains("Warrior") {
                    merged.className = character.className
                    merged.classFile = character.classFile
                }
                merged.quests = character.quests
            }
            if parts.count > 1, !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                merged.quests = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if merged != character {
                character = merged
                persistMemory()
            }
        }
    }

    private static func contextAndRealm(_ context: String) -> (String, String?) {
        var realm: String?
        let fields = context.components(separatedBy: " :: ").filter { field in
            guard field.hasPrefix("Realm: ") else { return true }
            let value = String(field.dropFirst("Realm: ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            realm = value.isEmpty ? nil : value
            return false
        }
        return (fields.joined(separator: " :: "), realm)
    }

    func handleIncomingPayload(_ payload: String) {
        if payload.hasPrefix("[ChromieSync") { return }
        let sep = payload.contains(" :: Q: ") ? " :: Q: " : " | Q: "
        let context: String
        let question: String
        if let sepRange = payload.range(of: sep) {
            context = String(payload[..<sepRange.lowerBound])
            question = String(payload[sepRange.upperBound...])
        } else {
            context = "In-Game"
            question = payload
        }

        let ctxParts = context.components(separatedBy: " :: Quests: ")
        let (characterContext, realm) = Self.contextAndRealm(ctxParts[0])
        if var merged = CharacterProfile.parse(from: characterContext) {
            merged.realm = realm
            if let key = MemoryFiles.characterKey(for: merged), key == MemoryFiles.characterKey(for: character) {
                if merged.race.isEmpty { merged.race = character.race }
                merged.quests = character.quests
            }
            if ctxParts.count > 1, !ctxParts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                merged.quests = ctxParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            character = merged
        }
        if config.autoShowOnAsk {
            showSettings = false
            setOverlayVisible(true)
        }
        if question.hasPrefix("/"), handleSlashCommand(question) {
            return
        }
        if liveCallState.isActive {
            finishLiveTurn()
            _ = ensureLiveEntry(initialQuestion: question)
            liveSession.sendText(payload)
            return
        }
        submit(question: question, context: context, fullPrompt: payload, imageBase64: nil)
    }

    func snapScreenshot() {
        Task { @MainActor in
            if let result = await ScreenCapture.captureWoWOrRegion(),
               let image = NSImage(data: result.imageData) {
                pendingImage = image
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
        if liveCallState.isActive {
            finishLiveTurn()
            _ = ensureLiveEntry(initialQuestion: finalQ)
            if let imgB64 {
                liveSession.sendImage(base64JPEG: imgB64)
            }
            liveSession.sendText(finalQ)
            return
        }
        submit(question: finalQ, context: character.name, fullPrompt: finalQ, imageBase64: imgB64)

    }
    private func handleSlashCommand(_ raw: String) -> Bool {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return false }
        let cmd = first.lowercased()
        let arg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        if let custom = config.customCommands.first(where: { $0.normalizedCommand == cmd }) {
            let expanded = custom.expanded(with: arg)
            guard !expanded.isEmpty else { return false }
            if liveCallState.isActive {
                finishLiveTurn()
                _ = ensureLiveEntry(initialQuestion: raw)
                liveSession.sendText(expanded)
            } else {
                submit(question: raw, context: character.name, fullPrompt: expanded, imageBase64: nil)
            }
            return true
        }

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
            let lines = allSlashCommands.map { "* `\($0.usage)` — \($0.description)" }
            let helpText = "**Overlay Commands**\n" + lines.joined(separator: "\n")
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
            isLoading: false,
            characterKey: MemoryFiles.characterKey(for: character)
        )
        sessions[sIdx].entries.append(note)
        persistMemory()
    }

    func compactMemory(sessionID: UUID? = nil) {
        let targetID = sessionID ?? activeSessionID
        guard !isCompacting,
              let sIdx = sessions.firstIndex(where: { $0.id == targetID }),
              let key = MemoryFiles.characterKey(for: character) else { return }
        guard sessions[sIdx].summary.isEmpty || sessions[sIdx].summaryCharacterKey == key else {
            appendLocalNote(question: "/compact", answer: "This chat contains a summary from another or unknown character; start a new chat to compact.")
            return
        }
        let currentEntries = sessions[sIdx].entries.filter { $0.characterKey == key }
        let splitIndex = max(0, currentEntries.count - 2)
        let toCompact = Array(currentEntries.prefix(splitIndex))
        let compactedIDs = Set(toCompact.map(\.id))
        let currentSummary = sessions[sIdx].summary
        isCompacting = true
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
            defer { isCompacting = false }
            do {
                let (_, condensed) = try await LLMClient.ask(
                    messages: [LLMMessage(role: "user", content: prompt)],
                    config: activeConfig
                )
                if let idx = sessions.firstIndex(where: { $0.id == targetID }) {
                    sessions[idx].summary = condensed
                    sessions[idx].summaryCharacterKey = key
                    sessions[idx].entries.removeAll { compactedIDs.contains($0.id) }
                    sessions[idx].updatedAt = Date()
                    persistMemory()
                }
            } catch {
                appendLocalNote(question: "/compact", answer: "Compaction failed: \(error.localizedDescription)")
            }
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
                self.voiceTestResult = "✓ Playing (\(activeConfig.ttsProvider.label), \(ms)ms)"
            } catch {
                self.voiceTestSuccess = false
                self.voiceTestResult = "✗ \(error.localizedDescription)"
            }
            self.isTestingVoice = false
        }
    }

    func fetchTTSVoices(useLiveKey: Bool = false) {
        guard !isFetchingVoices else { return }
        isFetchingVoices = true
        let isOpenAI = !useLiveKey
            && config.ttsProvider == .openaiCompatible
            && config.ttsBaseURL.contains("api.openai.com")
        let key = useLiveKey ? config.liveAPIKey : config.ttsAPIKey
        Task { [weak self] in
            guard let self else { return }
            let result = await TTSVoiceCatalog.fetchVoices(isOpenAI: isOpenAI, apiKey: key)
            self.availableTTSVoices = result.voices
            self.ttsVoiceCatalogNote = result.sourceNote
            self.isFetchingVoices = false
        }
    }

    func fetchChatModels() {
        guard !isFetchingChatModels else { return }
        isFetchingChatModels = true
        chatModelsNote = nil
        let activeConfig = config
        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await ModelDiscovery.fetchChatModels(
                    provider: activeConfig.provider,
                    baseURL: activeConfig.effectiveBaseURL,
                    apiKey: activeConfig.apiKey
                )
                self.discoveredChatModels = models
                self.chatModelsNote = models.isEmpty ? "No models returned by endpoint." : "Found \(models.count) models"
            } catch {
                self.discoveredChatModels = []
                self.chatModelsNote = error.localizedDescription
            }
            self.isFetchingChatModels = false
        }
    }

    func fetchTTSModels() {
        guard !isFetchingTTSModels else { return }
        isFetchingTTSModels = true
        ttsModelsNote = nil
        let activeConfig = config
        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await ModelDiscovery.fetchTTSModels(
                    provider: activeConfig.ttsProvider,
                    baseURL: activeConfig.ttsBaseURL,
                    apiKey: activeConfig.ttsAPIKey,
                    fallbackGeminiKey: activeConfig.ttsAPIKey
                )
                self.discoveredTTSModels = models
                self.ttsModelsNote = models.isEmpty ? "No models returned." : "Found \(models.count) models"
            } catch {
                self.discoveredTTSModels = []
                self.ttsModelsNote = error.localizedDescription
            }
            self.isFetchingTTSModels = false
        }
    }

    func testLive() {
        guard !isTestingLive else { return }
        isTestingLive = true
        liveTestResult = nil
        let activeConfig = config
        let start = Date()
        Task { [weak self] in
            guard let self else { return }
            do {
                let model = try await LiveVoiceSession.testConnection(config: activeConfig)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                self.liveTestSuccess = true
                self.liveTestResult = "✓ Connected (\(model), \(ms)ms)"
            } catch {
                self.liveTestSuccess = false
                self.liveTestResult = "✗ \(error.localizedDescription)"
            }
            self.isTestingLive = false
        }
    }

    func refreshAudioInputDevices() {
        audioInputDevices = AudioInputHelper.listInputDevices()
    }

    func testMicrophone() {
        guard !isTestingMic else { return }
        isTestingMic = true
        micTestResult = nil
        let uid = config.micDeviceUID
        Task { [weak self] in
            guard let self else { return }
            let result = await AudioInputHelper.probeLevels(uid: uid)
            switch result {
            case .success(let levels):
                let active = levels.filter { $0.peak > 0.005 }
                if active.isEmpty {
                    let maxPeak = levels.map(\.peak).max() ?? 0
                    self.micTestSuccess = false
                    self.micTestResult = String(format: "No strong signal detected (peak %.4f). Check mic gain or channel.", maxPeak)
                } else {
                    let summary = active.prefix(6).map { "Ch \($0.channel) (\(String(format: "%.2f", $0.peak)))" }.joined(separator: ", ")
                    self.micTestSuccess = true
                    self.micTestResult = "✓ Signal on: \(summary)"
                }
            case .failure(let error):
                self.micTestSuccess = false
                self.micTestResult = "✗ \(error.localizedDescription)"
            }
            self.isTestingMic = false
        }
    }

    func fetchLiveModels() {
        guard !isFetchingLiveModels else { return }
        isFetchingLiveModels = true
        liveModelsNote = nil
        let activeConfig = config
        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await ModelDiscovery.fetchTTSModels(
                    provider: .realtime,
                    baseURL: activeConfig.liveBaseURL,
                    apiKey: activeConfig.liveAPIKey,
                    fallbackGeminiKey: activeConfig.liveAPIKey
                )
                self.discoveredLiveModels = models
                self.liveModelsNote = models.isEmpty ? "No models returned." : "Found \(models.count) models"
            } catch {
                self.discoveredLiveModels = []
                self.liveModelsNote = error.localizedDescription
            }
            self.isFetchingLiveModels = false
        }
    }

    func fetchSTTModels() {
        guard !isFetchingSTTModels else { return }
        isFetchingSTTModels = true
        sttModelsNote = nil
        let activeConfig = config
        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await ModelDiscovery.fetchSTTModels(
                    provider: activeConfig.sttProvider,
                    baseURL: activeConfig.sttBaseURL,
                    apiKey: activeConfig.sttAPIKey,
                    fallbackGeminiKey: activeConfig.sttAPIKey
                )
                self.discoveredSTTModels = models
                self.sttModelsNote = models.isEmpty ? "No models returned." : "Found \(models.count) models"
            } catch {
                self.discoveredSTTModels = []
                self.sttModelsNote = error.localizedDescription
            }
            self.isFetchingSTTModels = false
        }
    }

    func refreshLocalSpeechModels() {
        discoveredWhisperModels = LocalSpeechModels.discoverWhisperModels()
        whisperCLIPath = SpeechInput.findWhisperCLI()
        parakeetInstalled = LocalSpeechModels.isParakeetInstalled()
    }

    func downloadWhisperModel(_ preset: WhisperModelPreset) {
        guard !isDownloadingSpeechModel else { return }
        isDownloadingSpeechModel = true
        speechModelDownloadNote = "Downloading \(preset.label) (\(preset.sizeLabel))…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let dest = try await LocalSpeechModels.downloadWhisperModel(preset)
                self.discoveredWhisperModels = LocalSpeechModels.discoverWhisperModels()
                self.config.sttModel = dest.path
                self.speechModelDownloadNote = "Downloaded \(preset.filename)"
            } catch {
                self.speechModelDownloadNote = "Download failed: \(error.localizedDescription)"
            }
            self.isDownloadingSpeechModel = false
        }
    }

    func downloadParakeetModel() {
        guard !isDownloadingSpeechModel else { return }
        isDownloadingSpeechModel = true
        speechModelDownloadNote = "Downloading Parakeet model (~600 MB)…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await LocalSpeechModels.downloadParakeet()
                self.parakeetInstalled = LocalSpeechModels.isParakeetInstalled()
                self.speechModelDownloadNote = self.parakeetInstalled ? "Parakeet ready." : "Download finished."
            } catch {
                self.speechModelDownloadNote = "Download failed: \(error.localizedDescription)"
            }
            self.isDownloadingSpeechModel = false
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
        let characterKey = MemoryFiles.characterKey(for: character)
        if let characterKey, sessions[sIdx].summaryCharacterKey == characterKey, !sessions[sIdx].summary.isEmpty {
            history.append(LLMMessage(role: "user", content: "[Memory Summary]\n\(sessions[sIdx].summary)"))
            history.append(LLMMessage(role: "assistant", content: "Understood, I have your progress context."))
        }
        for item in sessions[sIdx].entries.filter({ characterKey != nil && $0.characterKey == characterKey && !$0.isLoading && $0.provider != "Error" }).suffix(4) {
            history.append(LLMMessage(role: "user", content: item.question))
            history.append(LLMMessage(role: "assistant", content: item.answer))
        }
        let savedCapture = imageBase64.flatMap { ScreenCapture.saveCapture(base64JPEG: $0) }
        history.append(LLMMessage(role: "user", content: fullPrompt, imageBase64: imageBase64))
        let entry = QAEntry(question: question, context: context, hasScreenshot: imageBase64 != nil, screenshotPath: savedCapture, characterKey: MemoryFiles.characterKey(for: character))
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
        let activeIntegrations = integrationManager.snapshot(for: activeCharacter)
        let wowOnline = isWoWRunning
        @MainActor final class StreamSpeechTracker {
            var spokenOffset = 0
        }
        let speechTracker = StreamSpeechTracker()
        let streamAutoSpeak = activeConfig.ttsAutoSpeak && !activeConfig.ttsConversational
        if streamAutoSpeak {
            speechRewriteTask?.cancel()
            speechRewriteTask = nil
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
                    character: activeCharacter,
                    integrations: activeIntegrations,
                    isWoWRunning: wowOnline
                ) { partial in
                    self.updateStreamingEntry(sessionID: targetSessionID, entryID: entryID, partial: partial)
                    if streamAutoSpeak, !partial.hasPrefix("_") {
                        if partial.count < speechTracker.spokenOffset {
                            speechTracker.spokenOffset = 0
                        }
                        if partial.count > speechTracker.spokenOffset {
                            let unspoken = String(partial.dropFirst(speechTracker.spokenOffset))
                            if let boundary = Self.lastSentenceEnd(in: unspoken), boundary >= 60 {
                                let idx = unspoken.index(unspoken.startIndex, offsetBy: boundary)
                                let chunk = String(unspoken[..<idx])
                                speechTracker.spokenOffset += boundary
                                self.speakingEntryID = entryID
                                self.speechQueue.enqueue(chunk, config: activeConfig)
                            }
                        }
                    }
                }
                updateEntry(sessionID: targetSessionID, entryID: entryID, provider: provider, answer: answer)
                if activeConfig.ttsAutoSpeak,
                   !answer.hasPrefix("_"),
                   !answer.contains("Exceeded maximum tool-call") {
                    if activeConfig.ttsConversational {
                        speakReply(
                            sessionID: targetSessionID,
                            entryID: entryID,
                            question: question,
                            answer: answer,
                            spokenAnswer: nil,
                            activeConfig: activeConfig
                        )
                    } else {
                        let tail = answer.count > speechTracker.spokenOffset ? String(answer.dropFirst(speechTracker.spokenOffset)) : ""
                        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            speakingEntryID = entryID
                            speechQueue.enqueue(tail, config: activeConfig)
                        } else if speechTracker.spokenOffset == 0 {
                            speakingEntryID = nil
                        }
                    }
                }
                if let idx = sessions.firstIndex(where: { $0.id == targetSessionID }) {
                    let targetChars = sessions[idx].entries.suffix(6).reduce(0) { $0 + $1.question.count + $1.answer.count }
                    let targetTokens = max(0, (sessions[idx].summary.count + targetChars) / 4)
                    if targetTokens > 5500 && sessions[idx].entries.count > 5 {
                        compactMemory(sessionID: targetSessionID)
                    }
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

    func attachScreenshotToActiveEntry(base64JPEG: String) {
        guard let filename = ScreenCapture.saveCapture(base64JPEG: base64JPEG) else { return }
        if liveCallState.isActive {
            guard let (sIdx, eIdx) = ensureLiveEntry(initialQuestion: "(Voice)") else { return }
            let prev = sessions[sIdx].entries[eIdx]
            sessions[sIdx].entries[eIdx] = QAEntry(
                id: prev.id,
                question: prev.question,
                context: prev.context,
                hasScreenshot: true,
                screenshotPath: filename,
                provider: prev.provider,
                answer: prev.answer,
                spokenAnswer: prev.spokenAnswer,
                isLoading: prev.isLoading,
                characterKey: prev.characterKey,
                timestamp: prev.timestamp
            )
            persistMemory()
            return
        }
        guard let sIdx = activeSessionIndex, !sessions[sIdx].entries.isEmpty else { return }
        let eIdx = sessions[sIdx].entries.count - 1
        let prev = sessions[sIdx].entries[eIdx]
        sessions[sIdx].entries[eIdx] = QAEntry(
            id: prev.id,
            question: prev.question,
            context: prev.context,
            hasScreenshot: true,
            screenshotPath: filename,
            provider: prev.provider,
            answer: prev.answer,
            spokenAnswer: prev.spokenAnswer,
            isLoading: prev.isLoading,
            characterKey: prev.characterKey,
            timestamp: prev.timestamp
        )
        persistMemory()
    }
}

