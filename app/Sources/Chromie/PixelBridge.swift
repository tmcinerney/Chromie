import AppKit
import CoreGraphics
import Foundation
import os
import ScreenCaptureKit

final class PixelBridgeWatcher: @unchecked Sendable {
    private struct State {
        var timer: DispatchSourceTimer?
        var isPolling = false
        var lastSeq: Int = -1
        var lastPayload: String = ""
        var lastStatus: String = ""
        var cachedWindow: SCWindow?
        var windowFetchedAt: Date = .distantPast
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let onPayload: @MainActor (String) -> Void
    private let onStatus: @MainActor (String) -> Void

    init(onPayload: @escaping @MainActor (String) -> Void, onStatus: @escaping @MainActor (String) -> Void = { _ in }) {
        self.onPayload = onPayload
        self.onStatus = onStatus
    }

    deinit {
        stop()
    }

    func start() {
        state.withLock { st in
            guard st.timer == nil else { return }
            let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            source.schedule(deadline: .now() + 0.5, repeating: .milliseconds(450))
            source.setEventHandler { [weak self] in
                self?.triggerPoll()
            }
            source.resume()
            st.timer = source
        }
    }

    func stop() {
        let timer = state.withLock { st -> DispatchSourceTimer? in
            let t = st.timer
            st.timer = nil
            st.isPolling = false
            return t
        }
        timer?.cancel()
    }

