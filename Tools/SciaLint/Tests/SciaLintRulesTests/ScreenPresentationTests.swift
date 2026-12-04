@testable import SciaLintRules
import Testing

@Suite struct ScreenPresentationTests {
    private func violations(_ source: String, path: String = "App/Sources/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.screenPresentation]).count
    }

    @Test(arguments: [
        "host.present(alert, animated: true)",
        "present(controller, animated: true) { done() }",
        "navigation.pushViewController(viewController, animated: true)",
        "navigation.setViewControllers([root], animated: false)",
        "NavigationLink { Detail() } label: { Text(title) }",
        "NavigationLink(title) { Detail() }",
        "NavigationLink(value: SettingsPage.display) { Text(title) }",
        "NavigationLink(title, value: page)",
        "content.sheet(isPresented: $isShown) { Picker() }",
        "content.sheet(item: $editing) { Editor(draft: $0) }",
        "content.popover(isPresented: $isShown) { Text(info) }",
        "content.fullScreenCover(isPresented: $isShown) { Viewer() }",
        "content.navigationDestination(item: $opened) { Detail(id: $0) }",
        "content.navigationDestination(for: SettingsPage.self) { screen($0) }",
    ])
    func flagsDirectPresentation(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        "host.present(alert, as: .transient, animated: true)",
        "navigation.push(viewController, as: .thread(statusID: id))",
        "super.present(controller, animated: flag, completion: completion)",
        "super.pushViewController(controller, animated: animated)",
        // ページ切り替えや、別用途の`present`（シート用コンポーネントのメソッドなど）は対象外
        "pages.setViewControllers([page], direction: .forward, animated: false)",
        "sheet.present(from: host, as: .transient)",
        "NavigationLink(as: .screen(.filters)) { FiltersView() } label: { Text(title) }",
        "NavigationLink(title, as: .withoutURL(reason: reason)) { Detail() }",
        "NavigationLink(page: .display) { Text(title) }",
        "NavigationLink(title, page: .presetManagement)",
        "content.sheet(isPresented: $isShown, as: .transient) { Picker() }",
        "content.sheet(item: $editing, as: { .screen(.filterEditor(id: $0.id)) }) { Editor(draft: $0) }",
        "content.popover(isPresented: $isShown, as: .transient) { Text(info) }",
        "content.navigationDestination(item: $opened, as: { _ in .screen(.lists) }) { Detail(id: $0) }",
        // シートを生成するファクトリ関数は対象外
        "let sheet = ReportView.sheet(draft: draft) { done() }",
    ])
    func allowsEntriesWithDestination(_ source: String) {
        #expect(violations(source) == 0)
    }

    /// モディファイアをチェーンした式でも、モディファイア直前の行に`// scialint:disable:next`を書けば除外できる。
    @Test func suppressesChainedModifierOnItsLine() {
        let source = """
        Form { rows }
            // scialint:disable:next screen_presentation
            .navigationDestination(for: SettingsPage.self) { screen($0) }
        """
        #expect(violations(source) == 0)
    }

    @Test func ignoresDebug() {
        #expect(violations("host.present(alert, animated: true)", path: "App/Sources/Debug/Catalog/Foo.swift") == 0)
    }
}
