import AVFoundation
import Carbon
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

struct SettingsSection<Content: View, Trailing: View>: View {
    let title: String
    var helpID: String? = nil
    var helpText: String? = nil
    var helpState: CompanionState? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        helpID: String? = nil,
        helpText: String? = nil,
        helpState: CompanionState? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.helpID = helpID
        self.helpText = helpText
        self.helpState = helpState
        self.trailing = trailing
        self.content = content
    }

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
                trailing()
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

extension SettingsSection where Trailing == EmptyView {
    init(
        title: String,
        helpID: String? = nil,
        helpText: String? = nil,
        helpState: CompanionState? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title: title,
            helpID: helpID,
            helpText: helpText,
            helpState: helpState,
            trailing: { EmptyView() },
            content: content
        )
    }
}

private struct PermissionRow<Extra: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    let status: String
    let isGranted: Bool
    let buttonTitle: String
    let action: () -> Void
    @ViewBuilder let extra: () -> Extra

    init(
        icon: String,
        title: String,
        subtitle: String,
        status: String,
        isGranted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void,
        @ViewBuilder extra: @escaping () -> Extra = { EmptyView() }
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.isGranted = isGranted
        self.buttonTitle = buttonTitle
        self.action = action
        self.extra = extra
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.5))
                    Text(status)
                        .font(.caption2)
                        .foregroundColor(isGranted ? .green : .orange)
                }
                Spacer()
                Button(buttonTitle, action: action)
                    .buttonStyle(ChromeSecondaryButtonStyle())
            }
            extra()
        }
    }
}

private struct ModelInputRow: View {
    let title: String
    let placeholder: String
    @Binding var model: String
    let discovered: [String]
    let isFetching: Bool
    let note: String?
    let onFetch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if !discovered.isEmpty {
                    Menu("Pick (\(discovered.count))") {
                        ForEach(discovered, id: \.self) { id in
                            Button {
                                model = id
                            } label: {
                                if model == id {
                                    Label(id, systemImage: "checkmark")
                                } else {
                                    Text(id)
                                }
                            }
                        }
                    }
                    .font(.caption2)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                Button {
                    onFetch()
                } label: {
                    if isFetching {
                        ProgressView().scaleEffect(0.45)
                    } else {
                        Text("Fetch")
                    }
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundColor(Chrome.gold)
                .disabled(isFetching)
            }
            TextField(placeholder, text: $model)
                .textFieldStyle(.roundedBorder)
            if let note, !note.isEmpty {
                Text(note)
                    .font(.caption2)
                    .foregroundColor(note.hasPrefix("Found ") ? .white.opacity(0.5) : .orange)
                    .lineLimit(2)
            }
        }
    }
}

private struct URLPresetRow: View {
    let title: String
    let placeholder: String
    @Binding var url: String
    let presets: [(label: String, url: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                ForEach(presets.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, id: \.label) { preset in
                    Button(preset.label) {
                        url = preset.url
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundColor(url == preset.url ? .white : Chrome.gold)
                }
            }
            TextField(placeholder, text: $url)
                .textFieldStyle(.roundedBorder)
        }
    }
}

