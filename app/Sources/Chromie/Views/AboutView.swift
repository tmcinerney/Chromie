import AppKit
import SwiftUI

struct AboutView: View {
    @Environment(\.openURL) private var openURL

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
                row("Chat model", "\(stateProvider)")
                row("Chat log", MemoryStore.detectChatLogPath() ?? "not found")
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

            Text("MIT licensed. Questions and character context go only to the provider you configure.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(width: 460)
    }

    private var architecture: String {
        #if arch(arm64)
        return "Apple silicon (arm64)"
        #else
        return "Intel (x86_64)"
        #endif
    }

    private var stateProvider: String {
        let config = CompanionConfig.load()
        return config.provider.rawValue + (config.model.isEmpty ? "" : " · \(config.model)")
    }

    private var dataFolder: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Chromie").path ?? "—"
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
        Log: \(MemoryStore.detectChatLogPath() ?? "not found")
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
