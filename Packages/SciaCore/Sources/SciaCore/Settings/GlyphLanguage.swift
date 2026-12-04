public import Foundation

/// 漢字とかなをどの言語の字形で描画するか。
/// 文字列に言語指定がないと、システムは端末の優先言語リストからフォントを選ぶ。リストに日本語・中国語・韓国語を含まない英語設定などでは、
/// 日本語の文章も中国語フォント（簡体字の字形）で描画されるため、文字列に言語属性を付与して適切なフォントを選ばせる。
public enum GlyphLanguage: String, Codable, CaseIterable, Sendable {
    /// 端末の優先言語リストで最初に現れる日本語・中国語・韓国語に従う。いずれも含まれない場合は日本語にする（アプリのUI文言が日本語のため）。
    case automatic
    case japanese
    case simplifiedChinese
    case traditionalChinese
    case korean

    /// 文字列に付与する言語識別子。漢字・かなと、それ以外の文字で分けて決める。
    /// - Parameters:
    ///   - textLanguage: 投稿に設定された言語。言語不明なテキスト（名前、自己紹介、代替テキストなど）ではnil。
    ///     日本語・中国語・韓国語であれば、漢字・かなにもこの設定より優先して適用する。
    ///     それ以外の言語は漢字・かなには適用しない（Mastodonでは投稿言語の既定値がWebブラウザの言語になるため、日本語の投稿に英語が付与されていることが多い）。
    ///   - preferredLanguages: 端末の優先言語リスト。`automatic`時に参照する。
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

    /// 漢字・かな以外の文字に付与する言語識別子。英語は日本語の投稿に誤って付与されていることが多く実際の記述言語とは限らないため、言語不明な文字と同じく`und`にする。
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

    /// 漢字を使用する言語であれば、字形が定まる識別子へ正規化する。「zh」は簡体字、「zh-TW」や「yue」は繁体字のように文字体系（script）から判定する。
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

/// 文字列に付与する言語のペア。漢字・かな・和文約物（`cjk`）と、それ以外の文字（`other`）で異なる言語を指定する。
/// 字形設定は漢字・かなのフォント選択のみを目的としており、他の文字にまで設定言語を適用すると、
/// ウルドゥー語がNastaliq書体で描画されない、ブルガリア語やセルビア語がその言語固有の字形にならないなど、描画結果が変わってしまうため。
public struct TextLanguages: Hashable, Sendable {
    /// 言語不明な文字に付与するBCP 47の未決定タグ（undetermined）。特定言語の字形ルールを適用せずに描画させる。
    public static let undetermined = "und"

    public let cjk: String
    public let other: String

    public init(cjk: String, other: String) {
        self.cjk = cjk
        self.other = other
    }

    /// すべての文字に同じ言語を適用するペア。
    public static func uniform(_ identifier: String) -> Self {
        Self(cjk: identifier, other: identifier)
    }

    /// 文字列を、付与する言語ごとの範囲（UTF-16）に分割する。範囲は先頭から切れ目なく並ぶ。
    /// 漢字・かな・和文約物は、Unicodeの`Script_Extensions`で漢字・かな・注音字母に入る文字と、全角の英数字・記号（U+FF01〜U+FF60、U+FFE0〜U+FFE6）。
    /// 全角英字は`Script_Extensions`上はラテン文字だが、和文中で使われる文字であり漢字・かなのフォントで描画されるため。
    /// どの文字体系にも属さない文字（空白、数字、引用符、絵文字、結合文字、異体字セレクターなど）は前の文字に、先頭なら次の文字に従う。すべてそうなら`other`にする。
    /// `other`が`und`かつ漢字・かな（約物や全角英数字ではなく、Unicodeの`Script`が漢字・かな・注音字母の文字）が1文字でも含まれる場合は、全体を`cjk`にする。言語境界ごとに属性ランが分割されると、和英混在文のレイアウト時間が
    /// iOS 27.2のシミュレーターで約3倍に増加したため。`und`の代わりに`cjk`を付与して英字の描画が変わるのは、検証した範囲では行頭の“の位置のみだった。
    public func runs(in text: String) -> [(range: NSRange, language: String)] {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        guard whole.length > 0 else { return [] }
        // 日本語・中国語・韓国語の投稿のように全文字へ同じ言語を付ける場合は、文字種別を判定せず全体を1つのランにする。
        // 範囲ごとに属性を分割すると、同じ言語でもレイアウト時にランが分かれて処理時間が増えるため。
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
            preconditionFailure("漢字・かなを検出する正規表現のコンパイルに失敗: \(error)")
        }
    }()

    /// 1つ目のグループが漢字・かな、2つ目がどの文字体系にも属さない文字、3つ目がその他の文字の並び。
    private static let pieces: NSRegularExpression = {
        let cjk = #"\p{scx=Han}\p{scx=Hira}\p{scx=Kana}\p{scx=Bopo}\x{FF01}-\x{FF60}\x{FFE0}-\x{FFE6}"#
        let neutral = #"\p{sc=Zyyy}\p{sc=Zinh}"#
        do {
            return try NSRegularExpression(pattern: "([\(cjk)]+)|((?:(?![\(cjk)])[\(neutral)])+)|([^\(cjk)\(neutral)]+)")
        } catch {
            preconditionFailure("文字種別を判定する正規表現のコンパイルに失敗: \(error)")
        }
    }()
}
