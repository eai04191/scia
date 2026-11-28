import Testing
@testable import SciaCore

/// アバターの下を空けない並べ方と、名前とハンドルを2段に分ける並べ方（docs/post-header-layout.md）は、レイアウトの画面の操作だけで標準のレイアウトから組める。
struct PostHeaderLayoutEditingTests {
    private static func parent(of part: PostLayoutPart, in tree: PostLayoutTree) throws -> PostLayoutTree.ID {
        try #require(tree.location(of: .part(part))).parent
    }

    /// レイアウトの画面で`id`の行をドラッグし、`parent`の子の`index`番目（`id`を外したあとの並びで数える）に落としたときの並びで作り直す。
    private static func dragging(_ id: PostLayoutTree.ID, into parent: PostLayoutTree.ID, at index: Int, in tree: PostLayoutTree) throws -> PostLayoutTree {
        try #require(tree.rearranged { box in
            var children = tree.item(box)?.children.map(\.id).filter { $0 != id } ?? []
            if box == parent { children.insert(id, at: index) }
            return children
        })
    }

    /// 名前の行を文字の列からルートのグリッドへドラッグし、文字の列を2列に結合する。
    @Test func wrappingBelowAvatarIsReachableByEditing() throws {
        var tree = PostLayoutTree(.standard)
        let nameRow = try #require(tree.location(of: Self.parent(of: .name, in: tree))).parent
        let textColumn = try #require(tree.location(of: Self.parent(of: .body, in: tree))).parent
        let textColumnIndex = try #require(tree.location(of: textColumn)).index
        tree = try Self.dragging(nameRow, into: tree.root.id, at: textColumnIndex, in: tree)
        tree = try #require(tree.setting(rowSpan: 1, columnSpan: 2, of: textColumn))
        // グリッドの子は長さを使わないが、比べる形を揃えるため、組み立てと同じ既定の長さにする。
        let row = try #require(tree.item(nameRow))
        tree = try #require(tree.setting(length: .fill, padding: row.padding, priority: row.priority, excludedFromAlignment: row.excludedFromAlignment, of: nameRow))
        #expect(tree.layout.withoutKeys == PostLayout.standard(wrapsBelowAvatar: true, stacksNames: false).withoutKeys)
    }

    /// ハンドルを名前の横並びから投稿者と本文のグループの2番目へドラッグし、高さを中身に合わせる。
    @Test func stackingNamesIsReachableByEditing() throws {
        var tree = PostLayoutTree(.standard)
        let group = try Self.parent(of: .body, in: tree)
        tree = try Self.dragging(.part(.handle), into: group, at: 1, in: tree)
        let handle = try #require(tree.item(.part(.handle)))
        tree = try #require(tree.setting(length: .fit, padding: handle.padding, priority: handle.priority, excludedFromAlignment: handle.excludedFromAlignment, of: .part(.handle)))
        #expect(tree.layout.withoutKeys == PostLayout.standard(wrapsBelowAvatar: false, stacksNames: true).withoutKeys)
    }
}
