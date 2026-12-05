import AppKit
import AVFoundation
import SwiftUI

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
