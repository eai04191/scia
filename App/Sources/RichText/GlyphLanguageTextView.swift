import SciaCore
import UIKit

/// 代替テキストや投稿欄のように、人が書いた言語の分からない文字を描く入力欄。打った文字や置いた文字に、文字の種類ごとの言語（`TextLanguages`）を付ける。
/// 漢字とかなの書体を言語から選ばせるため、標準の書体にない記号は、後ろの漢字やかなとランを分ける（`separateFallbackSymbols`）。
/// ビューの`typesettingLanguage`でも書体を選ぶ言語を渡せるが、UIKitは言語の部分しか保たず、繁体字を選んでも簡体字の書体になるため、文字列に付ける。
class GlyphLanguageTextView: UITextView, NSTextStorageDelegate {
    private var settings: AppSettings?

    /// 人が書いてサーバーに送る文字の入力欄は、どれもこの型か`GlyphLanguageTextField`なので、スマート挿入はここで決める。
    override var smartInsertDeleteType: UITextSmartInsertDeleteType {
        get { .offOnMac }
        set {}
    }

    /// 設定の字形の言語を付け始める。設定を選び直すと、書いてある文字も付け直す。
    func followGlyphLanguage(of settings: AppSettings) {
        self.settings = settings
        textStorage.delegate = self
        withObservationTracking {
            settings.global.textLanguages().apply(to: textStorage)
            textStorage.separateFallbackSymbols(in: NSRange(location: 0, length: textStorage.length))
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.followGlyphLanguage(of: settings)
            }
        }
    }

    /// `lines`行の文字を並べたときの、上下の余白を含めた入力欄の高さ。
    /// 日本語の字形では、TextKitが行を書体の`lineHeight`より高く並べるため、書体の値から計算すると、上限の行数ちょうどの本文が収まらず中でスクロールする。
    /// 同じ書体、漢字・かなの字形の言語、余白で文字を並べて測る。
    func height(ofLines lines: Int) -> CGFloat {
        let key = LineHeightKey(
            lines: lines,
            font: font ?? .preferredFont(forTextStyle: .body),
            language: settings?.global.textLanguages().cjk,
            insetTop: textContainerInset.top,
            insetBottom: textContainerInset.bottom
        )
        if let height = measuredLineHeights[key] {
            return height
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: key.font]
        if let language = key.language {
            attributes[.languageIdentifier] = language
        }
        lineMeasurer.textContainerInset = textContainerInset
        lineMeasurer.textContainer.lineFragmentPadding = 0
        lineMeasurer.attributedText = NSAttributedString(string: Array(repeating: "A", count: max(lines, 1)).joined(separator: "\n"), attributes: attributes)
        let height = lineMeasurer.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).height
        measuredLineHeights[key] = height
        return height
    }

    private struct LineHeightKey: Hashable {
        let lines: Int
        let font: UIFont
        let language: String?
        let insetTop: CGFloat
        let insetBottom: CGFloat
    }

    private lazy var lineMeasurer = UITextView()
    private var measuredLineHeights: [LineHeightKey: CGFloat] = [:]

    // 入力欄の文字列は、入力欄と同じメインスレッドで書き換わる。
    nonisolated func textStorage(_: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            guard let settings else { return }
            // 言語は段落の中の前後の文字で決まるため、編集した範囲を含む段落ごと付け直す。消したときは`editedRange`の長さが0になる。
            // 改行を打つと段落が2つに分かれるので、編集した範囲の次の1文字まで含め、後ろの段落も付け直す。
            let location = min(editedRange.location, self.textStorage.length)
            let paragraphs = (self.textStorage.string as NSString).paragraphRange(for: NSRange(location: location, length: min(editedRange.length + 1, self.textStorage.length - location)))
            settings.global.textLanguages().apply(to: self.textStorage, range: paragraphs)
            self.textStorage.separateFallbackSymbols(in: editedRange)
        }
    }
}
