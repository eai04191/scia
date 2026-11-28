import CoreGraphics
import Testing
@testable import SciaCore

struct StackLayoutTests {
    private enum Part: Hashable, Sendable {
        case avatar, name, time, body, media
    }

    private typealias Node = StackLayoutNode<Part>

    /// 文字の部品は、見た目の上端を枠の上端から3、下端を枠の下端から4の内側に持つ。
    private static let text = StackLayoutMeasure(size: CGSize(width: 50, height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)

    private func measure(hiding hidden: Set<Part> = []) -> (Part, CGFloat) -> StackLayoutMeasure? {
        { part, width in
            guard !hidden.contains(part) else { return nil }
            switch part {
            case .avatar: return StackLayoutMeasure(size: CGSize(width: 40, height: 40))
            case .name: return StackLayoutMeasure(size: CGSize(width: min(50, width), height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
            case .time: return StackLayoutMeasure(size: CGSize(width: 30, height: 14), visualTop: 2, visualBottom: 3, firstBaseline: 11)
            case .body: return StackLayoutMeasure(size: CGSize(width: width, height: 60), visualTop: 3, visualBottom: 4, firstBaseline: 16)
            case .media: return StackLayoutMeasure(size: CGSize(width: width, height: width / 2))
            }
        }
    }

    /// 2つの部品を含むいちばん内側のコンテナが横並びで、前の子に置いた部品だけを、前に置いたと見る。入れ子の中の部品も、それを含む子の位置で比べる。
    @Test func placesBeforeComparesChildrenOfTheRow() {
        let left = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.name)), StackLayoutChild(.part(.body))]))),
        ]))
        let right = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.name)), StackLayoutChild(.part(.body))]))),
            StackLayoutChild(.part(.avatar)),
        ]))
        let stacked = Node.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.avatar)), StackLayoutChild(.part(.name))]))
        #expect(left.places(.avatar, before: .name))
        #expect(!right.places(.avatar, before: .name))
        #expect(!stacked.places(.avatar, before: .name))
        #expect(!left.places(.avatar, before: .media))
        // アバターをコンテナで包んでも、名前を含む子より前にあれば、前に置いたと見る。
        let wrapped = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.stack(StackLayoutStack(axis: .horizontal, children: [StackLayoutChild(.part(.avatar))]))),
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.name)), StackLayoutChild(.part(.body))]))),
        ]))
        #expect(wrapped.places(.avatar, before: .name))
    }

    /// 横並びのコンテナは並びの高さまで伸び、伸びた縦並びの余りは余りを使う子が受け取る。左の列の時刻のコンテナに余りを使わせて下に揃えると、時刻は右の列の下端に来て、アバターは上に残る。
    @Test func stretchedColumnGivesItsExtraHeightToTheFillChild() throws {
        let timeBox = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .textBottom, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let left = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(timeBox, length: .fill, spacingBefore: 4),
        ]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textTop, children: [
            StackLayoutChild(left, length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        let time = try #require(result.frames[.time])
        let body = try #require(result.frames[.body])
        // 上端は、見た目の上端（本文の字面）で揃う。
        #expect(avatar.minY == body.minY + 3)
        #expect(time.maxY == body.maxY, "時刻 \(time) 本文 \(body)")
        #expect(result.measure.size.height == body.height)
    }

    /// 伸ばしたコンテナは、最初に測った幅のまま並べ直す。伸ばすのは高さだけで、横の割り当ては変えない。
    @Test func stretchingKeepsTheProposedWidth() throws {
        let column = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, alignment: .center, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(column, length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let stretched = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let body = try #require(stretched.frames[.body])
        #expect(body.maxX == 300, "\(body)")
    }

    /// 伸ばして並べ直しても、部品を測り直さない。入れ子が深いと、測る回数が倍々に増えるため。
    @Test func stretchingDoesNotMeasurePartsAgain() throws {
        var node = Node.part(.body)
        for depth in 0..<7 {
            node = .stack(StackLayoutStack(axis: .horizontal, children: [
                StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(node, length: .fit)])), length: .fixed(80)),
                StackLayoutChild(.part(.media), length: .fixed(10 + CGFloat(depth) * 10)),
            ]))
        }
        var calls = 0
        _ = StackLayout.layout(node, width: 300) { part, width in
            if part == .body { calls += 1 }
            return part == .media ? StackLayoutMeasure(size: CGSize(width: width, height: 1_000)) : StackLayoutMeasure(size: CGSize(width: width, height: 10))
        }
        #expect(calls == 1)
    }

    /// 部品は伸ばさず、並びの揃え方で置く。
    @Test func partsAreNotStretched() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textBottom, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.height == 40)
        // 下端は、見た目の下端（本文の字面）で揃う。
        #expect(abs(avatar.maxY - (60 - 4)) < 0.001)
    }

    /// 伸ばされた縦並びに余りを使う子がなければ、寄せ方で中身を寄せる。
    @Test func stretchedColumnWithoutFillIsJustified() throws {
        let left = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, justification: .end, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
        ]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(left, length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        #expect(try #require(result.frames[.avatar]).maxY == 60)
    }

    /// 縦並びの固定値は高さに効き、中身がそれより高ければ中身の高さにする。
    @Test func fixedLengthInAColumnIsAHeight() throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.avatar), length: .fixed(100)),
            StackLayoutChild(.part(.body), length: .fixed(10)),
            StackLayoutChild(.part(.time), length: .fit),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let body = try #require(result.frames[.body])
        let time = try #require(result.frames[.time])
        #expect(body.minY - 100 + 3 == 0)
        #expect(time.minY + 2 == body.maxY - 4)
    }

    @Test func verticalSpacingIsMeasuredBetweenVisualEdges() throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.body), spacingBefore: 8),
            StackLayoutChild(.part(.media), spacingBefore: 12),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        let name = try #require(result.frames[.name])
        let body = try #require(result.frames[.body])
        let media = try #require(result.frames[.media])
        #expect((body.minY + 3) - (name.maxY - 4) == 8)
        #expect(media.minY - (body.maxY - 4) == 12)
        #expect(result.measure.size.height == media.maxY)
        #expect(result.measure.visualTop == 3)
    }

    /// 縦並びでは、前の子の下の余白、すき間、その子の上の余白を足したものが、見た目の端どうしのあいだになる。左右の余白は、並びの端とのあいだに取り、そのぶん狭く測る。
    @Test func verticalPaddingAddsToTheGapAndInsetsTheWidth() throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.name), padding: StackLayoutInsets(top: 0, leading: 0, bottom: 2, trailing: 0)),
            StackLayoutChild(.part(.media), spacingBefore: 8, padding: StackLayoutInsets(top: 5, leading: 6, bottom: 7, trailing: 4)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        let name = try #require(result.frames[.name])
        let media = try #require(result.frames[.media])
        #expect(media.minY - (name.maxY - 4) == CGFloat(2 + 8 + 5))
        #expect(media.minX == 6)
        #expect(media.width == 190)
        #expect(result.measure.size.height == media.maxY + 7)
    }

    /// 横並びでは、余白をすき間に足す。上の余白は、上端で揃えたときに中身を下げる。
    @Test func horizontalPaddingAddsToTheGapAndShiftsTheAlignment() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textTop, children: [
            StackLayoutChild(.part(.name), length: .fit, padding: StackLayoutInsets(top: 0, leading: 0, bottom: 0, trailing: 3)),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 4, padding: StackLayoutInsets(top: 6, leading: 2, bottom: 0, trailing: 0)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let name = try #require(result.frames[.name])
        let time = try #require(result.frames[.time])
        #expect(time.minX - name.maxX == CGFloat(3 + 4 + 2))
        #expect((time.minY + 2) - (name.minY + 3) == 6)
        #expect(result.measure.size.width == time.maxX)
    }

    /// 固定値は余白を含まない。
    @Test func fixedLengthExcludesPadding() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.media), length: .fixed(80), padding: StackLayoutInsets(top: 0, leading: 10, bottom: 0, trailing: 10)),
            StackLayoutChild(.part(.body)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let media = try #require(result.frames[.media])
        let body = try #require(result.frames[.body])
        #expect(media.minX == 10 && media.width == 80)
        #expect(body.minX == 100)
    }

    /// 残りの幅で縮めた固定値の子も、後ろの子が出ないと分かったら、取っておいたすき間の分だけ広く測り直す。
    @Test func clampedFixedSlotIsRemeasuredWhenALaterChildIsHidden() throws {
        let inner = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fixed(100)),
            StackLayoutChild(.part(.media), length: .fit, spacingBefore: 40),
        ]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(inner, length: .fit),
            StackLayoutChild(.part(.time), length: .fill),
        ]))
        let result = try #require(StackLayout.layout(node, width: 120, measure: measure(hiding: [.media])))
        #expect(try #require(result.frames[.time]).minX == 100)
    }

    /// 固定幅より大きさの決まった部品が広ければ、部品は縮めずにその幅の外を切り、後ろの子は固定幅のすぐ後ろに置く。
    @Test func partWiderThanFixedSlotIsClipped() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.avatar), length: .fit)])), length: .fixed(25)),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.minX == 0 && avatar.width == 40)
        #expect(result.overflows[.avatar] == StackLayoutOverflow(visible: CGRect(x: 0, y: avatar.minY, width: 25, height: 40)))
        #expect(try #require(result.frames[.body]).minX == 33)
        #expect(result.overflows[.body] == nil)
    }

    /// 横並びの中で子に割り当てた幅はコンテナの枠ではないので、はみ出しても扱わず、後ろの子は割り当てた幅のすぐ後ろに置いて重ねる。コンテナの枠からはみ出したら、そのコンテナの扱いをかける。
    @Test func slotInsideARowIsNotTheBoxEdge() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.avatar), length: .fixed(30), padding: StackLayoutInsets(top: 0, leading: 5, bottom: 0, trailing: 0)),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 10),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        #expect(result.overflows[.avatar] == nil)
        #expect(try #require(result.frames[.name]).minX == 45)
        let narrow = try #require(StackLayout.layout(node, width: 30, measure: measure()))
        let avatar = try #require(narrow.frames[.avatar])
        #expect(narrow.overflows[.avatar] == StackLayoutOverflow(visible: CGRect(x: 5, y: avatar.minY, width: 25, height: 40)))
    }

    /// 中央や右に寄せた広い部品は、切る前の幅で寄せてから、並びの幅の外を切る。
    @Test(arguments: [(true, CGFloat(-7.5)), (false, -15)])
    func alignedWidePartIsClippedAfterAligning(centered: Bool, minX: CGFloat) throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, alignment: centered ? .center : .end, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let result = try #require(StackLayout.layout(node, width: 25, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.minX == minX)
        #expect(result.overflows[.avatar] == StackLayoutOverflow(visible: CGRect(x: 0, y: avatar.minY, width: 25, height: 40)))
        #expect(result.measure.size.width == 25)
    }

    /// はみ出しの扱いはコンテナが決める。ぼかすコンテナでは、はみ出した側の端の内側をぼかし、見せるコンテナでは見せる範囲を返さない。後ろの子の位置はどちらも同じ。
    @Test func overflowFollowsTheBox() throws {
        func layout(_ overflow: StackLayoutStack<Part>.Overflow) throws -> StackLayoutResult<Part> {
            let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
                StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, overflow: overflow, children: [StackLayoutChild(.part(.avatar), length: .fit)])), length: .fixed(25)),
                StackLayoutChild(.part(.body), spacingBefore: 8),
            ]))
            return try #require(StackLayout.layout(node, width: 200, measure: measure()))
        }
        let faded = try layout(.fade(10))
        let avatar = try #require(faded.frames[.avatar])
        #expect(faded.overflows[.avatar] == StackLayoutOverflow(visible: CGRect(x: 0, y: avatar.minY, width: 25, height: 40), trailingFade: 10))
        let shown = try layout(.visible)
        #expect(shown.overflows[.avatar] == nil)
        #expect(shown.frames[.body] == faded.frames[.body])
        #expect(try #require(shown.frames[.body]).minX == 33)
    }

    /// 入れ子のコンテナでは、それぞれのコンテナの端で、そのコンテナの扱いをかける。内側の見せるコンテナからはみ出した中身は、外側のコンテナの端で外側の扱いにする。
    @Test func nestedBoxesApplyTheirOwnOverflow() throws {
        let fading = Node.stack(StackLayoutStack(axis: .vertical, overflow: .fade(10), children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let row = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [StackLayoutChild(fading, length: .fixed(30))]))
        let faded = try #require(StackLayout.layout(row, width: 200, measure: measure()))
        #expect(faded.overflows[.avatar]?.visible.width == 30)
        #expect(faded.overflows[.avatar]?.trailingFades == [20...30])
        // 内側の見せるコンテナは幅10を割り当てられてもはみ出させ、外側の切るコンテナが自分の端（幅30）で切る。
        let showing = Node.stack(StackLayoutStack(axis: .vertical, overflow: .visible, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let outer = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [StackLayoutChild(showing, length: .fixed(10))]))
        let cut = try #require(StackLayout.layout(Node.stack(StackLayoutStack(axis: .vertical, overflow: .clip, children: [StackLayoutChild(outer, length: .fit)])), width: 30, measure: measure()))
        #expect(cut.overflows[.avatar]?.visible.width == 30)
        #expect(cut.overflows[.avatar]?.trailingFades == [])
    }

    /// 中身に合わせるコンテナの枠は、測るときに渡した幅ではなく、コンテナが占める幅にする。
    @Test func fittingBoxUsesItsOccupiedWidth() throws {
        let box = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [StackLayoutChild(.part(.avatar), length: .fixed(30))]))
        let node = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .visible, children: [
            StackLayoutChild(box, length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        #expect(result.overflows[.avatar]?.visible.maxX == 30)
        #expect(try #require(result.frames[.body]).minX == 38)
    }

    /// 外側のコンテナが、内側のコンテナのぼかしの途中で切っても、内側のぼかしは残す。
    @Test func outerClipKeepsInnerFade() {
        var overflow = StackLayoutOverflow(visible: CGRect(x: 0, y: 0, width: 100, height: 10), trailingFade: 40)
        overflow.visible.size.width = 80
        #expect(abs(overflow.opacity(at: 80) - 0.5) < 0.001)
        #expect(overflow.opacity(at: 81) == 0)
    }

    /// 片側だけのぼかしは、見える幅の半分に縮めず、指定の幅でぼかす。両側のぼかしが重なれば、薄いほうにする。
    @Test func fadeOpacityFollowsTheRamps() {
        let single = StackLayoutOverflow(visible: CGRect(x: 0, y: 0, width: 30, height: 10), trailingFade: 20)
        #expect(single.opacity(at: 10) == 1)
        #expect(abs(single.opacity(at: 20) - 0.5) < 0.001)
        let both = StackLayoutOverflow(visible: CGRect(x: 0, y: 0, width: 30, height: 10), leadingFade: 20, trailingFade: 20)
        #expect(abs(both.opacity(at: 15) - 0.75) < 0.001)
        #expect(both.stops.contains { abs($0.x - 15) < 0.001 })
        #expect(both.stops.first?.opacity == 0 && both.stops.last?.opacity == 0)
    }

    @Test func hiddenPartTakesNoSpacing() throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.body), spacingBefore: 8),
            StackLayoutChild(.part(.media), spacingBefore: 12),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure(hiding: [.body])))
        #expect(result.frames[.body] == nil)
        let name = try #require(result.frames[.name])
        let media = try #require(result.frames[.media])
        #expect(media.minY - (name.maxY - 4) == 12)
    }

    @Test func fillTakesTheRemainingWidthAfterFixedFitAndSpacing() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.avatar), length: .fixed(40)),
            StackLayoutChild(.part(.body), length: .fill, spacingBefore: 10),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 6),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let body = try #require(result.frames[.body])
        let time = try #require(result.frames[.time])
        #expect(body.minX == 50)
        #expect(body.width == CGFloat(300 - 40 - 10 - 30 - 6))
        #expect(time.maxX == 300)
    }

    @Test func hiddenFillGivesItsSpacingBack() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.avatar), length: .fixed(40)),
            StackLayoutChild(.part(.body), length: .fill, spacingBefore: 10),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 6),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure(hiding: [.body])))
        let time = try #require(result.frames[.time])
        #expect(time.minX == 46)
        #expect(result.measure.size.width == 76)
    }

    /// 「上」と「下」は、字面ではなく枠の上端と下端で揃える。
    @Test func startAndEndAlignFrameEdges() throws {
        for (alignment, edge) in [(StackLayoutStack<Part>.Alignment.start, \CGRect.minY), (.end, \CGRect.maxY)] {
            let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: alignment, children: [
                StackLayoutChild(.part(.avatar), length: .fit),
                StackLayoutChild(.part(.name), length: .fill, spacingBefore: 8),
            ]))
            let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
            let avatar = try #require(result.frames[.avatar])
            let name = try #require(result.frames[.name])
            #expect(avatar[keyPath: edge] == name[keyPath: edge], "\(alignment)")
        }
    }

    /// アバターの上端を、隣の縦並びの最初の文字の字面の上端に揃える（今の投稿の行の決まり）。
    @Test func textTopAlignsVisualTopsAcrossNesting() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textTop, children: [
            StackLayoutChild(.part(.avatar), length: .fixed(40)),
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [
                StackLayoutChild(.part(.name)),
                StackLayoutChild(.part(.body), spacingBefore: 8),
            ])), spacingBefore: 10),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        let name = try #require(result.frames[.name])
        #expect(avatar.minY == name.minY + 3)
        #expect(avatar.minY == 3)
        #expect(name.minY == 0)
    }

    @Test func firstBaselineAlignmentLinesUpBaselines() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 4),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: measure()))
        let name = try #require(result.frames[.name])
        let time = try #require(result.frames[.time])
        #expect(name.minY + 16 == time.minY + 11)
        #expect(result.measure.firstBaseline == 16)
    }

    @Test func nothingShownGivesNoResult() {
        let node = Node.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.body))]))
        #expect(StackLayout.layout(node, width: 200, measure: measure(hiding: [.body])) == nil)
    }
}

