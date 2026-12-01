/// 編集画面で直すレイアウトのツリー。コンテナと部品にIDを振り、IDで指して動かす。決まりはdocs/post-layout.mdの「編集画面」にある。
/// ルートはいつもコンテナにする。部品1つだけのレイアウトは、その部品を縦並びのコンテナに入れたものと同じに並ぶため。
/// 投稿のレイアウトの編集画面のツリー。
public typealias PostLayoutTree = PartLayoutTree<PostLayoutPart>

public struct PartLayoutTree<Part: LayoutPart>: Hashable, Sendable {
    public enum ID: Hashable, Sendable {
        case part(Part)
        /// コンテナ。番号は、このツリーの中でコンテナを見分けるだけのもので、ファイルには書かない。
        case box(Int)
        /// 空白。番号は、コンテナと同じく、このツリーの中で見分けるだけのもの。
        case spacer(Int)
        /// 文字のコンテナの部品の、自分の文字。文字のコンテナの子に1つだけ置き、その前の子を先頭のインラインの子、後ろの子を末尾のインラインの子にする（docs/text-container.mdの「編集画面」）。
        case text(Part)
        /// このバージョンが知らないノード（`PartLayout.Node.unavailable`）。番号は、このツリーの中で見分けるだけのもの。
        /// 動かせるが、消したり値を変えたりはできない（docs/settings-storage.md）。
        case unavailable(Int, LayoutUnavailableNode)

        /// 置いていない部品のセクションに並べる空白。置くたびに、新しい番号の空白を作る。
        public static var newSpacer: ID { .spacer(-1) }

        var isPart: Bool {
            if case .part = self { true } else { false }
        }
    }

    public struct Box: Hashable, Sendable {
        public var axis: PartLayout<Part>.Axis
        public var alignment: PartLayout<Part>.Alignment
        public var justification: PartLayout<Part>.Justification
        /// 中の間隔。
        public var gap: PartLayout<Part>.Spacing
        /// はみ出しの扱い。
        public var overflow: PartLayout<Part>.Overflow = .standard
        /// グリッドなら、列と行の間隔。列の間隔は`gap`で持つ。横並びと縦並びではnil。
        public var grid: Grid?

        public struct Grid: Hashable, Sendable {
            public var columns: [PartLayout<Part>.Length]
            public var rowGap: PartLayout<Part>.Spacing

            public init(columns: [PartLayout<Part>.Length], rowGap: PartLayout<Part>.Spacing) {
                self.columns = columns
                self.rowGap = rowGap
            }
        }

        public var kind: PartLayout<Part>.BoxKind {
            if grid != nil { return .grid }
            return axis == .horizontal ? .horizontal : .vertical
        }
    }

    public struct Item: Hashable, Sendable {
        public let id: ID
        /// コンテナの種類と揃え方。部品ならnil。
        public var box: Box?
        public var children: [Item]
        public var length: PartLayout<Part>.Length
        public var padding: PartLayout<Part>.Padding
        public var priority: Int
        public var excludedFromAlignment: Bool
        /// グリッドの子が、結合する行数と列数。
        public var rowSpan = 1
        public var columnSpan = 1
        /// 「表示する条件」。
        public var visibility = PartLayout<Part>.Visibility.always
        /// 「表示」がオフ。
        public var isHidden = false
        public var isSingleLine = false
        public var lineLimit = PartLayout<Part>.LineLimit.none
        public var inlineGap = PartLayout<Part>.Spacing.none
        /// コンテナと空白の、プリセットに保存するID（`PartLayout.Child.key`）。作ったばかりでまだ保存していなければnil。
        public var key: String?

        /// 親のプリセットのレイアウトの同じ子を指す名前。文字のコンテナの自分の文字と、IDのないコンテナと空白はnil。
        public var ref: LayoutNodeRef<Part>? {
            switch id {
            case .part(let part): .part(part)
            case .box, .spacer: key.map(LayoutNodeRef.key)
            case .text, .unavailable: nil
            }
        }

        public var isSpacer: Bool {
            if case .spacer = id { true } else { false }
        }

        /// 文字のコンテナの部品か。子に自分の文字（`ID.text`）とインラインの子を持つ。
        public var isTextContainer: Bool {
            if case .part(let part) = id { Part.textParts.contains(part) } else { false }
        }

        /// インラインの子。先頭の子、末尾の子の順。文字のコンテナでなければ空。
        public var inlineChildren: (leading: [Item], trailing: [Item]) {
            guard isTextContainer, let mark = children.firstIndex(where: \.isOwnText) else { return ([], []) }
            return (Array(children[..<mark]), Array(children[(mark + 1)...]))
        }

        /// 文字のコンテナの、自分の文字の行。
        public var isOwnText: Bool {
            if case .text = id { true } else { false }
        }
    }

