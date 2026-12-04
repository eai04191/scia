import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// レイアウトを`scia-debug://settings/set`で書く（docs/debug-urls.md）。書いた値はこのプリセットが変えた値になり、書いていない値は親に従う（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
@Suite(.scratch)
@MainActor
struct LayoutDirectWriteTests {
    private struct Family {
        let parent: AppSettings
        let child: AppSettings
    }

    /// 標準を親にした「親」と、それを親にした「子」。アプリは子を使う。
    private func family(_ name: String) throws -> Family {
        let settings = AppSettings(defaults: TestScratch.defaults("LayoutDirectWriteTests.\(name)"))
        var ids: (PresetID, PresetID)?
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            let parent = try library.create(parent: .builtIn(.standard), name: "親")
            let child = try library.create(parent: parent, name: "子")
            try library.select(child, for: .app)
            ids = (parent, child)
        }
        let (parentID, childID) = try #require(ids)
        return Family(parent: AppSettings(store: settings.store, target: .preset(parentID)), child: AppSettings(store: settings.store, target: .preset(childID)))
    }

    private static func text(_ layout: PostLayout) -> PresetValue {
        .text(String(decoding: PostLayoutFile.write(layout), as: UTF8.self))
    }

    private func setBodyPadding(_ padding: PostLayout.Padding, in settings: AppSettings) throws {
        let tree = settings.layoutTree(PostLayoutPart.self)
        let body = try #require(tree.item(.part(.body)))
        settings.setLayoutTree(try #require(tree.setting(length: body.length, padding: padding, priority: body.priority, excludedFromAlignment: body.excludedFromAlignment, of: .part(.body))))
    }

    /// 親のあるプリセットに書いたレイアウトは、書いた形と値のとおりに読める。
    @Test func writtenLayoutIsReadAsWritten() throws {
        let family = try family("written")
        let target = PostLayout.standard(wrapsBelowAvatar: true, stacksNames: false)
        try family.child.setDirectly(Self.text(target), forKey: AppSettings.Keys.postLayout, account: "me@example.com")
        #expect(family.child.postLayout.withoutKeys == target.withoutKeys)
    }

    /// 書いていない値は、書いたあとも親に従う。
    @Test func unwrittenValuesFollowTheParent() throws {
        let family = try family("unwritten")
        try family.child.setDirectly(Self.text(.standard(wrapsBelowAvatar: true, stacksNames: false)), forKey: AppSettings.Keys.postLayout, account: "me@example.com")
        let padding = PostLayout.Padding(top: 30)
        try setBodyPadding(padding, in: family.parent)
        #expect(try #require(family.child.layoutTree(PostLayoutPart.self).item(.part(.body))).padding == padding)
    }

    /// 既定の値と同じ値に変えても、変えた値として残り、親の値に替わらない。
    @Test func valueChangedToTheDefaultIsKept() throws {
        let family = try family("default")
        try setBodyPadding(PostLayout.Padding(top: 30), in: family.parent)
        try setBodyPadding(.zero, in: family.child)
        #expect(try #require(family.child.layoutTree(PostLayoutPart.self).item(.part(.body))).padding == .zero)
        try setBodyPadding(PostLayout.Padding(top: 40), in: family.parent)
        #expect(try #require(family.child.layoutTree(PostLayoutPart.self).item(.part(.body))).padding == .zero)
    }

    /// 子がツリーの形を変えても、変えていないコンテナの種類とグリッドの列は、書かずに親に従う。
    @Test func unchangedKindAndColumnsFollowTheParent() throws {
        let family = try family("kind")
        let childTree = family.child.layoutTree(PostLayoutPart.self)
        family.child.setLayoutTree(try #require(childTree.removing(.actionBar)))

        let tree = family.parent.layoutTree(PostLayoutPart.self)
        let column = try #require(tree.location(of: .part(.media))).parent
        var columnBox = try #require(tree.item(column)?.box)
        columnBox.axis = .horizontal
        var changed = try #require(tree.setting(columnBox, of: column))
        var rootBox = try #require(changed.root.box)
        rootBox.grid?.columns = [.fit, .fixed(200)]
        changed = try #require(changed.setting(rootBox, of: changed.root.id))
        family.parent.setLayoutTree(changed)

        let read = family.child.layoutTree(PostLayoutPart.self)
        #expect(read.root.box?.grid?.columns == [.fit, .fixed(200)])
        let readColumn = try #require(read.location(of: .part(.media))).parent
        #expect(read.item(readColumn)?.box?.axis == .horizontal)
        #expect(!read.placedParts.contains(.actionBar))
    }

    /// 種類を親に従わせている横並びで、値を1つ親に戻しても、横並びでだけ選べる揃え方のような、ほかの変えた値は変わらない。
    @Test func resettingOneValueKeepsOtherValuesOfAnInheritedKind() throws {
        let family = try family("reset-inherited-kind")
        let tree = family.child.layoutTree(PostLayoutPart.self)
        let row = try #require(tree.location(of: .part(.name))).parent
        var box = try #require(tree.item(row)?.box)
        #expect(box.axis == .horizontal)
        box.alignment = .textTop
        box.gap = .length(7)
        let saved = family.child.setLayoutTree(try #require(tree.setting(box, of: row)))
        let ref = try #require(saved.item(row)?.ref)
        family.child.resetLayoutValues([LayoutValueRef(node: ref, field: .gap)])
        let read = try #require(family.child.layoutTree(PostLayoutPart.self).item(ref: ref)?.box)
        #expect(read.alignment == .textTop)
        #expect(read.gap != .length(7))
    }

    /// 保存形式では上限に収まっても、親の値で補完した解決済みの形式が上限を超えるなら書き込まない。書き込むと、読み込めずに標準レイアウトに戻ってしまうため。
    @Test func layoutWhoseResolvedFormExceedsTheLimitIsRejected() throws {
        let family = try family("resolved-size")
        let tree = try #require(family.child.layoutTree(PostLayoutPart.self).removing(.actionBar))
        // 変更した値を省略する形式にして、親の値で補完したときにサイズが大きくなるようにする。
        var object = try #require(try JSONSerialization.jsonObject(with: Data(LayoutStoredValue(tree: tree, modified: []).text.utf8)) as? [String: Any])
        object["name"] = ""
        let overhead = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).count
        object["name"] = String(repeating: "a", count: PostLayoutFile.maximumBytes - overhead - 100)
        let text = String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
        let stored = try #require(LayoutStoredValue<PostLayoutPart>(text: text))
        #expect(stored.text.utf8.count <= PostLayoutFile.maximumBytes)
        #expect(PostLayoutFile.write(stored.resolved(over: family.parent.layoutTree(PostLayoutPart.self)).layout).count > PostLayoutFile.maximumBytes)
        let before = family.child.store.library
        #expect(!family.child.setLayoutText(text, as: PostLayoutPart.self))
        #expect(family.child.store.library == before)
    }
}

