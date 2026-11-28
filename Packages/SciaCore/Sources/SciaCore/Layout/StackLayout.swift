public import CoreGraphics

/// 部品を横並び、縦並び、グリッドの箱に入れ子にして、測って置く。
/// 部品の大きさは置く側が測って渡し、エンジンは置く位置だけを決める。UIKitに依存させず、`swift test`で確かめるため。
public indirect enum StackLayoutNode<Part: Hashable & Sendable>: Sendable {
    case part(Part)
    case stack(StackLayoutStack<Part>)
    case grid(StackLayoutGrid<Part>)
    /// グリッドのマスを空けておく。何も描かず、大きさを持たない。
    case spacer

    /// 何も描かない箱か。箱は、交わる向きで並びいっぱいに伸ばす。
    var isBox: Bool {
        switch self {
        case .stack, .grid: true
        case .part, .spacer: false
        }
    }

    /// 子が割り当てた幅からはみ出したときの、箱の扱い。部品と空白ではnil。
    var overflow: StackLayoutStack<Part>.Overflow? {
        switch self {
        case .stack(let stack): stack.overflow
        case .grid(let grid): grid.overflow
        case .part, .spacer: nil
        }
    }
}

extension StackLayoutNode {
    /// `part`を置いているか。
    public func contains(_ part: Part) -> Bool {
        switch self {
        case .part(let placed): placed == part
        case .stack(let stack): stack.children.contains { $0.node.contains(part) }
        case .grid(let grid): grid.children.contains { $0.node.contains(part) }
        case .spacer: false
        }
    }

    /// `part`と`other`を両方含むいちばん内側の箱で、`part`を含む子を`other`を含む子より左に置いているか。
    /// 横並びでは並びの順で、グリッドでは子の列で比べる。どちらかを置いていないか、その箱が縦並びならfalse。
    public func places(_ part: Part, before other: Part) -> Bool {
        guard contains(part), contains(other) else { return false }
        switch self {
        case .part, .spacer:
            return false
        case .stack(let stack):
            if let inner = stack.children.first(where: { $0.node.contains(part) && $0.node.contains(other) }) {
                return inner.node.places(part, before: other)
            }
            guard stack.axis == .horizontal,
                  let index = stack.children.firstIndex(where: { $0.node.contains(part) }),
                  let otherIndex = stack.children.firstIndex(where: { $0.node.contains(other) }) else { return false }
            return index < otherIndex
        case .grid(let grid):
            if let inner = grid.children.first(where: { $0.node.contains(part) && $0.node.contains(other) }) {
                return inner.node.places(part, before: other)
            }
            let cells = grid.placement()
            guard let index = grid.children.firstIndex(where: { $0.node.contains(part) }),
                  let otherIndex = grid.children.firstIndex(where: { $0.node.contains(other) }) else { return false }
            return cells[index].column + cells[index].columnSpan <= cells[otherIndex].column
        }
    }
}

public struct StackLayoutStack<Part: Hashable & Sendable>: Sendable {
    public enum Axis: Sendable {
        case horizontal
        case vertical
    }

    /// 子が、割り当てた幅からはみ出したときの扱い。
    public enum Overflow: Sendable, Equatable {
        /// 端で切る。
        case clip
        /// 端の内側の、この幅で透明にしていく。
        case fade(CGFloat)
        /// そのまま描き、後ろの子に重ねる。
        case visible
    }

    /// 並びと交わる向きの揃え方。
    public enum Alignment: Sendable {
        /// 縦並びでは左端、横並びでは見た目の上端（字面の上端）。
        case start
        case center
        /// 縦並びでは右端、横並びでは見た目の下端。
        case end
        /// 横並びで、最初のベースライン。ベースラインのない部品は見た目の上端で揃える。
        case firstBaseline
    }

    /// 横並びで、子の幅の合計が並びの幅より狭いときに、子を寄せる側。余りを使う子が出ていれば、余りはその子が使うので効かない。
    public enum Justification: Sendable {
        case start
        case center
        case end
    }

    public var axis: Axis
    public var alignment: Alignment
    public var justification: Justification
    public var overflow: Overflow
    public var children: [StackLayoutChild<Part>]

    public init(axis: Axis, alignment: Alignment = .start, justification: Justification = .start, overflow: Overflow = .clip, children: [StackLayoutChild<Part>]) {
        self.axis = axis
        self.alignment = alignment
        self.justification = justification
        self.overflow = overflow
        self.children = children
    }
}

