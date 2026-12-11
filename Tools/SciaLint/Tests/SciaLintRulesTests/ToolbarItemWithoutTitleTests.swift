@testable import SciaLintRules
import Testing

@Suite struct ToolbarItemWithoutTitleTests {
    private func violations(_ source: String, path: String = "App/Sources/Foo.swift") -> Int {
        Linter.lint(source: source, path: path, rules: [.toolbarItemWithoutTitle]).count
    }

    @Test(arguments: [
        "let item = UIBarButtonItem(image: UIImage(systemName: \"tray\"), primaryAction: action)",
        "let item = UIBarButtonItem(image: UIImage(systemName: \"ellipsis\"))",
        "let item = UIBarButtonItem(image: UIImage(systemName: \"ladybug\"), menu: menu)",
        "let item = UIBarButtonItem(image: icon, style: .plain, target: self, action: #selector(open))",
        "let item = UIBarButtonItem(title: nil, image: icon, primaryAction: action, menu: nil)",
        "let item = UIBarButtonItem(title: \"\", image: icon, primaryAction: action)",
    ])
    func flagsBarButtonItemWithoutTitle(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        "let item = UIBarButtonItem(title: name, image: UIImage(systemName: \"tray\"), primaryAction: action)",
        "let item = UIBarButtonItem(title: name, style: .prominent, target: nil, action: nil)",
        "let item = UIBarButtonItem(systemItem: .close, primaryAction: action)",
        "let item = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(share))",
        "let item = UIBarButtonItem(primaryAction: UIAction(title: name, image: icon) { _ in })",
    ])
    func allowsBarButtonItemWithTitle(_ source: String) {
        #expect(violations(source) == 0)
    }

    @Test(arguments: [
        """
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    create()
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel(name)
                }
            }
        }
        """,
        """
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(name, systemImage: "square.split.2x1", action: compare)
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        """,
        "content.toolbar { Button(action: create) { Image(systemName: \"plus\") } }",
        "content.toolbar { Button(action: create, label: { Image(systemName: \"plus\") }) }",
        "content.toolbar { SwiftUI.Button(action: create) { Image(systemName: \"plus\") } }",
        "content.toolbar { Menu(content: { items }) { Image(systemName: \"ellipsis\") } }",
        "content.toolbar { SwiftUI.HStack { Button(action: create) { Image(systemName: \"plus\") }.disabled(busy) } }",
        """
        @ToolbarContentBuilder var toolbarContent: some ToolbarContent {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(action: share) { Image(systemName: "square.and.arrow.up") }
            }
        }
        """,
    ])
    func flagsImageOnlyToolbarControl(_ source: String) {
        #expect(violations(source) == 1)
    }

    @Test(arguments: [
        "content.toolbar { Button(name, systemImage: \"plus\", action: create) }",
        "content.toolbar { Menu(name, systemImage: \"ellipsis\") { items } }",
        "content.toolbar { Button(action: create) { Label(name, systemImage: \"plus\") } }",
        "content.toolbar { Button { create() } label: { Image(systemName: \"plus\"); Text(name) } }",
        "content.toolbar { ToolbarItem { Picker(name, selection: $value) { rows } } }",
        // ツールバーの外のボタンは、Large Content Viewerを自動では持たない
        "Button(action: clear) { Image(systemName: \"xmark.circle.fill\") }",
        // `.toolbar`を付けた画面の中身は、ツールバーではない
        """
        Form {
            Button(action: info) { Image(systemName: "info.circle") }
        }
        .toolbar { Button(name, systemImage: "plus", action: create) }
        """,
        // ツールバーのボタンから出すシートの中身は、ツールバーではない
        """
        content.toolbar {
            Button(name, systemImage: "plus") { creating = true }
                .sheet(isPresented: $creating) {
                    Button(action: clear) { Image(systemName: "xmark.circle.fill") }
                }
        }
        """,
    ])
    func allowsTitledOrContentControls(_ source: String) {
        #expect(violations(source) == 0)
    }

    @Test func checksOnlyAppAndShareExtension() {
        let source = "let item = UIBarButtonItem(image: icon, menu: menu)"
        #expect(violations(source, path: "Packages/SciaCore/Sources/Foo.swift") == 0)
        #expect(violations(source, path: "ShareExtension/Foo.swift") == 1)
    }
}
