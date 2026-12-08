import Foundation

/// The app used to be called Translator. On the first launch as Tingli, bring
/// over its settings and saved data, so nothing is lost. (API keys move over
/// the first time each one is used: see AIKeyStore.)
enum LegacyMigration {
    private static let oldDomain = "local.translator.app"
    private static let doneKey = "migratedFromTranslator"

    static func runIfNeeded() {
        // The hidden transcriber runs the same executable; only the app migrates.
        guard !CommandLine.arguments.contains("--transcribe") else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        defer { defaults.set(true, forKey: doneKey) }

        let fm = FileManager.default
        for directory in [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory] {
            let base = fm.urls(for: directory, in: .userDomainMask)[0]
            let old = base.appendingPathComponent("Translator"), new = base.appendingPathComponent("Tingli")
            if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) {
                try? fm.moveItem(at: old, to: new)
            }
        }

        guard let old = defaults.persistentDomain(forName: oldDomain) else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            // Thumbnails of video files moved with the Caches folder.
            if key == "recentVideos", let data = value as? Data, let text = String(data: data, encoding: .utf8) {
                defaults.set(Data(text.replacingOccurrences(of: "Caches/Translator/", with: "Caches/Tingli/")
                    .replacingOccurrences(of: "Caches\\/Translator\\/", with: "Caches\\/Tingli\\/").utf8), forKey: key)
            } else {
                defaults.set(value, forKey: key)
            }
        }
    }
}
