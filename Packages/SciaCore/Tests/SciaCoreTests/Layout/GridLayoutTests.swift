import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

struct GridLayoutTests {
    private typealias Node = StackLayoutNode<PostLayoutPart>

    private static func measure(_ part: PostLayoutPart, _ width: CGFloat) -> StackLayoutMeasure? {
        switch part {
        case .avatar: StackLayoutMeasure(size: CGSize(width: 40, height: 40))
        case .contextSymbol: StackLayoutMeasure(size: CGSize(width: 12, height: 12), firstBaseline: 10)
        case .contextText: StackLayoutMeasure(size: CGSize(width: min(width, 60), height: 16), firstBaseline: 12)
        case .name: StackLayoutMeasure(size: CGSize(width: min(width, 50), height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
        case .body: StackLayoutMeasure(size: CGSize(width: width, height: 60))
        default: nil
        }
    }

    /// 子は並び順に左上から詰め、またぐマスは飛ばす。
    @Test func childrenFlowAroundSpans() {
        let grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(.part(.contextText)),
            StackLayoutChild(.part(.avatar), rowSpan: 3),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.body)),
            StackLayoutChild(.part(.media), columnSpan: 2),
        ])
        let cells = grid.placement().map { [$0.row, $0.column, $0.rowSpan, $0.columnSpan] }
        #expect(cells == [[0, 0, 1, 1], [0, 1, 1, 1], [1, 0, 3, 1], [1, 1, 1, 1], [2, 1, 1, 1], [4, 0, 1, 2]])
    }

    /// 表示される子のない行は、高さも間隔も取らない。スペーサーしかない行も同じ。
    @Test func emptyRowsTakeNoSpace() throws {
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], columnSpacing: 8, rowSpacing: 10, children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(.part(.contextText)),
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.body)),
        ]))
        let hidden = try #require(StackLayout.layout(node, width: 300) { part, width in part == .contextText ? nil : Self.measure(part, width) })
        #expect(hidden.frames[.avatar]?.minY == 0)
        #expect(hidden.frames[.body]?.minX == 48)
        let shown = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        #expect(shown.frames[.avatar]?.minY == 26)
    }

    /// コンテンツ幅に合わせる列は、1列だけを占める子の最大幅にし、表示される子のない列は幅も間隔も取らない。
    @Test func columnsFollowTheirChildren() throws {
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], columnSpacing: 8, children: [
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.body)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        #expect(result.frames[.body] == CGRect(x: 48, y: 0, width: 252, height: 60))
        let withoutAvatar = try #require(StackLayout.layout(node, width: 300) { part, width in part == .avatar ? nil : Self.measure(part, width) })
        #expect(withoutAvatar.frames[.body] == CGRect(x: 0, y: 0, width: 300, height: 60))
    }

    /// 「整列の基準にしない」子は横並びの幅に含めず、残りの最初の子の左に配置する。セル内では、残りの最初の子の左端がセルの左端に来て、付けた子はセルの外に出る。
    /// セルの外に出た子もグリッドのフレーム内にあるため、グリッドのはみ出し処理の対象にならない。
    @Test func excludedLeadingChildHangsOutOfTheCell() throws {
        let contextRow = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.contextText), length: .fit, spacingBefore: 4),
        ]))
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], columnSpacing: 8, overflow: .fade(20), children: [
            StackLayoutChild(.spacer),
            StackLayoutChild(contextRow),
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(.part(.name)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        let symbol = try #require(result.frames[.contextSymbol])
        let text = try #require(result.frames[.contextText])
        let name = try #require(result.frames[.name])
        #expect(text.minX == name.minX)
        #expect(symbol.maxX == text.minX - 4)
        #expect(symbol.minY + 10 == text.minY + 12)
        #expect(result.overflows[.contextSymbol] == nil)
    }

    /// 縦並びの中の横並びでも、「整列の基準にしない」子は残りの最初の子の左に出る。残りの子に渡す幅は変えない。
    @Test func excludedLeadingChildHangsInVerticalStack() throws {
        let row = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .firstBaseline, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.body), spacingBefore: 4),
        ]))
        let node = Node.stack(StackLayoutStack(axis: .vertical, overflow: .visible, children: [StackLayoutChild(row), StackLayoutChild(.part(.name))]))
        let result = try #require(StackLayout.layout(node, width: 200, measure: Self.measure))
        #expect(result.frames[.body] == CGRect(x: 0, y: try #require(result.frames[.body]).minY, width: 200, height: 60))
        #expect(result.frames[.contextSymbol]?.minX == -16)
    }

    /// 2つ以上の行をまたぐ子が収まらなければ、最後にまたいだ行を高くする。
    @Test func spanningChildGrowsTheLastRow() throws {
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], children: [
            StackLayoutChild(.part(.avatar), rowSpan: 2),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.contextText)),
            StackLayoutChild(.part(.body), columnSpan: 2),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        let avatar = try #require(result.frames[.avatar])
        let body = try #require(result.frames[.body])
        #expect(body.minY >= avatar.maxY)
        #expect(body.minX == 0)
    }

    // MARK: レイアウトとファイル

    /// グリッド、空白、結合する数は、書き出して読み戻しても変わらない。
    @Test(arguments: [PostLayout.standard, .compact] + [(true, false), (false, true), (true, true)].map { PostLayout.standard(wrapsBelowAvatar: $0.0, stacksNames: $0.1) })
    func gridSurvivesWritingAndReading(layout: PostLayout) throws {
        #expect(try PostLayoutFile.read(PostLayoutFile.write(layout)).get() == layout)
    }

    /// グリッド内の削除された部品はスペーサーにし、未知の部品は新しいバージョンが追加したものとして元の形のまま保持し、スペーサーと同様にセルを取る。
    /// どちらも後ろの子のセル位置をずらさないため。グリッド外のスペーサーは読み込まない。
    @Test func unreadableGridChildrenBecomeSpacers() throws {
        let text = #"{"version": 2, "root": {"grid": {"columns": ["fit", "fill"], "children": [{"part": "sparkles"}, {"part": "body"}, {"stack": {"axis": "vertical", "children": [{"spacer": true}, {"part": "name"}]}}]}}}"#
        let layout = try PostLayoutFile.read(Data(text.utf8)).get()
        guard case .grid(let grid) = layout.root, case .stack(let inner) = grid.children[2].node else {
            Issue.record("グリッドとして読めていない")
            return
        }
        #expect(grid.children[0].node.isUnavailable)
        #expect(inner.children.map(\.node) == [.part(.name)])
    }

    @Test(arguments: [
        #"{"version": 2, "root": {"grid": {"columns": [], "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"grid": {"columns": ["fit", "fit", "fit", "fit", "fit", "fit", "fit", "fit", "fit"], "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"grid": {"columns": ["wide"], "children": [{"part": "body"}]}}}"#,
    ])
    func malformedGridIsRejected(text: String) {
        #expect(PostLayoutFile.read(Data(text.utf8)) == .failure(.malformed))
    }

    /// 結合する行数は範囲を確かめずに読み、詰めるときは1から子の数までにする。大きな行数でも詰め終わる。
    @Test func rowSpanOutsideRangeIsReadAndClampedWhenPlaced() throws {
        let text = #"{"version": 2, "root": {"grid": {"columns": ["fit", "fill"], "children": [{"part": "avatar", "rowSpan": 2000000000}, {"part": "name", "rowSpan": 0}, {"part": "body"}]}}}"#
        let layout = try PostLayoutFile.read(Data(text.utf8)).get()
        guard case .grid(let grid) = layout.root else {
            Issue.record("グリッドとして読めていない")
            return
        }
        #expect(grid.children.map(\.rowSpan) == [2_000_000_000, 0, 1])
        let cells = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], children: grid.children.map { StackLayoutChild(.spacer, rowSpan: $0.rowSpan, columnSpan: $0.columnSpan) }).placement()
        #expect(cells.map(\.rowSpan) == [3, 1, 1])
    }

    /// 組み込みのレイアウトは、アバターの下を空ける。アバターの下を空けない並べ方では、空けていない。
    @Test func builtInGridLeavesSpaceBelowAvatar() {
        #expect(PostLayout.standard.leavesSpaceBelowAvatar)
        #expect(!PostLayout.standard(wrapsBelowAvatar: true, stacksNames: false).leavesSpaceBelowAvatar)
        #expect(PostLayout.standard.sharesRow(.name, .handle))
        #expect(!PostLayout.standard(wrapsBelowAvatar: false, stacksNames: true).sharesRow(.name, .handle))
    }

    /// グリッドの直接の子を外すと、その場所に空白を残す。アバターを外すと、アバターの列は出ている子がなくなり、幅を取らない。
    @Test func removingFromGridLeavesSpacer() throws {
        let layout = PostLayout.standard.removing([.avatar])
        guard case .grid(let grid) = layout.root else {
            Issue.record("グリッドでない")
            return
        }
        #expect(grid.children[2].node == .spacer)
        let result = try #require(StackLayout.layout(layout.stackNode { _ in 8 }, width: 300) { part, width in
            part == .body ? StackLayoutMeasure(size: CGSize(width: width, height: 20)) : nil
        })
        #expect(result.frames[.body]?.minX == 0)
    }

    // MARK: ツリー

    /// 空白はグリッドの中にだけ置ける。グリッドの外へは動かせず、グリッドでないルートには置けない。
    @Test func spacersStayInsideGrids() throws {
        let tree = PostLayoutTree(.standard)
        let placed = try #require(tree.placingSpacer())
        #expect(placed.root.children.last?.isSpacer == true)
        let stackTree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body)]))))
        #expect(stackTree.placingSpacer() == nil)
        let spacer = try #require(tree.root.children.first?.id)
        let textColumn = try #require(tree.root.children.last?.id)
        #expect(tree.moving(spacer, into: textColumn, at: 0) == nil)
    }

    /// ツリーでグリッドの子を外すと、その場所に空白を残し、空白を外すと消す。
    @Test func removingGridChildInTreeLeavesSpacer() throws {
        let tree = PostLayoutTree(.standard)
        let removed = try #require(tree.removing(.part(.avatar)))
        #expect(removed.root.children.count == tree.root.children.count)
        #expect(removed.root.children[2].isSpacer)
        let spacerRemoved = try #require(removed.removing(removed.root.children[2].id))
        #expect(spacerRemoved.root.children.count == tree.root.children.count - 1)
    }

    /// グリッドの子のマスを、詰めた結果で返す。
    @Test func cellsOfGridChildren() throws {
        let tree = PostLayoutTree(.standard)
        let avatar = try #require(tree.cell(of: .part(.avatar)))
        #expect(avatar.row == 1 && avatar.column == 0)
        #expect(PostLayoutEditorTexts.cell(row: 0, rowSpan: 1, column: 1, columnSpan: 1) == "B1")
        #expect(PostLayoutEditorTexts.cell(row: 1, rowSpan: 3, column: 0, columnSpan: 1) == "A2:A4")
        #expect(PostLayoutEditorTexts.cell(row: 2, rowSpan: 1, column: 0, columnSpan: 2) == "A3:B3")
    }

    // MARK: 指摘への対応

    /// 投稿のコンテキストの部品をすべて外してコンテナが空になっても、コンテナのあったマスに空白を残し、アバターのマスをずらさない。
    @Test func removingAllContextPartsKeepsAvatarCell() throws {
        var tree = PostLayoutTree(.standard)
        let before = try #require(tree.cell(of: .part(.avatar)))
        for part in PostLayoutPart.contextParts {
            tree = try #require(tree.removing(.part(part)))
        }
        #expect(tree.cell(of: .part(.avatar)) == before)
    }

    /// グリッドの子を囲んで解除すると、結合する数も子に戻る。
    @Test func unwrappingRestoresSpans() throws {
        let layout = PostLayout(root: .grid(PostLayout.Grid(columns: [.fit, .fill], children: [
            PostLayout.Child(.part(.avatar), rowSpan: 2, columnSpan: 2), .part(.body),
        ])))
        let tree = PostLayoutTree(layout)
        let wrapped = try #require(tree.wrapping(.part(.avatar), in: .horizontal))
        let box = try #require(wrapped.location(of: .part(.avatar))).parent
        #expect(try #require(wrapped.unwrapping(box)).layout == tree.layout)
    }

    /// 2つ以上の行をまたぐ子が最後の行を高くしたら、その行の視覚上の下端にも数え、次の行と重ねない。
    @Test func spanningChildDoesNotOverlapTheNextRow() throws {
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], children: [
            StackLayoutChild(.part(.avatar), rowSpan: 2),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.handle)),
            StackLayoutChild(.part(.body), columnSpan: 2),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            switch part {
            case .avatar: StackLayoutMeasure(size: CGSize(width: 40, height: 100))
            case .name, .handle: StackLayoutMeasure(size: CGSize(width: 50, height: 20), visualTop: 3, visualBottom: 4)
            case .body: StackLayoutMeasure(size: CGSize(width: width, height: 60))
            default: nil
            }
        })
        #expect(try #require(result.frames[.body]).minY >= #require(result.frames[.avatar]).maxY)
    }

    /// グリッドの子のコンテナが読めずに空になっても、空白にしてマスを残す。
    @Test func unreadableBoxInGridKeepsItsCell() throws {
        let text = #"{"version":2,"root":{"grid":{"columns":["fit","fill"],"children":[{"stack":{"axis":"vertical","children":[{"part":"futurePart"}]}},{"part":"body"},{"part":"avatar"}]}}}"#
        let layout = try PostLayoutFile.read(Data(text.utf8)).get()
        let cell = try #require(PostLayoutTree(layout).cell(of: .part(.body)))
        #expect(cell.row == 0 && cell.column == 1)
    }

    /// グリッドを入れ子にしても、同じ幅の部品を測り直さない。
    @Test func nestedGridsMeasureEachPartOnce() throws {
        var node = Node.part(.body)
        for _ in 0..<8 {
            node = .grid(StackLayoutGrid(columns: [.fill], children: [StackLayoutChild(node)]))
        }
        var calls = 0
        _ = try #require(StackLayout.layout(node, width: 300) { _, width in
            calls += 1
            return StackLayoutMeasure(size: CGSize(width: width, height: 20))
        })
        #expect(calls == 1)
    }

    /// 出ていない列の固定幅と間隔は、中身に合わせる列の幅から引かない。
    @Test func hiddenFixedColumnDoesNotNarrowFitColumn() throws {
        let node = Node.grid(StackLayoutGrid(columns: [.fixed(200), .fit], columnSpacing: 8, children: [
            StackLayoutChild(.part(.name)), StackLayoutChild(.part(.body)),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            part == .body ? StackLayoutMeasure(size: CGSize(width: width, height: 20)) : nil
        })
        #expect(result.frames[.body]?.width == 300)
    }

    /// 標準のレイアウトからアバターを外すと、アイコンは行の左余白へはみ出すが、ルートのグリッドは既定ではクリッピングしないため、アイコンを切らずに表示する。
    /// 投稿コンテキストのコンテナは末尾をフェードさせるが、左へはみ出させたアイコンはコンテナの枠内として扱うため、フェードは右へはみ出した文字にだけかかる。
    @Test func contextSymbolStaysVisibleWithoutAvatar() throws {
        let layout = PostLayout.standard.removing([.avatar])
        let result = try #require(StackLayout.layout(layout.stackNode { _ in 4 }, width: 100) { part, width in
            switch part {
            case .contextSymbol: StackLayoutMeasure(size: CGSize(width: 12, height: 12), firstBaseline: 10)
            case .contextText: StackLayoutMeasure(size: CGSize(width: 300, height: 16), firstBaseline: 12)
            case .body: StackLayoutMeasure(size: CGSize(width: width, height: 20))
            default: nil
            }
        })
        let symbol = try #require(result.frames[.contextSymbol])
        #expect(symbol.maxX < 0)
        #expect(result.overflows[.contextSymbol] == nil)
        #expect(result.overflows[.contextText]?.trailingFades.isEmpty == false)
    }

    /// ベースラインで揃えるグリッドを、上端で揃える横並びに置いても、外へ返す上端の基準は最初の行の子の上端にする。
    @Test func baselineGridReportsVisualTopToParent() throws {
        let grid = Node.grid(StackLayoutGrid(columns: [.fill], alignment: .firstBaseline, children: [StackLayoutChild(.part(.name))]))
        let root = Node.stack(StackLayoutStack(axis: .horizontal, alignment: .textTop, children: [StackLayoutChild(grid), StackLayoutChild(.part(.avatar), length: .fit)]))
        let result = try #require(StackLayout.layout(root, width: 300) { part, width in
            part == .avatar ? StackLayoutMeasure(size: CGSize(width: 40, height: 40)) : StackLayoutMeasure(size: CGSize(width: width, height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
        })
        #expect(try #require(result.frames[.name]).minY + 3 == #require(result.frames[.avatar]).minY)
    }

    /// 列の種類が混ざったグリッドを入れ子にしても、同じコンポーネントを同じ幅で測り直さない。
    @Test func mixedNestedGridsMeasureEachWidthOnce() throws {
        var node = PostLayout.Node.part(.body)
        for part in [PostLayoutPart.avatar, .name, .handle, .time, .visibility, .edited, .contextText] {
            node = .grid(PostLayout.Grid(columns: [.fit, .fill], columnGap: .length(8), children: [.part(part), PostLayout.Child(node)]))
        }
        var bodyCalls = 0
        var bodyWidths: Set<CGFloat> = []
        _ = try #require(StackLayout.layout(PostLayout(root: node).stackNode { _ in 0 }, width: 400) { part, width in
            if part == .body {
                bodyCalls += 1
                bodyWidths.insert(width)
            }
            return StackLayoutMeasure(size: CGSize(width: part == .body ? width : 20, height: 20))
        })
        #expect(bodyCalls == bodyWidths.count)
    }

    /// ドラッグで並べ替えて空白しか残らなくなったコンテナは、メニューで外したときと同じく消す。
    @Test func rearrangingPrunesSpacerOnlyBox() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            PostLayout.Child(.grid(PostLayout.Grid(columns: [.fit, .fill], children: [.spacer, .part(.name)]))),
            .part(.body),
        ])))
        let tree = PostLayoutTree(layout)
        let inner = try #require(tree.root.children.first)
        let spacer = try #require(inner.children.first?.id)
        let changed = try #require(tree.rearranged { id in
            if id == tree.root.id { return [inner.id, .part(.name), .part(.body)] }
            if id == inner.id { return [spacer] }
            return []
        })
        #expect(try PostLayoutFile.read(PostLayoutFile.write(changed.layout)).get() == changed.layout)
    }

    /// 右に寄せた横並びでは、「整列の基準にしない」子を除いた中身を右に寄せ、付けた子はその左に置く。付けた子は寄せる幅に数えない。
    @Test(arguments: [(StackLayoutStack<PostLayoutPart>.Justification.end, CGFloat(200)), (.center, 100)])
    func justifiedRowPlacesExcludedChildBeforeContent(justification: StackLayoutStack<PostLayoutPart>.Justification, nameX: CGFloat) throws {
        let row = Node.stack(StackLayoutStack(axis: .horizontal, justification: justification, overflow: .visible, children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.name), length: .fit, spacingBefore: 4),
        ]))
        let root = Node.grid(StackLayoutGrid(columns: [.fill, .fit], children: [StackLayoutChild(row), StackLayoutChild(.part(.avatar))]))
        let result = try #require(StackLayout.layout(root, width: 300) { part, _ in
            switch part {
            case .contextSymbol: StackLayoutMeasure(size: CGSize(width: 12, height: 12))
            case .name: StackLayoutMeasure(size: CGSize(width: 60, height: 20))
            default: StackLayoutMeasure(size: CGSize(width: 40, height: 100))
            }
        })
        #expect(result.frames[.name]?.minX == nameX)
        #expect(result.frames[.contextSymbol]?.maxX == nameX - 4)
    }

    /// 「整列の基準にしない」子は、横並びの外に出ても、その横並びのはみ出しの扱い（切る・ぼかす）を受けない。
    @Test func excludedChildIsNotClippedByItsRow() throws {
        let row = Node.stack(StackLayoutStack(axis: .horizontal, overflow: .fade(20), children: [
            StackLayoutChild(.part(.contextSymbol), length: .fit, excludedFromAlignment: true),
            StackLayoutChild(.part(.contextText), length: .fit, spacingBefore: 4),
        ]))
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], overflow: .visible, children: [
            StackLayoutChild(.part(.avatar)),
            StackLayoutChild(row),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300, measure: Self.measure))
        let symbol = try #require(result.frames[.contextSymbol])
        let text = try #require(result.frames[.contextText])
        #expect(symbol.maxX == text.minX - 4)
        #expect(result.overflows[.contextSymbol] == nil)
    }

    /// ドラッグで投稿のコンテキストの部品をすべてほかのコンテナへ移しても、コンテナのあったマスに空白を残し、アバターのマスをずらさない。
    @Test func draggingAllContextPartsKeepsAvatarCell() throws {
        var tree = PostLayoutTree(.standard)
        let before = try #require(tree.cell(of: .part(.avatar)))
        let target = try #require(tree.root.children.last?.id)
        for part in [PostLayoutPart.contextSymbol, .contextAvatar, .contextText] {
            let source = try #require(tree.location(of: .part(part))).parent
            let previous = tree
            tree = try #require(tree.rearranged { id in
                let children = previous.item(id)?.children.map(\.id) ?? []
                if id == source { return children.filter { $0 != .part(part) } }
                if id == target { return children + [.part(part)] }
                return children
            })
        }
        #expect(tree.cell(of: .part(.avatar)) == before)
    }

    /// またいで伸ばしたコンテナの中身を下に寄せても、次の行と重ねない。
    @Test func stretchedSpanningBoxDoesNotOverlapNextRow() throws {
        let box = Node.stack(StackLayoutStack(axis: .vertical, justification: .end, children: [StackLayoutChild(.part(.time), length: .fit)]))
        let node = Node.grid(StackLayoutGrid(columns: [.fit, .fill], children: [
            StackLayoutChild(box, rowSpan: 2),
            StackLayoutChild(.part(.name)),
            StackLayoutChild(.part(.handle)),
            StackLayoutChild(.part(.body), columnSpan: 2),
        ]))
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            switch part {
            case .time: StackLayoutMeasure(size: CGSize(width: 30, height: 5))
            case .name, .handle: StackLayoutMeasure(size: CGSize(width: 50, height: 20), visualTop: 0, visualBottom: 10)
            case .body: StackLayoutMeasure(size: CGSize(width: width, height: 60))
            default: nil
            }
        })
        #expect(try #require(result.frames[.body]).minY >= #require(result.frames[.time]).maxY)
    }

    /// コンテンツ幅に合わせる列に置いた、中央寄せの横並びは、コンテンツの幅だけを取る。利用可能な幅いっぱいを取ると、ほかの列の幅がなくなり、名前や本文が表示されない。
    @Test(arguments: [PostLayout.Justification.start, .center, .end])
    func justifiedBoxInAFitColumnTakesItsContentWidth(justification: PostLayout.Justification) throws {
        let wrapped = try #require(PostLayoutTree(.standard).wrapping(.part(.avatar), in: .horizontal))
        let boxID = try #require(wrapped.location(of: .part(.avatar))).parent
        var box = try #require(wrapped.item(boxID)?.box)
        box.justification = justification
        let layout = try #require(wrapped.setting(box, of: boxID)).layout
        let result = try #require(StackLayout.layout(layout.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.minX == 0)
        #expect(avatar.width == 40)
        #expect(try #require(result.frames[.body]).width == 252)
    }

    /// 隣の子がアバターより低く、行の高さで伸ばし直さないときも、中身に合わせる列の寄せた横並びは、列の中に収まる。
    @Test(arguments: [StackLayoutStack<PostLayoutPart>.Justification.center, .end])
    func justifiedBoxBesideAShorterChildStaysInItsColumn(justification: StackLayoutStack<PostLayoutPart>.Justification) throws {
        let box = Node.stack(StackLayoutStack(axis: .horizontal, justification: justification, children: [StackLayoutChild(.part(.avatar), length: .fit)]))
        let grid = StackLayoutGrid<PostLayoutPart>(columns: [.fit, .fill], columnSpacing: 8, children: [
            StackLayoutChild(box, length: .fit),
            StackLayoutChild(.part(.name)),
        ])
        let result = try #require(StackLayout.layout(.grid(grid), width: 300, measure: Self.measure))
        let avatar = try #require(result.frames[.avatar])
        #expect(avatar.minX == 0)
        #expect(avatar.maxX == 40)
        #expect(try #require(result.frames[.name]).minX == 48)
    }

    /// 中身に合わせる列のコンテナをマスの幅で測り直しても、中の部品は、同じ幅では測り直さない。入れ子にすると、測る回数が段ごとに増えるため。
    @Test func nestedFitGridsDoNotRemeasureParts() throws {
        var node = Node.part(.avatar)
        for _ in 0..<7 {
            node = .grid(StackLayoutGrid(columns: [.fit], children: [StackLayoutChild(node)]))
        }
        var widths: [CGFloat] = []
        _ = StackLayout.layout(node, width: 300) { part, width in
            widths.append(width)
            return StackLayoutMeasure(size: CGSize(width: min(width, 40), height: 40))
        }
        #expect(widths.count == Set(widths).count, "同じ幅で測り直した: \(widths)")
    }
}
