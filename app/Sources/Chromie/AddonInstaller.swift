import Foundation

struct WoWClient: Identifiable, Hashable {
    let id: String   // client root path
    let name: String // flavor folder name, e.g. _forever_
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
                clients.append(WoWClient(id: root.path, name: flavor, root: root))
            }
        }
        return clients
    }

    @discardableResult
    static func install(_ client: WoWClient) throws -> String {
        guard let source = bundledAddonURL else { throw InstallerError.addonNotBundled }
        let fm = FileManager.default
        try fm.createDirectory(at: client.addonsURL, withIntermediateDirectories: true)

        let dest = client.addonURL
        let exists = fm.fileExists(atPath: dest.path)
            || (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil
        if exists { try fm.removeItem(at: dest) }
        try fm.copyItem(at: source, to: dest)
        return version(inAddon: dest) ?? "unknown"
    }

    @discardableResult
    static func remove(_ client: WoWClient, deleteSavedVariables: Bool) throws -> Bool {
        let fm = FileManager.default
        var removed = false
        if fm.fileExists(atPath: client.addonURL.path) {
            try fm.removeItem(at: client.addonURL)
            removed = true
        }
        if deleteSavedVariables {
            for account in accountDirectories(client) {
                let saved = account.appendingPathComponent("SavedVariables")
                for name in ["\(addonName).lua", "\(addonName).lua.bak"] {
                    let file = saved.appendingPathComponent(name)
                    if fm.fileExists(atPath: file.path) {
                        try? fm.removeItem(at: file)
                        removed = true
                    }
                }
            }
        }
        return removed
    }

    /// Adds `Chromie: enabled` to every character's AddOns.txt (no duplicates).
    static func enableForAllCharacters(_ client: WoWClient) throws -> Int {
        let fm = FileManager.default
        var touched = 0
        for file in addOnsFiles(client) {
            var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            guard !text.split(separator: "\n").contains(where: { $0.hasPrefix("\(addonName):") }) else { continue }
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += "\(addonName): enabled\n"
            try? text.write(to: file, atomically: true, encoding: .utf8)
            touched += 1
        }
        return touched
    }

    /// Sets `Chromie: disabled` for every character (game stays functional).
    static func disableForAllCharacters(_ client: WoWClient) throws -> Int {
        var touched = 0
        for file in addOnsFiles(client) {
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let updated = lines.map { line -> String in
                line.hasPrefix("\(addonName):") ? "\(addonName): disabled" : line
            }.joined(separator: "\n")
            if updated != text {
                text = updated
                try? text.write(to: file, atomically: true, encoding: .utf8)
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
    var errorDescription: String? {
        switch self {
        case .addonNotBundled: return "This build does not contain the Chromie addon resource."
        }
    }
}
