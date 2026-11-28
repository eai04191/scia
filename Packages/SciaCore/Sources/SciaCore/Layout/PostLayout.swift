public import CoreGraphics
public import Foundation

/// レイアウトに置ける部品の種類。`rawValue`はファイルに書く。
public protocol LayoutPart: RawRepresentable<String>, CaseIterable, Hashable, Sendable {
    /// 文字のコンテナにする、文字を描く部品。「折り返さない」と行数の指定を持ち、インラインの子を持てる（docs/text-container.md）。
    static var textParts: Set<Self> { get }
    /// 文字のコンテナのほかに、インラインに置けるアイコンの部品。
    static var inlineSymbolParts: Set<Self> { get }
    /// ファイルに書く、レイアウトの種類。投稿のレイアウトはnilで、種類を書かない。
    static var fileKind: String? { get }
    /// どのプリセットも値を持たないときのレイアウト。
    static var standardLayout: PartLayout<Self> { get }
    /// プリセットに持つ値のキー。
    static var presetKey: String { get }
}


/// 投稿の行のレイアウトに置ける部品。決まりはdocs/post-layout.mdの「部品」にある。`rawValue`はファイルに書くので、一度使った値は変えない。
public enum PostLayoutPart: String, LayoutPart {
    /// 投稿のコンテキストのアイコン（ブースト、返信、固定）。
    case contextSymbol
    /// 投稿のコンテキストのアバター。
    case contextAvatar
    /// 投稿のコンテキストの文字（ブーストした人の名前、返信と固定のラベル）。
    case contextText
    case avatar
    case name
    case handle
    case time
    /// 公開範囲のアイコン。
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
    /// 投稿にあるメディア、投票、リンクカード、引用を、種類ごとに1つずつ並べたアイコン。
    case attachmentSymbols
    case reactions
    case filterNote
    case actionBar
    /// 自動翻訳のアイコン。
    case translationMark

    /// 投稿のコンテキストの部品。
    public static let contextParts: Set<PostLayoutPart> = [.contextSymbol, .contextAvatar, .contextText]
    public static let textParts: Set<PostLayoutPart> = [.contextText, .name, .handle, .time, .edited, .spoilerText, .body, .filterNote]
    public static let inlineSymbolParts: Set<PostLayoutPart> = [.contextSymbol, .contextAvatar, .visibility, .attachmentSymbols, .translationMark]
    public static let fileKind: String? = nil
    public static var standardLayout: PostLayout { .standard }
    public static var presetKey: String { AppSettings.Keys.postLayout }
}

/// コンテナの種類。
public enum LayoutBoxKind: Hashable, Sendable {
    case horizontal
    case vertical
    case grid
}

public enum LayoutJustification: String, Sendable {
    case start
    case center
    case end
}

public enum LayoutAxis: String, Sendable {
    case horizontal
    case vertical
}

/// 揃え方。横並びとグリッドの「上」「下」は枠の端、「文字の上端」「文字の下端」は見た目の端（字面）で揃える（docs/post-layout.mdの「並べ方」）。
public enum LayoutAlignment: String, Sendable {
    case start
    case center
    case end
    case firstBaseline
    case textTop
    case textBottom
}

public enum LayoutLength: Hashable, Sendable {
    case fit
    case fill
    case fixed(Double)
}

/// 子が、コンテナが割り当てた幅からはみ出したときの扱い。決まりはdocs/post-layout.mdの「並べ方」にある。
public enum LayoutOverflow: Hashable, Sendable {
    case clip
    /// 端の内側の、この長さで透明にしていく。
    case fade(Double)
    case visible

    /// コンテナの既定。コンテナという種類の既定で、プリセットやコンテナごとには持たない（docs/post-layout.mdの「並べ方」）。
    public static let standard = LayoutOverflow.visible
    /// 「ぼかす」を選んだときに始める、ぼかす幅。
    public static let defaultFadeWidth: Double = 10
}

/// コンテナの中の、隣り合う子の見た目の端どうしのすき間。
public enum LayoutSpacing: Hashable, Sendable {
    case none
    /// 段で決める。プリセットが段の長さを変えると一緒に変わる。
    case level(SpacingScale.Level)
    /// 段によらない長さ。
    case length(Double)
}

/// 子の外側の余白。段によらない長さで持つ。
public struct LayoutPadding: Hashable, Sendable {
    public var top: Double
    public var leading: Double
    public var bottom: Double
    public var trailing: Double

    public static let zero = LayoutPadding(top: 0, leading: 0, bottom: 0, trailing: 0)

    public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }
}

/// 文字のコンテナを切る行数と最大文字数、切ったときの末尾の扱い。決まりはdocs/text-container.mdの「文字のコンテナ」にある。
public struct LayoutLineLimit: Hashable, Sendable {
    /// 折り返した行数がこれを超えたら切る。0なら切らない。
    public var threshold: Int
    /// 切ったときに描く行数。
    public var truncatedLines: Int
    public var ending: LayoutTextEnding
    /// 自分の文字を見た目の1文字で数え、これを超えたら切る。0なら切らない。
    public var maximumCharacters: Int
    /// 最大文字数で切ったところの扱い。「続きを読む」は選べない。
    public var characterEnding: LayoutTextEnding
    /// 行数か最大文字数で切ったときの「ぼかす」の幅。
    public var fadeWidth: Double

