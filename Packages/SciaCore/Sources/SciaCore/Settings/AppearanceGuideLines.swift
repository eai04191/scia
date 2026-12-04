public import CoreGraphics

/// プレビューに描く、1コンテナ分のガイド線。投稿と通知のプレビューで同じ描画方法を使うため、パーツは名前（`rawValue`）で保持する。
public typealias AppearanceGuide = StackLayoutGuide<String>

/// 「外観」の「投稿」および「通知」のプレビューでガイド線を描画する対象（docs/appearance.mdの「ガイド線」）。位置は元のレイアウトにおけるルートからの子要素インデックス列（`PartLayoutTree.path(of:)`）。
public enum AppearanceGuideFocus: Equatable, Sendable {
    /// トップ画面。グリッド線と列・行の見出しを描画する。
    case overview
    /// コンテナ指定時の画面。そのコンテナの外枠と、直下の子要素に割り当てられた領域の枠を描画する。
    case container([Int])
    /// 子要素指定時の画面。その子要素の枠を描画し、親がグリッドならグリッド線も描画する。パーツであればパーツ種別で、スペーサーであれば子要素のインデックスで識別する。
    case child(parent: [Int], part: String?, index: Int)

    /// ツリーの項目から決定する。配置されていないパーツの場合はnil。
    public init?<Part>(id: PartLayoutTree<Part>.ID, in tree: PartLayoutTree<Part>) {
        guard let path = tree.path(of: id) else { return nil }
        // インラインの子要素はテキストコンテナ内の文字フロー上にあり、レイアウト上の個別枠を持たない。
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

    /// 子要素に割り当てられた枠のうち、この対象に対応するものの配列。フィルター警告のように表示時に追加されたコンテナ（パスを持たない）内のパーツは、そのコンテナの枠で示す。
    public func childSlots(in guides: [AppearanceGuide]) -> [AppearanceGuide.Slot] {
        guard case .child(let parent, let part, let index) = self else { return [] }
        return guides.filter { $0.tag == parent }.flatMap(\.slots).filter { slot in
            if let part { return slot.content == .part(part) || slot.content == .box(nil) && slot.parts.contains(part) }
            return slot.index == index
        }
    }
}

/// プレビューに描くガイド線。画面ごとに必要な線のみを選択する。仕様はdocs/appearance.mdの「ガイド線」を参照。
public struct AppearanceGuideLines: Equatable, Sendable {
    /// 縦か横の線分。
    public struct Segment: Equatable, Sendable {
        public enum Axis: Equatable, Sendable {
            case vertical
            case horizontal
        }

        public var axis: Axis
        /// 垂直線ならx座標、水平線ならy座標。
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

    /// 実線で描画する線分。枠線とグリッド線を統合し、重複区間は1本にまとめる（重ねて描画すると線が太く濃く見えるため）。
    public private(set) var segments: [Segment] = []
    /// 破線で描画する線分。コンテナ画面における直下の子要素の枠。実線と重なる部分は除外し、実線のみを描画する。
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
            // 子要素間の間隔を把握できるよう直下の子要素の枠も描く。外枠と区別するため破線にする。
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

    /// `segment`のうち、`solid`のいずれとも重ならない区間。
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

    /// `frame`内を`xs`の垂直線と`ys`の水平線で区切る線分群。
    private static func edges(of frame: CGRect, xs: [CGFloat], ys: [CGFloat]) -> [Segment] {
        xs.map { Segment(axis: .vertical, position: $0, start: frame.minY, end: frame.maxY) }
            + ys.map { Segment(axis: .horizontal, position: $0, start: frame.minX, end: frame.maxX) }
    }

    /// 同じ軸・同じ位置にある線分のうち、重なるか接するものを1本に統合する。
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

/// コンテナ画面で、操作中の項目が作用する箇所に出すハイライト（docs/appearance.mdの「ガイド線」）。余白の領域と同じく塗りつぶして示す。
public enum AppearanceLayoutMark: Equatable, Sendable {
    /// 子要素間の間隔。グリッドでは列間または行間。
    case gap(Gap)
    /// 子要素を揃える基準線。
    case alignment
    /// テキストコンテナ内のインライン間隔。インラインの子要素はレイアウト上の個別枠を持たないため、ガイド線ではなくプレビュー側で文字間の領域を塗りつぶす。
    case inlineGap

