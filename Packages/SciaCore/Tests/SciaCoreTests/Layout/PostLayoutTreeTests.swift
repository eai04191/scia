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

    /// 部品1つのレイアウトは、縦並びのコンテナに入れて直す。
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

    /// コンテナから出した子は、コンテナのすぐ後ろに来る。子がなくなったコンテナは残らない。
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

    /// コンテナを自分の中へは移せない。
    @Test func boxCannotMoveIntoItself() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        #expect(tree.moving(box, into: box, at: 0) == nil)
    }

    /// 包むと、新しいコンテナが子の長さと余白を受け継ぎ、解除すると元に戻る。
    @Test func wrappingAndUnwrappingRoundTrip() throws {
        let tree = PostLayoutTree(Self.layout)
        let wrapped = try #require(tree.wrapping(.part(.media), in: .vertical))
        let box = try Self.box(containing: .media, in: wrapped)
        #expect(wrapped.item(box)?.padding == PostLayout.Padding(leading: 4))
        #expect(wrapped.item(box)?.length == .fixed(80))
        #expect(wrapped.item(.part(.media))?.padding == .zero)
        // 新しいコンテナの中のすき間は、整えたときと同じく、部品だけの縦並びなので段2。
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
        // 最後の部品を外すと、何も置いていない木になる。
        let one = try #require(PostLayoutTree(PostLayout(root: .part(.body))).removing(.body))
        #expect(one.isEmpty)
    }

    /// ファイルの上限を超える深さには包めない。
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

    /// 縦並びにしたコンテナは、横並びでしか使わないベースラインの揃えを戻す。寄せ方は、縦並びでも上下に寄せるので残す。
    @Test func verticalBoxDropsHorizontalOnlySettings() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        let set = try #require(tree.setting(PostLayoutTree.Box(axis: .vertical, alignment: .firstBaseline, justification: .end, gap: .level(.s3)), of: box))
        #expect(set.item(box)?.box == PostLayoutTree.Box(axis: .vertical, alignment: .start, justification: .end, gap: .level(.s3)))
    }

    /// ドラッグで並べ替えた並びで作り直す。別のコンテナへ移した部品はそのコンテナに入り、並びから消えた部品は外れ、新しく並んだ部品は置かれる。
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
        // 部品の下に子を並べた並びは作れない。
        #expect(tree.rearranged { id in id == tree.root.id ? [.part(.name)] : id == .part(.name) ? [.part(.body)] : [] } == nil)
    }

    /// コンテナの最後の子をコンテナから出すと、子のなくなったコンテナの位置に入る。コンテナを先に消すと、後ろの子の後ろへずれる。
    @Test func movingTheLastChildOutKeepsItsPlace() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.vertical, [.part(.body)]), .part(.name), .part(.media),
        ]))))
        let out = try #require(tree.movingOut(.part(.body)))
        #expect(out.layout.parts == [.body, .name, .media])
        // 移す先の祖先が、移すことで空になる入れ子でも動かせる。
        let nested = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.vertical, [.stack(.vertical, [.part(.body)])]), .part(.name),
        ]))))
        #expect(nested.movingOut(.part(.body)) != nil)
    }

    /// 1つだけの子を囲んで解除すると、コンテナに移した優先度と整列の基準も子に戻る。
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

    /// ルートのコンテナも囲める。囲むと、前のルートは新しいルートのコンテナの最初の子になる。
    @Test func wrappingTheRootMakesANewRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let wrapped = try #require(tree.wrapping(tree.root.id, in: .horizontal))
        #expect(wrapped.root.box?.axis == .horizontal)
        #expect(wrapped.root.children.map(\.id) == [tree.root.id])
        #expect(wrapped.layout.parts == tree.layout.parts)
    }

    /// コンテナを外すと、中の部品ごとレイアウトから外れ、置いていない部品になる。
    @Test func removingABoxRemovesItsParts() throws {
        let tree = PostLayoutTree(Self.layout)
        let box = try Self.box(containing: .body, in: tree)
        let removed = try #require(tree.removing(box))
        #expect(removed.layout.parts == [.name])
        #expect(removed.unplacedParts.contains(.body) && removed.unplacedParts.contains(.media))
    }

    /// ルートのコンテナを外すと、何も残さず、すべての部品が置いていない部品になる。保存するレイアウトは、横並びに本文だけを置いたもの。
    /// そこから部品を置くと、その部品だけを横並びのコンテナに置いたレイアウトになる。
    @Test func removingTheRootEmptiesTheTree() throws {
        let tree = PostLayoutTree(Self.layout)
        let empty = try #require(tree.removing(tree.root.id))
        #expect(empty.isEmpty)
        #expect(empty.placedParts.isEmpty)
        #expect(empty.unplacedParts == PostLayoutPart.allCases)
        #expect(empty.layout == PostLayoutTree.emptyFallback)
        #expect(PostLayoutFile.read(PostLayoutFile.write(empty.layout)) == .success(PostLayoutTree.emptyFallback))
        #expect(empty.removing(empty.root.id) == nil)
        let placed = try #require(empty.placing(.name))
        #expect(placed.layout == PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s1), children: [.part(.name, length: .fit)]))))
    }

    /// 閉じたコンテナの名前は、中の部品をかっこで添え、区切りは部品のあいだだけを指す。
    @Test func collapsedTitleListsPartsInBrackets() {
        let title = PostLayoutEditorTexts.collapsedTitle(of: .horizontal, parts: [.name, .handle, .time])
        #expect(title.text == "横並び（名前・ハンドル・時刻）")
        #expect(title.separators.map { String(title.text[$0]) } == ["・", "・"])
        #expect(title.separators.first.map { String(title.text[title.text.startIndex..<$0.lowerBound]) } == "横並び（名前")
    }

    /// 最後の部品を外して空になったときも、ルートを外したときと同じく、次に置く部品は横並びのコンテナに入る。
    @Test func emptyingByRemovingTheLastPartAlsoResetsTheRoot() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, alignment: .end, justification: .end, children: [.part(.body)]))))
        let empty = try #require(tree.removing(.body))
        #expect(empty.isEmpty)
        #expect(empty.root.box == PostLayoutTree.Box(axis: .horizontal, alignment: .start, justification: .start, gap: .level(.s1)))
    }

    /// 組み込みのレイアウトと、アイコンの下を空けない並び、名前とハンドルを2段に分ける並びは、整えてもすき間が変わらない。
    @Test(arguments: [PostLayout.standard, .compact] + [(true, false), (false, true), (true, true)].map { PostLayout.standard(wrapsBelowAvatar: $0.0, stacksNames: $0.1) })
    func tidyingKeepsBuiltInSpacing(layout: PostLayout) throws {
        let tree = PostLayoutTree(layout)
        #expect(try #require(tree.tidyingSpacing(in: tree.root.id)).layout == layout)
    }

    /// 横並びは部品だけなら段1、コンテナを含めば段2。縦並びは段2で、直接の子の縦並びより1段大きくする。指定のコンテナの外は変えない。
    @Test func tidyingFollowsTheShape() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, gap: .length(9), children: [
            .part(.contextText),
            .stack(.horizontal, gap: .length(9), [.part(.name), .part(.handle)]),
            .stack(.vertical, gap: .length(9), [.part(.body), .stack(.horizontal, gap: .length(9), [.part(.media), .stack(.vertical, gap: .length(9), [.part(.poll)])])]),
            .part(.quote),
        ])))
        let tree = PostLayoutTree(layout)
        let tidied = try #require(tree.tidyingSpacing(in: tree.root.id))
        func gap(containing part: PostLayoutPart, in tree: PostLayoutTree) throws -> PostLayout.Spacing? {
            try tree.item(Self.box(containing: part, in: tree))?.box?.gap
        }
        #expect(try gap(containing: .name, in: tidied) == .level(.s1))
        #expect(try gap(containing: .poll, in: tidied) == .level(.s2))
        // 縦並びを含む横並びも、コンテナを含むので段2。
        #expect(try gap(containing: .media, in: tidied) == .level(.s2))
        // 横並びの中の縦並びは、直接の子ではないので数えない。
        #expect(try gap(containing: .body, in: tidied) == .level(.s2))
        #expect(tidied.root.box?.gap == .level(.s3))
        let bodyBox = try Self.box(containing: .body, in: tree)
        let inner = try #require(tree.tidyingSpacing(in: bodyBox))
        #expect(try gap(containing: .body, in: inner) == .level(.s2))
        #expect(try gap(containing: .name, in: inner) == .length(9))
        #expect(inner.root.box?.gap == .length(9))
    }

    /// 縦並びを入れ子にすると、外ほど1段ずつ大きくし、段4で止める。
    @Test func tidyingStopsAtTheLargestLevel() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.vertical, [.stack(.vertical, [.stack(.vertical, [.part(.body)])])]),
        ]))))
        let tidied = try #require(tree.tidyingSpacing(in: tree.root.id))
        var gaps: [PostLayout.Spacing?] = []
        var item: PostLayoutTree.Item? = tidied.root
        while let current = item, current.box != nil {
            gaps.append(current.box?.gap)
            item = current.children.first
        }
        #expect(gaps == [.level(.s4), .level(.s4), .level(.s3), .level(.s2)])
    }

    /// 縦並びの子を横並びで囲んでも、子の固定高さを幅にしない。
    @Test func wrappingInARowDoesNotTurnHeightIntoWidth() throws {
        let original = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body, length: .fixed(150))])))
        let changed = try #require(PostLayoutTree(original).wrapping(.part(.body), in: .horizontal)).layout
        let measure: (PostLayoutPart, CGFloat) -> StackLayoutMeasure? = { _, width in StackLayoutMeasure(size: CGSize(width: width, height: 100)) }
        let before = try #require(StackLayout.layout(original.stackNode { _ in 8 }, width: 300, measure: measure))
        let after = try #require(StackLayout.layout(changed.stackNode { _ in 8 }, width: 300, measure: measure))
        #expect(before.frames == after.frames)
    }
}
