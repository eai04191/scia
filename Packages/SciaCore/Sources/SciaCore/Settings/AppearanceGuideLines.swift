public import CoreGraphics

/// 見本に描くガイド線の、1つのコンテナの分。投稿と通知の見本で同じ描き方を使うため、部品は名前（`rawValue`）で持つ。
public typealias AppearanceGuide = StackLayoutGuide<String>

/// 「外観」の「投稿」と「外観」の「通知」の見本でガイド線を描く対象（docs/appearance.mdの「ガイド線」）。位置は、元のレイアウトでのルートからの子の番号の並び（`PartLayoutTree.path(of:)`）。
public enum AppearanceGuideFocus: Equatable, Sendable {
    /// トップの画面。グリッドの線と、列と行の見出しを描く。
    case overview
    /// コンテナの指定の画面。そのコンテナの外枠と、直下の子に割り当てた枠を描く。
    case container([Int])
    /// 子の指定の画面。その子の枠を描き、親がグリッドならグリッドの線も描く。部品なら部品で、空白なら子の番号で見分ける。
    case child(parent: [Int], part: String?, index: Int)

    /// ツリーの項目から決める。置いていない部品ではnil。
    public init?<Part>(id: PartLayoutTree<Part>.ID, in tree: PartLayoutTree<Part>) {
        guard let path = tree.path(of: id) else { return nil }
        // インラインの子は、文字のコンテナの文字の流れの中にあり、並べ方の枠を持たない。
        if let location = tree.location(of: id), tree.item(location.parent)?.isTextContainer == true { return nil }
        switch id {
        case .text, .unavailable:
            return nil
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

    /// 実線で描く線。枠とグリッドの線をまとめ、重なる部分は1本にする。重ねて描くと、線が太く濃く見えるため。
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
            // 直下の子の枠も破線で描く。子のあいだの間隔を決めるのに要るため。外枠と見分けられるよう、破線にする。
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

/// コンテナの画面で、触っている項目が効く場所に出すハイライト（docs/appearance.mdの「ガイド線」）。余白の帯と同じく塗って示す。
public enum AppearanceLayoutMark: Equatable, Sendable {
    /// 子のあいだの間隔。グリッドでは、列のあいだか行のあいだ。
    case gap(Gap)
    /// 子を揃える基準線。
    case alignment
    /// 文字のコンテナのインラインの間隔。インラインの子は並べ方の枠を持たないので、ガイド線からは塗らず、見本が文字の中の間隔の枠から塗る。
    case inlineGap

    public enum Gap: Equatable, Sendable {
        /// 横並びと縦並びの「中の間隔」。グリッドでは「列の間隔」と同じ。
        case main
        case row
    }

    /// `path`のコンテナで、このハイライトを塗る場所。0の間隔と線は、`minimumThickness`の太さで位置だけを示す。
    public func rects(in guides: [AppearanceGuide], path: [Int], minimumThickness: CGFloat) -> [CGRect] {
        guides.filter { $0.tag == path }.flatMap { guide in
            switch self {
            case .gap(let gap): Self.gaps(in: guide, gap: gap, minimumThickness: minimumThickness, parts: Self.partFrames(in: guides, under: path))
            case .alignment: Self.alignmentLines(in: guide, thickness: minimumThickness)
            case .inlineGap: [CGRect]()
            }
        }
    }

    /// グリッドで、`upper`と`lower`の列（行の間隔なら行）の境をまたぐ子の枠。
    private static func spanningFrames(in guide: AppearanceGuide, gap: Gap, between upper: Int, and lower: Int) -> [CGRect] {
        guide.slots.compactMap { slot in
            guard let cell = slot.cell else { return nil }
            let (first, span) = gap == .main ? (cell.column, cell.columnSpan) : (cell.row, cell.rowSpan)
            return first <= upper && first + span - 1 >= lower ? slot.frame : nil
        }
    }

    /// `path`のコンテナとその中のコンテナで、部品の枠がそのコンテナの枠の外へはみ出した部分。揃える基準から外したアイコンなど。
    /// 枠の中の部品は使わない。縦の間隔は字面の端どうしで取るので、となりの部品の枠が帯にかかるため。
    private static func partFrames(in guides: [AppearanceGuide], under path: [Int]) -> [CGRect] {
        guides.filter { $0.tag.starts(with: path) }.flatMap { guide in
            guide.slots.flatMap { slot -> [CGRect] in
                guard case .part = slot.content else { return [] }
                let inside = guide.frame
                let part = slot.drawnFrame ?? slot.frame
                // `CGRect`は負の幅を正に直すので、作る前の長さで、はみ出していない向きを外す。
                let outside: [(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)] = [
                    (part.minX, part.minY, min(part.maxX, inside.minX) - part.minX, part.height),
                    (max(part.minX, inside.maxX), part.minY, part.maxX - max(part.minX, inside.maxX), part.height),
                    (part.minX, part.minY, part.width, min(part.maxY, inside.minY) - part.minY),
                    (part.minX, max(part.minY, inside.maxY), part.width, part.maxY - max(part.minY, inside.maxY)),
                ]
                return outside.filter { $0.width > 0 && $0.height > 0 }.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            }
        }
    }

    private static func gaps(in guide: AppearanceGuide, gap: Gap, minimumThickness: CGFloat, parts: [CGRect]) -> [CGRect] {
        let frame = guide.frame
        // 0の間隔は、`minimumThickness`の太さで位置だけを示す。
        func thickened(_ start: CGFloat, _ length: CGFloat) -> (start: CGFloat, length: CGFloat) {
            length >= minimumThickness ? (start, length) : (start + length / 2 - minimumThickness / 2, minimumThickness)
        }
        // 並んだ区間のあいだ。グリッドでは、両側の列か行の番号も添える。
        typealias Space = (start: CGFloat, length: CGFloat, lines: (upper: Int, lower: Int)?)
        func between(_ spans: [(start: CGFloat, end: CGFloat, index: Int?)]) -> [Space] {
            let sorted = spans.sorted { $0.start < $1.start }
            return zip(sorted, sorted.dropFirst()).map { upper, lower in
                let space = thickened(upper.end, lower.start - upper.end)
                return (space.start, space.length, upper.index.flatMap { u in lower.index.map { (u, $0) } })
            }
        }
        let horizontal: Bool = switch (guide.kind, gap) {
        case (.horizontal, _): true
        case (.vertical, _): false
        case (.grid, .main): true
        case (.grid, .row): false
        }
        // 縦の間隔は、エンジンが残した区間（縦並びは字面の端どうし、グリッドは行の枠どうし）をそのまま塗る。横の間隔は、枠どうしの間。
        let rows = guide.rows.map(\.index).sorted()
        let spaces: [Space] = horizontal
            ? between(guide.kind == .grid ? guide.columns.map { ($0.start, $0.end, $0.index) } : guide.slots.map { ($0.frame.minX, $0.frame.maxX, nil) })
            : guide.verticalGaps.map { gap in
                let space = thickened(gap.start, gap.end - gap.start)
                let lower = guide.kind == .grid ? rows.first { $0 > gap.index } : nil
                return (space.start, space.length, lower.map { (gap.index, $0) })
            }
        // またぐ子や、コンテナの枠からはみ出して間隔に載った部品の区間は、間隔ではないので塗らない。またぐ子は、その境をまたぐものだけを使う。
        // 0の間隔の細い帯も同じく抜く。間隔の値で帯の本数が変わると、値を変えたときの動きで補えないため。
        return spaces.flatMap { space in
            let band = horizontal
                ? CGRect(x: space.start, y: frame.minY, width: space.length, height: frame.height)
                : CGRect(x: frame.minX, y: space.start, width: frame.width, height: space.length)
            let spanning = space.lines.map { spanningFrames(in: guide, gap: gap, between: $0.upper, and: $0.lower) } ?? []
            return cutting(band, by: spanning + parts, horizontal: horizontal)
        }
    }

    /// `band`から、重なる部品の区間を、帯の長い向き（横の間隔なら縦）に沿って抜いた帯。
    private static func cutting(_ band: CGRect, by parts: [CGRect], horizontal: Bool) -> [CGRect] {
        let cuts = parts.map { band.intersection($0) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
            .map { horizontal ? ($0.minY, $0.maxY) : ($0.minX, $0.maxX) }
            .sorted { $0.0 < $1.0 }
        var pieces: [CGRect] = []
        var start = horizontal ? band.minY : band.minX
        for (cutStart, cutEnd) in cuts {
            if cutStart > start {
                pieces.append(horizontal
                    ? CGRect(x: band.minX, y: start, width: band.width, height: cutStart - start)
                    : CGRect(x: start, y: band.minY, width: cutStart - start, height: band.height))
            }
            start = max(start, cutEnd)
        }
        let end = horizontal ? band.maxY : band.maxX
        if end > start {
            pieces.append(horizontal
                ? CGRect(x: band.minX, y: start, width: band.width, height: end - start)
                : CGRect(x: start, y: band.minY, width: end - start, height: band.height))
        }
        return pieces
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
