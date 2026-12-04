import SciaCore
import Testing
import UIKit
@testable import Scia

/// 投稿欄の投票エディタ。選択肢の行の増減を、投稿欄の高さ変更アニメーションの中で見せる。
@MainActor
@Suite(.failureState)
struct ComposePollEditorTests {
    private func content(_ options: [String]) -> ComposePollEditor.Content {
        ComposePollEditor.Content(poll: PollDraft(options: options), expiryChoices: PollDraft.expiryChoices)
    }

    private func laidOutEditor(_ options: [String]) -> ComposePollEditor {
        let editor = ComposePollEditor(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        editor.apply(content(options))
        editor.layoutIfNeeded()
        return editor
    }

    /// 追加された行は、アニメーション開始時に透明で、配置位置（前の行のすぐ下）に置かれている。高さ0から広がったり、1フレームで突然出たりしない。
    @Test func addedRowStartsTransparentAtItsPlace() throws {
        let editor = laidOutEditor(["a", ""])
        let previous = try #require(editor.fields.last?.superview?.superview)

        #expect(editor.apply(content(["a", "b", ""]), animatesRows: true))

        let added = try #require(editor.fields.last?.superview?.superview)
        #expect(added.alpha == 0)
        #expect(added.frame.minY > previous.frame.maxY)
        #expect(added.frame.width == previous.frame.width)
        #expect(added.frame.height == previous.frame.height)
        let leaving = editor.revealRowChanges()
        #expect(leaving.isEmpty)
        #expect(added.alpha == 1)
    }

    /// 削除された行は、アニメーション終了まで元の場所に残してフェードアウトさせ、終了後に取り除く。
    @Test func removedRowStaysInPlaceUntilFinished() throws {
        let editor = laidOutEditor(["a", "b", ""])
        let removed = try #require(editor.fields.last?.superview?.superview)
        let frame = removed.frame

        #expect(editor.apply(content(["a", ""]), animatesRows: true))
        editor.layoutIfNeeded()

        #expect(editor.fields.count == 2)
        #expect(removed.superview != nil)
        #expect(removed.frame == frame)
        let leaving = editor.revealRowChanges()
        #expect(leaving == [removed])
        #expect(removed.alpha == 0)
        editor.finishRowChanges(leaving)
        #expect(removed.superview == nil)
    }

    /// 折りたたんでいても、展開時の高さを計算できる。隠した行の高さを0と計算すると、親ビューが「収まる」と誤認してすぐ展開し直してしまう。
    @Test func unfoldedHeightIsSameWhileFolded() {
        let editor = laidOutEditor(["a", "b", "c", ""])
        let unfolded = editor.unfoldedHeight(width: 320)
        #expect(abs(unfolded - editor.systemLayoutSizeFitting(CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height) < 0.5)

        editor.setFolded(true)
        editor.layoutIfNeeded()

        #expect(editor.unfoldedHeight(width: 320) == unfolded)
        #expect(editor.systemLayoutSizeFitting(CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height < unfolded / 2)
    }

    /// 設定行の幅が狭くなるにつれ、結果表示のボタンを先に「表示」に短縮し、それでも足りなければ選択方式のボタンも「1つ」に短縮する。
    @Test func settingsLabelsShortenAsWidthNarrows() {
        let editor = laidOutEditor(["a", "b", ""])
        var seen: [SettingsLabelLength] = []
        for width in stride(from: 600, through: 150, by: -5) {
            editor.frame.size.width = CGFloat(width)
            editor.layoutIfNeeded()
            if seen.last != editor.labelLength {
                seen.append(editor.labelLength)
            }
        }
        #expect(seen == [.full, .shortResults, .shortBoth])
    }

    /// 投票期限の文字列が長くなって行に収まらなくなったら、幅が変わらなくても、値の変更と同時に文言を短縮する。
    @Test func settingsLabelsShortenWhenExpiryGrows() throws {
        let editor = laidOutEditor(["a", "b", ""])
        let width = try #require(stride(from: 600, through: 150, by: -1).first { width in
            editor.frame.size.width = CGFloat(width)
            editor.layoutIfNeeded()
            return editor.labelLength != .full
        })
        editor.frame.size.width = CGFloat(width + 1)
        editor.layoutIfNeeded()
        #expect(editor.labelLength == .full)

        var poll = PollDraft(options: ["a", "b", ""])
        poll.expiresIn = 43_200
        editor.apply(ComposePollEditor.Content(poll: poll, expiryChoices: PollDraft.expiryChoices))

        #expect(editor.labelLength == .shortResults)
    }

    /// 追加された行のマークは、フェードインさせる前に、現在の選択方式に応じた形状で配置されている。後から配置すると、マークがサイズ0から広がる様子が見えてしまう。
    @Test func addedRowHasIndicatorBeforeReveal() throws {
        var poll = PollDraft(options: ["a", ""], multiple: true)
        let editor = ComposePollEditor(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        editor.apply(ComposePollEditor.Content(poll: poll, expiryChoices: PollDraft.expiryChoices))
        editor.layoutIfNeeded()

        poll.options = ["a", "b", ""]
        editor.apply(ComposePollEditor.Content(poll: poll, expiryChoices: PollDraft.expiryChoices), animatesRows: true)

        let added = try #require(editor.fields.last?.superview?.superview)
        let mark = try #require(marks(in: added).first)
        #expect(mark.multiple)
        #expect(mark.frame.width > 0)
        #expect(mark.frame.height > 0)
    }

    /// 選択方式を変えると、すべての行のマークが丸と四角の間で切り替わる。
    @Test func marksFollowMultiple() {
        var poll = PollDraft(options: ["a", "b", ""])
        let editor = ComposePollEditor(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        editor.apply(ComposePollEditor.Content(poll: poll, expiryChoices: PollDraft.expiryChoices))
        editor.layoutIfNeeded()
        #expect(marks(in: editor).map(\.multiple) == [false, false, false])

        poll.multiple = true
        editor.apply(ComposePollEditor.Content(poll: poll, expiryChoices: PollDraft.expiryChoices))

        #expect(marks(in: editor).map(\.multiple) == [true, true, true])
    }

    /// 展開している間は、設定行をクリップしない。投票期限メニューが閉じて戻ってくるボタンは行の外側から入ってくるため、クリップすると欠けて見える。
    @Test func settingsRowIsNotClippedWhileUnfolded() throws {
        let editor = laidOutEditor(["a", "b", ""])
        let row = try #require(settingsRow(in: editor))
        var view: UIView? = row
        while let current = view, current !== editor {
            #expect(!current.clipsToBounds)
            view = current.superview
        }
    }

    private func marks(in view: UIView) -> [ComposePollOptionMark] {
        (view as? ComposePollOptionMark).map { [$0] } ?? view.subviews.flatMap(marks(in:))
    }

    private func settingsRow(in view: UIView) -> ComposePollSettingsRow? {
        (view as? ComposePollSettingsRow) ?? view.subviews.lazy.compactMap(settingsRow(in:)).first
    }

    /// アニメーションしないときは、従来どおり即座に追加・削除する。
    @Test func rowsChangeAtOnceWithoutAnimation() throws {
        let editor = laidOutEditor(["a", "b", ""])
        let removed = try #require(editor.fields.last?.superview?.superview)

        editor.apply(content(["a", ""]))

        #expect(removed.superview == nil)
        #expect(editor.revealRowChanges().isEmpty)
    }
}