struct StackLayoutWidthTests {
    enum Part: Hashable, Sendable {
        case first, second
    }

    private static func box(_ width: CGFloat) -> StackLayoutMeasure {
        StackLayoutMeasure(size: CGSize(width: width, height: 20))
    }

    /// 中身に合わせる子が残りの幅を使い切っても、すき間を足して全体の幅を超えない。
    @Test func fitChildrenLeaveRoomForSpacing() throws {
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.first), length: .fit),
            StackLayoutChild(.part(.second), length: .fit, spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 100) { _, width in Self.box(min(60, width)) })
        let second = try #require(result.frames[.second])
        #expect(second.maxX <= 100)
        #expect(result.measure.size.width <= 100)
    }

    /// 中央や右に寄せた縦並びは、ずらした分も含めた幅を返す。横並びに入れたとき、次の子が重ならない。
    @Test(arguments: [StackLayoutStack<Part>.Alignment.center, .end])
    func alignedColumnReportsOccupiedWidth(alignment: StackLayoutStack<Part>.Alignment) throws {
        let column = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, alignment: alignment, children: [
            StackLayoutChild(.part(.first)),
        ]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(column, length: .fixed(60)),
            StackLayoutChild(.part(.second), length: .fit),
        ]))
        let result = try #require(StackLayout.layout(node, width: 200) { part, _ in Self.box(part == .first ? 20 : 40) })
        let first = try #require(result.frames[.first])
        let second = try #require(result.frames[.second])
        #expect(first.maxX <= second.minX)
    }

    /// 優先度の高い子は、並びで前にある子より先に残りの幅を取る。
    @Test func higherPriorityIsMeasuredFirst() throws {
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.first), length: .fit),
            StackLayoutChild(.part(.second), length: .fit, spacingBefore: 4, priority: 1),
        ]))
        let result = try #require(StackLayout.layout(node, width: 100) { part, width in Self.box(part == .first ? width : min(30, width)) })
        let first = try #require(result.frames[.first])
        let second = try #require(result.frames[.second])
        #expect(second.width == 30)
        #expect(first.width == 66)
    }
}

