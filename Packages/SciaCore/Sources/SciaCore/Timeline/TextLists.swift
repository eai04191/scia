import Foundation

/// いくつかの文言を並べる。並べ方（区切りの記号）は言語で変わるので、UIでは区切りを書かずにここを通す。
/// 画面に並べるアイテムは`items(_:)`、文字でしか出せないところは`plain(_:)`、読み上げは`joined(_:)`を使う。
public enum TextLists {
    /// 並べたアイテム。画面では、区切りの範囲を境界線に置き換えて描く。
    public struct ItemList: Equatable, Sendable {
        /// アイテムを「・」で区切って並べた文。
        public let text: String
        /// `text`の中の区切りの範囲。アイテムに「・」が入っていても、区切りだけを指す。
        public let separators: [Range<String.Index>]
        /// 読み上げる文。
        public let spoken: String

        /// 区切りのない1つの文言。並べるものがないときの「なし」などに使う。
        public init(single text: String) {
            self.text = text
            separators = []
            spoken = text
        }

        /// `list`の前後に文言を足した文。区切りの範囲は、足した文の中に置き直す。
        private init(prefix: String, _ list: ItemList, suffix: String) {
            text = prefix + list.text + suffix
            let shift = prefix.utf16.count
            separators = list.separators.map { range in
                let offset = list.text.utf16.distance(from: list.text.utf16.startIndex, to: range.lowerBound)
                return TextLists.range(utf16Offset: shift + offset, length: list.text.utf16.distance(from: range.lowerBound, to: range.upperBound), in: prefix + list.text + suffix)
            }
            spoken = prefix + list.spoken + suffix
        }

        /// `sentence`に渡した文字の位置に`list`を置いた文。
        public init(_ list: ItemList, sentence: (String) -> String) {
            let parts = TextLists.split(sentence)
            self.init(prefix: parts.before, list, suffix: parts.after)
        }

        init(_ parts: [String]) {
            var text = ""
            var offsets: [Int] = []
            for (index, part) in parts.enumerated() {
                if index > 0 {
                    offsets.append(text.utf16.count)
                    text += plainSeparator
                }
                text += part
            }
            self.text = text
            // 結合文字で始まるアイテムは区切りと1文字にまとまるので、文字の数ではなくUTF-16の位置で指す。
            separators = offsets.map { TextLists.range(utf16Offset: $0, length: plainSeparator.utf16.count, in: text) }
            spoken = TextLists.joined(parts)
        }
    }

    static let plainSeparator = String(localized: "・", bundle: .module, comment: "並べたアイテムや、1つのものに付く種類の違う情報を、文字だけで1行に並べるときの区切り。")

    /// `sentence`に渡した文字の位置で、文を前と後ろに分ける。文を丸ごと1つの文言にしたまま、間に別に描くもの（並べたアイテム、画面のパス）を置くため。
    static func split(_ sentence: (String) -> String) -> (before: String, after: String) {
        let found = slots(count: 1) { sentence($0[0]) }
        precondition(found.pieces.count == 2, "間に置く位置が1つではない文: \(found.pieces)")
        return (found.pieces[0], found.pieces[1])
    }

    /// `sentence`に渡した文字の位置に`values`を順に入れた文と、入れた値ごとの範囲。文を丸ごと1つの文言にしたまま、入れた値（名前など）に色を付けるため。文に現れない値の範囲はnil。
    static func fill(_ values: [String], into sentence: ([String]) -> String) -> (text: String, ranges: [Range<String.Index>?]) {
        let found = slots(count: values.count, in: sentence)
        var text = found.pieces[0]
        var offsets = [Range<Int>?](repeating: nil, count: values.count)
        for (index, piece) in zip(found.indices, found.pieces.dropFirst()) {
            let offset = text.utf16.count
            text += values[index]
            offsets[index] = offset..<text.utf16.count
            text += piece
        }
        let filled = text
        return (filled, offsets.map { $0.map { range(utf16Offset: $0.lowerBound, length: $0.count, in: filled) } })
    }

