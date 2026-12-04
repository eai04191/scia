import SciaCore
import UIKit

/// SciaCoreで組んだメニューのツリー（`MenuNode`）を、UIKitのメニューに描く。何をどの順に出すかはツリーが決め、ここでは描くだけにする。
/// 項目を選択したら、その項目の操作を`perform`に渡す。
@MainActor
struct MenuRenderer<Command> {
    /// 選択された項目の操作を行う。
    let perform: @MainActor (Command) -> Void
    /// SF Symbolsでないアイコン（人のアバター、カスタム絵文字）の画像。nilを返したら、SF Symbolsのアイコンを出す。
    var customIcon: @MainActor (MenuIcon) -> UIImage? = { _ in nil }
    /// 開いてから読む中身を描き終えたあとに呼ぶ。`BuiltMenu`が、描きながら集めたまだ読んでいないアイコンを読み始める処理を入れる。
    var didRenderDeferred: @MainActor () -> Void = {}

    init(perform: @escaping @MainActor (Command) -> Void, customIcon: @escaping @MainActor (MenuIcon) -> UIImage? = { _ in nil }) {
        self.perform = perform
        self.customIcon = customIcon
    }

    /// ツリーのルートを、見出しを付けたメニューにする。見出しの名前が空なら、見出しを置かない。
    func menu(_ root: MenuNode<Command>) -> UIMenu {
        UIMenu(title: root.headingTitle, subtitle: root.subtitle, image: image(root.icon), children: elements(root.children))
    }

    func elements(_ nodes: [MenuNode<Command>]) -> [UIMenuElement] {
        nodes.map { element($0) }
    }

    /// - Parameter showsSubtitle: 横並びのグループで横に並ぶ項目ではfalse。決まりはdocs/menus.mdの「並びの設定」にある。
    func element(_ node: MenuNode<Command>, showsSubtitle: Bool = true) -> UIMenuElement {
        switch node.content {
        case .action:
            return action(node, showsSubtitle: showsSubtitle)
        case .submenu(let children):
            return UIMenu(title: node.headingTitle, subtitle: showsSubtitle ? node.subtitle : nil, image: image(node.icon), children: elements(children))
        case .group(let children, let row):
            // 横に並ぶ項目は、グループの先頭から横に並ぶ数までとして、サブタイトルを除く。
            // 開いてから中身を読む項目（関係をキャッシュしていない相手の関係の項目など）は、読む前の1個として数えるので、読んだ結果が0個や2個以上だと、後ろの項目の位置がずれる。
            // 0個なら、詰まって横に並んだ後ろの項目にサブタイトルが残り、2個以上なら、押し出されてふだんの行で出る項目のサブタイトルが消える。
            // 後ろの項目は読み終える前に描き、UIKitは描いたあとの項目を差し替えさせないため、読んだあとの位置では決められない。問題を認識したうえで、対応しない。
            let hidden = row.map { MenuRowSubtitles.areShown ? 0 : $0.capacity } ?? 0
            let menu = UIMenu(options: .displayInline, children: children.enumerated().map { element($1, showsSubtitle: $0 >= hidden) })
            if let row { menu.preferredElementSize = row.elementSize }
            return menu
        case .deferred(let load):
            // 読む間はUIKitの読み込み中の行を出す。
            return UIDeferredMenuElement.uncached { completion in
                // 使う人が開いたメニューの中身なので、操作として読む。
                Task(.action) {
                    completion(await load().map { element($0, showsSubtitle: showsSubtitle) })
                    didRenderDeferred()
                }
            }
        }
    }

    /// 項目を描画する。コマンドを持たないものは無効な項目にする。
    func action(_ node: MenuNode<Command>, showsSubtitle: Bool = true) -> UIAction {
        var attributes: UIMenuElement.Attributes = []
        if !node.isEnabled { attributes.insert(.disabled) }
        if node.isDestructive { attributes.insert(.destructive) }
        let command = node.command
        return UIAction(title: node.title, subtitle: showsSubtitle ? node.subtitle : nil, image: image(node.icon), attributes: attributes, state: node.isSelected ? .on : .off) { [perform] _ in
            guard let command else { return }
            perform(command)
        }
    }

    func image(_ icon: MenuIcon?) -> UIImage? {
        guard let icon else { return nil }
        if case .symbol(let name) = icon {
            return UIImage(systemName: name)
        }
        return customIcon(icon) ?? icon.symbolName.flatMap { UIImage(systemName: $0) }
    }
}

/// 組んだメニューのツリーと、その描画方法。タップや長押しに割り当てた1項目を行うときは、ツリーを見て決める。
@MainActor
struct BuiltMenu<Command> {
    let root: MenuNode<Command>
    let renderer: MenuRenderer<Command>
    /// 描き終えたあとに呼ぶ。描きながら集めた、まだ読んでいないアイコンを読み始める。
    var didRender: @MainActor () -> Void = {}

    init(root: MenuNode<Command>, renderer: MenuRenderer<Command>, didRender: @escaping @MainActor () -> Void = {}) {
        self.root = root
        var renderer = renderer
        // 開いてから読む中身に出たアイコンも、描き終えたら読み始める。
        renderer.didRenderDeferred = didRender
        self.renderer = renderer
        self.didRender = didRender
    }

    var menu: UIMenu {
        defer { didRender() }
        return renderer.menu(root)
    }

    /// ナビゲーションバーのボタンから出すメニュー。中身を読む項目を含むサブメニューは、読み終えてから出す。
    var barMenu: UIMenu {
        defer { didRender() }
        return renderer.menu(root.loadingSubmenusBeforeShowing())
    }

    /// ツリーの一部を描く。
    func elements(_ nodes: [MenuNode<Command>]) -> [UIMenuElement] {
        defer { didRender() }
        return renderer.elements(nodes)
    }
}