struct StackLayoutAlignmentTests {
    enum Part: Hashable, Sendable {
        case context, avatar, name
    }

    /// 縦並びで投稿のコンテキストを整列の基準から外すと、コンテキストは並びの高さに数えず名前の上に置き、アバターの上端は名前の字面の上端に揃う。
    @Test func excludedChildDoesNotAnchorAlignment() throws {
        let column = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.context), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 8),
        ]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .textTop, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(column, spacingBefore: 10),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            switch part {
            case .avatar: StackLayoutMeasure(size: CGSize(width: 40, height: 40))
            case .context: StackLayoutMeasure(size: CGSize(width: width, height: 16), visualTop: 2, visualBottom: 3, firstBaseline: 13)
            case .name: StackLayoutMeasure(size: CGSize(width: width, height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
            }
        })
        let context = try #require(result.frames[.context])
        let avatar = try #require(result.frames[.avatar])
        let name = try #require(result.frames[.name])
        #expect(context.maxY - 3 == name.minY + 3 - 8)
        #expect(avatar.minY == name.minY + 3)
        #expect(avatar.minY > context.maxY)
        #expect(result.measure.firstBaseline == name.minY + 16)
    }
}

struct StackLayoutFillTests {
    enum Part: Hashable, Sendable {
        case name, time
    }

