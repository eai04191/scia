import CoreGraphics
import Testing
@testable import SciaCore

/// プレビューのガイド線（docs/appearance.mdの「ガイド線」）を描画するために、レイアウトエンジンが返すコンテナとスロットのフレーム。
struct StackLayoutGuideTests {
    private typealias Node = StackLayoutNode<PostLayoutPart>

    private static func measure(_ part: PostLayoutPart, _ width: CGFloat) -> StackLayoutMeasure? {
        switch part {
        case .avatar: StackLayoutMeasure(size: CGSize(width: 40, height: 40))
        case .name: StackLayoutMeasure(size: CGSize(width: min(width, 50), height: 20))
        case .time: StackLayoutMeasure(size: CGSize(width: min(width, 30), height: 20))
        case .body: StackLayoutMeasure(size: CGSize(width: width, height: 60))
        case .contextText: StackLayoutMeasure(size: CGSize(width: min(width, 60), height: 16))
        default: nil
        }
    }

    /// タイムラインの行のように`guideTag`を付けなければ、ガイドを生成しない。
    @Test func untaggedLayoutHasNoGuides() throws {
        let node = PostLayout.standard.stackNode { CGFloat($0.value()) }
        let result = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        #expect(result.guides.isEmpty)
    }

    /// 横並びの「余りを使う」子要素のフレームは、中身より広く、残りの幅をすべて占める。コンテナのフレームは親が割り当てた幅になる。
    @Test func fillSlotIsWiderThanContent() throws {
        var stack = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 300, measure: Self.measure))
        let guide = try #require(result.guides.first)
        #expect(guide.frame == CGRect(x: 0, y: 0, width: 300, height: 20))
        #expect(guide.slots.map(\.content) == [.part(.name), .part(.time)])
        #expect(guide.slots[0].frame.width == 262)
        #expect(try #require(result.frames[.name]).width == 50)
        #expect(guide.slots[1].frame.minX == 270)
    }

    /// 横並びでは、子要素を揃えた基準線の位置を記録する。中央揃えなら最も高い子要素の中央、下揃えなら下端になる。
    @Test(arguments: [(StackLayoutStack<PostLayoutPart>.Alignment.center, CGFloat(20)), (.end, 40), (.start, 0)])
    func horizontalStackRecordsAlignmentLine(alignment: StackLayoutStack<PostLayoutPart>.Alignment, line: CGFloat) throws {
        var stack = StackLayoutStack<PostLayoutPart>(axis: .horizontal, alignment: alignment, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 300, measure: Self.measure))
        #expect(result.guides.first?.alignmentLines == [line])
    }

    /// 縦並びでは、子要素を揃えた横方向の位置を記録する。
    @Test func verticalStackRecordsAlignmentLine() throws {
        var stack = StackLayoutStack<PostLayoutPart>(axis: .vertical, alignment: .center, children: [
            StackLayoutChild(.part(.name), length: .fit),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 300, measure: Self.measure))
        #expect(result.guides.first?.alignmentLines == [150])
    }

    /// 字面の上下に余白があるテキストの計測値。
    private static func textMeasure(_ part: PostLayoutPart, _ width: CGFloat) -> StackLayoutMeasure? {
        StackLayoutMeasure(size: CGSize(width: min(width, 50), height: 20), visualTop: 4, visualBottom: 4)
    }

    /// 縦並びの間隔は、字面の端同士の区間を記録する。レイアウトエンジンは間隔を字面の端同士で取るため、フレーム同士の間隔とは異なる。
    @Test func verticalGapsAreBetweenGlyphEdges() throws {
        var stack = StackLayoutStack<PostLayoutPart>(axis: .vertical, children: [
            StackLayoutChild(.part(.name), length: .fit),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 200, measure: Self.textMeasure))
        let gap = try #require(result.guides.first?.verticalGaps.first)
        #expect(gap.end - gap.start == 8)
        #expect(gap.start == 16)
    }

    /// グリッドの行間隔は、行のフレーム同士の間だけを記録する。文字の上端揃えで下に下がったアバター上部の余白は、行の内部なので含めない。
    @Test func gridRowGapIsBetweenRows() throws {
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], rowSpacing: 8, alignment: .textTop, children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.time)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 200) { part, width in
            part == .avatar ? StackLayoutMeasure(size: CGSize(width: 40, height: 40)) : Self.textMeasure(part, width)
        })
        let guide = try #require(result.guides.first)
        let rows = guide.rows.sorted { $0.index < $1.index }
        try #require(rows.count == 2)
        let gap = try #require(guide.verticalGaps.first)
        #expect(gap.start == rows[0].end)
        #expect(gap.end == rows[1].start)
        let avatar = try #require(result.frames[.avatar])
        #expect(gap.end < avatar.minY)
    }

    /// 中央寄せの横並びをグリッドのセルに置いても、外枠はセル内に収まる。「整列の基準にしない」子要素のフレームは、残りの最初の子要素の左に配置する。
    @Test func centeredRowWithExcludedChildStaysInCell() throws {
        var row = StackLayoutStack<PostLayoutPart>(axis: .horizontal, justification: .center, overflow: .visible, children: [
            StackLayoutChild(.part(.contextText), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ])
        row.guideTag = [1]
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], children: [
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.stack(row)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 300, measure: Self.measure))
        let guide = try #require(result.guides.first { $0.tag == [1] })
        #expect(guide.frame.minX == 40)
        #expect(guide.frame.width == 260)
        let name = try #require(result.frames[.name])
        #expect(name.midX == 170)
        let excluded = try #require(guide.slots.first { $0.index == 0 })
        #expect(excluded.frame.maxX == name.minX - 4)
    }

    /// 「中身に合わせる」指定の子コンテナは、計測時に残りの幅を渡されても、外枠には親から割り当てられた幅を使う。
    @Test func fitContainerFrameIsTheAssignedSlot() throws {
        var time = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [StackLayoutChild(.part(.time), length: .fit)])
        time.guideTag = [1]
        var stack = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.stack(time), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 300, measure: Self.measure))
        let inner = try #require(result.guides.first { $0.tag == [1] })
        #expect(inner.frame == CGRect(x: 270, y: 0, width: 30, height: 20))
    }

    /// 「中身に合わせる」指定の子コンテナ内にネストされたコンテナも、親から割り当てられた幅を超えてフレームを広げない。
    /// 計測時に渡された残りの幅いっぱいで配置したフレームが残ると、ガイド線が投稿の外まで伸びてしまうため。
    @Test func nestedContainerInsideFitContainerStaysInSlot() throws {
        var inner = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [StackLayoutChild(.part(.time), length: .fit)])
        inner.guideTag = [1, 0]
        var wrapper = StackLayoutStack<PostLayoutPart>(axis: .vertical, children: [StackLayoutChild(.stack(inner), length: .fit)])
        wrapper.guideTag = [1]
        var root = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.stack(wrapper), length: .fit, spacingBefore: 8),
        ])
        root.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(root), width: 300, measure: Self.measure))
        let rootFrame = try #require(result.guides.first { $0.tag == [] }?.frame)
        for guide in result.guides {
            #expect(guide.frame.maxX <= rootFrame.maxX + 0.5, "\(guide.tag): \(guide.frame)")
            for slot in guide.slots {
                #expect(slot.frame.maxX <= rootFrame.maxX + 0.5, "\(guide.tag): \(slot.frame)")
            }
        }
        #expect(result.guides.first { $0.tag == [1, 0] }?.frame.width == 30)
    }

    /// 左端の基準にしない子要素を左へはみ出させて配置したコンテナのフレームは、祖先の幅に収めるときも、はみ出させた分を残す。
    @Test func hangingChildSlotSurvivesAncestorClip() throws {
        var row = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.contextText), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ])
        row.guideTag = [1, 0]
        var column = StackLayoutStack<PostLayoutPart>(axis: .vertical, overflow: .visible, children: [StackLayoutChild(.stack(row))])
        column.guideTag = [1]
        var root = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(.stack(column), length: .fill, spacingBefore: 80),
        ])
        root.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(root), width: 300, measure: Self.measure))
        let context = try #require(result.frames[.contextText])
        let slot = try #require(result.guides.first { $0.tag == [1, 0] }?.slots.first { $0.content == .part(.contextText) })
        #expect(slot.frame.width == context.width)
        #expect(slot.frame.minX == context.minX)
    }

    /// グリッドは、各列・各行の境界と、子要素を配置したセルの情報を返す。ネストされたコンテナのガイドは、外側のコンテナの座標系に変換する。
    @Test func gridReturnsColumnsRowsAndNestedGuides() throws {
        var names = StackLayoutStack<PostLayoutPart>(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fit),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 4),
        ])
        names.guideTag = [1]
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], columnSpacing: 10, rowSpacing: 6, children: [
            StackLayoutChild(.part(.avatar), rowSpan: 2),
            StackLayoutChild(.stack(names)),
            StackLayoutChild(.part(.body)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 300, measure: Self.measure))
        #expect(result.guides.map(\.tag) == [[], [1]])
        let outer = result.guides[0]
        #expect(outer.kind == .grid)
        #expect(outer.columns.map { [CGFloat($0.index), $0.start, $0.end] } == [[0, 0, 40], [1, 50, 300]])
        #expect(outer.rows.map { [CGFloat($0.index), $0.start, $0.end] } == [[0, 0, 20], [1, 26, 86]])
        #expect(outer.slots.map(\.cell?.row) == [0, 0, 1])
        #expect(outer.slots[1].content == .box([1]))
        let inner = result.guides[1]
        #expect(inner.frame == CGRect(x: 50, y: 0, width: 250, height: 20))
        #expect(inner.slots.map(\.frame.minX) == [50, 104])
    }

    /// 投稿の表示状態によって子要素が非表示になっても、残ったコンテナは元のパスを保持し、編集画面のツリーの項目と対応付く。
    @Test func tagsSurviveRemovalAndMatchTreePaths() throws {
        let layout = PostLayout.standard
        let tree = PostLayoutTree(layout)
        let tagged = layout.taggingGuides().removing([.contextText, .contextSymbol, .contextAvatar])
        let result = try #require(StackLayout.layout(tagged.stackNode { CGFloat($0.value()) }, width: 320, measure: Self.measure))
        #expect(!result.guides.isEmpty)
        let boxPaths = Set(Self.boxIDs(in: tree.root).compactMap { tree.path(of: $0) })
        for guide in result.guides {
            #expect(boxPaths.contains(guide.tag), "\(guide.tag)")
        }
        #expect(tree.path(of: tree.root.id) == [])
    }

    /// フィルターの警告を配置しないレイアウトでは、表示時に本文と警告を縦並びコンテナで包む。この追加コンテナはパスを持たないため、そのスロットが中の部品情報を保持する。
    @Test func addedContainerSlotKnowsItsParts() throws {
        let layout = PostLayout(root: .grid(PostLayout.Grid(columns: [.fit, .fill], children: [.part(.avatar), .part(.body)])))
        let shown = layout.taggingGuides().ensuringFilterWarning()
        let result = try #require(StackLayout.layout(shown.stackNode { CGFloat($0.value()) }, width: 320, measure: Self.measure))
        let root = try #require(result.guides.first { $0.tag == [] })
        let wrapped = try #require(root.slots.first { $0.content == .box(nil) })
        #expect(wrapped.parts.contains(.body))
    }

    /// グリッドのスペーサーは計測しないが、行と列が存在すれば配置されたセルのフレームを返す。編集画面でスペーサーの設定画面を開いたときに不透明度を上げるため。
    @Test func gridSpacerHasSlot() throws {
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], columnSpacing: 10, children: [
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.spacer),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.body)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 300, measure: Self.measure))
        let slots = try #require(result.guides.first?.slots)
        let spacer = try #require(slots.first { $0.index == 1 })
        let body = try #require(slots.first { $0.content == .part(.body) })
        #expect(spacer.content == .spacer)
        #expect(spacer.cell?.column == 1)
        #expect(spacer.frame.minX == body.frame.minX)
        #expect(spacer.frame.width == body.frame.width)
    }

    private static func boxIDs(in item: PostLayoutTree.Item) -> [PostLayoutTree.ID] {
        (item.box != nil ? [item.id] : []) + item.children.flatMap(boxIDs(in:))
    }
}
