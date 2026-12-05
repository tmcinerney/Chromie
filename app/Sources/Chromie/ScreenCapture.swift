import AppKit
import CoreGraphics
import Foundation

enum ScreenCapture {
    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func findWoWWindowID() -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            let bounds = info[kCGWindowBounds as String] as? [String: Any]
            let height = (bounds?["Height"] as? CGFloat) ?? 0
            let isWoW = owner.localizedCaseInsensitiveContains("World of Warcraft")
                || owner.caseInsensitiveCompare("Wow") == .orderedSame
            if isWoW && layer == 0 && height > 200,
               let num = info[kCGWindowNumber as String] as? CGWindowID {
                return num
            }
        }
        return nil
    }

    static func captureWoWOrRegion() async -> (image: NSImage, jpegBase64: String)? {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("bespoke_snap_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let wid = findWoWWindowID()
        let ok: Bool = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                if let wid {
                    proc.arguments = ["-x", "-o", "-l", "\(wid)", tmpURL.path]
                } else {
                    proc.arguments = ["-x", "-i", tmpURL.path]
                }
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    cont.resume(returning: proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: tmpURL.path))
                } catch {
                    cont.resume(returning: false)
                }
            }
        }

        guard ok, let img = NSImage(contentsOf: tmpURL),
              let b64 = encodeJPEG(img, maxDimension: 1280, quality: 0.72) else {
            return nil
        }
        return (img, b64)
    }

    private static func encodeJPEG(_ image: NSImage, maxDimension: CGFloat, quality: Double) -> String? {
        let size = image.size
        guard size.width > 0 && size.height > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = NSSize(width: floor(size.width * scale), height: floor(size.height * scale))

        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: NSRect(origin: .zero, size: size), operation: .copy, fraction: 1.0)
        resized.unlockFocus()

        guard let tiff = resized.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }
}
