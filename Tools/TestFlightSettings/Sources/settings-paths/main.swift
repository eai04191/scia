import Foundation
import SciaCore

let suite = "scia.settings-paths.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let settings = AppSettings(defaults: defaults)
let paths = settings.directEntries(account: "").map(\.place)
for path in Set(paths).sorted() {
    print("\(SettingsPage.rootTitle) → \(path.replacingOccurrences(of: " > ", with: " → "))")
}