    /// `sentence`に値を入れる位置を表す文字を渡し、出てきた文を、その位置で分ける。`pieces`は分けた文で、`indices`より1つ多い。
    /// 位置を表す文字は、私用領域のU+E000を、値を空にした文の中で続いている数より1つ多く続け、値の番号を表す文字を付けたものにする。
    /// 文に入れたほかの値（サーバーから来た通知の種類など）にどんな文字があっても、値を入れる位置と取り違えないため。
    private static func slots(count: Int, in sentence: ([String]) -> String) -> (pieces: [String], indices: [Int]) {
        let run: Unicode.Scalar = "\u{E000}"
        let longest = longestRun(of: run, in: sentence(Array(repeating: "", count: count)))
        let markers = (0..<count).map { index in
            var marker = String.UnicodeScalarView(repeatElement(run, count: longest + 1))
            marker.append(slotScalar(index))
            return String(marker)
        }
        let scalars = Array(sentence(markers).unicodeScalars)
        var pieces: [String] = []
        var indices: [Int] = []
        var piece = String.UnicodeScalarView()
        var position = 0
        while position < scalars.count {
            guard scalars[position] == run else {
                piece.append(scalars[position])
                position += 1
                continue
            }
            var end = position
            while end < scalars.count, scalars[end] == run { end += 1 }
            // 値を空にした文で続いていた数より長く続いたU+E000は、位置を表す文字の中にある。位置を表す文字の前に、文に入れた値のU+E000が付いていれば、そこまでは文に残す。
            if end - position > longest, end < scalars.count, let index = (0..<count).first(where: { slotScalar($0) == scalars[end] }) {
                piece.append(contentsOf: scalars[position..<(end - longest - 1)])
                pieces.append(String(piece))
                piece = String.UnicodeScalarView()
                indices.append(index)
                position = end + 1
            } else {
                piece.append(contentsOf: scalars[position..<end])
                position = end
            }
        }
        pieces.append(String(piece))
        return (pieces, indices)
    }

    private static func slotScalar(_ index: Int) -> Unicode.Scalar {
        guard let scalar = Unicode.Scalar(0xE001 + UInt32(index)) else { preconditionFailure("値の番号を文字にできない: \(index)") }
        return scalar
    }

    private static func longestRun(of scalar: Unicode.Scalar, in text: String) -> Int {
        var longest = 0
        var current = 0
        for element in text.unicodeScalars {
            current = element == scalar ? current + 1 : 0
            longest = max(longest, current)
        }
        return longest
    }

    static func range(utf16Offset: Int, length: Int, in text: String) -> Range<String.Index> {
        let start = text.utf16.index(text.utf16.startIndex, offsetBy: utf16Offset)
        return start..<text.utf16.index(start, offsetBy: length)
    }

    /// 画面に並べるアイテム。空の文言も並べるので、除くものは渡す前に除く。
    public static func items(_ parts: some Sequence<String>) -> ItemList {
        ItemList(Array(parts))
    }

    /// 境界線を引けない、文字だけの出し先（送る文面など）に並べる。`parts`を順に「・」で区切る。
    public static func plain(_ parts: some Sequence<String>) -> String {
        parts.joined(separator: plainSeparator)
    }

    /// 1つのものに付く、種類の違う情報（「40票・終了」など）を1行に並べる。`parts`を順に「・」で区切る。
    public static func attributes(_ parts: some Sequence<String>) -> String {
        parts.joined(separator: plainSeparator)
    }

    /// 読み上げで名前、ハンドル、状態を続けて読ませる。`parts`を順に「、」で区切る。空の文言も並べるので、除くものは渡す前に除く。
    public static func joined(_ parts: some Sequence<String>) -> String {
        parts.joined(separator: String(localized: "、", bundle: .module, comment: "読み上げや文の中で、名前や状態などを続けて並べるときの区切り。"))
    }

    /// 人の名前とハンドルを並べた読み上げ。`acct`は先頭の`@`を除いたもの。
    public static func account(name: String, acct: String) -> String {
        joined([name, "@\(acct)"])
    }
}

extension Sequence<String> {
    /// `TextLists.joined(_:)`で並べた、読み上げの文。
    public var joinedAsTextList: String {
        TextLists.joined(self)
    }

    /// `TextLists.attributes(_:)`で並べた1行。
    public var joinedAsAttributes: String {
        TextLists.attributes(self)
    }
}