    private func triggerPoll() {
        guard CGPreflightScreenCaptureAccess() else { return }
        let shouldPoll = state.withLock { st -> Bool in
            guard st.timer != nil, !st.isPolling else { return false }
            st.isPolling = true
            return true
        }
        guard shouldPoll else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.state.withLock { $0.isPolling = false } }
            let running = await MainActor.run { Self.wowIsRunning() }
            guard running else { return }
            await self.pollAsync()
        }
    }

    @MainActor
    private static func wowIsRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            WoWProcess.matches(name: app.localizedName, bundleID: app.bundleIdentifier)
        }
    }

    private func emitStatusIfChanged(_ status: String) async {
        let changed = state.withLock { st -> Bool in
            guard st.lastStatus != status else { return false }
            st.lastStatus = status
            return true
        }
        if changed {
            await MainActor.run { self.onStatus(status) }
        }
    }

    private func pollAsync() async {
        let cached = state.withLock { st -> SCWindow? in
            guard Date().timeIntervalSince(st.windowFetchedAt) < 3.0 else { return nil }
            return st.cachedWindow
        }

        let wowWindow: SCWindow
        if let cached {
            wowWindow = cached
        } else {
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            } catch {
                await emitStatusIfChanged("Halted: \(error.localizedDescription)")
                if !CGPreflightScreenCaptureAccess() {
                    stop()
                }
                return
            }
            guard let found = content.windows.first(where: { win in
                      let isWoW = WoWProcess.matches(
                          name: win.owningApplication?.applicationName,
                          bundleID: win.owningApplication?.bundleIdentifier
                      )
                      return isWoW && win.windowLayer == 0 && win.frame.width > 300 && win.frame.height > 200
                  }) else {
                state.withLock {
                    $0.cachedWindow = nil
                    $0.windowFetchedAt = .distantPast
                }
                await emitStatusIfChanged("WoW window not visible")
                return
            }
            state.withLock {
                $0.cachedWindow = found
                $0.windowFetchedAt = Date()
            }
            wowWindow = found
        }

        let filter = SCContentFilter(desktopIndependentWindow: wowWindow)
        let cfg = SCStreamConfiguration()
        cfg.showsCursor = false
        cfg.sourceRect = CGRect(x: 0, y: 0, width: wowWindow.frame.width, height: min(160, wowWindow.frame.height))
        cfg.width = Int(cfg.sourceRect.width)
        cfg.height = Int(cfg.sourceRect.height)

        let img: CGImage
        do {
            img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            state.withLock {
                $0.cachedWindow = nil
                $0.windowFetchedAt = .distantPast
            }
            await emitStatusIfChanged("Halted: \(error.localizedDescription)")
            if !CGPreflightScreenCaptureAccess() {
                stop()
            }
            return
        }

        guard let data = readRGBA(img) else {
            await emitStatusIfChanged("RGBA read failed")
            return
        }

        if let (seq, payload) = decode(rgba: data, width: img.width, height: img.height) {
            await emitStatusIfChanged("Decoded seq \(seq) (\(payload.count)b)")
            let changed = state.withLock { st -> Bool in
                guard seq != st.lastSeq || payload != st.lastPayload else { return false }
                st.lastSeq = seq
                st.lastPayload = payload
                return true
            }
            if changed {
                await MainActor.run { self.onPayload(payload) }
            }
        } else {
            await emitStatusIfChanged("Watching \(img.width)x\(img.height)")
        }
    }

    private func readRGBA(_ image: CGImage) -> [UInt8]? {
        let w = image.width
        let h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private func decode(rgba: [UInt8], width: Int, height: Int) -> (Int, String)? {
        func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            guard x >= 0, x < width, y >= 0, y < height else { return (0, 0, 0) }
            let idx = (y * width + x) * 4
            return (Int(rgba[idx]), Int(rgba[idx + 1]), Int(rgba[idx + 2]))
        }

        // Pure binary 0/1 per channel:
        // 0xBE = 10 11 11 10 -> block0(1,0), block1(1,1), block2(1,1), block3(1,0)
        // Find block0 (r>128, g<128, b>180) followed by block1 (r>128, g>128, b>180)
        var originX = -1
        var originY = -1
        var blockSize: Double = 6.0

        outer: for y in 0..<min(80, height) {
            for x in 0..<min(40, width) {
                let p = pixel(x, y)
                if p.b > 180 && p.r > 128 && p.g < 128 {
                    var run = 1
                    while x + run < min(x + 30, width) {
                        let q = pixel(x + run, y)
                        if q.b > 180 && q.r > 128 && q.g > 128 {
                            break
                        }
                        run += 1
                    }
                    if run >= 2 && run <= 24 {
                        originX = x
                        originY = y
                        blockSize = Double(run)
                        break outer
                    }
                }
            }
        }

        guard originX >= 0, originY >= 0 else { return nil }

        // Measure 0xBE (4 blocks: 10, 11, 11, 10) -> block 3 transitions back to g<128 at x = originX + 3*blockSize?
        // Actually block 0 is (1,0), block 1..2 are (1,1), block 3 is (1,0), block 4 is 0x5B hi (0,1).
        // So from originX to start of block 3 (g<128 again) is 3 * blockSize!
        var b3Start = -1
        let sampleY = min(originY + max(0, Int(blockSize * 0.5)), height - 1)
        for x in (originX + Int(blockSize * 2))..<min(originX + 64, width) {
            let p = pixel(x, sampleY)
            if p.b > 180 && p.r > 128 && p.g < 128 {
                b3Start = x
                break
            }
        }
        if b3Start > originX {
            blockSize = Double(b3Start - originX) / 3.0
        }

        let maxCols = 250
        func tryDecode(candidateBlockSize bs: Double) -> (Int, String)? {
            guard bs >= 1.5 else { return nil }
            func read2Bits(blockIndexZeroBased bIdx: Int) -> Int? {
                let col = bIdx % maxCols
                let row = bIdx / maxCols
                let sx = Int(Double(originX) + (Double(col) + 0.5) * bs)
                let sy = Int(Double(originY) + (Double(row) + 0.5) * bs)
                let p = pixel(sx, sy)
                guard p.b > 160 else { return nil }
                let rBit = p.r > 128 ? 1 : 0
                let gBit = p.g > 128 ? 1 : 0
                return (rBit << 1) | gBit
            }

            func readByte(byteIndexZeroBased i: Int) -> UInt8? {
                var val = 0
                for k in 0..<4 {
                    guard let bits = read2Bits(blockIndexZeroBased: i * 4 + k) else { return nil }
                    val = (val << 2) | bits
                }
                return UInt8(val)
            }

            guard readByte(byteIndexZeroBased: 0) == 0xBE,
                  readByte(byteIndexZeroBased: 1) == 0x5B,
                  let seq = readByte(byteIndexZeroBased: 2),
                  let len = readByte(byteIndexZeroBased: 3),
                  len > 0, len <= 250 else {
                return nil
            }

            var payloadBytes: [UInt8] = []
            payloadBytes.reserveCapacity(Int(len))
            var checksum: UInt8 = seq ^ len
            for i in 0..<Int(len) {
                guard let b = readByte(byteIndexZeroBased: 4 + i) else { return nil }
                payloadBytes.append(b)
                checksum ^= b
            }
            guard let expectedChecksum = readByte(byteIndexZeroBased: 4 + Int(len)),
                  expectedChecksum == checksum,
                  let text = String(bytes: payloadBytes, encoding: .utf8) else {
                return nil
            }

            return (Int(seq), text)
        }

        if let hit = tryDecode(candidateBlockSize: blockSize) {
            return hit
        }
        // Fine-tune fractional blockSize (e.g. 3px / 0.65 uiScale = 4.615px) to eliminate row-end drift
        for step in 1...30 {
            let delta = Double(step) * 0.01
            if let hit = tryDecode(candidateBlockSize: blockSize - delta) { return hit }
            if let hit = tryDecode(candidateBlockSize: blockSize + delta) { return hit }
        }
        return nil
    }
}
