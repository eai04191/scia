import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// プリセットが持つ投稿のレイアウト（docs/post-layout.mdの「プリセットとの関係」）。
@Suite(.scratch)
@MainActor
struct PostLayoutSettingsTests {
    private func settings(_ name: String) -> AppSettings {
        AppSettings(defaults: TestScratch.defaults("PostLayoutSettingsTests.\(name)"))
    }

    @Test func standardIsTheDefault() {
        #expect(settings("default").postLayout == .standard)
    }

    /// 書いた文字列は読めても、保存する形で上限を超えるなら書かない。書くと、保存したあとに読み戻せず標準に戻るため。
    @Test func layoutThatCannotBeReadBackAfterSavingIsRejected() throws {
        let settings = settings("too-large")
        let before = settings.postLayout
        let compact = { (name: String) in #"{"version":2,"name":"\#(name)","root":{"part":"body"}}"# }
        let overhead = compact("").utf8.count
        let text = compact(String(repeating: "a", count: PostLayoutFile.maximumBytes - overhead))
        #expect(text.utf8.count == PostLayoutFile.maximumBytes)
        #expect(PostLayoutFile.read(Data(text.utf8)).map(\.name.count) == .success(PostLayoutFile.maximumBytes - overhead))
        #expect(!settings.setLayoutText(text, as: PostLayoutPart.self))
        #expect(settings.postLayout == before)
    }

    /// 書くと、編集しているプリセットのレイアウトになり、ほかの値と同じく変えた項目になる。組み込みのプリセットを使っていれば、それを親にしたプリセットを作って切り替える。
    @Test func writingReplacesTheLayoutOfTheEditedPreset() throws {
        let settings = settings("write")
        let layout = PostLayout(name: "1行", root: .stack(PostLayout.Stack(axis: .horizontal, alignment: .firstBaseline, gap: .level(.s1), children: [
            .part(.handle, length: .fixed(40), padding: PostLayout.Padding(leading: 2)),
            .part(.body),
            .part(.time, length: .fit, priority: 1),
        ])))
        #expect(settings.setLayoutText(String(decoding: PostLayoutFile.write(layout), as: UTF8.self), as: PostLayoutPart.self))
        #expect(settings.postLayout.parts == layout.parts)
        let handle = try #require(settings.layoutTree(PostLayoutPart.self).item(.part(.handle)))
        #expect(handle.length == .fixed(40))
        #expect(handle.padding == PostLayout.Padding(leading: 2))
        guard case .user = settings.presetID else {
            Issue.record("組み込みのプリセットのまま")
            return
        }
        #expect(settings.isModified(.appearance))
    }

    @Test func unreadableTextLeavesTheLayout() {
        let settings = settings("unreadable")
        #expect(!settings.setLayoutText("{}", as: PostLayoutPart.self))
        #expect(settings.postLayout == .standard)
    }

    /// ファイルの形に書いて読み戻すと、同じレイアウトになる。
    @Test func writtenFileReadsBack() throws {
        #expect(try PostLayoutFile.read(PostLayoutFile.write(.compact)).get() == .compact)
    }

    /// 読めない値を持っていたら、持っていないときと同じく標準のレイアウトにする。
    @Test func unreadableStoredValueFallsBackToStandard() throws {
        let settings = settings("stored")
        settings.write(.text("not json"), AppSettings.Keys.postLayout)
        #expect(settings.postLayout == .standard)
        settings.write(.bool(true), AppSettings.Keys.postLayout)
        #expect(settings.postLayout == .standard)
    }

    /// 段の長さは、プリセットの親をたどった先の組み込みのプリセットに従う。
    @Test func spacingFollowsTheBuiltInAncestor() throws {
        let settings = settings("spacing")
        #expect(settings.layoutSpacing(.s3) == SpacingScale.Level.s3.value())
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            let child = try library.create(parent: .builtIn(.compact), name: "Child")
            try library.select(child, for: .app)
        }
        #expect(settings.layoutSpacing(.s3) == BuiltInPreset.compact.spacing?[.s3])
    }
}
