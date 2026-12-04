public import CoreGraphics

/// 列と行を持つコンテナ。子は並び順に、1行目の左のマスから右へ詰める。決まりはdocs/post-layout.mdの「グリッド」にある。
public struct StackLayoutGrid<Part: Hashable & Sendable>: Sendable {
    /// 列ごとの幅の決め方。
    public var columns: [StackLayoutChild<Part>.Length]
    public var columnSpacing: CGFloat
    public var rowSpacing: CGFloat
    /// 行の中の配置方法。
    public var alignment: StackLayoutStack<Part>.Alignment
    public var overflow: StackLayoutStack<Part>.Overflow
    public var children: [StackLayoutChild<Part>]
    /// 付けると、並べた結果にこのグリッドのガイド線を入れる。`StackLayoutStack.guideTag`と同じ。
    public var guideTag: [Int]?

    public init(columns: [StackLayoutChild<Part>.Length], columnSpacing: CGFloat = 0, rowSpacing: CGFloat = 0, alignment: StackLayoutStack<Part>.Alignment = .start, overflow: StackLayoutStack<Part>.Overflow = .clip, children: [StackLayoutChild<Part>]) {
        self.columns = columns
        self.columnSpacing = columnSpacing
        self.rowSpacing = rowSpacing
        self.alignment = alignment
        self.overflow = overflow
        self.children = children
    }

    /// 子を置いたマス。
    public struct Cell: Sendable, Equatable {
        public var row: Int
        public var column: Int
        public var rowSpan: Int
        public var columnSpan: Int

        func covers(row: Int) -> Bool { (self.row..<self.row + rowSpan).contains(row) }
        func covers(column: Int) -> Bool { (self.column..<self.column + columnSpan).contains(column) }
    }

    /// 子を並び順に詰めたマス。子の並びと同じ順に返す。出ていない子と空白もマスを取る。中身で置く場所を変えないため。
    public func placement() -> [Cell] {
        let columnCount = max(columns.count, 1)
        var occupied: Set<[Int]> = []
        var row = 0
        var column = 0
        return children.map { child in
            // 結合する行数は範囲を確かめずに読むので、子の数までにする。子の数より多い行は、どの子も埋めないため。
            let rowSpan = min(max(child.rowSpan, 1), max(children.count, 1))
            let columnSpan = min(max(child.columnSpan, 1), columnCount)
            while true {
                if column + columnSpan > columnCount {
                    row += 1
                    column = 0
                    continue
                }
                let free = (row..<row + rowSpan).allSatisfy { r in (column..<column + columnSpan).allSatisfy { !occupied.contains([r, $0]) } }
                if free { break }
                column += 1
            }
            let cell = Cell(row: row, column: column, rowSpan: rowSpan, columnSpan: columnSpan)
            for r in row..<row + rowSpan {
                for c in column..<column + columnSpan {
                    occupied.insert([r, c])
                }
            }
            column += columnSpan
            return cell
        }
    }
}

extension StackLayout {
    /// 出ている子と、そのマスと、測った結果と、左へはみ出させる幅と、測るときに広げた幅。
    private typealias GridItem<Part: Hashable & Sendable> = (index: Int, cell: StackLayoutGrid<Part>.Cell, result: StackLayoutResult<Part>)

