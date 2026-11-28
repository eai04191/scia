import Foundation
import Testing
@testable import SciaCore

struct GlyphLanguageTests {
    /// 投稿に日本語・中国語・韓国語の言語が付いていれば、設定にかかわらず漢字・かなをその字形で描く。中国語は文字体系まで決める。
    @Test(arguments: [("ja", "ja"), ("zh", "zh-Hans"), ("zh-CN", "zh-Hans"), ("zh-TW", "zh-Hant"), ("zh-HK", "zh-Hant"), ("yue", "zh-Hant"), ("ko", "ko")])
    func cjkTextLanguageWins(_ textLanguage: String, _ expected: String) {
        for setting in GlyphLanguage.allCases {
            #expect(setting.languages(textLanguage: textLanguage, preferredLanguages: ["en-US"]).cjk == expected)
        }
    }

    /// 日本語の投稿にも英語が付いていることが多いため、漢字を使わない言語は、漢字・かなには使わずに設定に従う。
    @Test(arguments: [nil, "en", "fr", "bg", ""] as [String?])
    func otherTextLanguageFollowsSettingForCJK(_ textLanguage: String?) {
        #expect(GlyphLanguage.japanese.languages(textLanguage: textLanguage, preferredLanguages: ["zh-Hans-CN"]).cjk == "ja")
        #expect(GlyphLanguage.simplifiedChinese.languages(textLanguage: textLanguage, preferredLanguages: ["ja-JP"]).cjk == "zh-Hans")
        #expect(GlyphLanguage.traditionalChinese.languages(textLanguage: textLanguage, preferredLanguages: ["ja-JP"]).cjk == "zh-Hant")
        #expect(GlyphLanguage.korean.languages(textLanguage: textLanguage, preferredLanguages: ["ja-JP"]).cjk == "ko")
    }

    /// 自動では、端末の言語のリストで最初の日本語・中国語・韓国語に従い、どれもなければ日本語にする。
    @Test func automaticFollowsFirstCJKPreferredLanguage() {
        #expect(GlyphLanguage.automatic.languages(textLanguage: nil, preferredLanguages: ["en-US"]).cjk == "ja")
        #expect(GlyphLanguage.automatic.languages(textLanguage: "en", preferredLanguages: []).cjk == "ja")
        #expect(GlyphLanguage.automatic.languages(textLanguage: nil, preferredLanguages: ["en-US", "zh-Hant-TW", "ja-JP"]).cjk == "zh-Hant")
        #expect(GlyphLanguage.automatic.languages(textLanguage: nil, preferredLanguages: ["fr-FR", "ko-KR"]).cjk == "ko")
        #expect(GlyphLanguage.automatic.languages(textLanguage: nil, preferredLanguages: ["ja-JP", "zh-Hans-CN"]).cjk == "ja")
    }

    /// 漢字・かな以外の文字には、設定の言語を付けない。投稿の言語があればそれを、英語か言語がなければ`und`を付ける。
    @Test(arguments: [(nil, "und"), ("", "und"), ("en", "und"), ("en-GB", "und"), ("und", "und"), ("bg", "bg"), ("ur", "ur"), ("pt-BR", "pt-BR"), ("ja", "ja"), ("zh-TW", "zh-TW")] as [(String?, String)])
    func otherCharactersKeepTextLanguage(_ textLanguage: String?, _ expected: String) {
        for setting in GlyphLanguage.allCases {
            #expect(setting.languages(textLanguage: textLanguage, preferredLanguages: ["ja-JP"]).other == expected)
        }
    }

    private static func runs(_ text: String) -> [String] {
        TextLanguages(cjk: "ja", other: "bg").runs(in: text).map { "\($0.language):\((text as NSString).substring(with: $0.range))" }
    }

    /// 漢字・かな・和文の約物・全角の英数字だけに`cjk`を付け、どの文字体系にも属さない文字は前の文字に従う。
    @Test(arguments: [
        ("Здравей, свят!", ["bg:Здравей, свят!"]),
        ("今日は“Hello”です。", ["ja:今日は“", "bg:Hello”", "ja:です。"]),
        ("“Hello” 世界", ["bg:“Hello” ", "ja:世界"]),
        ("「ОК」ＯＫ１２３", ["ja:「", "bg:ОК", "ja:」ＯＫ１２３"]),
        ("ーーー", ["ja:ーーー"]),
        ("123 🎉", ["bg:123 🎉"]),
        ("", []),
    ])
    func splitsByScript(_ text: String, _ expected: [String]) {
        #expect(Self.runs(text) == expected)
    }

    /// 言語の分からない文字や英語の投稿は、漢字・かながあれば全体に`cjk`を付け、なければ`und`を付ける。言語の境目でランを分けると、並べる時間が延びるため。
    @Test(arguments: [
        ("今日は“Hello”です。", ["ja:今日は“Hello”です。"]),
        ("“Hello” world", ["und:“Hello” world"]),
        ("“Hello”！ＯＫ", ["und:“Hello”", "ja:！ＯＫ"]),
    ])
    func undeterminedTextIsNotSplit(_ text: String, _ expected: [String]) {
        let runs = TextLanguages(cjk: "ja", other: "und").runs(in: text).map { "\($0.language):\((text as NSString).substring(with: $0.range))" }
        #expect(runs == expected)
    }

    /// 漢字・かなとそれ以外の文字に同じ言語を付けるとき（日本語・中国語・韓国語の投稿）は、範囲を分けない。
    @Test func sameLanguagesAreNotSplit() {
        let text = "今日はSwiftUIのListを試した。"
        let runs = TextLanguages.uniform("ja").runs(in: text)
        #expect(runs.map(\.range) == [NSRange(location: 0, length: (text as NSString).length)])
    }

    /// 異体字セレクターや結合文字は、前の文字と同じ範囲に入れる。分けると、選んだ字形や付けた記号が前の文字から離れて描かれるため。
    @Test func keepsCombiningScalarsWithBase() {
        #expect(Self.runs("葛\u{E0100}e\u{0301}") == ["ja:葛\u{E0100}", "bg:e\u{0301}"])
    }
}
