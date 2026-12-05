import AppKit
import AVFoundation
import SwiftUI

final class FloatingPanel: NSPanel, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    static var suppressFrameSave = false
    private static let frameKey = "overlayWindowFrame"

    static func loadSavedFrame() -> NSRect? {
        guard let str = UserDefaults.standard.string(forKey: frameKey) else { return nil }
        let rect = NSRectFromString(str)
        guard rect.width >= 340, rect.height >= 280 else { return nil }
        return rect
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        minSize = NSSize(width: 340, height: 280)
        delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        guard !Self.suppressFrameSave else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    func windowDidResize(_ notification: Notification) {
        guard !Self.suppressFrameSave, frame.height >= 120 else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DraggableNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct WindowResizeGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ResizeNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ResizeNSView: NSView {
        private var initialFrame: NSRect = .zero
        private var initialMouse: NSPoint = .zero

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            initialFrame = window.frame
            initialMouse = NSEvent.mouseLocation
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let current = NSEvent.mouseLocation
            let dx = current.x - initialMouse.x
            let dy = current.y - initialMouse.y

            let minW = window.minSize.width
            let minH = window.minSize.height
            let newWidth = max(minW, initialFrame.width + dx)
            let newHeight = max(minH, initialFrame.height - dy)
            let newY = initialFrame.origin.y + (initialFrame.height - newHeight)

            window.setFrame(
                NSRect(x: initialFrame.origin.x, y: newY, width: newWidth, height: newHeight),
                display: true
            )
        }
    }
}

