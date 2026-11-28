import SciaCore
import Foundation

extension NSAttributedString.Key {
    /// 組み立てる途中の文字に付けておく、付ける言語の組（`TextLanguagesValue`）。組み終えたら`applyTextLanguages()`で文字ごとの言語に置き換える。
    /// 部品ごとに言語を付けると、部品の境目にある空白や記号が、前の文字の言語に従えないため。
    static let textLanguages = NSAttributedString.Key("net.mizle.scia.textLanguages")
}

/// `.textLanguages`の値。属性の値は比べられるオブジェクトでないと、同じ値の並びが1つの範囲にまとまらないため。
final class TextLanguagesValue: NSObject, Sendable {
    let languages: TextLanguages

    init(_ languages: TextLanguages) {
        self.languages = languages
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? TextLanguagesValue)?.languages == languages
    }

    override var hash: Int {
        languages.hashValue
    }
}

extension TextLanguages {
    /// `string`の`range`に、文字の種類ごとの言語（`.languageIdentifier`）を付ける。
    /// 段落ごとに分けて付ける。入力欄は編集した段落だけを付け直すので、全体に付けたときと同じ結果にするため。
    func apply(to string: NSMutableAttributedString, range: NSRange? = nil) {
        let range = range ?? NSRange(location: 0, length: string.length)
        let text = string.string as NSString
        var location = range.location
        while location < NSMaxRange(range) {
            let paragraph = NSIntersectionRange(text.paragraphRange(for: NSRange(location: location, length: 0)), range)
            for run in runs(in: text.substring(with: paragraph)) {
                string.addAttribute(.languageIdentifier, value: run.language, range: NSRange(location: paragraph.location + run.range.location, length: run.range.length))
            }
            location = NSMaxRange(paragraph)
        }
    }
}

extension NSMutableAttributedString {
    /// 組み立てる途中に付けた`.textLanguages`を、文字ごとの言語に置き換える。
    func applyTextLanguages() {
        let whole = NSRange(location: 0, length: length)
        var marked: [(NSRange, TextLanguages)] = []
        enumerateAttribute(.textLanguages, in: whole) { value, range, _ in
            if let value = value as? TextLanguagesValue { marked.append((range, value.languages)) }
        }
        removeAttribute(.textLanguages, range: whole)
        for (range, languages) in marked {
            languages.apply(to: self, range: range)
        }
    }
}
