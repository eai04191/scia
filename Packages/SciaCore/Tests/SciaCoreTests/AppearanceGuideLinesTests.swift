import CoreGraphics
import Testing
@testable import SciaCore

struct AppearanceGuideLinesTests {
    private typealias Guide = AppearanceGuide

    /// ルートのグリッド（2列2行、列と行のあいだにすき間）と、B1に置いた横並び（名前とハンドル）。
    private let guides: [Guide] = [
        Guide(
            tag: [],
            kind: .grid,
            frame: CGRect(x: 0, y: 0, width: 100, height: 60),
            slots: [
                .init(frame: CGRect(x: 0, y: 30, width: 20, height: 30), content: .part("avatar"), index: 0),
                .init(frame: CGRect(x: 24, y: 0, width: 76, height: 26), content: .box([1]), index: 1),
            ],
            columns: [.init(index: 0, start: 0, end: 20), .init(index: 1, start: 24, end: 100)],
            rows: [.init(index: 0, start: 0, end: 26), .init(index: 1, start: 30, end: 60)]
        ),
        Guide(
            tag: [1],
            kind: .horizontal,
            frame: CGRect(x: 24, y: 0, width: 76, height: 26),
            slots: [
                .init(frame: CGRect(x: 24, y: 0, width: 40, height: 26), content: .part("name"), index: 0),
                .init(frame: CGRect(x: 64, y: 0, width: 36, height: 26), content: .part("handle"), index: 1),
            ]
        ),
    ]

    private typealias Segment = AppearanceGuideLines.Segment

    /// 縦の線のxと、横の線のy。
    private func positions(_ lines: AppearanceGuideLines) -> (xs: [CGFloat], ys: [CGFloat]) {
        (lines.segments.filter { $0.axis == .vertical }.map(\.position), lines.segments.filter { $0.axis == .horizontal }.map(\.position))
    }

    /// トップの画面は、グリッドの線と見出しだけを描き、枠は描かない。外枠と列の境目の同じ位置の線は1本にする。
    @Test func overviewDrawsOnlyGrids() {
        let lines = AppearanceGuideLines(guides: guides, focus: .overview)
        #expect(positions(lines).xs == [0, 20, 24, 100])
        #expect(positions(lines).ys == [0, 26, 30, 60])
        #expect(lines.labeledGrids.count == 1)
    }

    /// コンテナの画面は、そのコンテナの外枠を実線で、直下の子の枠を破線で描く。外枠と重なる子の辺は、実線だけにする。
    @Test func containerDrawsItsFrameAndDashedChildren() {
        let lines = AppearanceGuideLines(guides: guides, focus: .container([1]))
        #expect(lines.segments == [
            Segment(axis: .vertical, position: 24, start: 0, end: 26),
            Segment(axis: .vertical, position: 100, start: 0, end: 26),
            Segment(axis: .horizontal, position: 0, start: 24, end: 100),
            Segment(axis: .horizontal, position: 26, start: 24, end: 100),
        ])
        #expect(lines.dashedSegments == [Segment(axis: .vertical, position: 64, start: 0, end: 26)])
        #expect(lines.labeledGrids.isEmpty)
    }

    /// 横並びの中の部品の画面は、その部品の枠1本だけ。
    @Test func stackChildDrawsItsFrameOnly() {
        let lines = AppearanceGuideLines(guides: guides, focus: .child(parent: [1], part: "handle", index: 1))
        #expect(positions(lines).xs == [64, 100])
        #expect(positions(lines).ys == [0, 26])
    }

    /// グリッドの中の部品の画面は、その部品の枠と親のグリッドの線。部品の枠がグリッドの線に重なる辺は、1本にする。見出しは出さない。
    @Test func gridChildMergesItsFrameIntoTheGrid() {
        let lines = AppearanceGuideLines(guides: guides, focus: .child(parent: [], part: "avatar", index: 0))
        #expect(lines.segments == AppearanceGuideLines(guides: guides, focus: .overview).segments)
        #expect(lines.labeledGrids.isEmpty)
    }

    /// 対象のない画面（分類の画面など）では、何も描かない。
    @Test func noFocusDrawsNothing() {
        let lines = AppearanceGuideLines(guides: guides, focus: nil)
        #expect(lines.segments.isEmpty)
        #expect(lines.labeledGrids.isEmpty)
    }

    /// グリッドの「列のすき間」と「行のすき間」は、列のあいだと行のあいだを、グリッドの高さと幅で塗る。
    @Test func gridGapsFillBetweenColumnsAndRows() {
        var grid = guides[0]
        grid.verticalGaps = [.init(index: 0, start: 26, end: 30)]
        let columns = AppearanceLayoutMark.gap(.main).rects(in: [grid], path: [], minimumThickness: 1)
        let rows = AppearanceLayoutMark.gap(.row).rects(in: [grid], path: [], minimumThickness: 1)
        #expect(columns == [CGRect(x: 20, y: 0, width: 4, height: 60)])
        #expect(rows == [CGRect(x: 0, y: 26, width: 100, height: 4)])
    }

    /// 2行にまたがる子は、またいだ行のすき間だけを抜く。子の枠は字面の端どうしで取った次の行のすき間にもかかるが、そこはまたいでいない。
    @Test func rowSpanCutsOnlyCrossedRowGap() throws {
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fixed(40), .fill], rowSpacing: 10, children: [
            StackLayoutChild(.part(.body), rowSpan: 2),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.handle)),
            StackLayoutChild(.part(.spoiler)),
            StackLayoutChild(.part(.time)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(StackLayoutNode.grid(grid), width: 300) { part, _ in
            StackLayoutMeasure(size: CGSize(width: 40, height: part == .body ? 25 : 20), visualTop: 4, visualBottom: 4)
        })
        let guide = try #require(result.guides.first)
        #expect(guide.verticalGaps.count == 2)
        let crossed = try #require(guide.verticalGaps.first)
        let following = try #require(guide.verticalGaps.last)
        let bands = AppearanceLayoutMark.gap(.row).rects(in: result.guides.map { $0.namingParts() }, path: [], minimumThickness: 2)
        #expect(bands == [
            CGRect(x: 40, y: crossed.start, width: 260, height: crossed.end - crossed.start),
            CGRect(x: 0, y: following.start, width: 300, height: following.end - following.start),
        ])
    }

    /// 縦のすき間は、エンジンが残した字面の端どうしの区間を塗る。
    @Test func verticalGapUsesGlyphEdges() {
        var guide = guides[0]
        guide.verticalGaps = [.init(index: 0, start: 22, end: 34)]
        let rects = AppearanceLayoutMark.gap(.row).rects(in: [guide], path: [], minimumThickness: 1)
        #expect(rects == [CGRect(x: 0, y: 22, width: 100, height: 12)])
    }

    /// 0のすき間は、細い帯で位置だけを示す。
    @Test func zeroGapShowsThinBand() {
        let rects = AppearanceLayoutMark.gap(.main).rects(in: guides, path: [1], minimumThickness: 2)
        #expect(rects == [CGRect(x: 63, y: 0, width: 2, height: 26)])
    }

    /// 揃え方は、コンテナの幅いっぱいに、基準線の位置へ細い帯を引く。
    @Test func alignmentDrawsLineAcrossContainer() {
        var guide = guides[1]
        guide.alignmentLines = [18]
        let rects = AppearanceLayoutMark.alignment.rects(in: [guide], path: [1], minimumThickness: 2)
        #expect(rects == [CGRect(x: 24, y: 17, width: 76, height: 2)])
    }
}
