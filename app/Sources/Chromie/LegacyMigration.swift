import Foundation

/// One-time migration from the pre-rename bundle (BespokeCompanion) so existing
/// chats, prompts, and provider settings survive the Chromie rename.
enum LegacyMigration {
    private static let oldBundleID = "com.tmcinerney.BespokeCompanion"
    private static let oldFolderName = "BespokeCompanion"
    private static let newFolderName = "Chromie"

    static func runIfNeeded() {
        migrateDefaults()
        migrateFiles()
    }

    private static func migrateDefaults() {
        guard let old = UserDefaults(suiteName: oldBundleID),
              let oldDomain = old.persistentDomain(forName: oldBundleID),
              !oldDomain.isEmpty else { return }

        let current = UserDefaults.standard
        guard current.object(forKey: "provider") == nil else { return }

        let oldProvider = (oldDomain["provider"] as? String) ?? LLMProvider.ollama.rawValue
        let secretAccounts: [(String, String)] = [
            ("apiKey", "llm.\(oldProvider)"),
            ("ttsAPIKey", "tts"),
            ("sttAPIKey", "stt"),
        ]
        let secretKeys = Set(secretAccounts.map(\.0))
        for (key, value) in oldDomain where !key.hasPrefix("com.apple.") && !key.hasPrefix("NS") {
            guard !secretKeys.contains(key) else { continue }
            current.set(value, forKey: key)
        }
        for (key, account) in secretAccounts {
            if let secret = oldDomain[key] as? String, !secret.isEmpty {
                if Keychain.string(for: account) == nil {
                    if Keychain.set(secret, for: account) {
                        old.removeObject(forKey: key)
                    }
                } else {
                    old.removeObject(forKey: key)
                }
            } else {
                old.removeObject(forKey: key)
            }
        }
    }

    private static func migrateFiles() {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let oldDir = support.appendingPathComponent(oldFolderName, isDirectory: true)
        let newDir = support.appendingPathComponent(newFolderName, isDirectory: true)

        guard fm.fileExists(atPath: oldDir.path),
              !fm.fileExists(atPath: newDir.path) else { return }
        try? fm.copyItem(at: oldDir, to: newDir)
    }
}
