@testable import SciaLintRules
import Testing

@Suite struct AppearanceReadOutsideReadsTests {
    private func violations(_ source: String, path: String = "App/Sources/Timeline/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.appearanceReadOutsideReads]).count
    }

    @Test(arguments: [
        "let size = settings.value(of: AppearanceCatalog.avatarSize)",
        "let size = values.value(of: NotificationAppearanceCatalog.symbolText)",
        "let size = settings.value(of: AppearanceTexts.body.size)",
        "let style = settings.appearance.emojiStyle",
        "let style = builder.settings.appearance.mediaArrangement",
        "let display = builder.settings.mediaDisplay",
        "let animates = AppDependencies.settings.animatesCustomEmojis",
    ])
    func flagsDirectReads(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        "let size = renderValues.post.avatar.size",
        "let style = settings.global.emojiStyle",
        // 項目でない選択と、値を入れる側は見ない
        "let reveals = settings.appearance.revealsAllPartsInThread",
        "settings.appearance.emojiStyle = .twemoji",
        // 見た目の項目でない数値
        "let value = tuning.value(of: TuningCatalog.reactionGlowDuration)",
    ])
    func ignoresOtherAccess(_ source: String) {
        #expect(violations(source) == 0)
    }

    /// 値を変える設定の画面と、デバッグ版だけのものは見ない。
    @Test(arguments: ["App/Sources/Settings/AppearanceEditorView.swift", "App/Sources/Debug/Catalog/PostRowCatalog.swift"])
    func ignoresSettingsAndDebug(_ path: String) {
        #expect(violations("let size = settings.value(of: AppearanceCatalog.avatarSize)", path: path) == 0)
    }
}
