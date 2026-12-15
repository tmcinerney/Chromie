import Foundation

struct WoWClient: Identifiable, Hashable {
    let id: String   // client root path
    var name: String {
        switch root.lastPathComponent {
        case "_forever_": return "WoW Forever"
        case "_classic_era_": return "WoW Classic Era"
        case "_classic_": return "WoW Classic"
        case "_retail_": return "World of Warcraft"
        case "_anniversary_": return "WoW Anniversary"
        default: return root.lastPathComponent
        }
    }
    let root: URL

    var addonsURL: URL { root.appendingPathComponent("Interface/AddOns", isDirectory: true) }
    var addonURL: URL { addonsURL.appendingPathComponent("Chromie", isDirectory: true) }
    var wtfURL: URL { root.appendingPathComponent("WTF", isDirectory: true) }
}

enum AddonInstaller {
    static let addonName = "Chromie"

    /// Bundled addon in Chromie.app/Contents/Resources/Chromie-addon/Chromie
    static var bundledAddonURL: URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources.appendingPathComponent("Chromie-addon/\(addonName)", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("\(addonName).toc").path) ? url : nil
    }

    static func bundledVersion() -> String? {
        guard let url = bundledAddonURL else { return nil }
        return version(inAddon: url)
    }

    static func version(inAddon url: URL) -> String? {
        let toc = url.appendingPathComponent("\(addonName).toc")
        guard let text = try? String(contentsOf: toc, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where line.hasPrefix("## Version:") {
            return line.replacingOccurrences(of: "## Version:", with: "").trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func preferredRoot(defaults: UserDefaults) -> URL {
        if let path = defaults.string(forKey: "wowRootPath"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        if let path = defaults.string(forKey: "logPath"), !path.isEmpty {
            let logs = URL(fileURLWithPath: path).deletingLastPathComponent()
            if logs.lastPathComponent.caseInsensitiveCompare("Logs") == .orderedSame {
                let root = logs.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: root.appendingPathComponent("WTF").path) {
                    return root
                }
            }
        }
        return detectedClients().first?.root
            ?? URL(fileURLWithPath: "/Applications/World of Warcraft/_forever_", isDirectory: true)
    }

    static func detectedClients() -> [WoWClient] {
        let fm = FileManager.default
        let bases = [
            URL(fileURLWithPath: "/Applications/World of Warcraft"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/World of Warcraft"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Games/World of Warcraft"),
        ]
        var seen = Set<String>()
        var clients: [WoWClient] = []
        let flavors = ["_forever_", "_classic_era_", "_classic_", "_retail_", "_anniversary_"]

        for base in bases {
            for flavor in flavors {
                let root = base.appendingPathComponent(flavor).standardizedFileURL
                let addons = root.appendingPathComponent("Interface/AddOns")
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: addons.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard !seen.contains(root.path) else { continue }
                seen.insert(root.path)
                clients.append(WoWClient(id: root.path, root: root))
            }
        }
        return clients
    }

    @discardableResult
    static func install(_ client: WoWClient, customCommands: [CustomSlashCommand]) throws -> String {
        guard let source = bundledAddonURL else { throw InstallerError.addonNotBundled }
        let fm = FileManager.default
        try fm.createDirectory(at: client.addonsURL, withIntermediateDirectories: true)

        let dest = client.addonURL
        let isSymlink = (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil
        if isSymlink {
            try fm.removeItem(at: dest)
            try fm.copyItem(at: source, to: dest)
        } else if fm.fileExists(atPath: dest.path) {
            let staged = client.addonsURL.appendingPathComponent(".\(addonName).staging-\(UUID().uuidString)", isDirectory: true)
            try fm.copyItem(at: source, to: staged)
            do {
                _ = try fm.replaceItemAt(dest, withItemAt: staged)
            } catch {
                try? fm.removeItem(at: staged)
                throw error
            }
        } else {
            try fm.copyItem(at: source, to: dest)
        }
        try syncCustomCommands(customCommands, to: client)
        return version(inAddon: dest) ?? "unknown"
    }

    /// Returns true when the data changed and a WoW reload is needed.
    @discardableResult
    static func syncCustomCommands(_ commands: [CustomSlashCommand], to client: WoWClient) throws -> Bool {
        let toc = client.addonURL.appendingPathComponent("\(addonName).toc")
        let manifest = try String(contentsOf: toc, encoding: .utf8)
        guard manifest.contains("CustomCommands.lua") else {
            throw InstallerError.customCommandsRequireUpdate
        }
        var seen = Set<String>()
        let names = commands.map(\.normalizedCommand).filter { !$0.isEmpty && seen.insert($0).inserted }
        let entries = names.map { name in
            "    \"" + name.utf8.map { String(format: "\\%03d", $0) }.joined() + "\","
        }.joined(separator: "\n")
        let content = "local _, ns = ...\nns.customCommands = {\n" + entries + "\n}\n"
        let destination = client.addonURL.appendingPathComponent("CustomCommands.lua")
        if (try? String(contentsOf: destination, encoding: .utf8)) == content { return false }
        try content.write(to: destination, atomically: true, encoding: .utf8)
        return true
    }

    @discardableResult
    static func remove(_ client: WoWClient, deleteSavedVariables: Bool) throws -> Bool {
        let fm = FileManager.default
        var removed = false
        let dest = client.addonURL
        let addonExists = fm.fileExists(atPath: dest.path)
            || (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil
        if addonExists {
            try fm.removeItem(at: dest)
            removed = true
        }
        if deleteSavedVariables {
            for account in accountDirectories(client) {
                let saved = account.appendingPathComponent("SavedVariables")
                for name in ["\(addonName).lua", "\(addonName).lua.bak"] {
                    let file = saved.appendingPathComponent(name)
                    if fm.fileExists(atPath: file.path) {
                        try fm.removeItem(at: file)
                        removed = true
                    }
                }
            }
        }
        return removed
    }

    /// Ensures `Chromie: enabled` in every character's AddOns.txt (replacing disabled entries).
    static func enableForAllCharacters(_ client: WoWClient) throws -> Int {
        let fm = FileManager.default
        let files = addOnsFiles(client)
        for file in files {
            let text = fm.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if let idx = lines.firstIndex(where: { $0.hasPrefix("\(addonName):") }) {
                if lines[idx] != "\(addonName): enabled" {
                    lines[idx] = "\(addonName): enabled"
                    try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                }
            } else {
                var updated = text
                if !updated.isEmpty && !updated.hasSuffix("\n") { updated += "\n" }
                updated += "\(addonName): enabled\n"
                try updated.write(to: file, atomically: true, encoding: .utf8)
            }
        }
        return files.count
    }

    /// Sets `Chromie: disabled` for every character (game stays functional).
    static func disableForAllCharacters(_ client: WoWClient) throws -> Int {
        var touched = 0
        for file in addOnsFiles(client) {
            let text = try String(contentsOf: file, encoding: .utf8)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let updated = lines.map { line -> String in
                line.hasPrefix("\(addonName):") ? "\(addonName): disabled" : line
            }.joined(separator: "\n")
            if updated != text {
                try updated.write(to: file, atomically: true, encoding: .utf8)
                touched += 1
            }
        }
        return touched
    }

    /// AddOns.txt lives at WTF/Account/<account>/<realm>/<character>/AddOns.txt.
    private static func addOnsFiles(_ client: WoWClient) -> [URL] {
        let accounts = client.wtfURL.appendingPathComponent("Account", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: accounts,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where url.lastPathComponent == "AddOns.txt" {
            files.append(url)
        }
        return files
    }

    private static func accountDirectories(_ client: WoWClient) -> [URL] {
        let fm = FileManager.default
        let accounts = client.wtfURL.appendingPathComponent("Account", isDirectory: true)
        guard let list = try? fm.contentsOfDirectory(at: accounts, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        return list.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }
}

enum InstallerError: LocalizedError {
    case addonNotBundled
    case customCommandsRequireUpdate
    var errorDescription: String? {
        switch self {
        case .addonNotBundled: return "This build does not contain the Chromie addon resource."
        case .customCommandsRequireUpdate: return "Reinstall the Chromie addon to enable custom command sync."
        }
    }
}