    public static let none = LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade)
    /// 最大文字数で切ったところの扱いに選べるもの。
    public static let characterEndings: [LayoutTextEnding] = [.ellipsis, .clip, .fade]

    public init(threshold: Int, truncatedLines: Int, ending: LayoutTextEnding, maximumCharacters: Int = 0, characterEnding: LayoutTextEnding = .ellipsis, fadeWidth: Double = LayoutOverflow.defaultFadeWidth) {
        self.threshold = threshold
        self.truncatedLines = truncatedLines
        self.ending = ending
        self.maximumCharacters = maximumCharacters
        self.characterEnding = characterEnding
        self.fadeWidth = fadeWidth
    }

    public var truncates: Bool { threshold > 0 }
    /// 最大文字数で切る。
    public var limitsCharacters: Bool { maximumCharacters > 0 }
    /// 行数か最大文字数のどちらかで「ぼかす」を使う。ぼかす幅は、このときだけ効く。
    public var usesFade: Bool { (truncates && ending == .fade) || (limitsCharacters && characterEnding == .fade) }

    /// 組み込みのレイアウトの本文。公式のWebクライアントに合わせて、32行を超えたら15行に切る（docs/long-post.mdの「切る」）。
    public static let standardBody = LayoutLineLimit(threshold: 32, truncatedLines: 15, ending: .readMore)

    /// 切ったときに描く行数。切ったときの行数が切り始める行数より多ければ、切り始める行数まで描く（docs/long-post.mdの「切る」）。
    public var drawnLines: Int { min(max(truncatedLines, 1), threshold) }
}

/// 文字のコンテナを切ったときの、最後の行の末尾の扱い。`rawValue`はファイルに書く。
public enum LayoutTextEnding: String, CaseIterable, Sendable {
    case clip
    case fade
    /// 末尾に“…”を付ける。
    case ellipsis
    /// 「続きを読む」を出し、押すとその場で全文に広げる。
    case readMore
}

/// 子を出す条件（「表示する条件」）。決まりはdocs/post-layout.mdの「表示」にある。`rawValue`はファイルに書く。
public enum LayoutVisibility: String, CaseIterable, Sendable {
    /// 条件なし。「表示」がオンならいつも出す。
    case always
    /// 注意書きのある投稿では、注意書きを開いている間だけ出す。
    case spoilerOpened
    /// アクションバーを開いている間だけ出す。
    case actionBarOpened
}

/// 投稿の行の、部品の並べ方。決まりはdocs/post-layout.mdにある。
public typealias PostLayout = PartLayout<PostLayoutPart>

/// 部品の並べ方。部品の種類は`Part`で決める。決まりはdocs/post-layout.mdにある。
public struct PartLayout<Part: LayoutPart>: Hashable, Sendable {
    public indirect enum Node: Hashable, Sendable {
        case part(Part)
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
        public var cells: [StackLayoutGrid<Part>.Cell] {
            StackLayoutGrid<Part>(columns: columns.map { _ in .fit }, children: children.map { StackLayoutChild(.spacer, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) }).placement()
        }
    }

    public typealias BoxKind = LayoutBoxKind
    public typealias Justification = LayoutJustification
    public typealias Axis = LayoutAxis
    public typealias Alignment = LayoutAlignment
    public typealias Length = LayoutLength
    public typealias Overflow = LayoutOverflow
    public typealias Spacing = LayoutSpacing
    public typealias Padding = LayoutPadding
    public typealias Visibility = LayoutVisibility
    public typealias LineLimit = LayoutLineLimit

    public struct Child: Hashable, Sendable {
        public var node: Node
        public var length: Length
        public var padding: Padding
        public var priority: Int
        public var excludedFromAlignment: Bool
        /// グリッドの子が、結合する行数と列数。
        public var rowSpan: Int
        public var columnSpan: Int
        /// 「表示する条件」。
        public var visibility: Visibility
        /// 「表示」がオフ。条件を満たさない子と同じく出さない。オフの間も`visibility`は持つ。
        public var isHidden: Bool
        /// 改行を空白に替えて1行で描き、中身の幅で測る。`Part.textParts`の部品でだけ効く。
        public var isSingleLine: Bool
        /// 切る行数。`Part.textParts`の部品でだけ効く。
        public var lineLimit: LineLimit
        /// インラインの子のあいだと、子と文字のあいだのすき間。
        public var inlineGap: Spacing
        /// 文字の先頭と末尾に並べるインラインの子。`Part.textParts`の部品だけが持つ（docs/text-container.mdの「インラインの子」）。
        public var leadingInline: [Child]
        public var trailingInline: [Child]
        /// コンテナと空白の、親のプリセットのレイアウトの同じものを指すID（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。プリセットに保存し、ファイルには書かない。部品ではnil。
        public var key: String?

        public init(_ node: Node, length: Length = .fill, padding: Padding = .zero, priority: Int = 0, excludedFromAlignment: Bool = false, rowSpan: Int = 1, columnSpan: Int = 1, visibility: Visibility = .always, isHidden: Bool = false, isSingleLine: Bool = false, lineLimit: LineLimit = .none, inlineGap: Spacing = .none, leadingInline: [Child] = [], trailingInline: [Child] = [], key: String? = nil) {
            self.node = node
            self.length = length
            self.padding = padding
            self.priority = priority
            self.excludedFromAlignment = excludedFromAlignment
            self.rowSpan = rowSpan
            self.columnSpan = columnSpan
            self.visibility = visibility
            self.isHidden = isHidden
            self.isSingleLine = isSingleLine
            self.lineLimit = lineLimit
            self.inlineGap = inlineGap
            self.leadingInline = leadingInline
            self.trailingInline = trailingInline
            self.key = key
        }

        /// 中の部品。インラインの子も含め、並びの順。
        public var parts: [Part] {
            leadingInline.flatMap(\.parts) + node.parts + trailingInline.flatMap(\.parts)
        }

        /// インラインの子。先頭、末尾の順。
        public var inlineChildren: [Child] {
            leadingInline + trailingInline
        }

        public static func part(_ part: Part, length: Length = .fill, padding: Padding = .zero, priority: Int = 0, excludedFromAlignment: Bool = false, visibility: Visibility = .always, isSingleLine: Bool = false, lineLimit: LineLimit = .none, inlineGap: Spacing = .none, leadingInline: [Child] = []) -> Child {
            Child(.part(part), length: length, padding: padding, priority: priority, excludedFromAlignment: excludedFromAlignment, visibility: visibility, isSingleLine: isSingleLine, lineLimit: lineLimit, inlineGap: inlineGap, leadingInline: leadingInline)
        }

