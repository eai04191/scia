import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 部品のテキスト宣言から生成する項目。決まりはdocs/appearance.mdの「テキスト」と「文字の太さ」にある。
struct AppearanceTextTests {
    /// 絵文字の項目は、含まれうる絵文字の分だけ作る。アプリが生成する文字には置かず、カスタム絵文字の入らない文字にはカスタム絵文字の項目を置かない。
    /// レイアウトの長さは範囲を検証せずに読むため、Intに収まらない値も数値欄に書ける。Intに変換してクラッシュしないようにする。
    @Test func numberTextWritesValuesOutsideInt() {
        #expect(AppearanceValue.numberText(1e20) == "100000000000000000000")
        #expect(AppearanceValue.numberText(-3) == "-3")
        #expect(AppearanceValue.numberText(2.5) == "2.5")
    }

    @Test func emojiItemsFollowDeclaredEmojis() {
        for text in AppearanceTexts.all {
            #expect(text.textValues == [text.size, text.weight], "\(text.id)")
            switch text.emojis {
            case .none:
                #expect(text.emojiValues.isEmpty && text.emojiChoices.isEmpty, "\(text.id)")
            case .unicode:
                #expect(text.emojiValues == [text.emojiScale].compactMap(\.self) && text.emojiChoices.isEmpty, "\(text.id)")
            case .custom:
                #expect(text.emojiValues.count == 2, "\(text.id)")
                #expect(text.emojiChoices == (text.hasShowsCustomEmojisSwitch ? [.showsTextCustomEmojis(text.id)] : []) + [.animatesTextCustomEmojis(text.id)], "\(text.id)")
            }
        }
    }

    /// どのテキストも、ちょうど1つの部品の画面に並び、宣言から作った項目と選択肢がすべてその画面に出る。保存用の名前は重複しない。
    @MainActor
    @Test func everyTextHasOneHome() {
        let pages: [(texts: [AppearanceText], values: [AppearanceValue], choices: [AppearanceChoice])] =
            (AppearancePage.all + AppearancePage.quoteAll).map { ($0.texts, $0.values, $0.choices) } + NotificationAppearancePage.all.map { ($0.texts, $0.values, $0.choices) }
        for text in AppearanceTexts.all {
            let homes = pages.filter { $0.texts.contains(text) }
            #expect(homes.count == 1, "\(text.id)")
            for home in homes {
                #expect(text.values.allSatisfy(home.values.contains), "\(text.id)")
                #expect(text.emojiChoices.allSatisfy(home.choices.contains), "\(text.id)")
            }
        }
        let ids = (AppearanceCatalog.values + NotificationAppearanceCatalog.values).map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    /// 太字部分は、9段階の並びで2段階重い太さにし、Blackで止める。標準の本文（Regular）ではSemiboldになる。
    @Test func emphasisIsTwoStepsHeavier() {
        #expect(TextWeight.regular.emphasized == .semibold)
        #expect(TextWeight.ultraLight.emphasized == .light)
        #expect(TextWeight.heavy.emphasized == .black)
        #expect(TextWeight.black.emphasized == .black)
    }

    /// 太さの項目は「カスタム」を出さず、9段階の名前から選ばせる。
    @Test func weightOffersNineNamedSteps() {
        let weight = AppearanceTexts.name.weight
        #expect(weight.namedValues?.customValueTitle == nil)
        #expect(weight.namedValues?.options.map(\.title) == TextWeight.allCases.map(\.title))
        #expect(TextWeight(value: weight.defaultValue) == .semibold)
    }

    /// テキストのカスタム絵文字の選択は、プリセットにテキストと選択肢ごとの値で書き、読み戻すと同じになる。
    /// 表示を既定（オン）に戻した値も、オンとして書く。nullにすると、親のプリセットの値に戻るため。
    @Test func textCustomEmojiChoicesRoundTripThroughPresetFields() {
        var choices = AppearanceChoices()
        choices[showsCustomEmojis: AppearanceTexts.name.id] = false
        choices[animatesCustomEmojis: AppearanceTexts.pollOption.id] = true
        let fields = AppearanceStorage.fields(of: choices)
        #expect(fields[AppearanceChoice.showsTextCustomEmojis(AppearanceTexts.name.id).field] == .bool(false))
        #expect(fields[AppearanceChoice.showsTextCustomEmojis(AppearanceTexts.body.id).field] == .bool(true))
        #expect(fields[AppearanceChoice.animatesTextCustomEmojis(AppearanceTexts.pollOption.id).field] == .bool(true))
        #expect(fields[AppearanceChoice.animatesTextCustomEmojis(AppearanceTexts.body.id).field] == .null)
        #expect(AppearanceStorage.choices(from: fields) == choices)
    }

    /// スレッドで開いた投稿でも、カスタム絵文字を出さない設定にしたテキストは出さない。部品の中の設定なので、すべての部品を出しても変えない。
    @Test func revealingAllPartsKeepsTextsCustomEmojis() {
        var choices = AppearanceChoices()
        for text in AppearanceTexts.all where text.emojis == .custom {
            choices[showsCustomEmojis: text.id] = false
        }
        let revealed = choices.revealingAllParts
        #expect(AppearanceTexts.all.filter { $0.emojis == .custom }.allSatisfy { !revealed[showsCustomEmojis: $0.id] })
    }

    /// プリセットの比較では、同じ見出しの中に同じ名前の項目を並べない。画面上の名前（「大きさ」など）はセクションの見出しで見分けるため、
    /// 比較ではテキストの名前を先頭に付ける。
    @MainActor
    @Test func comparisonTitlesAreUniqueInEachSection() {
        let catalog = PresetComparison.catalog(languageName: { $0 }, deviceLanguageName: "日本語")
        for section in catalog {
            let titles = section.entries.map(\.title)
            #expect(Set(titles).count == titles.count, "\(section.path): \(titles)")
        }
    }
}
