import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// レイアウトの子ごとの値を、親のプリセットのレイアウトの同じ子に従わせる（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
@Suite(.scratch)
@MainActor
struct LayoutValueInheritanceTests {
    /// アプリのプリセットを、標準を親にした「親」と、それを親にした「子」にしたときの、2つのプリセットを読み書きする設定。
    private struct Family {
        let parent: AppSettings
        let child: AppSettings
        let parentID: PresetID
        let childID: PresetID
    }

    private func family(_ name: String) throws -> Family {
        let settings = AppSettings(defaults: TestScratch.defaults("LayoutValueInheritanceTests.\(name)"))
        var ids: (PresetID, PresetID)?
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            let parent = try library.create(parent: .builtIn(.standard), name: "親")
            let child = try library.create(parent: parent, name: "子")
            try library.select(child, for: .app)
            ids = (parent, child)
        }
        let (parentID, childID) = try #require(ids)
        return Family(
            parent: AppSettings(store: settings.store, target: .preset(parentID)),
            child: AppSettings(store: settings.store, target: .preset(childID)),
            parentID: parentID, childID: childID
        )
    }

    private func padding(of part: PostLayoutPart, in settings: AppSettings) throws -> PostLayout.Padding {
        try #require(settings.layoutTree(PostLayoutPart.self).item(.part(part))).padding
    }

    /// `part`の余白を変えたツリーを保存する。
    @discardableResult
    private func setPadding(_ padding: PostLayout.Padding, of part: PostLayoutPart, in settings: AppSettings) throws -> PostLayoutTree {
        let tree = settings.layoutTree(PostLayoutPart.self)
        let item = try #require(tree.item(.part(part)))
        let changed = try #require(tree.setting(length: item.length, padding: padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, of: .part(part)))
        return settings.setLayoutTree(changed)
    }

    /// 変えた値は親が変わっても変わらず、変えていない値は親の新しい値に従う。
    @Test func unchangedValuesFollowTheParent() throws {
        let family = try family("follow")
        try setPadding(PostLayout.Padding(leading: 3), of: .avatar, in: family.child)
        try setPadding(PostLayout.Padding(top: 7, leading: 9), of: .avatar, in: family.parent)
        let padding = try padding(of: .avatar, in: family.child)
        #expect(padding.top == 7)
        #expect(padding.leading == 3)
    }

    /// 戻した値は親の値に従い、変えた値として示さない。変えた値がなくなりツリーの形も親と同じなら、レイアウトを変えていない状態に戻る。
    @Test func resettingAValueFollowsTheParent() throws {
        let family = try family("reset")
        try setPadding(PostLayout.Padding(top: 5), of: .avatar, in: family.parent)
        try setPadding(PostLayout.Padding(top: 11, leading: 2), of: .avatar, in: family.child)
        let top = LayoutValueRef<PostLayoutPart>(node: .part(.avatar), field: .paddingTop)
        let leading = LayoutValueRef<PostLayoutPart>(node: .part(.avatar), field: .paddingLeading)
        #expect(family.child.layoutValueModifications(PostLayoutPart.self).isModified(top))
        family.child.resetLayoutValues([top])
        #expect(try padding(of: .avatar, in: family.child) == PostLayout.Padding(top: 5, leading: 2))
        #expect(!family.child.layoutValueModifications(PostLayoutPart.self).isModified(top))
        #expect(family.child.layoutValueModifications(PostLayoutPart.self).isModified(leading))
        family.child.resetLayoutValues([leading])
        #expect(!family.child.isPostLayoutModified)
        #expect(family.child.postLayout == family.parent.postLayout)
    }

    /// コンテナの値も、親の同じコンテナの値に戻せる。ツリーを作り直しても、同じコンテナを指す。
    @Test func containerValuesCanBeReset() throws {
        let family = try family("box")
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let boxID = try #require(tree.location(of: .part(.body))).parent
        var box = try #require(tree.item(boxID)?.box)
        let parentGap = box.gap
        box.gap = .length(30)
        let changed = try #require(tree.setting(box, of: boxID))
        let saved = family.child.setLayoutTree(changed)
        let ref = try #require(saved.item(boxID)?.ref)
        let gap = LayoutValueRef<PostLayoutPart>(node: ref, field: .gap)
        let modifications = family.child.layoutValueModifications(PostLayoutPart.self)
        #expect(modifications.isModified(gap))
        #expect(modifications.isModified(node: ref))
        family.child.resetLayoutValues([gap])
        let reread = family.child.layoutTree(PostLayoutPart.self)
        #expect(reread.item(ref: ref)?.box?.gap == parentGap)
    }

    /// 自分で足したコンテナは、値を変えても変えた値として示さず、戻す先もない。
    @Test func addedContainersHaveNoParentValue() throws {
        let family = try family("added")
        let wrapped = try #require(family.child.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal))
        let saved = family.child.setLayoutTree(wrapped)
        let boxID = try #require(saved.location(of: .part(.body))).parent
        var box = try #require(saved.item(boxID)?.box)
        box.gap = .length(12)
        let edited = try #require(saved.setting(box, of: boxID))
        let changed = family.child.setLayoutTree(edited)
        let ref = try #require(changed.item(boxID)?.ref)
        let modifications = family.child.layoutValueModifications(PostLayoutPart.self)
        #expect(!modifications.canFollowParent(ref))
        #expect(!modifications.isModified(LayoutValueRef(node: ref, field: .gap)))
        #expect(modifications.canFollowParent(.part(.body)))
    }

    /// 子のプリセットで作ったコンテナのIDは、あとから親で作ったコンテナのIDと重ならない。重なると、関係のないコンテナの値に従ってしまう。
    @Test func containerKeysDoNotCollideAcrossPresets() throws {
        let family = try family("collide")
        let childTree = family.child.setLayoutTree(try #require(family.child.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal)))
        let parentTree = family.parent.setLayoutTree(try #require(family.parent.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal)))
        let childBox = try #require(childTree.location(of: .part(.body))).parent
        let parentBox = try #require(parentTree.location(of: .part(.body))).parent
        let childKey = try #require(childTree.item(childBox)?.key)
        let parentKey = try #require(parentTree.item(parentBox)?.key)
        #expect(childKey != parentKey)
    }

    /// 親で消したコンテナのIDを、子がまだ持っていれば、親で新しく作ったコンテナに振らない。振ると、子が関係のないコンテナの値に従ってしまう。
    @Test func removedContainerKeysAreNotReusedWhileAChildHoldsThem() throws {
        let family = try family("reuse")
        let wrapped = family.parent.setLayoutTree(try #require(family.parent.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal)))
        let oldBox = try #require(wrapped.location(of: .part(.body))).parent
        let oldKey = try #require(wrapped.item(oldBox)?.key)
        // 子は親のコンテナを受け継ぎ、ほかの値を変えて自分のレイアウトを持つ。
        try setPadding(PostLayout.Padding(leading: 3), of: .avatar, in: family.child)
        #expect(family.child.layoutTree(PostLayoutPart.self).refs.contains(.key(oldKey)))
        // 親はコンテナを解除し、別のコンテナを作る。
        let unwrapped = family.parent.setLayoutTree(try #require(wrapped.unwrapping(oldBox)))
        let rewrapped = family.parent.setLayoutTree(try #require(unwrapped.wrapping(.part(.name), in: .horizontal)))
        let newBox = try #require(rewrapped.location(of: .part(.name))).parent
        let newKey = try #require(rewrapped.item(newBox)?.key)
        #expect(newKey != oldKey)
    }

    /// 親のレイアウトの同じ子が持たない値には、戻す操作を出さない。グリッドでないコンテナの列や、親でルートだった子の余白には、戻す先がない。
    @Test func valuesTheParentDoesNotHoldCannotFollowIt() throws {
        let family = try family("held")
        try setPadding(PostLayout.Padding(leading: 3), of: .avatar, in: family.child)
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let modifications = family.child.layoutValueModifications(PostLayoutPart.self)
        let rootRef = try #require(tree.root.ref)
        let stackID = try #require(tree.location(of: .part(.body))).parent
        let stackRef = try #require(tree.item(stackID)?.ref)
        #expect(tree.item(stackID)?.box?.grid == nil)
        // 組み込みのレイアウトのルートはグリッドで、本文を含むコンテナは縦並び。
        #expect(modifications.canFollowParent(LayoutValueRef(node: rootRef, field: .columns)))
        #expect(!modifications.canFollowParent(LayoutValueRef(node: stackRef, field: .columns)))
        #expect(modifications.canFollowParent(LayoutValueRef(node: stackRef, field: .gap)))
        // ルートは子の値（余白など）を持たない。
        #expect(!modifications.canFollowParent(LayoutValueRef(node: rootRef, field: .paddingTop)))
        #expect(modifications.canFollowParent(LayoutValueRef(node: stackRef, field: .paddingTop)))
    }

    /// 親では縦並びのコンテナを子でグリッドにしても、コンテナの行から戻せば、列と行の間隔のインジケーターも消え、レイアウトを変えていない状態に戻る。
    @Test func resettingANodeClearsValuesTheParentDoesNotHold() throws {
        let family = try family("reset-grid")
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let stackID = try #require(tree.location(of: .part(.body))).parent
        var box = try #require(tree.item(stackID)?.box)
        #expect(box.grid == nil)
        box.grid = .init(columns: [.fit, .fill], rowGap: .length(5))
        let changed = family.child.setLayoutTree(try #require(tree.setting(box, of: stackID)))
        let ref = try #require(changed.item(stackID)?.ref)
        #expect(family.child.isPostLayoutModified)
        family.child.resetLayoutValues(of: [ref])
        #expect(!family.child.isPostLayoutModified)
        #expect(family.child.postLayout == family.parent.postLayout)
    }

    /// 親が置いていない部品の値は、行から戻しても変えた値のまま残る。あとで親が同じ部品を置いても、子の値は親の値に替わらない。
    @Test func resettingAPartTheParentDoesNotPlaceKeepsItsValues() throws {
        let family = try family("reset-absent")
        family.parent.setLayoutTree(try #require(family.parent.layoutTree(PostLayoutPart.self).removing(.media)))
        family.child.setLayoutTree(try #require(family.child.layoutTree(PostLayoutPart.self).placing(.media)))
        try setPadding(PostLayout.Padding(top: 6), of: .media, in: family.child)
        family.child.resetLayoutValues(of: [LayoutNodeRef<PostLayoutPart>.part(.media)])
        #expect(try padding(of: .media, in: family.child).top == 6)
        family.parent.setLayoutTree(try #require(family.parent.layoutTree(PostLayoutPart.self).placing(.media)))
        try setPadding(PostLayout.Padding(top: 2), of: .media, in: family.parent)
        #expect(try padding(of: .media, in: family.child).top == 6)
    }

    /// グリッドにしたコンテナの種類だけを親に戻しても、列のインジケーターが残る間は、コンテナの行に点と戻す操作を出し、行から戻せる。
    @Test func nodeStaysResettableWhileOnlyValuesTheParentDoesNotHoldRemain() throws {
        let family = try family("reset-kind-only")
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let stackID = try #require(tree.location(of: .part(.body))).parent
        var box = try #require(tree.item(stackID)?.box)
        box.grid = .init(columns: [.fit, .fill], rowGap: .length(5))
        let changed = family.child.setLayoutTree(try #require(tree.setting(box, of: stackID)))
        let ref = try #require(changed.item(stackID)?.ref)
        guard case .key(let key) = ref else { Issue.record("コンテナのIDがない"); return }
        family.child.resetLayoutValues([LayoutValueRef(node: ref, field: .kind)])
        let modifications = family.child.layoutValueModifications(PostLayoutPart.self)
        #expect(modifications.modifiedKeys.contains(key))
        family.child.resetLayoutValues(of: [ref])
        #expect(!family.child.isPostLayoutModified)
    }

    /// 外して置き直した部品は、置いたときの値のまま出し、親の値に替わらない。
    @Test func replacedPartsKeepTheirValues() throws {
        let family = try family("replace")
        try setPadding(PostLayout.Padding(top: 8), of: .media, in: family.parent)
        let removed = try #require(family.child.layoutTree(PostLayoutPart.self).removing(.media))
        let saved = family.child.setLayoutTree(removed)
        let placed = family.child.setLayoutTree(try #require(saved.placing(.media)))
        #expect(placed.item(.part(.media))?.padding == .zero)
        #expect(try padding(of: .media, in: family.child) == .zero)
        #expect(family.child.layoutValueModifications(PostLayoutPart.self).isModified(node: .part(.media)))
    }

    /// 親を削除しても、子のレイアウトは変わらない。削除した親が変えた値は、子が変えた値として引き継ぐ。
    @Test func deletingTheParentKeepsTheChild() throws {
        let family = try family("delete")
        try setPadding(PostLayout.Padding(top: 7), of: .avatar, in: family.parent)
        try setPadding(PostLayout.Padding(top: 7, leading: 3), of: .avatar, in: family.child)
        try setPadding(PostLayout.Padding(top: 6), of: .media, in: family.parent)
        family.child.resetLayoutValues([LayoutValueRef<PostLayoutPart>(node: .part(.avatar), field: .paddingTop)])
        let before = family.child.postLayout
        try family.child.store.tryUpdateLibrary { library throws(PresetError) in
            try library.delete(family.parentID)
        }
        #expect(family.child.postLayout == before)
        #expect(try padding(of: .media, in: family.child).top == 6)
        #expect(family.child.layoutValueModifications(PostLayoutPart.self).isModified(LayoutValueRef<PostLayoutPart>(node: .part(.media), field: .paddingTop)))
    }

    /// 読み込んだレイアウトは、部品の値をすべて変えた値にする。親の値に替わらず、読み込んだとおりに出すため。
    @Test func importedLayoutsKeepTheirValues() throws {
        let family = try family("import")
        try setPadding(PostLayout.Padding(top: 4), of: .body, in: family.parent)
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.name), .part(.body)])))
        #expect(family.child.importPostLayout(PostLayoutFile.write(layout)) == nil)
        #expect(family.child.postLayout == layout)
        #expect(family.child.layoutValueModifications(PostLayoutPart.self).isModified(LayoutValueRef<PostLayoutPart>(node: .part(.body), field: .paddingTop)))
    }

    /// 書き出すファイルには、コンテナのIDを書かない。
    @Test func exportedFilesHaveNoKeys() throws {
        let family = try family("export")
        family.child.setLayoutTree(try #require(family.child.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal)))
        let text = try #require(String(data: family.child.postLayoutFileData, encoding: .utf8))
        #expect(!text.contains("\"key\""))
    }

    /// 通知と引用のレイアウトも、投稿と同じく受け継ぐ。
    @Test func notificationAndQuoteLayoutsFollowTheParent() throws {
        let family = try family("kinds")
        func check<Part: LayoutPart>(_: Part.Type, part: Part) throws {
            let tree = family.child.layoutTree(Part.self)
            let item = try #require(tree.item(.part(part)))
            let changed = try #require(tree.setting(length: item.length, padding: PartLayout<Part>.Padding(bottom: 13), priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, of: .part(part)))
            family.child.setLayoutTree(changed)
            let ref = LayoutValueRef<Part>(node: .part(part), field: .paddingBottom)
            #expect(family.child.layoutValueModifications(Part.self).isModified(ref))
            family.child.resetLayoutValues([ref])
            #expect(family.child.layoutTree(Part.self).item(.part(part))?.padding == item.padding)
        }
        try check(NotificationLayoutPart.self, part: try #require(NotificationLayout.standard.parts.first))
        try check(QuoteLayoutPart.self, part: try #require(QuoteLayout.standard.parts.first))
    }

    /// 部品の行の点と長押しは、その部品の値をまとめて扱う。コンテナの行の点は、IDで指す。
    @Test func modificationsGroupValuesByPartAndContainer() throws {
        let family = try family("group")
        try setPadding(PostLayout.Padding(top: 2, bottom: 3), of: .avatar, in: family.child)
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let boxID = try #require(tree.location(of: .part(.body))).parent
        var box = try #require(tree.item(boxID)?.box)
        box.gap = .length(30)
        let saved = family.child.setLayoutTree(try #require(tree.setting(box, of: boxID)))
        let key = try #require(saved.item(boxID)?.key)
        let modifications = family.child.layoutValueModifications(PostLayoutPart.self)
        #expect(modifications.modifiedParts == [.avatar])
        #expect(modifications.modifiedKeys == [key])
        #expect(modifications.inheritedKeys.contains(key))
        family.child.resetLayoutValues(of: [LayoutNodeRef<PostLayoutPart>.part(.avatar)])
        let after = family.child.layoutValueModifications(PostLayoutPart.self)
        #expect(after.modifiedParts.isEmpty)
        #expect(after.modifiedKeys == [key])
    }

    /// 読み込んでコンテナのIDだけが変わったときも、編集画面のツリーを替える。古いIDのまま編集を続けると、別の子の値として保存するため。
    @Test func refreshingReplacesTheTreeWhenOnlyKeysChange() throws {
        let family = try family("refresh-keys")
        let wrapped = try #require(family.child.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal))
        let editing = family.child.setLayoutTree(wrapped)
        // 同じレイアウトを読み込むと、IDを振り直す。
        family.child.postLayout = editing.layout.withoutKeys
        let fresh = family.child.layoutTree(PostLayoutPart.self)
        #expect(fresh.layout.withoutKeys == editing.layout.withoutKeys)
        #expect(fresh.layout != editing.layout)
        let refreshed = try #require(editing.refreshed(to: fresh))
        #expect(refreshed.isRebuilt)
        #expect(refreshed.tree.layout == fresh.layout)
    }

    /// 編集画面の外で値だけが変わったら、子の番号を保って再読み込みする。ツリーの形が変わったら作り直す。
    @Test func refreshingKeepsIDsWhenTheShapeIsTheSame() throws {
        let family = try family("refresh")
        let wrapped = try #require(family.child.layoutTree(PostLayoutPart.self).wrapping(.part(.body), in: .horizontal))
        let editing = family.child.setLayoutTree(wrapped)
        let boxID = try #require(editing.location(of: .part(.body))).parent
        let ref = try #require(editing.item(boxID)?.ref)
        #expect(editing.refreshed(to: family.child.layoutTree(PostLayoutPart.self)) == nil)
        try setPadding(PostLayout.Padding(top: 5), of: .avatar, in: family.child)
        let refreshed = try #require(editing.refreshed(to: family.child.layoutTree(PostLayoutPart.self)))
        #expect(!refreshed.isRebuilt)
        #expect(refreshed.tree.item(boxID)?.ref == ref)
        #expect(refreshed.tree.item(.part(.avatar))?.padding.top == 5)
        let unwrapped = try #require(editing.unwrapping(boxID))
        family.child.setLayoutTree(unwrapped)
        #expect(try #require(editing.refreshed(to: family.child.layoutTree(PostLayoutPart.self))).isRebuilt)
    }
}
