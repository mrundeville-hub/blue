import SwiftUI

// The interface in other languages. English words in the code are the keys; Resources/<language>.lproj holds the rest,
// and scripts/words.sh says what is missing there. SwiftUI's own Text and Button look their words up by themselves.

/// Words shown to the user, in the language of the interface.
func L(_ words: String.LocalizationValue) -> String { String(localized: words) }

/// The same for words that are a name in the code too (a settings page, a command).
func named(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

/// Settings → General → Language. macOS keeps an app's own choice in its defaults, under the same key as the whole Mac's.
enum Language {
    static let all = [("en", "English"), ("ru", "Русский")]
    private static let key = "AppleLanguages"

    /// What was chosen when Blue opened: words are read once.
    static let atStart = chosen

    /// "" = as on this Mac.
    static var chosen: String {
        get {
            let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key] as? [String]
            return own?.first.flatMap { f in all.first { f.hasPrefix($0.0) }?.0 } ?? ""
        }
        set {
            guard !newValue.isEmpty else { return UserDefaults.standard.removeObject(forKey: key) }
            // The Mac's other languages stay behind it: translation picks from them.
            let mac = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String] ?? []
            UserDefaults.standard.set([mac.first { $0.hasPrefix(newValue) } ?? newValue] + mac.filter { !$0.hasPrefix(newValue) }, forKey: key)
        }
    }
}