    /// 文字のコンテナの、自分の文字の行。
    static func ownText(of part: Part) -> Item {
        Item(id: .text(part), box: nil, children: [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false)
    }

    public private(set) var root: Item
    public let name: String
    private var nextBoxID: Int
    /// ルートに2つ以上並べている（docs/post-layout.mdの「編集画面」）。ルートのコンテナは、その並びを囲んだ縦並びで、ツリーのリストには出さない。
    /// 保存すると、囲んだ縦並びがルートとして残る。次に開いたときは、その縦並びをルートのコンテナとして見せるので、このフラグは保存しない。
    public private(set) var isLoose = false

    /// ツリーのリストの一番外側に並べるアイテム。ルートに並べているときはその並び、そうでなければルートのコンテナ1つ。何も置いていなければ空。
    public var topLevelItems: [Item] {
        isEmpty ? [] : isLoose ? root.children : [root]
    }

    public init(_ layout: PartLayout<Part>) {
        var nextBoxID = 0
        func item(_ child: PartLayout<Part>.Child) -> Item {
            let id: ID
            let box: Box?
            switch child.node {
            case .part(let part):
                id = .part(part)
                box = nil
            case .spacer:
                id = .spacer(nextBoxID)
                nextBoxID += 1
                box = nil
            case .stack(let stack):
                id = .box(nextBoxID)
                nextBoxID += 1
                box = Box(axis: stack.axis, alignment: stack.alignment, justification: stack.justification, gap: stack.gap, overflow: stack.overflow)
            case .grid(let grid):
                id = .box(nextBoxID)
                nextBoxID += 1
                box = Box(axis: .vertical, alignment: grid.alignment, justification: .start, gap: grid.columnGap, overflow: grid.overflow, grid: Box.Grid(columns: grid.columns, rowGap: grid.rowGap))
            case .unavailable(let node):
                id = .unavailable(nextBoxID, node)
                nextBoxID += 1
                box = nil
            }
            // 空白はグリッドの中にだけ置く。ルートに並べていた空白は、保存した縦並びの中に残るので、読むときに除く。
            let children = child.node.children.filter { child in
                if case .spacer = child.node, box?.grid == nil { return false }
                return true
            }
            var items = children.map(item)
            if case .part(let part) = child.node, Part.textParts.contains(part) {
                items = child.leadingInline.map(item) + [Self.ownText(of: part)] + child.trailingInline.map(item)
            }
            return Item(
                id: id, box: box, children: items,
                length: child.length, padding: child.padding, priority: child.priority, excludedFromAlignment: child.excludedFromAlignment,
                rowSpan: child.rowSpan, columnSpan: child.columnSpan, visibility: child.visibility, isHidden: child.isHidden, isSingleLine: child.isSingleLine,
                lineLimit: child.lineLimit, inlineGap: child.inlineGap, key: id.isPart ? nil : child.key
            )
        }
        let root = switch layout.root {
        case .stack, .grid: layout.root
        case .part, .spacer, .unavailable: PartLayout<Part>.Node.stack(PartLayout<Part>.Stack(axis: .vertical, children: [PartLayout<Part>.Child(layout.root)]))
        }
        var rootItem = item(PartLayout<Part>.Child(root, key: layout.root.isBox ? layout.rootKey : nil))
        // 何も置いていないルートは、読み込み元によらず、ルートの並びを囲む縦並びにする。次に置く部品の入るコンテナを揃えるため。
        if rootItem.children.isEmpty {
            rootItem.box = Self.looseRootBox
        }
        self.root = rootItem
        name = layout.name
        self.nextBoxID = nextBoxID
    }

    /// 部品を1つも置いていない。ルートのコンテナを外したか、最後の部品を外したとき。ルートのコンテナは中身のないまま残るが、リストには出さない。
    public var isEmpty: Bool {
        root.children.isEmpty
    }

    /// ファイルと同じ形のレイアウト。何も置いていなければ、中身のない縦並びをルートにした、空のレイアウト。
    public var layout: PartLayout<Part> {
        let looseRoot = isLoose ? root.id : nil
        func child(_ item: Item) -> PartLayout<Part>.Child {
            let children = Self.savedChildren(of: item, looseRoot: looseRoot)
            let node: PartLayout<Part>.Node = switch (item.id, item.box) {
            case (.part(let part), _), (.text(let part), _): .part(part)
            case (.spacer, _): .spacer
            case (.unavailable(_, let node), _): .unavailable(node)
            case (.box, let box?) where box.grid != nil:
                .grid(PartLayout<Part>.Grid(columns: box.grid?.columns ?? [.fill], columnGap: box.gap, rowGap: box.grid?.rowGap ?? .none, alignment: box.alignment, overflow: box.overflow, children: children.map(child)))
            case (.box, let box):
                .stack(PartLayout<Part>.Stack(axis: box?.axis ?? .vertical, alignment: box?.alignment ?? .start, justification: box?.justification ?? .start, gap: box?.gap ?? .none, overflow: box?.overflow ?? .standard, children: children.map(child)))
            }
            let inline = item.inlineChildren
            return PartLayout<Part>.Child(
                node, length: item.length, padding: item.padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment,
                rowSpan: item.rowSpan, columnSpan: item.columnSpan, visibility: item.visibility, isHidden: item.isHidden, isSingleLine: item.isSingleLine,
                lineLimit: item.lineLimit, inlineGap: item.inlineGap, leadingInline: inline.leading.map(child), trailingInline: inline.trailing.map(child),
                key: item.key
            )
        }
        return PartLayout<Part>(name: name, root: child(root).node, rootKey: root.key)
    }

    /// 保存するレイアウトに入れる子。ルートの並びの空白は、囲んだ縦並びの中では何もしないので入れない。
    /// 保存した設定は読み戻すときにグリッドの外の空白を除くので、入れると、編集中のツリーと保存したレイアウトが食い違い、ツリーを作り直してしまう。
    private static func savedChildren(of item: Item, looseRoot: ID?) -> [Item] {
        item.id == looseRoot ? item.children.filter { !$0.isSpacer } : item.children
    }

    /// 置いていない部品。部品の並びの順。
    public var unplacedParts: [Part] {
        let placed = Set(placedParts)
        return Part.allCases.filter { !placed.contains($0) }
    }

    /// ツリーに置いた部品。何も置いていなければ空。
    public var placedParts: [Part] {
        Self.parts(in: root)
    }

    /// `item`の中の部品。入れ子の中まで、並びの順。
    public static func parts(in item: Item) -> [Part] {
        switch item.id {
        // 文字のコンテナは、自分の文字の行が部品そのものを表すので、子の並びで数える。
        case .part(let part): item.children.isEmpty ? [part] : item.children.flatMap(parts(in:))
        case .text(let part): [part]
        case .box, .spacer: item.children.flatMap(parts(in:))
        case .unavailable: []
        }
    }

    /// 項目の、ルートからの子の番号の並び。`layout`の同じ子の位置と同じで、見本のガイド線（`PartLayout<Part>.taggingGuides()`）を項目と結び付けるのに使う。
    /// ルートの並びの空白は保存するレイアウトに入れない（`layout`）ので、数えず、空白そのものにはnilを返す。
    public func path(of id: ID) -> [Int]? {
        func find(_ item: Item, path: [Int]) -> [Int]? {
            if item.id == id { return path }
            let children = Self.savedChildren(of: item, looseRoot: isLoose ? root.id : nil)
            for (index, child) in children.enumerated() {
                if let found = find(child, path: path + [index]) { return found }
            }
            return nil
        }
        return find(root, path: [])
    }

    public func item(_ id: ID) -> Item? {
        Self.find(id, in: root)
    }

    /// `id`の入っているコンテナと、その中の位置。ルートと、置いていない部品ではnil。
    public func location(of id: ID) -> (parent: ID, index: Int)? {
        Self.location(of: id, in: root)
    }

    // MARK: 動かす

    /// `id`を、コンテナ`parent`の`index`番目に移す。`index`は、`id`を外す前の`parent`の子で数える。
    /// 置いていない部品なら、置く。移せない（コンテナを自分の中へ移す、上限を超える）ならnil。
    public func moving(_ id: ID, into parent: ID, at index: Int) -> PartLayoutTree? {
        guard id != root.id, let parentItem = item(parent) else { return nil }
        if case .text = id { return nil }
        if let moved = item(id), Self.find(parent, in: moved) != nil { return nil }
        if parentItem.isTextContainer {
            // インラインに置けるのは、文字のコンテナとアイコンの部品だけ（docs/text-container.mdの「インラインの子」）。
            guard case .part(let part) = id, Part.textParts.contains(part) || Part.inlineSymbolParts.contains(part) else { return nil }
        } else {
            guard let parentBox = parentItem.box else { return nil }
            // 空白はグリッドの中と、ルートの並びにだけ置く。
            if case .spacer = id, parentBox.grid == nil, !(isLoose && parent == root.id) { return nil }
        }
        var tree = self
        var index = index
        let moved: Item
        if id == .newSpacer {
            moved = tree.newSpacer()
        } else if let location = location(of: id) {
            // 子のなくなったコンテナは、入れ終えてから消す。先に消すと、入れる先の位置がずれたり、入れる先が消えたりする。
            guard let taken = tree.take(id, prunes: false) else { return nil }
            moved = taken
            if location.parent == parent, location.index < index { index -= 1 }
        } else if let part = Self.newPart(id) {
            moved = part
        } else {
            return nil
        }
        guard tree.insert(moved, into: parent, at: index) else { return nil }
        tree.pruneEmptyBoxes()
        return tree.validated()
    }

    public func movingUp(_ id: ID) -> PartLayoutTree? {
        guard let location = location(of: id), location.index > 0 else { return nil }
        return moving(id, into: location.parent, at: location.index - 1)
    }

    public func movingDown(_ id: ID) -> PartLayoutTree? {
        guard let location = location(of: id), let parent = item(location.parent), location.index < parent.children.count - 1 else { return nil }
        return moving(id, into: location.parent, at: location.index + 2)
    }

    /// すぐ前の子がコンテナなら、そのコンテナの最後の子にする。文字のコンテナなら、末尾の最後のインラインの子にする。
    public func movingIntoPrevious(_ id: ID) -> PartLayoutTree? {
        guard let location = location(of: id), location.index > 0, let parent = item(location.parent) else { return nil }
        let previous = parent.children[location.index - 1]
        guard previous.box != nil || previous.isTextContainer else { return nil }
        return moving(id, into: previous.id, at: previous.children.count)
    }

    /// 入っているコンテナのすぐ後ろへ出す。ルートの子は出せない。
    public func movingOut(_ id: ID) -> PartLayoutTree? {
        guard let location = location(of: id), let outer = self.location(of: location.parent) else { return nil }
        return moving(id, into: outer.parent, at: outer.index + 1)
    }

    /// 置いていない部品を、ルートのコンテナの最後に置く。ルートに並べているときは、ルートの並びの最後に置く。
    public func placing(_ part: Part) -> PartLayoutTree? {
        guard location(of: .part(part)) == nil else { return nil }
        return moving(.part(part), into: root.id, at: root.children.count)
    }

    /// 空白をルートのコンテナの最後に置く。ルートがグリッドのコンテナ1つでなければnil。
    public func placingSpacer() -> PartLayoutTree? {
        guard !isLoose else { return nil }
        return moving(.newSpacer, into: root.id, at: root.children.count)
    }

    /// 部品をレイアウトから外す。最後の部品を外すと、何も置いていないツリーになる。
    public func removing(_ part: Part) -> PartLayoutTree? {
        removing(.part(part))
    }

    /// 部品かコンテナをレイアウトから外す。コンテナは中の部品ごと外す。ルートのコンテナを外すと、すべての部品を外し、何も置いていないツリーになる。
    /// グリッドの直接の子を外したら、その場所に空白を残す。後ろの子の詰まるマスをずらさないため。空白を外したら、空白を消す。
    /// このバージョンが知らないノードと、それを含むコンテナは外せない。外すと、新しいバージョンが足したものも消えるため（docs/settings-storage.md）。
    public func removing(_ id: ID) -> PartLayoutTree? {
        if case .text = id { return nil }
        guard let removed = item(id), !Self.containsUnavailable(removed) else { return nil }
        var tree = self
        if id == root.id {
            guard !isEmpty else { return nil }
            tree.root.children = []
            return tree.validated()
        }
        if case .spacer = id {
            guard tree.take(id, prunes: false) != nil else { return nil }
            return tree.validated()
        }
        if let location = location(of: id), var parent = item(location.parent), parent.box?.grid != nil {
            let removed = parent.children[location.index]
            var spacer = tree.newSpacer()
            spacer.rowSpan = removed.rowSpan
            spacer.columnSpan = removed.columnSpan
            parent.children[location.index] = spacer
            tree.replace(parent)
            // 部品のなくなったグリッドは、ほかのコンテナと同じく残さない。
            tree.pruneEmptyBoxes()
            if Self.parts(in: tree.root).isEmpty, !Self.containsUnavailable(tree.root) { tree.root.children = [] }
            return tree.validated()
        }
        guard tree.take(id) != nil else { return nil }
        return tree.validated()
    }

    /// 親のレイアウトに戻すときに、このツリーの知らないノードを`parent`に残したツリー（docs/settings-storage.md）。知らないノードがなければnil。
    /// 知らないノードは、このツリーで同じコンテナの中のその前にある一番近い知っているノードの後ろに、元の順のまま入れる。前に知っているノードがなければ、同じコンテナの先頭に入れる。
    /// そのノードかコンテナが`parent`になければ、ルートの先頭に入れる。`parent`にすでにある知らないノードは入れない。
    func keepingUnavailable(in parent: PartLayoutTree) -> PartLayoutTree? {
        var runs: [(anchor: Anchor, nodes: [LayoutUnavailableNode])] = []
        func collect(_ item: Item, isRoot: Bool) {
            var anchor = Anchor.start(of: isRoot ? nil : item.ref)
            for child in item.children {
                if case .unavailable(_, let node) = child.id {
                    if let last = runs.last, last.anchor == anchor {
                        runs[runs.count - 1].nodes.append(node)
                    } else {
                        runs.append((anchor, [node]))
                    }
                    continue
                }
                if let ref = child.ref { anchor = .after(ref) }
                collect(child, isRoot: false)
            }
        }
        collect(root, isRoot: true)
        guard !runs.isEmpty else { return nil }
        var tree = parent
        let existing = Set(Self.unavailableIDs(in: parent.root).compactMap { id -> LayoutUnavailableNode? in
            if case .unavailable(_, let node) = id { node } else { nil }
        })
        for run in runs.reversed() {
            let nodes = run.nodes.filter { !existing.contains($0) }
            let items = nodes.map { node in
                defer { tree.nextBoxID += 1 }
                return Item(id: .unavailable(tree.nextBoxID, node), box: nil, children: [], length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false)
            }
            var parentID = tree.root.id
            var index = 0
            switch run.anchor {
            case .after(let ref):
                if let target = Self.find(in: tree.root, where: { $0.ref == ref }), let location = tree.location(of: target.id) {
                    parentID = location.parent
                    index = location.index + 1
                }
            case .start(let container):
                if let container, let target = Self.find(in: tree.root, where: { $0.ref == container && $0.box != nil }) {
                    parentID = target.id
                }
            }
            for item in items {
                _ = tree.insert(item, into: parentID, at: index)
                index += 1
            }
        }
        return tree
    }

    /// 知らないノードを残す場所。同じコンテナの中の、知っているノードの後ろか、コンテナの先頭。
    private enum Anchor: Equatable {
        case after(LayoutNodeRef<Part>)
        case start(of: LayoutNodeRef<Part>?)
    }

    private static func find(in item: Item, where matches: (Item) -> Bool) -> Item? {
        if matches(item) { return item }
        for child in item.children {
            if let found = find(in: child, where: matches) { return found }
        }
        return nil
    }

    /// `item`とその中の、このバージョンが知らないノード。
    static func unavailableIDs(in item: Item) -> Set<ID> {
        var ids: Set<ID> = []
        if case .unavailable = item.id { ids.insert(item.id) }
        for child in item.children { ids.formUnion(unavailableIDs(in: child)) }
        return ids
    }

    /// `item`かその中に、このバージョンが知らないノードがあるか。
    public static func containsUnavailable(_ item: Item) -> Bool {
        if case .unavailable = item.id { return true }
        return item.children.contains(where: containsUnavailable)
    }

    /// 新しい番号の空白。
    private mutating func newSpacer() -> Item {
        defer { nextBoxID += 1 }
        return Item(id: .spacer(nextBoxID), box: nil, children: [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false)
    }

    /// グリッドの子を置いたマス。グリッドの子でなければnil。
    public func cell(of id: ID) -> StackLayoutGrid<Part>.Cell? {
        guard let location = location(of: id), let parent = item(location.parent), let grid = parent.box?.grid else { return nil }
        let cells = PartLayout<Part>.Grid(columns: grid.columns, children: parent.children.map { PartLayout<Part>.Child(.spacer, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) }).cells
        return cells[location.index]
    }

    /// ドラッグで並べ替えたあとの並びで作り直す。`children`は、コンテナごとに、並べ替えたあとの子を並びの順で返す。
    /// 返らない部品は外し、新しく並んだ置いていない部品は置く。子のなくなったコンテナは残さない。部品の下に子が並ぶか、上限を超えればnil。
    /// 空白は、置いていない部品のセクションから並べたもの（`newSpacer`）も含めて、グリッドの中にだけ並べられる。
    public func rearranged(children: (ID) -> [ID]) -> PartLayoutTree? {
        var seen: Set<ID> = []
        var invalid = false
        var tree = self
        let looseRoot = isLoose ? root.id : nil
        func rebuild(_ id: ID, inGrid: Bool) -> Item? {
            if case .spacer = id, !inGrid {
                invalid = true
                return nil
            }
            guard id == .newSpacer || seen.insert(id).inserted else { return nil }
            // 置いていなかった文字のコンテナを置くときは、自分の文字の行を新しく作る。
            if case .text(let part) = id { return Self.find(id, in: tree.root) ?? Self.ownText(of: part) }
            guard var item = id == .newSpacer ? tree.newSpacer() : item(id) ?? Self.newPart(id) else { return nil }
            var ids = children(id)
            if item.isTextContainer, let own = Self.part(of: id) {
                // 子を並べない一覧（インラインの子のない行や、閉じた行）では、今の子をそのまま持つ。
                if ids.isEmpty { ids = item.children.isEmpty ? [.text(own)] : item.children.map(\.id) }
                let inlineable = ids.allSatisfy { child in
                    switch child {
                    case .text(let part): part == own
                    case .part(let part): Part.textParts.contains(part) || Part.inlineSymbolParts.contains(part)
                    // 新しいバージョンがインラインに置いたものなので、インラインのまま持つ。
                    case .unavailable: true
                    case .box, .spacer: false
                    }
                }
                guard inlineable, ids.filter({ if case .text = $0 { true } else { false } }).count == 1 else {
                    invalid = true
                    return nil
                }
                item.children = ids.compactMap { rebuild($0, inGrid: false) }
                return item
            }
            guard let box = item.box else {
                invalid = invalid || !ids.isEmpty
                return item
            }
            item.children = ids.compactMap { rebuild($0, inGrid: box.grid != nil || id == looseRoot) }
            return item
        }
        guard let rebuilt = rebuild(root.id, inGrid: false), !invalid else { return nil }
        // このバージョンが知らないノードは、並べ替えで外せない。
        guard Self.unavailableIDs(in: rebuilt) == Self.unavailableIDs(in: root) else { return nil }
        tree.root = rebuilt
        // 子のなくなったコンテナと空白しか残っていないコンテナは、メニューで外したときと同じく、グリッドの中では空白にし、ほかでは消す。
        tree.pruneEmptyBoxes()
        return tree.validated()
    }

    /// ドラッグで並べ替えたあとの並びで作り直す。`topLevel`はツリーのリストの一番外側の並び、`children`はコンテナごとの子の並び。
    /// 一番外側に2つ以上並べたら、ルートに並べたツリーにする。ルートの並びが1つに戻ったら、それをルートにする（`validated`）。
    public func rearranged(topLevel: [ID], children: (ID) -> [ID]) -> PartLayoutTree? {
        if !isLoose, topLevel == [root.id] {
            return rearranged(children: children)
        }
        var tree = self
        if !tree.isLoose {
            tree.root = Item(id: .box(tree.nextBoxID), box: Self.looseRootBox, children: [tree.root], length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false)
            tree.nextBoxID += 1
            tree.isLoose = true
        }
        let wrapper = tree.root.id
        return tree.rearranged { $0 == wrapper ? topLevel : children($0) }
    }

    /// ルートに並べた並びを囲む縦並び。何も置いていないツリーのルートのコンテナと、ルートに1つだけ置いたときに囲むコンテナにも使う。
    private static var looseRootBox: Box { Box(axis: .vertical, alignment: .start, justification: .start, gap: .none) }

    /// 置いていなかった部品を置くときの子。文字のコンテナは、自分の文字の行を持たせる。
    private static func newPart(_ id: ID) -> Item? {
        guard case .part(let part) = id else { return nil }
        // 中身に合わせる。縦並びに置いたときに、余りを使って伸ばされた並びの余りを受け取らないように。
        return Item(id: .part(part), box: nil, children: Part.textParts.contains(part) ? [ownText(of: part)] : [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false)
    }

    private static func part(of id: ID) -> Part? {
        switch id {
        case .part(let part), .text(let part): part
        case .box, .spacer, .unavailable: nil
        }
    }

    /// 囲んで作ったコンテナの中の間隔。決め方はdocs/post-layout.mdの「囲むときの間隔」にある。
    /// 横並びとグリッドの列の間隔は、部品と空白だけなら段1、コンテナを含めば段2。縦並びは段2で、直接の子の縦並びがあれば、そのいちばん大きい段より1段大きくする。
    private static func wrappingGap(of item: Item) -> SpacingScale.Level {
        switch item.box?.kind {
        case .horizontal?, .grid?:
            return item.children.contains { $0.box != nil } ? .s2 : .s1
        case .vertical?, nil:
            let inner = item.children.compactMap { child -> Int? in
                guard child.box?.kind == .vertical, case .level(let level)? = child.box?.gap else { return nil }
                return level.rawValue
            }.max()
            guard let inner else { return .s2 }
            return SpacingScale.Level(rawValue: min(inner + 1, SpacingScale.Level.s4.rawValue)) ?? .s4
        }
    }

    // MARK: コンテナ

    /// `id`を新しいコンテナ1つに入れる。新しいコンテナは`id`の長さ、余白、優先度、結合する数を受け継ぎ、`id`はコンテナの最初の子になる。ルートを囲むと、新しいコンテナがルートになる。
    /// グリッドで囲むと、中身に合わせる列1つのグリッドにする。新しいコンテナの中の間隔は、子の形から決める（`wrappingGap`）。空白は囲めない。
    public func wrapping(_ id: ID, in kind: PartLayout<Part>.BoxKind) -> PartLayoutTree? {
        switch id {
        case .spacer, .text, .unavailable: return nil
        case .part, .box: break
        }
        // インラインの子は、箱に入れられない。
        if let location = location(of: id), item(location.parent)?.isTextContainer == true { return nil }
        var tree = self
        let newBox = Box(
            axis: kind == .horizontal ? .horizontal : .vertical, alignment: .start, justification: .start, gap: .none,
            grid: kind == .grid ? Box.Grid(columns: [.fit], rowGap: .level(.s2)) : nil
        )
        if id == root.id {
            var box = Item(id: .box(tree.nextBoxID), box: newBox, children: [root], length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false)
            let gap = Self.wrappingGap(of: box)
            box.box?.gap = .level(gap)
            tree.root = box
            tree.nextBoxID += 1
            return tree.validated()
        }
        guard let location = location(of: id), var parent = item(location.parent) else { return nil }
        let inner = parent.children[location.index]
        // 縦並びで囲んだ子は中身の高さにする。囲んだコンテナが伸ばされても、余りを受け取らないように。
        // 縦並びの中の子を横並びで囲むと、子の長さは高さから幅に変わるので、受け継がずにコンテナの幅いっぱいにする。
        // グリッドの子の長さは使われていないので、横並びで囲むときは中身の幅にする。余りを使うと、中身に合わせる列で測ったときに残りの幅をすべて取るため。
        let innerLength: PartLayout<Part>.Length = switch (kind, parent.box?.kind) {
        case (.vertical, _), (.grid, _): .fit
        case (.horizontal, .horizontal?): inner.length
        case (.horizontal, .grid?): .fit
        case (.horizontal, _): .fill
        }
        var box = Item(
            id: .box(tree.nextBoxID),
            box: newBox,
            children: [Item(id: inner.id, box: inner.box, children: inner.children, length: innerLength, padding: .zero, priority: 0, excludedFromAlignment: false, visibility: inner.visibility, isHidden: inner.isHidden, isSingleLine: inner.isSingleLine, lineLimit: inner.lineLimit, inlineGap: inner.inlineGap, key: inner.key)],
            length: inner.length, padding: inner.padding, priority: inner.priority, excludedFromAlignment: inner.excludedFromAlignment,
            rowSpan: inner.rowSpan, columnSpan: inner.columnSpan
        )
        let gap = Self.wrappingGap(of: box)
        box.box?.gap = .level(gap)
        tree.nextBoxID += 1
        parent.children[location.index] = box
        tree.replace(parent)
        return tree.validated()
    }

    /// コンテナの中の子を、コンテナのあった位置に並べる。ルートは解除できない。グリッドのほかへ出す空白は残さない。
    public func unwrapping(_ id: ID) -> PartLayoutTree? {
        guard case .box = id, let location = location(of: id), var parent = item(location.parent), let box = item(id) else { return nil }
        var children = parent.box?.grid == nil ? box.children.filter { !$0.isSpacer } : box.children
        guard !children.isEmpty else { return nil }
        // 1つだけの子は、囲んだときにコンテナへ移した指定も戻す。
        if children.count == 1 {
            children[0].length = box.length
            children[0].padding = box.padding
            children[0].rowSpan = box.rowSpan
            children[0].columnSpan = box.columnSpan
            children[0].priority = box.priority
            children[0].excludedFromAlignment = box.excludedFromAlignment
        }
        // 解除したコンテナの表示する条件は、中の子が条件を持たないなら子に移す。コンテナに付けた表示と表示する条件は、中の子をまとめて出し入れするため。
        if box.visibility != .always {
            for index in children.indices where children[index].visibility == .always {
                children[index].visibility = box.visibility
            }
        }
        if box.isHidden {
            for index in children.indices {
                children[index].isHidden = true
            }
        }
        parent.children.replaceSubrange(location.index...location.index, with: children)
        var tree = self
        tree.replace(parent)
        return tree.validated()
    }

    // MARK: 指定

    /// コンテナの種類、揃え方、寄せ方、中の間隔、はみ出し、グリッドの列と行を変える。縦並びにしたら、横並びとグリッドでしか使わない揃え方（ベースライン、文字の上端と下端）を、左か右に戻す。
    /// グリッドを横並びか縦並びにしたら、空白を外す。部品が残らなければnil。
    public func setting(_ box: Box, of id: ID) -> PartLayoutTree? {
        guard var item = item(id), item.box != nil else { return nil }
        let box = Self.normalized(box)
        if box.grid == nil {
            item.children.removeAll(where: \.isSpacer)
            guard !item.children.isEmpty else { return nil }
        } else if box.grid?.columns.isEmpty == true {
            return nil
        }
        item.box = box
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 縦並びでは、横並びとグリッドでしか使わない揃え方（ベースライン、文字の上端と下端）を、左か右に戻す。
    static func normalized(_ box: Box) -> Box {
        guard box.kind == .vertical else { return box }
        var box = box
        switch box.alignment {
        case .firstBaseline, .textTop: box.alignment = .start
        case .textBottom: box.alignment = .end
        case .start, .center, .end: break
        }
        return box
    }

    /// グリッドの子が、結合する行数と列数を変える。
    public func setting(rowSpan: Int, columnSpan: Int, of id: ID) -> PartLayoutTree? {
        guard var item = item(id), cell(of: id) != nil else { return nil }
        item.rowSpan = min(max(rowSpan, 1), PostLayoutFile.maximumColumns)
        item.columnSpan = min(max(columnSpan, 1), PostLayoutFile.maximumColumns)
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 子の「表示」を変える。ルートと、文字のコンテナの自分の文字と、空白は「表示」を持たない。
    public func setting(isHidden: Bool, of id: ID) -> PartLayoutTree? {
        guard id != root.id, var item = item(id), !item.isOwnText, !item.isSpacer else { return nil }
        item.isHidden = isHidden
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 子の表示する条件と、折り返さないかを変える。折り返さないかは、文字のコンテナでだけ変えられる。
    public func setting(visibility: PartLayout<Part>.Visibility, isSingleLine: Bool, of id: ID) -> PartLayoutTree? {
        guard id != root.id, var item = item(id) else { return nil }
        if isSingleLine != item.isSingleLine {
            guard item.isTextContainer else { return nil }
        }
        item.visibility = visibility
        item.isSingleLine = isSingleLine
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 文字のコンテナの、切る行数とインラインの間隔を変える。
    public func setting(lineLimit: PartLayout<Part>.LineLimit, inlineGap: PartLayout<Part>.Spacing, of id: ID) -> PartLayoutTree? {
        guard var item = item(id), item.isTextContainer else { return nil }
        let maximum = PostLayoutFile.maximumLines
        item.lineLimit = PartLayout<Part>.LineLimit(
            threshold: min(max(lineLimit.threshold, 0), maximum), truncatedLines: min(max(lineLimit.truncatedLines, 0), maximum), ending: lineLimit.ending,
            maximumCharacters: min(max(lineLimit.maximumCharacters, 0), PostLayoutFile.maximumCharacters),
            characterEnding: LayoutLineLimit.characterEndings.contains(lineLimit.characterEnding) ? lineLimit.characterEnding : LayoutLineLimit.none.characterEnding,
            fadeWidth: max(lineLimit.fadeWidth, 0)
        )
        item.inlineGap = inlineGap
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 子の長さ、余白、優先度、整列の基準にしないかを変える。
    public func setting(length: PartLayout<Part>.Length, padding: PartLayout<Part>.Padding, priority: Int, excludedFromAlignment: Bool, of id: ID) -> PartLayoutTree? {
        guard id != root.id, var item = item(id) else { return nil }
        item.length = length
        item.padding = padding
        item.priority = priority
        item.excludedFromAlignment = excludedFromAlignment
        var tree = self
        tree.replace(item)
        return tree
    }

    // MARK: ふだんの画面

    /// ふだんの画面の部品の行。決まりはdocs/post-layout.mdの「編集画面」にある。
    public struct PartSwitch: Hashable, Sendable {
        public let part: Part
        /// スイッチの値。「表示」がオフのコンテナの中の部品は、オフとして出す。
        public let isOn: Bool
        /// 「表示」がオフの部品の中のインラインの子は、自分の「表示」の値のまま無効にする。
        public let isEnabled: Bool
    }

    /// ふだんの画面に並べる部品の行。コンテナをすべて開いたツリーの並び順で、インラインの子も含める。
    public var partSwitches: [PartSwitch] {
        var switches: [PartSwitch] = []
        func visit(_ item: Item, hiddenBox: Bool, hiddenPart: Bool) {
            if case .part(let part) = item.id {
                switches.append(hiddenPart
                    ? PartSwitch(part: part, isOn: !item.isHidden, isEnabled: false)
                    : PartSwitch(part: part, isOn: !item.isHidden && !hiddenBox, isEnabled: true))
            }
            for child in item.children {
                visit(child, hiddenBox: hiddenBox || item.box != nil && item.isHidden, hiddenPart: hiddenPart || item.box == nil && item.isHidden)
            }
        }
        for child in root.children {
            visit(child, hiddenBox: false, hiddenPart: false)
        }
        return switches
    }

    /// ふだんの画面で、部品`part`のスイッチをオンにしたツリー。
    /// 親（ルートは含めない）に「表示」がオフのものがあれば、そのうち最も外側のものからPの親までをすべてオンにし、それぞれの中で`part`へ続かない子をオフにする。ふだんの画面で新しくオンになるのが`part`だけになるように。
    /// 「表示」がオフの部品の中のインラインの子ならnil。
    public func showing(_ part: Part) -> PartLayoutTree? {
        var chain: [ID] = []
        var hiddenPartAncestor = false
        var hiddenStart: Int?
        func find(_ item: Item) -> Bool {
            if item.id == .part(part) { return true }
            for child in item.children {
                guard find(child) else { continue }
                chain.insert(item.id, at: 0)
                return true
            }
            return false
        }
        guard find(root) else { return nil }
        // ルートは「表示」を持たない。
        chain.removeFirst()
        for (index, id) in chain.enumerated() {
            guard let item = item(id), item.isHidden else { continue }
            if item.box == nil { hiddenPartAncestor = true }
            if hiddenStart == nil { hiddenStart = index }
        }
        guard !hiddenPartAncestor else { return nil }
        var tree = self
        if let hiddenStart {
            for index in hiddenStart..<chain.count {
                guard var parent = tree.item(chain[index]) else { return nil }
                let next = index + 1 < chain.count ? chain[index + 1] : .part(part)
                parent.isHidden = false
                for childIndex in parent.children.indices where parent.children[childIndex].id != next {
                    let child = parent.children[childIndex]
                    guard !child.isOwnText, !child.isSpacer else { continue }
                    parent.children[childIndex].isHidden = true
                }
                tree.replace(parent)
            }
        }
        return tree.setting(isHidden: false, of: .part(part))
    }

    // MARK: 中で使う

    /// ルートからの子を直す。子の値だけを直し、ツリーの形を変えないところ（`LayoutValues.swift`）で使う。
    mutating func updateRoot(_ update: (inout Item) -> Void) {
        update(&root)
    }

    private static func find(_ id: ID, in item: Item) -> Item? {
        if item.id == id { return item }
        return item.children.lazy.compactMap { find(id, in: $0) }.first
    }

    private static func location(of id: ID, in item: Item) -> (parent: ID, index: Int)? {
        if let index = item.children.firstIndex(where: { $0.id == id }) { return (item.id, index) }
        return item.children.lazy.compactMap { location(of: id, in: $0) }.first
    }

    /// `id`を外して返す。`prunes`なら、子のなくなったコンテナを残さない。
    private mutating func take(_ id: ID, prunes: Bool = true) -> Item? {
        var taken: Item?
        func remove(from item: inout Item) {
            if let index = item.children.firstIndex(where: { $0.id == id }) {
                taken = item.children.remove(at: index)
                return
            }
            for index in item.children.indices where taken == nil {
                remove(from: &item.children[index])
            }
        }
        remove(from: &root)
        if prunes {
            pruneEmptyBoxes()
        }
        return taken
    }

    /// 子のなくなったコンテナを消す。ルートは消さない。空白しか残っていないコンテナも、部品のないコンテナとして消す。
    /// グリッドの直接の子のコンテナは、消す代わりに、結合する数を受け継いだ空白にする。後ろの子の詰まるマスをずらさないため。
    private mutating func pruneEmptyBoxes() {
        func prune(_ item: inout Item, nextID: inout Int) {
            for index in item.children.indices {
                prune(&item.children[index], nextID: &nextID)
            }
            let inGrid = item.box?.grid != nil
            item.children = item.children.compactMap { child in
                guard child.box != nil, Self.parts(in: child).isEmpty, !Self.containsUnavailable(child) else { return child }
                guard inGrid else { return nil }
                defer { nextID += 1 }
                return Item(id: .spacer(nextID), box: nil, children: [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false, rowSpan: child.rowSpan, columnSpan: child.columnSpan)
            }
        }
        prune(&root, nextID: &nextBoxID)
    }

    private mutating func insert(_ moved: Item, into parent: ID, at index: Int) -> Bool {
        var inserted = false
        func insert(in item: inout Item) {
            if item.id == parent {
                item.children.insert(moved, at: min(max(index, 0), item.children.count))
                inserted = true
                return
            }
            for child in item.children.indices where !inserted {
                insert(in: &item.children[child])
            }
        }
        insert(in: &root)
        return inserted
    }

    private mutating func replace(_ replacement: Item) {
        func replace(in item: inout Item) -> Bool {
            if item.id == replacement.id {
                item = replacement
                return true
            }
            for child in item.children.indices where replace(in: &item.children[child]) {
                return true
            }
            return false
        }
        _ = replace(in: &root)
    }

    /// ファイルの上限に収まれば返す。何も置いていなければ、ルートのコンテナを、ルートの並びを囲むのと同じ縦並びに戻す。どの外し方で空になっても、次に置く部品が同じコンテナに入るように。
    private func validated() -> PartLayoutTree? {
        // ルートの並びが1つ以下に戻ったら、囲まずにそれをルートにする。部品が1つだけなら、置いた数によらず縦並びで囲む。
        if isLoose, root.children.count <= 1 {
            var tree = self
            tree.isLoose = false
            if let only = tree.root.children.first {
                if only.box != nil {
                    // 子のときの指定（余白、表示の条件など）は、ルートでは使わず保存もしないので外す。残すと、また外へ並べたときに戻ってしまう。
                    tree.root = Item(id: only.id, box: only.box, children: only.children, length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false, key: only.key)
                } else if !only.isSpacer {
                    tree.root = Item(id: tree.root.id, box: Self.looseRootBox, children: [only], length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false, key: tree.root.key)
                }
            }
            return tree.validated()
        }
        if !root.children.isEmpty, placedParts.isEmpty, !Self.containsUnavailable(root) {
            var tree = self
            tree.root.children = []
            return tree.validated()
        }
        if isEmpty, root.box != Self.looseRootBox {
            var tree = self
            tree.root.box = Self.looseRootBox
            return tree.validated()
        }
        // インラインの子のある文字のコンテナは、ファイルを読むとき（`PostLayoutFile`の`Reader.inline`）と同じく、入れ子の深さを1段使う。
        func depth(_ item: Item) -> Int {
            item.box == nil && !(item.isTextContainer && item.children.count > 1) ? 0 : 1 + (item.children.map(depth).max() ?? 0)
        }
        func count(_ item: Item) -> Int {
            (item.isOwnText ? 0 : 1) + item.children.map(count).reduce(0, +)
        }
        guard depth(root) <= PostLayoutFile.maximumDepth, count(root) <= PostLayoutFile.maximumNodes else { return nil }
        return self
    }
}
