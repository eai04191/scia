import Foundation
internal import SwiftProtobuf
internal import os

/// 使う人が選んだ設定の保存先（docs/settings-storage.md）。UserDefaultsの1つのキーに、`Scia_Settings_V1_SettingsDocument`のバイト列で保存する。
enum SettingsDocumentStorage: UserDefaultsWriter {
    static let key = "settings.document"

    /// 保存先のキー。Scia Tryで`.proto`か設定のキーの一覧がmainと違うbranchのビルドは、branchごとの保存先を使う（docs/settings-storage.md）。
    static func key(storage: String?) -> String {
        storage.map { "\(key).\($0)" } ?? key
    }

    /// branchごとの保存先がまだなければ、共有の保存先をコピーする。共有の保存先もなければ、前の版のキーから読む。
    static func prepare(storage: String?, in defaults: UserDefaults) {
        let branchKey = key(storage: storage)
        guard branchKey != key, defaults.object(forKey: branchKey) == nil, let shared = defaults.object(forKey: key) else { return }
        defaults.set(shared, forKey: branchKey)
    }

    enum Loaded {
        /// まだ保存していない。前の版の保存先から読む。
        case absent
        case document(Scia_Settings_V1_SettingsDocument, PresetLibrary)
        /// 読めない。壊れているか、プリセットの指す先がないなど、形が合わない。元のデータを上書きしないよう、保存しない。
        case unreadable
    }

    static func load(from defaults: UserDefaults, key: String = key) -> Loaded {
        guard let data = defaults.object(forKey: key) else { return .absent }
        guard let data = data as? Data, let document = try? Scia_Settings_V1_SettingsDocument(serializedBytes: data) else {
            logger.error("settings document is not decodable")
            return .unreadable
        }
        guard let library = PresetLibrary(message: document.presets.nextUserID == 0 ? withFirstNumber(document.presets) : document.presets) else {
            logger.error("settings document has inconsistent presets")
            return .unreadable
        }
        return .document(document, library)
    }

    static func save(_ document: Scia_Settings_V1_SettingsDocument, to defaults: UserDefaults, key: String = key) {
        do {
            let data: Data = try document.serializedBytes()
            defaults.set(data, forKey: key)
        } catch {
            logger.error("settings document encoding failed: \(SciaLog.describe(error), privacy: .public)")
        }
    }

    /// プリセットの入れ物を一度も保存していなければ、次の番号は0で読めるので、1から振る。
    private static func withFirstNumber(_ presets: Scia_Settings_V1_PresetLibrary) -> Scia_Settings_V1_PresetLibrary {
        var presets = presets
        presets.nextUserID = 1
        return presets
    }

    private static let logger = SciaLog.logger(category: "settings")
}
