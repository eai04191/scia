public import Foundation

/// 漢字とかなを、どの言語の字形で描くか。
/// 文字列に言語がないと、システムは端末の言語のリストから書体を選ぶ。リストに日本語・中国語・韓国語がない英語の設定などでは、
/// 日本語の文も中国語の書体（簡体字の字形）で描かれるため、文字列に言語を付けて選ばせる。
public enum GlyphLanguage: String, Codable, CaseIterable, Sendable {
    /// 端末の言語のリストで最初に出てくる、日本語・中国語・韓国語に従う。どれもなければ日本語にする。アプリの文言が日本語のため。
    case automatic
    case japanese
    case simplifiedChinese
    case traditionalChinese
    case korean

    /// 文字列に付ける言語。漢字・かなと、それ以外の文字で分ける。
    /// - Parameters:
    ///   - textLanguage: 投稿に付いた言語。言語の分からない文字（名前、自己紹介、代替テキストなど）ではnil。
    ///     日本語・中国語・韓国語なら、漢字・かなにもこの設定より優先して付ける。
    ///     それ以外の言語は、漢字・かなには付けない。Mastodonの投稿の言語はWebのブラウザの言語が既定になるため、日本語の投稿に英語が付いていることが多い。
    ///   - preferredLanguages: 端末の言語のリスト。`automatic`で使う。
    public func languages(textLanguage: String?, preferredLanguages: [String]) -> TextLanguages {
        let cjk: String = if let textLanguage, let identifier = Self.cjkIdentifier(textLanguage) {
            identifier
        } else {
            switch self {
            case .automatic: preferredLanguages.lazy.compactMap(Self.cjkIdentifier).first ?? Self.japanese.fixedIdentifier
            case .japanese, .simplifiedChinese, .traditionalChinese, .korean: fixedIdentifier
            }
        }
        return TextLanguages(cjk: cjk, other: Self.otherIdentifier(textLanguage))
    }

    /// 漢字・かな以外の文字に付ける言語。英語は、日本語の投稿に誤って付いていることが多く、書いた言語と言えないため、言語の分からない文字と同じく`und`にする。
    private static func otherIdentifier(_ textLanguage: String?) -> String {
        guard let textLanguage, !textLanguage.isEmpty else { return TextLanguages.undetermined }
        return switch Locale.Language(identifier: textLanguage).languageCode?.identifier {
        case nil, "en", TextLanguages.undetermined: TextLanguages.undetermined
        default: textLanguage
        }
    }

    private var fixedIdentifier: String {
        switch self {
        case .automatic, .japanese: "ja"
        case .simplifiedChinese: "zh-Hans"
        case .traditionalChinese: "zh-Hant"
        case .korean: "ko"
        }
    }

    /// 漢字を使う言語なら、字形の決まる識別子にする。「zh」は簡体字、「zh-TW」や「yue」は繁体字のように、文字体系から決める。
    private static func cjkIdentifier(_ identifier: String) -> String? {
        let maximal = Locale.Language(identifier: Locale.Language(identifier: identifier).maximalIdentifier)
        return switch maximal.script?.identifier {
        case "Jpan": "ja"
        case "Hans": "zh-Hans"
        case "Hant": "zh-Hant"
        case "Kore": "ko"
        default: nil
        }
    }
}

/// 文字列に付ける言語の組。漢字・かな・和文の約物（`cjk`）と、それ以外の文字（`other`）に別の言語を付ける。
/// 漢字の字形の設定は漢字・かなの書体を選ぶためのもので、ほかの文字に設定の言語を付けると、
/// ウルドゥー語がNastaliqの書体で描かれない、ブルガリア語やセルビア語がその言語の字形にならない、のように描き方が変わるため。
public struct TextLanguages: Hashable, Sendable {
    /// 言語の分からない文字に付ける、BCP 47の「決まっていない」。どの言語の決まりも当てずに描かせる。
    public static let undetermined = "und"

    public let cjk: String
    public let other: String

    public init(cjk: String, other: String) {
        self.cjk = cjk
        self.other = other
    }

