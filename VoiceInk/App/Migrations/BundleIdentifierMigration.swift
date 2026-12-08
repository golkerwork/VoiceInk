import Foundation

/// My Whisper moved from the upstream bundle ID (com.prakashjoshipax.VoiceInk) to its own.
/// Settings live in a defaults domain named after the bundle ID, so copy them over once.
/// Files (history, models, meetings) use a fixed Application Support folder and API keys use a
/// fixed Keychain service, so they need no migration.
enum BundleIdentifierMigration {
    static let legacyBundleIdentifier = "com.prakashjoshipax.VoiceInk"
    private static let migratedKey = "MyWhisperSettingsMigratedFromVoiceInk"

    static func runIfNeeded() {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != legacyBundleIdentifier,
              !defaults.bool(forKey: migratedKey) else { return }

        if let legacy = defaults.persistentDomain(forName: legacyBundleIdentifier) {
            for (key, value) in legacy where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: migratedKey)
    }
}
