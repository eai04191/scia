import SciaCore
import UIKit

/// 投稿欄の、文を書く入力欄。
@MainActor
protocol ComposeInput: UIView, UITextInput {
    var currentText: String { get }
    /// 作文ツールが、書いてある文を書き換えている。
    var isRewriting: Bool { get set }
    /// 選択していて、これから置き換わる範囲（UTF-16）。文が変わったあとの入力欄からは分からないので、変わる前に記録する。
    /// UIKitが`replace(_:withText:)`を呼ぶのは、つづりの候補、自動修正の取り消し、翻訳で、書いてある文を直すときなので、そのときはnilにする。
    /// キーを打ったとき、なぞり入力、変換、音声入力、ペーストでは、別のメソッドを呼ぶ。
    var replacedSelection: Range<Int>? { get set }
    /// アプリが、使う人の選んだ語や絵文字を`range`に入れる。
    func write(_ text: String, replacing range: UITextRange)
}

extension ComposeInput {
    /// 使う人の操作で`range`が置き換わる前に呼ぶ。選択している範囲なら`replacedSelection`に入れる。
    /// 変換中の文字の変換、作文ツールの書き換え、取り消し、やり直しでは、選択した文を消して書き始めるのではないので入れない。
    func willReplace(_ range: NSRange) {
        replacedSelection = nil
        guard range.length > 0, markedTextRange == nil, !isRewriting, undoStep == nil,
              let selection = selectedTextRange.map(offsets(of:)), selection == Range(range) else { return }
        replacedSelection = selection
    }

    func willReplace(_ range: UITextRange) {
        willReplace(NSRange(offsets(of: range)))
    }

    /// 取り消しかやり直しをしている途中なら、そのどちらか。
    var undoStep: ComposeUndoStep? {
        guard let undoManager else { return nil }
        return undoManager.isUndoing ? .undo : undoManager.isRedoing ? .redo : nil
    }

    /// 今の変更から、取り消しの新しい1回分が始まったか。続けて打つか消した分は、前の1回分につながる。
    /// UIKitは1回分を始めるときだけ取り消しを登録し、イベントの処理が終わるまで取り消しのグループを開いたままにする。
    var startsUndo: Bool {
        undoManager.map { $0.groupingLevel > 0 } ?? true
    }

    /// 変わったあとのカーソルの位置。変換中なら、変換中の文字の終わり。
    var caret: Int? {
        (markedTextRange ?? selectedTextRange).map { offsets(of: $0).upperBound }
    }

    private func offsets(of range: UITextRange) -> Range<Int> {
        let start = offset(from: beginningOfDocument, to: range.start)
        return start ..< max(start, offset(from: beginningOfDocument, to: range.end))
    }
}
