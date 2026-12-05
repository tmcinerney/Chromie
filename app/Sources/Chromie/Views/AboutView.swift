import AppKit
import SwiftUI

struct AboutView: View {
    @Environment(\.openURL) private var openURL
    @AppStorage("logSpokenText") private var logSpokenText = false
    @ViewState private var cachedProvider = ""
    @ViewState private var speechLogExists = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
    private var osVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 88, height: 88)

            VStack(spacing: 2) {
                Text("Chromie")
                    .font(.title2.weight(.semibold))
                Text("Version \(version) (\(build))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("World of Warcraft answers in character, with your character's real level, zone, and quests.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                row("Bundled addon", AddonInstaller.bundledVersion() ?? "not bundled")
                row("macOS", osVersion)
                row("Architecture", architecture)
                row("Chat model", cachedProvider)
                row("Data folder", dataFolder)
            }
            .font(.caption2)

            HStack(spacing: 8) {
                Button("GitHub") { openURL(URL(string: "https://github.com/tmcinerney/Chromie")!) }
                Button("Releases") { openURL(URL(string: "https://github.com/tmcinerney/Chromie/releases")!) }
                Button("Report an Issue") { openURL(URL(string: "https://github.com/tmcinerney/Chromie/issues")!) }
                Button("Copy Diagnostics") { copyDiagnostics() }
            }
            .controlSize(.small)

            DisclosureGroup("Speech Diagnostics") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Log spoken reply text", isOn: $logSpokenText)
                        .help("Adds read-aloud input to a local log. Turn off to stop recording new text.")
                    Button("Show Speech Log in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([SpeechLog.fileURL])
                    }
                    .disabled(!speechLogExists)
                }
                .padding(.top, 4)
            }
            .controlSize(.small)

            Text("MIT licensed. Questions and character context go only to the provider you configure.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            let config = CompanionConfig.load()
            cachedProvider = config.provider.rawValue + (config.model.isEmpty ? "" : " · \(config.model)")
            speechLogExists = FileManager.default.fileExists(atPath: SpeechLog.fileURL.path)
        }
        .onChange(of: logSpokenText) { _, _ in
            speechLogExists = FileManager.default.fileExists(atPath: SpeechLog.fileURL.path)
        }
    }

    private var architecture: String {
        #if arch(arm64)
        return "Apple silicon (arm64)"
        #else
        return "Intel (x86_64)"
        #endif
    }

    private var stateProvider: String {
        cachedProvider
    }

    private var dataFolder: String {
        AppPaths.supportDirectory.path
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundColor(.secondary)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func copyDiagnostics() {
        let text = """
        Chromie \(version) (\(build))
        macOS \(osVersion)
        Architecture: \(architecture)
        Bundled addon: \(AddonInstaller.bundledVersion() ?? "none")
        Provider: \(stateProvider)
        Data: \(dataFolder)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