        public static func stack(_ axis: Axis, alignment: Alignment = .start, justification: Justification = .start, gap: Spacing = .none, overflow: Overflow = .standard, length: Length = .fill, priority: Int = 0, _ children: [Child]) -> Child {
            Child(.stack(Stack(axis: axis, alignment: alignment, justification: justification, gap: gap, overflow: overflow, children: children)), length: length, priority: priority)
        }

        public static var spacer: Child { Child(.spacer) }
    }

    /// 読み込んだレイアウトの名前。組み込みのレイアウトでは空。
    public var name: String
    public var root: Node
    /// ルートのコンテナの`Child.key`。
    public var rootKey: String?

    public init(name: String = "", root: Node, rootKey: String? = nil) {
        self.name = name
        self.root = root
        self.rootKey = rootKey
    }

    /// コンテナと空白のIDを外したレイアウト。IDは親のプリセットの同じものを指すだけで、描き方を変えないので、描くときと比べるときはこれを使う。
    public var withoutKeys: PartLayout {
        func strip(_ child: Child) -> Child {
            var child = child
            child.key = nil
            child.node = strip(child.node)
            child.leadingInline = child.leadingInline.map(strip)
            child.trailingInline = child.trailingInline.map(strip)
            return child
        }
        func strip(_ node: Node) -> Node {
            node.isBox ? node.replacingChildren(node.children.map(strip)) : node
        }
        return PartLayout(name: name, root: strip(root))
    }

    /// 置いた部品。レイアウトの中の順。
    public var parts: [Part] {
        root.parts
    }



    /// エンジン（`StackLayout`）で並べる形。段のすき間は`spacing`で長さにする。
    public func stackNode(spacing: (SpacingScale.Level) -> CGFloat) -> StackLayoutNode<Part> {
        Self.stackNode(root, spacing: spacing)
    }

    private static func stackNode(_ node: Node, spacing: (SpacingScale.Level) -> CGFloat) -> StackLayoutNode<Part> {
        func length(_ spacingValue: Spacing) -> CGFloat {
            switch spacingValue {
            case .none: 0
            case .level(let level): spacing(level)
            case .length(let value): CGFloat(value)
            }
        }
        func child(_ child: Child, gap: CGFloat) -> StackLayoutChild<Part> {
            let padding = StackLayoutInsets(top: CGFloat(child.padding.top), leading: CGFloat(child.padding.leading), bottom: CGFloat(child.padding.bottom), trailing: CGFloat(child.padding.trailing))
            return StackLayoutChild(
                stackNode(child.node, spacing: spacing), length: child.length.engine(), spacingBefore: gap, padding: padding,
                priority: child.priority, excludedFromAlignment: child.excludedFromAlignment, rowSpan: child.rowSpan, columnSpan: child.columnSpan
            )
        }
        switch node {
        case .part(let part):
            return .part(part)
        case .spacer:
            return .spacer
        case .stack(let stack):
            let axis: StackLayoutStack<Part>.Axis = switch stack.axis {
            case .horizontal: .horizontal
            case .vertical: .vertical
            }
            let justification: StackLayoutStack<Part>.Justification = switch stack.justification {
            case .start: .start
            case .center: .center
            case .end: .end
            }
            let gap = length(stack.gap)
            var engine = StackLayoutStack(axis: axis, alignment: stack.alignment.engine(), justification: justification, overflow: stack.overflow.engine(), children: stack.children.map { child($0, gap: gap) })
            engine.guideTag = stack.guideTag
            return .stack(engine)
        case .grid(let grid):
            var engine = StackLayoutGrid(
                columns: grid.columns.map { $0.engine() }, columnSpacing: length(grid.columnGap), rowSpacing: length(grid.rowGap),
                alignment: grid.alignment.engine(), overflow: grid.overflow.engine(), children: grid.children.map { child($0, gap: 0) }
            )
            engine.guideTag = grid.guideTag
            return .grid(engine)
        }
    }
}

extension PartLayout where Part == PostLayoutPart {
    /// アバターの下を空けているか。すべての部品を含むいちばん内側のコンテナで、アバターを含む子にほかの部品がなく、その下に何も置いていなければ、アバターの下は空いている。
    /// 横並びでは、アバターを含む子にほかの部品がなければ空いている。グリッドでは、アバターのマスより下の行で、アバターと同じ列にほかの部品がなければ空いている。
    /// アバターをコンテナで包んでも同じに見る。返信をつなぐ線は、アバターの下を通るので、このときだけ引く（docs/post-layout.mdの「区切り線と返信をつなぐ線」）。
    public var leavesSpaceBelowAvatar: Bool {
        avatarPlacement != nil
    }

    /// アバターを、文字の列より左に置いているか。アバターの下を空け、投稿のコンテキストのほかの部品を含む最初の子より左にアバターがあるとき。
    /// コンテキストは出ない投稿が多いので、アバターより左にあっても見ない。区切り線を文字の列の左端から引くのに使う（docs/post-layout.mdの「区切り線と返信をつなぐ線」）。
    public var placesAvatarBeforeText: Bool {
        avatarPlacement ?? false
    }

