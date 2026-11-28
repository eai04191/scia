public import CoreGraphics
public import Foundation

/// 投稿の行のレイアウトに置ける部品。決まりはdocs/post-layout.mdの「部品」にある。`rawValue`はファイルに書くので、一度使った値は変えない。
public enum PostLayoutPart: String, CaseIterable, Sendable {
    /// 前置きの記号（ブースト、返信、固定）。
    case contextSymbol
    /// ブーストした人のアイコン。
    case boosterAvatar
    /// 前置きの文字（ブーストした人の名前、返信と固定のラベル）。
    case contextText
    case avatar
    case name
    case handle
    case time
    /// 公開範囲の記号。
    case visibility
    /// 編集済みの“*”。
    case edited
    case filterWarning
    case spoiler
    /// 注意書きの文字だけ。ボックスも開閉のボタンも持たない。
    case spoilerText
    case body
    case poll
    case media
    case linkCard
    /// 引用とXの投稿の囲み。
    case quote
    /// 投稿にあるメディア、投票、リンクカード、引用を、種類ごとに1つずつ並べた記号。
    case attachmentSymbols
    case reactions
    case filterNote
    case actionBar

    /// 前置きの部品。
    public static let contextParts: Set<PostLayoutPart> = [.contextSymbol, .boosterAvatar, .contextText]
    /// 「折り返さない」を付けられる部品。
    public static let singleLineParts: Set<PostLayoutPart> = [.body, .spoilerText]
}

/// 投稿の行の、部品の並べ方。決まりはdocs/post-layout.mdにある。
public struct PostLayout: Hashable, Sendable {
    public indirect enum Node: Hashable, Sendable {
        case part(PostLayoutPart)
        case stack(Stack)
        case grid(Grid)
        /// グリッドのマスを空けておく。グリッドの中にだけ置く。
        case spacer
    }

    public struct Stack: Hashable, Sendable {
        public var axis: Axis
        public var alignment: Alignment
        /// 横並びで、子の幅の合計が並びより狭いときに寄せる側。
        public var justification: Justification
        /// 中のすき間。隣り合う子のあいだに取る。
        public var gap: Spacing
        /// 子が、割り当てた幅からはみ出したときの扱い。
        public var overflow: Overflow
        public var children: [Child]
        /// 見本でガイド線を描くときだけ入れる、元のレイアウトでのルートからの子の番号の並び（`taggingGuides()`）。ファイルには書かない。
        public var guideTag: [Int]?

        public init(axis: Axis, alignment: Alignment = .start, justification: Justification = .start, gap: Spacing = .none, overflow: Overflow = .standard, children: [Child]) {
            self.axis = axis
            self.alignment = alignment
            self.justification = justification
            self.gap = gap
            self.overflow = overflow
            self.children = children
        }
    }

    /// 列と行を持つコンテナ。決まりはdocs/post-layout.mdの「グリッド」にある。
    public struct Grid: Hashable, Sendable {
        /// 列ごとの幅の決め方。
        public var columns: [Length]
        public var columnGap: Spacing
        public var rowGap: Spacing
        /// 行の中の揃え方。
        public var alignment: Alignment
        public var overflow: Overflow
        public var children: [Child]
        /// `Stack.guideTag`と同じ。
        public var guideTag: [Int]?

        public init(columns: [Length], columnGap: Spacing = .none, rowGap: Spacing = .none, alignment: Alignment = .start, overflow: Overflow = .standard, children: [Child]) {
            self.columns = columns
            self.columnGap = columnGap
            self.rowGap = rowGap
            self.alignment = alignment
            self.overflow = overflow
            self.children = children
        }

        /// 子を並び順に詰めたマス。
        public var cells: [StackLayoutGrid<PostLayoutPart>.Cell] {
            StackLayoutGrid<PostLayoutPart>(columns: columns.map { _ in .fit }, children: children.map { StackLayoutChild(.spacer, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) }).placement()
        }
    }

    /// コンテナの種類。
    public enum BoxKind: Hashable, Sendable {
        case horizontal
        case vertical
        case grid
    }

    public enum Justification: String, Sendable {
        case start
        case center
        case end
    }

    public enum Axis: String, Sendable {
        case horizontal
        case vertical
    }

    /// 揃え方。横並びとグリッドの「上」「下」は枠の端、「文字の上端」「文字の下端」は見た目の端（字面）で揃える（docs/post-layout.mdの「並べ方」）。
    public enum Alignment: String, Sendable {
        case start
        case center
        case end
        case firstBaseline
        case textTop
        case textBottom
    }

    public enum Length: Hashable, Sendable {
        case fit
        case fill
        case fixed(Double)
    }

    /// 子が、コンテナが割り当てた幅からはみ出したときの扱い。決まりはdocs/post-layout.mdの「並べ方」にある。
    public enum Overflow: Hashable, Sendable {
        case clip
        /// 端の内側の、この長さで透明にしていく。
        case fade(Double)
        case visible

        /// コンテナの既定。コンテナという種類の既定で、プリセットやコンテナごとには持たない（docs/post-layout.mdの「並べ方」）。
        public static let standard = Overflow.visible
        /// 「ぼかす」を選んだときに始める、ぼかす幅。
        public static let defaultFadeWidth: Double = 10
    }

    /// コンテナの中の、隣り合う子の見た目の端どうしのすき間。
    public enum Spacing: Hashable, Sendable {
        case none
        /// 段で決める。プリセットが段の長さを変えると一緒に変わる。
        case level(SpacingScale.Level)
        /// 段によらない長さ。
        case length(Double)
    }