/// 子の外側の余白。
public struct StackLayoutInsets: Sendable, Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    public static let zero = StackLayoutInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

    public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    var horizontal: CGFloat { leading + trailing }
    var vertical: CGFloat { top + bottom }
}

public struct StackLayoutChild<Part: Hashable & Sendable>: Sendable {
    /// 並びの向きの長さの決め方。横並びでは幅、縦並びでは高さに効く。交わる向きの大きさは、親が決める（箱は伸ばし、部品は親の揃え方で置く）。
    public enum Length: Sendable {
        /// 中身に合わせる。横並びでは、決まった長さと中身に合わせる子を、余りを使う子より先に、優先度の高い順（同じなら並びの順）に測る。
        case fit
        /// 余りを使う。複数あれば等分する。中身が小さくても、分けた長さをすべて占める。縦並びでは、並びが中身より高く伸ばされたときだけ余りがある。
        case fill
        /// 決まった長さ。余白を含まない。縦並びでは、中身がそれより高ければ中身の高さにする。部品は高さを指定して測れないため。
        case fixed(CGFloat)
    }

    public var node: StackLayoutNode<Part>
    public var length: Length
    /// 前に出ている子との、見た目の端どうしのすき間。前に出ている子がなければ取らない。
    public var spacingBefore: CGFloat
    /// 外側の余白。並ぶ向きではすき間に足し、交わる向きでは並びの端とのあいだに取る。
    public var padding: StackLayoutInsets
    /// 横並びで、決まった長さと中身に合わせる子を測る順。高いほど先に測り、残りの幅を先に取る。長い名前より先に時刻の幅を取るときに上げる。
    public var priority: Int
    /// この子を並びの揃えの基準にしない。縦並びでは上端の基準から外し、並びは基準にする最初の子の上端とベースラインで、隣と揃う。
    /// 横並びでは、先頭から続けて付けた子を左端の基準から外し、並びは基準にする最初の子の左端で、縦並びやグリッドのマスの左端にそろう。
    public var excludedFromAlignment: Bool
    /// グリッドの子が、またぐ行の数と列の数。グリッドのほかでは効かない。
    public var rowSpan: Int
    public var columnSpan: Int

    public init(_ node: StackLayoutNode<Part>, length: Length = .fill, spacingBefore: CGFloat = 0, padding: StackLayoutInsets = .zero, priority: Int = 0, excludedFromAlignment: Bool = false, rowSpan: Int = 1, columnSpan: Int = 1) {
        self.node = node
        self.length = length
        self.spacingBefore = spacingBefore
        self.padding = padding
        self.priority = priority
        self.excludedFromAlignment = excludedFromAlignment
        self.rowSpan = rowSpan
        self.columnSpan = columnSpan
    }
}

/// 部品を測った結果。`visualTop`と`visualBottom`は、枠の上端と下端から、見た目の端（文字なら字面）までの内側の距離。
public struct StackLayoutMeasure: Sendable, Equatable {
    public var size: CGSize
    public var visualTop: CGFloat
    public var visualBottom: CGFloat
    /// 枠の上端から最初のベースラインまで。文字でなければnil。
    public var firstBaseline: CGFloat?
    /// 隣と上端で揃えるときの、枠の上端からの位置。nilなら見た目の上端。
    public var alignmentTop: CGFloat?
    /// 左端で揃えるときの、枠の左端からの位置。横並びで、先頭の子を左端の基準から外したときに、外れなかった最初の子の左端。nilなら枠の左端。
    public var alignmentLeading: CGFloat?

    public init(size: CGSize, visualTop: CGFloat = 0, visualBottom: CGFloat = 0, firstBaseline: CGFloat? = nil, alignmentTop: CGFloat? = nil, alignmentLeading: CGFloat? = nil) {
        self.size = size
        self.visualTop = visualTop
        self.visualBottom = visualBottom
        self.firstBaseline = firstBaseline
        self.alignmentTop = alignmentTop
        self.alignmentLeading = alignmentLeading
    }

    var resolvedAlignmentTop: CGFloat { alignmentTop ?? visualTop }
}

/// 箱の枠からはみ出した部品の見せ方。
public struct StackLayoutOverflow: Sendable, Equatable {
    /// 見せる範囲。部品の枠と同じ座標で書く。外は描かない。
    public var visible: CGRect
    /// 左から濃くしていく区間。下端で透明、上端で不透明。入れ子の箱がそれぞれぼかすと、区間が増える。
    public var leadingFades: [ClosedRange<CGFloat>]
    /// 右へ薄くしていく区間。下端で不透明、上端で透明。
    public var trailingFades: [ClosedRange<CGFloat>]