private struct ShortcutRecorderRow: View {
    let title: String
    @Binding var shortcut: HotkeyShortcut
    @ObservedObject var state: CompanionState
    @ViewState private var isRecording = false
    @ViewState private var monitor: Any? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.callout)
            Spacer()
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press keys…" : shortcut.displayString)
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundColor(isRecording ? Chrome.gold : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(isRecording ? Chrome.gold.opacity(0.18) : Color.white.opacity(0.10))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Click, then press a new shortcut (Esc to cancel)")
        }
        .onDisappear {
            if isRecording { stopRecording() }
        }
    }

    private func startRecording() {
        isRecording = true
        state.unregisterHotkeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard !flags.isEmpty else { return nil }
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            shortcut = HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
        state.registerHotkeys()
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case persona = "Persona"
    case ai = "AI"
    case voice = "Voice"
    case hud = "HUD"
    case wow = "WoW"
    case permissions = "Access"
    case memory = "Memory"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .persona: return "person.crop.circle"
        case .ai: return "cpu"
        case .voice: return "waveform"
        case .hud: return "macwindow"
        case .wow: return "gamecontroller"
        case .permissions: return "lock.shield"
        case .memory: return "books.vertical"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: CompanionState
    @ViewState private var cachedSystemVoices: [AVSpeechSynthesisVoice] = []
    @ViewState private var cachedBundledVersion: String? = nil
    @ViewState private var promptNotice: String? = nil
    @ViewState private var showLiveVoices: Bool = false
    @ViewState private var newCommandName: String = ""
    @ViewState private var newCommandPrompt: String = ""
    @ViewState private var newCommandParameters: String = ""

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private var addonsMenu: some View {
        Menu {
            ForEach(state.wowClients) { client in
                Button("Enable \(client.name) for all characters") {
                    do {
                        let count = try AddonInstaller.enableForAllCharacters(client)
                        state.addonNotice = "Enabled Chromie for \(count) \(client.name) character(s)."
                    } catch {
                        state.addonNotice = "Enable failed: \(error.localizedDescription)"
                    }
                }
            }
            ForEach(state.wowClients) { client in
                Button("Disable \(client.name) for all characters") {
                    do {
                        let count = try AddonInstaller.disableForAllCharacters(client)
                        state.addonNotice = "Disabled Chromie for \(count) \(client.name) character(s)."
                    } catch {
                        state.addonNotice = "Disable failed: \(error.localizedDescription)"
                    }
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
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add-on actions")
    }


    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = state.settingsTab == tab
                    Button {
                        state.settingsTab = tab
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10, weight: .medium))
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundColor(active ? Chrome.gold : .white.opacity(0.65))
                        .padding(.horizontal, 4)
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
                    switch state.settingsTab {
                    case .persona: personaTab
                    case .memory: MemoryReviewView(state: state)
                    case .ai: aiTab
                    case .voice: voiceTab
                    case .hud: hudTab
                    case .wow: wowTab
                    case .permissions: accessTab
                    }
                }
                .background(SlimScrollbars())
                .fontWeight(.regular)
                .padding(12)
                .controlSize(.small)
                .tint(Chrome.gold)
            }
            .onAppear {
                if state.audioInputDevices.isEmpty {
                    state.refreshAudioInputDevices()
                }
                if cachedBundledVersion == nil {
                    cachedBundledVersion = AddonInstaller.bundledVersion()
                }
                if cachedSystemVoices.isEmpty {
                    Task.detached(priority: .utility) {
                        let voices = SystemTTSEngine.availableEnglishVoices()
                        await MainActor.run { cachedSystemVoices = voices }
                    }
                }
                state.refreshLocalSpeechModels()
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
        }
    }

    @ViewBuilder
    private var personaTab: some View {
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
                                Text(LLMClient.systemPrompt(for: state.config, character: state.character, isWoWRunning: state.isWoWRunning))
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
                            do {
                                try PromptStore.resetDefaults()
                                promptNotice = nil
                                state.objectWillChange.send()
                            } catch {
                                promptNotice = "Reset failed: \(error.localizedDescription)"
                            }
                        }
                        .buttonStyle(ChromeSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    if let promptNotice {
                        Text(promptNotice)
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text("Spoken delivery")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            InfoHelpBadge(
                                id: "spokenDelivery",
                                text: "Describes how Chromie should sound when speaking aloud (used by conversational rewrites, Read Aloud, and Live Conversation).",
                                state: state
                            )
                            Spacer()
                            Button("Bronze Dragon") {
                                state.config.ttsStyle = "Speak with the resonant, unhurried gravitas of an ancient Bronze Dragon — deep chest warmth, subtle smoky rasp, lightly amused at mortal haste, commanding yet helpful."
                            }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundColor(Chrome.gold)
                        }
                        TextField("Optional, e.g. calm and dryly amused", text: $state.config.ttsStyle, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.caption.weight(.regular))
                            .lineLimit(2...5)
                            .padding(7)
                            .background(Color.black.opacity(0.25))
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                            )
                    }
        }

        SettingsSection(
            title: "Slash Commands",
            helpID: "slashCommands",
            helpText: "Type / in the overlay or in WoW to trigger custom prompts. After changing commands, use /reload in WoW. Existing WoW and addon commands take priority over conflicting custom commands. Declare parameter names in order and use {{name}} in the prompt. The last parameter takes the remaining words; missing values are empty. {{args}} inserts all trailing text.",
            helpState: state
        ) {
            Text("Define parameters in order, for example: /remind · duration action · Remind me in {{duration}} to {{action}}. The final parameter receives the remaining words. Use {{args}} for the entire argument text.")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            Text("After changing commands, use /reload in WoW. Existing WoW and addon commands take priority over conflicting custom commands.")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            if let notice = state.addonNotice {
                Text(notice)
                    .font(.caption2)
                    .foregroundColor(notice.lowercased().contains("failed") ? .orange : Chrome.arcane)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Action commands: /\u{2060}new, /\u{2060}rename <title>, /\u{2060}compact, /\u{2060}snap, /\u{2060}style <mode>, /\u{2060}clear, /\u{2060}help")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(state.config.customCommands) { item in
                HStack(alignment: .top, spacing: 6) {
                    Text(item.usage)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundColor(Chrome.gold)
                        .frame(minWidth: 84, alignment: .leading)
                    Text(item.prompt)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        newCommandName = item.normalizedCommand
                        newCommandPrompt = item.prompt
                        newCommandParameters = item.parameters.joined(separator: " ")
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Edit \(item.normalizedCommand)")
                    Button {
                        state.config.customCommands.removeAll { $0.id == item.id }
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove \(item.normalizedCommand)")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                let parameterNames = newCommandParameters.split { $0.isWhitespace || $0 == "," }.map(String.init)
                let validParameters = CustomSlashCommand.validParameters(parameterNames)
                let draft = CustomSlashCommand(command: newCommandName, prompt: newCommandPrompt, parameters: parameterNames)
                let draftCmd = draft.normalizedCommand
                let isEditing = state.config.customCommands.contains { $0.normalizedCommand == draftCmd }
                HStack(spacing: 6) {
                    TextField("/command", text: $newCommandName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                    TextField("Parameters (e.g. duration action)", text: $newCommandParameters)
                        .textFieldStyle(.roundedBorder)
                    TextField("Prompt ({{name}}, {{args}})", text: $newCommandPrompt)
                        .textFieldStyle(.roundedBorder)
                    Button(isEditing ? "Save" : "Add") {
                        let prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !draftCmd.isEmpty, !prompt.isEmpty, validParameters else { return }
                        if let idx = state.config.customCommands.firstIndex(where: { $0.normalizedCommand == draftCmd }) {
                            state.config.customCommands[idx].prompt = prompt
                            state.config.customCommands[idx].parameters = parameterNames
                        } else {
                            state.config.customCommands.append(CustomSlashCommand(command: draftCmd, prompt: prompt, parameters: parameterNames))
                        }
                        newCommandName = ""
                        newCommandPrompt = ""
                        newCommandParameters = ""
                    }
                    .buttonStyle(ChromeSecondaryButtonStyle())
                    .disabled(draftCmd.isEmpty || newCommandPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validParameters)
                }
                if !validParameters {
                    Text("Parameter names must be unique, start with a letter or underscore, and contain only letters, numbers, or underscores. “args” is reserved.")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                HStack {
                    Spacer()
                    Button("Reset Defaults") {
                        for def in CustomSlashCommand.defaults where !state.config.customCommands.contains(where: { $0.normalizedCommand == def.normalizedCommand }) {
                            state.config.customCommands.append(def)
                        }
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundColor(Chrome.gold)
                }
            }
        }
    }

    @ViewBuilder
    private var aiTab: some View {
        SettingsSection(title: "Chat Inference") {
                    HStack {
                        Text("Provider")
                            .font(.callout)
                        Spacer()
                        Picker("Provider", selection: $state.config.provider) {
                            ForEach(LLMProvider.allCases) { provider in
                                Text(provider.label).tag(provider)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                        .onChange(of: state.config.provider) { _, newProvider in
                            state.discoveredChatModels = []
                            state.chatModelsNote = nil
                            state.connectionTestResult = nil
                            if newProvider == .ollama || newProvider == .lmStudio {
                                state.fetchChatModels()
                            }
                        }
                    }

                    if !state.config.provider.isAnthropic {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Base URL")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                let preset = state.config.provider.presetBaseURL
                                if !preset.isEmpty && state.config.baseURL != preset {
                                    Button("Reset") { state.config.baseURL = "" }
                                        .font(.caption2)
                                        .buttonStyle(.plain)
                                        .foregroundColor(Chrome.gold)
                                }
                            }
                            TextField(
                                state.config.provider.presetBaseURL.isEmpty ? "https://your-gateway.example.com/v1" : state.config.provider.presetBaseURL,
                                text: $state.config.baseURL
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.config.provider.requiresAPIKey ? "API Key" : "API Key (optional)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        SecureField("Paste API key...", text: $state.config.apiKey)
                            .textFieldStyle(.roundedBorder)
                    }

                    ModelInputRow(
                        title: "Model",
                        placeholder: "Enter model ID or click Fetch",
                        model: $state.config.model,
                        discovered: state.discoveredChatModels,
                        isFetching: state.isFetchingChatModels,
                        note: state.chatModelsNote,
                        onFetch: { state.fetchChatModels() }
                    )

                    HStack(spacing: 6) {
                        Toggle("Stream responses", isOn: $state.config.useStreaming)
                            .font(.callout)
                        InfoHelpBadge(
                            id: "streamResponses",
                            text: "Shows words as they arrive via SSE. Turn off if a custom proxy doesn't support streaming.",
                            state: state
                        )
                    }

                    if state.config.provider == .custom {
                        DisclosureGroup("Advanced") {
                            HStack {
                                HStack(spacing: 4) {
                                    Text("Tool Bridge")
                                        .font(.callout)
                                    InfoHelpBadge(
                                        id: "toolBridge",
                                        text: "Controls execution of tool calls not handled by local integrations. Auto tries Bifrost's /mcp/tool/execute endpoint and reports unavailable on HTTP 404 or 405; other errors are reported to the model. Disable the bridge if your endpoint does not support it.",
                                        state: state
                                    )
                                }
                                Spacer()
                                Picker("", selection: $state.config.toolBridgeMode) {
                                    ForEach(ToolBridgeMode.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                            }
                            .padding(.top, 4)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Embedding model (optional)")
                                    .font(.caption.weight(.semibold))
                                TextField("On-device search", text: $state.config.embeddingModel)
                                    .textFieldStyle(.roundedBorder)
                                Text("When set, chat history and memory are sent to this AI endpoint for semantic search.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        }

                    HStack(spacing: 8) {
                        GoldTestButton(title: "Test", isTesting: state.isTestingConnection) {
                            state.testConnection()
                        }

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

        SettingsSection(
            title: "Web Search",
            helpID: "braveWebSearch",
            helpText: "Enables the web_search tool in both text chat and live voice calls using Brave Search. Without a key, Chromie falls back to Warcraft Wiki.",
            helpState: state
        ) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Brave Search API Key (optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                SecureField("Paste Brave Search API key...", text: $state.config.braveSearchAPIKey)
                    .textFieldStyle(.roundedBorder)
            }
            let hasBrave = !state.config.braveSearchAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Text(hasBrave ? "Brave Search active for chat and live voice." : "Using Warcraft Wiki fallback until a Brave key is added.")
                .font(.caption2)
                .foregroundColor(hasBrave ? .green.opacity(0.85) : .secondary)
        }
    }

    @ViewBuilder
    private var voiceTab: some View {
        SettingsSection(
            title: "Microphone",
            helpID: "micInput",
            helpText: "Shared by both Dictation and Live Conversation. Multi-channel USB interfaces can pick a specific input channel.",
            helpState: state
        ) {
            let defaultDev = AudioInputHelper.defaultInputDevice()
            let selectedDev = AudioInputHelper.effectiveDevice(forUID: state.config.micDeviceUID)
            HStack {
                Text("Input Device")
                    .font(.callout)
                Spacer()
                Picker("Input Device", selection: $state.config.micDeviceUID) {
                    Text("System Default (\(defaultDev?.name ?? "None"))").tag("")
                    ForEach(state.audioInputDevices) { dev in
                        Text(dev.channelCount > 2 ? "\(dev.name) (\(dev.channelCount)ch)" : dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                .onChange(of: state.config.micDeviceUID) { _, _ in
                    state.config.micChannel = 0
                    state.micTestResult = nil
                }
            }

            HStack(spacing: 8) {
                GoldTestButton(title: "Test", isTesting: state.isTestingMic) {
                    state.testMicrophone()
                }
                Button("Refresh") {
                    state.refreshAudioInputDevices()
                }
                .buttonStyle(ChromeSecondaryButtonStyle())
                Spacer()
            }

            DisclosureGroup("Advanced") {
                VStack(alignment: .leading, spacing: 8) {
                    if let dev = selectedDev, dev.channelCount > 1 {
                        HStack {
                            Text("Input Channel")
                                .font(.callout)
                            Spacer()
                            Picker("Input Channel", selection: $state.config.micChannel) {
                                Text("Auto (Channel 1)").tag(0)
                                ForEach(1...dev.channelCount, id: \.self) { ch in
                                    Text("Channel \(ch)").tag(ch)
                                }
                            }
                            .labelsHidden()
                            .frame(width: Chrome.pickerWidth, alignment: .trailing)
                        }
                    }
                    Toggle("Prevent speaker echo (pause mic while speaking)", isOn: $state.config.liveEchoGuard)
                        .font(.callout)
                }
                .padding(.top, 4)
            }

            if let micResult = state.micTestResult {
                Text(micResult)
                    .font(.caption)
                    .foregroundColor(state.micTestSuccess ? .green : .orange)
                    .textSelection(.enabled)
            }
        }
        SettingsSection(
            title: "Voice & Delivery",
            helpID: "voiceDelivery",
            helpText: "Shared by both Read Aloud and Live Conversation.",
            helpState: state
        ) {
            HStack {
                HStack(spacing: 4) {
                    Text("Accent")
                        .font(.callout)
                    InfoHelpBadge(
                        id: "ttsAccent",
                        text: "Changes how supported voices pronounce words. An explicitly selected macOS voice takes precedence.",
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

            DisclosureGroup("Pitch and Speed") {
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
                .padding(.top, 4)
            }
        }


        SettingsSection(title: "Read Aloud") {
                    HStack {
                        HStack(spacing: 4) {
                            Text("Provider")
                                .font(.callout)
                            InfoHelpBadge(
                                id: "ttsProvider",
                                text: state.config.ttsProvider.help,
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
                        .onChange(of: state.config.ttsProvider) { _, newProvider in
                            state.discoveredTTSModels = []
                            state.ttsModelsNote = nil
                            state.voiceTestResult = nil
                            state.availableTTSVoices = (newProvider == .openaiCompatible && state.config.ttsBaseURL.contains("api.openai.com"))
                                ? TTSVoiceCatalog.openAIVoices
                                : TTSVoiceCatalog.classicGeminiVoices
                            state.ttsVoiceCatalogNote = nil
                        }
                    }

                    HStack(spacing: 6) {
                        Toggle("Auto-speak new replies", isOn: $state.config.ttsAutoSpeak)
                            .font(.callout)
                        InfoHelpBadge(
                            id: "ttsAutoSpeak",
                            text: "Automatically reads new Chromie replies aloud as soon as they finish generating.",
                            state: state
                        )
                    }

                    HStack {
                        HStack(spacing: 4) {
                            Text("Delivery")
                                .font(.callout)
                            InfoHelpBadge(
                                id: "ttsConversational",
                                text: "Conversational rewrites replies into 2–4 natural spoken sentences using your AI model. Verbatim reads the reply word-for-word.",
                                state: state
                            )
                        }
                        Spacer()
                        Picker("Delivery", selection: $state.config.ttsConversational) {
                            Text("Conversational").tag(true)
                            Text("Verbatim").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }
                    if state.config.ttsProvider == .system {
                        HStack {
                            Text("Voice")
                                .font(.callout)
                            Spacer()
                            Picker("Voice", selection: Binding(
                                get: { cachedSystemVoices.contains(where: { $0.identifier == state.config.ttsVoice }) ? state.config.ttsVoice : "" },
                                set: { state.config.ttsVoice = $0 }
                            )) {
                                Text("Automatic").tag("")
                                ForEach(cachedSystemVoices, id: \.identifier) { v in
                                    let q = v.quality == .premium ? " (Premium)" : (v.quality == .enhanced ? " (Enhanced)" : "")
                                    Text("\(v.name)\(q)").tag(v.identifier)
                                }
                            }
                            .labelsHidden()
                            .frame(width: Chrome.pickerWidth, alignment: .trailing)
                        }
                    } else {
                        DisclosureGroup("Connection Settings") {
                        VStack(alignment: .leading, spacing: 8) {
                        if state.config.ttsProvider == .openaiCompatible {
                            URLPresetRow(
                                title: "Base URL",
                                placeholder: "https://api.openai.com/v1",
                                url: $state.config.ttsBaseURL,
                                presets: [
                                    ("OpenAI", "https://api.openai.com/v1"),
                                    ("Custom AI URL", state.config.customBaseURL),
                                ]
                            )
                        } else if state.config.ttsProvider == .realtime {
                            URLPresetRow(
                                title: "WebSocket URL",
                                placeholder: "wss://...",
                                url: $state.config.ttsBaseURL,
                                presets: [
                                    ("Gemini Live", TTSProvider.realtime.defaultBaseURL),
                                    ("Custom AI URL", state.config.customBaseURL),
                                ]
                            )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("API Key")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            SecureField("Paste API key...", text: $state.config.ttsAPIKey)
                                .textFieldStyle(.roundedBorder)
                        }

                        ModelInputRow(
                            title: "Model",
                            placeholder: "Enter model ID or click Fetch",
                            model: $state.config.ttsModel,
                            discovered: state.discoveredTTSModels,
                            isFetching: state.isFetchingTTSModels,
                            note: state.ttsModelsNote,
                            onFetch: { state.fetchTTSModels() }
                        )
                        }
                        .padding(.top, 4)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Voice")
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
                            TextField("Enter voice or browse", text: $state.config.ttsVoice)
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

                    }
                    HStack(spacing: 8) {
                        GoldTestButton(title: "Test", isTesting: state.isTestingVoice) {
                            state.testVoice()
                        }
                    }
                    if let result = state.voiceTestResult {
                        Text(result)
                            .font(.caption)
                            .foregroundColor(state.voiceTestSuccess ? .green : .red)
                            .textSelection(.enabled)
                    }

                }
                SettingsSection(
                    title: "Live Conversation",
                    helpID: "liveVoice",
                    helpText: "Two-way voice conversation using Gemini Live or an OpenAI-compatible Realtime endpoint. Uses its own connection settings and shares Persona, Character & Tools.",
                    helpState: state
                ) {
                    Text("Two-way voice call — uses its own URL, key, and model while active.")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.55))

                    ShortcutRecorderRow(title: "Shortcut", shortcut: $state.config.liveCallShortcut, state: state)

                    DisclosureGroup("Connection Settings") {
                        VStack(alignment: .leading, spacing: 8) {
                            URLPresetRow(
                                title: "WebSocket URL",
                                placeholder: TTSProvider.realtime.defaultBaseURL,
                                url: $state.config.liveBaseURL,
                                presets: [
                                    ("Gemini Live", TTSProvider.realtime.defaultBaseURL),
                                    ("Custom AI URL", state.config.customBaseURL),
                                ]
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                Text("API Key")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                                SecureField("Paste API key...", text: $state.config.liveAPIKey)
                                    .textFieldStyle(.roundedBorder)
                            }
                            ModelInputRow(
                                title: "Model",
                                placeholder: "Enter model ID or click Fetch",
                                model: $state.config.liveModel,
                                discovered: state.discoveredLiveModels,
                                isFetching: state.isFetchingLiveModels,
                                note: state.liveModelsNote,
                                onFetch: { state.fetchLiveModels() }
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Voice")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button(showLiveVoices ? "Hide Voices" : "Browse Voices") {
                                        showLiveVoices.toggle()
                                        if showLiveVoices {
                                            state.fetchTTSVoices(useLiveKey: true)
                                        }
                                    }
                                    .font(.caption2)
                                    .buttonStyle(.plain)
                                    .foregroundColor(Chrome.gold)
                                }
                                TextField("Enter voice (e.g. Kore) or browse", text: $state.config.liveVoice)
                                    .textFieldStyle(.roundedBorder)
                                if showLiveVoices {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 2) {
                                            ForEach(state.availableTTSVoices.prefix(40)) { v in
                                                Button {
                                                    state.config.liveVoice = v.name
                                                    showLiveVoices = false
                                                } label: {
                                                    HStack {
                                                        Text(v.name)
                                                            .font(.caption.weight(.medium))
                                                            .foregroundColor(state.config.liveVoice == v.name ? Chrome.gold : .white)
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
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .background(SlimScrollbars())
                                    .frame(maxHeight: 110)
                                    .background(Color.black.opacity(0.25))
                                    .cornerRadius(6)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }

                    HStack(spacing: 8) {
                        GoldTestButton(title: "Test", isTesting: state.isTestingLive) {
                            state.testLive()
                        }
                    }

                    if let result = state.liveTestResult {
                        Text(result)
                            .font(.caption)
                            .foregroundColor(state.liveTestSuccess ? .green : .red)
                            .textSelection(.enabled)
                    }
                }
                        SettingsSection(
                            title: "Dictation",
                            helpID: "stt",
                            helpText: "Click the microphone to start or stop dictating. \(state.config.sttProvider.help)",
                            helpState: state
                        ) {
                            HStack {
                                Text("Provider")
                                    .font(.callout)
                                Spacer()
                                Picker("STT Provider", selection: $state.config.sttProvider) {
                                    ForEach(STTProvider.allCases) { p in
                                        let suffix = (p == .parakeet && state.parakeetInstalled) ? " (Detected)" : ""
                                        Text("\(p.label)\(suffix)").tag(p)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                                .onChange(of: state.config.sttProvider) { _, _ in
                                    state.discoveredSTTModels = []
                                    state.sttModelsNote = nil
                                    state.refreshLocalSpeechModels()
                                }
                            }

                            let sttModel = state.config.sttModel.lowercased()
                            if state.config.sttProvider == .openaiCompatible,
                               sttModel.contains("live") || sttModel.contains("tts") {
                                HStack(alignment: .top, spacing: 6) {
                                    Text("Choose a transcription model, not a read-aloud or live conversation model.")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            HStack {
                                Toggle("Send automatically after dictation", isOn: $state.config.sttAutoSend)
                                    .font(.callout)
                                    .help("Off: the transcript appears in the Ask field so you can edit it. On: it is sent immediately.")
                                Spacer()
                            }

                            Toggle("Remove filler words", isOn: $state.config.sttCleanup)
                                .font(.callout)

                            HStack {
                                Text("Trigger")
                                    .font(.callout)
                                Spacer()
                                Picker("Dictation Trigger", selection: $state.config.dictationTriggerMode) {
                                    ForEach(DictationTriggerMode.allCases) { mode in
                                        Text(mode == .toggle ? "Toggle" : "Push-to-Talk").tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                            }

                            ShortcutRecorderRow(title: "Shortcut", shortcut: $state.config.dictationShortcut, state: state)

                            HStack {
                                HStack(spacing: 4) {
                                    Text("Spoken language")
                                        .font(.callout)
                                    InfoHelpBadge(
                                        id: "sttLanguage",
                                        text: "The language you speak into the microphone. It does not change the read-aloud voice.",
                                        state: state
                                    )
                                }
                                Spacer()
                                Picker("Spoken language", selection: $state.config.sttLanguage) {
                                    ForEach(SpeechLanguage.all) { lang in
                                        Text(lang.label).tag(lang.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: Chrome.pickerWidth, alignment: .trailing)
                            }

                            switch state.config.sttProvider {
                            case .apple:
                                EmptyView()
                            case .parakeet:
                                if !state.parakeetInstalled {
                                    HStack(spacing: 8) {
                                        Text("Parakeet v3 (~600 MB) not downloaded")
                                            .font(.caption2)
                                            .foregroundColor(.orange)
                                        Spacer()
                                        Button(state.isDownloadingSpeechModel ? "Downloading..." : "Download") {
                                            state.downloadParakeetModel()
                                        }
                                        .buttonStyle(ChromeSecondaryButtonStyle())
                                        .disabled(state.isDownloadingSpeechModel)
                                    }
                                }
                            case .localWhisper, .openaiCompatible, .gemini:
                                DisclosureGroup("Connection Settings") {
                                    VStack(alignment: .leading, spacing: 8) {
                                        if state.config.sttProvider == .localWhisper {
                                            VStack(alignment: .leading, spacing: 6) {
                                                HStack {
                                                    Text("Whisper model")
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundColor(.secondary)
                                                    Spacer()
                                                    if !state.discoveredWhisperModels.isEmpty {
                                                        Menu("Pick (\(state.discoveredWhisperModels.count))") {
                                                            ForEach(state.discoveredWhisperModels, id: \.path) { url in
                                                                Button(url.lastPathComponent) {
                                                                    state.config.sttModel = url.path
                                                                }
                                                            }
                                                        }
                                                        .font(.caption2)
                                                        .menuStyle(.borderlessButton)
                                                        .fixedSize()
                                                    }
                                                    Menu(state.isDownloadingSpeechModel ? "Downloading..." : "Download") {
                                                        ForEach(WhisperModelPreset.presets) { preset in
                                                            Button("\(preset.label) (\(preset.sizeLabel))") {
                                                                state.downloadWhisperModel(preset)
                                                            }
                                                        }
                                                    }
                                                    .font(.caption2)
                                                    .menuStyle(.borderlessButton)
                                                    .fixedSize()
                                                    .disabled(state.isDownloadingSpeechModel)
                                                }
                                                TextField(
                                                    state.discoveredWhisperModels.first?.path ?? "Path to ggml-*.bin model file",
                                                    text: $state.config.sttModel
                                                )
                                                .textFieldStyle(.roundedBorder)
                                                if state.whisperCLIPath == nil {
                                                    Text("Install whisper-cli (`brew install whisper-cpp`) to transcribe locally.")
                                                        .font(.caption2).foregroundColor(.orange)
                                                }
                                            }
                                        } else {
                                            if state.config.sttProvider == .openaiCompatible {
                                                URLPresetRow(
                                                    title: "Base URL",
                                                    placeholder: "https://api.openai.com/v1",
                                                    url: $state.config.sttBaseURL,
                                                    presets: [
                                                        ("OpenAI", "https://api.openai.com/v1"),
                                                        ("Custom AI URL", state.config.customBaseURL),
                                                    ]
                                                )
                                            }
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text("API Key")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(.secondary)
                                                SecureField("Paste API key...", text: $state.config.sttAPIKey)
                                                    .textFieldStyle(.roundedBorder)
                                            }
                                            ModelInputRow(
                                                title: "Model",
                                                placeholder: "Enter model ID or click Fetch",
                                                model: $state.config.sttModel,
                                                discovered: state.discoveredSTTModels,
                                                isFetching: state.isFetchingSTTModels,
                                                note: state.sttModelsNote,
                                                onFetch: { state.fetchSTTModels() }
                                            )
                                        }
                                    }
                                    .padding(.top, 4)
                                }
                            }
                            if let note = state.speechModelDownloadNote {
                                Text(note)
                                    .font(.caption2)
                                    .foregroundColor(note.hasPrefix("Download failed") ? .red : .green)
                            }

                            HStack(spacing: 8) {
                                let testingActive = state.isTestingDictation && state.isRecordingVoice
                                let transcribing = state.isTestingDictation && state.isTranscribingDictation
                                GoldTestButton(
                                    title: testingActive ? "Stop" : "Test",
                                    isTesting: transcribing,
                                    isDisabled: !state.isTestingDictation && (state.isRecordingVoice || state.isTranscribingDictation)
                                ) {
                                    state.testDictation()
                                }
                            }

                            if let result = state.dictationTestResult {
                                Text(result)
                                    .font(.caption)
                                    .foregroundColor(state.isTestingDictation ? Chrome.gold : (state.dictationTestSuccess ? .green : .red))
                                    .textSelection(.enabled)
                            }
                            Color.clear
                                .frame(height: 0)
                                .onDisappear {
                                    if state.isTestingDictation && state.isRecordingVoice {
                                        state.cancelDictationTest()
                                    }
                                }
        }
    }

    @ViewBuilder
    private var wowTab: some View {
        SettingsSection(
                            title: "Add-ons",
                            helpID: "wowAddons",
                            helpText: "Installs the Chromie addon (chat tab, /ask, /way) into detected WoW clients and enables it per character. Removal only touches this addon; chat history stays in ~/Library/Application Support/Chromie.",
                            helpState: state,
                            trailing: { addonsMenu }
                        ) {
                            HStack(spacing: 6) {
                                Text("Bundled addon: Chromie \(cachedBundledVersion ?? "not bundled")")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.6))
                                Spacer()
                                Button("Rescan") {
                                    state.refreshWoWClients()
                                    cachedBundledVersion = AddonInstaller.bundledVersion()
                                }
                                    .font(.caption2)
                                    .buttonStyle(.plain)
                                    .foregroundColor(Chrome.gold)

                            }

                            if state.wowClients.contains(where: { $0.root.lastPathComponent == "_forever_" }) {
                                let installed = state.wowClients.contains { client in
                                    FileManager.default.fileExists(atPath: client.addonsURL
                                        .appendingPathComponent("QuestieDB/QuestieDB_Forever.toc").path)
                                }
                                HStack {
                                    Text("QuestieDB")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white.opacity(0.9))
                                    Spacer()
                                    Text(installed ? "Installed" : "Not installed")
                                        .font(.caption2)
                                        .foregroundColor(installed ? .green.opacity(0.85) : .secondary)
                                }
                            }

                            if state.wowClients.isEmpty {
                                Text("No World of Warcraft installs found under /Applications, ~/Applications, or ~/Games.")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.5))
                            }

                            ForEach(state.wowClients) { client in
                                let installed = AddonInstaller.version(inAddon: client.addonURL)
                                let bundled = cachedBundledVersion
                                let cmp: ComparisonResult? = {
                                    guard let inst = installed, let bnd = bundled else { return nil }
                                    return inst.compare(bnd, options: .numeric)
                                }()
                                let upToDate = cmp != nil && cmp != .orderedAscending
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(client.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.white.opacity(0.9))
                                        Text(installed.map {
                                            if cmp == .orderedDescending { return "v\($0) (newer)" }
                                            return upToDate ? "v\($0)" : "v\($0) → v\(bundled ?? "?")"
                                        } ?? "not installed")
                                            .font(.caption2)
                                            .foregroundColor(installed == nil ? .orange : (upToDate ? .green : .yellow))
                                        Spacer()

                                        if installed != nil {
                                            if cmp == .orderedDescending {
                                                Text("Newer installed")
                                                    .font(.caption2)
                                                    .foregroundColor(.green.opacity(0.85))
                                            } else if upToDate {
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
                                    .help(client.root.path)
                                }
                                .padding(.vertical, 2)
                            }



                            if let notice = state.addonNotice {
                                Text(notice)
                                    .font(.caption2)
                                    .foregroundColor(notice.lowercased().contains("failed") ? .orange : Chrome.arcane)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                        }
                        SettingsSection(title: "In-Game Connection") {
                            HStack {
                                Text("Chromie chat")
                                    .font(.callout)
                                Spacer()
                                Text(state.wowConnectionStatus)
                                    .font(.caption)
                                    .foregroundColor(state.wowConnectionStatus == "Listening" ? .green : .orange)
                            }
                            if state.wowClients.contains(where: { $0.root != state.config.wowRoot }) {
                                Picker("Character data from", selection: Binding(
                                    get: { state.config.wowRoot },
                                    set: { state.selectWoWClient($0) }
                                )) {
                                    if !state.wowClients.contains(where: { $0.root == state.config.wowRoot }) {
                                        Text(WoWClient(id: state.config.wowRoot.path, root: state.config.wowRoot).name)
                                            .tag(state.config.wowRoot)
                                    }
                                    ForEach(state.wowClients) { client in
                                        Text(client.name).tag(client.root)
                                    }
                                }
                            }
                            Toggle("Refresh character automatically", isOn: $state.config.autoRefreshCharacter)
                                .font(.callout)
        }
    }

    @ViewBuilder
    private var hudTab: some View {
        SettingsSection(title: "Overlay") {
                    HStack {
                        HStack(spacing: 4) {
                            Text("Appearance")
                                .font(.callout)
                            InfoHelpBadge(
                                id: "overlayStyle",
                                text: "Glass keeps a soft dark tint in-game. WoW Tracker blends cleanly over the world with sharp Questie-style drop shadows.",
                                state: state
                            )
                        }
                        Spacer()
                        Picker("Appearance", selection: $state.config.overlayStyle) {
                            ForEach(OverlayStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: Chrome.pickerWidth, alignment: .trailing)
                    }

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

        SettingsSection(title: "Shortcuts") {
            ShortcutRecorderRow(title: "Show / Hide Overlay", shortcut: $state.config.overlayShortcut, state: state)
            ShortcutRecorderRow(title: "Click-Through Lock", shortcut: $state.config.lockShortcut, state: state)
        }
    }
    @ViewBuilder
    private var accessTab: some View {
        SettingsSection(title: "macOS Permissions") {
                            PermissionRow(
                                icon: "mic",
                                title: "Microphone",
                                subtitle: "Needed for voice dictation",
                                status: state.micPermission,
                                isGranted: state.micPermission == "Granted",
                                buttonTitle: state.micPermission == "Granted" ? "Recheck" : (state.micPermission == "Not requested" ? "Allow" : "Open Settings")
                            ) {
                                if state.micPermission == "Granted" {
                                    state.refreshPermissions()
                                } else if state.micPermission == "Not requested" {
                                    state.requestMicPermission()
                                } else {
                                    openPrivacyPane("Privacy_Microphone")
                                }
                            }

                            PermissionRow(
                                icon: "waveform",
                                title: "Speech Recognition",
                                subtitle: "Needed only for macOS dictation",
                                status: state.speechPermission,
                                isGranted: state.speechPermission == "Granted",
                                buttonTitle: state.speechPermission == "Granted" ? "Recheck" : (state.speechPermission == "Not requested" ? "Allow" : "Open Settings")
                            ) {
                                if state.speechPermission == "Granted" {
                                    state.refreshPermissions()
                                } else if state.speechPermission == "Not requested" {
                                    state.requestSpeechPermission()
                                } else {
                                    openPrivacyPane("Privacy_SpeechRecognition")
                                }
                            }

                            PermissionRow(
                                icon: "rectangle.dashed.badge.record",
                                title: "Screen Recording",
                                subtitle: "Needed for live WoW questions and Snap",
                                status: state.hasScreenPermission ? "Granted" : "Not granted",
                                isGranted: state.hasScreenPermission,
                                buttonTitle: state.hasScreenPermission ? "Recheck" : "Open Settings",
                                action: {
                                    if !state.hasScreenPermission {
                                        ScreenCapture.requestPermission()
                                    }
                                    state.refreshPermissions()
                                }
                            ) {
                                if !state.hasScreenPermission {
                                    HStack(spacing: 8) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                                            .resizable()
                                            .frame(width: 28, height: 28)
                                            .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                                        Text("Drag into System Settings if Chromie is missing")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
        }
    }
}

