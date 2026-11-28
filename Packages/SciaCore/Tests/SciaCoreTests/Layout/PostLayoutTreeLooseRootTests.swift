import CoreGraphics
import SciaTesting
import Testing
@testable import SciaCore

/// ルートに2つ以上並べた木（docs/post-layout.mdの「編集画面」）。
struct PostLayoutTreeLooseRootTests {
    /// 名前、本文、メディアを縦に並べ、本文とメディアを横並びのコンテナに入れたレイアウト。
    private static let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
        .part(.name),
        .stack(.horizontal, gap: .level(.s2), [.part(.body), .part(.media, length: .fixed(80))]),
    ])))

    /// 木のリストの並べ替えを、`topLevel`とコンテナごとの子で当てる。
    private static func rearranged(_ tree: PostLayoutTree, topLevel: [PostLayoutTree.ID], moving id: PostLayoutTree.ID) -> PostLayoutTree? {
        tree.rearranged(topLevel: topLevel) { parent in
            (tree.item(parent)?.children.map(\.id) ?? []).filter { $0 != id }
        }
    }

    /// ルートのコンテナの外へ出すと、ルートに並べた木になり、見本と保存はその並びを縦並びで囲んだレイアウトにする。
    @Test func movingOutOfRootMakesLooseRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        #expect(loose.isLoose)
        #expect(loose.topLevelItems.map(\.id) == [tree.root.id, .part(.name)])
        #expect(loose.layout.root.children.count == 2)
        #expect(loose.layout.parts == [.body, .media, .name])
        // 保存したレイアウトから開くと、囲んだ縦並びをルートのコンテナとして見せる。
        let reopened = PostLayoutTree(loose.layout)
        #expect(!reopened.isLoose)
        #expect(reopened.root.box?.axis == .vertical)
        #expect(reopened.topLevelItems.count == 1)
    }

    /// ルートの並びが1つに戻ったら、囲まずにそれをルートにする。
    @Test func singleTopLevelBoxBecomesRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        let back = try #require(loose.rearranged(topLevel: [tree.root.id]) { parent in
            parent == tree.root.id ? [.part(.name)] + (tree.root.children.dropFirst().map(\.id)) : (loose.item(parent)?.children.map(\.id) ?? [])
        })
        #expect(!back.isLoose)
        #expect(back.root.id == tree.root.id)
        #expect(back.layout.parts == [.name, .body, .media])
    }

    /// ルートに部品が1つだけ残ったら、何も置いていないところへ置いたときと同じく横並びで囲む。
    @Test func singleTopLevelPartIsWrappedInHorizontal() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        let single = try #require(loose.removing(tree.root.id))
        #expect(!single.isLoose)
        #expect(single.root.box?.axis == .horizontal)
        #expect(single.layout.parts == [.name])
    }

    /// 空白は、ルートの並びには置けるが、空白の「レイアウトに置く」はルートがグリッド1つのときだけ。
    @Test func spacerCanBePlacedAtLooseRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        let withSpacer = try #require(loose.moving(.newSpacer, into: loose.root.id, at: 1))
        #expect(withSpacer.topLevelItems.count == 3)
        #expect(withSpacer.topLevelItems[1].isSpacer)
        #expect(loose.placingSpacer() == nil)
        // ルートの並びの空白は、保存するレイアウトに入れない。
        #expect(withSpacer.layout == loose.layout)
    }

    /// 部品の「レイアウトに置く」は、ルートに並べているときはルートの並びの最後に置く。
    @Test func placingPartAppendsToTopLevel() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        let placed = try #require(loose.placing(.time))
        #expect(placed.topLevelItems.last?.id == .part(.time))
    }

    /// 「すき間を整える」は、ルートの並びを囲んだ縦並びで呼べる。
    @Test func tidyingWorksOnLooseRoot() throws {
        let tree = PostLayoutTree(Self.layout)
        let loose = try #require(Self.rearranged(tree, topLevel: [tree.root.id, .part(.name)], moving: .part(.name)))
        let tidied = try #require(loose.tidyingSpacing(in: loose.root.id))
        #expect(tidied.isLoose)
        #expect(tidied.topLevelItems.count == 2)
    }
}

/// ルートに並べた木を、設定に保存して読み戻したとき。
@Suite(.scratch)
@MainActor
struct PostLayoutTreeLooseRootSettingsTests {
    private func gridTree() -> PostLayoutTree {
        PostLayoutTree(PostLayout(root: .grid(PostLayout.Grid(columns: [.fill, .fill], children: [
            .part(.name), .spacer, .part(.body),
        ]))))
    }

    /// グリッドの空白を、ルートの並びへ出した木。
    private func spacerOutsideGrid() throws -> PostLayoutTree {
        let tree = gridTree()
        let spacer = tree.root.children[1].id
        return try #require(tree.rearranged(topLevel: [spacer, tree.root.id]) { parent in
            (tree.item(parent)?.children.map(\.id) ?? []).filter { $0 != spacer }
        })
    }

    /// 編集画面は変えるたびに設定へ保存し、読み戻したレイアウトが編集中の木と違えば木を作り直す。ルートに置いた空白は保存するレイアウトに入れないので、読み戻しても同じで、木の空白は残る。
    @Test func settingsRoundTripKeepsLooseSpacerInTree() throws {
        let loose = try spacerOutsideGrid()
        let settings = AppSettings(defaults: TestScratch.defaults("PostLayoutTreeLooseRoot.settings"))
        settings.postLayout = loose.layout
        #expect(settings.postLayout == loose.layout)
        #expect(loose.topLevelItems.count == 2)
        #expect(loose.topLevelItems[0].isSpacer)
    }

    /// ルートの並びの空白は数えないので、見本のガイド線の番号と木の番号がそろう。
    @Test func guidePathsSkipLooseSpacers() throws {
        let loose = try spacerOutsideGrid()
        let result = try #require(StackLayout.layout(loose.layout.taggingGuides().stackNode { _ in 8 }, width: 200) { _, width in
            StackLayoutMeasure(size: CGSize(width: width, height: 20))
        })
        let grid = loose.topLevelItems[1]
        #expect(result.guides.contains { $0.tag == loose.path(of: grid.id) })
        #expect(loose.path(of: loose.topLevelItems[0].id) == nil)
    }

    /// ルートの並びが1つに戻ってルートになったコンテナは、子のときの指定（余白、表示の条件）を持たない。開き直したときと同じに振る舞う。
    @Test func promotedContainerDropsChildSettings() throws {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.name),
            PostLayout.Child(.stack(PostLayout.Stack(axis: .horizontal, children: [.part(.body), .part(.media)])),
                             padding: PostLayout.Padding(leading: 25), visibility: .spoilerOpened),
        ]))))
        let inner = tree.root.children[1].id
        let loose = try #require(tree.rearranged(topLevel: [tree.root.id, inner]) { parent in
            (tree.item(parent)?.children.map(\.id) ?? []).filter { $0 != inner }
        })
        let promoted = try #require(loose.removing(.name))
        #expect(!promoted.isLoose)
        #expect(promoted.root.id == inner)
        func split(_ tree: PostLayoutTree) throws -> PostLayoutTree {
            try #require(tree.rearranged(topLevel: [tree.root.id, .part(.body)]) { parent in
                (tree.item(parent)?.children.map(\.id) ?? []).filter { $0 != .part(.body) }
            })
        }
        #expect(try split(promoted).layout == split(PostLayoutTree(promoted.layout)).layout)
        #expect(try split(promoted).layout.showing(spoilerOpened: false, actionBarOpened: false).parts == [.media, .body])
    }
}
