import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum WoWProcess {
    static func matches(name: String?, bundleID: String?) -> Bool {
        let n = name ?? ""
        let b = bundleID ?? ""
        return b.localizedCaseInsensitiveContains("worldofwarcraft")
            || n.localizedCaseInsensitiveContains("World of Warcraft")
            || n.caseInsensitiveCompare("Wow") == .orderedSame
    }
}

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
            let owner = info[kCGWindowOwnerName as String] as? String
            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            let bounds = info[kCGWindowBounds as String] as? [String: Any]
            let height = (bounds?["Height"] as? CGFloat) ?? 0
            if WoWProcess.matches(name: owner, bundleID: nil),
               layer == 0,
               height > 200,
               let num = info[kCGWindowNumber as String] as? CGWindowID {
                return num
            }
        }
        return nil
    }

    static func captureWoWOrRegion() async -> (imageData: Data, jpegBase64: String)? {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("chromie_snap_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let wid = findWoWWindowID()
        let ok: Bool = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = wid.map { ["-x", "-o", "-l", "\($0)", tmpURL.path] } ?? ["-x", "-i", tmpURL.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    cont.resume(returning: proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: tmpURL.path))
                } catch {
                    cont.resume(returning: false)
                }
            }
        }

        guard ok, let pngData = try? Data(contentsOf: tmpURL),
              let b64 = encodeJPEG(from: pngData, maxDimension: 1280, quality: 0.72) else {
            return nil
        }
            return (pngData, b64)
    }

    /// Non-interactive screenshot for AI/voice tool calls: captures WoW if visible, else the main display.
    static func captureWoWOrDisplay() async -> (imageData: Data, jpegBase64: String)? {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("chromie_snap_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let wid = findWoWWindowID()
        let ok: Bool = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = wid.map { ["-x", "-o", "-l", "\($0)", tmpURL.path] } ?? ["-x", tmpURL.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    cont.resume(returning: proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: tmpURL.path))
                } catch {
                    cont.resume(returning: false)
                }
            }
        }

        guard ok, let pngData = try? Data(contentsOf: tmpURL),
              let b64 = encodeJPEG(from: pngData, maxDimension: 1280, quality: 0.72) else {
            return nil
        }
        return (pngData, b64)
    }

    /// Persists a base64 JPEG capture under Application Support/Chromie/captures and returns its filename.
    static func saveCapture(base64JPEG: String) -> String? {
        guard let data = Data(base64Encoded: base64JPEG), !data.isEmpty else { return nil }
        AppPaths.ensure(AppPaths.capturesDirectory)
        let filename = "\(UUID().uuidString).jpg"
        let url = AppPaths.capturesDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: url, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    private static func encodeJPEG(from imageData: Data, maxDimension: Int, quality: Double) -> String? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let maxSide = max(width, height)
        let targetW: Int
        let targetH: Int
        if maxSide > maxDimension {
            let scale = Double(maxDimension) / Double(maxSide)
            targetW = max(1, Int(floor(Double(width) * scale)))
            targetH = max(1, Int(floor(Double(height) * scale)))
        } else {
            targetW = width
            targetH = height
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let resized = ctx.makeImage(),
              let out = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, resized, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data).base64EncodedString()
    }
}

extension Notification.Name {
    static let chromieScreenshotCaptured = Notification.Name("chromieScreenshotCaptured")
}
