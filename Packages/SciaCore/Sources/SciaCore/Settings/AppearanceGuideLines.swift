public import CoreGraphics

/// 見本に描くガイド線の、1つのコンテナの分。投稿と通知の見本で同じ描き方を使うため、部品は名前（`rawValue`）で持つ。
public typealias AppearanceGuide = StackLayoutGuide<String>

/// 「投稿の見た目」と「通知の見た目」の見本でガイド線を描く対象（docs/appearance.mdの「ガイド線」）。位置は、元のレイアウトでのルートからの子の番号の並び（`PartLayoutTree.path(of:)`）。
public enum AppearanceGuideFocus: Equatable, Sendable {
    /// トップの画面。グリッドの線と、列と行の見出しを描く。
    case overview
    /// コンテナの指定の画面。そのコンテナの外枠と、直下の子に割り当てた枠を描く。
    case container([Int])
    /// 子の指定の画面。その子の枠を描き、親がグリッドならグリッドの線も描く。部品なら部品で、空白なら子の番号で見分ける。
    case child(parent: [Int], part: String?, index: Int)

    /// 木の項目から決める。置いていない部品ではnil。
    public init?<Part>(id: PartLayoutTree<Part>.ID, in tree: PartLayoutTree<Part>) {
        guard let path = tree.path(of: id) else { return nil }
        switch id {
        case .box:
            self = .container(path)
        case .part(let part):
            guard let index = path.last else { return nil }
            self = .child(parent: Array(path.dropLast()), part: part.rawValue, index: index)
        case .spacer:
            guard let index = path.last else { return nil }
            self = .child(parent: Array(path.dropLast()), part: nil, index: index)
        }
    }

    /// 子に割り当てた枠のうち、この対象の子のもの。フィルターの警告のように表示するときに足したコンテナ（位置を付けていない）に入った部品は、そのコンテナの枠で示す。
    public func childSlots(in guides: [AppearanceGuide]) -> [AppearanceGuide.Slot] {
        guard case .child(let parent, let part, let index) = self else { return [] }
        return guides.filter { $0.tag == parent }.flatMap(\.slots).filter { slot in
            if let part { return slot.content == .part(part) || slot.content == .box(nil) && slot.parts.contains(part) }
            return slot.index == index
        }
    }
}

/// 見本に描くガイド線。画面ごとに要る線だけを選ぶ。決まりはdocs/appearance.mdの「ガイド線」にある。
public struct AppearanceGuideLines: Equatable, Sendable {
    /// 縦か横の線分。
    public struct Segment: Equatable, Sendable {
        public enum Axis: Equatable, Sendable {
            case vertical
            case horizontal
        }

        public var axis: Axis
        /// 縦の線ならx、横の線ならy。
        public var position: CGFloat
        public var start: CGFloat
        public var end: CGFloat
    }

    /// 列と行の見出しを出すグリッド。
    public struct Grid: Equatable, Sendable {
        public var frame: CGRect
        public var columns: [AppearanceGuide.Line]
        public var rows: [AppearanceGuide.Line]
    }

    /// 実線で描く線。枠とグリッドの線をまとめ、重なる部分は1本にする。重ねて描くと、線が濃く太く見えるため。
    public private(set) var segments: [Segment] = []
    /// 破線で描く線。コンテナの画面の、直下の子の枠。実線と重なる部分は除き、実線だけを描く。
    public private(set) var dashedSegments: [Segment] = []
    /// グリッドの外側に見出しを出すグリッド。
    public private(set) var labeledGrids: [Grid] = []

    public init(guides: [AppearanceGuide], focus: AppearanceGuideFocus?) {
        var frames: [CGRect] = []
        var dashedFrames: [CGRect] = []
        var grids: [AppearanceGuide] = []
        switch focus {
        case .overview:
            grids = guides.filter { $0.kind == .grid }
            labeledGrids = grids.map { Grid(frame: $0.frame, columns: $0.columns, rows: $0.rows) }
        case .container(let path):
            // 直下の子の枠も破線で描く。子のあいだのすき間を決めるのに要るため。外枠と見分けられるよう、破線にする。
            frames = guides.filter { $0.tag == path }.map(\.frame)
            dashedFrames = guides.filter { $0.tag == path }.flatMap { $0.slots.map(\.frame) }
        case .child(let parent, _, _):
            frames = focus?.childSlots(in: guides).map(\.frame) ?? []
            grids = guides.filter { $0.tag == parent && $0.kind == .grid }
        case nil:
            break
        }
        var raw: [Segment] = []
        for frame in frames {
            raw += Self.edges(of: frame, xs: [frame.minX, frame.maxX], ys: [frame.minY, frame.maxY])
        }
        for grid in grids {
            let frame = grid.frame
            raw += Self.edges(
                of: frame,
                xs: [frame.minX, frame.maxX] + grid.columns.flatMap { [$0.start, $0.end] },
                ys: [frame.minY, frame.maxY] + grid.rows.flatMap { [$0.start, $0.end] }
            )
        }
        segments = Self.merged(raw)
        let dashed = Self.merged(dashedFrames.flatMap { Self.edges(of: $0, xs: [$0.minX, $0.maxX], ys: [$0.minY, $0.maxY]) })
        dashedSegments = dashed.flatMap { Self.subtracting(segments, from: $0) }
    }