    /// アバターの下を空けていればアバターを文字より左に置いているか、空けていなければnil。
    private var avatarPlacement: Bool? {
        guard parts.contains(.avatar), let box = Self.innermostBox(containing: Set(parts), in: root) else { return nil }
        let children = box.children
        guard let avatar = children.firstIndex(where: { $0.parts.contains(.avatar) }), children[avatar].parts == [.avatar] else { return nil }
        let text = children.firstIndex { child in child.parts.contains { $0 != .avatar && !PostLayoutPart.contextParts.contains($0) } }
        switch box {
        case .stack(let stack):
            guard stack.axis == .horizontal else { return nil }
            return text.map { avatar < $0 } ?? true
        case .grid(let grid):
            let cells = grid.cells
            let below = children.indices.contains { index in
                index != avatar && !children[index].parts.isEmpty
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
            guard let first = grid.children.firstIndex(where: { $0.parts.contains(a) }),
                  let second = grid.children.firstIndex(where: { $0.parts.contains(b) }) else { return false }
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
        ensuring(.filterWarning, before: [.spoiler, .body, .poll, .media, .linkCard, .quote])
    }

    /// 一番下にアクションバーを足したレイアウト。アクションバーを置いていないレイアウトで、操作でアクションバーを開いたときに使う（docs/post-action-bar.mdの「引き出し」）。
    public func appendingActionBar() -> PostLayout {
        guard !parts.contains(.actionBar) else { return self }
        return PostLayout(name: name, root: .stack(Stack(axis: .vertical, gap: .level(.s3), children: [Child(root, length: .fit), .part(.actionBar, length: .fit)])))
    }

}

extension PartLayout.Node {
    /// 子を持つコンテナか。
    public var isBox: Bool {
        switch self {
        case .stack, .grid: true
        case .part, .spacer: false
        }
    }

    /// コンテナの子。部品と空白では空。
    public var children: [PartLayout<Part>.Child] {
        switch self {
        case .stack(let stack): stack.children
        case .grid(let grid): grid.children
        case .part, .spacer: []
        }
    }

    /// 子を入れ替えたコンテナ。部品と空白はそのまま返す。
    public func replacingChildren(_ children: [PartLayout<Part>.Child]) -> PartLayout<Part>.Node {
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
    public var parts: [Part] {
        switch self {
        case .part(let part): [part]
        case .spacer: []
        case .stack, .grid: children.flatMap(\.parts)
        }
    }
}

extension LayoutLength {
    func engine<Part>() -> StackLayoutChild<Part>.Length {
        switch self {
        case .fit: .fit
        case .fill: .fill
        case .fixed(let value): .fixed(CGFloat(value))
        }
    }
}

extension LayoutAlignment {
    func engine<Part>() -> StackLayoutStack<Part>.Alignment {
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

extension LayoutOverflow {
    func engine<Part>() -> StackLayoutStack<Part>.Overflow {
        switch self {
        case .clip: .clip
        case .fade(let width): .fade(CGFloat(width))
        case .visible: .visible
        }
    }
}

extension PartLayout where Part == PostLayoutPart {
    /// 組み込みのプリセット「標準」のレイアウト。決まりはdocs/post-layout.mdの「プリセットとの関係」にある。
    public static var standard: PostLayout { PostLayoutShape.standard }
    /// 組み込みのプリセット「コンパクト」のレイアウト。標準からアクションバーを外す。
    public static var compact: PostLayout { PostLayoutShape.compact }

    /// 標準のレイアウトを、アバターの下を空けない並べ方（docs/post-header-layout.md）や、名前とハンドルを2段に分ける並べ方にしたもの。
    /// 組み込みのプリセットには置かず、ファイルで作る並べ方の見本にする。
    public static func standard(wrapsBelowAvatar: Bool, stacksNames: Bool) -> PostLayout {
        PostLayoutShape.layout(wrapsBelowAvatar: wrapsBelowAvatar, stacksNames: stacksNames, placesActionBar: true)
    }

    /// アクションバーを開くと見え方が変わるか。アクションバーを置いていないか、「アクションバーを開いたとき」の子があるとき（docs/post-action-bar.mdの「引き出し」）。
    /// 「表示」がオフの子は、置いていないものとして見る（`removingHiddenChildren`）。
    public var opensActionBar: Bool {
        let shown = removingHiddenChildren
        return !shown.parts.contains(.actionBar) || Self.contains(shown.root) { $0.visibility == .actionBarOpened }
    }
}

extension PartLayout {
    /// `part`を置いていなければ、`covered`のうち最初に置いた部品の前に差し込んだレイアウト。`covered`をどれも置いていなければ、一番下に足す。
    /// フィルターの警告は使う人が自分で決めたものなので、置いていなくても出す（docs/post-layout.mdの「部品を置かないとき」）。
    public func ensuring(_ part: Part, before covered: [Part]) -> PartLayout {
        guard !parts.contains(part) else { return self }
        guard let first = parts.first(where: covered.contains) else {
            return PartLayout(name: name, root: .stack(Stack(axis: .vertical, gap: .level(.s3), children: [Child(root, length: .fit), .part(part, length: .fit)])))
        }
        return PartLayout(name: name, root: Self.inserting(part, before: first, in: root))
    }

    /// `target`を含むコンテナの中で、`target`の子の前に`part`を差し込む。`target`だけのレイアウトと、`target`がグリッドの直接の子のときは、2つを段3の縦並びに入れる。
    /// グリッドに子を足すと、後ろの子の詰まるマスがずれるため。
    private static func inserting(_ part: Part, before target: Part, in node: Node) -> Node {
        let pair = Node.stack(Stack(axis: .vertical, gap: .level(.s3), children: [.part(part, length: .fit), .part(target, length: .fit)]))
        guard node.isBox else { return node == .part(target) ? pair : node }
        var children = node.children
        guard let index = children.firstIndex(where: { $0.parts.contains(target) }) else { return node }
        // 文字のコンテナのインラインの子は、文字のコンテナの子の前に差し込む。
        if children[index].node == .part(target) || !children[index].node.parts.contains(target) {
            if case .stack(let stack) = node {
                // 縦並びの子は中身の高さにする。余りを使うと、伸ばされた並びの余りを受け取ってしまう。
                children.insert(.part(part, length: stack.axis == .vertical ? .fit : .fill), at: index)
            } else {
                // グリッドの子は、元の子をインラインの子や行数の指定ごと縦並びに入れ、マスの取り方と大きさは外側の縦並びに移す。
                let original = children[index]
                var inner = original
                inner.length = .fit
                inner.padding = .zero
                inner.rowSpan = 1
                inner.columnSpan = 1
                var wrapper = Child(.stack(Stack(axis: .vertical, gap: .level(.s3), children: [.part(part, length: .fit), inner])))
                wrapper.length = original.length
                wrapper.padding = original.padding
                wrapper.rowSpan = original.rowSpan
                wrapper.columnSpan = original.columnSpan
                children[index] = wrapper
            }
        } else {
            children[index].node = inserting(part, before: target, in: children[index].node)
        }
        return node.replacingChildren(children)
    }
    /// `parts`を外したレイアウト。中身のなくなったコンテナも外す。グリッドの直接の子が外れたら、その場所に空白を残す。後ろの子の詰まるマスをずらさないため。
    /// どの部品も外れたら、そのまま返す。
    public func removing(_ parts: Set<Part>) -> PartLayout {
        Self.removing(from: root) { child in
            if case .part(let part) = child.node { parts.contains(part) } else { false }
        }.map { PartLayout(name: name, root: $0) } ?? self
    }

    /// コンテナに、ルートからの子の番号の並びを`guideTag`として付けたレイアウト。見本でガイド線を描くときに、子を外す前に付ける。
    /// 子を外したあとも、残ったコンテナは外す前の番号の並びを持つので、編集画面の木の項目（`PostLayoutTree.path(of:)`）と対応がとれる。
    public func taggingGuides() -> PartLayout {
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
        return PartLayout(name: name, root: tagged(root, path: []))
    }

    /// 「表示」がオフの子を外したレイアウト。オフの子はどの投稿の状態でも出ないので、アクションバーを置いているかのように、出るかもしれない部品を見るときに使う。
    public var removingHiddenChildren: PartLayout {
        showing(spoilerOpened: true, actionBarOpened: true)
    }

    /// 「表示」がオフの子と、投稿の状態で「表示する条件」を満たさない子を外したレイアウト。外し方は`removing(_:)`と同じ。決まりはdocs/post-layout.mdの「表示」にある。
    /// - Parameter spoilerOpened: 注意書きを開いている。注意書きのない投稿ではtrue。
    public func showing(spoilerOpened: Bool, actionBarOpened: Bool) -> PartLayout {
        guard Self.contains(root, where: { $0.visibility != .always || $0.isHidden }) else { return self }
        let root = Self.removing(from: root) { child in
            guard !child.isHidden else { return true }
            return switch child.visibility {
            case .always: false
            case .spoilerOpened: !spoilerOpened
            case .actionBarOpened: !actionBarOpened
            }
        }
        return PartLayout(name: name, root: root ?? .stack(Stack(axis: .vertical, children: [])))
    }

    /// 「折り返さない」を付けた子の部品。
    public var singleLineParts: Set<Part> {
        func collect(_ node: Node) -> [Part] {
            node.children.flatMap { child -> [Part] in
                if child.isSingleLine, case .part(let part) = child.node, Part.textParts.contains(part) { return [part] }
                return collect(child.node)
            }
        }
        return Set(collect(root))
    }

    /// `part`を置いた子。インラインの子も探す。置いていなければnil。
    public func child(of part: Part) -> Child? {
        func find(in children: [Child]) -> Child? {
            for child in children {
                if child.node == .part(part) { return child }
                if let found = find(in: child.inlineChildren) ?? find(in: child.node.children) { return found }
            }
            return nil
        }
        return find(in: [Child(root)])
    }

    /// `part`を、文字のコンテナ`container`の先頭のインラインの子として置いているか。
    public func placesInline(_ part: Part, atStartOf container: Part) -> Bool {
        child(of: container)?.leadingInline.contains { $0.node == .part(part) } ?? false
    }

    /// `part`を、ほかの文字のコンテナのインラインの子として置いているか。
    public func placesInline(_ part: Part) -> Bool {
        Self.contains(root) { child in child.inlineChildren.contains { $0.node == .part(part) } }
    }

    /// `part`が文字のコンテナとして持つ最大文字数の決まり（`maximumCharacters`、`characterEnding`、`fadeWidth`）。最大文字数は、インラインの子として置いた部品にも効く（docs/text-container.mdの「インラインの子」）。
    /// 置いていない部品は切らない。
    public func characterLimit(of part: Part) -> LineLimit {
        guard Part.textParts.contains(part), let child = child(of: part) else { return .none }
        return child.lineLimit
    }

    /// `part`が文字のコンテナとして持つ、切る行数。置いていない部品と、インラインの子として置いた部品は、外側の文字のコンテナの決まりに従うので切らない（docs/text-container.mdの「インラインの子」）。
    public func lineLimit(of part: Part) -> LineLimit {
        guard Part.textParts.contains(part), !placesInline(part), let child = child(of: part) else { return .none }
        return child.lineLimit
    }

    static func contains(_ node: Node, where predicate: (Child) -> Bool) -> Bool {
        node.children.contains { contains($0, where: predicate) }
    }

    private static func contains(_ child: Child, where predicate: (Child) -> Bool) -> Bool {
        predicate(child) || child.inlineChildren.contains { contains($0, where: predicate) } || contains(child.node, where: predicate)
    }

    /// `removes`を満たすインラインの子を、入れ子の奥まで外した子。
    private static func pruningInline(_ child: Child, where removes: (Child) -> Bool) -> Child {
        var child = child
        child.leadingInline = child.leadingInline.filter { !removes($0) }.map { pruningInline($0, where: removes) }
        child.trailingInline = child.trailingInline.filter { !removes($0) }.map { pruningInline($0, where: removes) }
        return child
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
                    var child = pruningInline(child, where: removes)
                    child.node = removed
                    return child
                }
                guard keepsPlace else { return nil }
                // 空白は何も出さないので、出す条件を持たせない。残すと、条件の子を探すとき（`opensActionBar`）に、外した子の条件まで数える。
                var spacer = child
                spacer.node = .spacer
                spacer.leadingInline = []
                spacer.trailingInline = []
                spacer.visibility = .always
                spacer.isHidden = false
                return spacer
            }
            return children.contains(where: { !$0.parts.isEmpty }) ? node.replacingChildren(children) : nil
        }
    }
}

/// 組み込みのレイアウトと、アバターの下を空けない並べ方、名前とハンドルを2段に分ける並べ方を、レイアウトとして書く。
enum PostLayoutShape {
    static let standard = layout(wrapsBelowAvatar: false, stacksNames: false, placesActionBar: true)
    static let compact = layout(wrapsBelowAvatar: false, stacksNames: false, placesActionBar: false)

    /// - Parameters:
    ///   - wrapsBelowAvatar: アバターの下を空けない（docs/post-header-layout.md）。
    ///   - stacksNames: 名前とハンドルを2段に分ける。
    static func layout(wrapsBelowAvatar: Bool, stacksNames: Bool, placesActionBar: Bool) -> PostLayout {
        // 名前を2段に分けるときも、ハンドルは別の縦並びに入れず、まとまりに直接並べる。縦並びに入れると、まとまりが縦並びを含んで段3になるため。
        let names: [PostLayout.Child] = stacksNames ? [nameTimeRow, .part(.handle, isSingleLine: true)] : [nameRow]
        let body = PostLayout.Child.part(.body, visibility: .spoilerOpened, lineLimit: .standardBody, inlineGap: .level(.s1), leadingInline: [.part(.translationMark)])
        let text: [PostLayout.Child] = [.part(.filterWarning), .part(.spoiler), body]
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

    /// 投稿のコンテキスト。アイコンは左端の基準から外し、文字の列の左へはみ出させる。外したアイコンはコンテナの枠の中として扱うので、コンテナのぼかしは右へはみ出した文字にだけかかる。
    private static let contextRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [
        .part(.contextSymbol, length: .fit, excludedFromAlignment: true),
        .part(.contextAvatar, length: .fit),
        .part(.contextText, length: .fit, isSingleLine: true),
    ])

    /// 公開範囲のアイコン、“*”、時刻。今の行と同じく、長い名前より先に幅を取る。
    private static let timeParts = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), length: .fit, priority: 1, [
        .part(.visibility, length: .fit),
        .part(.edited, length: .fit, isSingleLine: true),
        .part(.time, length: .fit, isSingleLine: true),
    ])

