import Foundation
import SciaCore
import SciaTesting
import Testing

/// 文字の太さの名前は、CoreTextの訳の表からアプリの言語で引く（docs/appearance.mdの「文字の太さ」）。訳は言語とOSで変わるので、決まった文字列とは比べない。
/// SciaCoreのテストはmacOSの訳を読むので、iOSの訳を引けることはここで確かめる。
@Suite(.failureState)
struct TextWeightTitleTests {
    /// 端末の言語によらず、指定した言語で9段とも訳が引け、英語の名前とは違い、9段がそれぞれ別の名前になる。
    @Test(arguments: ["ja", "fr"])
    func everyWeightHasTranslatedName(language: String) {
        let english = TextWeight.allCases.map { $0.localizedName(language: nil) }
        let translated = TextWeight.allCases.map { $0.localizedName(language: language) }
        #expect(english.allSatisfy { !$0.isEmpty })
        #expect(zip(english, translated).allSatisfy { $0 != $1 }, "\(translated)")
        #expect(Set(translated).count == TextWeight.allCases.count, "\(translated)")
    }

    /// 選択肢の名前は、アプリが文言を表示している言語の訳。
    @Test func titleUsesTheAppLanguage() {
        #expect(TextWeight.allCases.map(\.title) == TextWeight.allCases.map { $0.localizedName(language: Bundle.main.preferredLocalizations.first) })
    }
}