    static func grid<Part>(_ grid: StackLayoutGrid<Part>, width: CGFloat, height: CGFloat?, measure: Measurer<Part>, replaying: Bool) -> StackLayoutResult<Part>? {
        let cells = grid.placement()
        // 子を測った結果を、子と幅ごとにキャッシュし、同じ幅では使い直す。
        var measuredChildren: [Int: [CGFloat: StackLayoutResult<Part>?]] = [:]
        // `remeasuring`は、同じ子を別の幅で測った後に、マスの幅で再計測するか。中の子要素は、キャッシュした結果を使う。入れ子で同じコンポーネントを同じ幅で測り直さないため。
        func measureChild(_ index: Int, width: CGFloat, remeasuring: Bool) -> StackLayoutResult<Part>? {
            if let cached = measuredChildren[index]?[width] { return cached }
            let result = layout(grid.children[index], width: width, height: nil, measure: measure, replaying: replaying || remeasuring)
            measuredChildren[index, default: [:]][width] = result
            return result
        }
        guard let (columnWidths, items) = gridColumns(grid, cells: cells, width: width, measure: measureChild) else { return nil }
        var columnX: [CGFloat] = []
        var x: CGFloat = 0
        for (column, columnWidth) in columnWidths.enumerated() {
            if column > 0, columnWidths[..<column].contains(where: { $0 != nil }), columnWidth != nil { x += grid.columnSpacing }
            columnX.append(x)
            x += columnWidth ?? 0
        }
        let totalWidth = x
        let cellWidth = { (cell: StackLayoutGrid<Part>.Cell) in gridCellWidth(cell, columnWidths: columnWidths, spacing: grid.columnSpacing) }
        let anchor = grid.alignment.anchor
        let rowCount = (cells.map { $0.row + $0.rowSpan }.max() ?? 0)
        // 行ごとの整列基準線、高さ、および行の上端から視覚上の上端・下端までの距離。
        // 整列の基準線と視覚上の上端は、その行から始まる子で決める。高さと視覚上の下端は、1行だけを取る子で決め、またぐ子は最後にまたいだ行に足す。
        var lines: [CGFloat] = Array(repeating: 0, count: rowCount)
        var heights: [CGFloat] = Array(repeating: 0, count: rowCount)
        var visualTops: [CGFloat] = Array(repeating: 0, count: rowCount)
        var bottomEdges: [CGFloat] = Array(repeating: 0, count: rowCount)
        for row in 0..<rowCount {
            let starting = items.filter { $0.cell.row == row }
            guard !starting.isEmpty else { continue }
            let line = starting.map { anchor($0.result.measure) }.max() ?? 0
            lines[row] = line
            visualTops[row] = starting.map { line - anchor($0.result.measure) + $0.result.measure.visualTop }.min() ?? 0
            for item in starting where item.cell.rowSpan == 1 {
                let top = line - anchor(item.result.measure)
                heights[row] = max(heights[row], top + item.result.measure.size.height)
                bottomEdges[row] = max(bottomEdges[row], top + item.result.measure.size.height - item.result.measure.visualBottom)
            }
        }
        // 出ている子がかかっていない行は、高さも間隔も取らない。
        let shownRows = (0..<rowCount).filter { row in items.contains { $0.cell.covers(row: row) } }
        func rowTops() -> [CGFloat] {
            var tops = Array(repeating: CGFloat(0), count: rowCount)
            var y: CGFloat = 0
            var previous: Int?
            for row in shownRows {
                if let previous { y += grid.rowSpacing - (heights[previous] - bottomEdges[previous]) - visualTops[row] }
                tops[row] = y
                y += heights[row]
                previous = row
            }
            return tops
        }
        func lastShownRow(of cell: StackLayoutGrid<Part>.Cell) -> Int {
            (cell.row..<cell.row + cell.rowSpan).last { shownRows.contains($0) } ?? cell.row
        }
        // 2つ以上の行をまたぐ子が収まらなければ、最後にまたいだ行を高くし、その行の視覚上の下端にも数える。
        var tops = rowTops()
        for item in items where item.cell.rowSpan > 1 {
            let lastRow = lastShownRow(of: item.cell)
            let top = tops[item.cell.row] + lines[item.cell.row] - anchor(item.result.measure) - tops[lastRow]
            let bottom = top + item.result.measure.size.height
            if bottom > heights[lastRow] + 0.5 || bottom - item.result.measure.visualBottom > bottomEdges[lastRow] + 0.5 {
                heights[lastRow] = max(heights[lastRow], bottom)
                bottomEdges[lastRow] = max(bottomEdges[lastRow], bottom - item.result.measure.visualBottom)
                tops = rowTops()
            }
        }
        // 最後にまたいだ行の下端まで伸ばすコンテナは、縦並びで伸ばしたコンテナと同じく、枠の下端を視覚上の下端にする。伸ばしたコンテナは中身を寄せた分だけ視覚上の端が動くため。
        var stretchedRows = Set<Int>()
        for item in items where grid.children[item.index].node.isBox {
            let lastRow = lastShownRow(of: item.cell)
            let top = tops[item.cell.row] + lines[item.cell.row] - anchor(item.result.measure)
            if tops[lastRow] + heights[lastRow] - top > item.result.measure.size.height + 0.5 { stretchedRows.insert(lastRow) }
        }
        if !stretchedRows.isEmpty {
            for row in stretchedRows { bottomEdges[row] = heights[row] }
            tops = rowTops()
        }
        var frames: [Part: CGRect] = [:]
        var overflows: [Part: StackLayoutOverflow] = [:]
        var guides: [StackLayoutGuide<Part>] = []
        var slotGuides: [StackLayoutGuide<Part>.Slot] = []
        for item in items {
            let child = grid.children[item.index]
            let top = tops[item.cell.row] + lines[item.cell.row] - anchor(item.result.measure)
            var result = item.result
            // コンテナは、最後にまたいだ行の下端まで伸ばす。測ったときと同じ幅で並べ直し、伸ばすのは高さだけにする。
            if child.node.isBox {
                let lastRow = lastShownRow(of: item.cell)
                let target = tops[lastRow] + heights[lastRow] - top
                if target > result.measure.size.height + 0.5,
                   let stretched = layout(child, width: cellWidth(item.cell), height: target, measure: measure, replaying: true) {
                    result = stretched
                }
            }
            let placed = fittingBox(result, of: child, slot: cellWidth(item.cell)).offsetBy(dx: columnX[item.cell.column], dy: top)
            frames.merge(placed.frames) { $1 }
            overflows.merge(placed.overflows) { $1 }
            if !placed.guides.isEmpty { guides += placed.guides }
            if grid.guideTag != nil {
                let lastRow = lastShownRow(of: item.cell)
                let slotTop = tops[item.cell.row]
                slotGuides.append(.init(
                    frame: CGRect(x: columnX[item.cell.column], y: slotTop, width: cellWidth(item.cell), height: tops[lastRow] + heights[lastRow] - slotTop),
                    content: StackLayoutGuide.content(of: child.node), index: item.index, cell: item.cell, parts: StackLayoutGuide.untaggedParts(of: child.node)
                ))
            }
        }
        guard let firstRow = shownRows.first else { return nil }
        let lastRow = shownRows.last ?? firstRow
        let totalHeight = max(tops[lastRow] + heights[lastRow], height ?? 0)
        let firstItems = items.filter { $0.cell.row == firstRow }.sorted { $0.cell.column < $1.cell.column }
        // 外へ返す上端の基準は、行の中の揃え方によらず、最初の行の子の上端の基準のうち上にあるものにする（docs/post-layout.mdの「グリッド」）。
        let alignmentTop = firstItems.map { tops[firstRow] + lines[firstRow] - anchor($0.result.measure) + $0.result.measure.resolvedAlignmentTop }.min() ?? tops[firstRow]
        let measured = StackLayoutMeasure(
            size: CGSize(width: totalWidth, height: totalHeight),
            visualTop: tops[firstRow] + visualTops[firstRow],
            visualBottom: totalHeight - (tops[lastRow] + bottomEdges[lastRow]),
            firstBaseline: firstItems.lazy.compactMap { item in item.result.measure.firstBaseline.map { tops[firstRow] + lines[firstRow] - anchor(item.result.measure) + $0 } }.first,
            alignmentTop: alignmentTop
        )
        if let tag = grid.guideTag {
            // スペーサーは計測しないので`items`には含まれないが、子として配置したマスなので、行と列が表示されていればフレームを返す。
            for (index, child) in grid.children.enumerated() where isSpacer(child.node) {
                let cell = cells[index]
                let lastRow = lastShownRow(of: cell)
                guard shownRows.contains(cell.row), let width = columnWidths[cell.column] else { continue }
                slotGuides.append(.init(
                    frame: CGRect(x: columnX[cell.column], y: tops[cell.row], width: max(cellWidth(cell), width), height: tops[lastRow] + heights[lastRow] - tops[cell.row]),
                    content: .spacer, index: index, cell: cell
                ))
            }
            let columns = columnWidths.enumerated().compactMap { column, columnWidth in
                columnWidth.map { StackLayoutGuide<Part>.Line(index: column, start: columnX[column], end: columnX[column] + $0) }
            }
            let rows = shownRows.map { StackLayoutGuide<Part>.Line(index: $0, start: tops[$0], end: tops[$0] + heights[$0]) }
            var guide = StackLayoutGuide(tag: tag, kind: .grid, frame: CGRect(x: 0, y: 0, width: width, height: totalHeight), slots: slotGuides, columns: columns, rows: rows)
            guide.alignmentLines = shownRows.map { tops[$0] + lines[$0] }
            // 行の間隔は字面の端どうしで取るが、示すのは行のフレームどうしのあいだにする。字面の端までにすると、配置方法によって下がった子の上のような、行の中まで含むため。
            guide.verticalGaps = zip(shownRows, shownRows.dropFirst()).map { upper, lower in
                StackLayoutGuide<Part>.Line(index: upper, start: tops[upper] + heights[upper], end: tops[lower])
            }
            guides.insert(guide, at: 0)
        }
        return StackLayoutResult(measure: measured, frames: frames, overflows: overflows, guides: guides)
    }