    /// どの文字にも同じ言語を付ける組。
    public static func uniform(_ identifier: String) -> Self {
        Self(cjk: identifier, other: identifier)
    }

    /// 文字列を、付ける言語ごとの範囲（UTF-16）に分ける。範囲は先頭から切れ目なく並ぶ。
    /// 漢字・かな・和文の約物は、Unicodeの`Script_Extensions`で漢字・かな・注音字母に入る文字と、全角の英数字・記号（U+FF01〜U+FF60、U+FFE0〜U+FFE6）。
    /// 全角の英字は`Script_Extensions`ではラテン文字だが、和文の中で使う字で、漢字・かなの書体で描かれるため。
    /// どの文字体系にも属さない文字（空白、数字、引用符、絵文字、結合文字、異体字セレクターなど）は前の文字に、先頭なら次の文字に従う。すべてそうなら`other`にする。
    /// `other`が`und`で、漢字・かな（約物や全角の英数字ではなく、Unicodeの`Script`が漢字・かな・注音字母の文字）が1文字でもあれば、全体を`cjk`にする。言語の境目ごとに属性のランが分かれ、漢字・かなと英字が混ざった文を並べる時間が、
    /// iOS 27.2のシミュレーターで約3倍になったため。`und`の代わりに`cjk`を付けて英字の描き方が変わるのは、確かめた範囲では行頭の“の位置だけだった。
    public func runs(in text: String) -> [(range: NSRange, language: String)] {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        guard whole.length > 0 else { return [] }
        // 日本語・中国語・韓国語の投稿のように、どの文字にも同じ言語を付けるなら、文字を見分けずに全体を1つにする。
        // 範囲ごとに言語を付けると、同じ言語でも並べるときにランが分かれ、並べる時間が延びるため。
        guard cjk != other else { return [(whole, cjk)] }
        var runs: [(range: NSRange, isCJK: Bool)] = []
        var leadingNeutralLength = 0
        for match in Self.pieces.matches(in: text, range: whole) {
            let range = match.range
            if match.range(at: 2).location != NSNotFound {
                if runs.isEmpty {
                    leadingNeutralLength += range.length
                } else {
                    runs[runs.count - 1].range.length += range.length
                }
                continue
            }
            let isCJK = match.range(at: 1).location != NSNotFound
            if let last = runs.last, last.isCJK == isCJK {
                runs[runs.count - 1].range.length += range.length
            } else {
                runs.append((NSRange(location: range.location - leadingNeutralLength, length: range.length + leadingNeutralLength), isCJK))
                leadingNeutralLength = 0
            }
        }
        if runs.isEmpty {
            runs = [(whole, false)]
        }
        if other == Self.undetermined, runs.contains(where: \.isCJK), Self.letters.firstMatch(in: text, range: whole) != nil {
            runs = [(whole, true)]
        }
        return runs.map { ($0.range, $0.isCJK ? cjk : other) }
    }

    /// 漢字・かなの文字。約物と全角の英数字は含めない。
    private static let letters: NSRegularExpression = {
        do {
            return try NSRegularExpression(pattern: #"[\p{sc=Han}\p{sc=Hira}\p{sc=Kana}\p{sc=Bopo}]"#)
        } catch {
            preconditionFailure("漢字・かなを見つける正規表現が読めない: \(error)")
        }
    }()

    /// 1つ目のグループが漢字・かな、2つ目がどの文字体系にも属さない文字、3つ目がほかの文字の並び。
    private static let pieces: NSRegularExpression = {
        let cjk = #"\p{scx=Han}\p{scx=Hira}\p{scx=Kana}\p{scx=Bopo}\x{FF01}-\x{FF60}\x{FFE0}-\x{FFE6}"#
        let neutral = #"\p{sc=Zyyy}\p{sc=Zinh}"#
        do {
            return try NSRegularExpression(pattern: "([\(cjk)]+)|((?:(?![\(cjk)])[\(neutral)])+)|([^\(cjk)\(neutral)]+)")
        } catch {
            preconditionFailure("文字の種類を分ける正規表現が読めない: \(error)")
        }
    }()
}
