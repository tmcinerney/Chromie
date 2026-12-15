import AppKit
import SwiftUI

struct MemoryReviewView: View {
    @ObservedObject var state: CompanionState
    @ViewState private var query = ""
    @ViewState private var index: ChatSearchIndex?
    @ViewState private var hits: [ChatSearchHit] = []
    @ViewState private var selected: Set<UUID> = []
    @ViewState private var input: MemoryReviewInput?
    @ViewState private var proposals: [MemoryProposal] = []
    @ViewState private var notice: String?
    @ViewState private var running = false
    @ViewState private var confirm = false
    @ViewState private var reviewTask: Task<Void, Never>?

    private var recent: [ChatSession] {
        let ordered = state.sessions.filter { $0.entries.contains { !$0.isLoading && $0.provider != "Error" } }
            .sorted { $0.updatedAt > $1.updatedAt }
        if let id = state.memoryReviewChatID, let chat = ordered.first(where: { $0.id == id }) {
            return [chat] + Array(ordered.lazy.filter { $0.id != id }.prefix(7))
        }
        return Array(ordered.prefix(8))
    }

    private var searchRevision: Int {
        var hasher = Hasher()
        for session in state.sessions {
            hasher.combine(session.id)
            hasher.combine(session.title)
            hasher.combine(session.summary)
            hasher.combine(session.entries.count)
            for entry in session.entries where !entry.isLoading {
                hasher.combine(entry.id)
                hasher.combine(entry.answer.count)
            }
        }
        return hasher.finalize()
    }

    var body: some View {
        SettingsSection(title: "Search Chats") {
            TextField("Search questions, replies, and titles", text: $query)
                .textFieldStyle(.roundedBorder)
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if index == nil {
                    Text("Indexing chats…").foregroundStyle(.secondary)
                } else if hits.isEmpty {
                    Text("No matching chats.").foregroundStyle(.secondary)
                } else {
                    ForEach(hits) { hit in
                        Button {
                            state.selectSession(hit.sessionID)
                            state.showSettings = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: hit.title).foregroundStyle(Chrome.gold)
                                Text(verbatim: hit.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task(id: searchRevision) {
            let snapshot = state.sessions
            let built = await Task.detached(priority: .utility) { ChatSearchIndex(sessions: snapshot) }.value
            guard !Task.isCancelled else { return }
            index = built
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            hits = q.isEmpty ? [] : (built?.search(q) ?? [])
        }
        .onChange(of: query) { _, newValue in
            let q = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            hits = q.isEmpty ? [] : (index?.search(q) ?? [])
        }
        .onAppear {
            if let id = state.memoryReviewChatID {
                selected.insert(id)
                state.memoryReviewChatID = nil
            }
        }
        .onDisappear {
            reviewTask?.cancel()
            reviewTask = nil
        }

        SettingsSection(title: "Review Memory") {
            Text("Find durable preferences and decisions in selected chats. Nothing is saved until you approve it.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(recent) { chat in
                Toggle(isOn: Binding(get: { selected.contains(chat.id) }, set: { enabled in
                    if enabled { selected.insert(chat.id) } else { selected.remove(chat.id) }
                })) { Text(verbatim: chat.title) }
                .disabled(running)
            }
            if recent.isEmpty { Text("No finished chats to review.").foregroundStyle(.secondary) }
            Button(running ? "Reviewing…" : "Review Selected Chats…") { confirm = true }
                .buttonStyle(GoldProminentButtonStyle())
                .disabled(running || reviewChats.isEmpty)
                .confirmationDialog("Send selected chat excerpts for memory review?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Run Review") { run() }
                } message: {
                    Text("\(state.config.provider.label) will receive your curated memory and up to eight recent text exchanges from each selected chat. No screenshots are included.\n\n\(reviewChats.map(\.title).joined(separator: "\n"))")
                }
            if let notice { Text(verbatim: notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            ForEach($proposals) { $proposal in
                if let turn = input?.turns.first(where: { $0.id == proposal.source }), hasTurn(turn.id) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(proposal.action.rawValue.capitalized) in \(proposal.target == .user ? "USER.md" : "MEMORY.md")")
                            .font(.callout.bold())
                        if let previous = proposal.previous {
                            Text(verbatim: previous).font(.caption).foregroundStyle(.secondary)
                        }
                        if proposal.action != .retire {
                            TextField("Memory", text: Binding(get: { proposal.text ?? "" }, set: { proposal.text = $0 }))
                                .textFieldStyle(.roundedBorder)
                        }
                        Text(verbatim: proposal.reason).font(.caption)
                        Button("Source: \(turn.chat)") {
                            if let chat = state.sessions.first(where: { $0.entries.contains { $0.id == turn.id } }) {
                                state.selectSession(chat.id)
                                state.showSettings = false
                            }
                        }
                        .buttonStyle(.plain).foregroundStyle(Chrome.gold)
                        Text(verbatim: turn.question).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        HStack {
                            Button("Approve") { apply(proposal) }.buttonStyle(ChromeSecondaryButtonStyle())
                            Button("Dismiss") { proposals.removeAll { $0.id == proposal.id } }.buttonStyle(ChromeSecondaryButtonStyle())
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        SettingsSection(title: "Memory Files") {
            Button("Open Memory Folder…") {
                MemoryFiles.ensure()
                NSWorkspace.shared.open(MemoryFiles.root)
            }
            .buttonStyle(ChromeSecondaryButtonStyle())
        }
    }

    private var reviewChats: [ChatSession] { recent.filter { selected.contains($0.id) } }

    private func hasTurn(_ id: UUID) -> Bool {
        state.sessions.contains { $0.entries.contains { $0.id == id } }
    }

    private func run() {
        do {
            MemoryFiles.ensure()
            let request = try MemoryReviewInput(sessions: reviewChats, character: state.character)
            guard !request.turns.isEmpty else {
                notice = "No completed exchanges for the current character are available in the selected chats."
                return
            }
            let config = state.config
            running = true
            input = nil
            proposals = []
            notice = nil
            reviewTask?.cancel()
            reviewTask = Task { @MainActor in
                defer {
                    running = false
                    reviewTask = nil
                }
                do {
                    let candidates = try await LLMClient.reviewMemory(request, config: config)
                    guard !Task.isCancelled else { return }
                    input = request
                    proposals = candidates.filter { hasTurn($0.source) }
                    if proposals.isEmpty { notice = "No supported memory changes found." }
                } catch is CancellationError {
                    return
                } catch {
                    notice = "Review failed: \(error.localizedDescription)"
                }
            }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func apply(_ proposal: MemoryProposal) {
        guard hasTurn(proposal.source) else { notice = "The source chat is no longer available."; return }
        let url: URL
        if proposal.target == .user {
            url = MemoryFiles.userURL
        } else {
            guard let key = input?.characterKey,
                  key == MemoryFiles.characterKey(for: state.character),
                  let characterURL = MemoryFiles.characterMemoryURL(for: state.character) else {
                notice = "The character changed or has no name and realm. Review again for the current character."
                return
            }
            url = characterURL
        }
        do {
            let current = try String(contentsOf: url, encoding: .utf8)
            let revised = try proposal.revised(current)
            try revised.write(to: url, atomically: true, encoding: .utf8)
            proposals.removeAll { $0.id == proposal.id }
            notice = "Saved approved change."
        } catch {
            notice = error.localizedDescription
        }
    }
}
