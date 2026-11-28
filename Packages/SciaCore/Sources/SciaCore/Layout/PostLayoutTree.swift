/// 編集画面で直すレイアウトの木。箱と部品にIDを振り、IDで指して動かす。決まりはdocs/post-layout.mdの「編集画面」にある。
/// ルートはいつも箱にする。部品1つだけのレイアウトは、その部品を縦並びの箱に入れたものと同じに並ぶため。
public struct PostLayoutTree: Hashable, Sendable {
    public enum ID: Hashable, Sendable {
        case part(PostLayoutPart)
        /// 箱。番号は、この木の中で箱を見分けるだけのもので、ファイルには書かない。
        case box(Int)
        /// 空白。番号は、箱と同じく、この木の中で見分けるだけのもの。
        case spacer(Int)

        /// 置いていない部品の節に並べる空白。置くたびに、新しい番号の空白を作る。
        public static let newSpacer = ID.spacer(-1)
    }

    public struct Box: Hashable, Sendable {
        public var axis: PostLayout.Axis
        public var alignment: PostLayout.Alignment
        public var justification: PostLayout.Justification
        /// 中のすき間。
        public var gap: PostLayout.Spacing
        /// はみ出しの扱い。
        public var overflow: PostLayout.Overflow = .standard
        /// グリッドなら、列と行のあいだ。列のあいだは`gap`で持つ。横並びと縦並びではnil。
        public var grid: Grid?

        public struct Grid: Hashable, Sendable {
            public var columns: [PostLayout.Length]
            public var rowGap: PostLayout.Spacing

            public init(columns: [PostLayout.Length], rowGap: PostLayout.Spacing) {
                self.columns = columns
                self.rowGap = rowGap
            }
        }

        public var kind: PostLayout.BoxKind {
            if grid != nil { return .grid }
            return axis == .horizontal ? .horizontal : .vertical
        }
    }

    public struct Item: Hashable, Sendable {
        public let id: ID
        /// 箱の向きと揃え方。部品ならnil。
        public var box: Box?
        public var children: [Item]
        public var length: PostLayout.Length
        public var padding: PostLayout.Padding
        public var priority: Int
        public var excludedFromAlignment: Bool
        /// グリッドの子が、またぐ行の数と列の数。
        public var rowSpan = 1
        public var columnSpan = 1

        public var isSpacer: Bool {
            if case .spacer = id { true } else { false }
        }
    }

    public private(set) var root: Item
    public let name: String
    private var nextBoxID: Int

