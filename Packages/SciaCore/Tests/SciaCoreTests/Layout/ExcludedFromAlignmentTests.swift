import CoreGraphics
import Testing
@testable import SciaCore

/// 「整列の基準にしない」子（docs/post-layout.mdの「整列の基準にしない」）。付けた子は並びに数えず、残りの子の手前に置く。
struct ExcludedFromAlignmentTests {
    private typealias Node = StackLayoutNode<PostLayoutPart>

    /// 固定値の子は、その幅で測って置く。並びの幅で測ると、残りの子に重なる。
    @Test func fixedWidthIsUsedForMeasurement() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .visible, children: [
            StackLayoutChild(.part(.body), length: .fixed(50), excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            StackLayoutMeasure(size: CGSize(width: part == .body ? width : 20, height: 20))
        })
        let body = try #require(result.frames[.body])
        let name = try #require(result.frames[.name])
        #expect(body.width == 50)
        #expect(body.maxX == name.minX - 4)
    }

    /// 付けた子がコンテナなら、残りの子のコンテナと同じく、横並びの高さまで伸ばす。中の寄せ方が効くように。
    @Test func containerStretchesAcrossRow() throws {
        let column = Node.stack(StackLayoutStack(axis: .vertical, justification: .end, overflow: .visible, children: [
            StackLayoutChild(.part(.body), length: .fit),
        ]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .start, overflow: .visible, children: [
            StackLayoutChild(column, length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.avatar), length: .fit, spacingBefore: 4),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, _ in
            StackLayoutMeasure(size: CGSize(width: 20, height: part == .avatar ? 80 : 10))
        })
        let body = try #require(result.frames[.body])
        let avatar = try #require(result.frames[.avatar])
        #expect(body.maxY == avatar.maxY)
    }

    /// 縦並びで付けた子と次の子のあいだも、間隔の帯の区間に入る。
    @Test func verticalGapToExcludedChildIsHighlighted() throws {
        var stack = StackLayoutStack<PostLayoutPart>(axis: .vertical, overflow: .visible, children: [
            StackLayoutChild(.part(.contextText), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 8),
        ])
        stack.guideTag = []
        let result = try #require(StackLayout.layout(Node.stack(stack), width: 300) { _, _ in
            StackLayoutMeasure(size: CGSize(width: 20, height: 20))
        })
        let context = try #require(result.frames[.contextText])
        let name = try #require(result.frames[.name])
        let bands = AppearanceLayoutMark.gap(.main).rects(in: result.guides.map { $0.namingParts() }, path: [], minimumThickness: 1)
        #expect(name.minY - context.maxY == 8)
        #expect(bands == [CGRect(x: 0, y: -8, width: 300, height: 8)])
    }

    /// グリッドの列間隔のハイライト帯は、右列の子に付けたアイコンが間隔へはみ出した区間と、2列にまたがる子の区間を除外する。
    /// 除外しないと、アイコンやまたぐ子の上に網掛けが重なり、そこも間隔に見えてしまう。
    /// 間隔が0の細い帯でも同様に除外する。間隔の値によって帯の本数が変わると、値を変えたときのアニメーションで補間できないため。
    @Test(arguments: [20.0, 0.0]) func columnGapSkipsHangingSymbolAndSpanningChild(spacing: CGFloat) throws {
        var row = StackLayoutStack<PostLayoutPart>(axis: .horizontal, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.contextText), length: .fit, spacingBefore: 4),
        ])
        row.guideTag = [1]
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], columnSpacing: spacing, children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(.stack(row)),
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.body), columnSpan: 2),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 300) { part, _ in
            StackLayoutMeasure(size: CGSize(width: part == .avatar ? 40 : 10, height: part == .avatar ? 40 : 10))
        })
        let symbol = try #require(result.frames[.contextSymbol])
        let avatar = try #require(result.frames[.avatar])
        #expect(symbol.maxX == 40 + spacing - 4)
        let bands = AppearanceLayoutMark.gap(.main).rects(in: result.guides.map { $0.namingParts() }, path: [], minimumThickness: 2)
        // 0の間隔では、アイコンは左の列に収まり、帯にかからない。
        let expected = spacing > 0
            ? CGRect(x: 40, y: symbol.maxY, width: 20, height: avatar.maxY - symbol.maxY)
            : CGRect(x: 39, y: 0, width: 2, height: avatar.maxY)
        #expect(bands == [expected])
    }

    /// アイコンが投稿コンテキストの文字より小さいとき、除外するのはアイコンを描画する区間だけにする。行の高さいっぱいの範囲で除外すると、アイコンの上下の間隔まで消えてしまう。
    @Test func columnGapSkipsOnlyDrawnSymbol() throws {
        var row = StackLayoutStack<PostLayoutPart>(axis: .horizontal, alignment: .firstBaseline, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.contextText), length: .fit, spacingBefore: 4),
        ])
        row.guideTag = [1]
        var grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], columnSpacing: 20, children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(.stack(row)),
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.name)),
        ])
        grid.guideTag = []
        let result = try #require(StackLayout.layout(Node.grid(grid), width: 300) { part, _ in
            let size = switch part {
            case .avatar: CGSize(width: 40, height: 40)
            case .contextSymbol: CGSize(width: 10, height: 10)
            default: CGSize(width: 10, height: 30)
            }
            return StackLayoutMeasure(size: size, firstBaseline: size.height * 0.8)
        })
        let symbol = try #require(result.frames[.contextSymbol])
        #expect(symbol.minY > 0)
        let bands = AppearanceLayoutMark.gap(.main).rects(in: result.guides.map { $0.namingParts() }, path: [], minimumThickness: 2)
        #expect(bands.map(\.minY) == [0, symbol.maxY])
        #expect(bands.first?.maxY == symbol.minY)
    }

    /// 付けた子はその並びのクリッピング対象にならないが、祖先のクリッピング対象にはなる。
    @Test func skipsOwnClipButNotAncestorClip() throws {
        let row = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ]))
        let measure: (PostLayoutPart, CGFloat) -> StackLayoutMeasure? = { _, _ in
            StackLayoutMeasure(size: CGSize(width: 20, height: 20))
        }
        let alone = try #require(StackLayout.layout(row, width: 100, measure: measure))
        #expect(alone.frames[.contextSymbol]?.minX == -24)
        #expect(alone.overflows[.contextSymbol] == nil)
        let outer = Node.stack(StackLayoutStack(axis: .vertical, overflow: .clip, children: [StackLayoutChild(row)]))
        let nested = try #require(StackLayout.layout(outer, width: 100, measure: measure))
        #expect(nested.overflows[.contextSymbol]?.visible.width == 0)
    }

    /// 残りの子が出なければ、付けた子を付けていないものとして並べる。
    @Test func absentRestPlacesExcludedChildAsUsual() throws {
        let row = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ]))
        let result = try #require(StackLayout.layout(row, width: 100) { part, _ in
            part == .name ? nil : StackLayoutMeasure(size: CGSize(width: 20, height: 20))
        })
        #expect(result.frames[.contextSymbol]?.minX == 0)
        #expect(result.measure.size == CGSize(width: 20, height: 20))
    }

    /// 残りの子が出ないと分かったら、その子を測り直さない。入れ子にすると、測る回数が段ごとに倍になるため。
    @Test func absentRestIsNotMeasuredAgain() throws {
        var node = Node.part(.name)
        for _ in 0..<4 {
            node = .stack(StackLayoutStack(axis: .horizontal, overflow: .visible, children: [
                StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
                StackLayoutChild(node, length: .fit, spacingBefore: 4),
            ]))
        }
        var nameCalls = 0
        _ = StackLayout.layout(node, width: 100) { part, _ in
            if part == .name {
                nameCalls += 1
                return nil
            }
            return StackLayoutMeasure(size: CGSize(width: 20, height: 20))
        }
        #expect(nameCalls == 1)
    }
}
