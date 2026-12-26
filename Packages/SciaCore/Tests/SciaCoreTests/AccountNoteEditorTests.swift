import Foundation
import SciaTesting
import Testing
@testable import SciaCore

@MainActor
struct AccountNoteEditorTests {
    private func makeEditor(
        note: String = "", save: @escaping AccountNoteEditor.Save = { id, comment in Relationship(id: id, note: comment) }
    ) -> AccountNoteEditor {
        AccountNoteEditor(accountID: "2", note: note, account: .current, save: save) { _ in }
    }

    /// 文字数の上限はクライアント側で決めず、Mastodonの既定の上限（2000文字）より長くても保存できるようにする。上限はサーバー側で判定して拒否する。
    @Test func longNoteCanBeSavedBecauseServerDecidesLimit() {
        let editor = makeEditor()
        editor.text = String(repeating: "a", count: 10_000)

        #expect(editor.canSave)
    }

    /// 文字数は、サーバーと同じくコードポイントで数える。肌の色を付けた絵文字は、表示は1文字でも2と数える。
    @Test func lengthCountsCodePoints() {
        let editor = makeEditor()
        editor.text = "メモ👍🏽"

        #expect(editor.length == 4)
    }

    /// 開いたときのままなら保存させない。消して空にしたものは変更として保存させる。
    @Test func savesOnlyChanges() {
        let editor = makeEditor(note: "前に会った")
        #expect(!editor.canSave)

        editor.text = ""
        #expect(editor.hasChanges)
        #expect(editor.canSave)
    }

    /// 保存したメモを、次の変更の元にする。
    @Test func savedNoteBecomesOriginal() async {
        let editor = makeEditor()
        editor.text = "前に会った"

        _ = await editor.save()

        #expect(editor.original == "前に会った")
        #expect(!editor.hasChanges)
    }

    @Test func failedSaveKeepsText() async {
        struct Failure: Error {}
        let editor = makeEditor { _, _ in throw Failure() }
        editor.text = "書きかけ"

        guard case .failed = await editor.save() else {
            Issue.record("失敗になっていない")
            return
        }

        #expect(editor.text == "書きかけ")
        #expect(editor.hasChanges)
        #expect(!editor.isSaving)
    }

    /// ログアウトやアカウントの切り替えで止まった保存は、失敗として伝えず、入力内容も残す。通信している途中なら`URLError(.cancelled)`になる。
    @Test(arguments: [CancellationError(), URLError(.cancelled)] as [any Error])
    func stoppedSaveTellsNothing(_ error: any Error) async {
        let editor = makeEditor { _, _ in throw error }
        editor.text = "書きかけ"

        #expect(await editor.save() == nil)

        #expect(editor.text == "書きかけ")
        #expect(!editor.isSaving)
    }

    /// 保存している間は再保存させず、連続して選択しても1回だけ送信する。
    @Test func refusesSecondSaveWhileSaving() async throws {
        let gate = Gate()
        let editor = makeEditor { id, comment in
            try await gate.wait()
            return Relationship(id: id, note: comment)
        }
        editor.text = "前に会った"
        let first = Task { _ = await editor.save() }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(editor.isSaving)
        #expect(!editor.canSave)

        #expect(await editor.save() == nil)

        gate.open()
        await first.value
        #expect(gate.waiterCount == 0)
        #expect(!editor.isSaving)
    }
}