    /// 子の外側の余白。段によらない長さで持つ。
    public struct Padding: Hashable, Sendable {
        public var top: Double
        public var leading: Double
        public var bottom: Double
        public var trailing: Double

        public static let zero = Padding(top: 0, leading: 0, bottom: 0, trailing: 0)

        public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
            self.top = top
            self.leading = leading
            self.bottom = bottom
            self.trailing = trailing
        }
    }

    /// 子を出す条件。決まりはdocs/post-layout.mdの「表示」にある。`rawValue`はファイルに書く。
    public enum Visibility: String, CaseIterable, Sendable {
        case always
        /// 注意書きのある投稿では、注意書きを開いている間だけ出す。
        case spoilerOpened
        /// アクションバーを開いている間だけ出す。
        case actionBarOpened
    }

    public struct Child: Hashable, Sendable {
        public var node: Node
        public var length: Length
        public var padding: Padding
        public var priority: Int
        public var excludedFromAlignment: Bool
        /// グリッドの子が、結合する行数と列数。
        public var rowSpan: Int
        public var columnSpan: Int
        public var visibility: Visibility
        /// 改行を空白に替えて1行で描き、中身の幅で測る。`PostLayoutPart.singleLineParts`の部品でだけ効く。
        public var isSingleLine: Bool

        public init(_ node: Node, length: Length = .fill, padding: Padding = .zero, priority: Int = 0, excludedFromAlignment: Bool = false, rowSpan: Int = 1, columnSpan: Int = 1, visibility: Visibility = .always, isSingleLine: Bool = false) {
            self.node = node
            self.length = length
            self.padding = padding
            self.priority = priority
            self.excludedFromAlignment = excludedFromAlignment
            self.rowSpan = rowSpan
            self.columnSpan = columnSpan
            self.visibility = visibility
            self.isSingleLine = isSingleLine
        }

        public static func part(_ part: PostLayoutPart, length: Length = .fill, padding: Padding = .zero, priority: Int = 0, excludedFromAlignment: Bool = false, visibility: Visibility = .always) -> Child {
            Child(.part(part), length: length, padding: padding, priority: priority, excludedFromAlignment: excludedFromAlignment, visibility: visibility)
        }

        public static func stack(_ axis: Axis, alignment: Alignment = .start, justification: Justification = .start, gap: Spacing = .none, overflow: Overflow = .standard, length: Length = .fill, priority: Int = 0, _ children: [Child]) -> Child {
            Child(.stack(Stack(axis: axis, alignment: alignment, justification: justification, gap: gap, overflow: overflow, children: children)), length: length, priority: priority)
        }

        public static let spacer = Child(.spacer)
    }

    /// 読み込んだレイアウトの名前。組み込みのレイアウトでは空。
    public var name: String
    public var root: Node

    public init(name: String = "", root: Node) {
        self.name = name
        self.root = root
    }

    /// 置いた部品。レイアウトの中の順。
    public var parts: [PostLayoutPart] {
        root.parts
    }

    /// アイコンの下を空けているか。すべての部品を含むいちばん内側のコンテナで、アイコンを含む子にほかの部品がなく、その下に何も置いていなければ、アイコンの下は空いている。
    /// 横並びでは、アイコンを含む子にほかの部品がなければ空いている。グリッドでは、アイコンのマスより下の行で、アイコンと同じ列にほかの部品がなければ空いている。
    /// アイコンをコンテナで包んでも同じに見る。返信をつなぐ線は、アイコンの下を通るので、このときだけ引く（docs/post-layout.mdの「区切り線と返信をつなぐ線」）。
    public var leavesSpaceBelowAvatar: Bool {
        avatarPlacement != nil
    }

    /// アイコンを、文字の列より左に置いているか。アイコンの下を空け、前置きのほかの部品を含む最初の子より左にアイコンがあるとき。
    /// 前置きは出ない投稿が多いので、アイコンより左にあっても見ない。区切り線を文字の列の左端から引くのに使う（docs/post-layout.mdの「区切り線と返信をつなぐ線」）。
    public var placesAvatarBeforeText: Bool {
        avatarPlacement ?? false
    }

    /// アイコンの下を空けていればアイコンを文字より左に置いているか、空けていなければnil。
    private var avatarPlacement: Bool? {
        guard parts.contains(.avatar), let box = Self.innermostBox(containing: Set(parts), in: root) else { return nil }
        let children = box.children
        guard let avatar = children.firstIndex(where: { $0.node.parts.contains(.avatar) }), children[avatar].node.parts == [.avatar] else { return nil }
        let text = children.firstIndex { child in child.node.parts.contains { $0 != .avatar && !PostLayoutPart.contextParts.contains($0) } }
        switch box {
        case .stack(let stack):
            guard stack.axis == .horizontal else { return nil }
            return text.map { avatar < $0 } ?? true
        case .grid(let grid):
            let cells = grid.cells
            let below = children.indices.contains { index in
                index != avatar && !children[index].node.parts.isEmpty
                    && cells[index].row >= cells[avatar].row + cells[avatar].rowSpan
                    && cells[index].column < cells[avatar].column + cells[avatar].columnSpan
                    && cells[avatar].column < cells[index].column + cells[index].columnSpan
            }
            guard !below else { return nil }
            return text.map { cells[avatar].column + cells[avatar].columnSpan <= cells[$0].column } ?? true
        case .part, .spacer:
            return nil
        }
    }

    /// `a`と`b`を同じ段に置いているか。2つを含むいちばん内側のコンテナが横並びか、グリッドで同じ行にかかれば、同じ段にある。どちらかを置いていなければfalse。
    /// 名前とハンドルを2段に分けているかを、これで見る。
    public func sharesRow(_ a: PostLayoutPart, _ b: PostLayoutPart) -> Bool {
        switch Self.innermostBox(containing: [a, b], in: root) {
        case .stack(let stack):
            return stack.axis == .horizontal
        case .grid(let grid):
            let cells = grid.cells
            guard let first = grid.children.firstIndex(where: { $0.node.parts.contains(a) }),
                  let second = grid.children.firstIndex(where: { $0.node.parts.contains(b) }) else { return false }
            return cells[first].row < cells[second].row + cells[second].rowSpan && cells[second].row < cells[first].row + cells[first].rowSpan
        case .part, .spacer, nil:
            return false
        }
    }

    private static func innermostBox(containing parts: Set<PostLayoutPart>, in node: Node) -> Node? {
        guard node.isBox, parts.isSubset(of: node.parts) else { return nil }
        return node.children.lazy.compactMap { innermostBox(containing: parts, in: $0.node) }.first ?? node
    }

    /// フィルターの警告を置いていなければ、注意書き、本文、投票、メディア、リンクカード、引用のうち、最初に置いた部品の前に差し込んだレイアウト。
    /// 警告は使う人が自分で決めたものなので、置いていなくても出す（docs/post-layout.mdの「部品を置かないとき」）。
    public func ensuringFilterWarning() -> PostLayout {
        guard !parts.contains(.filterWarning) else { return self }
        let covered: [PostLayoutPart] = [.spoiler, .body, .poll, .media, .linkCard, .quote]
        guard let first = parts.first(where: covered.contains) else {
            return PostLayout(name: name, root: .stack(Stack(axis: .vertical, gap: .level(.s3), children: [Child(root, length: .fit), .part(.filterWarning, length: .fit)])))
        }
        return PostLayout(name: name, root: Self.inserting(.filterWarning, before: first, in: root))
    }

    /// 一番下にアクションバーを足したレイアウト。アクションバーを置いていないレイアウトで、操作でアクションバーを開いたときに使う（docs/post-action-bar.mdの「引き出し」）。
    public func appendingActionBar() -> PostLayout {
        guard !parts.contains(.actionBar) else { return self }
        return PostLayout(name: name, root: .stack(Stack(axis: .vertical, gap: .level(.s3), children: [Child(root, length: .fit), .part(.actionBar, length: .fit)])))
    }

    /// `target`を含むコンテナの中で、`target`の子の前に`part`を差し込む。`target`だけのレイアウトと、`target`がグリッドの直接の子のときは、2つを段3の縦並びに入れる。
    /// グリッドに子を足すと、後ろの子の詰まるマスがずれるため。
    private static func inserting(_ part: PostLayoutPart, before target: PostLayoutPart, in node: Node) -> Node {
        let pair = Node.stack(Stack(axis: .vertical, gap: .level(.s3), children: [.part(part, length: .fit), .part(target, length: .fit)]))
        guard node.isBox else { return node == .part(target) ? pair : node }
        var children = node.children
        guard let index = children.firstIndex(where: { $0.node.parts.contains(target) }) else { return node }
        if children[index].node == .part(target) {
            if case .stack(let stack) = node {
                // 縦並びの子は中身の高さにする。余りを使うと、伸ばされた並びの余りを受け取ってしまう。
                children.insert(.part(part, length: stack.axis == .vertical ? .fit : .fill), at: index)
            } else {
                children[index].node = pair
            }
        } else {
            children[index].node = inserting(part, before: target, in: children[index].node)
        }
        return node.replacingChildren(children)
    }

    /// エンジン（`StackLayout`）で並べる形。段のすき間は`spacing`で長さにする。
    public func stackNode(spacing: (SpacingScale.Level) -> CGFloat) -> StackLayoutNode<PostLayoutPart> {
        Self.stackNode(root, spacing: spacing)
    }

    private static func stackNode(_ node: Node, spacing: (SpacingScale.Level) -> CGFloat) -> StackLayoutNode<PostLayoutPart> {
        func length(_ spacingValue: Spacing) -> CGFloat {
            switch spacingValue {
            case .none: 0
            case .level(let level): spacing(level)
            case .length(let value): CGFloat(value)
            }
        }
        func child(_ child: Child, gap: CGFloat) -> StackLayoutChild<PostLayoutPart> {
            let padding = StackLayoutInsets(top: CGFloat(child.padding.top), leading: CGFloat(child.padding.leading), bottom: CGFloat(child.padding.bottom), trailing: CGFloat(child.padding.trailing))
            return StackLayoutChild(
                stackNode(child.node, spacing: spacing), length: child.length.engine, spacingBefore: gap, padding: padding,
                priority: child.priority, excludedFromAlignment: child.excludedFromAlignment, rowSpan: child.rowSpan, columnSpan: child.columnSpan
            )
        }
        switch node {
        case .part(let part):
            return .part(part)
        case .spacer:
            return .spacer
        case .stack(let stack):
            let axis: StackLayoutStack<PostLayoutPart>.Axis = switch stack.axis {
            case .horizontal: .horizontal
            case .vertical: .vertical
            }
            let justification: StackLayoutStack<PostLayoutPart>.Justification = switch stack.justification {
            case .start: .start
            case .center: .center
            case .end: .end
            }
            let gap = length(stack.gap)
            var engine = StackLayoutStack(axis: axis, alignment: stack.alignment.engine, justification: justification, overflow: stack.overflow.engine, children: stack.children.map { child($0, gap: gap) })
            engine.guideTag = stack.guideTag
            return .stack(engine)
        case .grid(let grid):
            var engine = StackLayoutGrid(
                columns: grid.columns.map(\.engine), columnSpacing: length(grid.columnGap), rowSpacing: length(grid.rowGap),
                alignment: grid.alignment.engine, overflow: grid.overflow.engine, children: grid.children.map { child($0, gap: 0) }
            )
            engine.guideTag = grid.guideTag
            return .grid(engine)
        }
    }
}

