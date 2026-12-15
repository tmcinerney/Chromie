import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let flag = CommandLine.arguments.firstIndex(of: "--memory-add"),
           flag + 2 < CommandLine.arguments.count {
            let target = CommandLine.arguments[flag + 1]
            let content = CommandLine.arguments[flag + 2]
            do {
                print(try MemoryFiles.update(target: target, action: "add", content: content, oldText: nil))
                exit(0)
            } catch {
                fputs("memory-add failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--memory-search"),
           flag + 1 < CommandLine.arguments.count {
            print(MemoryFiles.search(CommandLine.arguments[flag + 1], limit: 10))
            exit(0)
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--stt-test"),
           flag + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[flag + 1]
            let config = CompanionConfig.load()
            let input = SpeechInput()
            Task { @MainActor in
                do {
                    let text = try await input.transcribeForTest(file: URL(fileURLWithPath: path), config: config)
                    print("TRANSCRIPT:", text)
                    exit(0)
                } catch {
                    fputs("stt-test failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }
            }
            return
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--install-addon"),
           flag + 1 < CommandLine.arguments.count {
            let root = URL(fileURLWithPath: CommandLine.arguments[flag + 1]).standardizedFileURL
            let client = WoWClient(id: root.path, root: root)
            do {
                let version = try AddonInstaller.install(client, customCommands: CompanionConfig.load().customCommands)
                let enabled = (try? AddonInstaller.enableForAllCharacters(client)) ?? 0
                print("installed Chromie \(version) into \(client.addonURL.path); enabled files: \(enabled)")
                exit(0)
            } catch {
                fputs("install failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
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

struct ChromieMenu: View {
    @ObservedObject var state: CompanionState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(state.shouldShowOverlay ? "Hide Overlay" : "Show Overlay") {
            state.toggleOverlay()
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])

        Button("Settings…") {
            state.showSettings = true
            state.setOverlayVisible(true)
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("New Chat") {
            state.newChat()
            state.isPinnedVisible = true
            state.setOverlayVisible(true)
        }

        Divider()

        Menu("Overlay") {
            Toggle("Click-through", isOn: Binding(
                get: { state.isClickThrough },
                set: { if $0 != state.isClickThrough { state.toggleClickThrough() } }
            ))
            Toggle("Listen for WoW questions", isOn: Binding(
                get: { state.isWatching },
                set: { if $0 != state.isWatching { state.toggleWatching() } }
            ))
            Divider()
            Button("Snap Screenshot") { state.snapScreenshot() }
            Button(state.isCollapsed ? "Expand Overlay" : "Collapse to Title Bar") { state.toggleCollapsed() }
        }

        Divider()

        Button("About Chromie") { openWindow(id: "about") }
        Button("Quit Chromie") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}

@main
struct ChromieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var state = CompanionState()

    var body: some Scene {
        MenuBarExtra("Chromie", systemImage: "hourglass.circle.fill") {
            ChromieMenu(state: state)
        }

        Window("About Chromie", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
    }
}
