@testable import SciaLintRules
import Testing

@Suite struct UnlocalizedTextTests {
    private func violations(_ source: String, path: String = "Packages/SciaCore/Sources/SciaCore/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.unlocalizedText]).count
    }

    @Test(arguments: [
        #"let title = "続きを読む""#,
        #"let label = "\(name)、@\(acct)""#,
        // 文の一部を返してつなげる書き方は、1つの文言にする
        #"let note = "フィルター" + names"#,
        // 包んだ文言の補間の中に書いた文言も、カタログを通らない
        #"let title = String(localized: "\(kind == .gifv ? "GIF" : "動画")を読み込めませんでした", bundle: .module)"#,
        // 比べた結果を選ぶ三項演算子の値は、比べる相手ではない
        #"let title = kind == .video ? "動画" : name"#,
        // 辞書の値は表示に使いうる
        #"let names = ["face": "顔と感情"]"#,
    ])
    func flagsTextOutsideCatalog(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        #"let title = String(localized: "続きを読む", bundle: .module)"#,
        #"let title = String(localized: "\(name)がブースト", bundle: .module, comment: "ブーストした人の行の読み上げ。")"#,
        #"let title = String(localized: "編集（アイコンの分類）", defaultValue: "編集", bundle: .module)"#,
        // 表示に使わない文字列
        #"preconditionFailure("消せない項目を消そうとした")"#,
        #"logger.error("サーバーのバージョンを読めない")"#,
        #"throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "受け付けないスキームのURLです")"#,
        "#if DEBUG\nlet title = \"ダミーの投稿\"\n#endif",
        "switch character {\ncase \"＠\": break\ndefault: break\n}",
        #"let symbols = ["顔と感情": "face.smiling"]"#,
        #"let isFullwidth = character == "：""#,
        #"let isTag = text.hasPrefix("＃")"#,
        "// scialint:disable:next unlocalized_text\nlet sample = \"あA\"",
    ])
    func ignoresLocalizedAndHiddenStrings(_ source: String) {
        #expect(violations(source) == 0)
    }

    @Test(arguments: ["App/Sources/Foo.swift", "Packages/SciaCore/Sources/SciaCore/Tuning/Foo.swift", "Packages/SciaCore/Sources/SciaCore/AppName.generated.swift", "Packages/SciaCore/Tests/SciaCoreTests/Foo.swift"])
    func ignoresFilesOutsideCore(_ path: String) {
        #expect(violations(#"let title = "読み込み中""#, path: path) == 0)
    }
}