extension PostLayout.Node {
    /// 子を持つコンテナか。
    public var isBox: Bool {
        switch self {
        case .stack, .grid: true
        case .part, .spacer: false
        }
    }

    /// コンテナの子。部品と空白では空。
    public var children: [PostLayout.Child] {
        switch self {
        case .stack(let stack): stack.children
        case .grid(let grid): grid.children
        case .part, .spacer: []
        }
    }

    /// 子を入れ替えたコンテナ。部品と空白はそのまま返す。
    public func replacingChildren(_ children: [PostLayout.Child]) -> PostLayout.Node {
        switch self {
        case .stack(var stack):
            stack.children = children
            return .stack(stack)
        case .grid(var grid):
            grid.children = children
            return .grid(grid)
        case .part, .spacer:
            return self
        }
    }

    /// 中の部品。並びの順。
    public var parts: [PostLayoutPart] {
        switch self {
        case .part(let part): [part]
        case .spacer: []
        case .stack, .grid: children.flatMap(\.node.parts)
        }
    }
}

extension PostLayout.Length {
    var engine: StackLayoutChild<PostLayoutPart>.Length {
        switch self {
        case .fit: .fit
        case .fill: .fill
        case .fixed(let value): .fixed(CGFloat(value))
        }
    }
}

extension PostLayout.Alignment {
    var engine: StackLayoutStack<PostLayoutPart>.Alignment {
        switch self {
        case .start: .start
        case .center: .center
        case .end: .end
        case .firstBaseline: .firstBaseline
        case .textTop: .textTop
        case .textBottom: .textBottom
        }
    }
}

