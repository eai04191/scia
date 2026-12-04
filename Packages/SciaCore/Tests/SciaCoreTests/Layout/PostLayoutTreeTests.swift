import CoreGraphics
import Testing
@testable import SciaCore

struct PostLayoutTreeTests {
    /// 名前、本文、メディアを縦に並べ、本文とメディアを横並びのコンテナに入れたレイアウト。
    private static let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
        .part(.name),
        .stack(.horizontal, gap: .level(.s2), [.part(.body), .part(.media, length: .fixed(80), padding: PostLayout.Padding(leading: 4))]),
    ])))

    private static func box(containing part: PostLayoutPart, in tree: PostLayoutTree) throws -> PostLayoutTree.ID {
        try #require(tree.location(of: .part(part))).parent
    }

    @Test func roundTripKeepsTheLayout() {
        #expect(PostLayoutTree(Self.layout).layout == Self.layout)
        #expect(PostLayoutTree(.standard).layout == .standard)
    }

    /// 部品1つだけのレイアウトは、縦並びのコンテナに入れて正規化する。
    @Test func singlePartRootIsBoxed() {
        let tree = PostLayoutTree(PostLayout(root: .part(.body)))
        #expect(tree.root.box?.axis == .vertical)
        #expect(tree.layout.parts == [.body])
    }

    @Test func movingUpAndDownSwapsSiblings() throws {
        let tree = PostLayoutTree(Self.layout)
        let up = try #require(tree.movingUp(.part(.media)))
        #expect(up.layout.parts == [.name, .media, .body])
        let down = try #require(up.movingDown(.part(.media)))
        #expect(down.layout.parts == [.name, .body, .media])
        #expect(tree.movingUp(.part(.name)) == nil)
    }

    /// コンテナから出した子要素は、コンテナのすぐ後ろに移動する。子要素がなくなったコンテナは削除される。
    @Test func movingOutPlacesAfterTheBoxAndDropsEmptyBoxes() throws {
        let tree = PostLayoutTree(Self.layout)
        let out = try #require(tree.movingOut(.part(.media)))
        #expect(out.layout.parts == [.name, .body, .media])
        #expect(try Self.box(containing: .media, in: out) == out.root.id)
        let both = try #require(out.movingOut(.part(.body)))
        #expect(both.root.children.allSatisfy { $0.box == nil })
    }

    @Test func movingIntoPreviousAppendsToThePreviousBox() throws {
        let tree = PostLayoutTree(Self.layout)
        let out = try #require(tree.movingOut(.part(.media)))
        let back = try #require(out.movingIntoPrevious(.part(.media)))
        #expect(try Self.box(containing: .media, in: back) == Self.box(containing: .body, in: back))
        #expect(back.layout.parts == [.name, .body, .media])
        #expect(tree.movingIntoPrevious(.part(.name)) == nil)
    }

    /// コンテナを自分自身の中へは移動できない。
    @Test func boxCannotMoveIntoItself() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        #expect(tree.moving(box, into: box, at: 0) == nil)
    }

    /// コンテナで包むと、新しいコンテナが子要素の長さと余白を引き継ぎ、解除すると元に戻る。
    @Test func wrappingAndUnwrappingRoundTrip() throws {
        let tree = PostLayoutTree(Self.layout)
        let wrapped = try #require(tree.wrapping(.part(.media), in: .vertical))
        let box = try Self.box(containing: .media, in: wrapped)
        #expect(wrapped.item(box)?.padding == PostLayout.Padding(leading: 4))
        #expect(wrapped.item(box)?.length == .fixed(80))
        #expect(wrapped.item(.part(.media))?.padding == .zero)
        // 新しいコンテナ内の間隔は、部品のみの縦並びなのでレベル2（s2）になる。
        #expect(wrapped.item(box)?.box?.gap == .level(.s2))
        let unwrapped = try #require(wrapped.unwrapping(box))
        #expect(unwrapped.layout == Self.layout)
    }

    @Test func placingAndRemovingParts() throws {
        let tree = PostLayoutTree(Self.layout)
        #expect(tree.unplacedParts.contains(.time))
        let placed = try #require(tree.placing(.time))
        #expect(placed.layout.parts.last == .time)
        #expect(!placed.unplacedParts.contains(.time))
        let removed = try #require(placed.removing(.time))
        #expect(removed.layout == Self.layout)
        // 最後の部品を外すと、何も置いていないツリーになる。
        let one = try #require(PostLayoutTree(PostLayout(root: .part(.body))).removing(.body))
        #expect(one.isEmpty)
    }

    /// ファイルのネスト上限を超える深さには包めない。
    @Test func wrappingStopsAtTheDepthLimit() {
        var tree = PostLayoutTree(PostLayout(root: .part(.body)))
        for _ in 1..<PostLayoutFile.maximumDepth {
            guard let next = tree.wrapping(.part(.body), in: .vertical) else {
                Issue.record("上限より浅いのに包めない")
                return
            }
            tree = next
        }
        #expect(tree.wrapping(.part(.body), in: .vertical) == nil)
        #expect(PostLayoutFile.read(PostLayoutFile.write(tree.layout)) == .success(tree.layout))
    }

    /// 縦並びに変更したコンテナは、横並びでしか使わないベースライン揃えをリセットする。寄せ位置は縦並びでも上下の配置に使うため残す。
    @Test func verticalBoxDropsHorizontalOnlySettings() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        let set = try #require(tree.setting(PostLayoutTree.Box(axis: .vertical, alignment: .firstBaseline, justification: .end, gap: .level(.s3)), of: box))
        #expect(set.item(box)?.box == PostLayoutTree.Box(axis: .vertical, alignment: .start, justification: .end, gap: .level(.s3)))
    }

    /// ドラッグで並べ替えた順序でツリーを再構築する。別のコンテナへ移した部品はそのコンテナに入り、並びから消えた部品は外れ、新しく追加された部品は配置される。
    @Test func rearrangedFollowsTheNewOrder() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        let rearranged = try #require(tree.rearranged { id in
            switch id {
            case tree.root.id: [box, .part(.time)]
            case box: [.part(.name), .part(.body)]
            default: []
            }
        })
        #expect(rearranged.layout.parts == [.name, .body, .time])
        #expect(try Self.box(containing: .name, in: rearranged) == box)
        #expect(rearranged.item(.part(.time))?.length == .fit)
        // 部品の下に子要素を配置した構造にはできない。
        #expect(tree.rearranged { id in id == tree.root.id ? [.part(.name)] : id == .part(.name) ? [.part(.body)] : [] } == nil)
    }

    /// コンテナの最後の子要素をコンテナから出すと、空になったコンテナがあった位置に配置される。先にコンテナを削除すると、後ろの要素の後ろへずれてしまう。
    @Test func movingTheLastChildOutKeepsItsPlace() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.vertical, [.part(.body)]), .part(.name), .part(.media),
        ]))))
        let out = try #require(tree.movingOut(.part(.body)))
        #expect(out.layout.parts == [.body, .name, .media])
        // 移動先の祖先が移動によって空になるネスト構造でも移動できる。
        let nested = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.vertical, [.stack(.vertical, [.part(.body)])]), .part(.name),
        ]))))
        #expect(nested.movingOut(.part(.body)) != nil)
    }

    /// 1つだけの子要素をコンテナで囲んでから解除すると、コンテナへ移っていた優先度と整列の基準も子要素に戻る。
    @Test func unwrappingASingleChildRestoresItsSettings() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.contextText, excludedFromAlignment: true), .part(.time, length: .fit, padding: PostLayout.Padding(top: 2), priority: 1),
        ]))))
        let time = try #require(tree.wrapping(.part(.time), in: .horizontal))
        let timeBox = try #require(time.location(of: .part(.time))).parent
        #expect(try #require(time.unwrapping(timeBox)).layout == tree.layout)
        let context = try #require(tree.wrapping(.part(.contextText), in: .horizontal))
        let contextBox = try #require(context.location(of: .part(.contextText))).parent
        #expect(try #require(context.unwrapping(contextBox)).layout == tree.layout)
    }

    /// ルートのコンテナも囲める。囲むと、元のルートは新しいルートコンテナの最初の子要素になる。
    @Test func wrappingTheRootMakesANewRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let wrapped = try #require(tree.wrapping(tree.root.id, in: .horizontal))
        #expect(wrapped.root.box?.axis == .horizontal)
        #expect(wrapped.root.children.map(\.id) == [tree.root.id])
        #expect(wrapped.layout.parts == tree.layout.parts)
    }

    /// コンテナを削除すると、中の部品ごとレイアウトから外れて未配置になる。
    @Test func removingABoxRemovesItsParts() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        let removed = try #require(tree.removing(box))
        #expect(removed.layout.parts == [.name])
        #expect(removed.unplacedParts.contains(.body) && removed.unplacedParts.contains(.media))
    }

    /// ルートのコンテナを削除すると、すべての部品が未配置になり、中身のない縦並びコンテナをルートとした空のレイアウトとして保存される。
    /// そこから部品を配置すると、追加した数に関わらず、その部品だけを縦並びのコンテナに配置したレイアウトになる。
    @Test func removingTheRootEmptiesTheTree() throws {
        let tree = PostLayoutTree(Self.layout)
        let empty = try #require(tree.removing(tree.root.id))
        #expect(empty.isEmpty)
        #expect(empty.placedParts.isEmpty)
        #expect(empty.unplacedParts == PostLayoutPart.allCases)
        let emptyLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [])))
        #expect(empty.layout == emptyLayout)
        #expect(PostLayoutFile.read(PostLayoutFile.write(empty.layout)) == .success(emptyLayout))
        #expect(PostLayoutTree(emptyLayout).isEmpty)
        #expect(empty.removing(empty.root.id) == nil)
        let placed = try #require(empty.placing(.name))
        #expect(placed.layout == PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.name, length: .fit)]))))
    }

    /// 空の横並びコンテナをルートにしたファイルを読み込んでも、未配置の状態から新しく置く部品は縦並びコンテナに入る。読み込み元のルート種別によって配置先のコンテナを変えないため。
    @Test func importedEmptyHorizontalRootPlacesIntoVertical() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: []))))
        #expect(tree.isEmpty)
        let placed = try #require(tree.placing(.name)?.placing(.body))
        #expect(placed.layout == PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.name, length: .fit), .part(.body, length: .fit)]))))
    }

    /// 折りたたんだコンテナの表示名は、中の部品を括弧内に並べ、区切り範囲は部品間の「・」だけを指す。
    @Test func collapsedTitleListsPartsInBrackets() {
        let title = PostLayoutEditorTexts.collapsedTitle(of: .horizontal, parts: [.name, .handle, .time])
        #expect(title.text == "横並び（名前・ハンドル・時刻）")
        #expect(title.separators.map { String(title.text[$0]) } == ["・", "・"])
        #expect(title.separators.first.map { String(title.text[title.text.startIndex..<$0.lowerBound]) } == "横並び（名前")
    }

    /// 最後の部品を外して空になったときも、ルートを外したときと同じく、次に置く部品は縦並びのコンテナに入る。
    @Test func emptyingByRemovingTheLastPartAlsoResetsTheRoot() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, alignment: .end, justification: .end, children: [.part(.body)]))))
        let empty = try #require(tree.removing(.body))
        #expect(empty.isEmpty)
        #expect(empty.root.box == PostLayoutTree.Box(axis: .vertical, alignment: .start, justification: .start, gap: .none))
    }

    /// 包んで作成したコンテナの間隔は、子要素の構成から決める。横並びとグリッドの列は、部品のみならs1、コンテナを含む場合はs2にする。縦並びは、子にある縦並びより1段階大きくし、上限はs4とする。
    @Test func wrappingPicksGapFromTheShape() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, gap: .length(9), children: [
            .part(.name),
            .stack(.vertical, gap: .level(.s3), [.part(.body)]),
            .stack(.vertical, gap: .level(.s4), [.part(.media)]),
        ])))
        let tree = PostLayoutTree(layout)
        func wrappedGap(_ id: PostLayoutTree.ID, in kind: PostLayout.BoxKind) throws -> (PostLayout.Spacing?, PostLayout.Spacing?) {
            let wrapped = try #require(tree.wrapping(id, in: kind))
            let box = try #require(wrapped.root.children.first { $0.children.first?.id == id })
            return (box.box?.gap, box.box?.grid?.rowGap)
        }
        #expect(try wrappedGap(.part(.name), in: .horizontal).0 == .level(.s1))
        #expect(try wrappedGap(.part(.name), in: .grid) == (.level(.s1), .level(.s2)))
        let bodyBox = try Self.box(containing: .body, in: tree)
        #expect(try wrappedGap(bodyBox, in: .horizontal).0 == .level(.s2))
        #expect(try wrappedGap(bodyBox, in: .vertical).0 == .level(.s4))
        let mediaBox = try Self.box(containing: .media, in: tree)
        #expect(try wrappedGap(mediaBox, in: .vertical).0 == .level(.s4))
    }

    /// 縦並びの子要素を横並びで囲んでも、子要素の固定高さを幅として扱わない。
    @Test func wrappingInARowDoesNotTurnHeightIntoWidth() throws {
        let original = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body, length: .fixed(150))])))
        let changed = try #require(PostLayoutTree(original).wrapping(.part(.body), in: .horizontal)).layout
        let measure: (PostLayoutPart, CGFloat) -> StackLayoutMeasure? = { _, width in StackLayoutMeasure(size: CGSize(width: width, height: 100)) }
        let before = try #require(StackLayout.layout(original.stackNode { _ in 8 }, width: 300, measure: measure))
        let after = try #require(StackLayout.layout(changed.stackNode { _ in 8 }, width: 300, measure: measure))
        #expect(before.frames == after.frames)
    }
}
