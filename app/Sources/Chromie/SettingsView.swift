import SwiftUI

struct InfoHelpBadge: View {
    let id: String
    let text: String
    @ObservedObject var state: CompanionState

    var body: some View {
        Button {
            state.activeHelpID = (state.activeHelpID == id) ? nil : id
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.caption2)
                .foregroundColor(state.activeHelpID == id ? Chrome.gold : .secondary)
        }
        .buttonStyle(.plain)
        .help(text)
        .popover(isPresented: Binding(
            get: { state.activeHelpID == id },
            set: { if !$0 && state.activeHelpID == id { state.activeHelpID = nil } }
        ), arrowEdge: .trailing) {
            Text(text)
                .font(.caption)
                .foregroundColor(.primary)
                .padding(10)
                .frame(width: 245, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    var helpID: String? = nil
    var helpText: String? = nil
    var helpState: CompanionState? = nil
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundColor(Chrome.gold.opacity(0.9))
                    .textCase(.uppercase)
                if let helpID, let helpText, let helpState {
                    InfoHelpBadge(id: helpID, text: helpText, state: helpState)
                }
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case persona = "Persona"
    case ai = "AI"
    case voice = "Voice"
    case hud = "HUD"
    case wow = "WoW"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .persona: return "person.crop.circle"
        case .ai: return "cpu"
        case .voice: return "waveform"
        case .hud: return "macwindow"
        case .wow: return "gamecontroller"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: CompanionState

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private var addonsMenu: some View {
        Menu {
            ForEach(state.wowClients) { client in
                Button("Enable \(client.name) for all characters") {
                    _ = try? AddonInstaller.enableForAllCharacters(client)
                    state.addonNotice = "Enabled Chromie for \(client.name) characters."
                }
            }
            ForEach(state.wowClients) { client in
                Button("Disable \(client.name) for all characters") {
                    _ = try? AddonInstaller.disableForAllCharacters(client)
                    state.addonNotice = "Disabled Chromie for \(client.name) characters."
                }
            }
            Divider()
            ForEach(state.wowClients) { client in
                Button("Reinstall \(client.name)") { state.installAddon(client) }
            }
            let removable = state.wowClients.filter { AddonInstaller.version(inAddon: $0.addonURL) != nil }
            if !removable.isEmpty {
                Divider()
                ForEach(removable) { client in
                    Button("Remove \(client.name)…", role: .destructive) {
                        state.pendingAddonRemoval = client
                    }
                }
            }
            if state.wowClients.isEmpty {
                Button("No clients detected") {}.disabled(true)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: Chrome.iconFontSize, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: Chrome.iconFrame, height: Chrome.iconFrame)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Add-on actions")
    }

    private var accentSupportNote: String {
        switch state.config.ttsProvider {
        case .system:
            return state.config.ttsVoice.isEmpty
                ? "Accent picks a matching macOS voice."
                : "An explicit macOS voice is selected, so it wins over the accent. Clear the voice to let accent choose."
        case .gemini:
            return "Accent is sent as the Gemini speech language code."
        case .geminiLive:
            return "Accent is sent as the Gemini Live speech language code."
        case .realtime:
            return "Accent is best-effort: gateways may ignore it. For exact locale delivery use Gemini Live (direct)."
        case .openai, .custom:
            return "OpenAI-compatible speech has no accent parameter; pick a voice with the delivery you want."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = state.settingsTab == tab
                    Button {
                        state.settingsTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon)
                                .font(.system(size: Chrome.smallIconSize, weight: .medium))
                                .frame(width: 14)
                            Text(tab.rawValue)
                                .font(.caption.weight(active ? .semibold : .regular))
                        }
                        .foregroundColor(active ? Chrome.gold : .white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(active ? Chrome.gold.opacity(0.16) : Color.white.opacity(0.04))
                        .cornerRadius(Chrome.chipRadius)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Chrome.horizontalPadding)
            .frame(height: Chrome.rowHeight)
            .background(Chrome.barBackground)

            Divider().overlay(Chrome.dividerTint)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if state.settingsTab == .persona {
                        SettingsSection(title: "Companion & Style") {
                    HStack {
                        Text("Persona Name")
                            .font(.callout)
                        Spacer()
                        TextField("Chromie", text: $state.config.companionName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }

                    HStack(spacing: 8) {
                        Text("Persona Icon")
                            .font(.callout)
                        Spacer()
                        ForEach(["hourglass.circle.fill", "sparkles", "wand.and.stars", "book.closed.fill", "flame.fill", "bird.fill"], id: \.self) { icon in
                            Button {
                                state.config.companionIcon = icon
                            } label: {
                                CompanionAvatarView(symbol: icon, size: 22)
                                    .overlay(
                                        Circle().stroke(state.config.companionIcon == icon ? Chrome.gold : Color.clear, lineWidth: 2)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text("Response Style")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            InfoHelpBadge(
                                id: "responseStyle",
                                text: "Appends the Brief, Normal, or Detailed formatting rule (from brief.md / normal.md / detailed.md) to the bottom of the System Prompt.",
                                state: state
                            )
                        }
                        Picker("Response Style", selection: $state.config.responseStyle) {
                            ForEach(ResponseStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Text(state.config.responseStyle.instruction)
                            .font(.caption2.weight(.regular))
                            .foregroundColor(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            HStack(spacing: 4) {
                                Text("System Prompt")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                InfoHelpBadge(
                                    id: "systemPrompt",
                                    text: "Combines base.md + your live WoW character & active quests + the selected Response Style rule at the bottom.",
                                    state: state
                                )
                            }
                            Spacer()
                            if !state.config.customSystemPrompt.isEmpty {
                                Button("Reset to Default") {
                                    state.config.customSystemPrompt = ""
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            } else {
                                Button("Customize") {
                                    state.config.customSystemPrompt = LLMClient.defaultBasePrompt(for: state.config)
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            }
                        }
                        if state.config.customSystemPrompt.isEmpty {
                            ScrollView {
                                Text(LLMClient.systemPrompt(for: state.config, character: state.character))
                                    .font(.caption2.weight(.regular))
                                    .foregroundColor(.white.opacity(0.60))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .textSelection(.enabled)
                                    .background(SlimScrollbars())
                            }
                            .frame(height: 115)
                            .background(Color.black.opacity(0.25))
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                            )
                        } else {
                            TextEditor(text: $state.config.customSystemPrompt)
                                .font(.caption)
                                .frame(height: 115)
                                .padding(4)
                                .background(Color.black.opacity(0.25))
                                .cornerRadius(6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                                )
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Open Prompts (.md)") {
                            PromptStore.openFolder()
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        .controlSize(.small)

                        Button("Reset .md Defaults") {
                            PromptStore.resetDefaults()
                            state.objectWillChange.send()
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
                    }

                    if state.settingsTab == .ai {
                        SettingsSection(title: "Chat Inference") {
                    HStack {
                        Text("Provider")
                            .font(.callout)
                        Spacer()
                        Picker("Provider", selection: $state.config.provider) {
                            ForEach(LLMProvider.allCases) { provider in
                                Text(provider == .custom ? "Custom (OpenAI-Compatible)" : provider.rawValue)
                                    .tag(provider)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }

                    if state.config.provider == .ollama {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ollama Host")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            TextField("http://localhost:11434", text: $state.config.ollamaHost)
                                .textFieldStyle(.roundedBorder)
                        }
                    } else {
                        if state.config.provider == .custom {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Base URL")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                TextField("https://bifrost.example.com/v1", text: $state.config.customBaseURL)
                                    .textFieldStyle(.roundedBorder)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Text("Tool Bridge")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    InfoHelpBadge(
                                        id: "toolBridge",
                                        text: "Controls how server-requested tool calls (like web search) are executed. Auto uses Bifrost's /mcp/tool/execute and falls back cleanly on other OpenAI-compatible gateways.",
                                        state: state
                                    )
                                }
                                Picker("", selection: $state.config.toolBridgeMode) {
                                    ForEach(ToolBridgeMode.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(state.config.provider == .custom ? "API Key (optional)" : "\(state.config.provider.rawValue) API Key")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            SecureField("Paste API key...", text: $state.config.apiKey)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Model (blank = \(state.config.provider.defaultModel))")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        TextField(state.config.provider.defaultModel, text: $state.config.model)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 6) {
                        Toggle("Stream responses", isOn: $state.config.useStreaming)
                            .font(.callout)
                        InfoHelpBadge(
                            id: "streamResponses",
                            text: "Shows words as they arrive via SSE. Turn off if a custom proxy doesn't support streaming.",
                            state: state
                        )
                    }

                    HStack(spacing: 8) {
                        Button {
                            state.testConnection()
                        } label: {
                            if state.isTestingConnection {
                                HStack(spacing: 5) {
                                    ProgressView().scaleEffect(0.55)
                                    Text("Testing...")
                                }
                            } else {
                                Text("Test Connection")
                            }
                        }
                        .buttonStyle(GoldProminentButtonStyle())
                        .disabled(state.isTestingConnection)

                        Button("Sample /ask") {
                            state.showSettings = false
                            let charName = state.character.name
                            let lvl = max(1, state.character.level)
                            let cls = state.character.className
                            let clsFile = state.character.classFile
                            let payload = "\(charName) | L\(lvl) \(cls) (\(clsFile)) | Darkshore @ 36.2,44.1 | Q: Where should I quest next?"
                            state.handleIncomingPayload(payload)
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        .controlSize(.small)
                    }

                    if let result = state.connectionTestResult {
                        Text(result)
                            .font(.caption)
                            .foregroundColor(state.connectionTestSuccess ? .green : .red)
                            .textSelection(.enabled)
                    }
                }
                    }

                    if state.settingsTab == .voice {
                        SettingsSection(title: "Voice / TTS") {
                    HStack {
                        HStack(spacing: 4) {
                            Text("Provider")
                                .font(.callout)
                            InfoHelpBadge(
                                id: "ttsProvider",
                                text: "macOS System is free and offline. Custom (OpenAI-Compatible) hits /audio/speech on Bifrost (including Gemini TTS models) or Kokoro/Piper.",
                                state: state
                            )
                        }
                        Spacer()
                        Picker("TTS Provider", selection: $state.config.ttsProvider) {
                            ForEach(TTSProvider.allCases) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }

                    Text(state.config.ttsProvider.help)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Toggle("Auto-speak new replies", isOn: $state.config.ttsAutoSpeak)
                            .font(.callout)
                        InfoHelpBadge(
                            id: "ttsAutoSpeak",
                            text: "Automatically reads new Chromie replies aloud as soon as they finish generating.",
                            state: state
                        )
                    }

                    if state.config.ttsProvider == .system {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("macOS Voice (auto-prefers Premium/Enhanced)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Picker("", selection: $state.config.ttsVoice) {
                                Text("Auto (Best Available)").tag("")
                                ForEach(SystemTTSEngine.availableEnglishVoices(), id: \.identifier) { v in
                                    let q = v.quality == .premium ? " (Premium)" : (v.quality == .enhanced ? " (Enhanced)" : "")
                                    Text("\(v.name)\(q)").tag(v.identifier)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                    } else {
                        if state.config.ttsProvider == .custom || state.config.ttsProvider == .realtime {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(state.config.ttsProvider == .realtime
                                     ? "WebSocket / Base URL (blank = Chat Inference Custom URL)"
                                     : "Base URL (blank = Chat Inference Custom URL)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                TextField("https://bifrost.example.com/v1", text: $state.config.ttsBaseURL)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text((state.config.ttsProvider == .custom || state.config.ttsProvider == .realtime) ? "API Key (optional)" : "\(state.config.ttsProvider.rawValue) API Key (blank = reuse)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            SecureField("Optional API key override...", text: $state.config.ttsAPIKey)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Model")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                if !state.config.ttsModel.isEmpty {
                                    Button("Use default") { state.config.ttsModel = "" }
                                        .font(.caption2).buttonStyle(.plain).foregroundColor(Chrome.gold)
                                }
                            }
                            TextField(state.config.ttsModel.isEmpty ? state.config.ttsProvider.defaultModel : "", text: $state.config.ttsModel)
                                .textFieldStyle(.roundedBorder)
                            Text("Default: \(state.config.ttsProvider.defaultModel)")
                                .font(.caption2).foregroundColor(.white.opacity(0.4))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Voice (blank = \(state.config.ttsProvider.defaultVoice))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button(state.showVoiceBrowser ? "Hide Voices" : "Browse Voices") {
                                    state.showVoiceBrowser.toggle()
                                    if state.showVoiceBrowser {
                                        state.fetchTTSVoices()
                                    }
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            }
                            TextField(state.config.ttsProvider.defaultVoice, text: $state.config.ttsVoice)
                                .textFieldStyle(.roundedBorder)

                            if state.showVoiceBrowser {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        TextField("Filter voices (e.g. deep, bright, Fenrir)...", text: $state.ttsVoiceSearch)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.caption)
                                        if state.isFetchingVoices {
                                            ProgressView().scaleEffect(0.55)
                                        }
                                    }
                                    if let note = state.ttsVoiceCatalogNote {
                                        Text(note)
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.5))
                                    }
                                    let q = state.ttsVoiceSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                    let filtered = state.availableTTSVoices.filter {
                                        q.isEmpty || $0.name.lowercased().contains(q) || $0.description.lowercased().contains(q)
                                    }
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 2) {
                                            ForEach(filtered.prefix(60)) { v in
                                                Button {
                                                    state.config.ttsVoice = v.name
                                                    state.showVoiceBrowser = false
                                                } label: {
                                                    HStack {
                                                        Text(v.name)
                                                            .font(.caption.weight(.medium))
                                                            .foregroundColor(state.config.ttsVoice == v.name ? Chrome.gold : .white)
                                                        if !v.description.isEmpty {
                                                            Text("— \(v.description)")
                                                                .font(.caption2)
                                                                .foregroundColor(.white.opacity(0.55))
                                                                .lineLimit(1)
                                                        }
                                                        Spacer()
                                                    }
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 3)
                                                    .background(state.config.ttsVoice == v.name ? Chrome.gold.opacity(0.14) : Color.clear)
                                                    .cornerRadius(4)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .background(SlimScrollbars())
                                    .frame(maxHeight: 120)
                                    .background(Color.black.opacity(0.25))
                                    .cornerRadius(6)
                                }
                                .padding(.top, 2)
                            }
                        }

                        if state.config.ttsProvider == .gemini || state.config.ttsProvider == .realtime {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Text("Delivery / Character Style (optional)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    InfoHelpBadge(
                                        id: "ttsStyle",
                                        text: "Describes how the selected voice should perform (e.g. 'deep gravelly orc warrior' or 'upbeat bronze dragon').",
                                        state: state
                                    )
                                }
                                TextField("e.g. deep gravelly orc warrior, or upbeat timekeeper", text: $state.config.ttsStyle)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }

                    HStack {
                        HStack(spacing: 4) {
                            Text("Accent")
                                .font(.callout)
                            InfoHelpBadge(
                                id: "ttsAccent",
                                text: "Accent applies to text-to-speech only: it picks the matching system voice and biases delivery. It does not change which language the microphone understands.",
                                state: state
                            )
                        }
                        Spacer()
                        Picker("TTS Accent", selection: $state.config.ttsAccent) {
                            ForEach(TTSAccent.allCases) { a in
                                Text(a.label).tag(a)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Pitch (\(Int(state.config.ttsPitchCents)) cents)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if abs(state.config.ttsPitchCents) > 1 || abs(state.config.ttsSpeed - 1.0) > 0.01 {
                                Button("Reset") {
                                    state.config.ttsPitchCents = 0
                                    state.config.ttsSpeed = 1.0
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            }
                        }
                        Slider(value: $state.config.ttsPitchCents, in: -600...400, step: 25)

                        Text(String(format: "Speed (%.2fx)", state.config.ttsSpeed))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Slider(value: $state.config.ttsSpeed, in: 0.75...1.35, step: 0.05)
                    }

                    HStack(spacing: 8) {
                        Button {
                            state.testVoice()
                        } label: {
                            if state.isTestingVoice {
                                HStack(spacing: 5) {
                                    ProgressView().scaleEffect(0.55)
                                    Text("Testing...")
                                }
                            } else {
                                Text("Test Voice")
                            }
                        }
                        .buttonStyle(GoldProminentButtonStyle())
                        .disabled(state.isTestingVoice)
                    }

                    if let result = state.voiceTestResult {
                        Text(result)
                            .font(.caption)
                            .foregroundColor(state.voiceTestSuccess ? .green : .red)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 8) {
                        Button("Open TTS log") {
                            NSWorkspace.shared.open(SpeechLog.fileURL.deletingLastPathComponent())
                            NSWorkspace.shared.selectFile(SpeechLog.fileURL.path, inFileViewerRootedAtPath: SpeechLog.fileURL.deletingLastPathComponent().path)
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        Text("Exact text sent to the voice engine.")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.45))
                        Spacer()
                    }
                }
                    }

                    if state.settingsTab == .voice {
                        SettingsSection(
                            title: "Voice Input (Speech to Text)",
                            helpID: "stt",
                            helpText: "The mic button next to Ask starts/stops recording. Apple Speech is free and on-device; Gemini accepts WAV inline; OpenAI-compatible endpoints use /audio/transcriptions.",
                            helpState: state
                        ) {
                            HStack {
                                Text("Provider")
                                    .font(.callout)
                                Spacer()
                                Picker("STT Provider", selection: $state.config.sttProvider) {
                                    ForEach(STTProvider.allCases) { p in
                                        Text(p.label).tag(p)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                                .onChange(of: state.config.sttProvider) { _, _ in
                                    state.config.sttModel = ""
                                }
                            }

                            HStack(spacing: 6) {
                                Image(systemName: "mic")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Text("Microphone: \(SpeechInput.defaultInputDeviceName() ?? "system default")")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.6))
                                Spacer()
                                Button("Sound Settings…") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            }

                            Text(state.config.sttProvider.help)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)

                            let sttModel = state.config.sttModel.lowercased()
                            if (state.config.sttProvider == .custom || state.config.sttProvider == .openai),
                               sttModel.contains("live") || sttModel.contains("tts") {
                                HStack(alignment: .top, spacing: 6) {
                                    Text("That model is for speech synthesis or live conversation, so one-shot transcription rejects it (HTTP 400). Bifrost currently has no one-shot transcription model.")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    Button("Use Apple") { state.config.sttProvider = .apple }
                                        .buttonStyle(ChromeSecondaryButtonStyle())
                                }
                            }

                            HStack {
                                Toggle("Send as soon as transcription finishes", isOn: $state.config.sttAutoSend)
                                    .font(.callout)
                                    .help("Off: the transcript appears in the Ask field so you can edit it. On: it is sent immediately.")
                                Spacer()
                            }

                            Toggle("Remove filler words (um, uh, repeated words)", isOn: $state.config.sttCleanup)
                                .font(.callout)

                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text("Recognizer language")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        InfoHelpBadge(
                                            id: "sttLanguage",
                                            text: "Language spoken into the microphone for speech-to-text. Independent of the TTS accent; same BCP-47 codes, different direction.",
                                            state: state
                                        )
                                    }
                                    Picker("Recognizer language", selection: $state.config.sttLanguage) {
                                        ForEach(SpeechLanguage.all) { lang in
                                            Text(lang.label).tag(lang.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                }
                                switch state.config.sttProvider {
                                case .apple:
                                    EmptyView()
                                case .parakeet:
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Model version")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        Picker("Model version", selection: Binding(
                                            get: { state.config.sttModel.lowercased() == "v2" ? "v2" : "v3" },
                                            set: { state.config.sttModel = $0 == "v3" ? "" : $0 }
                                        )) {
                                            Text("Parakeet v3 (multilingual)").tag("v3")
                                            Text("Parakeet v2 (English)").tag("v2")
                                        }
                                        .labelsHidden()
                                        .pickerStyle(.menu)
                                    }
                                case .localWhisper:
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Model path (.bin)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        TextField(SpeechInput.defaultWhisperModel() ?? "path/to/ggml-model.bin", text: $state.config.sttModel)
                                            .textFieldStyle(.roundedBorder)
                                        Text(SpeechInput.findWhisperCLI() == nil ? "whisper-cli not installed (brew install whisper-cpp)" : "Using \(SpeechInput.findWhisperCLI()!)")
                                            .font(.caption2).foregroundColor(.white.opacity(0.4))
                                    }
                                case .gemini, .openai, .custom:
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Model")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        TextField(state.config.sttProvider.defaultModel, text: $state.config.sttModel)
                                            .textFieldStyle(.roundedBorder)
                                        if !state.config.sttProvider.defaultModel.isEmpty {
                                            Text("Default: \(state.config.sttProvider.defaultModel)")
                                                .font(.caption2).foregroundColor(.white.opacity(0.4))
                                        }
                                    }
                                }
                            }

                            if state.config.sttProvider == .custom {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Base URL (blank = Chat Inference Custom URL)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    TextField("https://bifrost.example.com/v1", text: $state.config.sttBaseURL)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }

                            if state.config.sttProvider == .custom || state.config.sttProvider == .gemini || state.config.sttProvider == .openai {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("API Key (blank = reuse provider key)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    SecureField("Optional API key override...", text: $state.config.sttAPIKey)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }

                        }
                    }

                    if state.settingsTab == .wow {
                        SettingsSection(
                            title: "Add-ons",
                            helpID: "wowAddons",
                            helpText: "Installs the Chromie addon (chat tab, /ask, /way) into detected WoW clients and enables it per character. Removal only touches this addon; chat history stays in ~/Library/Application Support/Chromie.",
                            helpState: state,
                            trailing: AnyView(addonsMenu)
                        ) {
                            HStack(spacing: 6) {
                                Text("Bundled addon: Chromie \(AddonInstaller.bundledVersion() ?? "not bundled")")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.6))
                                Spacer()
                                Button("Rescan") { state.refreshWoWClients() }
                                    .font(.caption2)
                                    .buttonStyle(.plain)
                                    .foregroundColor(Chrome.gold)

                            }

                            if let client = state.wowClients.first {
                                let questie = client.root.appendingPathComponent("Interface/AddOns/QuestieDB/QuestieDB_Forever.toc")
                                HStack(spacing: 4) {
                                    Text("QuestieDB")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Text(FileManager.default.fileExists(atPath: questie.path) ? "detected — model can call wow_lookup_quest/npc/item" : "not installed")
                                        .font(.caption2)
                                        .foregroundColor(FileManager.default.fileExists(atPath: questie.path) ? .green : .orange)
                                    Spacer()
                                }
                            }

                            if state.wowClients.isEmpty {
                                Text("No World of Warcraft installs found under /Applications, ~/Applications, or ~/Games.")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.5))
                            }

                            ForEach(state.wowClients) { client in
                                let installed = AddonInstaller.version(inAddon: client.addonURL)
                                let bundled = AddonInstaller.bundledVersion()
                                let upToDate = installed != nil && installed == bundled
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(client.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.white.opacity(0.9))
                                        Text(installed.map { upToDate ? "v\($0)" : "v\($0) → v\(bundled ?? "?")" } ?? "not installed")
                                            .font(.caption2)
                                            .foregroundColor(installed == nil ? .orange : (upToDate ? .green : .yellow))
                                        Spacer()

                                        if let installed {
                                            if upToDate {
                                                Text("Up to date")
                                                    .font(.caption2)
                                                    .foregroundColor(.green.opacity(0.85))
                                            } else {
                                                Button("Update to \(bundled ?? "latest")") { state.installAddon(client) }
                                                    .buttonStyle(GoldProminentButtonStyle())
                                            }
                                        } else {
                                            Button("Install") { state.installAddon(client) }
                                                .buttonStyle(GoldProminentButtonStyle())
                                        }

                                    }
                                    Text(client.root.path)
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.35))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .padding(.vertical, 2)
                            }

                            .confirmationDialog(
                                "Remove Chromie addon?",
                                isPresented: Binding(
                                    get: { state.pendingAddonRemoval != nil },
                                    set: { if !$0 { state.pendingAddonRemoval = nil } }
                                ),
                                presenting: state.pendingAddonRemoval
                            ) { client in
                                Button("Remove addon", role: .destructive) {
                                    state.removeAddon(client, deleteSavedVariables: false)
                                    state.pendingAddonRemoval = nil
                                }
                                Button("Remove addon + SavedVariables", role: .destructive) {
                                    state.removeAddon(client, deleteSavedVariables: true)
                                    state.pendingAddonRemoval = nil
                                }
                                Button("Cancel", role: .cancel) { state.pendingAddonRemoval = nil }
                            } message: { client in
                                Text("Removes AddOns/Chromie from \(client.name). SavedVariables hold Chromie's in-game context (last ask, character snapshot).")
                            }

                            if let notice = state.addonNotice {
                                Text(notice)
                                    .font(.caption2)
                                    .foregroundColor(notice.lowercased().contains("failed") ? .orange : Chrome.arcane)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                        }
                    }

                    if state.settingsTab == .hud {
                        SettingsSection(title: "Overlay") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Opacity (\(Int(state.config.opacity * 100))%)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Slider(value: $state.config.opacity, in: 0.45...1.0)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Font Size (\(Int(state.config.fontScale * 100))%)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if abs(state.config.fontScale - 1.0) > 0.01 {
                                Button("Reset") {
                                    state.config.fontScale = 1.0
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(Chrome.gold)
                            }
                        }
                        Slider(value: $state.config.fontScale, in: 0.85...1.45, step: 0.05)
                    }

                    Toggle("Apply opacity only while WoW is focused", isOn: $state.config.opacityOnlyInWoW)
                        .font(.callout)

                    Toggle("Minimal in-game HUD (show chrome on hover)", isOn: $state.config.minimalInGame)
                        .font(.callout)

                    Toggle("Hide overlay while WoW isn't focused", isOn: $state.config.hideOutsideWoW)
                        .font(.callout)

                    Toggle("Auto-show overlay on /ask", isOn: $state.config.autoShowOnAsk)
                        .font(.callout)
                }
                    }

                    if state.settingsTab == .wow {
                        SettingsSection(title: "WoW & Permissions") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("WoWChatLog.txt Path")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Detect") {
                                state.detectLogPath()
                            }
                            .font(.caption2.weight(.medium))
                            .buttonStyle(ChromeSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                        TextField("Path to WoWChatLog.txt", text: $state.config.logPath)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { state.restartWatcher() }
                        if let status = state.logDetectStatus {
                            Text(status)
                                .font(.caption2)
                                .foregroundColor(status.hasPrefix("✓") ? .green : .orange)
                        }
                    }

                    HStack {
                        Button("Open memory folder…") {
                            MemoryFiles.ensure()
                            NSWorkspace.shared.open(MemoryFiles.root)
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        Text("USER.md, MEMORY.md, notes and session transcripts")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.45))
                        Spacer()
                    }

                    Toggle("Auto-refresh character from WoW (WTF)", isOn: $state.config.autoRefreshCharacter)
                        .font(.callout)

                    Toggle("Accept /ask lines from the chat log (unsafe)", isOn: $state.config.allowChatLogAsks)
                        .font(.callout)
                        .help("Off by default: other players can type the marker into chat. The addon uses SavedVariables and the pixel bridge instead.")

                    Divider().overlay(Color.white.opacity(0.08))

                    HStack(spacing: 8) {
                        Image(systemName: "mic")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone")
                                .font(.callout)
                            Text(state.micPermission)
                                .font(.caption2)
                                .foregroundColor(state.micPermission == "Granted" ? .green : .orange)
                        }
                        Spacer()
                        Button(state.micPermission == "Granted" ? "Recheck" : (state.micPermission == "Not requested" ? "Allow" : "Open Settings")) {
                            if state.micPermission == "Granted" {
                                state.refreshPermissions()
                            } else if state.micPermission == "Not requested" {
                                state.requestMicPermission()
                            } else {
                                openPrivacyPane("Privacy_Microphone")
                            }
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Speech Recognition")
                                .font(.callout)
                            Text(state.speechPermission)
                                .font(.caption2)
                                .foregroundColor(state.speechPermission == "Granted" ? .green : .orange)
                        }
                        Spacer()
                        Button(state.speechPermission == "Granted" ? "Recheck" : (state.speechPermission == "Not requested" ? "Allow" : "Open Settings")) {
                            if state.speechPermission == "Granted" {
                                state.refreshPermissions()
                            } else if state.speechPermission == "Not requested" {
                                state.requestSpeechPermission()
                            } else {
                                openPrivacyPane("Privacy_SpeechRecognition")
                            }
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.dashed.badge.record")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Screen Recording")
                                .font(.callout)
                            Text(state.hasScreenPermission ? "Granted (for Snap & PixelBridge)" : "Not granted — add Chromie in Settings")
                                .font(.caption2)
                                .foregroundColor(state.hasScreenPermission ? .green : .orange)
                            HStack(spacing: 5) {
                                Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                    .cornerRadius(4)
                                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                                    .help("Drag Chromie into System Settings → Screen Recording")
                                Text("Drag this icon into the list")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.45))
                            }
                            Text("PixelBridge: \(state.pixelBridgeStatus)")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.5))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer()
                        Button(state.hasScreenPermission ? "Recheck" : "Open Settings") {
                            if !state.hasScreenPermission {
                                ScreenCapture.requestPermission()
                                openPrivacyPane("Privacy_ScreenCapture")
                            }
                            state.refreshPermissions()
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                    }
                }
                    }
                }
                .background(SlimScrollbars())
                .padding(12)
                .controlSize(.small)
                .tint(Chrome.gold)
            }
        }
    }
}