    public init(_ layout: PostLayout) {
        var nextBoxID = 0
        func item(_ child: PostLayout.Child) -> Item {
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
            }
            return Item(
                id: id, box: box, children: child.node.children.map(item),
                length: child.length, padding: child.padding, priority: child.priority, excludedFromAlignment: child.excludedFromAlignment,
                rowSpan: child.rowSpan, columnSpan: child.columnSpan
            )
        }
        let root = switch layout.root {
        case .stack, .grid: layout.root
        case .part, .spacer: PostLayout.Node.stack(PostLayout.Stack(axis: .vertical, children: [PostLayout.Child(layout.root)]))
        }
        self.root = item(PostLayout.Child(root))
        name = layout.name
        self.nextBoxID = nextBoxID
    }

    /// 部品を1つも置いていない。ルートの箱を外したか、最後の部品を外したとき。ルートの箱は中身のないまま残るが、リストには出さない。
    public var isEmpty: Bool {
        root.children.isEmpty
    }

    /// 何も置いていない木のルートの箱。次に部品を置くと、保存するときと同じ横並びの箱に入る。中のすき間は、部品だけの横並びを整えたときと同じ段1にする。
    private static let emptyRootBox = Box(axis: .horizontal, alignment: .start, justification: .start, gap: .level(.s1))

    /// 何も置いていない木を保存するときのレイアウト。横並びの箱に本文だけを置く（docs/post-layout.mdの「編集画面」）。
    public static let emptyFallback = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [.part(.body)])))

    /// ファイルと同じ形のレイアウト。何も置いていなければ、`emptyFallback`。
    public var layout: PostLayout {
        guard !isEmpty else { return Self.emptyFallback }
        func child(_ item: Item) -> PostLayout.Child {
            let node: PostLayout.Node = switch (item.id, item.box) {
            case (.part(let part), _): .part(part)
            case (.spacer, _): .spacer
            case (.box, let box?) where box.grid != nil:
                .grid(PostLayout.Grid(columns: box.grid?.columns ?? [.fill], columnGap: box.gap, rowGap: box.grid?.rowGap ?? .none, alignment: box.alignment, overflow: box.overflow, children: item.children.map(child)))
            case (.box, let box):
                .stack(PostLayout.Stack(axis: box?.axis ?? .vertical, alignment: box?.alignment ?? .start, justification: box?.justification ?? .start, gap: box?.gap ?? .none, overflow: box?.overflow ?? .standard, children: item.children.map(child)))
            }
            return PostLayout.Child(node, length: item.length, padding: item.padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, rowSpan: item.rowSpan, columnSpan: item.columnSpan)
        }
        return PostLayout(name: name, root: child(root).node)
    }

    /// 置いていない部品。部品の並びの順。
    public var unplacedParts: [PostLayoutPart] {
        let placed = Set(placedParts)
        return PostLayoutPart.allCases.filter { !placed.contains($0) }
    }

    /// 木に置いた部品。何も置いていなければ空で、保存するときの`emptyFallback`の部品は含めない。
    public var placedParts: [PostLayoutPart] {
        Self.parts(in: root)
    }

    /// `item`の中の部品。入れ子の中まで、並びの順。
    public static func parts(in item: Item) -> [PostLayoutPart] {
        if case .part(let part) = item.id { return [part] }
        return item.children.flatMap(parts(in:))
    }

    public func item(_ id: ID) -> Item? {
        Self.find(id, in: root)
    }

    /// `id`の入っている箱と、その中の位置。ルートと、置いていない部品ではnil。
    public func location(of id: ID) -> (parent: ID, index: Int)? {
        Self.location(of: id, in: root)
    }

    // MARK: 動かす

    /// `id`を、箱`parent`の`index`番目に移す。`index`は、`id`を外す前の`parent`の子で数える。
    /// 置いていない部品なら、置く。移せない（箱を自分の中へ移す、上限を超える）ならnil。
    public func moving(_ id: ID, into parent: ID, at index: Int) -> PostLayoutTree? {
        guard id != root.id, let parentBox = item(parent)?.box else { return nil }
        if case .box = id, Self.find(parent, in: item(id) ?? root) != nil { return nil }
        // 空白はグリッドの中にだけ置く。
        if case .spacer = id, parentBox.grid == nil { return nil }
        var tree = self
        var index = index
        let moved: Item
        if id == .newSpacer {
            moved = tree.newSpacer()
        } else if let location = location(of: id) {
            // 子のなくなった箱は、入れ終えてから消す。先に消すと、入れる先の位置がずれたり、入れる先が消えたりする。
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

    public func movingUp(_ id: ID) -> PostLayoutTree? {
        guard let location = location(of: id), location.index > 0 else { return nil }
        return moving(id, into: location.parent, at: location.index - 1)
    }

    public func movingDown(_ id: ID) -> PostLayoutTree? {
        guard let location = location(of: id), let parent = item(location.parent), location.index < parent.children.count - 1 else { return nil }
        return moving(id, into: location.parent, at: location.index + 2)
    }

    /// すぐ前の子が箱なら、その箱の最後の子にする。
    public func movingIntoPrevious(_ id: ID) -> PostLayoutTree? {
        guard let location = location(of: id), location.index > 0, let parent = item(location.parent) else { return nil }
        let previous = parent.children[location.index - 1]
        guard previous.box != nil else { return nil }
        return moving(id, into: previous.id, at: previous.children.count)
    }

    /// 入っている箱のすぐ後ろへ出す。ルートの子は出せない。
    public func movingOut(_ id: ID) -> PostLayoutTree? {
        guard let location = location(of: id), let outer = self.location(of: location.parent) else { return nil }
        return moving(id, into: outer.parent, at: outer.index + 1)
    }

    /// 置いていない部品を、ルートの箱の最後に置く。
    public func placing(_ part: PostLayoutPart) -> PostLayoutTree? {
        guard location(of: .part(part)) == nil else { return nil }
        return moving(.part(part), into: root.id, at: root.children.count)
    }

    /// 空白をルートの箱の最後に置く。空白はグリッドの中にだけ置けるので、ルートの箱がグリッドでなければnil。
    public func placingSpacer() -> PostLayoutTree? {
        moving(.newSpacer, into: root.id, at: root.children.count)
    }

    /// 部品をレイアウトから外す。最後の部品を外すと、何も置いていない木になる。
    public func removing(_ part: PostLayoutPart) -> PostLayoutTree? {
        removing(.part(part))
    }

    /// 部品か箱をレイアウトから外す。箱は中の部品ごと外す。ルートの箱を外すと、すべての部品を外し、何も置いていない木になる。
    /// グリッドの直接の子を外したら、その場所に空白を残す。後ろの子の詰まるマスをずらさないため。空白を外したら、空白を消す。
    public func removing(_ id: ID) -> PostLayoutTree? {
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
            // 部品のなくなったグリッドは、ほかの箱と同じく残さない。
            tree.pruneEmptyBoxes()
            if Self.parts(in: tree.root).isEmpty { tree.root.children = [] }
            return tree.validated()
        }
        guard tree.take(id) != nil else { return nil }
        return tree.validated()
    }

    /// 新しい番号の空白。
    private mutating func newSpacer() -> Item {
        defer { nextBoxID += 1 }
        return Item(id: .spacer(nextBoxID), box: nil, children: [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false)
    }

    /// グリッドの子を置いたマス。グリッドの子でなければnil。
    public func cell(of id: ID) -> StackLayoutGrid<PostLayoutPart>.Cell? {
        guard let location = location(of: id), let parent = item(location.parent), let grid = parent.box?.grid else { return nil }
        let cells = PostLayout.Grid(columns: grid.columns, children: parent.children.map { PostLayout.Child(.spacer, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) }).cells
        return cells[location.index]
    }

    /// ドラッグで並べ替えたあとの並びで作り直す。`children`は、箱ごとに、並べ替えたあとの子を並びの順で返す。
    /// 返らない部品は外し、新しく並んだ置いていない部品は置く。子のなくなった箱は残さない。部品の下に子が並ぶか、上限を超えればnil。
    /// 空白は、置いていない部品の節から並べたもの（`newSpacer`）も含めて、グリッドの中にだけ並べられる。
    public func rearranged(children: (ID) -> [ID]) -> PostLayoutTree? {
        var seen: Set<ID> = []
        var invalid = false
        var tree = self
        func rebuild(_ id: ID, inGrid: Bool) -> Item? {
            if case .spacer = id, !inGrid {
                invalid = true
                return nil
            }
            guard id == .newSpacer || seen.insert(id).inserted else { return nil }
            guard var item = id == .newSpacer ? tree.newSpacer() : item(id) ?? Self.newPart(id) else { return nil }
            let ids = children(id)
            guard let box = item.box else {
                invalid = invalid || !ids.isEmpty
                return item
            }
            item.children = ids.compactMap { rebuild($0, inGrid: box.grid != nil) }
            return item
        }
        guard let rebuilt = rebuild(root.id, inGrid: false), !invalid else { return nil }
        tree.root = rebuilt
        // 子のなくなった箱と空白しか残っていない箱は、メニューで外したときと同じく、グリッドの中では空白にし、ほかでは消す。
        tree.pruneEmptyBoxes()
        return tree.validated()
    }

    /// 置いていなかった部品を置くときの子。
    private static func newPart(_ id: ID) -> Item? {
        guard case .part(let part) = id else { return nil }
        // 中身に合わせる。縦並びに置いたときに、余りを使って伸ばされた並びの余りを受け取らないように。
        return Item(id: .part(part), box: nil, children: [], length: .fit, padding: .zero, priority: 0, excludedFromAlignment: false)
    }

    /// 箱`id`と、その中の箱の中のすき間を、木の形から入れ直す。ほかの指定は変えない。決め方はdocs/post-layout.mdの「すき間を整える」にある。
    public func tidyingSpacing(in id: ID) -> PostLayoutTree? {
        guard let item = item(id), item.box != nil else { return nil }
        func tidy(_ item: Item) -> Item {
            guard item.box != nil else { return item }
            var item = item
            item.children = item.children.map(tidy)
            let gap = Self.tidyGap(of: item)
            item.box?.gap = .level(gap)
            if item.box?.grid != nil { item.box?.grid?.rowGap = .level(.s2) }
            return item
        }
        var tree = self
        tree.replace(tidy(item))
        return tree
    }

    /// 横並びとグリッドの列のあいだは、部品と空白だけなら段1、箱を含めば段2。縦並びは段2で、直接の子の縦並びがあれば、そのいちばん大きい段より1段大きくする。
    /// グリッドの行のあいだは段2で、`tidying`で入れる。子の箱は整え終えている。
    private static func tidyGap(of item: Item) -> SpacingScale.Level {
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

    // MARK: 箱

    /// `id`を新しい箱1つに入れる。新しい箱は`id`の長さ、余白、優先度、またぐ数を受け継ぎ、`id`は箱の最初の子になる。ルートを囲むと、新しい箱がルートになる。
    /// グリッドで囲むと、中身に合わせる列1つのグリッドにする。新しい箱の中のすき間は、整えたときと同じ決め方で入れる。空白は囲めない。
    public func wrapping(_ id: ID, in kind: PostLayout.BoxKind) -> PostLayoutTree? {
        if case .spacer = id { return nil }
        var tree = self
        let newBox = Box(
            axis: kind == .horizontal ? .horizontal : .vertical, alignment: .start, justification: .start, gap: .none,
            grid: kind == .grid ? Box.Grid(columns: [.fit], rowGap: .level(.s2)) : nil
        )
        if id == root.id {
            var box = Item(id: .box(tree.nextBoxID), box: newBox, children: [root], length: .fill, padding: .zero, priority: 0, excludedFromAlignment: false)
            let gap = Self.tidyGap(of: box)
            box.box?.gap = .level(gap)
            tree.root = box
            tree.nextBoxID += 1
            return tree.validated()
        }
        guard let location = location(of: id), var parent = item(location.parent) else { return nil }
        let inner = parent.children[location.index]
        // 縦並びで囲んだ子は中身の高さにする。囲んだ箱が伸ばされても、余りを受け取らないように。
        // 縦並びの中の子を横並びで囲むと、子の長さは高さから幅に変わるので、受け継がずに箱の幅いっぱいにする。
        // グリッドの子の長さは使われていないので、横並びで囲むときは中身の幅にする。余りを使うと、中身に合わせる列で測ったときに残りの幅をすべて取るため。
        let innerLength: PostLayout.Length = switch (kind, parent.box?.kind) {
        case (.vertical, _), (.grid, _): .fit
        case (.horizontal, .horizontal?): inner.length
        case (.horizontal, .grid?): .fit
        case (.horizontal, _): .fill
        }
        var box = Item(
            id: .box(tree.nextBoxID),
            box: newBox,
            children: [Item(id: inner.id, box: inner.box, children: inner.children, length: innerLength, padding: .zero, priority: 0, excludedFromAlignment: false)],
            length: inner.length, padding: inner.padding, priority: inner.priority, excludedFromAlignment: inner.excludedFromAlignment,
            rowSpan: inner.rowSpan, columnSpan: inner.columnSpan
        )
        let gap = Self.tidyGap(of: box)
        box.box?.gap = .level(gap)
        tree.nextBoxID += 1
        parent.children[location.index] = box
        tree.replace(parent)
        return tree.validated()
    }

    /// 箱の中の子を、箱のあった位置に並べる。ルートはほどけない。グリッドのほかへ出す空白は残さない。
    public func unwrapping(_ id: ID) -> PostLayoutTree? {
        guard case .box = id, let location = location(of: id), var parent = item(location.parent), let box = item(id) else { return nil }
        var children = parent.box?.grid == nil ? box.children.filter { !$0.isSpacer } : box.children
        guard !children.isEmpty else { return nil }
        // 1つだけの子は、囲んだときに箱へ移した指定も戻す。
        if children.count == 1 {
            children[0].length = box.length
            children[0].padding = box.padding
            children[0].rowSpan = box.rowSpan
            children[0].columnSpan = box.columnSpan
            children[0].priority = box.priority
            children[0].excludedFromAlignment = box.excludedFromAlignment
        }
        parent.children.replaceSubrange(location.index...location.index, with: children)
        var tree = self
        tree.replace(parent)
        return tree.validated()
    }

    // MARK: 指定

    /// 箱の向き、揃え方、寄せ方、中のすき間、はみ出し、グリッドの列と行を変える。縦並びにしたら、横並びとグリッドでしか使わないベースラインの揃えを戻す。
    /// グリッドを横並びか縦並びにしたら、空白を外す。部品が残らなければnil。
    public func setting(_ box: Box, of id: ID) -> PostLayoutTree? {
        guard var item = item(id), item.box != nil else { return nil }
        var box = box
        if box.kind == .vertical, box.alignment == .firstBaseline {
            box.alignment = .start
        }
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

    /// グリッドの子が、またぐ行の数と列の数を変える。
    public func setting(rowSpan: Int, columnSpan: Int, of id: ID) -> PostLayoutTree? {
        guard var item = item(id), cell(of: id) != nil else { return nil }
        item.rowSpan = min(max(rowSpan, 1), PostLayoutFile.maximumColumns)
        item.columnSpan = min(max(columnSpan, 1), PostLayoutFile.maximumColumns)
        var tree = self
        tree.replace(item)
        return tree
    }

    /// 子の長さ、余白、優先度、揃えの基準にしないかを変える。
    public func setting(length: PostLayout.Length, padding: PostLayout.Padding, priority: Int, excludedFromAlignment: Bool, of id: ID) -> PostLayoutTree? {
        guard id != root.id, var item = item(id) else { return nil }
        item.length = length
        item.padding = padding
        item.priority = priority
        item.excludedFromAlignment = excludedFromAlignment
        var tree = self
        tree.replace(item)
        return tree
    }

    // MARK: 中で使う

    private static func find(_ id: ID, in item: Item) -> Item? {
        if item.id == id { return item }
        return item.children.lazy.compactMap { find(id, in: $0) }.first
    }

    private static func location(of id: ID, in item: Item) -> (parent: ID, index: Int)? {
        if let index = item.children.firstIndex(where: { $0.id == id }) { return (item.id, index) }
        return item.children.lazy.compactMap { location(of: id, in: $0) }.first
    }

    /// `id`を外して返す。`prunes`なら、子のなくなった箱を残さない。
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

    /// 子のなくなった箱を消す。ルートは消さない。空白しか残っていない箱も、部品のない箱として消す。
    /// グリッドの直接の子の箱は、消す代わりに、またぐ数を受け継いだ空白にする。後ろの子の詰まるマスをずらさないため。
    private mutating func pruneEmptyBoxes() {
        func prune(_ item: inout Item, nextID: inout Int) {
            for index in item.children.indices {
                prune(&item.children[index], nextID: &nextID)
            }
            let inGrid = item.box?.grid != nil
            item.children = item.children.compactMap { child in
                guard child.box != nil, Self.parts(in: child).isEmpty else { return child }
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

    /// ファイルの上限に収まれば返す。何も置いていなければ、ルートを外したときと同じく、ルートの箱を横並びに戻す。どの外し方で空になっても、次に置く部品が同じ箱に入るように。
    private func validated() -> PostLayoutTree? {
        if !root.children.isEmpty, placedParts.isEmpty {
            var tree = self
            tree.root.children = []
            return tree.validated()
        }
        if isEmpty, root.box != Self.emptyRootBox {
            var tree = self
            tree.root.box = Self.emptyRootBox
            return tree.validated()
        }
        func depth(_ item: Item) -> Int {
            item.box == nil ? 0 : 1 + (item.children.map(depth).max() ?? 0)
        }
        func count(_ item: Item) -> Int {
            1 + item.children.map(count).reduce(0, +)
        }
        guard depth(root) <= PostLayoutFile.maximumDepth, count(root) <= PostLayoutFile.maximumNodes else { return nil }
        return self
    }
}
