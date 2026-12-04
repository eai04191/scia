@testable import SciaLintRules
import Testing

@Suite struct UserTextOutsideCoreTests {
    private func violations(_ source: String, path: String = "App/Sources/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.userTextOutsideCore]).count
    }

    @Test(arguments: [
        #"Button("すべてデフォルトに戻す") {}"#,
        #"let title = "\(handle)でブーストしました""#,
        #"button.accessibilityLabel = "閉じる""#,
        #"Text(verbatim: "カタカナ")"#,
        #"let label = "漢字""#,
        // 句読点や全角記号だけで値を結合する文も検出する
        #"let label = "\(name)、@\(acct)""#,
        #"let label = "（\(count)）""#,
        // 別の関数呼び出しの引数として渡したものは、ユーザーに表示され得るため検出する
        #"logger.info(describe(Text("読み込み中")))"#,
    ])
    func flagsJapaneseText(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        #"Text(PostTexts.readMore)"#,
        #"let id = "status.toggled""#,
        #"let symbol = "arrow.2.squarepath""#,
        // ユーザーに表示されない文字列は対象外
        #"preconditionFailure("消せない項目を消そうとした")"#,
        #"logger.error("サーバーのバージョンを読めない")"#,
        #"NavigationLink(as: .withoutURL(reason: "比べるプリセットを画面が持つため")) { Detail() }"#,
        // デバッグビルドのみに含まれるものは対象外
        "#if DEBUG\nlet title = \"ダミーの投稿\"\n#endif",
        // コメントは対象外
        "// 読み込み中\nlet x = 1",
    ])
    func ignoresOtherStrings(_ source: String) {
        #expect(violations(source) == 0)
    }

    @Test(arguments: ["App/Sources/Debug/Catalog/Foo.swift", "App/Sources/DiscomfortReport/Foo.swift", "App/Sources/Settings/AppInfo.generated.swift", "Packages/SciaCore/Sources/SciaCore/Foo.swift"])
    func ignoresFilesOutsideAppUI(_ path: String) {
        #expect(violations(#"let title = "読み込み中""#, path: path) == 0)
    }

    /// `#if DEBUG`の`#else`ブロックなどはReleaseビルドにも含まれるため検出する
    @Test func flagsReleaseBranch() {
        #expect(violations("#if DEBUG\nlet a = 1\n#else\nlet title = \"読み込み中\"\n#endif") == 1)
    }
}