    public init(visible: CGRect, leadingFades: [ClosedRange<CGFloat>], trailingFades: [ClosedRange<CGFloat>]) {
        self.visible = visible
        self.leadingFades = leadingFades
        self.trailingFades = trailingFades
    }

    /// 見せる範囲の左端と右端の内側を、それぞれの幅でぼかす。0なら端で切る。
    public init(visible: CGRect, leadingFade: CGFloat = 0, trailingFade: CGFloat = 0) {
        self.init(
            visible: visible,
            leadingFades: leadingFade > 0 ? [visible.minX...visible.minX + leadingFade] : [],
            trailingFades: trailingFade > 0 ? [visible.maxX - trailingFade...visible.maxX] : []
        )
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> StackLayoutOverflow {
        StackLayoutOverflow(
            visible: visible.offsetBy(dx: dx, dy: dy),
            leadingFades: leadingFades.map { $0.lowerBound + dx...$0.upperBound + dx },
            trailingFades: trailingFades.map { $0.lowerBound + dx...$0.upperBound + dx }
        )
    }

    /// 横の位置`x`での濃さ。0で透明、1で不透明。ぼかしが重なれば、いちばん薄いものにする。
    public func opacity(at x: CGFloat) -> CGFloat {
        guard x >= visible.minX - 0.001, x <= visible.maxX + 0.001 else { return 0 }
        let leading = leadingFades.map { Self.ramp(x, from: $0.lowerBound, to: $0.upperBound) }
        let trailing = trailingFades.map { 1 - Self.ramp(x, from: $0.lowerBound, to: $0.upperBound) }
        return (leading + trailing).min() ?? 1
    }

    /// 濃さを直線でつなげる位置と、その濃さ。左端の外と右端の外は透明にするので、端は透明と端の濃さを同じ位置に並べる。
    /// 濃さはぼかしの区間の直線のいちばん薄いものなので、区間の端と、直線どうしが交わる位置で折れる。
    public var stops: [(x: CGFloat, opacity: CGFloat)] {
        let lines = leadingFades.map { (a: $0.lowerBound, b: $0.upperBound, rising: true) } + trailingFades.map { (a: $0.lowerBound, b: $0.upperBound, rising: false) }
        var xs = [visible.minX, visible.maxX] + lines.flatMap { [$0.a, $0.b] }
        for (index, first) in lines.enumerated() {
            for second in lines[(index + 1)...] where first.rising != second.rising {
                // 濃くなる直線(x - a1) / (b1 - a1)と、薄くなる直線1 - (x - a2) / (b2 - a2)が交わる位置。
                let rising = first.rising ? first : second
                let falling = first.rising ? second : first
                let w1 = max(rising.b - rising.a, 0.001)
                let w2 = max(falling.b - falling.a, 0.001)
                xs.append((rising.a * w2 + falling.b * w1) / (w1 + w2))
            }
        }
        let inside = Set(xs.filter { $0 > visible.minX && $0 < visible.maxX }).sorted()
        return [(visible.minX, 0), (visible.minX, opacity(at: visible.minX))]
            + inside.map { ($0, opacity(at: $0)) }
            + [(visible.maxX, opacity(at: visible.maxX)), (visible.maxX, 0)]
    }

    private static func ramp(_ x: CGFloat, from lower: CGFloat, to upper: CGFloat) -> CGFloat {
        guard upper > lower else { return x >= upper ? 1 : 0 }
        return min(max((x - lower) / (upper - lower), 0), 1)
    }
}

public struct StackLayoutResult<Part: Hashable & Sendable>: Sendable {
    public var measure: StackLayoutMeasure
    /// 出した部品の、全体の左上を原点にした枠。出さない部品は入らない。
    public var frames: [Part: CGRect]
    /// 箱の枠からはみ出し、その箱の扱いで切るかぼかす部品の見せ方。`frames`と同じ座標で書く。はみ出していない部品と、見せる箱からはみ出した部品は入らない。
    public var overflows: [Part: StackLayoutOverflow] = [:]

    func offsetBy(dx: CGFloat, dy: CGFloat) -> StackLayoutResult {
        StackLayoutResult(
            measure: measure,
            frames: frames.mapValues { $0.offsetBy(dx: dx, dy: dy) },
            overflows: overflows.mapValues { $0.offsetBy(dx: dx, dy: dy) }
        )
    }

