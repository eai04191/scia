import Foundation
internal import SwiftProtobuf
internal import os

/// ユーザー設定の保存先（docs/settings-storage.md）。UserDefaultsの単一キーに`Scia_Settings_V1_SettingsDocument`のバイト列として保存する。
enum SettingsDocumentStorage: UserDefaultsWriter {
    static let key = "settings.document"

    /// 保存先キー。Scia Tryで`.proto`または設定キー一覧がmainと異なるbranchのビルドでは、branch固有の保存先を使う（docs/settings-storage.md）。
    static func key(storage: String?) -> String {
        storage.map { "\(key).\($0)" } ?? key
    }

    /// branchごとの保存先が未作成であれば共有の保存先をコピーする。共有の保存先もなければ旧バージョンのキーから読み込む。
    static func prepare(storage: String?, in defaults: UserDefaults) {
        let branchKey = key(storage: storage)
        guard branchKey != key, defaults.object(forKey: branchKey) == nil, let shared = defaults.object(forKey: key) else { return }
        defaults.set(shared, forKey: branchKey)
    }

    enum Loaded {
        /// 未保存。旧バージョンの保存先から読み込む。
        case absent
        case document(Scia_Settings_V1_SettingsDocument, PresetLibrary)
        /// 読み込み不可。データ破損、またはプリセット参照先の欠損など構造が不正。元データを上書きしないよう保存処理を行わない。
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

    /// プリセットコンテナが未保存で次のIDが0のまま読み込まれた場合、1から採番する。
    private static func withFirstNumber(_ presets: Scia_Settings_V1_PresetLibrary) -> Scia_Settings_V1_PresetLibrary {
        var presets = presets
        presets.nextUserID = 1
        return presets
    }

    private static let logger = SciaLog.logger(category: "settings")
}