    /// 余りを使う子の中身が狭くても、後ろの子は右端に寄る（ハンドルを置かずに、時刻を右端に置く）。
    @Test func fillOccupiesItsShareEvenWhenContentIsNarrower() throws {
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8, priority: 1),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            StackLayoutMeasure(size: CGSize(width: min(part == .name ? 50 : 30, width), height: 20), firstBaseline: 16)
        })
        let time = try #require(result.frames[.time])
        #expect(time.maxX == 300)
        #expect(result.measure.size.width == 300)
    }

    /// 固定値の子は、中身が短くても、その長さを占める。後ろの子の位置が中身の長さで変わらない。
    @Test func fixedOccupiesItsLengthEvenWhenContentIsShorter() throws {
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.part(.name), length: .fixed(100)),
            StackLayoutChild(.part(.time), length: .fill),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            StackLayoutMeasure(size: CGSize(width: part == .name ? min(20, width) : width, height: 20))
        })
        let time = try #require(result.frames[.time])
        #expect(time.minX == 100)
        #expect(time.maxX == 300)
    }
}

struct StackLayoutBaselineTests {
    enum Part: Hashable, Sendable {
        case name, time, body
    }

    /// ベースラインで揃えた並びは、後ろの子の文字が大きくても、最初の子の字面から上の部品とのすき間を取り、大きい文字を上へはみ出させる。
    @Test func baselineRowTakesItsTopFromTheFirstChild() throws {
        let row = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, children: [
            StackLayoutChild(.part(.name), length: .fit),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8),
        ]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, children: [
            StackLayoutChild(.part(.body)),
            StackLayoutChild(row, spacingBefore: 10),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            switch part {
            case .name: StackLayoutMeasure(size: CGSize(width: 50, height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
            case .time: StackLayoutMeasure(size: CGSize(width: 40, height: 60), visualTop: 10, visualBottom: 8, firstBaseline: 48)
            case .body: StackLayoutMeasure(size: CGSize(width: width, height: 30), visualTop: 2, visualBottom: 3)
            }
        })
        let body = try #require(result.frames[.body])
        let name = try #require(result.frames[.name])
        let time = try #require(result.frames[.time])
        #expect(name.minY + 3 - (body.maxY - 3) == 10)
        #expect(name.minY + 16 == time.minY + 48)
        #expect(time.minY < body.maxY)
    }
}