    /// `segment`のうち、`solid`のどれにも重ならない部分。
    private static func subtracting(_ solid: [Segment], from segment: Segment) -> [Segment] {
        let tolerance: CGFloat = 0.01
        var pieces = [segment]
        for cover in solid where cover.axis == segment.axis && abs(cover.position - segment.position) <= tolerance {
            pieces = pieces.flatMap { piece -> [Segment] in
                guard cover.start < piece.end - tolerance, cover.end > piece.start + tolerance else { return [piece] }
                var result: [Segment] = []
                if cover.start > piece.start + tolerance {
                    var before = piece
                    before.end = cover.start
                    result.append(before)
                }
                if cover.end < piece.end - tolerance {
                    var after = piece
                    after.start = cover.end
                    result.append(after)
                }
                return result
            }
        }
        return pieces
    }

    /// `frame`の中を、`xs`の縦の線と`ys`の横の線で区切る線分。
    private static func edges(of frame: CGRect, xs: [CGFloat], ys: [CGFloat]) -> [Segment] {
        xs.map { Segment(axis: .vertical, position: $0, start: frame.minY, end: frame.maxY) }
            + ys.map { Segment(axis: .horizontal, position: $0, start: frame.minX, end: frame.maxX) }
    }

    /// 同じ向きで同じ位置の線分のうち、重なるか接するものを1本にする。
    private static func merged(_ segments: [Segment]) -> [Segment] {
        let tolerance: CGFloat = 0.01
        let sorted = segments.sorted { ($0.axis == .vertical ? 0 : 1, $0.position, $0.start) < ($1.axis == .vertical ? 0 : 1, $1.position, $1.start) }
        var result: [Segment] = []
        for segment in sorted {
            if var last = result.last, last.axis == segment.axis, abs(last.position - segment.position) <= tolerance, segment.start <= last.end + tolerance {
                last.end = max(last.end, segment.end)
                result[result.count - 1] = last
            } else {
                result.append(segment)
            }
        }
        return result
    }
}

/// コンテナの画面で、触っている項目が効く場所に出す印（docs/appearance.mdの「ガイド線」）。余白の帯と同じく塗って示す。
public enum AppearanceLayoutMark: Equatable, Sendable {
    /// 子のあいだのすき間。グリッドでは、列のあいだか行のあいだ。
    case gap(Gap)
    /// 子を揃える基準線。
    case alignment

    public enum Gap: Equatable, Sendable {
        /// 横並びと縦並びの「中のすき間」。グリッドでは「列のすき間」と同じ。
        case main
        case row
    }

    /// `path`のコンテナで、この印を塗る場所。0のすき間と線は、`minimumThickness`の太さで位置だけを示す。
    public func rects(in guides: [AppearanceGuide], path: [Int], minimumThickness: CGFloat) -> [CGRect] {
        guides.filter { $0.tag == path }.flatMap { guide in
            switch self {
            case .gap(let gap): Self.gaps(in: guide, gap: gap, minimumThickness: minimumThickness)
            case .alignment: Self.alignmentLines(in: guide, thickness: minimumThickness)
            }
        }
    }

    private static func gaps(in guide: AppearanceGuide, gap: Gap, minimumThickness: CGFloat) -> [CGRect] {
        let frame = guide.frame
        // 並んだ区間のあいだ。
        func between(_ spans: [(start: CGFloat, end: CGFloat)]) -> [(start: CGFloat, length: CGFloat)] {
            let sorted = spans.sorted { $0.start < $1.start }
            return zip(sorted, sorted.dropFirst()).map { upper, lower in
                let length = lower.start - upper.end
                return length >= minimumThickness ? (upper.end, length) : (upper.end + length / 2 - minimumThickness / 2, minimumThickness)
            }
        }
        let horizontal: Bool = switch (guide.kind, gap) {
        case (.horizontal, _): true
        case (.vertical, _): false
        case (.grid, .main): true
        case (.grid, .row): false
        }
        // 縦のすき間は、エンジンが字面の端どうしで取った区間をそのまま塗る。横のすき間は、枠どうしの間。
        let spaces: [(start: CGFloat, length: CGFloat)] = horizontal
            ? between(guide.kind == .grid ? guide.columns.map { ($0.start, $0.end) } : guide.slots.map { ($0.frame.minX, $0.frame.maxX) })
            : guide.verticalGaps.map { gap in
                let length = gap.end - gap.start
                return length >= minimumThickness ? (gap.start, length) : (gap.start + length / 2 - minimumThickness / 2, minimumThickness)
            }
        return spaces.map { space in
            horizontal
                ? CGRect(x: space.start, y: frame.minY, width: space.length, height: frame.height)
                : CGRect(x: frame.minX, y: space.start, width: frame.width, height: space.length)
        }
    }

    private static func alignmentLines(in guide: AppearanceGuide, thickness: CGFloat) -> [CGRect] {
        let frame = guide.frame
        return guide.alignmentLines.map { position in
            guide.kind == .vertical
                ? CGRect(x: position - thickness / 2, y: frame.minY, width: thickness, height: frame.height)
                : CGRect(x: frame.minX, y: position - thickness / 2, width: frame.width, height: thickness)
        }
    }
}
