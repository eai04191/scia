public import Foundation

/// プラットフォームに依存しないメニューのツリー。メニューの項目の名前、アイコン、選択できるか、選択したときの操作を、UIKitやAppKitに頼らずに表す。
/// 何をどの順に出すかはSciaCoreでこのツリーに組み、UIKit（`UIMenu`）やAppKit（`NSMenu`）はこのツリーを描くだけにする。選択された項目の`Command`を受け取って、今の処理を呼ぶ。
/// 決まりはdocs/menus.mdにある。
public struct MenuNode<Command> {
    /// 項目の中身。
    public enum Content {
        /// 選択すると`Command`を行う項目。表示するだけの無効の行のように、行う操作がなければnil。
        case action(Command?)
        /// 名前の付いたサブメニュー。
        case submenu([MenuNode])
        /// 区切り線で分けたグループ。名前は出さない。`row`があれば、その大きさで横に並べる。
        case group([MenuNode], row: MenuRowSize?)
        /// 開いてから中身を読む項目。読む間は読み込み中の行を出し、読み終えたら中身に差し替える。
        case deferred(@MainActor () async -> [MenuNode])
    }

    public var title: String
    /// 名前の下に添える説明。無効の理由や、人数など。
    public var subtitle: String?
    public var icon: MenuIcon?
    /// 選択できるか。選択できない項目は、薄く出して無効にする。
    public var isEnabled: Bool
    /// 取り消せない操作（削除、ブロックなど）。赤く出す。
    public var isDestructive: Bool
    /// 選んでいる状態。チェックマークを付ける。
    public var isSelected: Bool
    public var content: Content

    public init(title: String, subtitle: String? = nil, icon: MenuIcon? = nil, isEnabled: Bool = true, isDestructive: Bool = false, isSelected: Bool = false, content: Content) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
        self.isSelected = isSelected
        self.content = content
    }

    /// 選択すると`command`を行う項目。`command`がなければ無効。
    public static func action(
        _ title: String,
        subtitle: String? = nil,
        icon: MenuIcon? = nil,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        isSelected: Bool = false,
        _ command: Command?
    ) -> MenuNode {
        MenuNode(title: title, subtitle: subtitle, icon: icon, isEnabled: isEnabled && command != nil, isDestructive: isDestructive, isSelected: isSelected, content: .action(command))
    }

    public static func submenu(_ title: String, subtitle: String? = nil, icon: MenuIcon? = nil, _ children: [MenuNode]) -> MenuNode {
        MenuNode(title: title, subtitle: subtitle, icon: icon, content: .submenu(children))
    }

    public static func group(_ children: [MenuNode], row: MenuRowSize? = nil) -> MenuNode {
        MenuNode(title: "", content: .group(children, row: row))
    }

    public static func deferred(_ load: @escaping @MainActor () async -> [MenuNode]) -> MenuNode {
        MenuNode(title: "", content: .deferred(load))
    }

    /// 見出しに出す名前の文字数の上限。
    public static var headingTitleLimit: Int { 80 }

    /// メニューの見出しに出す名前。長すぎれば先頭だけを残して「…」で切る。
    /// UIKitは、項目の名前は3行で切るが、見出し（単独で出すメニューと、開いたサブメニューの上）は行数の上限なしに折り返す。サーバーから来る名前（ハッシュタグ、URL）が長いと、見出しがメニューを埋めて項目に届かなくなる。
    public var headingTitle: String {
        guard title.count > Self.headingTitleLimit else { return title }
        return title.prefix(Self.headingTitleLimit) + "…"
    }

    /// サブメニューとグループの中身。項目と、開いてから読む項目では空。
    public var children: [MenuNode] {
        switch content {
        case .submenu(let children), .group(let children, _): children
        case .action, .deferred: []
        }
    }

    /// 選択したときの操作。項目でなければnil。
    public var command: Command? {
        if case .action(let command) = content { command } else { nil }
    }

    /// 中身のグループを開いて並べた項目。サブメニューは開かない。
    public var flattenedChildren: [MenuNode] {
        children.flatMap { child -> [MenuNode] in
            if case .group = child.content { return child.flattenedChildren }
            return [child]
        }
    }
}

@MainActor
extension MenuNode {
    /// 操作を別の型に包む。ほかのメニューの中にサブメニューとして置くときに使う。開いてから読む項目は、読んだ中身も包む。
    public func map<T>(_ transform: @escaping @MainActor (Command) -> T) -> MenuNode<T> {
        let content: MenuNode<T>.Content = switch self.content {
        case .action(let command): .action(command.map(transform))
        case .submenu(let children): .submenu(children.map { $0.map(transform) })
        case .group(let children, let row): .group(children.map { $0.map(transform) }, row: row)
        case .deferred(let load): .deferred { await load().map { $0.map(transform) } }
        }
        return MenuNode<T>(title: title, subtitle: subtitle, icon: icon, isEnabled: isEnabled, isDestructive: isDestructive, isSelected: isSelected, content: content)
    }
}

// MARK: - ナビゲーションバーのボタンから出すメニュー

