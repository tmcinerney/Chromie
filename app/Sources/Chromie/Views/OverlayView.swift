import AppKit
import AVFoundation
import SwiftUI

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
                    colors: [Chrome.gold.opacity(0.35), Color.purple.opacity(0.35)],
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
    @ViewState private var pendingHistoryID: UUID?
    @ViewState private var deletingChat = false
    @ViewState private var copiedEntryID: UUID?
    @ViewState private var copiedImageID: UUID?
    @ViewState private var showReminders = false

    private var showChrome: Bool {
        !state.config.minimalInGame
            || state.showSettings
            || !state.isWoWActive
            || state.isHoveringOverlay
            || !state.draftQuestion.isEmpty
            || state.pendingImageBase64 != nil
            || !state.dueReminders.isEmpty
            || state.entries.isEmpty
    }

    private var isTrackerResting: Bool {
        state.config.overlayStyle == .wowTracker && !showChrome
    }

    private var useFloatingChrome: Bool {
        state.config.minimalInGame && !state.showSettings && !state.isCollapsed && !state.entries.isEmpty
    }

    var body: some View {
        Group {
            if useFloatingChrome {
                ZStack {
                    messageFeed
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        headerBar
                        sessionBar
                    }
                    .background(.ultraThinMaterial)
                    .background(Color.black.opacity(0.60))
                    .opacity(showChrome ? 1 : 0)
                    .allowsHitTesting(showChrome)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    inputBar
                        .background(.ultraThinMaterial)
                        .background(Color.black.opacity(0.60))
                        .opacity(showChrome ? 1 : 0)
                        .allowsHitTesting(showChrome)
                }
            } else {
                VStack(spacing: 0) {
                    headerBar
                    if !state.isCollapsed {
                        if state.showSettings {
                            SettingsView(state: state)
                        } else {
                            sessionBar
                            messageFeed
                            inputBar
                        }
                    }
                }
            }
        }
        .background(
            ZStack {
                if !isTrackerResting {
                    Color.black.opacity(showChrome ? 0.55 : 0.28)
                }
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
                .stroke(Color.white.opacity(showChrome ? 0.15 : 0.0), lineWidth: 1)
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
        .alert(deletingChat ? "Delete this chat?" : "Clear this chat?", isPresented: Binding(
            get: { pendingHistoryID != nil },
            set: { if !$0 { pendingHistoryID = nil } }
        ), presenting: pendingHistoryID) { id in
            Button(deletingChat ? "Delete Chat" : "Clear Chat", role: .destructive) {
                guard state.activeSessionID == id else { return }
                if deletingChat { state.deleteActiveSession() } else { state.clearHistory() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the chat from history and search. Approved memory stays.")
        }
        .alert("Could Not Save History", isPresented: $state.historySaveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your chat has not changed.")
        }
    }

    @ViewBuilder
    private var headerBar: some View {
            VStack(spacing: 0) {
                HStack(spacing: Chrome.itemSpacing) {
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
                .help("Character context comes from WoW SavedVariables. \"Adventurer\" means none found yet — log in with the Chromie addon enabled to sync.")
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
                .help(!state.isWatching ? "Listen for WoW questions" : "Pause WoW questions")

                WindowDragArea()
                    .frame(minWidth: 8, maxHeight: 22)
                Button {
                    showReminders.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: state.dueReminders.isEmpty ? "bell" : "bell.badge.fill")
                        if !state.reminders.isEmpty { Text("\(state.reminders.count)").font(.caption2) }
                    }
                    .foregroundColor(state.dueReminders.isEmpty ? .secondary : Chrome.gold)
                }
                .buttonStyle(.plain)
                .help("Reminders")
                .popover(isPresented: $showReminders) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Reminders").font(.headline)
                        Text("Checked while Chromie is running, using the latest synced character data.")
                            .font(.caption).foregroundColor(.secondary)
                        if let error = state.reminderError {
                            Text(error).font(.caption).foregroundColor(.orange)
                        }
                        if state.reminders.isEmpty {
                            Text("No pending reminders. Ask Chromie to create one.").font(.caption)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(state.reminders) { reminder in
                                        HStack(alignment: .top) {
                                            VStack(alignment: .leading) {
                                                Text(reminder.text)
                                                Text(reminder.triggerSummary).font(.caption).foregroundColor(.secondary)
                                                if state.dueReminders.contains(reminder) {
                                                    Text("Due").font(.caption.bold()).foregroundColor(Chrome.gold)
                                                }
                                            }
                                            Spacer()
                                            Button("Done") { state.completeReminder(reminder) }
                                        }
                                    }
                                }
                            }.frame(maxHeight: 250)
                        }
                    }.padding().frame(width: 320)
                }


                ChromeIconButton(
                    systemName: state.isClickThrough ? "lock.fill" : "lock.open",
                    size: 14,
                    tint: state.isClickThrough ? .orange : .secondary,
                    helpText: state.isClickThrough ? "Click-through ON (⌘⇧L or menu bar to unlock)" : "Enable click-through mode (⌘⇧L)"
                ) {
                    state.toggleClickThrough()
                }

                ChromeIconButton(
                    systemName: state.showSettings ? "bubble.left.and.bubble.right" : "gearshape",
                    size: 13,
                    tint: state.showSettings ? Chrome.gold : .secondary,
                    helpText: state.showSettings ? "Back to chat (⌘,)" : "Settings (⌘,)"
                ) {
                    state.showSettings.toggle()
                }

                Spacer().frame(width: 6)

                ChromeIconButton(
                    systemName: state.isCollapsed ? "chevron.up" : "minus",
                    size: 13,
                    helpText: state.isCollapsed ? "Expand overlay" : "Collapse to title bar"
                ) {
                    state.toggleCollapsed()
                }

                ChromeIconButton(
                    systemName: "xmark.circle.fill",
                    size: 14,
                    helpText: "Hide overlay"
                ) {
                    state.setOverlayVisible(false)
                }
                }
                .frame(height: Chrome.headerHeight)
                .padding(.horizontal, Chrome.horizontalPadding)
                .background(Color.black.opacity(0.35))

                Divider().overlay(Color.white.opacity(0.12))
                if !state.dueReminders.isEmpty {
                    HStack {
                        Image(systemName: "bell.badge.fill").foregroundColor(Chrome.gold)
                        Text(state.dueReminders.map(\.text).joined(separator: " • "))
                            .font(.caption).lineLimit(2)
                        Spacer()
                        Button("Reminders") { showReminders = true }.buttonStyle(.plain)
                    }
                    .padding(.horizontal, Chrome.horizontalPadding)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.5))
                }
            }
            .opacity(showChrome ? 1 : 0)
            .allowsHitTesting(showChrome)
    }

    @ViewBuilder
    private var sessionBar: some View {
        VStack(spacing: 0) {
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
                    if !state.entries.isEmpty {
                        Button("Review This Chat for Memory…") {
                            state.memoryReviewChatID = state.activeSessionID
                            state.settingsTab = .memory
                            state.showSettings = true
                        }
                        Button("Clear Chat…", role: .destructive) {
                            deletingChat = false
                            pendingHistoryID = state.activeSessionID
                        }
                    }
                    if state.sessions.count > 1 {
                        Button("Delete Current Chat…", role: .destructive) {
                            deletingChat = true
                            pendingHistoryID = state.activeSessionID
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: Chrome.smallIconSize + 2, weight: .medium))
                        Text(state.activeSession.title)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 10)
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
                        .font(.system(size: Chrome.iconFontSize, weight: .medium))
                        .foregroundColor(Chrome.gold)
                        .frame(width: Chrome.iconFrame, height: Chrome.iconFrame)
                        .contentShape(Rectangle())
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
                        .foregroundColor(Chrome.gold)
                }
                .buttonStyle(.plain)
                .disabled(state.isCompacting)
            }
        }
        .frame(height: Chrome.rowHeight)
        .padding(.horizontal, Chrome.horizontalPadding)
        .background(Chrome.barBackground)

        Divider().overlay(Chrome.dividerTint)
        }
        .opacity(showChrome ? 1 : 0)
        .allowsHitTesting(showChrome)
    }

    @ViewBuilder
    private var messageFeed: some View {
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
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !state.activeSession.summary.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Button {
                                    state.showMemorySummary.toggle()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "brain.head.profile")
                                            .font(.caption2)
                                            .foregroundColor(Chrome.gold)
                                        Text("Memory Summary")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(Chrome.gold)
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
                            .background(Chrome.gold.opacity(0.08))
                            .cornerRadius(8)
                        }
                        ForEach(state.entries) { entry in
                            VStack(alignment: .leading, spacing: 8) {
                                // Player message
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(state.character.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(state.character.classColor)
                                        if entry.hasScreenshot {
                                            Label("Snap", systemImage: "camera.fill")
                                                .font(.caption2)
                                                .foregroundColor(Chrome.gold)
                                        }
                                    }
                                    Text(entry.question)
                                        .font(.system(size: 13 * state.config.fontScale))
                                        .foregroundColor(.white)
                                    if let shotName = entry.screenshotPath {
                                        let shotURL = AppPaths.capturesDirectory.appendingPathComponent(shotName)
                                        if let img = CaptureImageCache.image(for: shotURL) {
                                            ZStack(alignment: .topTrailing) {
                                                Button {
                                                    NSWorkspace.shared.open(shotURL)
                                                } label: {
                                                    Image(nsImage: img)
                                                        .resizable()
                                                        .aspectRatio(contentMode: .fit)
                                                        .frame(maxWidth: .infinity, maxHeight: 140, alignment: .leading)
                                                        .cornerRadius(7)
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 7)
                                                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                                .help("Click to open full screenshot")

                                                Button {
                                                    NSPasteboard.general.clearContents()
                                                    NSPasteboard.general.writeObjects([img])
                                                    copiedImageID = entry.id
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                                        if copiedImageID == entry.id { copiedImageID = nil }
                                                    }
                                                } label: {
                                                    Image(systemName: copiedImageID == entry.id ? "checkmark" : "doc.on.doc")
                                                        .font(.caption2)
                                                        .foregroundColor(copiedImageID == entry.id ? .green : .white)
                                                        .padding(5)
                                                        .background(Color.black.opacity(0.65))
                                                        .cornerRadius(5)
                                                }
                                                .buttonStyle(.plain)
                                                .padding(5)
                                                .help("Copy screenshot to clipboard")
                                            }
                                            .padding(.top, 2)
                                        }
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isTrackerResting
                                        ? Color.black.opacity(0.45)
                                        : Color.white.opacity(0.05)
                                )
                                .cornerRadius(8)

                                // Companion response
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(state.config.companionName.isEmpty ? "Chromie" : state.config.companionName)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                                            .help(entry.provider)
                                        if !isTrackerResting && !entry.isLoading && !entry.answer.isEmpty && !entry.answer.hasPrefix("_Running ") {
                                            Button {
                                                state.toggleSpeak(entry: entry)
                                            } label: {
                                                Image(systemName: state.speakingEntryID == entry.id ? "stop.circle.fill" : "speaker.wave.2")
                                                    .font(.caption2)
                                                    .foregroundColor(state.speakingEntryID == entry.id ? .orange : .white.opacity(0.45))
                                            }
                                            .buttonStyle(.plain)
                                            .help(state.speakingEntryID == entry.id ? "Stop speaking" : "Read aloud")
                                            Button {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(entry.answer, forType: .string)
                                                copiedEntryID = entry.id
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                                    if copiedEntryID == entry.id { copiedEntryID = nil }
                                                }
                                            } label: {
                                                Image(systemName: copiedEntryID == entry.id ? "checkmark" : "doc.on.doc")
                                                    .font(.caption2)
                                                    .foregroundColor(copiedEntryID == entry.id ? .green : .white.opacity(0.45))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Copy answer to clipboard")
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
                                        MarkdownBlocksView(text: entry.answer, fontScale: state.config.fontScale, onWay: { x, y in state.copyWay(x: x, y: y, entryID: entry.id) })
                                            .environment(\.openURL, OpenURLAction { url in
                                                guard url.scheme == "chromie-way" else { return .systemAction }
                                                let pair = url.absoluteString.replacingOccurrences(of: "chromie-way:", with: "")
                                                let parts = pair.split(separator: ",")
                                                guard parts.count == 2 else { return .systemAction }
                                                state.copyWay(
                                                    x: parts[0].trimmingCharacters(in: .whitespaces),
                                                    y: parts[1].trimmingCharacters(in: .whitespaces),
                                                    entryID: entry.id
                                                )
                                                return .handled
                                            })

                                        if state.copiedWayEntry == entry.id, let copied = state.copiedWayLabel {
                                            Label("Copied \(copied)", systemImage: "mappin.and.ellipse")
                                                .font(.caption2)
                                                .foregroundColor(.green)
                                        }

                                        if entry.provider == "Error" {
                                            Text("Error")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(.red)
                                        }
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isTrackerResting
                                        ? Color.black.opacity(0.45)
                                        : Chrome.gold.opacity(0.06)
                                )
                                .cornerRadius(8)
                            }
                            .id(entry.id)
                        }
                    }
                    .background(SlimScrollbars())
                    .shadow(
                        color: state.config.overlayStyle == .wowTracker ? .black.opacity(0.95) : .clear,
                        radius: state.config.overlayStyle == .wowTracker ? 2.2 : 0,
                        x: 1,
                        y: 1
                    )
                    .padding(10)
                    .padding(.bottom, 4)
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
                    if state.focusedEntryIndex >= state.entries.count - 1,
                       let last = state.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                if state.entries.count > 1 && showChrome {
                    HStack {
                        Spacer()
                        TurnJumperPill(
                            entries: state.entries,
                            focusedIndex: $state.focusedEntryIndex,
                            proxy: proxy
                        )
                    }
                }
            }
            }
        }
    }

    @ViewBuilder
    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.white.opacity(0.12))

        if state.draftQuestion.hasPrefix("/") && !state.draftQuestion.contains(" ") {
            let query = state.draftQuestion.lowercased()
            let matches = state.allSlashCommands.filter { $0.cmd.hasPrefix(query) }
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
                                    .foregroundColor(Chrome.gold)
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
                    .foregroundColor(Chrome.gold)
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

        if let status = state.voiceStatus {
            Text(status)
                .font(.caption2)
                .foregroundColor(status.hasSuffix("…") ? Chrome.arcane : .orange)
                .lineLimit(2)
                .padding(.horizontal, 10)
                .padding(.top, 4)
        }

        if state.liveCallState.isActive {
            HStack(spacing: 8) {
                Circle()
                    .fill(liveDotColor)
                    .frame(width: 7, height: 7)
                Text(state.liveCallState.statusLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                if case .speaking = state.liveCallState {
                    Button {
                        state.interruptLiveSpeech()
                    } label: {
                        Label("Skip", systemImage: "forward.end.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Chrome.gold)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .help("Interrupt Chromie and speak now")
                }
                Button {
                    state.toggleLiveMute()
                } label: {
                    Image(systemName: state.isLiveMicMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.caption)
                        .foregroundColor(state.isLiveMicMuted ? .orange : .white.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help(state.isLiveMicMuted ? "Unmute live microphone" : "Mute live microphone")

                Button {
                    state.stopLiveCall()
                } label: {
                    Label("End", systemImage: "phone.down.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.85))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .help("End live voice chat")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.green.opacity(0.14))
        }

        HStack(spacing: 6) {
            Button {
                state.snapScreenshot()
            } label: {
                Image(systemName: "camera.fill")
                    .foregroundColor(Chrome.gold)
            }
            .buttonStyle(.plain)
            .help("Snap WoW window (or region)")

            Button {
                state.toggleVoiceInput()
            } label: {
                Image(systemName: state.isRecordingVoice ? "stop.circle.fill" : "mic.fill")
                    .foregroundColor(state.isRecordingVoice ? .red : Chrome.gold)
            }
            .buttonStyle(.plain)
            .help(state.isRecordingVoice ? "Stop and transcribe" : "Ask by voice (\(state.config.sttProvider.label))")

            Button {
                state.toggleLiveCall()
            } label: {
                Image(systemName: state.liveCallState.isActive ? "phone.down.circle.fill" : "waveform.circle.fill")
                    .foregroundColor(state.liveCallState.isActive ? .red : Chrome.gold)
            }
            .buttonStyle(.plain)
            .help(state.liveCallState.isActive ? "End two-way Gemini Live voice chat" : "Start two-way Gemini Live voice chat")

            TextField(
                "",
                text: $state.draftQuestion,
                prompt: Text("Ask directly...").foregroundColor(.white.opacity(0.55)),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .foregroundColor(.white)
            .lineLimit(1...4)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.38))
            .cornerRadius(6)
            .onSubmit { state.sendDraft() }

            Button("Ask") {
                state.sendDraft()
            }
            .buttonStyle(GoldProminentButtonStyle())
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
        .opacity(showChrome ? 1 : 0)
        .allowsHitTesting(showChrome)
    }

    private var liveDotColor: Color {
        switch state.liveCallState {
        case .listening: return .green
        case .speaking: return Chrome.gold
        case .connecting, .runningTool: return Chrome.arcane
        case .error: return .red
        case .idle: return .gray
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
    @ViewState private var lastUpTap: Date = .distantPast
    @ViewState private var lastDownTap: Date = .distantPast

    var body: some View {
        let count = entries.count
        let current = min(max(0, focusedIndex < 0 ? count - 1 : focusedIndex), count - 1)
        HStack(spacing: 2) {
            Button {
                let now = Date()
                let isDouble = now.timeIntervalSince(lastUpTap) < 0.35
                lastUpTap = now
                let target = isDouble ? 0 : max(0, current - 1)
                focusedIndex = target
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(entries[target].id, anchor: .top)
                }
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(current == 0)
            .opacity(current == 0 ? 0.35 : 0.9)
            .help("Click: previous turn • Double-click: jump to top")

            Text("\(current + 1)/\(count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.65))
                .padding(.horizontal, 2)

            Button {
                let now = Date()
                let isDouble = now.timeIntervalSince(lastDownTap) < 0.35
                lastDownTap = now
                let target = isDouble ? (count - 1) : min(count - 1, current + 1)
                focusedIndex = target
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(entries[target].id, anchor: target == count - 1 ? .bottom : .top)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(current >= count - 1)
            .opacity(current >= count - 1 ? 0.35 : 0.9)
            .help("Click: next turn • Double-click: jump to bottom")
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(.ultraThinMaterial)
        .background(Color.black.opacity(0.45))
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}


private enum CaptureImageCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(for url: URL) -> NSImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}