extension PostLayout.Overflow {
    var engine: StackLayoutStack<PostLayoutPart>.Overflow {
        switch self {
        case .clip: .clip
        case .fade(let width): .fade(CGFloat(width))
        case .visible: .visible
        }
    }
}

extension PostLayout {
    /// 組み込みのプリセット「標準」のレイアウト。決まりはdocs/post-layout.mdの「プリセットとの関係」にある。
    public static let standard = PostLayoutShape.layout(wrapsBelowAvatar: false, stacksNames: false, placesActionBar: true)
    /// 組み込みのプリセット「コンパクト」のレイアウト。標準からアクションバーを外す。
    public static let compact = PostLayoutShape.layout(wrapsBelowAvatar: false, stacksNames: false, placesActionBar: false)

    /// 標準のレイアウトを、アイコンの下を空けない並べ方（docs/post-header-layout.md）や、名前とハンドルを2段に分ける並べ方にしたもの。
    /// 組み込みのプリセットには置かず、ファイルで作る並べ方の見本にする。
    public static func standard(wrapsBelowAvatar: Bool, stacksNames: Bool) -> PostLayout {
        PostLayoutShape.layout(wrapsBelowAvatar: wrapsBelowAvatar, stacksNames: stacksNames, placesActionBar: true)
    }

    /// `part`を含む子と、そのすぐ後ろの子のあいだを`gap`にしたレイアウト。通知のメンションの行で、前置きと名前の行のあいだを、通知の見た目の値にするのに使う。
    /// 後ろに子のあるコンテナのうち、いちばん内側のもので変える。横並びと縦並びで、親のコンテナがその2つだけなら親の中のすき間を変え、ほかにも子があれば、2つを中のすき間が`gap`の同じ向きのコンテナに入れる。
    /// グリッドでは、2つが別の行にあれば行のすき間を、同じ行にあれば列のすき間を変える。グリッドの子をコンテナに入れると、後ろの子の詰まるマスがずれるため。
    public func settingGap(after part: PostLayoutPart, to gap: Spacing) -> PostLayout {
        PostLayout(name: name, root: Self.settingGap(after: part, to: gap, in: root)?.node ?? root)
    }

    /// 前置きと名前の行のあいだを`gap`にしたレイアウト。前置きの部品のうち、レイアウトの中で最後に置いたもののあとで変える。
    /// 前置きの文字を置かず、記号だけを置いたレイアウトでも、上書きを効かせるため。前置きの部品を置いていなければ、そのまま返す。
    public func settingGapAfterContext(to gap: Spacing) -> PostLayout {
        guard let last = parts.last(where: PostLayoutPart.contextParts.contains) else { return self }
        return settingGap(after: last, to: gap)
    }