    private static func isSpacer<Part>(_ node: StackLayoutNode<Part>) -> Bool {
        if case .spacer = node { true } else { false }
    }

    private static func gridCellWidth<Part>(_ cell: StackLayoutGrid<Part>.Cell, columnWidths: [CGFloat?], spacing: CGFloat) -> CGFloat {
        let shown = (cell.column..<cell.column + cell.columnSpan).compactMap { columnWidths[$0] }
        return shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
    }

    /// 列の幅と、出ている子をマスの幅で測った結果。出ている子のない列の幅はnil。
    /// 中身に合わせる列は、1列だけを取る子を、ほかの出ている列の固定値と間隔を除いた幅で測り、いちばん広い幅にする。余りを使う列は残りを等分する。
    /// ほかの子は、決まった列の幅で一度だけ測る。中身に合わせる列で先に測った子は、測った幅がマスの幅と同じか、単体のパーツであり、マスに収まっていれば再利用する。
    /// グリッドを入れ子にしたときに、同じコンポーネントを入れ子の深さに対して指数関数的な回数だけ測らないようにするため。
    /// 出ている列は測るまで分からないので、まず中身のある列が出ているものとして決め、外れた列があれば決め直す。
    private static func gridColumns<Part>(_ grid: StackLayoutGrid<Part>, cells: [StackLayoutGrid<Part>.Cell], width: CGFloat, measure: (Int, CGFloat, Bool) -> StackLayoutResult<Part>?) -> (widths: [CGFloat?], items: [GridItem<Part>])? {
        let columnCount = grid.columns.count
        guard columnCount > 0 else { return nil }
        let measurable = grid.children.indices.filter { !isSpacer(grid.children[$0].node) }
        var shown = Set<Int>()
        for index in measurable {
            for column in cells[index].column..<cells[index].column + cells[index].columnSpan { shown.insert(column) }
        }
        for _ in 0...columnCount {
            guard !shown.isEmpty else { return nil }
            let fixed = shown.reduce(CGFloat(0)) { total, column in
                if case .fixed(let value) = grid.columns[column] { total + value } else { total }
            }
            let gaps = grid.columnSpacing * CGFloat(max(shown.count - 1, 0))
            let proposal = max(width - fixed - gaps, 0)
            var widths: [CGFloat?] = Array(repeating: nil, count: columnCount)
            for column in shown {
                switch grid.columns[column] {
                case .fixed(let value): widths[column] = value
                case .fit: widths[column] = 0
                case .fill: widths[column] = 0
                }
            }
            for index in measurable {
                let cell = cells[index]
                guard cell.columnSpan == 1, case .fit = grid.columns[cell.column], let result = measure(index, proposal, false) else { continue }
                widths[cell.column] = max(widths[cell.column] ?? 0, min(result.measure.size.width, proposal))
            }
            let fills = shown.filter { if case .fill = grid.columns[$0] { true } else { false } }
            if !fills.isEmpty {
                let used = widths.compactMap(\.self).reduce(0, +) + gaps
                let share = max(width - used, 0) / CGFloat(fills.count)
                for column in fills { widths[column] = share }
            }
            var items: [GridItem<Part>] = []
            for index in measurable {
                let cell = cells[index]
                let cellWidth = gridCellWidth(cell, columnWidths: widths, spacing: grid.columnSpacing)
                let fitted: StackLayoutResult<Part>?
                // コンテナは、マスの幅で測った結果だけを使う。広い幅で測ったコンテナは、その幅で中身を寄せていて、幅が同じでもマスの外に中身が残るため。
                let measuredEarly = if cell.columnSpan == 1, case .fit = grid.columns[cell.column] { true } else { false }
                if cell.columnSpan == 1, case .fit = grid.columns[cell.column], let early = measure(index, proposal, false),
                   grid.children[index].node.isBox ? abs(proposal - cellWidth) < 0.5 : early.measure.size.width <= cellWidth + 0.5 {
                    fitted = early
                } else {
                    fitted = measure(index, cellWidth, measuredEarly)
                }
                guard let result = fitted else { continue }
                items.append((index, cell, result))
            }
            var actual = Set<Int>()
            for item in items {
                for column in item.cell.column..<item.cell.column + item.cell.columnSpan { actual.insert(column) }
            }
            if actual == shown {
                guard !items.isEmpty else { return nil }
                return (widths, items)
            }
            shown = actual
        }
        return nil
    }
}