@MainActor
extension MenuNode {
    /// ナビゲーションバーのボタンから出すメニューのルートにする。中身を読む項目を含むサブメニューは、サブメニューの行そのものを読み込み中の行にし、中の項目を全部読み終えてから、中身のそろったサブメニューにして出す。決まりはdocs/menus.mdの「メニューの単位」にある。
    /// UIKitの不具合を避けるため。iOS 27.2のアイランドのあるiPhoneでは、ナビゲーションバーのボタンから出したメニューで、サブメニューの中の読み込み中の行が中身に替わっても、メニューの高さが替わる直前の高さのままになり、収まらない項目が切れる。最初の段の読み込み中の行なら、替わると高さが合う。Appleには FB25483311 で報告してある。
    public func loadingSubmenusBeforeShowing() -> MenuNode {
        var root = self
        if case .submenu(let children) = content {
            root.content = .submenu(Self.loadingSubmenusBeforeShowing(children))
        }
        return root
    }

    /// 最初の段に出す`nodes`の、中身を読む項目を含むサブメニューを、読み終えてから出す行にする。最初の段の読み込み中の行が読んだ中身も、同じように組み替える。
    private static func loadingSubmenusBeforeShowing(_ nodes: [MenuNode]) -> [MenuNode] {
        nodes.map { node in
            switch node.content {
            case .action:
                return node
            case .group(let children, let row):
                var group = node
                group.content = .group(loadingSubmenusBeforeShowing(children), row: row)
                return group
            case .deferred(let load):
                return .deferred { loadingSubmenusBeforeShowing(await load()) }
            case .submenu(let children):
                guard containsDeferred(children) else { return node }
                return .deferred {
                    var submenu = node
                    submenu.content = .submenu(await loaded(children))
                    return [submenu]
                }
            }
        }
    }

    /// `nodes`の中に、サブメニューの中も含めて、中身を読む項目があるか。
    private static func containsDeferred(_ nodes: [MenuNode]) -> Bool {
        nodes.contains { node in
            switch node.content {
            case .deferred: true
            case .submenu(let children), .group(let children, _): containsDeferred(children)
            case .action: false
            }
        }
    }

    /// `nodes`の中の、サブメニューの中も含めた中身を読む項目を、すべて読んだ中身に置き換える。中身が空になったグループは除く。
    /// 読む項目どうしは同時に読み、いちばん遅いものを待つ。ほかのアカウントごとに相手を探す通信のように、順に待つと、待ち時間が合計されるため。
    private static func loaded(_ nodes: [MenuNode]) async -> [MenuNode] {
        let slots = LoadedSlots(nodes)
        let loads = nodes.indices.map { index in
            Task { @MainActor in
                slots.values[index] = await loaded(slots.nodes[index])
            }
        }
        for load in loads {
            await load.value
        }
        return slots.values.flatMap { $0 }
    }

    private static func loaded(_ node: MenuNode) async -> [MenuNode] {
        switch node.content {
        case .action:
            return [node]
        case .deferred(let load):
            return await loaded(await load())
        case .submenu(let children):
            var submenu = node
            submenu.content = .submenu(await loaded(children))
            return [submenu]
        case .group(let children, let row):
            let children = await loaded(children)
            guard !children.isEmpty else { return [] }
            var group = node
            group.content = .group(children, row: row)
            return [group]
        }
    }
}

/// 同時に読む項目と、読んだ中身を、読み終えた順ではなく元の並びの位置に入れておく。
/// メインアクターのクラスなので、同時に読む処理へ、項目をそのまま渡さずにこれを渡す。
@MainActor
private final class LoadedSlots<Element> {
    let nodes: [Element]
    var values: [[Element]]

    init(_ nodes: [Element]) {
        self.nodes = nodes
        values = Array(repeating: [], count: nodes.count)
    }
}

/// メニューの項目のアイコン。描く側が画像にする。
public enum MenuIcon {
    /// SF Symbolsの名前。
    case symbol(String)
    /// 人のアバター。描く側が読み込み済みの画像を出す。出せなければ`fallbackSymbol`のアイコンを出し、それもなければアイコンを付けない。
    case avatar(MenuAvatar, fallbackSymbol: String?)
    /// カスタム絵文字の画像。描く側が読み込み済みの画像を出す。出せなければ`fallbackSymbol`のアイコンを出す。
    case customEmoji(CustomEmoji, fallbackSymbol: String)

    /// 画像を出せなかったときのアイコン。
    public var symbolName: String? {
        switch self {
        case .symbol(let name): name
        case .avatar(_, let fallback): fallback
        case .customEmoji(_, let fallback): fallback
        }
    }
}

/// アバターを出す人。
public enum MenuAvatar {
    case user(MenuUser)
    /// 本文や自己紹介のメンションのリンク。相手のIDが分からないため、プロフィールのURLで探す。
    case mentionLink(URL)
    /// 「別のアカウントで」のアカウントの行の、そのアカウント自身。プロフィールを読むまでアバターのURLが分からないため、描く側が読み終えるのを待って差し替える。
    case otherAccount(OtherAccount)
}