    private static func settingGap(after part: PostLayoutPart, to gap: Spacing, in node: Node) -> (node: Node, applied: Bool)? {
        guard node.isBox else { return nil }
        var children = node.children
        guard let index = children.firstIndex(where: { $0.node.parts.contains(part) }) else { return nil }
        if let inner = settingGap(after: part, to: gap, in: children[index].node) {
            children[index].node = inner.node
            return (node.replacingChildren(children), true)
        }
        guard children.indices.contains(index + 1) else { return nil }
        switch node {
        case .stack(var stack):
            if children.count == 2 {
                stack.gap = gap
            } else {
                let wrapped = Array(children[index...index + 1])
                let pair = Stack(axis: stack.axis, alignment: stack.alignment, justification: stack.justification, gap: gap, overflow: stack.overflow, children: wrapped)
                // 横並びでは、どちらも余りを使わなければ、コンテナも中身の幅にする。余りを使うと、2つの後ろの子の位置が変わるため。
                let length: Length = stack.axis == .vertical || !wrapped.contains { $0.length == .fill } ? .fit : .fill
                let priority = wrapped.map(\.priority).max() ?? 0
                stack.children.replaceSubrange(index...index + 1, with: [Child(.stack(pair), length: length, priority: priority)])
            }
            return (.stack(stack), true)
        case .grid(var grid):
            let cells = grid.cells
            if cells[index + 1].row >= cells[index].row + cells[index].rowSpan {
                grid.rowGap = gap
            } else {
                grid.columnGap = gap
            }
            return (.grid(grid), true)
        case .part, .spacer:
            return nil
        }
    }

    /// `parts`を外したレイアウト。中身のなくなったコンテナも外す。グリッドの直接の子が外れたら、その場所に空白を残す。後ろの子の詰まるマスをずらさないため。
    /// どの部品も外れたら、そのまま返す。
    public func removing(_ parts: Set<PostLayoutPart>) -> PostLayout {
        Self.removing(from: root) { child in
            if case .part(let part) = child.node { parts.contains(part) } else { false }
        }.map { PostLayout(name: name, root: $0) } ?? self
    }

    /// コンテナに、ルートからの子の番号の並びを`guideTag`として付けたレイアウト。見本でガイド線を描くときに、子を外す前に付ける。
    /// 子を外したあとも、残ったコンテナは外す前の番号の並びを持つので、編集画面の木の項目（`PostLayoutTree.path(of:)`）と対応がとれる。
    public func taggingGuides() -> PostLayout {
        func tagged(_ node: Node, path: [Int]) -> Node {
            let children = node.children.enumerated().map { index, child in
                var child = child
                child.node = tagged(child.node, path: path + [index])
                return child
            }
            switch node.replacingChildren(children) {
            case .stack(var stack):
                stack.guideTag = path
                return .stack(stack)
            case .grid(var grid):
                grid.guideTag = path
                return .grid(grid)
            case let other:
                return other
            }
        }
        return PostLayout(name: name, root: tagged(root, path: []))
    }

    /// 投稿の状態で「表示」を満たさない子を外したレイアウト。外し方は`removing(_:)`と同じ。決まりはdocs/post-layout.mdの「表示」にある。
    /// - Parameter spoilerOpened: 注意書きを開いている。注意書きのない投稿ではtrue。
    public func showing(spoilerOpened: Bool, actionBarOpened: Bool) -> PostLayout {
        guard Self.contains(root, where: { $0.visibility != .always }) else { return self }
        let root = Self.removing(from: root) { child in
            switch child.visibility {
            case .always: false
            case .spoilerOpened: !spoilerOpened
            case .actionBarOpened: !actionBarOpened
            }
        }
        return PostLayout(name: name, root: root ?? .stack(Stack(axis: .vertical, children: [])))
    }

    /// アクションバーを開くと見え方が変わるか。アクションバーを置いていないか、「アクションバーを開いたとき」の子があるとき（docs/post-action-bar.mdの「引き出し」）。
    public var opensActionBar: Bool {
        !parts.contains(.actionBar) || Self.contains(root) { $0.visibility == .actionBarOpened }
    }

    /// 「折り返さない」を付けた子の部品。
    public var singleLineParts: Set<PostLayoutPart> {
        func collect(_ node: Node) -> [PostLayoutPart] {
            node.children.flatMap { child -> [PostLayoutPart] in
                if child.isSingleLine, case .part(let part) = child.node, PostLayoutPart.singleLineParts.contains(part) { return [part] }
                return collect(child.node)
            }
        }
        return Set(collect(root))
    }

    private static func contains(_ node: Node, where predicate: (Child) -> Bool) -> Bool {
        node.children.contains { predicate($0) || contains($0.node, where: predicate) }
    }

    /// `removes`を満たす子を外す。中身のなくなったコンテナも外す。グリッドの直接の子は、空白にして残す。部品が残らなければnil。
    private static func removing(from node: Node, where removes: (Child) -> Bool) -> Node? {
        switch node {
        case .part, .spacer:
            return node
        case .stack, .grid:
            let keepsPlace = if case .grid = node { true } else { false }
            let children: [Child] = node.children.compactMap { child in
                if !removes(child), let removed = removing(from: child.node, where: removes) {
                    var child = child
                    child.node = removed
                    return child
                }
                guard keepsPlace else { return nil }
                var spacer = child
                spacer.node = .spacer
                return spacer
            }
            return children.contains(where: { !$0.node.parts.isEmpty }) ? node.replacingChildren(children) : nil
        }
    }
}

