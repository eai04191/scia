#if DEBUG
import Foundation
import os
import SciaCore

/// `scia-debug://settings/list`と`scia-debug://settings/set`。設定のキー、設定の画面での場所、今の値を、アプリのDocuments/AgentDump/settings.txtに書き出す。
/// `set`では、1行目に書けたかと書けなかった理由を出す。agentはログを読まずに結果を知るため。
@MainActor
enum SettingsDump {
    static func write(settings: AppSettings, account: String) {
        save(list(settings: settings, account: account))
    }

    private static func set(key: String, json: String, settings: AppSettings, account: String, asNewerVersion: Bool) {
        let result: String
        do {
            if asNewerVersion {
                try settings.setAsNewerVersion(PresetValue(json: json), forKey: key)
            } else {
                try settings.setDirectly(PresetValue(json: json), forKey: key, account: account)
            }
            result = "set \(key): ok"
        } catch {
            result = "set \(key): failed \(error)"
        }
        save([result] + list(settings: settings, account: account))
    }

    /// - Parameter asNewerVersion: 新しいバージョンが保存した値の代わりに、アプリが読めない値も確かめずに書く（`settings/set-unavailable`）。
    static func set(key: String, value: SettingsSetValue, settings: AppSettings, account: String, asNewerVersion: Bool = false) {
        switch value {
        case .json(let json): set(key: key, json: json, settings: settings, account: account, asNewerVersion: asNewerVersion)
        case .file(let file): set(key: key, file: file, settings: settings, account: account, asNewerVersion: asNewerVersion)
        }
    }

    /// `inject`と同じDocuments/DebugInjectに置いた`file`の中身を値にして書く。読めなければ、書かずに1行目に理由を出す。
    private static func set(key: String, file: String, settings: AppSettings, account: String, asNewerVersion: Bool) {
        let url = URL.documentsDirectory.appending(path: "DebugInject").appending(fileName: SafeFileName(file))
        let json: String
        do {
            json = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        } catch {
            save(["set \(key): failed DebugInject/\(file) \(error)"] + list(settings: settings, account: account))
            return
        }
        set(key: key, json: json, settings: settings, account: account, asNewerVersion: asNewerVersion)
    }

    private static func list(settings: AppSettings, account: String) -> [String] {
        settings.directEntries(account: account).map { entry in
            "\(entry.key)\t\(entry.value?.json ?? "default")\t\(entry.place)"
        }
    }

    private static func save(_ lines: [String]) {
        do {
            let directory = URL.documentsDirectory.appending(path: "AgentDump")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: directory.appending(path: "settings.txt"), options: .atomic)
        } catch {
            SciaLog.logger(category: "debug").error("settings dump failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
#endif