    /// 名前、ハンドル、時刻を1段に並べる。名前とハンドルが余りを使い、どちらも置かなくても右に寄せるので、時刻は右端に寄る。
    private static let nameRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, justification: .end, gap: .level(.s2), [
        .stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [
            .part(.name, length: .fit, isSingleLine: true),
            .part(.handle, length: .fill, isSingleLine: true),
        ]),
        timeParts,
    ])

    /// 名前を2段に分けるときの1段目。名前と時刻を置く。名前はコンテナに入れ、入りきらなければそのコンテナの枠でぼかす。横並びの中の子の幅からはみ出しても、時刻に重なるだけでぼかさないため。
    private static let nameTimeRow = PostLayout.Child.stack(.horizontal, alignment: .firstBaseline, justification: .end, gap: .level(.s2), [
        .stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), overflow: textFade, [.part(.name, length: .fit, isSingleLine: true)]),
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
    /// 切る行数の上限。
    public static let maximumLines = 200
    /// 最大文字数の上限。
    public static let maximumCharacters = 1000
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
        /// ルートが、置ける部品でもコンテナでもない。
        case noParts
        /// ほかの種類のレイアウトのファイル。投稿のレイアウトならnil。
        case otherKind(String?)
    }

    public static func read(_ data: Data) -> Result<PostLayout, ReadError> {
        read(data, as: PostLayoutPart.self)
    }

    /// `Part`の部品のレイアウトとして読む。
    public static func read<Part: LayoutPart>(_ data: Data, as _: Part.Type) -> Result<PartLayout<Part>, ReadError> {
        guard data.count <= maximumBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failure(.malformed) }
        guard let version = object["version"] as? Int else { return .failure(.malformed) }
        guard version == Self.version else { return .failure(.unsupportedVersion(version)) }
        let kind = object["kind"] as? String
        guard kind == Part.fileKind else { return .failure(.otherKind(kind)) }
        guard let root = object["root"] as? [String: Any] else { return .failure(.malformed) }
        var reader = Reader<Part>()
        do {
            guard let node = try reader.node(root, depth: 0) else { return .failure(.noParts) }
            let name = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .success(PartLayout(name: name, root: node, rootKey: node.isBox ? reader.key(root["key"]) : nil))
        } catch let error as ReadError {
            return .failure(error)
        } catch {
            return .failure(.malformed)
        }
    }

    public static func write<Part>(_ layout: PartLayout<Part>) -> Data {
        write(layout, extra: [:])
    }

    /// `extra`をファイルの一番外側に足して書く。プリセットに保存するとき、変えた値を一緒に書くため（`LayoutStoredValue`）。
    static func write<Part>(_ layout: PartLayout<Part>, extra: [String: Any]) -> Data {
        var root = json(layout.root)
        if let key = layout.rootKey {
            root["key"] = key
        }
        var object: [String: Any] = extra.merging(["version": version, "root": root]) { _, new in new }
        if let kind = Part.fileKind {
            object["kind"] = kind
        }
        if !layout.name.isEmpty {
            object["name"] = layout.name
        }
        // 書く値はどれもJSONにできる型なので、失敗しない。
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func json<Part>(_ node: PartLayout<Part>.Node) -> [String: Any] {
        switch node {
        case .part(let part):
            return ["part": part.rawValue]
        case .stack(let stack):
            var object: [String: Any] = [
                "axis": stack.axis.rawValue,
                "alignment": stack.alignment.rawValue,
                "children": stack.children.map { json($0) },
            ]
            if stack.justification != .start {
                object["justify"] = stack.justification.rawValue
            }
            object["gap"] = json(stack.gap)
            object["overflow"] = json(stack.overflow)
            return ["stack": object]
        case .grid(let grid):
            var object: [String: Any] = [
                "columns": grid.columns.map { json($0) },
                "alignment": grid.alignment.rawValue,
                "children": grid.children.map { json($0) },
            ]
            object["columnGap"] = json(grid.columnGap)
            object["rowGap"] = json(grid.rowGap)
            object["overflow"] = json(grid.overflow)
            return ["grid": object]
        case .spacer:
            return ["spacer": true]
        }
    }

    private static func json(_ spacing: LayoutSpacing) -> Any? {
        switch spacing {
        case .none: nil
        case .level(let level): ["level": level.rawValue]
        case .length(let value): ["length": value]
        }
    }

    private static func json(_ overflow: LayoutOverflow) -> Any? {
        switch overflow {
        case .standard: nil
        case .clip: "clip"
        case .visible: "visible"
        case .fade(let width): ["fade": width]
        }
    }

    private static func json(_ length: LayoutLength) -> Any {
        switch length {
        case .fill: "fill"
        case .fit: "fit"
        case .fixed(let value): ["fixed": value]
        }
    }

    private static func json<Part>(_ child: PartLayout<Part>.Child) -> [String: Any] {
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
        if child.isHidden {
            object["hidden"] = true
        }
        if child.isSingleLine {
            object["singleLine"] = true
        }
        if child.lineLimit != .none {
            let limit = child.lineLimit
            var lineLimit: [String: Any] = ["threshold": limit.threshold, "truncated": limit.truncatedLines, "ending": limit.ending.rawValue]
            if limit.maximumCharacters != LayoutLineLimit.none.maximumCharacters {
                lineLimit["maximumCharacters"] = limit.maximumCharacters
            }
            if limit.characterEnding != LayoutLineLimit.none.characterEnding {
                lineLimit["characterEnding"] = limit.characterEnding.rawValue
            }
            if limit.fadeWidth != LayoutLineLimit.none.fadeWidth {
                lineLimit["fadeWidth"] = limit.fadeWidth
            }
            object["lineLimit"] = lineLimit
        }
        object["inlineGap"] = json(child.inlineGap)
        if !child.leadingInline.isEmpty {
            object["leading"] = child.leadingInline.map { json($0) }
        }
        if !child.trailingInline.isEmpty {
            object["trailing"] = child.trailingInline.map { json($0) }
        }
        if let key = child.key {
            object["key"] = key
        }
        return object
    }

    /// 読むあいだの、数えた部品とコンテナの数と、置いた部品。
    private struct Reader<Part: LayoutPart> {
        var nodes = 0
        var seen: Set<Part> = []
        var seenKeys: Set<String> = []

        /// コンテナと空白のID。読めない値と、前に読んだIDは読み飛ばす。IDは親の同じものを指すだけなので、読めなくても並べ方は変わらない。
        mutating func key(_ value: Any?) -> String? {
            guard let key = value as? String, !key.isEmpty, key.count <= 64, seenKeys.insert(key).inserted else { return nil }
            return key
        }

        /// 出せる部品のない節はnil。知らない部品と、前に置いた部品は読み飛ばす。
        /// - Parameter inGrid: グリッドの直接の子か。空白はグリッドの中でだけ読み、グリッドの中で読めない部品は空白にする。後ろの子の詰まるマスをずらさないため。
        mutating func node(_ object: [String: Any], depth: Int, inGrid: Bool = false) throws -> PartLayout<Part>.Node? {
            nodes += 1
            guard nodes <= PostLayoutFile.maximumNodes else { throw ReadError.tooManyNodes }
            if let name = object["part"] as? String {
                guard let part = Part(rawValue: name), seen.insert(part).inserted else { return inGrid ? .spacer : nil }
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
            guard let axis = (stack["axis"] as? String).flatMap(PartLayout<Part>.Axis.init(rawValue:)),
                  let children = stack["children"] as? [[String: Any]] else { throw ReadError.malformed }
            let alignment = try (stack["alignment"] as? String).map { name in
                guard let alignment = PartLayout<Part>.Alignment(rawValue: name) else { throw ReadError.malformed }
                return alignment
            } ?? .start
            let justification = try (stack["justify"] as? String).map { name in
                guard let justification = PartLayout<Part>.Justification(rawValue: name) else { throw ReadError.malformed }
                return justification
            } ?? .start
            let gap = try spacing(stack["gap"])
            let overflow = try overflow(stack["overflow"])
            // 部品のないコンテナも、そのまま読む。何も置いていないレイアウトは、中身のない縦並びをルートにして保存するため。
            let read = try children.compactMap { try child($0, depth: depth + 1) }
            return .stack(PartLayout<Part>.Stack(axis: axis, alignment: alignment, justification: justification, gap: gap, overflow: overflow, children: read))
        }

        private mutating func grid(_ grid: [String: Any], depth: Int) throws -> PartLayout<Part>.Node? {
            guard depth < PostLayoutFile.maximumDepth else { throw ReadError.tooDeep }
            guard let columnValues = grid["columns"] as? [Any], (1...PostLayoutFile.maximumColumns).contains(columnValues.count),
                  let children = grid["children"] as? [[String: Any]] else { throw ReadError.malformed }
            let columns = try columnValues.map(length)
            let alignment = try (grid["alignment"] as? String).map { name in
                guard let alignment = PartLayout<Part>.Alignment(rawValue: name) else { throw ReadError.malformed }
                return alignment
            } ?? .start
            let read = try children.compactMap { try child($0, depth: depth + 1, inGrid: true) }
            return .grid(PartLayout<Part>.Grid(
                columns: columns, columnGap: try spacing(grid["columnGap"]), rowGap: try spacing(grid["rowGap"]),
                alignment: alignment, overflow: try overflow(grid["overflow"]), children: read
            ))
        }

        /// グリッドの直接の子は、読めなかったコンテナも空白にする。後ろの子の詰まるマスをずらさないため。
        private mutating func child(_ object: [String: Any], depth: Int, inGrid: Bool = false) throws -> PartLayout<Part>.Child? {
            guard let node = try node(object, depth: depth, inGrid: inGrid) ?? (inGrid ? .spacer : nil) else { return nil }
            // インラインの子は、文字のコンテナだけが持つ。ほかの子に書いてあれば読み飛ばす。
            let isText = if case .part(let part) = node { Part.textParts.contains(part) } else { false }
            let leading = isText ? try inline(object["leading"], depth: depth) : []
            let trailing = isText ? try inline(object["trailing"], depth: depth) : []
            return PartLayout<Part>.Child(
                node,
                length: try length(object["length"]),
                padding: try padding(object["padding"]),
                priority: try priority(object["priority"]),
                excludedFromAlignment: object["excludedFromAlignment"] as? Bool ?? false,
                rowSpan: try span(object["rowSpan"]),
                columnSpan: try span(object["columnSpan"]),
                visibility: try visibility(object["visibility"]),
                isHidden: object["hidden"] as? Bool ?? false,
                isSingleLine: object["singleLine"] as? Bool ?? false,
                lineLimit: try lineLimit(object["lineLimit"]),
                inlineGap: try spacing(object["inlineGap"]),
                leadingInline: leading,
                trailingInline: trailing,
                key: Self.hasKey(node) ? key(object["key"]) : nil
            )
        }

        /// インラインの子の並び。文字のコンテナとアイコンの部品だけを読み、ほかの部品とコンテナは読み飛ばす（docs/text-container.mdの「インラインの子」）。
        /// インラインの子の並びは、コンテナと同じく入れ子の深さを1段使う。`depth`は、インラインの子を持つ文字のコンテナの深さ。編集画面の木の深さの数え方（`PartLayoutTree.validated`）と揃える。
        private mutating func inline(_ value: Any?, depth: Int) throws -> [PartLayout<Part>.Child] {
            guard let value else { return [] }
            guard let objects = value as? [[String: Any]] else { throw ReadError.malformed }
            guard depth < PostLayoutFile.maximumDepth else { throw ReadError.tooDeep }
            return try objects.compactMap { object in
                guard let name = object["part"] as? String, let part = Part(rawValue: name),
                      Part.textParts.contains(part) || Part.inlineSymbolParts.contains(part) else {
                    nodes += 1
                    guard nodes <= PostLayoutFile.maximumNodes else { throw ReadError.tooManyNodes }
                    return nil
                }
                return try child(object, depth: depth + 1)
            }
        }

        /// IDを持つのは、コンテナと空白だけ。
        private static func hasKey(_ node: PartLayout<Part>.Node) -> Bool {
            switch node {
            case .stack, .grid, .spacer: true
            case .part: false
            }
        }

        private func lineLimit(_ value: Any?) throws -> LayoutLineLimit {
            guard let value else { return .none }
            guard let object = value as? [String: Any],
                  let threshold = object["threshold"] as? Int, let truncated = object["truncated"] as? Int,
                  let ending = (object["ending"] as? String).flatMap(LayoutTextEnding.init(rawValue:)),
                  (0...PostLayoutFile.maximumLines).contains(threshold), (0...PostLayoutFile.maximumLines).contains(truncated) else { throw ReadError.malformed }
            let none = LayoutLineLimit.none
            let characters = object["maximumCharacters"] as? Int ?? none.maximumCharacters
            let characterEnding = try (object["characterEnding"] as? String).map { name in
                guard let ending = LayoutTextEnding(rawValue: name), LayoutLineLimit.characterEndings.contains(ending) else { throw ReadError.malformed }
                return ending
            } ?? none.characterEnding
            let fadeWidth = try Self.number(object["fadeWidth"]) ?? none.fadeWidth
            guard (0...PostLayoutFile.maximumCharacters).contains(characters) else { throw ReadError.malformed }
            return LayoutLineLimit(threshold: threshold, truncatedLines: truncated, ending: ending, maximumCharacters: characters, characterEnding: characterEnding, fadeWidth: fadeWidth)
        }

        private func visibility(_ value: Any?) throws -> PartLayout<Part>.Visibility {
            guard let value else { return .always }
            guard let name = value as? String, let visibility = PartLayout<Part>.Visibility(rawValue: name) else { throw ReadError.malformed }
            return visibility
        }

        private func span(_ value: Any?) throws -> Int {
            guard let value else { return 1 }
            guard let span = value as? Int, (1...PostLayoutFile.maximumColumns).contains(span) else { throw ReadError.malformed }
            return span
        }

        private func length(_ value: Any?) throws -> PartLayout<Part>.Length {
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

        private func spacing(_ value: Any?) throws -> PartLayout<Part>.Spacing {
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
        private func overflow(_ value: Any?) throws -> PartLayout<Part>.Overflow {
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
        private func padding(_ value: Any?) throws -> PartLayout<Part>.Padding {
            guard let value else { return .zero }
            guard let object = value as? [String: Any] else { throw ReadError.malformed }
            func side(_ key: String) throws -> Double {
                guard let raw = object[key] else { return 0 }
                guard let length = try Self.number(raw) else { throw ReadError.malformed }
                return length
            }
            return PartLayout<Part>.Padding(top: try side("top"), leading: try side("leading"), bottom: try side("bottom"), trailing: try side("trailing"))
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