    /// 箱の枠（自分の座標で`minX`から幅`width`）の外へはみ出した分に、箱の扱い`overflow`をかける。占める幅は、はみ出す前の幅と枠の幅の狭いほうにする。
    /// はみ出したかは、測った幅ではなく部品の枠で見る。内側の見せる箱からはみ出した中身は、外側の箱の枠で扱うため。
    func fitted(from minX: CGFloat, width: CGFloat, overflow: StackLayoutStack<Part>.Overflow) -> StackLayoutResult {
        var result = self
        result.measure.size.width = min(measure.size.width, minX + width)
        let fade: CGFloat
        switch overflow {
        case .visible: return result
        case .clip: fade = 0
        case .fade(let width): fade = width
        }
        let left = minX
        let right = minX + max(width, 0)
        for (part, frame) in frames {
            var shown = overflows[part] ?? StackLayoutOverflow(visible: frame)
            var changed = overflows[part] != nil
            // 内側の箱のぼかしは残し、この箱の端で切るかぼかしを足す。
            if shown.visible.minX < left - 0.5 {
                shown.visible = CGRect(x: left, y: shown.visible.minY, width: max(shown.visible.maxX - left, 0), height: shown.visible.height)
                if fade > 0 { shown.leadingFades.append(left...left + fade) }
                changed = true
            }
            if shown.visible.maxX > right + 0.5 {
                shown.visible = CGRect(x: shown.visible.minX, y: shown.visible.minY, width: max(right - shown.visible.minX, 0), height: shown.visible.height)
                if fade > 0 { shown.trailingFades.append(right - fade...right) }
                changed = true
            }
            if changed { result.overflows[part] = shown }
        }
        return result
    }
}

public enum StackLayout {
    /// `width`の中に置いた結果。出す部品がなければnil。
    /// - Parameter measure: 部品を、与えた幅の中で測る。出さない部品はnilを返す。横並びの`fit`の子では、与えた幅より狭い幅を返してよい。
    public static func layout<Part>(_ node: StackLayoutNode<Part>, width: CGFloat, measure: (Part, CGFloat) -> StackLayoutMeasure?) -> StackLayoutResult<Part>? {
        withoutActuallyEscaping(measure) { measure in
            let result = layout(node, width: width, height: nil, measure: Measurer(measure), replaying: false)
            guard let overflow = node.overflow else { return result }
            return result?.fitted(from: 0, width: width, overflow: overflow)
        }
    }

    /// 部品を測った結果を、部品と幅ごとに覚える。箱を伸ばして並べ直すときは、最初に測った幅で並べ直すので、覚えた結果を使って測り直さない。
    /// 並べ直しのたびに中の部品を測ると、入れ子の深さに対して倍々に増えるため。測り直さないので、部品が測るときに残す状態は、最初に測ったときのまま。
    final class Measurer<Part: Hashable & Sendable> {
        private struct Key: Hashable {
            let part: Part
            let width: CGFloat
        }

        private let measure: (Part, CGFloat) -> StackLayoutMeasure?
        private var measured: [Key: StackLayoutMeasure?] = [:]

        init(_ measure: @escaping (Part, CGFloat) -> StackLayoutMeasure?) {
            self.measure = measure
        }

        func callAsFunction(_ part: Part, _ width: CGFloat, replaying: Bool) -> StackLayoutMeasure? {
            let key = Key(part: part, width: width)
            if replaying, let result = measured[key] { return result }
            let result = measure(part, width)
            measured[key] = result
            return result
        }
    }

