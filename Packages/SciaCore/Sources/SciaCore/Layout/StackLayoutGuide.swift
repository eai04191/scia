public import CoreGraphics

/// 見本に描くガイド線の、1コンテナ分の情報。コンテナに`guideTag`を付けて並べたときだけ生成する。仕様はdocs/appearance.mdの「ガイド線」にある。
/// 座標は、並べた結果の部品の枠（`StackLayoutResult.frames`）と同じ。
public struct StackLayoutGuide<Part: Hashable & Sendable>: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case horizontal
        case vertical
        case grid
    }

    /// 子の中身。
    public enum Content: Sendable, Equatable {
        case part(Part)
        /// コンテナ。`guideTag`を付けていなければnil。
        case box([Int]?)
        case spacer
    }

    /// 子に割り当てた枠。「余りを使う」の子は中身より広い。
    public struct Slot: Sendable, Equatable {
        public var frame: CGRect
        public var content: Content
        /// コンテナの子の並びでの番号。投稿の状態で外した子を除いた並びで数える。グリッドの子は外しても空白として残るので、元の番号と同じ。
        public var index: Int
        /// グリッドの子なら、置いたマス。
        public var cell: StackLayoutGrid<Part>.Cell?
        /// 子が`guideTag`を付けていないコンテナなら、その中の部品。表示するときに足したコンテナ（フィルターの警告など）に入った部品を、そのコンテナの枠で示すのに使う。
        public var parts: Set<Part> = []
        /// 整列の基準から外した部品の場合は、部品を描画する枠。`frame`は並びの高さいっぱいの領域になるため、間隔の網掛けから除外する区間にはこちらを使う。
        public var drawnFrame: CGRect?
    }

    /// グリッドの列か行の、始まりと終わりの位置。`index`は0から数えた列か行の番号。
    public struct Line: Sendable, Equatable {
        public var index: Int
        public var start: CGFloat
        public var end: CGFloat
    }

    /// コンテナに付けた`guideTag`。
    public var tag: [Int]
    public var kind: Kind
    /// コンテナの枠。親が割り当てた幅で、高さは中身の高さ。
    public var frame: CGRect
    public var slots: [Slot]
    /// グリッドで子がかかる列と行。グリッド以外では空。
    public var columns: [Line] = []
    public var rows: [Line] = []
    /// 子を揃える基準線の位置。横並びは縦の位置（1本）、グリッドは行ごとの縦の位置、縦並びは横の位置（1本）。
    public var alignmentLines: [CGFloat] = []
    /// 縦並びの子どうし、およびグリッドの行どうしの間隔の縦方向区間。エンジンは間隔を字面の端どうしで取るため、枠どうしの間とは異なる。
    public var verticalGaps: [Line] = []

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> StackLayoutGuide {
        var guide = self
        guide.frame = frame.offsetBy(dx: dx, dy: dy)
        guide.slots = slots.map { slot in
            var slot = slot
            slot.frame = slot.frame.offsetBy(dx: dx, dy: dy)
            slot.drawnFrame = slot.drawnFrame?.offsetBy(dx: dx, dy: dy)
            return slot
        }
        guide.columns = columns.map { Line(index: $0.index, start: $0.start + dx, end: $0.end + dx) }
        guide.rows = rows.map { Line(index: $0.index, start: $0.start + dy, end: $0.end + dy) }
        guide.alignmentLines = alignmentLines.map { $0 + (kind == .vertical ? dx : dy) }
        guide.verticalGaps = verticalGaps.map { Line(index: $0.index, start: $0.start + dy, end: $0.end + dy) }
        return guide
    }

    /// 右端を`maxX`までに収めた枠。
    func clipped(maxX: CGFloat) -> StackLayoutGuide {
        func clip(_ rect: CGRect) -> CGRect {
            let left = min(rect.minX, maxX)
            return CGRect(x: left, y: rect.minY, width: max(min(rect.maxX, maxX) - left, 0), height: rect.height)
        }
        var guide = self
        guide.frame = clip(frame)
        guide.slots = slots.map { slot in
            var slot = slot
            slot.frame = clip(slot.frame)
            slot.drawnFrame = slot.drawnFrame.map(clip)
            return slot
        }
        guide.columns = columns.map { line in
            var line = line
            line.start = min(line.start, maxX)
            line.end = min(max(line.end, line.start), maxX)
            return line
        }
        if kind == .vertical {
            guide.alignmentLines = alignmentLines.map { min($0, maxX) }
        }
        return guide
    }

    static func untaggedParts(of node: StackLayoutNode<Part>) -> Set<Part> {
        switch node {
        case .stack(let stack) where stack.guideTag == nil: Set(stack.children.flatMap { parts(in: $0.node) })
        case .grid(let grid) where grid.guideTag == nil: Set(grid.children.flatMap { parts(in: $0.node) })
        default: []
        }
    }

    private static func parts(in node: StackLayoutNode<Part>) -> [Part] {
        switch node {
        case .part(let part): [part]
        case .stack(let stack): stack.children.flatMap { parts(in: $0.node) }
        case .grid(let grid): grid.children.flatMap { parts(in: $0.node) }
        case .spacer: []
        }
    }

    static func content(of node: StackLayoutNode<Part>) -> Content {
        switch node {
        case .part(let part): .part(part)
        case .stack(let stack): .box(stack.guideTag)
        case .grid(let grid): .box(grid.guideTag)
        case .spacer: .spacer
        }
    }
}

extension StackLayoutGuide where Part: LayoutPart {
    /// 部品を名前（`rawValue`）にしたガイド線。投稿と通知の見本で、同じ描き方を使うため。
    public func namingParts() -> AppearanceGuide {
        func content(_ content: Content) -> AppearanceGuide.Content {
            switch content {
            case .part(let part): .part(part.rawValue)
            case .box(let tag): .box(tag)
            case .spacer: .spacer
            }
        }
        let kind: AppearanceGuide.Kind = switch kind {
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .grid: .grid
        }
        return AppearanceGuide(
            tag: tag,
            kind: kind,
            frame: frame,
            slots: slots.map { slot in
                AppearanceGuide.Slot(
                    frame: slot.frame,
                    content: content(slot.content),
                    index: slot.index,
                    cell: slot.cell.map { StackLayoutGrid<String>.Cell(row: $0.row, column: $0.column, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) },
                    parts: Set(slot.parts.map(\.rawValue)),
                    drawnFrame: slot.drawnFrame
                )
            },
            columns: columns.map { AppearanceGuide.Line(index: $0.index, start: $0.start, end: $0.end) },
            rows: rows.map { AppearanceGuide.Line(index: $0.index, start: $0.start, end: $0.end) },
            alignmentLines: alignmentLines,
            verticalGaps: verticalGaps.map { AppearanceGuide.Line(index: $0.index, start: $0.start, end: $0.end) }
        )
    }
}
