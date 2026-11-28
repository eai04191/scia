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

    /// 読み込むと、編集しているプリセットのレイアウトになり、ほかの値と同じく変えた項目になる。組み込みのプリセットを使っていれば、それを親にしたプリセットを作って切り替える。
    /// 上限に近いファイルは、読めても保存する形で上限を超えるなら読み込まない。読み込むと、保存したあとに読み戻せず標準に戻るため。
    @Test func importRejectsALayoutThatCannotBeReadBackAfterSaving() throws {
        let settings = settings("import-too-large")
        let before = settings.postLayout
        let compact = { (name: String) in Data(#"{"version":2,"name":"\#(name)","root":{"part":"body"}}"#.utf8) }
        let overhead = compact("").count
        let data = compact(String(repeating: "a", count: PostLayoutFile.maximumBytes - overhead))
        #expect(data.count == PostLayoutFile.maximumBytes)
        #expect(PostLayoutFile.read(data).map(\.name.count) == .success(PostLayoutFile.maximumBytes - overhead))
        #expect(settings.importPostLayout(data) == .tooLarge)
        #expect(settings.postLayout == before)
    }

    @Test func importReplacesTheLayoutOfTheEditedPreset() throws {
        let settings = settings("import")
        let layout = PostLayout(name: "1行", root: .stack(PostLayout.Stack(axis: .horizontal, alignment: .firstBaseline, gap: .level(.s1), children: [
            .part(.handle, length: .fixed(40), padding: PostLayout.Padding(leading: 2)),
            .part(.body),
            .part(.time, length: .fit, priority: 1),
        ])))
        #expect(settings.importPostLayout(PostLayoutFile.write(layout)) == nil)
        #expect(settings.postLayout == layout)
        guard case .user = settings.presetID else {
            Issue.record("組み込みのプリセットのまま")
            return
        }
        #expect(settings.isModified(.appearance))
    }

    @Test func unreadableFileLeavesTheLayout() {
        let settings = settings("unreadable")
        #expect(settings.importPostLayout(Data("{}".utf8)) == .malformed)
        #expect(settings.postLayout == .standard)
    }

    /// 書き出したファイルを読み込むと、同じレイアウトになる。
    @Test func exportedFileReadsBack() throws {
        let settings = settings("export")
        settings.postLayout = .compact
        #expect(try PostLayoutFile.read(settings.postLayoutFileData).get() == .compact)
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
