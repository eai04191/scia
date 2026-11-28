@testable import SciaLintRules
import Testing

@Suite struct AppearanceSourceOutsideReadsTests {
    private func violations(_ source: String, path: String = "App/Sources/Settings/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.appearanceSourceOutsideReads]).count
    }

    @Test(arguments: [
        "let text = AppearanceSource(settings: settings).plainText(at: nil)",
        "let size = AppearanceSource(settings: settings).value(AppearanceCatalog.avatarSize, at: nil)",
    ])
    func flagsReadsFromSource(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        "let text = AccountLabelAppearance(AppearanceSource(settings: settings)).text",
        "let source = AppearanceSource(settings: settings)",
    ])
    func ignoresSourcePassedToReads(_ source: String) {
        #expect(violations(source) == 0)
    }

    /// デバッグ版だけのものは見ない。
    @Test func ignoresDebug() {
        #expect(violations("let text = AppearanceSource(settings: settings).plainText(at: nil)", path: "App/Sources/Debug/Catalog/Foo.swift") == 0)
    }
}