/// 組み込みのレイアウトと、アイコンの下を空けない並べ方、名前とハンドルを2段に分ける並べ方を、レイアウトとして書く。
/// 中のすき間は、すき間を整えたときと同じにする（docs/post-layout.mdの「すき間を整える」）。
enum PostLayoutShape {
    /// - Parameters:
    ///   - wrapsBelowAvatar: アイコンの下を空けない（docs/post-header-layout.md）。
    ///   - stacksNames: 名前とハンドルを2段に分ける。
    static func layout(wrapsBelowAvatar: Bool, stacksNames: Bool, placesActionBar: Bool) -> PostLayout {
        // 名前を2段に分けるときも、ハンドルは別の縦並びに入れず、まとまりに直接並べる。縦並びに入れると、まとまりが縦並びを含んで段3になるため。
        let names: [PostLayout.Child] = stacksNames ? [nameTimeRow, .part(.handle)] : [nameRow]
        let text: [PostLayout.Child] = [.part(.filterWarning), .part(.spoiler), .part(.body, visibility: .spoilerOpened)]
        // 名前を2段に分けるときのハンドルは、投稿者と本文のまとまりに直接並べるので、まとまりのコンテナでぼかす。
        let covered: Set<PostLayoutPart> = [.poll, .media, .linkCard, .quote]
        let below: [PostLayout.Child] = [.poll, .media, .linkCard, .quote, .reactions, .filterNote].map { .part($0, visibility: covered.contains($0) ? .spoilerOpened : .always) } + (placesActionBar ? [.part(.actionBar)] : [])
        let children: [PostLayout.Child]
        if wrapsBelowAvatar {
            var content = PostLayout.Child.stack(.vertical, gap: .level(.s3), [.stack(.vertical, gap: .level(.s2), overflow: textFade, text)] + below)
            content.columnSpan = 2
            children = [.spacer, contextRow, .part(.avatar, length: .fit), names.count == 1 ? names[0] : .stack(.vertical, gap: .level(.s2), overflow: textFade, names), content]
        } else {
            children = [.spacer, contextRow, .part(.avatar, length: .fit), .stack(.vertical, gap: .level(.s3), [.stack(.vertical, gap: .level(.s2), overflow: textFade, names + text)] + below)]
        }
        return fittingVerticalChildren(PostLayout(root: .grid(PostLayout.Grid(columns: [.fit, .fill], columnGap: .level(.s2), rowGap: .level(.s2), alignment: .textTop, children: children))))
    }

    /// 縦並びの子を、中身の高さにする。組み立てでは長さを書かない子が多く、そのままだと余りを使い、伸ばされた並びの余りを受け取るため。
    private static func fittingVerticalChildren(_ layout: PostLayout) -> PostLayout {
        func fit(_ node: PostLayout.Node) -> PostLayout.Node {
            guard node.isBox else { return node }
            let vertical = if case .stack(let stack) = node { stack.axis == .vertical } else { false }
            return node.replacingChildren(node.children.map { child in
                var child = child
                child.node = fit(child.node)
                if vertical, child.length == .fill { child.length = .fit }
                return child
            })
        }
        return PostLayout(name: layout.name, root: fit(layout.root))
    }

    /// 1行の文字の部品を入れたコンテナの、はみ出しの扱い。入りきらない文字の行末をぼかす。
    private static let textFade = PostLayout.Overflow.fade(PostLayout.Overflow.defaultFadeWidth)

    /// 前置き。記号は左端の基準から外し、文字の列の左へはみ出させる。外した記号はコンテナの枠の中として扱うので、コンテナのぼかしは右へはみ出した文字にだけかかる。
    private static let contextRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [
        .part(.contextSymbol, length: .fit, excludedFromAlignment: true),
        .part(.boosterAvatar, length: .fit),
        .part(.contextText, length: .fit),
    ])

    /// 公開範囲の記号、“*”、時刻。今の行と同じく、長い名前より先に幅を取る。
    private static let timeParts = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), length: .fit, priority: 1, [
        .part(.visibility, length: .fit),
        .part(.edited, length: .fit),
        .part(.time, length: .fit),
    ])

    /// 名前、ハンドル、時刻を1段に並べる。名前とハンドルが余りを使い、どちらも置かなくても右に寄せるので、時刻は右端に寄る。
    private static let nameRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, justification: .end, gap: .level(.s2), [
        .stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [
            .part(.name, length: .fit),
            .part(.handle, length: .fill),
        ]),
        timeParts,
    ])

    /// 名前を2段に分けるときの1段目。名前と時刻を置く。名前はコンテナに入れ、入りきらなければそのコンテナの枠でぼかす。横並びの中の子の幅からはみ出しても、時刻に重なるだけでぼかさないため。
    private static let nameTimeRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, justification: .end, gap: .level(.s2), [
        .stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [.part(.name, length: .fit)]),
        timeParts,
    ])
}

/// レイアウトのファイル（JSON）の読み書き。ほかの人のファイルを読むので、読むときに確かめる。決まりはdocs/post-layout.mdの「ファイル」にある。
public enum PostLayoutFile {
    public static let version = 2
    /// コンテナの入れ子の深さの上限。
    public static let maximumDepth = 8
    /// 部品とコンテナを合わせた数の上限。
    public static let maximumNodes = 64
    /// グリッドの列の数と、子が結合する行数と列数の上限。
    public static let maximumColumns = 8
    /// ファイルの大きさの上限。部品とコンテナが上限の数でも収まり、展開する前に断れるようにする。
    public static let maximumBytes = 1_048_576