struct StackLayoutJustificationTests {
    enum Part: Hashable, Sendable {
        case name, time
    }

    /// 右に寄せる横並びは、余りを使う子が出ていなければ、子を右端に寄せる（名前を置かずに、時刻を右端に置く）。
    /// 並びの幅は中身の幅で返す。中身に合わせる長さで置いたときに、寄せた分まで幅を取らないため。
    @Test func endJustifiedRowPacksToTheTrailingEdge() throws {
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, justification: .end, children: [
            StackLayoutChild(.part(.name), length: .fill),
            StackLayoutChild(.part(.time), length: .fit, spacingBefore: 8, priority: 1),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            guard part == .time else { return nil }
            return StackLayoutMeasure(size: CGSize(width: min(30, width), height: 20), firstBaseline: 16)
        })
        let time = try #require(result.frames[.time])
        #expect(time.maxX == 300)
        #expect(result.measure.size.width == 30)
    }

    /// 「整列の基準にしない」を付けた、寄せた横並びは、中身の幅だけを取り、残りの最初の子の手前に置く。
    @Test(arguments: [StackLayoutStack<Part>.Justification.center, .end])
    func excludedJustifiedBoxTakesItsContentWidth(justification: StackLayoutStack<Part>.Justification) throws {
        let box = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, justification: justification, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(box, length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            StackLayoutMeasure(size: CGSize(width: min(part == .name ? 50 : 40, width), height: 20))
        })
        let time = try #require(result.frames[.time])
        let name = try #require(result.frames[.name])
        #expect(time.maxX <= name.minX + 0.5)
        #expect(time.width == 40)
    }

    /// 寄せた横並びを縦並びで囲み、それを中身に合わせる長さで置いても、中の部品は置いた枠の中に寄る。
    @Test(arguments: [StackLayoutStack<Part>.Justification.center, .end])
    func nestedJustifiedBoxStaysInItsFitSlot(justification: StackLayoutStack<Part>.Justification) throws {
        let row = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, justification: justification, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let column = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(row)]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(column, length: .fit),
            StackLayoutChild(.part(.name), length: .fill, spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            StackLayoutMeasure(size: CGSize(width: min(part == .name ? 50 : 30, width), height: 20))
        })
        let time = try #require(result.frames[.time])
        #expect(time.minX == 0)
        #expect(time.maxX == 30)
        #expect(try #require(result.frames[.name]).minX == 38)
    }

    /// 右の余白のある、右に寄せた横並びを中身に合わせる長さで置いても、中の部品は余白の内側に収まる。
    @Test func justifiedBoxWithTrailingPaddingKeepsItsContentInside() throws {
        let box = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, justification: .end, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(box, length: .fit, padding: StackLayoutInsets(top: 0, leading: 0, bottom: 0, trailing: 20)),
            StackLayoutChild(.part(.name), length: .fill),
        ]))
        let result = try #require(StackLayout.layout(node, width: 100) { part, width in
            StackLayoutMeasure(size: CGSize(width: min(part == .name ? 10 : 60, width), height: 20))
        })
        let time = try #require(result.frames[.time])
        #expect(time.minX == 0)
        #expect(time.maxX == 60)
    }

    /// 中央に揃えて伸ばした、寄せた横並びを狭い枠で並べ直しても、中の部品は伸ばした高さの中央に置く。
    @Test func relaidStretchedBoxKeepsItsVerticalCenter() throws {
        let box = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, alignment: .center, justification: .end, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(box, length: .fit),
            StackLayoutChild(.part(.name), length: .fill),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            part == .name ? StackLayoutMeasure(size: CGSize(width: width, height: 100)) : StackLayoutMeasure(size: CGSize(width: min(30, width), height: 20))
        })
        let time = try #require(result.frames[.time])
        #expect(time.minX == 0)
        #expect(time.midY == 50)
    }

    /// 中の部品に右の余白がある、右に寄せた横並びを中身に合わせる長さで置いても、部品は置いた枠の左から並ぶ。
    @Test func justifiedBoxWithInnerPaddingIsRelaidInItsSlot() throws {
        let box = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, justification: .end, children: [
            StackLayoutChild(.part(.time), length: .fit, padding: StackLayoutInsets(top: 0, leading: 0, bottom: 0, trailing: 40)),
        ]))
        let node = StackLayoutNode<Part>.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(box, length: .fit),
            StackLayoutChild(.part(.name), length: .fill),
        ]))
        let result = try #require(StackLayout.layout(node, width: 100) { part, width in
            StackLayoutMeasure(size: CGSize(width: min(part == .name ? 10 : 30, width), height: 20))
        })
        let time = try #require(result.frames[.time])
        #expect(time.minX == 0)
    }
}
