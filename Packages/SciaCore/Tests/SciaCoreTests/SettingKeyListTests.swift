import Foundation
import Testing
@testable import SciaCore

/// プリセットの設定のキーの登録（`SettingKeyRegistry`）と、そこから書き出した一覧（docs/settings-storage.md）。
@MainActor
struct SettingKeyListTests {
    /// `make setting-keys`で書き出す先。手元で書き出すときだけ使う。
    /// 別のMacで走るテストは、コンパイルのキャッシュで`#filePath`がそのMacのソースを指さないことがあるので、比べるときは`Bundle.module`から読む。
    private static let sourceURL = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/setting-keys.json")

    /// 設定の画面に出すキーと、組み込みのプリセットが持つキーは、どれも登録してある。キーを足して登録し忘れると落ちる。
    @Test func registersEveryKeyOnSettingsPages() {
        let pageKeys = Set([SettingsPage.display, .interaction, .compose].flatMap(AppSettings.keys(of:)))
        let builtInKeys = Set(BuiltInPreset.allCases.flatMap(\.values.keys))
        #expect(pageKeys.subtracting(SettingKeyRegistry.specs.keys).isEmpty, "\(pageKeys.subtracting(SettingKeyRegistry.specs.keys).sorted())")
        #expect(builtInKeys.subtracting(SettingKeyRegistry.specs.keys).isEmpty, "\(builtInKeys.subtracting(SettingKeyRegistry.specs.keys).sorted())")
    }

    /// 組み込みのプリセットの値は、どれも登録した種類と選べる値のとおり。
    @Test(arguments: BuiltInPreset.allCases)
    func builtInValuesMatchRegistry(_ preset: BuiltInPreset) {
        for (key, value) in preset.values {
            #expect(SettingKeyRegistry.spec(key)?.accepts(value) == true, "\(preset)の\(key)")
        }
    }

    /// 既定の値は、どれも登録した種類と選べる値のとおり。
    @Test func defaultAppearanceValuesMatchRegistry() {
        for (name, value) in AppearanceStorage.fields(of: AppearanceChoices()) {
            let key = AppearanceStorage.key(name)
            #expect(SettingKeyRegistry.spec(key)?.accepts(value) == true, "\(key)")
        }
    }

    /// commitした一覧が、今の登録から書き出したものと同じ。登録を変えたら`make setting-keys`で書き出してcommitする。
    @Test func committedListMatchesRegistry() throws {
        let written = Self.listData()
        if ProcessInfo.processInfo.environment["SCIA_WRITE_SETTING_KEYS"] == "1" {
            try written.write(to: Self.sourceURL, options: .atomic)
            return
        }
        let committed = try Data(contentsOf: try #require(Bundle.module.url(forResource: "setting-keys", withExtension: "json", subdirectory: "Fixtures")))
        #expect(committed == written, "Fixtures/setting-keys.jsonが登録と合わない。make setting-keysで書き出してcommitする")
    }

    /// キーごとの種類と選べる値を、キーと値の順に並べたJSON。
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
