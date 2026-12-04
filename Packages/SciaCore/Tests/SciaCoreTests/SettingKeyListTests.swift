import Foundation
import Testing
@testable import SciaCore

/// プリセットの設定のキーの登録（`SettingKeyRegistry`）と、そこから書き出した一覧（docs/settings-storage.md）。
@MainActor
struct SettingKeyListTests {
    /// `make setting-keys`で書き出す先。ローカルで書き出すときだけ使う。
    /// 別のMacで実行するテストでは、コンパイルキャッシュにより`#filePath`がそのMacのソースを指さないことがあるため、比較時は`Bundle.module`から読み込む。
    private static let sourceURL = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/setting-keys.json")

    /// 設定画面に表示するキーと、組み込みプリセットが持つキーは、すべて登録されている。キーを追加して登録し忘れると失敗する。
    @Test func registersEveryKeyOnSettingsPages() {
        let pageKeys = Set([SettingsPage.display, .interaction, .compose].flatMap(AppSettings.keys(of:)))
        let builtInKeys = Set(BuiltInPreset.allCases.flatMap(\.values.keys))
        #expect(pageKeys.subtracting(SettingKeyRegistry.specs.keys).isEmpty, "\(pageKeys.subtracting(SettingKeyRegistry.specs.keys).sorted())")
        #expect(builtInKeys.subtracting(SettingKeyRegistry.specs.keys).isEmpty, "\(builtInKeys.subtracting(SettingKeyRegistry.specs.keys).sorted())")
    }

    /// 組み込みプリセットの値は、すべて登録された型と許可された値の範囲に一致する。
    @Test(arguments: BuiltInPreset.allCases)
    func builtInValuesMatchRegistry(_ preset: BuiltInPreset) {
        for (key, value) in preset.values {
            #expect(SettingKeyRegistry.spec(key)?.accepts(value) == true, "\(preset)の\(key)")
        }
    }

    /// 既定値はすべて登録された型と許可された値の範囲に一致する。
    @Test func defaultAppearanceValuesMatchRegistry() {
        for (name, value) in AppearanceStorage.fields(of: AppearanceChoices()) {
            let key = AppearanceStorage.key(name)
            #expect(SettingKeyRegistry.spec(key)?.accepts(value) == true, "\(key)")
        }
    }

    /// コミット済みの一覧が、現在の登録から書き出したものと一致する。登録を変更したら`make setting-keys`で書き出してコミットする。
    @Test func committedListMatchesRegistry() throws {
        let written = Self.listData()
        if ProcessInfo.processInfo.environment["SCIA_WRITE_SETTING_KEYS"] == "1" {
            try written.write(to: Self.sourceURL, options: .atomic)
            return
        }
        let committed = try Data(contentsOf: try #require(Bundle.module.url(forResource: "setting-keys", withExtension: "json", subdirectory: "Fixtures")))
        #expect(committed == written, "Fixtures/setting-keys.jsonが登録と合わない。make setting-keysで書き出してcommitする")
    }

    /// キーごとの型と許可された値を、キーと値の順に並べたJSON。
    private static func listData() -> Data {
        var lines: [String] = []
        for key in SettingKeyRegistry.specs.keys.sorted() {
            guard let spec = SettingKeyRegistry.spec(key) else { continue }
            var fields = ["\"kinds\": [\(spec.kinds.sorted().map { "\"\($0.rawValue)\"" }.joined(separator: ", "))]"]
            if let values = spec.values {
                fields.append("\"values\": [\(values.sorted().map(quoted).joined(separator: ", "))]")
            }
            lines.append("  \(quoted(key)): {\(fields.joined(separator: ", "))}")
        }
        return Data(("{\n" + lines.joined(separator: ",\n") + "\n}\n").utf8)
    }

    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self).dropFirst().dropLast().description
    }
}
