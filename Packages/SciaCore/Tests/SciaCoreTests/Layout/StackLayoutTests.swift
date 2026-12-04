import CoreGraphics
import Testing
@testable import SciaCore

struct StackLayoutTests {
    private enum Part: Hashable, Sendable {
        case avatar, name, time, body, media
    }

    private typealias Node = StackLayoutNode<Part>

    /// テキスト部品の視覚上の上端はフレーム上端から3、下端はフレーム下端から4内側に位置する。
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

    /// 2つの部品を含む最も内側のコンテナが横並びであり、かつ前方の要素に含まれる部品だけを「前に配置されている」と判定する。ネスト内の部品も、それを含む子要素の位置で比較する。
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
        // アバターをコンテナで包んでも、名前を含む子要素より前にあれば、前に配置されていると判定する。
        let wrapped = Node.stack(StackLayoutStack(axis: .horizontal, children: [
            StackLayoutChild(.stack(StackLayoutStack(axis: .horizontal, children: [StackLayoutChild(.part(.avatar))]))),
            StackLayoutChild(.stack(StackLayoutStack(axis: .vertical, children: [StackLayoutChild(.part(.name)), StackLayoutChild(.part(.body))]))),
        ]))
        #expect(wrapped.places(.avatar, before: .name))
    }

    /// 横並びコンテナ内の縦並びコンテナは行の高さまで引き伸ばされ、その余白は「余りを使う」指定の子要素が受け取る。左列の時刻コンテナを「余りを使う」にして下揃えにすると、時刻は右列の下端に揃い、アバターは上に残る。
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
        // 上端は、視覚上の上端（本文の字面）で揃う。
        #expect(avatar.minY == body.minY + 3)
        #expect(time.maxY == body.maxY, "時刻 \(time) 本文 \(body)")
        #expect(result.measure.size.height == body.height)
    }

    /// 高さを伸ばしたコンテナは、最初に計測した幅のまま再配置する。伸ばすのは高さだけで、横方向の割り当て幅は変えない。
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

    /// 引き伸ばして再配置しても、部品を再計測しない。ネストが深い場合に計測回数が指数的に増えるのを防ぐため。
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

    /// 個々の部品は引き伸ばさず、コンテナの配置指定（alignment）に従って配置する。
    @Test func partsAreNotStretched() throws {
        let node = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textBottom, children: [
            StackLayoutChild(.part(.avatar), length: .fit),
            StackLayoutChild(.part(.body), spacingBefore: 8),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.height == 40)
        // 下端は、視覚上の下端（本文の字面）で揃う。
        #expect(abs(avatar.maxY - (60 - 4)) < 0.001)
    }

    /// 引き伸ばされた縦並びコンテナに「余りを使う」子要素がなければ、寄せ位置（justification）に従って中身を配置する。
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

    /// 縦並びの固定長指定は高さに適用され、中身がそれより高ければ中身の高さに合わせる。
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

    /// 縦並びでは、前の子要素の下余白、コンテナの間隔、次の子要素の上余白の合計が視覚上の端同士の間隔になる。左右の余白はコンテナの端との間に取り、その分だけ幅を狭めて計測する。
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

    /// 横並びでは、左右の余白が要素間の間隔に加算される。上の余白は、上端揃えの際に中身を下げる。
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

    /// 固定長指定には余白を含まない。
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

    /// 残り幅に合わせて縮小された固定長の子要素も、後ろの子要素が非表示と分かった時点で、確保していた間隔の分だけ幅を広げて再計測する。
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

    /// 固定幅よりサイズが大きい部品は、縮小せずに固定幅からはみ出た部分をクリップし、後ろの子要素は固定幅のすぐ後ろに配置する。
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

    /// 横並び内で子要素に割り当てた幅はコンテナの境界ではないため、そこからはみ出してもオーバーフロー処理を適用せず、後ろの子要素は割り当て幅のすぐ後ろに配置して重ねる。コンテナ自体の境界からはみ出した場合は、そのコンテナのオーバーフロー設定を適用する。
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

    /// 中央揃えや右揃えにした広い部品は、クリップ前の幅を基準に配置してから、コンテナの幅からはみ出た部分をクリップする。
    @Test(arguments: [(true, CGFloat(-7.5)), (false, -15)])
    func alignedWidePartIsClippedAfterAligning(centered: Bool, minX: CGFloat) throws {
        let node = Node.stack(StackLayoutStack(axis: .vertical, alignment: centered ? .center : .end, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let result = try #require(StackLayout.layout(node, width: 25, measure: measure()))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.minX == minX)
        #expect(result.overflows[.avatar] == StackLayoutOverflow(visible: CGRect(x: 0, y: avatar.minY, width: 25, height: 40)))
        #expect(result.measure.size.width == 25)
    }

    /// オーバーフロー時の挙動はコンテナの設定に従う。フェード（fade）指定のコンテナでははみ出した側の端の内側をフェードさせ、表示（visible）指定のコンテナではクリップ領域を返さない。後ろの子要素の位置はどちらも同じになる。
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

    /// ネストされたコンテナでは、それぞれのコンテナの境界で各自のオーバーフロー設定を適用する。内側のvisibleなコンテナからはみ出した中身は、外側のコンテナの境界で外側の設定に従って処理される。
    @Test func nestedBoxesApplyTheirOwnOverflow() throws {
        let fading = Node.stack(StackLayoutStack(axis: .vertical, overflow: .fade(10), children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let row = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [StackLayoutChild(fading, length: .fixed(30))]))
        let faded = try #require(StackLayout.layout(row, width: 200, measure: measure()))
        #expect(faded.overflows[.avatar]?.visible.width == 30)
        #expect(faded.overflows[.avatar]?.trailingFades == [20...30])
        // 内側のvisibleなコンテナは幅10を割り当てられても中身をはみ出させ、外側のclipコンテナが自身の境界（幅30）でクリップする。
        let showing = Node.stack(StackLayoutStack(axis: .vertical, overflow: .visible, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let outer = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .clip, children: [StackLayoutChild(showing, length: .fixed(10))]))
        let cut = try #require(StackLayout.layout(Node.stack(StackLayoutStack(axis: .vertical, overflow: .clip, children: [StackLayoutChild(outer, length: .fit)])), width: 30, measure: measure()))
        #expect(cut.overflows[.avatar]?.visible.width == 30)
        #expect(cut.overflows[.avatar]?.trailingFades == [])
    }

    /// 「中身に合わせる」コンテナのフレームは、計測時に渡された幅ではなく、実際にコンテナが占める幅になる。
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

    /// 外側のコンテナが内側のコンテナのフェード領域の途中でクリップしても、内側のフェード効果は残す。
    @Test func outerClipKeepsInnerFade() {
        var overflow = StackLayoutOverflow(visible: CGRect(x: 0, y: 0, width: 100, height: 10), trailingFade: 40)
        overflow.visible.size.width = 80
        #expect(abs(overflow.opacity(at: 80) - 0.5) < 0.001)
        #expect(overflow.opacity(at: 81) == 0)
    }

    /// 片側だけのフェードは、表示幅の半分に縮小せず、指定された幅でフェードさせる。両側のフェードが重なった場合は、不透明度が低いほうを採用する。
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

    /// 「上揃え（start）」と「下揃え（end）」は、字面ではなくフレームの上端と下端で揃える。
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

    /// アバターの上端を、隣の縦並びにある最初のテキストの字面の上端に揃える（現在の投稿行のレイアウト規則）。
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

    /// 「中身に合わせる」子要素が残り幅を使い切っても、間隔を加算して全体の幅を超えないようにする。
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

    /// 中央寄せや右寄せの縦並びコンテナは、オフセット分も含めた占有幅を返す。横並びに入れた際、次の子要素と重ならないようにするため。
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

    /// 優先度の高い子要素は、並び順で前にある子要素より先に残りの幅を確保する。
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

    /// 縦並びで投稿のコンテキストを整列の基準から外すと、コンテキストは整列計算の高さに含めずに名前の上に配置され、アバターの上端は名前の字面の上端に揃う。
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

    /// 「余りを使う」子要素の中身が狭くても、後ろの子要素は右端に配置される（ハンドルがない場合に時刻を右端に置くケース）。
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

    /// 固定長の子要素は、中身が短くても指定された長さを占有する。そのため後ろの子要素の位置が中身の長さで変わらない。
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

    /// ベースラインで揃えた行は、後ろの子要素の文字が大きくても、最初の子要素の字面を基準に上の部品との間隔を取り、大きい文字が上へはみ出すように配置する。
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

    /// 右寄せの横並びでは、「余りを使う」子要素が非表示のとき、子要素を右端に寄せる（名前を置かずに時刻を右端に置くケース）。
    /// 計測幅としては中身の幅を返す。「中身に合わせる」指定で配置したときに、余白の分まで幅を占有しないようにするため。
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

    /// 「整列の基準にしない」を付けた、寄せ指定のある横並びは、中身の幅だけを取り、残りの最初の子要素の手前に配置する。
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

    /// 寄せ指定のある横並びを縦並びで囲み、「中身に合わせる」指定で配置しても、中の部品は割り当てられたフレーム内に寄る。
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

    /// 右余白がある右寄せの横並びを「中身に合わせる」指定で配置しても、中の部品は余白の内側に収まる。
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

    /// 中央揃えで引き伸ばした、寄せ指定のある横並びを狭いフレームで再配置しても、中の部品は引き伸ばされた高さの中央に配置される。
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

    /// 中の部品に右余白がある右寄せの横並びを「中身に合わせる」指定で配置しても、部品は割り当てられたフレームの左端から並ぶ。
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