    public enum ReadError: Error, Equatable, Sendable {
        /// JSONとして読めないか、形が違う。
        case malformed
        /// 読めない版。
        case unsupportedVersion(Int)
        case tooDeep
        case tooManyNodes
        case tooLarge
        /// 置ける部品が1つもない。
        case noParts
    }

    public static func read(_ data: Data) -> Result<PostLayout, ReadError> {
        guard data.count <= maximumBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failure(.malformed) }
        guard let version = object["version"] as? Int else { return .failure(.malformed) }
        guard version == Self.version else { return .failure(.unsupportedVersion(version)) }
        guard let root = object["root"] as? [String: Any] else { return .failure(.malformed) }
        var reader = Reader()
        do {
            guard let node = try reader.node(root, depth: 0) else { return .failure(.noParts) }
            let name = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .success(PostLayout(name: name, root: node))
        } catch let error as ReadError {
            return .failure(error)
        } catch {
            return .failure(.malformed)
        }
    }

    public static func write(_ layout: PostLayout) -> Data {
        var object: [String: Any] = ["version": version, "root": json(layout.root)]
        if !layout.name.isEmpty {
            object["name"] = layout.name
        }
        // 書く値はどれもJSONにできる型なので、失敗しない。
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func json(_ node: PostLayout.Node) -> [String: Any] {
        switch node {
        case .part(let part):
            return ["part": part.rawValue]
        case .stack(let stack):
            var object: [String: Any] = [
                "axis": stack.axis.rawValue,
                "alignment": stack.alignment.rawValue,
                "children": stack.children.map(json),
            ]
            if stack.justification != .start {
                object["justify"] = stack.justification.rawValue
            }
            object["gap"] = json(stack.gap)
            object["overflow"] = json(stack.overflow)
            return ["stack": object]
        case .grid(let grid):
            var object: [String: Any] = [
                "columns": grid.columns.map(json),
                "alignment": grid.alignment.rawValue,
                "children": grid.children.map(json),
            ]
            object["columnGap"] = json(grid.columnGap)
            object["rowGap"] = json(grid.rowGap)
            object["overflow"] = json(grid.overflow)
            return ["grid": object]
        case .spacer:
            return ["spacer": true]
        }
    }

    private static func json(_ spacing: PostLayout.Spacing) -> Any? {
        switch spacing {
        case .none: nil
        case .level(let level): ["level": level.rawValue]
        case .length(let value): ["length": value]
        }
    }

    private static func json(_ overflow: PostLayout.Overflow) -> Any? {
        switch overflow {
        case .standard: nil
        case .clip: "clip"
        case .visible: "visible"
        case .fade(let width): ["fade": width]
        }
    }

    private static func json(_ length: PostLayout.Length) -> Any {
        switch length {
        case .fill: "fill"
        case .fit: "fit"
        case .fixed(let value): ["fixed": value]
        }
    }

    private static func json(_ child: PostLayout.Child) -> [String: Any] {
        var object = json(child.node)
        switch child.length {
        case .fill: break
        case .fit: object["length"] = "fit"
        case .fixed(let value): object["length"] = ["fixed": value]
        }
        if child.padding != .zero {
            object["padding"] = ["top": child.padding.top, "leading": child.padding.leading, "bottom": child.padding.bottom, "trailing": child.padding.trailing]
        }
        if child.priority != 0 {
            object["priority"] = child.priority
        }
        if child.excludedFromAlignment {
            object["excludedFromAlignment"] = true
        }
        if child.rowSpan != 1 {
            object["rowSpan"] = child.rowSpan
        }
        if child.columnSpan != 1 {
            object["columnSpan"] = child.columnSpan
        }
        if child.visibility != .always {
            object["visibility"] = child.visibility.rawValue
        }
        if child.isSingleLine {
            object["singleLine"] = true
        }
        return object
    }

    /// 読むあいだの、数えた部品とコンテナの数と、置いた部品。
    private struct Reader {
        var nodes = 0
        var seen: Set<PostLayoutPart> = []

        /// 出せる部品のない節はnil。知らない部品と、前に置いた部品は読み飛ばす。
        /// - Parameter inGrid: グリッドの直接の子か。空白はグリッドの中でだけ読み、グリッドの中で読めない部品は空白にする。後ろの子の詰まるマスをずらさないため。
        mutating func node(_ object: [String: Any], depth: Int, inGrid: Bool = false) throws -> PostLayout.Node? {
            nodes += 1
            guard nodes <= PostLayoutFile.maximumNodes else { throw ReadError.tooManyNodes }
            if let name = object["part"] as? String {
                guard let part = PostLayoutPart(rawValue: name), seen.insert(part).inserted else { return inGrid ? .spacer : nil }
                return .part(part)
            }
            if object["spacer"] != nil {
                return inGrid ? .spacer : nil
            }
            if let grid = object["grid"] as? [String: Any] {
                return try self.grid(grid, depth: depth)
            }
            guard let stack = object["stack"] as? [String: Any] else { throw ReadError.malformed }
            guard depth < PostLayoutFile.maximumDepth else { throw ReadError.tooDeep }
            guard let axis = (stack["axis"] as? String).flatMap(PostLayout.Axis.init(rawValue:)),
                  let children = stack["children"] as? [[String: Any]] else { throw ReadError.malformed }
            let alignment = try (stack["alignment"] as? String).map { name in
                guard let alignment = PostLayout.Alignment(rawValue: name) else { throw ReadError.malformed }
                return alignment
            } ?? .start
            let justification = try (stack["justify"] as? String).map { name in
                guard let justification = PostLayout.Justification(rawValue: name) else { throw ReadError.malformed }
                return justification
            } ?? .start
            let gap = try spacing(stack["gap"])
            let overflow = try overflow(stack["overflow"])
            let read = try children.compactMap { try child($0, depth: depth + 1) }
            guard !read.isEmpty else { return nil }
            return .stack(PostLayout.Stack(axis: axis, alignment: alignment, justification: justification, gap: gap, overflow: overflow, children: read))
        }

        private mutating func grid(_ grid: [String: Any], depth: Int) throws -> PostLayout.Node? {
            guard depth < PostLayoutFile.maximumDepth else { throw ReadError.tooDeep }
            guard let columnValues = grid["columns"] as? [Any], (1...PostLayoutFile.maximumColumns).contains(columnValues.count),
                  let children = grid["children"] as? [[String: Any]] else { throw ReadError.malformed }
            let columns = try columnValues.map(length)
            let alignment = try (grid["alignment"] as? String).map { name in
                guard let alignment = PostLayout.Alignment(rawValue: name) else { throw ReadError.malformed }
                return alignment
            } ?? .start
            let read = try children.compactMap { try child($0, depth: depth + 1, inGrid: true) }
            guard read.contains(where: { !$0.node.parts.isEmpty }) else { return nil }
            return .grid(PostLayout.Grid(
                columns: columns, columnGap: try spacing(grid["columnGap"]), rowGap: try spacing(grid["rowGap"]),
                alignment: alignment, overflow: try overflow(grid["overflow"]), children: read
            ))
        }

        /// グリッドの直接の子は、読めなかったコンテナも空白にする。後ろの子の詰まるマスをずらさないため。
        private mutating func child(_ object: [String: Any], depth: Int, inGrid: Bool = false) throws -> PostLayout.Child? {
            guard let node = try node(object, depth: depth, inGrid: inGrid) ?? (inGrid ? .spacer : nil) else { return nil }
            return PostLayout.Child(
                node,
                length: try length(object["length"]),
                padding: try padding(object["padding"]),
                priority: try priority(object["priority"]),
                excludedFromAlignment: object["excludedFromAlignment"] as? Bool ?? false,
                rowSpan: try span(object["rowSpan"]),
                columnSpan: try span(object["columnSpan"]),
                visibility: try visibility(object["visibility"]),
                isSingleLine: object["singleLine"] as? Bool ?? false
            )
        }

        private func visibility(_ value: Any?) throws -> PostLayout.Visibility {
            guard let value else { return .always }
            guard let name = value as? String, let visibility = PostLayout.Visibility(rawValue: name) else { throw ReadError.malformed }
            return visibility
        }

        private func span(_ value: Any?) throws -> Int {
            guard let value else { return 1 }
            guard let span = value as? Int, (1...PostLayoutFile.maximumColumns).contains(span) else { throw ReadError.malformed }
            return span
        }

        private func length(_ value: Any?) throws -> PostLayout.Length {
            switch value {
            case nil: return .fill
            case let name as String where name == "fill": return .fill
            case let name as String where name == "fit": return .fit
            case let object as [String: Any]:
                guard let fixed = try Self.number(object["fixed"]) else { throw ReadError.malformed }
                return .fixed(fixed)
            default: throw ReadError.malformed
            }
        }

        private func spacing(_ value: Any?) throws -> PostLayout.Spacing {
            guard let value else { return .none }
            guard let object = value as? [String: Any] else { throw ReadError.malformed }
            if let level = object["level"] {
                guard let raw = level as? Int, let level = SpacingScale.Level(rawValue: raw) else { throw ReadError.malformed }
                return .level(level)
            }
            guard let length = try Self.number(object["length"]) else { throw ReadError.malformed }
            return .length(length)
        }

        /// 書いていなければ既定にする。
        private func overflow(_ value: Any?) throws -> PostLayout.Overflow {
            switch value {
            case nil: return .standard
            case let name as String where name == "clip": return .clip
            case let name as String where name == "visible": return .visible
            case let object as [String: Any]:
                guard let width = try Self.number(object["fade"]) else { throw ReadError.malformed }
                return .fade(width)
            default: throw ReadError.malformed
            }
        }

        /// 書いていない辺は0にする。
        private func padding(_ value: Any?) throws -> PostLayout.Padding {
            guard let value else { return .zero }
            guard let object = value as? [String: Any] else { throw ReadError.malformed }
            func side(_ key: String) throws -> Double {
                guard let raw = object[key] else { return 0 }
                guard let length = try Self.number(raw) else { throw ReadError.malformed }
                return length
            }
            return PostLayout.Padding(top: try side("top"), leading: try side("leading"), bottom: try side("bottom"), trailing: try side("trailing"))
        }

        private func priority(_ value: Any?) throws -> Int {
            guard let value else { return 0 }
            guard let priority = value as? Int, (-1000...1000).contains(priority) else { throw ReadError.malformed }
            return priority
        }

        /// 長さとして読める値。負、無限、NaN、画面より大きい値は形が違うものとして扱う。
        private static func number(_ value: Any?) throws -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let length = number.doubleValue
            guard length.isFinite, length >= 0, length <= 10_000 else { throw ReadError.malformed }
            return length
        }
    }
}