    public enum Gap: Equatable, Sendable {
        /// 横並びと縦並びの「中の間隔」。グリッドでは「列の間隔」と同じ。
        case main
        case row
    }

    /// `path`のコンテナで、このハイライトを塗りつぶす領域。幅0の間隔や基準線は`minimumThickness`の太さで位置のみを示す。
    public func rects(in guides: [AppearanceGuide], path: [Int], minimumThickness: CGFloat) -> [CGRect] {
        guides.filter { $0.tag == path }.flatMap { guide in
            switch self {
            case .gap(let gap): Self.gaps(in: guide, gap: gap, minimumThickness: minimumThickness, parts: Self.partFrames(in: guides, under: path))
            case .alignment: Self.alignmentLines(in: guide, thickness: minimumThickness)
            case .inlineGap: [CGRect]()
            }
        }
    }

    /// グリッドで、`upper`と`lower`の列（行の間隔なら行）の境界をまたぐ子要素の枠。
    private static func spanningFrames(in guide: AppearanceGuide, gap: Gap, between upper: Int, and lower: Int) -> [CGRect] {
        guide.slots.compactMap { slot in
            guard let cell = slot.cell else { return nil }
            let (first, span) = gap == .main ? (cell.column, cell.columnSpan) : (cell.row, cell.rowSpan)
            return first <= upper && first + span - 1 >= lower ? slot.frame : nil
        }
    }

    /// `path`およびその配下のコンテナにおいて、パーツの枠がコンテナ枠の外側にはみ出した領域（アライメント基準から外れたアイコンなど）。
    /// 枠内のパーツ自体は除外する。縦方向の間隔はグリフの上下端基準で取るため、隣接するパーツの枠が間隔領域に重なる場合があるため。
    private static func partFrames(in guides: [AppearanceGuide], under path: [Int]) -> [CGRect] {
        guides.filter { $0.tag.starts(with: path) }.flatMap { guide in
            guide.slots.flatMap { slot -> [CGRect] in
                guard case .part = slot.content else { return [] }
                let inside = guide.frame
                let part = slot.drawnFrame ?? slot.frame
                // `CGRect`は負の幅・高さを正の値へ正規化するため、生成前の長さではみ出していない方向を除外する。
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
        // 幅0の間隔は`minimumThickness`の太さで位置のみを示す。
        func thickened(_ start: CGFloat, _ length: CGFloat) -> (start: CGFloat, length: CGFloat) {
            length >= minimumThickness ? (start, length) : (start + length / 2 - minimumThickness / 2, minimumThickness)
        }
        // 隣接する区間の間隔。グリッドでは両側の列番号または行番号も保持する。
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
        // 縦方向の間隔はレイアウトエンジンが算出した区間（縦並びはグリフ端同士、グリッドは行の枠同士）をそのまま塗り、横方向の間隔は枠同士の間を塗る。
        let rows = guide.rows.map(\.index).sorted()
        let spaces: [Space] = horizontal
            ? between(guide.kind == .grid ? guide.columns.map { ($0.start, $0.end, $0.index) } : guide.slots.map { ($0.frame.minX, $0.frame.maxX, nil) })
            : guide.verticalGaps.map { gap in
                let space = thickened(gap.start, gap.end - gap.start)
                let lower = guide.kind == .grid ? rows.first { $0 > gap.index } : nil
                return (space.start, space.length, lower.map { (gap.index, $0) })
            }
        // 境界をまたぐ子要素や、コンテナ枠からはみ出して間隔領域に重なるパーツの区間は間隔ではないため塗らない。またぐ子要素はその境界をまたぐものだけを対象とする。
        // 幅0の間隔を表す細い領域も同様に切り抜く。間隔の値によって矩形の数が変わると、値変更時のアニメーション補間ができなくなるため。
        return spaces.flatMap { space in
            let band = horizontal
                ? CGRect(x: space.start, y: frame.minY, width: space.length, height: frame.height)
                : CGRect(x: frame.minX, y: space.start, width: frame.width, height: space.length)
            let spanning = space.lines.map { spanningFrames(in: guide, gap: gap, between: $0.upper, and: $0.lower) } ?? []
            return cutting(band, by: spanning + parts, horizontal: horizontal)
        }
    }

    /// `band`から重なるパーツの区間を、領域の長手方向（横の間隔なら縦方向）に沿って切り抜いた矩形群。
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