/// 投稿のメニューの中で、ユーザーのメニューを出す相手。メンションはアカウントの全体を持たないため、IDでプロフィールを開く。
public enum MenuUser: Sendable {
    case account(Account)
    case mention(Mention)

    public var id: String {
        switch self {
        case .account(let account): account.id
        case .mention(let mention): mention.id
        }
    }

    public var acct: String {
        switch self {
        case .account(let account): account.acct
        case .mention(let mention): mention.acct
        }
    }

    /// プロフィールのページのURL。
    public var url: URL? {
        switch self {
        case .account(let account): account.url
        case .mention(let mention): mention.url
        }
    }
}

/// タップや長押しに割り当てた1項目を、メニューと同じ組み方で組んだときに、どう行うか。決まりはdocs/object-actions.mdの「項目を行う」にある。
public enum MenuItemOutcome<Command> {
    /// 選択できる項目が1つだけ。メニューを出さずにその操作を行う。
    case perform(Command)
    /// 出す項目がないか、1つだけの項目が無効。無効の理由があれば添える。
    case unavailable(reason: String?)
    /// サブメニューが1つだけ。名前だけの1行のメニューを出すと、もう1回選択しないと中身に届かないため、中身を出す。
    case submenu(MenuNode<Command>)
    /// 項目が2つ以上か、開いてから中身を読む項目。そのままメニューで出す。
    case menu([MenuNode<Command>])

    /// 行えるか。行えなければ、長押しではメニューを出す。
    public var isAvailable: Bool {
        if case .unavailable = self { false } else { true }
    }

    /// `root`は、1項目だけの並び（`MenuLayout.Groups.single`）で組んだメニュー。グループは開いて並べる。
    public init(singleItemMenu root: MenuNode<Command>?) {
        let items = root?.flattenedChildren ?? []
        guard let only = items.first else {
            self = .unavailable(reason: nil)
            return
        }
        guard items.count == 1 else {
            self = .menu(items)
            return
        }
        switch only.content {
        case .action(let command):
            if only.isEnabled, let command {
                self = .perform(command)
            } else {
                self = .unavailable(reason: only.subtitle)
            }
        case .submenu:
            self = .submenu(only)
        case .group, .deferred:
            self = .menu(items)
        }
    }
}

extension MenuLayout.Groups {
    /// グループごとに区切り線で分けて並べ、「その他」の中身はサブメニューにする。中身のないグループと「その他」は出さない。
    /// 横並びのグループは、横に並べる指定を付ける。項目は「その他」の外のグループから順に組む。
    /// - Parameters:
    ///   - elements: 項目ごとの中身。出さない項目は空。
    ///   - group: グループを1つの要素にする。2つ目の引数は横並びの大きさで、横並びでなければnil。
    ///   - more: 「その他」のサブメニューにする。
    /// 並びにカスタマイズのほかの項目があるのに、どれも出ないときは、カスタマイズだけのメニューにせず空にする。並びがカスタマイズだけなら、それを出す。
    /// 開いてから中身を読む項目（関係をキャッシュしていない相手の関係の項目など）は、組む時点では出るものとして数える。読んだ結果が空になると、
    /// 開いたメニューにカスタマイズだけが残る。開いたメニューは閉じずに中身を差し替えるだけなので、読んだあとにメニューごと引っ込められないため、この場合は扱わない。
    public func arranged<Element>(_ elements: (Item) -> [Element], group: ([Element], MenuRowSize?) -> Element, more: ([Element]) -> Element) -> [Element] {
        var showsOtherItem = false
        func inline(_ groups: [MenuLayout<Item>.Group]) -> [Element] {
            groups.compactMap { entry in
                let children = entry.items.flatMap { item in
                    let built = elements(item)
                    if item != Item.customizeItem, !built.isEmpty { showsOtherItem = true }
                    return built
                }
                return children.isEmpty ? nil : group(children, entry.row)
            }
        }
        let mainElements = inline(main)
        let moreElements = inline(self.more)
        let listsOtherItem = (main + self.more).flatMap(\.items).contains { $0 != Item.customizeItem }
        guard showsOtherItem || !listsOtherItem else { return [] }
        guard !moreElements.isEmpty else { return mainElements }
        return mainElements + [more(moreElements)]
    }

    /// カスタマイズの項目を除いた並び。空になったグループは除く。
    public var excludingCustomize: Self {
        func removing(_ groups: [MenuLayout<Item>.Group]) -> [MenuLayout<Item>.Group] {
            groups.compactMap { group in
                let items = group.items.filter { $0 != Item.customizeItem }
                return items.isEmpty ? nil : MenuLayout<Item>.Group(items, row: group.row)
            }
        }
        return Self(main: removing(main), more: removing(more))
    }

    /// メニューのツリーにする。
    public func nodes<Command>(_ elements: (Item) -> [MenuNode<Command>]) -> [MenuNode<Command>] {
        arranged(elements, group: { MenuNode.group($0, row: $1) }, more: { MenuNode.submenu(String(localized: "その他", bundle: .module), icon: .symbol("ellipsis.circle"), $0) })
    }
}