    /// - Parameter height: 箱を伸ばす高さ。nilなら中身の高さ。部品には効かない。
    /// - Parameter replaying: 箱を伸ばして並べ直している。部品は、覚えた結果を使う。
    static func layout<Part>(_ node: StackLayoutNode<Part>, width: CGFloat, height: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> StackLayoutResult<Part>? {
        switch node {
        case .part(let part):
            guard let measured = measure(part, max(width, 0), replaying: replaying) else { return nil }
            return StackLayoutResult(measure: measured, frames: [part: CGRect(origin: .zero, size: measured.size)])
        case .stack(let stack):
            switch stack.axis {
            case .vertical: return vertical(stack, width: width, height: height, measure: measure, replaying: replaying)
            case .horizontal: return horizontal(stack, width: width, height: height, measure: measure, replaying: replaying)
            }
        case .grid(let grid):
            return self.grid(grid, width: width, height: height, measure: measure, replaying: replaying)
        case .spacer:
            return nil
        }
    }

    /// 子を、余白を除いた幅と高さで並べ、余白の分だけ外へ広げた結果にする。
    /// 見た目の端は、中身の見た目の端から余白の分だけ外に置く。隣とのすき間を見た目の端どうしで測ると、余白がすき間に足されるようにするため。
    static func layout<Part>(_ child: StackLayoutChild<Part>, width: CGFloat, height: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> StackLayoutResult<Part>? {
        let padding = child.padding
        guard padding != .zero else { return layout(child.node, width: width, height: height, measure: measure, replaying: replaying) }
        let innerWidth = max(width - padding.horizontal, 0)
        guard let inner = layout(child.node, width: innerWidth, height: height.map { max($0 - padding.vertical, 0) }, measure: measure, replaying: replaying) else { return nil }
        let measured = StackLayoutMeasure(
            size: CGSize(width: inner.measure.size.width + padding.horizontal, height: inner.measure.size.height + padding.vertical),
            visualTop: inner.measure.visualTop,
            visualBottom: inner.measure.visualBottom,
            firstBaseline: inner.measure.firstBaseline.map { $0 + padding.top },
            alignmentTop: inner.measure.resolvedAlignmentTop,
            alignmentLeading: inner.measure.alignmentLeading.map { $0 + padding.leading }
        )
        var placed = inner.offsetBy(dx: padding.leading, dy: padding.top)
        placed.measure = measured
        return placed
    }

    private static func vertical<Part>(_ stack: StackLayoutStack<Part>, width: CGFloat, height: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> StackLayoutResult<Part>? {
        // 子を中身の高さで測る。箱は並びの幅いっぱいに伸ばし、部品は揃え方で横に置く。
        // 左に揃える並びでは、左端の基準から外した子を持つ箱を、外れなかった子の左端が並びの左端にそろう位置に置き、外した子を左へはみ出させる。
        let hangs = stack.alignment == .start || stack.alignment == .firstBaseline
        var shown: [(index: Int, result: StackLayoutResult<Part>, hang: CGFloat, extra: CGFloat)] = stack.children.indices.compactMap { index in
            if hangs {
                return layoutHanging(stack.children[index], width: width, height: nil, measure: measure, replaying: replaying).map { (index, $0.result, $0.hang, $0.extra) }
            }
            return layout(stack.children[index], width: width, height: nil, measure: measure, replaying: replaying).map { (index, $0, 0, 0) }
        }
        guard !shown.isEmpty else { return nil }
        // 子が占める高さ。決まった長さの子は、中身より低くはしない。
        var slots = shown.map { item -> CGFloat in
            if case .fixed(let length) = stack.children[item.index].length { max(length + stack.children[item.index].padding.vertical, item.result.measure.size.height) } else { item.result.measure.size.height }
        }
        func gap(before position: Int) -> CGFloat {
            guard position > 0 else { return 0 }
            let previous = shown[position - 1]
            let previousVisualBottom = slots[position - 1] > previous.result.measure.size.height + 0.5 ? 0 : previous.result.measure.visualBottom
            return stack.children[shown[position].index].spacingBefore - previousVisualBottom - shown[position].result.measure.visualTop
        }
        // すき間は、伸ばす前の中身の見た目の端で決める。伸ばした箱は中身を寄せた分だけ見た目の端が動くが、箱の枠の位置は変えないため。
        let gaps = shown.indices.map(gap(before:))
        let natural = shown.indices.reduce(CGFloat(0)) { $0 + gaps[$1] + slots[$1] }
        // 伸ばされた並びの余りは、余りを使う子に等分する。余りを使う子がなければ、寄せ方で中身をずらす。
        let extra = max((height ?? natural) - natural, 0)
        let fills = shown.indices.filter { stack.children[shown[$0].index].length.isFill }
        if extra > 0.5, !fills.isEmpty {
            for position in fills {
                slots[position] += extra / CGFloat(fills.count)
            }
        }
        // 中身より高い枠を占める箱は、その高さに伸ばして並べ直す。
        for position in shown.indices where slots[position] > shown[position].result.measure.size.height + 0.5 {
            let child = stack.children[shown[position].index]
            if child.node.isBox, let stretched = layout(child, width: width + shown[position].extra, height: slots[position], measure: measure, replaying: true) {
                shown[position].result = stretched
            }
        }
        let shift: CGFloat = if extra > 0.5, fills.isEmpty {
            switch stack.justification {
            case .start: 0
            case .center: extra / 2
            case .end: extra
            }
        } else {
            0
        }
        var frames: [Part: CGRect] = [:]
        var overflows: [Part: StackLayoutOverflow] = [:]
        var first: StackLayoutMeasure?
        var anchor: (measure: StackLayoutMeasure, y: CGFloat)?
        var contentWidth: CGFloat = 0
        var y = shift
        var lastBottomEdge: CGFloat = 0
        for position in shown.indices {
            let index = shown[position].index
            let child = stack.children[index]
            let natural = shown[position].result
            y += gaps[position]
            // 寄せる位置ははみ出す前の幅で決める。中央や右に寄せた広い部品は、両側や左側が箱の枠からはみ出す。
            let x: CGFloat = if child.node.isBox {
                -shown[position].hang
            } else {
                switch stack.alignment {
                case .start, .firstBaseline: 0
                case .center: (width - natural.measure.size.width) / 2
                case .end: width - natural.measure.size.width
                }
            }
            let result = fittingBox(natural, of: child, slot: width + shown[position].hang)
            let placed = result.offsetBy(dx: x, dy: y)
            frames.merge(placed.frames) { $1 }
            overflows.merge(placed.overflows) { $1 }
            // 中央や右に寄せた子は、ずらした分も含めて占める。
            contentWidth = max(contentWidth, min(x + natural.measure.size.width, width))
            if first == nil { first = result.measure }
            if anchor == nil, !child.excludedFromAlignment { anchor = (result.measure, y) }
            lastBottomEdge = slots[position] > result.measure.size.height + 0.5 ? y + slots[position] : y + result.measure.size.height - result.measure.visualBottom
            y += slots[position]
        }
        guard let first else { return nil }
        let totalHeight = max(y, height ?? 0)
        let measured = StackLayoutMeasure(
            size: CGSize(width: contentWidth, height: totalHeight),
            visualTop: shift + first.visualTop,
            visualBottom: totalHeight - lastBottomEdge,
            firstBaseline: anchor.flatMap { anchor in anchor.measure.firstBaseline.map { anchor.y + $0 } },
            alignmentTop: anchor.map { $0.y + $0.measure.resolvedAlignmentTop }
        )
        return StackLayoutResult(measure: measured, frames: frames, overflows: overflows)
    }

    /// 子が箱なら、親が割り当てた幅`slot`（余白を除く）を箱の枠にして、箱のはみ出しの扱いをかける。箱の枠は、箱が自分で決めた幅ではなく、親が割り当てた幅で決まるため。
    /// 左端の基準から外した子を左へはみ出させて置いた箱では、`slot`にはみ出させた幅を含めて渡す。外した子も箱の枠の中にあるものとして扱うため。
    static func fittingBox<Part>(_ result: StackLayoutResult<Part>, of child: StackLayoutChild<Part>, slot: CGFloat) -> StackLayoutResult<Part> {
        guard let overflow = child.node.overflow else { return result }
        return result.fitted(from: child.padding.leading, width: max(slot - child.padding.horizontal, 0), overflow: overflow)
    }

    /// 子を測り、左端の基準から外した子があれば、外した幅だけ広く測り直す。外した子を左へはみ出させても、外れなかった子に渡す幅を変えないため。
    /// - Returns: 測った結果と、左へはみ出させる幅と、測るときに広げた幅。寄せ方によっては、広く測り直すと左端の基準も動くので、2つは別に返す。伸ばして並べ直すときは、広げた幅で測る。
    static func layoutHanging<Part>(_ child: StackLayoutChild<Part>, width: CGFloat, height: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> (result: StackLayoutResult<Part>, hang: CGFloat, extra: CGFloat)? {
        guard let result = layout(child, width: width, height: height, measure: measure, replaying: replaying) else { return nil }
        guard let hang = result.measure.alignmentLeading, hang > 0.5,
              let wider = layout(child, width: width + hang, height: height, measure: measure, replaying: replaying) else { return (result, 0, 0) }
        return (wider, wider.measure.alignmentLeading ?? hang, hang)
    }

    private static func horizontal<Part>(_ stack: StackLayoutStack<Part>, width: CGFloat, height rowHeightHint: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> StackLayoutResult<Part>? {
        var placed: [StackLayoutResult<Part>?] = Array(repeating: nil, count: stack.children.count)
        let order = stack.children.indices.sorted { (-stack.children[$0].priority, $0) < (-stack.children[$1].priority, $1) }
        let fills = stack.children.indices.filter { stack.children[$0].length.isFill }
        var fillWidth: CGFloat = 0
        // 決まった長さの子に割り当てた幅。中身が短くても、この幅を占める。
        var assigned: [Int: CGFloat] = [:]
        // 子を最後に測った幅。箱を伸ばして並べ直すときに、同じ幅で並べ直す。
        var proposed: [Int: CGFloat] = [:]
        // 出なかった子。出るかは測るまで分からないので、初めはどの子も出るものとしてすき間を取っておく。
        var absent: Set<Int> = []
        while true {
            // 決まった長さと中身に合わせる子を、優先度の順に、すき間を除いた残りの幅で測る。
            let presumed = stack.children.indices.filter { !absent.contains($0) }
            let reserved = presumed.dropFirst().reduce(0) { $0 + stack.children[$1].spacingBefore }
            var used: CGFloat = 0
            var clamped = false
            for index in order where !absent.contains(index) {
                let child = stack.children[index]
                let available = max(width - reserved - used, 0)
                switch child.length {
                case .fixed(let length):
                    let slot = min(length + child.padding.horizontal, available)
                    // 残りの幅で縮めた決まった長さも、取っておいたすき間が要らなかったと分かれば、広く測り直せる。
                    if slot < length + child.padding.horizontal - 0.5 { clamped = true }
                    assigned[index] = slot
                    proposed[index] = slot
                    placed[index] = layout(child, width: slot, height: nil, measure: measure, replaying: replaying)
                case .fit:
                    proposed[index] = available
                    placed[index] = layout(child, width: available, height: nil, measure: measure, replaying: replaying)
                case .fill:
                    continue
                }
                guard let result = placed[index] else {
                    absent.insert(index)
                    continue
                }
                // 渡した幅より広い子は、その外を切るので、渡した幅だけを使う。
                used += assigned[index] ?? min(result.measure.size.width, available)
                // 残りの幅いっぱいまで使った子は、取っておいたすき間が要らなかったと分かれば、広く測り直せる。
                if result.measure.size.width >= available - 0.5 { clamped = true }
            }
            // 余りを使う子を、残りの幅を等分して測る。出なければ、その子を除いて決め直す。
            while true {
                let shownIndices = stack.children.indices.filter { !absent.contains($0) }
                let spacing = shownIndices.dropFirst().reduce(0) { $0 + stack.children[$1].spacingBefore }
                let shownFills = fills.filter { !absent.contains($0) }
                fillWidth = shownFills.isEmpty ? 0 : max(width - used - spacing, 0) / CGFloat(shownFills.count)
                var dropped = false
                for index in shownFills {
                    proposed[index] = fillWidth
                    placed[index] = layout(stack.children[index], width: fillWidth, height: nil, measure: measure, replaying: replaying)
                    if placed[index] == nil {
                        absent.insert(index)
                        dropped = true
                    }
                }
                if !dropped { break }
            }
            let actual = stack.children.indices.filter { !absent.contains($0) }.dropFirst().reduce(0) { $0 + stack.children[$1].spacingBefore }
            // 出なかった子の分だけ取りすぎていて、それで狭く測った子があれば、出る子だけのすき間で測り直す。出ない子は増えるだけなので、終わる。
            guard clamped, actual < reserved else { break }
        }
        var shown = stack.children.indices.compactMap { index in placed[index].map { (index, $0) } }
        guard !shown.isEmpty else { return nil }
        // 交わる向きの揃えの基準線の、子の枠の上端からの位置。
        let anchor: (StackLayoutMeasure) -> CGFloat = switch stack.alignment {
        case .start: { $0.resolvedAlignmentTop }
        case .center: { ($0.visualTop + $0.size.height - $0.visualBottom) / 2 }
        case .end: { $0.size.height - $0.visualBottom }
        case .firstBaseline: { $0.firstBaseline ?? $0.resolvedAlignmentTop }
        }
        let line = shown.map { anchor($0.1.measure) }.max() ?? 0
        var ys = shown.map { line - anchor($0.1.measure) }
        // 並びの高さ。伸ばされていれば、その高さ。部品は揃え方でその中に置き、箱は下端まで伸ばす。
        let natural = shown.indices.map { ys[$0] + shown[$0].1.measure.size.height }.max() ?? 0
        let rowHeight = max(natural, rowHeightHint ?? 0)
        let rowExtra = rowHeight - natural
        if rowExtra > 0.5 {
            let partShift: CGFloat = switch stack.alignment {
            case .start, .firstBaseline: 0
            case .center: rowExtra / 2
            case .end: rowExtra
            }
            ys = ys.map { $0 + partShift }
        }
        for position in shown.indices {
            let (index, result) = shown[position]
            let child = stack.children[index]
            guard child.node.isBox else { continue }
            // 中央や下で揃える並びの箱は、上端から伸ばし、中身は箱の寄せ方で置く。
            let top: CGFloat = stack.alignment == .center || stack.alignment == .end ? 0 : ys[position]
            let target = rowHeight - top
            guard target > result.measure.size.height + 0.5 else { continue }
            // 最初に測ったときと同じ幅で並べ直す。伸ばすのは高さだけで、横の割り当ては変えない。
            if let stretched = layout(child, width: proposed[index] ?? result.measure.size.width, height: target, measure: measure, replaying: true) {
                shown[position].1 = stretched
                ys[position] = top
            }
        }
        var frames: [Part: CGRect] = [:]
        var x: CGFloat = 0
        var height: CGFloat = 0
        var visualTop = CGFloat.greatestFiniteMagnitude
        var visualBottomEdge: CGFloat = 0
        var firstBaseline: CGFloat?
        var overflows: [Part: StackLayoutOverflow] = [:]
        // 先頭から続けて左端の基準から外した子のあとの、外れなかった最初の子の左端。
        var leadingGuide: CGFloat?
        var leadsExcluded = true
        for ((index, measured), y) in zip(shown, ys) {
            if index != shown[0].0 {
                x += stack.children[index].spacingBefore
            }
            if leadsExcluded, !stack.children[index].excludedFromAlignment {
                leadsExcluded = false
                if index != shown[0].0 { leadingGuide = x }
            }
            // 割り当てた幅からはみ出した子も、後ろの子は割り当てた幅のすぐ後ろに置く。はみ出した中身は、箱の枠に届くまで後ろの子に重なる。
            let slot = stack.children[index].length.isFill ? fillWidth : assigned[index] ?? min(measured.measure.size.width, proposed[index] ?? measured.measure.size.width)
            let result = fittingBox(measured, of: stack.children[index], slot: slot)
            let placed = result.offsetBy(dx: x, dy: y)
            frames.merge(placed.frames) { $1 }
            overflows.merge(placed.overflows) { $1 }
            x += slot
            height = max(height, y + result.measure.size.height)
            visualTop = min(visualTop, y + result.measure.visualTop)
            visualBottomEdge = max(visualBottomEdge, y + result.measure.size.height - result.measure.visualBottom)
            if firstBaseline == nil, let baseline = result.measure.firstBaseline {
                firstBaseline = y + baseline
            }
        }
        // 子の幅の合計が並びより狭ければ、寄せる側へずらす。
        let offset: CGFloat = switch stack.justification {
        case .start: 0
        case .center: max(width - x, 0) / 2
        case .end: max(width - x, 0)
        }
        if offset > 0 {
            frames = frames.mapValues { $0.offsetBy(dx: offset, dy: 0) }
            overflows = overflows.mapValues { $0.offsetBy(dx: offset, dy: 0) }
            x += offset * (stack.justification == .center ? 2 : 1)
        }
        // ベースラインで揃えた並びは、最初の子の字面を並びの上端にする。後ろの子の文字が大きくても、上の部品とのすき間と隣との揃えは最初の子で決め、大きい文字は上へはみ出させる。
        let firstTop = shown.first.map { first in ys[0] + first.1.measure.resolvedAlignmentTop }
        let measured = StackLayoutMeasure(
            size: CGSize(width: x, height: height),
            visualTop: stack.alignment == .firstBaseline ? firstTop ?? visualTop : visualTop,
            visualBottom: height - visualBottomEdge,
            firstBaseline: firstBaseline,
            alignmentTop: stack.alignment == .start ? line : stack.alignment == .firstBaseline ? firstTop : nil,
            alignmentLeading: leadingGuide.map { $0 + offset }
        )
        return StackLayoutResult(measure: measured, frames: frames, overflows: overflows)
    }
}

private extension StackLayoutChild.Length {
    var isFill: Bool {
        if case .fill = self { true } else { false }
    }
}
