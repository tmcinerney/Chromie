import Foundation

final class LogWatcher {
    static func detectChatLogPath() -> (path: String, exists: Bool)? {
        let fm = FileManager.default
        let roots = [
            "/Applications/World of Warcraft",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications/World of Warcraft")
        ]
        let flavors = ["_forever_", "_classic_era_", "_classic_", "_retail_", "_anniversary_"]

        // First pass: prefer an existing WoWChatLog.txt
        for root in roots {
            for flavor in flavors {
                let candidate = "\(root)/\(flavor)/Logs/WoWChatLog.txt"
                if fm.fileExists(atPath: candidate) {
                    return (candidate, true)
                }
            }
        }
        // Second pass: find an existing Logs directory for an installed flavor
        for root in roots {
            for flavor in flavors {
                let logsDir = "\(root)/\(flavor)/Logs"
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: logsDir, isDirectory: &isDir), isDir.boolValue {
                    return ("\(logsDir)/WoWChatLog.txt", false)
                }
            }
        }
        return nil
    }

    private let logURL: URL
    private let onAsk: (String) -> Void
    private var offset: UInt64 = 0
    private var lastPayload = ""
    private var lastTime = Date.distantPast

    init(
        logURL: URL = URL(fileURLWithPath: "/Applications/World of Warcraft/_forever_/Logs/WoWChatLog.txt"),
        onAsk: @escaping (String) -> Void
    ) {
        self.logURL = logURL
        self.onAsk = onAsk
    }

    func start() {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? UInt64 {
            offset = size
        }
        pollNow()
    }

    /// Driven by the directory watcher; cheap no-op when nothing was appended.
    func pollNow() {
        poll()
    }

    func stop() {}

    private func poll() {
        guard FileManager.default.fileExists(atPath: logURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let size = attrs[.size] as? UInt64 else {
            return
        }

        if size < offset {
            offset = 0
        }
        guard size > offset,
              let handle = try? FileHandle(forReadingFrom: logURL) else {
            return
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: offset)
            let data = handle.readDataToEndOfFile()
            offset += UInt64(data.count)

            guard let text = String(data: data, encoding: .utf8) else { return }
            for line in text.components(separatedBy: .newlines) {
                if let range = line.range(of: "[ChromieAsk]") {
                    let payload = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    let now = Date()
                    if payload == lastPayload && now.timeIntervalSince(lastTime) < 3.0 {
                        continue
                    }
                    lastPayload = payload
                    lastTime = now
                    DispatchQueue.main.async {
                        self.onAsk(payload)
                    }
                }
            }
        } catch {
            // Ignore transient read/rotation errors
        }
    }
}
